import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_android_nas.dart';
import 'cinema_models.dart';
import 'cinema_playback_preferences.dart';
import 'cinema_nas_media.dart';

/// Reject stale, cross-account and replayed commands after authenticated decryption.
class CinemaCastReplayGuard {
  final _seen = <String>{};
  void clear() => _seen.clear();
  void accept(Map<String, dynamic> data, String expected, {int? now}) {
    final timestamp = data['timestamp'], nonce = '${data['nonce']}';
    if (expected.isEmpty ||
        data['namespace'] != expected ||
        timestamp is! int ||
        ((now ?? DateTime.now().millisecondsSinceEpoch) - timestamp).abs() >
            30000 ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce) ||
        _seen.contains(nonce) ||
        _seen.length >= 10000) {
      throw const FormatException('无效或过期的播放请求');
    }
    _seen.add(nonce);
  }
}

/// Each decrypted handoff creates a distinct title instance. Only that
/// request's player may acknowledge a rendered frame to its sender.
class CinemaCastFrameReceipt {
  CinemaTitle? _request;
  Completer<bool>? _pending;

  Future<bool> start(
    CinemaTitle request, {
    Duration timeout = const Duration(seconds: 35),
  }) {
    cancel();
    _request = request;
    final pending = _pending = Completer<bool>();
    return pending.future.timeout(timeout, onTimeout: () => false).whenComplete(
      () {
        if (identical(_pending, pending)) cancel();
      },
    );
  }

  void presented(CinemaTitle request) {
    if (identical(_request, request)) _finish(true);
  }

  void cancel() => _finish(false);

  void _finish(bool rendered) {
    _pending?.complete(rendered);
    _pending = null;
    _request = null;
  }
}

/// The original TV closes after the single word "accepted". A newer TV can
/// flush that receipt immediately, then acknowledge presentation on this same
/// authenticated exchange. Losing the second message never resends the movie.
Future<bool> cinemaReadCastReceipt(
  Stream<List<int>> bytes,
  void Function()? onAccepted, {
  void Function()? onPlaying,
}) async {
  var accepted = false, size = 0;
  final lines = bytes
      .timeout(const Duration(seconds: 40))
      .map((chunk) {
        size += chunk.length;
        if (size > 128) throw const FormatException('电视回执无效');
        return chunk;
      })
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  try {
    await for (final line in lines) {
      if (line == 'accepted' && !accepted) {
        accepted = true;
        onAccepted?.call();
      } else if (line == 'playing' && accepted) {
        onPlaying?.call();
        return true;
      } else if (line == 'first-frame' && accepted) {
        return true;
      }
    }
  } catch (_) {
    if (!accepted) rethrow;
  }
  if (!accepted) throw const FormatException('未收到电视回执');
  return false;
}

/// For a receiver with a frame counter, audio time alone must never cause
/// handoff. Require two fresh advances separated in wall time. A decoder
/// replacement or a long gap starts a new observation interval.
class CinemaCastRenderedProgress {
  int? _last;
  Duration? _firstAdvance, _lastAdvance;

  bool observe(int? count, Duration at, {required bool moving}) {
    final prior = _last;
    if (!moving ||
        count == null ||
        prior == null ||
        count < prior ||
        (_lastAdvance != null &&
            at - _lastAdvance! > const Duration(seconds: 4))) {
      _firstAdvance = _lastAdvance = null;
      _last = count;
      return false;
    }
    if (count == prior) return false;
    _last = count;
    _firstAdvance ??= at;
    _lastAdvance = at;
    return at - _firstAdvance! >= const Duration(milliseconds: 500);
  }
}

/// The LAN advert contains only a random ID. Its encryption key can be obtained
/// only through the logged-in account's private NAS directory, not from NSD.
class CinemaLanCast extends ChangeNotifier with WidgetsBindingObserver {
  static final instance = CinemaLanCast();
  static const _channel = MethodChannel('naku/lan'),
      _secure = MethodChannel('naku/secure');
  final Map<String, Map<String, dynamic>> televisions = {};
  final _nas = CinemaNASClient();
  final _random = Random.secure();
  final _replay = CinemaCastReplayGuard();
  final frames = CinemaCastFrameReceipt();
  bool Function()? canReceive;
  HttpServer? _server;
  Timer? _timer;
  String _namespace = '', _secret = '', _id = '', status = '登录 NAS 后可接收手机发送的影片';
  DateTime _started = DateTime(2000);
  bool _refreshing = false,
      _discovering = false,
      _discoveryStarted = false,
      _observing = false;
  String _discoveryNamespace = '';
  final _tickets = CinemaCastTicketCache();
  int _generation = 0;
  Future<void> Function(
    CinemaTitle,
    CinemaSource,
    int,
    int,
    int, [
    CinemaPlaybackPreferences?,
  ])?
  onPlay;
  String _randomHex() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  void start() {
    if (!Platform.isAndroid) return;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'found') {
        final row = Map<String, dynamic>.from(call.arguments as Map),
            id = '${(call.arguments as Map)['id']}';
        if (RegExp(r'^[a-f0-9]{32}$').hasMatch(id) &&
            CinemaAndroidNAS.privateIPv4('${row['host']}')) {
          televisions[id] = row;
          if (_discoveryNamespace.isNotEmpty) {
            unawaited(
              _ticket(
                _discoveryNamespace,
                id,
              ).then<void>((_) {}).catchError((Object _) {}),
            );
          }
        }
      } else if (call.method == 'lost') {
        televisions.remove('${call.arguments}');
        _tickets.remove('${call.arguments}');
      } else if (call.method == 'error') {
        _discoveryStarted = false;
        status = '${call.arguments}';
      }
      notifyListeners();
    });
    if (NakuDevice.isTV) {
      _timer ??= Timer.periodic(
        const Duration(seconds: 10),
        (_) => unawaited(_refresh()),
      );
      unawaited(_refresh());
    } else {
      _timer ??= Timer.periodic(
        const Duration(seconds: 10),
        (_) => _warmDiscovery(),
      );
      _warmDiscovery();
    }
  }

  void _warmDiscovery() {
    if (WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      unawaited(discover().catchError((Object _) {}));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (NakuDevice.isTV) return;
    if (state == AppLifecycleState.resumed) {
      _warmDiscovery();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _discoveryStarted = false;
      televisions.clear();
      unawaited(
        _channel.invokeMethod<void>('stopDiscovery').catchError((Object _) {}),
      );
    }
  }

  Future<String> _ticket(String namespace, String id) => _tickets.get(
    namespace,
    id,
    () => _nas.call('castSecret', {'namespace': namespace, 'id': id}),
  );

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    final generation = _generation;
    try {
      final current = await _nas.call('currentSession'),
          ns = current['namespace'] as String? ?? '';
      if (generation != _generation || onPlay == null) return;
      if (ns == _namespace &&
          _server != null &&
          DateTime.now().difference(_started).inHours < 10) {
        return;
      }
      if (_server != null) {
        frames.cancel();
        await _server!.close(force: true);
        _server = null;
        await _channel.invokeMethod<void>('stop');
      }
      _namespace = ns;
      _replay.clear();
      if (ns.isEmpty) {
        status = '登录 NAS 后可接收手机发送的影片';
        return;
      }
      _secret = _randomHex();
      _id = _randomHex();
      await _nas.call('castPublish', {
        'namespace': ns,
        'id': _id,
        'secret': _secret,
      });
      if (generation != _generation || onPlay == null) return;
      final server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        0,
        shared: false,
      );
      if (generation != _generation || onPlay == null) {
        await server.close(force: true);
        return;
      }
      _server = server;
      _server!.listen((r) => unawaited(_receive(r)));
      _started = DateTime.now();
      await _channel.invokeMethod<void>('advertise', {
        'id': _id,
        'port': _server!.port,
      });
      status = '已就绪 · 手机可发送影片到这台电视';
    } catch (_) {
      status = '电视接收尚未就绪，请检查 NAS 连接与个人目录权限';
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  Future<void> _receive(HttpRequest request) async {
    try {
      if (request.method != 'POST' ||
          request.uri.path != '/play' ||
          !CinemaAndroidNAS.privateIPv4(
            request.connectionInfo?.remoteAddress.address ?? '',
          )) {
        throw const FormatException();
      }
      final bytes = <int>[];
      await for (final chunk in request.timeout(const Duration(seconds: 8))) {
        bytes.addAll(chunk);
        if (bytes.length > 524288) throw const FormatException();
      }
      final envelope = jsonDecode(utf8.decode(bytes)) as Map;
      final clear = await _secure.invokeMethod<String>('open', {
        'text': envelope['payload'],
        'key': _secret,
      });
      final data = Map<String, dynamic>.from(jsonDecode(clear!) as Map);
      final current = await _nas.call('currentSession');
      if (current['namespace'] != _namespace) throw const FormatException();
      _replay.accept(data, _namespace);
      final title = CinemaTitle.fromJson(
            Map<String, dynamic>.from(data['title'] as Map),
          ),
          source = CinemaSource.fromJson(
            Map<String, dynamic>.from(data['source'] as Map),
          );
      source.validate();
      final road = data['road'] as int,
          episode = data['episode'] as int,
          position = data['position'] as int;
      if (road < 0 ||
          road >= title.routes.length ||
          episode < 0 ||
          episode >= title.routes[road].episodes.length ||
          position < 0 ||
          position > 604800 ||
          onPlay == null) {
        throw const FormatException();
      }
      final ref = title.routes[road].episodes[episode].url;
      if (source.id == 'nas-movies' &&
          parseNASMediaReference(ref)['nas'] != _namespace) {
        throw const FormatException();
      }
      // No await between this check and entering the receiver's prompt lock.
      // A busy TV must not replace the active receipt or acknowledge the loser.
      if (canReceive?.call() == false) {
        request.response.statusCode = HttpStatus.conflict;
        await request.response.close();
        return;
      }
      final frame = data['frameReceipt'] == true && NakuDevice.isTV
          ? frames.start(title)
          : null;
      final response = request.response;
      response.statusCode = 200;
      response.bufferOutput = false;
      response.write(frame == null ? 'accepted' : 'accepted\n');
      unawaited(
        onPlay!(
          title,
          source,
          road,
          episode,
          position,
          CinemaPlaybackPreferences.parse(data['playbackPreferences']),
        ),
      );
      if (frame != null) {
        await response.flush();
        final success = await frame;
        response.write(
          !success
              ? 'unconfirmed\n'
              : data['stableReceipt'] == true
              ? 'playing\n'
              : 'first-frame\n',
        );
      }
      await response.close();
    } catch (_) {
      try {
        request.response.statusCode = 403;
        await request.response.close();
      } on StateError {
        // The peer can close the second half of a receipt after acceptance.
      } on IOException {
        // Disconnected LAN peer.
      }
    }
  }

  Future<void> discover() async {
    if (_discovering) return;
    _discovering = true;
    try {
      final current = await _nas.call('currentSession');
      final ns = current['namespace'];
      if (ns is! String || ns.isEmpty) {
        _tickets.clear();
        _discoveryNamespace = '';
        televisions.clear();
        throw const FormatException('请先在手机和电视登录同一个 NAS 账号。');
      }
      if (ns != _discoveryNamespace) {
        _tickets.clear();
        _discoveryNamespace = ns;
        _discoveryStarted = false;
        televisions.clear();
      }
      if (_discoveryStarted) return;
      await _channel.invokeMethod<void>('discover');
      _discoveryStarted = true;
    } finally {
      _discovering = false;
      notifyListeners();
    }
  }

  Future<bool> send(
    Map<String, dynamic> target,
    CinemaTitle title,
    CinemaSource source,
    int road,
    int episode,
    int position, {
    CinemaPlaybackPreferences? preferences,
    void Function()? onAccepted,
    void Function()? onPlaying,
  }) async {
    final current = await _nas.call('currentSession'),
        ns = current['namespace'];
    if (ns == null) throw const FormatException('请先登录 NAS。');
    final secret = await _ticket(ns as String, '${target['id']}');
    if ((await _nas.call('currentSession'))['namespace'] != ns) {
      _tickets.clear();
      throw const FormatException('NAS 账号已切换，请重新选择电视。');
    }
    final payload = await _secure.invokeMethod<String>('seal', {
      'key': secret,
      'text': jsonEncode({
        'namespace': ns,
        'nonce': _randomHex(),
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'title': title.toJson(),
        'source': source.toJson(),
        'road': road,
        'episode': episode,
        'position': position,
        if (preferences != null) 'playbackPreferences': preferences.toJson(),
        'frameReceipt': true,
        'stableReceipt': true,
      }),
    });
    if (!CinemaAndroidNAS.privateIPv4('${target['host']}')) {
      throw const FormatException('电视不在局域网内。');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.postUrl(
        Uri(
          scheme: 'http',
          host: target['host'],
          port: target['port'],
          path: '/play',
        ),
      );
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'payload': payload}));
      final response = await req.close().timeout(const Duration(seconds: 15));
      if (response.statusCode == HttpStatus.conflict) {
        throw const FormatException('电视正在处理另一次投屏，请稍后重试。');
      }
      if (response.statusCode != 200) {
        _tickets.remove('${target['id']}');
        throw const FormatException('电视未接受播放请求，请检查两端的 NAS 账号。');
      }
      return await cinemaReadCastReceipt(
        response,
        onAccepted,
        onPlaying: onPlaying,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> stop() async {
    frames.cancel();
    _generation++;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _observing = false;
    _discoveryStarted = false;
    _tickets.clear();
    televisions.clear();
    _timer?.cancel();
    _timer = null;
    canReceive = null;
    onPlay = null;
    await _server?.close(force: true);
    _server = null;
    if (Platform.isAndroid) await _channel.invokeMethod<void>('stop');
  }
}

Future<void> showCinemaCast(
  BuildContext context, {
  required CinemaTitle title,
  required CinemaSource source,
  int road = 0,
  int episode = 0,
  int position = 0,
  CinemaPlaybackPreferences? preferences,
  void Function()? onPlaying,
  int Function()? currentPosition,
}) async {
  final cast = CinemaLanCast.instance;
  try {
    await cast.discover();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在手机和电视登录同一个 NAS 账号，并连接同一局域网。')),
      );
    }
    return;
  }
  if (!context.mounted) return;
  var sending = false;
  final messenger = ScaffoldMessenger.of(context);
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AnimatedBuilder(
        animation: cast,
        builder: (context, _) => AlertDialog(
          title: const Text('发送到电视'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('电视需打开 NAKU，并登录同一个 NAS 账号。'),
                const SizedBox(height: 16),
                if (cast.televisions.isEmpty) const Text('正在发现局域网电视…'),
                for (final target in cast.televisions.values)
                  ListTile(
                    leading: sending
                        ? const SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.tv),
                    title: const Text('NAKU 电视'),
                    subtitle: Text('${target['host']}'),
                    onTap: sending
                        ? null
                        : () async {
                            update(() => sending = true);
                            try {
                              final rendered = await cast.send(
                                target,
                                title,
                                source,
                                road,
                                episode,
                                currentPosition?.call() ?? position,
                                preferences: preferences,
                                onPlaying: onPlaying,
                                onAccepted: () {
                                  if (!context.mounted ||
                                      ModalRoute.of(context)?.isCurrent !=
                                          true) {
                                    return;
                                  }
                                  Navigator.pop(context);
                                  messenger.showSnackBar(
                                    const SnackBar(content: Text('电视已收到播放请求')),
                                  );
                                },
                              );
                              if (rendered && messenger.mounted) {
                                messenger.hideCurrentSnackBar();
                                messenger.showSnackBar(
                                  const SnackBar(content: Text('电视已开始播放')),
                                );
                              }
                            } catch (_) {
                              if (context.mounted) {
                                update(() => sending = false);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      '发送失败：请确认两端登录同一 NAS 账号，且电视接收服务已就绪。',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Short-lived, account-scoped memory tickets prefetch NAS authorization while
/// devices are discovered. No password, token or ticket is written to disk.
class CinemaCastTicketCache {
  CinemaCastTicketCache({DateTime Function()? now}) : now = now ?? DateTime.now;
  final DateTime Function() now;
  final _values = <String, ({String secret, DateTime expires})>{};
  final _pending = <String, Future<String>>{};
  int _generation = 0;
  void clear() {
    _generation++;
    _values.clear();
    _pending.clear();
  }

  void remove(String id) {
    _values.removeWhere((key, _) => key.endsWith('|$id'));
  }

  Future<String> get(
    String namespace,
    String id,
    Future<Map<String, dynamic>> Function() load,
  ) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(namespace) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      throw const FormatException('无效的投屏设备');
    }
    final key = '$namespace|$id', cached = _values[key];
    if (cached != null && now().isBefore(cached.expires)) return cached.secret;
    if (_pending[key] case final future?) return future;
    final generation = _generation;
    final future = () async {
      final proof = await load();
      final secret = proof['secret'], expiry = proof['expires'];
      if (proof['namespace'] != namespace ||
          secret is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(secret) ||
          expiry is! int ||
          expiry <= now().millisecondsSinceEpoch ||
          generation != _generation) {
        throw const FormatException('电视授权已失效');
      }
      final deadline = DateTime.fromMillisecondsSinceEpoch(expiry);
      final limit = now().add(const Duration(minutes: 5));
      _values[key] = (
        secret: secret,
        expires: deadline.isBefore(limit) ? deadline : limit,
      );
      return secret;
    }();
    _pending[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_pending[key], future)) _pending.remove(key);
    }
  }
}
