import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import '../cinema_original_engine.dart';
import '../cinema_cloud_index.dart';
import 'mini_cloud_client.dart';
import '../cinema_original_match.dart';
import '../cinema_original_stream_view.dart' show OriginalSupplyTooSlow;
import '../cinema_video_metadata.dart' show CinemaVideoMetadata;
import 'mini_wire.dart';
import 'mini_supply.dart';
import 'mini_media_grants.dart';
import '../cinema_tv_media_policy.dart';

const miniModes = <String, String>{
  'auto': '自动',
  'remux': '原画转封装 · 兼容音频',
  'hevc': 'HEVC 兼容转码',
  'hd': '1080p 流畅转码',
  'local': '仅电视播放',
};

// A measured slow cloud file should have one reader. A speculative ffmpeg
// seek competes for the same remote ranges even when the input is shared.
bool miniAllowCompanion(OriginalOnline? online) =>
    online?.miniTicket == null || online!.miniRank < 2;

// A search hit isn't a playback probe. Current servers recheck the actual
// track, colour and decoder limits in /open. Ask them for the indexed file
// even when the search had not finished validating the directory entry.
// Older hosts still need the conservative remux path on legacy televisions.
String miniInitialOutput({
  required String mode,
  required bool legacy,
  required Duration start,
  required OriginalOnline? online,
  bool retryStarvedFile = false,
  String? serverVersion,
}) {
  if (mode != 'direct' || online == null || online.miniTicket == null) return mode;
  // Only after a real stall and a renewed grant for this exact file.
  // A sequential copy retains the original video; it is not an HD transcode.
  if (retryStarvedFile && online.kind == OriginalTransport.cloud) return 'remux';
  final major = int.tryParse(serverVersion?.split('.').first ?? '') ?? 0;
  if (online.kind == OriginalTransport.cloud &&
      (online.miniVerified || major >= 5 && !online.miniRequiresConversion)) {
    return 'direct';
  }
  return legacy || start > Duration.zero ? 'remux' : 'direct';
}

// Direct streams are random access. EVENT streams guarantee coverage only
// through the target supplied to /open, not the old decoder's later clock.
int miniHandoffPosition({
  required bool windowed,
  required int requested,
  required int current,
}) => windowed || current < requested ? requested : current;

// An indexed MKV can expose a virtual length after attachments are moved.
// Older hosts advertise only the original length. Keep their validated
// loopback route instead of handing the native span reader a guessed total.
int? miniNativeLength({required bool mkv, required int raw, required Object? served}) {
  if (raw <= 0) return null;
  if (served == null) return mkv ? null : raw;
  return served is int && served > 0 ? served : null;
}

bool miniMediaPayload(String method, String name) =>
    method == 'GET' && (name == 'source' || name.endsWith('.m4s'));

String? miniRetryMode(String? mode, {required bool decoder}) => switch (mode) {
  'direct' when !decoder => 'remux',
  'direct' || 'remux' => 'hevc',
  'hevc' => 'hd',
  _ => null,
};

typedef _Endpoint = ({
  Uri host, String epoch, int? cloud, bool alternatives, String? version, Future<bool> Function() account,
});

/// The TV keeps its normal player and controls. Only the source of its
/// loopback stream changes, so the original engine never needs a LAN port.
class CinemaMiniClient extends ChangeNotifier {
  CinemaMiniClient({bool loopback = false}) : _loopback = loopback;
  static final instance = CinemaMiniClient();
  Object? Function()? trackPreferences;
  final bool _loopback;
  MiniAuth? _auth;
  Uri? _host;
  String _epoch = '';
  int? _cloudGeneration;
  MiniCloudClient? _drive;
  CinemaCloudIndex? cloud(Object? preference) =>
      enabled(preference) ? _drive : null;
  Timer? _expiry, _spareExpiry;
  _Endpoint? _spare;
  Future<bool> Function()? _account;
  final _attached = Stopwatch();
  Completer<void> _nextAttach = Completer<void>();

  Future<bool> waitForRenewal(CancelToken cancel) async {
    final auth = _auth, host = _host, epoch = _epoch;
    if (host == null || cancel.isCancelled) return false;
    final ok = await Future.any([
      _nextAttach.future.then((_) => true),
      cancel.whenCancel.then((_) => false),
    ]).timeout(const Duration(seconds: 14), onTimeout: () => false);
    return ok && !cancel.isCancelled && identical(auth, _auth) &&
        epoch == _epoch && host == _host;
  }

  String? serverVersion;
  String? get serverAddress => _host?.host;
  String? get otherServerAddress => _spare?.host.host;
  bool get canSwitchServer => _sessions.isEmpty && _spare != null;

  // An alternate must complete the same authenticated LAN handshake.
  // Do not move an active player or share a ticket across hosts.
  bool switchToCloudStandby() => _spare?.cloud != null && switchServer();

  bool switchServer() {
    if (!canSwitchServer || _auth == null) return false;
    final next = _spare!;
    _spare = null;
    _spareExpiry?.cancel();
    _activate(next, _auth!);
    return true;
  }

  void _keepAlive() {
    _expiry?.cancel();
    _expiry = Timer(const Duration(seconds: 45), () {
      if (!switchServer()) _disconnect();
    });
  }

  void _activate(_Endpoint next, MiniAuth auth) {
    final first = _host != next.host || _epoch != next.epoch;
    final changed = first || _cloudGeneration != next.cloud ||
        _drive != null && _drive!.supportsOtherQualities != next.alternatives;
    serverVersion = next.version;
    if (changed) {
      cancelPreview();
      _cloudGeneration = next.cloud;
      _drive?.invalidate();
      _drive = next.cloud == null ? null : MiniCloudClient(auth, next.host, next.epoch, supportsOtherQualities: next.alternatives);
    }
    if (first || _attached.elapsed.inSeconds > 20) {
      debugPrint('NAKU-TV Mini attach first=$first gapMs=${_attached.elapsedMilliseconds} '
          'drive=${next.cloud != null} version=${next.version ?? 'legacy'}');
    }
    _nextAttach.complete();
    _nextAttach = Completer<void>();
    _attached..reset()..start();
    _host = next.host;
    _account = next.account;
    _discovery = null;
    _epoch = next.epoch;
    _keepAlive();
    if (changed) notifyListeners();
  }

  final _sessions = <_RemoteSession>{};
  bool get connected => _host != null;
  Stopwatch? _discovery;
  bool get discovering => !connected && _discovery != null &&
      _discovery!.elapsed < const Duration(seconds: 65);

  // Scope the startup grace to this TV's authenticated LAN announcement.
  // No extra wait for a logged-out TV or one already in local-only mode.
  void announcing() {
    _discovery ??= Stopwatch()..start();
  }

  Future<void> waitForAttach(Future<void> skip, Duration limit) async {
    if (!discovering) return;
    final arrived = Completer<void>();
    void check() {
      if (!discovering && !arrived.isCompleted) arrived.complete();
    }
    addListener(check);
    try {
      check();
      await Future.any([arrived.future, skip]).timeout(limit, onTimeout: () {});
    } finally {
      removeListener(check);
      if (!connected) _discovery = null;
    }
  }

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
    announcing();
  }

  void reset() {
    _discovery = null;
    _auth = null;
    _spare = null;
    _spareExpiry?.cancel();
    _disconnect();
  }

  void _disconnect() {
    cancelPreview();
    serverVersion = null;
    _expiry?.cancel();
    if (_host == null) return;
    _drive?.invalidate();
    _drive = null;
    _cloudGeneration = null;
    _host = null;
    _account = null;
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
    final version = msg['version'];
    final next = (
      version: version is String && RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,4}$').hasMatch(version) ? version : null,
      host: host, epoch: epoch as String, account: sameAccount,
      alternatives: msg['quarkQualities'] == 1,
      cloud: msg['quark'] is int ? msg['quark'] as int : null,
    );
    if (_host != null && _host!.host != ip) {
      if (_spare != null && _spare!.host.host != ip) throw const FormatException();
      final changed = _spare?.host != host || _spare?.epoch != epoch;
      _spare = next;
      _spareExpiry?.cancel();
      _spareExpiry = Timer(const Duration(seconds: 45), () {
        _spare = null;
        notifyListeners();
      });
      auth.reply(request, msg, {'ok': true, 'standby': true});
      if (changed) notifyListeners();
      return;
    }
    if (_host != null && (_epoch != epoch || _host != host) && _sessions.isNotEmpty) {
      throw const FormatException();
    }
    if (_spare?.host.host == ip) {
      _spareExpiry?.cancel();
      _spare = null;
    }
    _activate(next, auth);
    auth.reply(request, msg, {'ok': true});
  }

  // One short-lived lease per TV. Never share a stream across a new
  // episode, server, grant or account. No spare HTTP listener after expiry.
  _MiniPreview? _preview;

  void cancelPreview({Object? owner}) {
    final previous = _preview;
    if (owner != null && !identical(previous?.owner, owner)) return;
    _preview = null;
    previous?.release();
  }

  // Transfer only the exact prepared selection. A late dispose or blur
  // callback on the departing detail panel must not tear down its reader.
  void handoffPreview(Object owner, OriginalSelection selected) {
    final slot = _preview;
    if (slot != null && identical(slot.owner, owner) &&
        slot.matches(selected, slot.position)) slot.owner = null;
  }

  static bool canPrepareResume(OriginalEdition edition) {
    final online = edition.online;
    return online != null && online.miniVerified && online.miniTicket != null &&
        online.miniRank.isEven && edition.size > 0 && edition.size <= 32000000000;
  }

  void prepareResume(OriginalSelection selected, Duration at) {
    if (at > Duration.zero) preparePlayback(selected, at);
  }

  // An explicit press is already a playback request. Start the same open
  // the player will claim while Flutter is constructing the player route.
  void preparePlayback(OriginalSelection selected, Duration at, {Object? owner}) {
    if (!canPrepareResume(selected.edition) || at.isNegative || _drive == null) return;
    // A detail page may be disposed just after OK. Transfer the lease to
    // the player before the old focus node has a chance to cancel it.
    final prior = _preview;
    if (prior != null && prior.matches(selected, at)) {
      if (owner == null) prior.owner = null;
      return;
    }
    if (_sessions.isNotEmpty) return;
    debugPrint('NAKU-TV Mini resume prepare rank=${selected.edition.online!.miniRank}');
    cancelPreview();
    final slot = _preview = _MiniPreview(selected, at)..owner = owner;
    // A slow lookup used to consume the entire hand-off interval before
    // the first playable byte. Start the useful grace period at ready, with
    // a hard ceiling including setup. Moving focus still cancels immediately.
    final elapsed = Stopwatch()..start();
    const ceiling = Duration(seconds: 24);
    void expire() {
      if (identical(slot, _preview)) cancelPreview();
    }
    slot.timer = Timer(ceiling, expire);
    slot.result = _openSession(selected, slot.cancel, (s) => slot.stage = s,
        pinned: true, position: at, preview: true).catchError((Object _) => null);
    unawaited(slot.result.then((stream) {
      if (!identical(slot, _preview)) return;
      slot.timer?.cancel();
      final remaining = ceiling - elapsed.elapsed;
      if (stream == null || remaining <= Duration.zero) {
        expire();
        return;
      }
      const handoff = Duration(seconds: 15);
      slot.timer = Timer(remaining < handoff ? remaining : handoff, expire);
    }));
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
    final slot = _preview;
    if (slot != null && !sharedOnly && !cancel.isCancelled) {
      if (mode == 'direct' && pinned && slot.matches(selection,position)) {
        debugPrint('NAKU-TV Mini prepared handoff');
        _preview = null;
        slot.timer?.cancel();
        final owner = _drive;
        final watch = Stopwatch()..start();
        stage(slot.stage);
        var claimed = false;
        unawaited(cancel.whenCancel.then((_) {
          if (!claimed) slot.cancel.cancel();
        }));
        final stream = await slot.result;
        if (cancel.isCancelled || !identical(owner,_drive)) {
          await stream?.close();
          return null;
        }
        if (stream != null) {
          claimed = true;
          debugPrint('NAKU-TV Mini resume reused=true waitMs=${watch.elapsedMilliseconds}');
          return stream;
        }
      } else {
        cancelPreview();
      }
    }
    return _openSession(selection, cancel, stage, mode:mode, sharedOnly:sharedOnly,
        pinned:pinned, position:position);
  }

  Future<OriginalStream?> _openSession(
    OriginalSelection selection,
    CancelToken cancel,
    ValueChanged<OriginalStartupPhase> stage, {
    String mode = 'direct',
    bool sharedOnly = false,
    bool pinned = false,
    bool preview = false,
    Duration position = Duration.zero,
  }) async {
    final host = _host, auth = _auth, drive = _drive;
    if (host == null || auth == null || cancel.isCancelled) return null;
    final remoteFile = selection.edition.online?.miniTicket != null;
    late final _RemoteSession session;
    session = _RemoteSession(
      auth,
      host,
      _epoch,
      () => _sessions.remove(session),
      () async {
        final account = _account;
        if (account == null || session.closed || !identical(auth, _auth) ||
            host != _host || session.epoch != _epoch) return false;
        return await account().timeout(const Duration(seconds: 2)) &&
            !session.closed && identical(auth, _auth) && host == _host && session.epoch == _epoch;
      },
      () {
        if (!session.closed && identical(auth, _auth) && host == _host && session.epoch == _epoch) {
          _keepAlive();
        }
      },
      () => _attached.elapsedMilliseconds,
    );
    _sessions.add(session);
    bool current() =>
        !cancel.isCancelled &&
        _epoch == session.epoch &&
        (!remoteFile || identical(_drive, drive));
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
        canRetry: current,
        preferences: trackPreferences?.call(),
      );
      if (cancel.isCancelled || session.closed) throw const FormatException();
      if (remoteFile && current() &&
          (stream.startup?.confirmed4K == true || selection.edition.bluRay1080)) {
        drive?.recent.remember(selection.matches.work, selection.edition, played: true);
      }
      handedOff = true;
      return stream;
    } on _NoVideo catch (error) {
      // An authenticated, negative result is specific to this candidate.
      // Let the original race move to its next same-episode alternative.
      final failure = error.failure;
      if (remoteFile && (failure is MiniTicketExpired || failure is OriginalVideoRejected)) {
        drive?.recent.discard(selection.edition.online?.miniTicket);
      }
      // Only the Mini can reopen a drive ticket. Ordinary local inputs
      // retain their existing on-device fallback if transcoding failed.
      if (failure is MiniOutputFailed && !remoteFile && mode != 'direct') {
        return null;
      }
      if (failure != null) throw failure;
      if (mode == 'direct') throw const FormatException('服务器未能读到此版本');
      return null;
    } catch (_) {
      // A failed range request says nothing about the still-playing lease.
      // Reuse its authenticated heartbeat to distinguish a dead host/logout
      // from a lost reply. Never replay an ambiguous /open.
      if (!preview && !sharedOnly && session.transportFailed && current()) {
        final playing = _sessions.where((other) =>
            other != session && other.local != null && !other.closed).toList();
        await Future.wait(playing.map((other) => other._heartbeat()));
        if (current() && !_sessions.any((other) => other != session && !other.closed)) {
          _disconnect();
        }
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

class _MiniPreview {
  _MiniPreview(this.selected, this.position);
  Object? owner;
  final OriginalSelection selected;
  final Duration position;
  final cancel = CancelToken();
  late final Future<OriginalStream?> result;
  Timer? timer;
  OriginalStartupPhase stage = OriginalStartupPhase.startingEngine;
  bool matches(OriginalSelection other, Duration target) =>
      target == position && selected.matches.work.key == other.matches.work.key &&
      selected.edition.hash == other.edition.hash &&
      selected.edition.online?.miniTicket == other.edition.online?.miniTicket;
  void release() {
    timer?.cancel();
    cancel.cancel();
    unawaited(result.then((stream) async { await stream?.close(); }));
  }
}

// The authenticated Mini reports an expired media ticket independently of
// account authentication. Only the former can request a fresh same-work lookup.
class MiniTicketExpired extends FormatException {
  const MiniTicketExpired() : super('原画播放凭据已失效');
}

// An authenticated check has closed the prior attempt. This is different
// from losing the response to an open with unknown session state.
class MiniStreamResponse extends HttpException {
  const MiniStreamResponse({this.recoveredAtHost = false})
      : super('服务器未能读取视频响应');

  final bool recoveredAtHost;
}

class MiniOutputFailed extends FormatException {
  const MiniOutputFailed({this.mode}) : super('Mac mini 未能生成兼容视频');

  // The server can adjust the requested mode for the TV's decoder limits.
  final String? mode;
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
    {'reason': 'expired'} => const MiniTicketExpired(),
    {'reason': 'output'} => MiniOutputFailed(
      mode: const {'direct', 'remux', 'hevc', 'hd'}.contains(row['mode'])
          ? row['mode'] as String
          : null,
    ),
    {'reason': 'timeout'} => TimeoutException('服务器读取原画超时'),
    {'reason': 'socket'} => const SocketException('服务器无法连接视频节点'),
    {'reason': 'stream-response'} => MiniStreamResponse(
      recoveredAtHost: row['recoveryExhausted'] == true,
    ),
    // Older servers without a specific reason retain local fallback.
    _ => null,
  });
}

class _RemoteSession {
  _RemoteSession(this.auth, this.host, this.epoch, this.release,
      this.sameAccount, this.contact, this.attachGap);
  final Future<bool> Function() sameAccount;
  final VoidCallback contact;
  final int Function() attachGap;
  final _interrupted = Completer<void>();
  Future<void>? _checking;
  int _lastProbe = 0;
  Future<void> _heartbeat() => _checking ??=
      _verify().whenComplete(() => _checking = null);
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
  int _lastAge = 0, _readAtSample = 0, _sentAtSample = 0, _tvAtSample = 0;
  MiniMediaGrants? _native;
  final _tvFirstMedia = Stopwatch();
  final _legacySample = Stopwatch()..start();
  int _ahead = 0, _pendingOrigin = 0, _originIdle = 0;
  final _observed = Stopwatch();
  String? _reader;
  int? _sampleAtRequest;
  void _noteSupply(MiniMap row) {
    if (row['aheadBytes'] is! int) return;
    _ahead = row['aheadBytes'];
    _pendingOrigin = row['inFlight'] is int ? row['inFlight'] : 0;
    _originIdle = row['idleMs'] is int ? row['idleMs'] : 0;
    _reader = _readerState(row['readState']);
    _sampleAtRequest = _requests;
    _observed..reset()..start();
  }
  String? _supply(bool waiting) {
    if (!_observed.isRunning || closed || _sampleAtRequest != _requests ||
        _observed.elapsed.inSeconds > 20) return null;
    if (waiting) return miniWaitReason(ahead: _ahead, originIdle: _originIdle,
        pending: _pendingOrigin, reading: _pending > 0,
        localIdle: _idle.elapsedMilliseconds, state: _reader,
        sampleAge: _observed.elapsedMilliseconds);
    return miniSupplyLabel(_ahead, _reader);
  }
  void _sampleSupply(MiniMap row) {
    _noteSupply(row);
    final age = row['ageMs'], origin = row['readBytes'], lan = row['sentBytes'];
    if (age is! int || origin is! int || lan is! int) {
      final elapsed = _legacySample.elapsedMilliseconds;
      if (elapsed >= 1000) {
        final rate = ((_bytes - _tvAtSample) * .008 / elapsed).toStringAsFixed(2);
        debugPrint('NAKU-TV Mini intervalMs=$elapsed origin=unknown '
            'receivedMbps=$rate tvIdleMs=${_idle.elapsedMilliseconds} tvPending=$_pending');
        _tvAtSample = _bytes;
        _legacySample.reset();
      }
      return;
    }
    if (age <= _lastAge || origin < _readAtSample || lan < _sentAtSample) return;
    final ms = age - _lastAge;
    if (_lastAge == 0 && row['firstReadMs'] is int && row['firstServeMs'] is int) {
      debugPrint('NAKU-TV Mini firstReadMs=${row['firstReadMs']} '
          'firstServeMs=${row['firstServeMs']} firstReceiveMs=${_tvFirstMedia.elapsedMilliseconds}');
    }
    String rate(int bytes) => (bytes * .008 / ms).toStringAsFixed(2);
    debugPrint('NAKU-TV Mini intervalMs=$ms originMbps=${rate(origin - _readAtSample)} '
        'sendMbps=${rate(lan - _sentAtSample)} receivedMbps=${rate(_bytes - _tvAtSample)} '
        'readIdleMs=${row['idleMs'] is int ? row['idleMs'] : -1} readPending=${row['inFlight'] is int ? row['inFlight'] : -1} '
        'tvIdleMs=${_idle.elapsedMilliseconds} tvPending=$_pending '
        'aheadMiB=${_mib(row['aheadBytes'])} diskMiB=${_mib(row['reserveBytes'])} '
        'reuseMiB=${_mib(row['reusedBytes'])} '
        'reader=${_readerState(row['readState'])} '
        'lanes=${row['readLanes'] is int ? row['readLanes'] : 0}');
    _lastAge = age;
    _readAtSample = origin;
    _sentAtSample = lan;
    _tvAtSample = _bytes;
  }

  static String _readerState(Object? state) => state is String &&
      RegExp(r'^[a-z-]{1,18}$').hasMatch(state) ? state : 'unknown';
  final _idle = Stopwatch()..start();
  static int _mib(Object? count) =>
      count is int && count > 0 && count <= 2 << 30 ? count >> 20 : 0;

  // Observe only while the timeline is visible. A missing observation must
  // never invalidate the lease or be mistaken for a transport failure.
  Stream<int> _watchAhead() => Stream<int>.multi((out) {
    var disposed = false, busy = false;
    Future<void> sample() async {
      if (closed || disposed || busy) return;
      busy = true;
      final request = _requests;
      var reserve = 0;
      try {
        final reply = await auth.send(control, host, '/mini/check', {
          'epoch': epoch, 'session': id, 'supply': true,
        }).timeout(const Duration(seconds: 3));
        if (reply['ready'] == true && request == _requests) {
          _noteSupply(reply);
          reserve = _mib(reply['aheadBytes']);
        }
      } catch (_) {
        // The owner may have closed the HTTP client during a seek.
      } finally {
        busy = false;
      }
      if (!closed && !disposed) out.add(reserve);
    }
    final poll = Timer.periodic(const Duration(seconds: 4), (timer) {
      if (closed) {
        timer.cancel();
        out.close();
      } else {
        unawaited(sample());
      }
    });
    out.onCancel = () { disposed = true; poll.cancel(); };
    unawaited(sample());
  }).distinct();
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
    bool sharedOnly, {
    required bool Function() canRetry,
    Object? preferences,
  }) async {
    final language = preferences is Map ? preferences['audioLanguage'] : null;
    final reply = await _call('open', {
      if (pinned) 'pinned': true,
      if (sharedOnly) 'sharedOnly': true,
      if (selection.edition.online?.miniTicket case final ticket?) ...{
        'ticket':ticket, 'hash':selection.edition.hash,
      } else
        'selection': miniSelection(selection),
      'limits': {
        ...CinemaTVMediaEnvironment.instance.playbackLimits,
        if (language is String && RegExp(r'^[a-z]{2,3}$').hasMatch(language))
          'audioLanguage': language,
      },
      'mode': mode,
      'position': position.inMilliseconds,
    });
    if (reply['expired'] == true) throw _NoVideo.fromCheck({'reason':'expired'});
    if (reply['ok'] != true) throw const FormatException();
    final watch = Stopwatch()..start();
    OriginalStartupPhase? reported;
    final waitForStage = reply['stageWait'] == true;
    var retriedCheck = false;
    while (!closed && watch.elapsed < const Duration(seconds: 56)) {
      late final MiniMap row;
      try {
        row = await _call('check', {
          if (waitForStage && reported != null) 'waitStage': reported.index,
        });
      } catch (error) {
        // Re-poll the existing lease once during startup. An open allocates
        // a new lease and must never be repeated after an ambiguous failure.
        if (closed ||
            retriedCheck ||
            !canRetry() ||
            (error is! TimeoutException && error is! SocketException)) {
          rethrow;
        }
        retriedCheck = true;
        transportFailed = false;
        await Future<void>.delayed(const Duration(milliseconds: 110));
        if (closed || !canRetry()) rethrow;
        continue;
      }
      final current = OriginalStartupPhase.values[row['stage']];
      if (row['failed'] == true || row['ready'] == true) {
        final reason = row['reason'];
        final detail = const {'format','expired','timeout','socket','supply',
          'output','stream-response','payload'}.contains(reason) ? reason :
          row['ready'] == true ? 'ready' : 'unknown';
        final actual = miniModes.containsKey(row['mode']) || row['mode'] == 'direct'
            ? row['mode'] : 'unknown';
        const phases = {'header', 'cluster', 'mp4-table', 'mp4-tail',
          'mkv-cues', 'mkv-metadata', 'sample'};
        final step = phases.contains(row['startupPhase']) ? row['startupPhase'] : '-';
        int count(String name) => row[name] is int ? row[name] as int : -1;
        debugPrint('NAKU-TV Mini prepare requested=$mode actual=$actual '
            'read=$step head=${count("startupHeadBytes")} retries=${count("startupRetries")} '
            'renewals=${count("startupRenewals")} '
            'result=$detail stage=${current.name} ms=${watch.elapsedMilliseconds} '
            'targetMs=${position.inMilliseconds} offsetMs=${row['offset'] is int ? row['offset'] : -1}');
      }
      if (current != reported) {
        reported = current;
        stage(current);
      }
      if (row['failed'] == true) throw _NoVideo.fromCheck(row);
      if (row['ready'] != true) {
        if (waitForStage) continue;
        await Future<void>.delayed(
          Duration(milliseconds: watch.elapsedMilliseconds < 1800 ? 110 : 350),
        );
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
          ? (const {'mp4', 'mov', 'm4v'}.contains(file.path.split('.').last.toLowerCase())
                ? 'video.mp4'
                : 'video.mkv')
          : 'index.m3u8';
      final url = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
        path: '/$token/$name',
      );
      final span = miniNativeLength(mkv: name == 'video.mkv', raw: file.length,
          served: row['servedLength']);
      if (direct && span != null) {
        _native = MiniMediaGrants(
          local: url, remote: host.resolve('/media/$id/source'),
          length: span,
          auth: auth, epoch: epoch,
          onStart: () {
            if (_bytes == 0 && !_tvFirstMedia.isRunning) {
              _tvFirstMedia.start();
              _legacySample.reset();
            }
            if (_pending++ == 0) _idle.reset();
            return ++_requests;
          },
          onProgress: (_, added, done, status) {
            if (added > 0) {
              if (_bytes == 0) _tvFirstMedia.stop();
              _bytes += added;
              _idle.reset();
            }
            if (done && --_pending == 0) _slowIndex = false;
            if (status == 403 && miniNow - _lastProbe >= 2000) {
              _lastProbe = miniNow;
              unawaited(_heartbeat());
            }
          },
        )..register();
      }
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
            if (_bytes == 0 && r.method == 'GET' && !_tvFirstMedia.isRunning) {
              _tvFirstMedia.start();
              _legacySample.reset();
            }
            // Only local timings, no file offsets, media names or grants.
            final watchRange = direct && r.method == 'GET' ? (Stopwatch()..start()) : null;
            var rangeBytes = 0;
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
            // An EVENT manifest can refresh for minutes while the requested
            // media is missing. Only video data should advance the watchdog.
            final payload = miniMediaPayload(r.method, asset);
            if (payload && _pending++ == 0) _idle.reset();
            if (payload) _requests++;
            final requestIndex = _requests;
            try {
              await miniPipe(
                r,
                upstream,
                onBytes: (n) {
                  if (!payload) return;
                  if (n > 0 && _bytes == 0) _tvFirstMedia.stop();
                  if (watchRange != null && n > 0) {
                    if (rangeBytes == 0) {
                      debugPrint('NAKU-TV Mini request=$requestIndex rangeFirstMs=${watchRange.elapsedMilliseconds}');
                    }
                    if (rangeBytes < 1 << 20 && rangeBytes + n >= 1 << 20) {
                      debugPrint('NAKU-TV Mini request=$requestIndex rangeMiBMs=${watchRange.elapsedMilliseconds}');
                    }
                    rangeBytes += n;
                  }
                  _bytes += n;
                  _idle.reset();
                },
              );
              if (r.response.statusCode >= 400) {
                final status = r.response.statusCode;
                debugPrint('NAKU-TV Mini media status=$status attachMs=${attachGap()} '
                    'asset=${asset.endsWith(".m4s") ? "part" : asset}');
                if (!closed && status == 403 && miniNow - _lastProbe >= 2000) {
                  _lastProbe = miniNow;
                  unawaited(_heartbeat());
                }
              }
            } catch (e) {
              if (!closed) debugPrint('NAKU-TV Mini media interrupted=${e.runtimeType}');
              rethrow;
            } finally {
              if (payload && --_pending == 0) _slowIndex = false;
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
        miniInterrupted: _interrupted.future,
        miniSharedInput: direct && row['sharedInput'] == true,
        miniSupply: direct ? _supply : null,
        miniAhead: direct && row['aheadBytes'] is int ? _watchAhead() : null,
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
          confirmed4K: row['uhd'] == true && output != 'hd' && !selection.edition.bluRay1080,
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
  Future<void> _verify() async {
    for (var attempt = 0; !closed && attempt < 2; attempt++) {
      try {
        if (!await sameAccount()) {
          await close();
          return;
        }
        final request = _requests;
        final reply = await _call('check', {'present': true});
        if (closed) return;
        if (reply['ready'] == true && request == _requests) _sampleSupply(reply);
        if (reply['ready'] != true || reply['failed'] == true) throw const FormatException();
        contact();
        return;
      } catch (error) {
        if (closed) return;
        if (attempt == 0 &&
            (error is TimeoutException || error is SocketException)) {
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        debugPrint('NAKU-TV Mini heartbeat failed=${error.runtimeType} '
            'status=${error is MiniReplyError ? error.status : 0} attachMs=${attachGap()}');
        if (local != null && !_interrupted.isCompleted) _interrupted.complete();
        await close();
      }
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    _native?.close();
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
