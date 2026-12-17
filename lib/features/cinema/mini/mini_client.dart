import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import '../cinema_original_engine.dart';
import '../cinema_original_match.dart';
import '../cinema_original_stream_view.dart' show OriginalSupplyTooSlow;
import '../cinema_video_metadata.dart' show CinemaVideoMetadata;
import 'mini_wire.dart';
import 'mini_output.dart';
import '../cinema_tv_media_policy.dart';

const miniModes = <String, String>{
  'auto': '自动',
  'remux': '原画转封装 · 兼容音频',
  'hevc': '4K 兼容转码',
  'hd': '1080p 流畅转码',
  'local': '仅电视播放',
};

String? miniRetryMode(String? mode, {required bool decoder}) => switch (mode) {
  'direct' when !decoder => 'remux',
  'direct' || 'remux' => 'hevc',
  'hevc' => 'hd',
  _ => null,
};

/// The TV keeps its normal player and controls. Only the source of its
/// loopback stream changes, so the original engine never needs a LAN port.
class CinemaMiniClient extends ChangeNotifier {
  CinemaMiniClient({bool loopback = false}) : _loopback = loopback;
  static final instance = CinemaMiniClient();
  final bool _loopback;
  MiniAuth? _auth;
  Uri? _host;
  String _epoch = '';
  Timer? _expiry;
  final _sessions = <_RemoteSession>{};
  bool get connected => _host != null;

  bool enabled(Object? preference) => connected && preference != 'local';
  int rank(int compatibility, Object? preference) =>
      compatibility < 0 && enabled(preference) ? 2 : compatibility;
  String outputMode(int compatibility, Object? preference) {
    if (preference is String && const {'hd', 'hevc'}.contains(preference)) {
      return preference;
    }
    if (compatibility < 0) return 'hevc';
    return preference == 'remux' ? 'remux' : 'direct';
  }

  void bind(String id, String namespace, String secret) {
    reset();
    _auth = MiniAuth(id, namespace, secret);
  }

  void reset() {
    _auth = null;
    _disconnect();
  }

  void _disconnect() {
    _expiry?.cancel();
    if (_host == null) return;
    _host = null;
    _epoch = '';
    for (final s in _sessions.toList()) {
      unawaited(s.close());
    }
    notifyListeners();
  }

  Future<void> attach(
    HttpRequest request,
    Future<bool> Function() sameAccount,
  ) async {
    final auth = _auth;
    final ip = request.connectionInfo?.remoteAddress.address ?? '';
    if (auth == null ||
        request.method != 'POST' ||
        request.uri.path != '/mini/attach' ||
        request.headers.value('X-Naku-TV') != auth.id ||
        !(_loopback ? ip == '127.0.0.1' : miniLan(ip))) {
      throw const FormatException();
    }
    final msg = auth.read('/mini/attach', await miniText(request));
    final epoch = msg['epoch'], port = msg['port'];
    if (!miniValidId(epoch) ||
        port is! int ||
        port < 1 ||
        port > 65535 ||
        !await sameAccount() ||
        !identical(_auth, auth)) {
      throw const FormatException();
    }
    final host = Uri(scheme: 'http', host: ip, port: port);
    if (_host != null && (_epoch != epoch || _host != host)) {
      if (_sessions.isNotEmpty || _host!.host != ip) {
        throw const FormatException();
      }
      _disconnect();
    }
    final first = _host == null;
    _host = host;
    _epoch = epoch;
    _expiry?.cancel();
    _expiry = Timer(const Duration(seconds: 45), _disconnect);
    auth.reply(request, msg, {'ok': true});
    if (first) notifyListeners();
  }

  Future<OriginalStream?> open(
    OriginalSelection selection,
    CancelToken cancel,
    ValueChanged<OriginalStartupPhase> stage, {
    String mode = 'direct',
    bool sharedOnly = false,
    bool pinned = false,
    Duration position = Duration.zero,
  }) async {
    final host = _host, auth = _auth;
    if (host == null || auth == null || cancel.isCancelled) return null;
    late final _RemoteSession session;
    session = _RemoteSession(
      auth,
      host,
      _epoch,
      () => _sessions.remove(session),
    );
    _sessions.add(session);
    bool handedOff = false;
    unawaited(
      cancel.whenCancel.then((_) {
        if (!handedOff) unawaited(session.close());
      }),
    );
    try {
      final stream = await session.open(
        selection,
        mode,
        stage,
        position,
        pinned,
        sharedOnly,
      );
      if (cancel.isCancelled || session.closed) throw const FormatException();
      handedOff = true;
      return stream;
    } on _NoVideo catch (error) {
      // An authenticated, negative result is specific to this candidate.
      // Let the original race move to its next same-episode alternative.
      final failure = error.failure;
      if (failure != null) throw failure;
      if (mode == 'direct') throw const FormatException('服务器未能读到此版本');
      return null;
    } catch (_) {
      // A dead server must never disable stand-alone playback.
      if (!sharedOnly &&
          session.transportFailed &&
          !cancel.isCancelled &&
          _epoch == session.epoch) {
        _disconnect();
      }
      return null;
    } finally {
      if (!handedOff) unawaited(session.close());
    }
  }

  @override
  void dispose() {
    reset();
    super.dispose();
  }
}

class _NoVideo implements Exception {
  const _NoVideo([this.failure]);
  final Exception? failure;

  factory _NoVideo.fromCheck(MiniMap row) => _NoVideo(switch (row) {
    {'reason': 'supply', 'bytes': int bytes, 'readMs': int ms, 'rate': num rate}
        when bytes >= 0 && ms > 0 && rate.isFinite && rate > 0 =>
      OriginalSupplyTooSlow(bytes, Duration(milliseconds: ms), rate.toDouble()),
    {
      'reason': 'format',
      'width': int width,
      'height': int height,
      'codec': String codec,
    } =>
      OriginalVideoRejected(CinemaVideoMetadata(width, height, codec)),
    {'reason': 'timeout'} => TimeoutException('服务器读取原画超时'),
    {'reason': 'socket'} => const SocketException('服务器无法连接视频节点'),
    {'reason': 'stream-response'} => const HttpException('服务器未能读取视频响应'),
    // Older servers and local transcoder failures retain local fallback.
    _ => null,
  });
}

class _RemoteSession {
  _RemoteSession(this.auth, this.host, this.epoch, this.release);
  final MiniAuth auth;
  final Uri host;
  final String epoch;
  final VoidCallback release;
  final id = miniId(), token = miniId();
  final control = miniHttp(), media = miniHttp();
  bool closed = false, transportFailed = false;
  Timer? timer;
  HttpServer? local;
  int _requests = 0, _bytes = 0, _pending = 0;
  final _idle = Stopwatch()..start();
  bool _slowIndex = false, _checkingIndex = false;
  int _nextIndexCheck = 0;

  // The player asks only while waiting for a first frame in the foreground.
  // Prepared standbys and playing streams keep the ordinary 18 s heartbeat.
  bool _decoderIndex() {
    if (closed || _pending == 0) return false;
    if (!_checkingIndex && miniNow >= _nextIndexCheck) {
      unawaited(_refreshIndex(_requests));
    }
    return _slowIndex;
  }

  Future<void> _refreshIndex(int request) async {
    _checkingIndex = true;
    _nextIndexCheck = miniNow + 500;
    try {
      final row = await _call('check');
      if (!closed && request == _requests && _pending > 0) {
        _slowIndex = row['slowIndex'] == true;
      }
    } catch (_) {
      // A missed diagnostic must not close the playing media connection.
      _slowIndex = false;
    } finally {
      _checkingIndex = false;
    }
  }

  Future<MiniMap> _call(String path, [MiniMap? values]) async {
    if (closed) throw const FormatException();
    try {
      return await auth
          .send(control, host, '/mini/$path', {
            'epoch': epoch,
            'session': id,
            ...?values,
          })
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      transportFailed = true;
      rethrow;
    }
  }

  Future<OriginalStream> open(
    OriginalSelection selection,
    String mode,
    ValueChanged<OriginalStartupPhase> stage,
    Duration position,
    bool pinned,
    bool sharedOnly,
  ) async {
    final reply = await _call('open', {
      if (pinned) 'pinned': true,
      if (sharedOnly) 'sharedOnly': true,
      'selection': miniSelection(selection),
      'limits': {
        for (final name in MiniOutputPolicy.codecs)
          if (CinemaTVMediaEnvironment.instance.sizeFor(name) case final size?)
            name: [size.width, size.height],
      },
      'mode': mode,
      'position': position.inMilliseconds,
    });
    if (reply['ok'] != true) throw const FormatException();
    final watch = Stopwatch()..start();
    OriginalStartupPhase? reported;
    while (!closed && watch.elapsed < const Duration(seconds: 56)) {
      final row = await _call('check');
      final current = OriginalStartupPhase.values[row['stage']];
      if (current != reported) {
        reported = current;
        stage(current);
      }
      if (row['failed'] == true) throw _NoVideo.fromCheck(row);
      if (row['ready'] != true) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        continue;
      }
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (closed) {
        await server.close(force: true);
        throw const FormatException();
      }
      local = server;
      final output = row['mode'] as String;
      final direct = output == 'direct';
      final file = OriginalFile(row['id'], row['file'], row['length']);
      final name = direct
          ? (file.path.toLowerCase().endsWith('.mp4')
                ? 'video.mp4'
                : 'video.mkv')
          : 'index.m3u8';
      final url = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
        path: '/$token/$name',
      );
      server.listen(
        (r) => unawaited(
          miniServe(r, () async {
            final parts = r.uri.pathSegments;
            if (closed ||
                parts.length != 2 ||
                parts.first != token ||
                !{'HEAD', 'GET'}.contains(r.method)) {
              throw const FormatException();
            }
            final asset = direct && parts.last == name ? 'source' : parts.last;
            if (!miniAsset(asset) || direct != (asset == 'source')) {
              throw const FormatException();
            }
            final path = '/media/$id/$asset';
            final upstream = await media.openUrl(r.method, host.resolve(path));
            upstream.headers.set('X-Naku-TV', auth.id);
            upstream.headers.set(
              'X-Naku-Proof',
              auth.seal(path, {
                'epoch': epoch,
                'method': r.method,
                'range': miniRange(r),
              }),
            );
            if (_pending++ == 0) _idle.reset();
            _requests++;
            try {
              await miniPipe(
                r,
                upstream,
                onBytes: (n) {
                  _bytes += n;
                  _idle.reset();
                },
              );
            } finally {
              if (--_pending == 0) _slowIndex = false;
            }
          }),
        ),
      );
      timer = Timer.periodic(const Duration(seconds: 18), (_) {
        unawaited(_heartbeat());
      });
      return OriginalStream(
        url,
        const {},
        file,
        close,
        miniMode: output,
        miniSharedInput: direct && row['sharedInput'] == true,
        miniSlowIndex: direct && name == 'video.mkv' && row['slowIndex'] is bool
            ? _decoderIndex
            : null,
        miniRead: () => (
          requests: _requests,
          bytes: _bytes,
          pending: _pending,
          idle: _idle.elapsed,
        ),
        miniOffset: direct ? null : Duration(milliseconds: row['offset'] ?? 0),
        containerDuration: row['duration'] == null
            ? null
            : Duration(milliseconds: row['duration']),
        startup: (
          confirmed4K: row['uhd'] == true && output != 'hd',
          mediaBytes: row['bytes'],
          mediaMbps: (row['rate'] as num?)?.toDouble(),
          readTime: Duration(milliseconds: row['readMs']),
          readyTime: watch.elapsed,
        ),
      );
    }
    throw _NoVideo();
  }

  // A brief loss of the control socket must not tear down a playing stream.
  // Retry only network timeouts and socket failures within the 60s lease.
  // An explicit refusal or invalid response still closes the session at once.
  Future<void> _heartbeat() async {
    for (var attempt = 0; !closed && attempt < 2; attempt++) {
      try {
        await _call('check');
        return;
      } catch (error) {
        if (closed) return;
        if (attempt == 0 &&
            (error is TimeoutException || error is SocketException)) {
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        await close();
      }
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    timer?.cancel();
    release();
    control.close(force: true);
    media.close(force: true);
    await local?.close(force: true);
    final client = miniHttp();
    try {
      await auth
          .send(client, host, '/mini/close', {'session': id, 'epoch': epoch})
          .timeout(const Duration(seconds: 2));
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }
}
