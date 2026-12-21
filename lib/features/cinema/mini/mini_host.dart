import '../cinema_archive_index.dart';
import '../cinema_archive_media.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../cinema_nas_media.dart';
import '../cinema_original_engine.dart';
import '../cinema_original_match.dart';
import '../cinema_original_stream_view.dart' show OriginalSupplyTooSlow;
import 'mini_hls.dart';
import 'mini_output.dart';
import 'mini_wire.dart';

typedef MiniOpener =
    Future<OriginalStream> Function(
      OriginalSelection,
      CancelToken,
      ValueChanged<OriginalStartupPhase>,
    );

class _Peer {
  _Peer(this.id, this.address);
  final String id;
  final Uri address;
  MiniAuth? auth;
  int expires = 0, seen = 0, retry = 0;
  bool busy = false, advertised = true;
  bool get live => auth != null && seen > miniNow - 45000 && expires > miniNow;
}

// Direct playback and a compatibility window can briefly overlap. The last
// consumer owns the close, regardless of which output wins or is cancelled.
class _MiniInput {
  _MiniInput(this.stream);
  final OriginalStream stream;
  int users = 1;
  Future<void> release() async {
    if (--users == 0) await stream.close();
  }
}

class _Lease {
  _Lease(
    this.peer,
    this.selection,
    this.mode,
    this.position,
    this.pinned,
    this.policy,
  );
  final MiniOutputPolicy policy;
  final bool pinned;
  final Duration position;
  final _Peer peer;
  final OriginalSelection selection;
  String mode;
  final cancel = CancelToken();
  final client = miniHttp();
  OriginalStartupPhase stage = OriginalStartupPhase.startingEngine;
  _MiniInput? input;
  OriginalStream? get stream => input?.stream;
  MiniHlsSession? hls;
  int touched = miniNow;
  bool ready = false;
  bool confirmedRange = false;
  MiniMap? failure;
  bool get failed => failure != null;
  Future<void> close() async {
    if (cancel.isCancelled) return;
    cancel.cancel();
    client.close(force: true);
    try {
      await hls?.close();
    } finally {
      await input?.release();
    }
  }
}

// Never send the underlying error text. A reader or encoder error can include
// authenticated playback URLs or paths on the host.
MiniMap _readFailure(Object error) => switch (error) {
  OriginalSupplyTooSlow() => {
    'reason': 'supply',
    'bytes': error.bytes,
    'readMs': error.elapsed.inMilliseconds,
    'rate': error.requiredMbps,
  },
  OriginalVideoRejected() => {
    'reason': 'format',
    'width': error.video.width,
    'height': error.video.height,
    'codec': switch (error.video.codec.toUpperCase()) {
      'HEVC' ||
      'H.265' ||
      'H.264' ||
      'AVC' ||
      'AV1' ||
      'VP9' => error.video.codec.toUpperCase(),
      _ => 'unknown',
    },
  },
  TimeoutException() => {'reason': 'timeout'},
  SocketException() => {'reason': 'socket'},
  HttpException() => {'reason': 'stream-response'},
  _ => {'reason': 'payload'},
};

class MiniHostController extends ChangeNotifier {
  MiniHostController({
    CinemaNASClient? nas,
    @visibleForTesting MiniOpener? openMedia,
    @visibleForTesting String? ffmpeg,
    @visibleForTesting bool loopback = false,
  }) : _nas = nas ?? CinemaNASClient(),
       _openMedia = openMedia,
       _loopback = loopback,
       _ffmpeg = ffmpeg;
  static const _channel = MethodChannel('naku/mini-discovery');
  final CinemaNASClient _nas;
  final MiniOpener? _openMedia;
  final String? _ffmpeg;
  final bool _loopback;
  final _peers = <String, _Peer>{};
  final _leases = <String, _Lease>{};
  String _namespace = '', _epoch = '';
  HttpServer? _server;
  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;
  bool get running => _server != null;
  int get televisionCount => _peers.values.where((p) => p.live).length;
  int get streamCount => _leases.values.where((s) => s.ready).length;
  String? get playingTitle => _leases.values
      .where((s) => s.ready)
      .lastOrNull
      ?.selection
      .matches
      .work
      .names
      .first;
  String get status {
    if (!running) return '服务已暂停';
    final active = _leases.values.where((s) => s.ready).lastOrNull;
    if (active != null) {
      return switch (active.mode) {
        'remux' => '原速传输 · 音频转换',
        'hevc' => '硬件转码 · HEVC',
        'hd' => '硬件转码 · 1080p',
        _ => '原画直送',
      };
    }
    if (_leases.values.any((s) => !s.failed)) return '正在准备影片';
    if (televisionCount > 0) return '电视已连接';
    if (_peers.values.any((p) => p.retry > miniNow && p.auth == null)) {
      return '请确认电视登录了同一 NAS 账号';
    }
    if (_peers.isNotEmpty) return '正在核对电视的 NAS 账号';
    return '等待同一网络下的电视';
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start(String namespace) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(namespace) || _disposed) {
      throw const FormatException();
    }
    if (running && namespace == _namespace) return;
    final cleanup = stop();
    final gen = _generation;
    await cleanup;
    if (_disposed || gen != _generation) return;
    final http = await HttpServer.bind(
      _loopback ? InternetAddress.loopbackIPv4 : InternetAddress.anyIPv4,
      0,
    );
    if (_disposed || gen != _generation) {
      await http.close(force: true);
      return;
    }
    _server = http;
    http.idleTimeout = const Duration(seconds: 25);
    _namespace = namespace;
    _epoch = miniId();
    http.listen((r) => unawaited(miniServe(r, () => _handle(r, gen))));
    _channel.setMethodCallHandler((call) async {
      if (gen != _generation || call.arguments is! Map) return;
      final data = Map<String, dynamic>.from(call.arguments as Map);
      if (call.method == 'found') discover(data);
      if (call.method == 'lost') {
        final p = _peers[data['id']];
        if (p != null) {
          p.advertised = false;
          if (!p.live) _peers.remove(p.id);
        }
      }
    });
    _timer = Timer.periodic(const Duration(seconds: 12), (_) => _tick());
    try {
      if (!_loopback) await _channel.invokeMethod<void>('start');
    } catch (_) {
      if (gen == _generation) await stop();
      rethrow;
    }
    _changed();
  }

  void discover(MiniMap data) {
    final id = data['id'], host = data['host'], port = data['port'];
    if (!running ||
        !miniValidId(id) ||
        host is! String ||
        !(_loopback ? host == '127.0.0.1' : miniLan(host)) ||
        port is! int ||
        port < 1 ||
        port > 65535 ||
        (_peers.length >= 16 && !_peers.containsKey(id))) {
      return;
    }
    final address = Uri(scheme: 'http', host: host, port: port);
    final current = _peers[id];
    if (current != null && (current.address == address || current.live)) {
      if (current.address == address) current.advertised = true;
      return;
    }
    final p = _peers[id] = _Peer(id, address);
    unawaited(_attach(p));
  }

  Future<void> _attach(_Peer p) async {
    if (p.busy || !running || p.retry > miniNow) return;
    p.busy = true;
    final client = miniHttp();
    bool valid() => running && identical(_peers[p.id], p);
    try {
      if (p.expires <= miniNow || p.auth == null) {
        final row = await _nas
            .call('castSecret', {'namespace': _namespace, 'id': p.id})
            .timeout(const Duration(seconds: 15));
        if (!valid() ||
            row['namespace'] != _namespace ||
            row['expires'] is! int ||
            row['expires'] <= miniNow) {
          throw const FormatException();
        }
        p.auth = MiniAuth(p.id, _namespace, row['secret']);
        p.expires = row['expires'];
      }
      final ack = await p.auth!
          .send(client, p.address, '/mini/attach', {
            'epoch': _epoch,
            'port': _server!.port,
          })
          .timeout(const Duration(seconds: 5));
      if (valid() && ack['ok'] == true) {
        p.seen = miniNow;
        _changed();
      }
    } catch (_) {
      if (valid()) p.retry = miniNow + (p.auth == null ? 30000 : 5000);
    } finally {
      p.busy = false;
      client.close(force: true);
    }
  }

  void _tick() {
    _peers.removeWhere((_, p) => !p.advertised && !p.live);
    for (final p in _peers.values) {
      unawaited(_attach(p));
    }
    for (final entry in _leases.entries.toList()) {
      final s = entry.value;
      if (!s.peer.live || s.touched < miniNow - 60000) {
        unawaited(_drop(entry.key));
      }
    }
    _changed();
  }

  Future<void> _handle(HttpRequest request, int gen) async {
    final p = _peers[request.headers.value('X-Naku-TV')];
    if (p == null ||
        !p.live ||
        gen != _generation ||
        request.connectionInfo?.remoteAddress.address != p.address.host) {
      throw const FormatException();
    }
    final path = request.uri.path;
    final auth = p.auth!;
    if (request.method == 'POST') {
      final msg = auth.read(path, await miniText(request));
      final id = msg['session'];
      if (!miniValidId(id) ||
          msg['epoch'] != _epoch ||
          gen != _generation ||
          !p.live) {
        throw const FormatException();
      }
      if (path == '/mini/open') {
        if (_leases.length >= 4 ||
            _leases.containsKey(id) ||
            _leases.values.where((s) => s.peer == p).length >= 3) {
          throw const FormatException();
        }
        final mode = msg['mode'];
        if (!const {'direct', 'remux', 'hevc', 'hd'}.contains(mode)) {
          throw const FormatException();
        }
        final offset = msg['position'] ?? 0;
        if (offset is! int || offset < 0 || offset > 86400000) {
          throw const FormatException();
        }
        final s = _leases[id] = _Lease(
          p,
          miniReadSelection(msg['selection']),
          mode,
          Duration(milliseconds: offset),
          msg['pinned'] == true,
          MiniOutputPolicy(msg['limits']),
        );
        unawaited(_prepare(s, sharedOnly: msg['sharedOnly'] == true));
        auth.reply(request, msg, {'ok': true});
        _changed();
        return;
      }
      final lease = _leases[id];
      if (lease == null || lease.peer != p) throw const FormatException();
      if (path == '/mini/close') {
        unawaited(_drop(id));
        auth.reply(request, msg, {'ok': true});
        return;
      }
      if (path != '/mini/check') throw const FormatException();
      lease.touched = miniNow;
      final stream = lease.stream, sample = stream?.startup;
      auth.reply(request, msg, {
        'stage': lease.stage.index,
        'failed': lease.failed,
        ...?lease.failure,
        'ready': lease.ready,
        'mode': lease.mode,
        if (lease.ready && stream != null) ...{
          if (lease.mode == 'direct') ...{
            'slowIndex': stream.slowDecoderIndex,
            'sharedInput': true,
          },
          'id': stream.file.id,
          'length': stream.file.length,
          'file': stream.file.path,
          'uhd': sample?.confirmed4K == true,
          'bytes': sample?.mediaBytes ?? 0,
          'rate': sample?.mediaMbps,
          'readMs': sample?.readTime.inMilliseconds ?? 0,
          'duration':
              ((stream.containerDuration ?? Duration.zero) > lease.position
                      ? stream.containerDuration
                      : lease.hls?.inputDuration)
                  ?.inMilliseconds,
          'offset': lease.position.inMilliseconds,
          'elapsedMs': sample?.readyTime.inMilliseconds ?? 0,
        },
      });
      return;
    }
    final parts = request.uri.pathSegments;
    if (!{'HEAD', 'GET'}.contains(request.method) ||
        parts.length != 3 ||
        parts.first != 'media' ||
        !miniAsset(parts.last)) {
      throw const FormatException();
    }
    final lease = _leases[parts[1]];
    if (lease == null || lease.peer != p || !lease.ready) {
      throw const FormatException();
    }
    final proof = auth.read(path, request.headers.value('X-Naku-Proof') ?? '');
    if (proof['epoch'] != _epoch ||
        proof['method'] != request.method ||
        proof['range'] != miniRange(request)) {
      throw const FormatException();
    }
    lease.touched = miniNow;
    if (lease.hls != null) {
      await lease.hls!.serve(request, parts.last);
    } else {
      if (parts.last != 'source') throw const FormatException();
      final range = miniRange(request);
      final start = RegExp(r'^bytes=(\d+)-').firstMatch(range)?.group(1);
      await miniPipe(
        request,
        await lease.client.openUrl(request.method, lease.stream!.url),
        onBytes:
            start == null || request.method != 'GET' || lease.confirmedRange
            ? null
            : (count) {
                // Content-Length alone does not establish random access.
                if (count <= 0 ||
                    lease.confirmedRange ||
                    request.response.statusCode != HttpStatus.partialContent) {
                  return;
                }
                final reply = request.response.headers.value('content-range');
                lease.confirmedRange =
                    reply != null &&
                    reply.startsWith('bytes $start-') &&
                    reply.endsWith('/${lease.stream!.file.length}');
              },
      );
    }
  }

  _MiniInput? _reuseDirectInput(_Lease next, {required bool sharedOnly}) {
    if (next.mode == 'direct') return null;
    // A torrent hash can represent a full season. Bind the entire selection,
    // including episode and broadcast identity, and the authenticated TV.
    final identity = jsonEncode(miniSelection(next.selection));
    for (final active in _leases.values) {
      if (!active.ready ||
          active.cancel.isCancelled ||
          active.mode != 'direct' ||
          !identical(active.peer, next.peer) ||
          // A speculative companion must open at exactly the original offset.
          // Recovery can also resume a different offset on a seekable input.
          (active.position != next.position &&
              (sharedOnly ||
                  !active.confirmedRange ||
                  next.position <= Duration.zero ||
                  active.stream?.slowDecoderIndex != false ||
                  (active.stream?.file.length ?? 0) <= 0 ||
                  (active.stream?.containerDuration != null &&
                      next.position >= active.stream!.containerDuration!))) ||
          identity != jsonEncode(miniSelection(active.selection))) {
        continue;
      }
      final input = active.input;
      if (input != null) {
        input.users++;
        return input;
      }
    }
    return null;
  }

  Future<void> _prepare(_Lease s, {required bool sharedOnly}) async {
    final engine = CinemaOriginalEngine.instance;
    void stage(OriginalStartupPhase phase) {
      s.stage = phase;
    }

    try {
      var selection = s.selection;
      final shared = s.input = _reuseDirectInput(s, sharedOnly: sharedOnly);
      if (sharedOnly && shared == null) throw const FormatException();
      if (shared == null &&
          selection.edition.transport == OriginalTransport.archive) {
        final scope = selection.matches.work;
        final id = selection.edition.online!.uri.pathSegments[1];
        final metadata = await loadCinemaArchiveJson(
          Uri.https('archive.org', '/metadata/$id'),
        );
        if (s.cancel.isCancelled) return;
        final media = archiveOriginals(scope, id, metadata)
            .where(
              (e) =>
                  e.hash == selection.edition.hash &&
                  e.size == selection.edition.size,
            )
            .singleOrNull;
        if (media == null) throw const FormatException('公开文件与选集不匹配');
        selection = (matches: OriginalMatches(scope, [media]), edition: media);
      }
      final stream =
          shared?.stream ??
          (_openMedia != null
              ? await _openMedia(selection, s.cancel, stage)
              : (await engine.openPlayable(
                  selection,
                  cancel: s.cancel,
                  resumeAt: s.position,
                  budget: const Duration(seconds: 25),
                  minimumReadBudget: const Duration(seconds: 14),
                  progressGrace: const Duration(seconds: 8),
                  measurePayload: true,
                  allowSlow: s.pinned,
                  acceptsVideo: (v) => v.width >= 3840 || v.height >= 2160,
                  onStage: stage,
                )).stream);
      if (s.cancel.isCancelled) {
        if (shared == null) await stream.close();
        return;
      }
      s.input ??= _MiniInput(stream);
      if (shared != null) stage(OriginalStartupPhase.openingVideo);
      if (stream.url.scheme != 'http' ||
          stream.url.host != '127.0.0.1' ||
          !stream.url.hasPort) {
        throw const FormatException();
      }
      s.mode = s.policy.decide(
        s.mode,
        engine.measured(selection.matches, selection.edition),
      );
      if (s.mode != 'direct') {
        final hls = await MiniHlsSession.start(
          origin: stream.url,
          directory: Directory.systemTemp,
          mode: s.mode,
          position: s.position,
          executable: _ffmpeg,
          isCancelled: () => s.cancel.isCancelled,
        );
        if (s.cancel.isCancelled) {
          await hls.close();
          return;
        }
        s.hls = hls;
      }
      s.ready = true;
    } catch (error) {
      s.failure = s.stream == null ? _readFailure(error) : {'reason': 'output'};
      await s.close();
    } finally {
      _changed();
    }
  }

  Future<void> _drop(String id) async {
    final s = _leases.remove(id);
    if (s != null) {
      _changed();
      await s.close();
    }
  }

  Future<void> stop() async {
    _generation++;
    _timer?.cancel();
    _timer = null;
    final server = _server;
    _server = null;
    final leases = _leases.values.toList();
    _leases.clear();
    _namespace = _epoch = '';
    _peers.clear();
    if (server != null) {
      _channel.setMethodCallHandler(null);
      if (!_loopback) {
        unawaited(
          _channel.invokeMethod<void>('stop').catchError((Object _) {}),
        );
      }
      await server.close(force: true);
    }
    await Future.wait(leases.map((s) => s.close()));
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
