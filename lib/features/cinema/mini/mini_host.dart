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
import '../cinema_cloud_index.dart';
import '../cinema_cloud_quark.dart' show QuarkFile;
import 'mini_cloud_directory.dart';
import '../cinema_caption_translation.dart';
import 'mini_output.dart';
import 'mini_wire.dart';
import 'mini_supply.dart';

typedef MiniOpener =
    Future<OriginalStream> Function(
      OriginalSelection,
      CancelToken,
      ValueChanged<OriginalStartupPhase>,
    );

// Match desktop handoff for verified, ordinary-size Quark encodes. Keep
// sustained sampling for unverified or disc-size automatic candidates.
bool miniAllowSlowStart(OriginalEdition edition, {required bool pinned}) =>
    pinned ||
    (edition.transport == OriginalTransport.cloud &&
        originalQuarkQuickStart(edition));

// Check the opened track again. A grant for one disc encode cannot be
// reused for a provider replacement with a different frame size.
bool miniAcceptsFrame(OriginalEdition edition, int width, int height) {
  final source = edition.online;
  if (edition.transport != OriginalTransport.cloud) {
    return edition.acceptsOriginalFrame(width, height);
  }
  if (source?.supplemental == true) {
    return cinemaVerifiedQuarkSupplement(source?.cloud, width, height);
  }
  if (edition.bluRay1080) {
    return source?.cloud?.verifiedSize == '$width×$height' &&
        edition.acceptsOriginalFrame(width, height);
  }
  return QuarkFile.isOriginalFrame(width, height);
}

String _quarkFilename(OriginalEdition edition, String path, bool uhd) {
  final suffix = path.split('.').last.toLowerCase();
  final ext = const {'mp4', 'mkv', 'mov', 'm4v'}.contains(suffix) ? suffix : 'mkv';
  final quality = edition.bluRay1080 ? 'BluRay-1080p' : uhd ? '4K' : 'Original';
  return 'Quark-$quality.$ext';
}

class _Peer {
  _Peer(this.id, this.address);
  final String id;
  final Uri address;
  MiniAuth? auth;
  int expires = 0, seen = 0, retry = 0;
  bool busy = false, advertised = true;
  Timer? pendingRetry;
  int discoveryRetries = 0;
  void cancelRetry() {
    pendingRetry?.cancel();
    pendingRetry = null;
  }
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
    this.releaseGrant,
  );
  final void Function()? releaseGrant;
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
  int sentBytes = 0;
  int? firstMediaRequestMs, firstMediaReplyMs;
  final started = Stopwatch()..start();
  MiniMap? failure;
  OriginalMiniStartup? startup;
  bool get failed => failure != null;
  // Coalesce observers of this lease. Ready, phase change, failure and
  // cancellation all wake a pending check without polling the media reader.
  Completer<void>? _changed;
  void signal() {
    _changed?.complete();
    _changed = null;
  }

  Future<void> waitForChange(int observed) async {
    if (ready || failed || cancel.isCancelled || stage.index != observed) return;
    final wait = _changed ??= Completer<void>();
    await wait.future.timeout(const Duration(milliseconds: 750), onTimeout: () {});
  }
  Future<void> close() async {
    if (cancel.isCancelled) return;
    cancel.cancel();
    signal();
    releaseGrant?.call();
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
  OriginalReadDeadline() || TimeoutException() => {'reason': 'timeout'},
  SocketException() => {'reason': 'socket'},
  HttpException() => {'reason': 'stream-response'},
  _ => {'reason': 'payload'},
};

MiniMap miniStartupFields(OriginalMiniStartup? data, Object? reason) => {
  if (data != null) ...{
    'startupPhase': data.phase,
    'startupHeadBytes': data.headBytes,
    'startupRetries': data.retries,
    'startupRenewals': data.renewals,
    if (reason == 'stream-response' && data.exhausted)
      'recoveryExhausted': true,
  },
};

class MiniHostController extends ChangeNotifier {
  MiniHostController({
    CinemaNASClient? nas,
    CinemaCloudIndex? cloudIndex,
    @visibleForTesting MiniOpener? openMedia,
    @visibleForTesting String? ffmpeg,
    @visibleForTesting bool loopback = false,
  }) : _nas = nas ?? CinemaNASClient(),
       _cloud = MiniCloudDirectory(
         cloudIndex ?? CinemaCloudIndex.instance,
         report: debugPrint,
         translateBatch: _translateCaptions,
       ),
       _openMedia = openMedia,
       _loopback = loopback,
       _ffmpeg = ffmpeg;
  // On a cold launch the installed model can report ready before its
  // first session can dispatch a batch. Retry once only for this channel's
  // translation error and only if the model is still installed.
  static Future<List<String>?> _translateCaptions(List<String> lines) async {
    try {
      return await CinemaCaptionTranslation.translateBatch(lines);
    } on PlatformException catch (error) {
      if (error.code != 'translation' || !await CinemaCaptionTranslation.available()) {
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      return CinemaCaptionTranslation.translateBatch(lines);
    }
  }

  static const _channel = MethodChannel('naku/mini-discovery');
  final CinemaNASClient _nas;
  final MiniCloudDirectory _cloud;
  int _cloudGeneration = 0;
  void refreshCloudAccess({bool revoke = true}) {
    final revision = ++_cloudGeneration;
    _cloud.clear();
    for (final entry in _leases.entries.toList()) {
      if (revoke && entry.value.selection.edition.transport == OriginalTransport.cloud) {
        unawaited(_drop(entry.key));
      }
    }
    if (!running) return;
    unawaited(_cloud.configure().then((_) {
      if (!running || revision != _cloudGeneration) return;
      for (final peer in _peers.values) {
        unawaited(_attach(peer));
      }
    }));
  }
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
  String? get readout {
    final active = _leases.values.where((s) =>
        s.ready && s.mode == 'direct' && s.sentBytes > 0 && !s.failed).toList();
    if (active.length != 1) return null;
    final stream = active.single.stream;
    return stream == null ? null :
        miniSupplyLabel(stream.miniAheadBytes, stream.miniReadState);
  }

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
    if (_peers.values.any((p) => p.retry > miniNow && p.auth == null && p.pendingRetry == null)) {
      return '请确认电视登录了同一 NAS 账号';
    }
    if (_peers.isNotEmpty) return '正在核对电视的 NAS 账号';
    return '等待同一网络下的电视';
  }

  bool _protectingSession = false;

  void _changed() {
    // The installer may prepare an update, but must not stop an opening,
    // playing or paused TV stream. Old/test hosts need no update channel.
    final busy = _leases.isNotEmpty;
    if (!_loopback && busy != _protectingSession) {
      _protectingSession = busy;
      unawaited(const MethodChannel('naku/updater')
          .invokeMethod<void>('playbackSession',
              {'id': 'mini-media', 'active': busy})
          .catchError((Object _) {}));
    }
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
    if (!_loopback || !identical(_cloud.index, CinemaCloudIndex.instance)) {
      await _cloud.configure();
      if (_disposed || gen != _generation) return;
    }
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
          p.cancelRetry();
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
    current?.cancelRetry();
    final p = _peers[id] = _Peer(id, address);
    unawaited(_attach(p));
  }

  // Only initial discovery gets two early attempts. A generic NAS error
  // may represent a rejected credential, so never classify it by message.
  static const _discoveryDelays = [
    Duration(milliseconds: 700),
    Duration(seconds: 2),
  ];

  void _retryDiscovery(_Peer p, Object error) {
    if (!p.advertised || p.auth != null || p.seen != 0 ||
        p.discoveryRetries >= _discoveryDelays.length ||
        !(error is TimeoutException || error is SocketException ||
          (error is PlatformException && error.code == 'nas_transient'))) {
      return;
    }
    final delay = _discoveryDelays[p.discoveryRetries++];
    p.pendingRetry = Timer(delay, () {
      p.pendingRetry = null;
      if (!running || !p.advertised || !identical(_peers[p.id], p) ||
          p.auth != null || p.busy) {
        return;
      }
      p.retry = 0;
      unawaited(_attach(p));
    });
  }

  Future<void> _attach(_Peer p) async {
    if (p.busy || !running || p.pendingRetry != null || p.retry > miniNow) {
      return;
    }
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
        p.cancelRetry();
        p.expires = row['expires'];
      }
      final ack = await p.auth!
          .send(client, p.address, '/mini/attach', {
            'epoch': _epoch,
            'port': _server!.port,
            'version': const String.fromEnvironment('NAKU_MINI_VERSION', defaultValue: '6.1.5'),
            if (_cloud.enabled) 'quark': _cloudGeneration,
            if (_cloud.enabled) 'quarkQualities': 1,
          })
          .timeout(const Duration(seconds: 5));
      if (valid() && ack['ok'] == true) {
        p.seen = miniNow;
        _changed();
      }
    } catch (error) {
      if (valid()) {
        if (p.seen > 0) debugPrint('Mini attach failure=${error.runtimeType} '
            'contactMs=${miniNow - p.seen}');
        p.retry = miniNow + (p.auth == null ? 30000 : 5000);
        _retryDiscovery(p, error);
        _changed();
      }
    } finally {
      p.busy = false;
      client.close(force: true);
    }
  }

  void _tick() {
    _cloud.prune();
    _peers.removeWhere((_, p) => !p.advertised && !p.live);
    for (final p in _peers.values) {
      unawaited(_attach(p));
    }
    for (final entry in _leases.entries.toList()) {
      final s = entry.value;
      if (!s.peer.live || s.touched < miniNow - 60000) {
        final why = s.peer.expires <= miniNow ? 'expired'
            : !s.peer.live ? 'attach' : 'idle';
        debugPrint('Mini lease close=$why ready=${s.ready} '
            'contactMs=${miniNow - s.peer.seen} idleMs=${miniNow - s.touched}');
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
      if (path == '/mini/caption' || path == '/mini/translate') {
        final result = path == '/mini/caption'
            ? await _cloud.caption(p, msg)
            : await _cloud.translate(p, msg);
        if (!p.live || gen != _generation) throw const FormatException();
        auth.reply(request, msg, result);
        return;
      }
      if (path == '/mini/quark') {
        final result = await _cloud.query(p, msg);
        if (!p.live || gen != _generation) throw const FormatException();
        auth.reply(request, msg, result);
        return;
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
        final selection = msg.containsKey('ticket')
            ? _cloud.resolve(p, msg['ticket'], msg['hash'])
            : miniReadSelection(msg['selection']);
        if (selection == null) {
          debugPrint('Mini Quark open result=expired');
          auth.reply(request, msg, {'ok':false, 'expired':true});
          return;
        }
        final s = _leases[id] = _Lease(
          p,
          selection,
          mode,
          Duration(milliseconds: offset),
          msg['pinned'] == true || selection.edition.online?.supplemental == true,
          MiniOutputPolicy(msg['limits']),
          _cloud.retain(p, msg['ticket'], selection),
        );
        unawaited(_prepare(s, sharedOnly: msg['sharedOnly'] == true));
        auth.reply(request, msg, {'ok': true, 'stageWait': true});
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
      if (msg['waitStage'] case final int observed) {
        await lease.waitForChange(observed);
        if (gen != _generation || !p.live || !identical(p.auth, auth) ||
            !identical(_peers[p.id], p) || !identical(_leases[id], lease)) {
          throw const FormatException();
        }
      }
      // An active TV can keep its session alive when the reverse LAN
      // callback is unreliable. It checks the local NAS account again
      // before signing this heartbeat. Neither a media GET nor an invalid
      // control packet extends liveness or the absolute NAS grant.
      if (msg['present'] == true && lease.ready && !lease.failed &&
          identical(_peers[p.id], p) && identical(auth, p.auth)) {
        p.seen = miniNow;
      }
      lease.touched = miniNow;
      final stream = lease.stream, sample = stream?.startup;
      final edition = lease.selection.edition;
      final uhd = !edition.bluRay1080 && lease.mode != 'hd' && sample?.confirmed4K == true;
      auth.reply(request, msg, {
        'stage': lease.stage.index,
        'failed': lease.failed,
        ...?lease.failure,
        ...miniStartupFields(lease.startup, lease.failure?['reason']),
        'ready': lease.ready,
        'mode': lease.mode,
        if (lease.ready && stream != null) ...{
          if (lease.mode == 'direct') ...{
            'slowIndex': stream.slowDecoderIndex,
            'sharedInput': true,
            if (lease.selection.edition.transport == OriginalTransport.cloud)
              'aheadBytes': stream.miniAheadBytes,
            if (msg['present'] == true || msg['supply'] == true) if (stream.readActivity case final read?) ...{
              'ageMs': lease.started.elapsedMilliseconds,
              'readBytes': read.bytes,
              'sentBytes': lease.sentBytes,
              'reserveBytes': stream.miniDiskBytes,
              'reusedBytes': stream.miniReusedBytes,
              'readState': stream.miniReadState,
              'readLanes': stream.miniReadLanes,
              if (stream.firstPayloadMs != null) 'firstReadMs': stream.firstPayloadMs,
              if (lease.firstMediaReplyMs != null) 'firstServeMs': lease.firstMediaReplyMs,
              'idleMs': read.idle.inMilliseconds,
              'inFlight': read.pending,
            },
          },
          'id': stream.file.id,
          'length': stream.file.length,
          'servedLength': stream.servedLength,
          'file': edition.transport == OriginalTransport.cloud
              ? _quarkFilename(edition, stream.file.path, uhd)
              : stream.file.path,
          'uhd': uhd,
          'bytes': sample?.mediaBytes ?? 0,
          'rate': sample?.mediaMbps,
          'readMs': sample?.readTime.inMilliseconds ?? 0,
          'duration':
              ((stream.containerDuration ?? Duration.zero) > lease.position
                      ? stream.containerDuration
                      : lease.hls?.inputDuration)
                  ?.inMilliseconds,
          'offset': (lease.hls?.windowStart ?? lease.position).inMilliseconds,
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
      final uri = lease.stream!.url;
      // Only retry the same verified loopback object while this ticket and
      // the authenticated peer still own the stream. Never retry an HLS asset.
      final drive = lease.selection.edition.transport == OriginalTransport.cloud;
      if (drive && request.method == 'GET') {
        // Never start a disk reader for discovery or idle candidates.
        // The stream view also waits for the actual long media range.
        lease.stream!.enableMiniReserve(() async =>
            await _channel.invokeMethod<int>('reserveSpace') ?? -1);
        lease.firstMediaRequestMs ??= lease.started.elapsedMilliseconds;
      }
      await miniPipe(
        request,
        await lease.client.openUrl(request.method, uri),
        expectedLength: drive ? lease.stream!.servedLength : null,
        onRetry: (attempt, reason) => debugPrint(
          'Mini Quark media recover=$reason attempt=$attempt '
          'state=${lease.stream?.miniReadState}',
        ),
        reopen: !drive || request.method != 'GET' ? null : () {
          if (!p.live || lease.cancel.isCancelled ||
              !identical(_peers[p.id], p) || !identical(p.auth, auth) ||
              !identical(_leases[parts[1]], lease) || lease.stream?.url != uri) {
            throw const FormatException();
          }
          return lease.client.getUrl(uri);
        },
        onBytes: (count) {
                lease.sentBytes += count;
                if (count > 0 && request.method == 'GET' && lease.firstMediaRequestMs != null) {
                  lease.firstMediaReplyMs ??= lease.started.elapsedMilliseconds - lease.firstMediaRequestMs!;
                }
                if (start == null || request.method != 'GET') return;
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
                    reply.endsWith('/${lease.stream!.servedLength}');
              },
      );
    }
  }

  Future<_MiniInput?> _reuseDirectInput(_Lease next, {required bool sharedOnly}) async {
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
      if (input == null) continue;
      if (next.selection.edition.transport == OriginalTransport.cloud) {
        // An FFmpeg standby probes the tail, seeks, then reads in bursts.
        // Sharing the direct decoder's cursor would cancel its forward reader
        // mid-GET. Share only immutable data from this exact authorized file.
        if (next.releaseGrant == null ||
            !identical(active.selection.matches, next.selection.matches) ||
            !identical(active.selection.edition, next.selection.edition)) {
          continue;
        }
        input.users++;
        try {
          final fork = await input.stream.forkCloudSeek();
          if (fork == null) return null;
          debugPrint('Mini Quark output isolated reader mode=${next.mode}');
          return _MiniInput(fork);
        } on IOException {
          // A speculative fallback can be skipped. A selected one can
          // still open the file independently below.
          return null;
        } finally {
          await input.release();
        }
      }
      input.users++;
      return input;
    }
    return null;
  }

  Future<OriginalStream?> _forkCloudSeek(_Lease next) async {
    if (next.position <= Duration.zero || next.mode == 'direct' ||
        next.releaseGrant == null ||
        next.selection.edition.transport != OriginalTransport.cloud) return null;
    // Matching the grant object is stricter than matching a file name,
    // torrent hash or title. Never cross a login or an episode boundary.
    for (final active in _leases.values.toList()) {
      if (!active.ready || active.cancel.isCancelled || active.hls == null ||
          !identical(active.peer, next.peer) ||
          !identical(active.selection.matches, next.selection.matches) ||
          !identical(active.selection.edition, next.selection.edition) ||
          active.position == next.position) continue;
      final stream = active.stream!;
      final duration = stream.containerDuration ?? active.hls?.inputDuration;
      if (duration != null && next.position >= duration) continue;
      final progress = stream.readActivity;
      if (progress != null && progress.pending > 0 &&
          progress.idle > const Duration(seconds: 4)) continue;
      try {
        final fork = await stream.forkCloudSeek();
        if (fork != null) return fork;
      } on IOException {
        // Keep the independent cold-open path available.
      }
    }
    return null;
  }

  Future<void> _prepare(_Lease s, {required bool sharedOnly}) async {
    final engine = CinemaOriginalEngine.instance;
    final timer = Stopwatch()..start();
    void stage(OriginalStartupPhase phase) {
      if (s.stage == phase) return;
      s.stage = phase;
      s.signal();
    }

    try {
      var selection = s.selection;
      final shared = await _reuseDirectInput(s, sharedOnly: sharedOnly);
      if (s.cancel.isCancelled) {
        await shared?.release();
        return;
      }
      s.input = shared;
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
      final fork = shared == null && !sharedOnly
          ? await _forkCloudSeek(s) : null;
      if (s.cancel.isCancelled) {
        await fork?.close();
        return;
      }
      if (fork != null) {
        stage(OriginalStartupPhase.openingVideo);
        debugPrint('Mini Quark seek reused verified metadata');
      }
      final stream =
          shared?.stream ?? fork ??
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
                  miniStartup: (data) {
                    s.startup = data;
                    debugPrint('Mini Quark startup $data');
                  },
                  allowSlow: miniAllowSlowStart(
                    selection.edition,
                    pinned: s.pinned,
                  ),
                  acceptsVideo: (v) => s.policy.acceptsColor(v.dvProfile) &&
                      s.policy.acceptsTransfer(v) &&
                      miniAcceptsFrame(selection.edition, v.width, v.height),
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
      final metadata = engine.measured(selection.matches, selection.edition);
      final discovered = selection.edition.online?.cloud?.dvProfile;
      final measured = metadata?.dvProfile;
      // Contradictory container and lookup records are not permission to
      // strip the DV layer during remux. Move on to a compatible file.
      final profile = discovered != null && measured != null && discovered != measured
          ? 0 : measured ?? discovered;
      if (!s.policy.acceptsColor(profile)) {
        if (metadata != null) throw OriginalVideoRejected(metadata);
        throw const FormatException('当前设备不支持此色彩格式');
      }
      final sport = RegExp(r'(?:赛事直播|体育直播|足球联赛|篮球联赛|锦标赛|运动会|世界杯决赛|\b(?:UCL|NBA|F1|Formula 1|Premier League)\b)', caseSensitive: false);
      s.mode = s.policy.decide(s.mode, metadata,
          motion: selection.matches.work.names.any(sport.hasMatch),
          mbps: stream.startup?.mediaMbps);
      // P5 has no compatible base. Never discard the Dolby configuration
      // by sending it through the generic remux or VideoToolbox path.
      if (profile == 5 && s.mode != 'direct') {
        if (metadata != null) throw OriginalVideoRejected(metadata);
        throw const FormatException('此色彩格式需要原画直送');
      }
      if (s.mode != 'direct') {
        if (!sharedOnly && selection.edition.transport == OriginalTransport.cloud) {
          stream.enableMiniReserve(() async =>
              await _channel.invokeMethod<int>('reserveSpace') ?? -1);
        }
        final plan = s.policy.encode(s.mode, metadata);
        debugPrint('Mini output mode=${s.mode} inputFps=${metadata?.frameRate?.toStringAsFixed(3)} '
            'cadence=${plan.cadence ?? "keep"} main10=${plan.tenBit} '
            'audio=${plan.audio} copy=${plan.copyAudio} channels=${plan.channels}');
        final hls = await MiniHlsSession.start(
          plan: plan,
          standby: sharedOnly,
          origin: stream.url,
          directory: Directory.systemTemp,
          mode: s.mode,
          position: s.position,
          executable: _ffmpeg,
          isCancelled: () => s.cancel.isCancelled,
          // Leave time for the TV's 56s polling deadline. Only count
          // reads by this decoder, never a concurrent direct player.
          seekBudget: selection.edition.transport == OriginalTransport.cloud
              ? const Duration(seconds: 51) - timer.elapsed
              : null,
          // Cloud compatibility windows now have their own read counters,
          // even when sharing verified data with an active direct lease.
          seekProgressing: selection.edition.transport == OriginalTransport.cloud
              ? () {
                  final read = stream.readActivity;
                  return timer.elapsed < const Duration(seconds: 51) &&
                      read != null && read.bytes > 0 &&
                      read.idle < const Duration(seconds: 3);
                }
              : null,
        );
        if (s.cancel.isCancelled) {
          await hls.close();
          return;
        }
        s.hls = hls;
      }
      s.ready = true;
      s.signal();
    } catch (error) {
      if (s.stream != null && !s.cancel.isCancelled) {
        final read = s.stream!.readActivity;
        debugPrint('Mini output failed mode=${s.mode} type=${error.runtimeType} '
            'at=${s.position.inSeconds} bytes=${read?.bytes} '
            'idleMs=${read?.idle.inMilliseconds} pending=${read?.pending}');
      }
      if (!s.cancel.isCancelled && s.selection.edition.online?.cloud != null &&
          (s.stream == null || error is OriginalVideoRejected)) {
        _cloud.forgetFailed(s.peer, s.selection);
      }
      s.failure = s.stream == null ? _readFailure(error) : {'reason': 'output'};
      await s.close();
    } finally {
      if (s.selection.edition.transport == OriginalTransport.cloud) {
        final reason = s.ready ? 'ready' : s.failure?['reason'] ?? 'cancelled';
        debugPrint(
          'Mini Quark open result=$reason stage=${s.stage.name} mode=${s.mode} '
          'ms=${timer.elapsedMilliseconds} pinned=${s.pinned} '
          'quick=${originalQuarkQuickStart(s.selection.edition)} '
          'bytes=${s.stream?.startup?.mediaBytes ?? 0}',
        );
      }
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
    _cloudGeneration++;
    _cloud.clear();
    _timer?.cancel();
    _timer = null;
    final server = _server;
    _server = null;
    final leases = _leases.values.toList();
    _leases.clear();
    _namespace = _epoch = '';
    for (final peer in _peers.values) {
      peer.cancelRetry();
    }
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
