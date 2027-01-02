import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart' show CancelToken;
import 'package:kazumi/services/platform/naku_device.dart';

import 'cinema_cloud_origin.dart';
import 'cinema_original_engine.dart';
import 'cinema_original_stream_view.dart' show OriginalReadActivity;
import 'cinema_original_match.dart';

typedef PreparedOriginal = ({
  OriginalSelection selection,
  OriginalStream stream,
});

double? originalStartupMbps(OriginalStartupEvidence? sample) =>
    sample != null &&
        sample.mediaBytes >= 64 << 10 &&
        sample.readTime.inMicroseconds > 0
    ? sample.mediaBytes * 8 / sample.readTime.inMicroseconds
    : null;

double? originalStartupHeadroom(OriginalStartupEvidence? sample) {
  final rate = originalStartupMbps(sample);
  final required = sample?.mediaMbps;
  return rate == null || required == null || !required.isFinite || required <= 0
      ? null
      : rate / required;
}

bool preferOriginalStartup(
  OriginalStartupEvidence? challenger,
  OriginalStartupEvidence? incumbent, {
  bool television = false,
}) {
  if (challenger == null) return false;
  if (incumbent == null) return challenger.confirmed4K;
  if (challenger.confirmed4K != incumbent.confirmed4K) {
    return challenger.confirmed4K;
  }
  final rate = originalStartupMbps(challenger);
  final currentRate = originalStartupMbps(incumbent);
  final room = originalStartupHeadroom(challenger);
  final currentRoom = originalStartupHeadroom(incumbent);
  final sustained = originalSustainedSupply(challenger);
  if (sustained != originalSustainedSupply(incumbent)) return sustained;
  if (room != null && currentRoom != null) {
    final safe = room >= 1.3, currentSafe = currentRoom >= 1.3;
    if (safe != currentSafe) return safe;
    if (!safe && room != currentRoom) return room > currentRoom;
    // Prefer a materially larger margin until both have ample headroom.
    // A TV relayed via a Mini has an additional network hop to absorb.
    if (room < 2 || currentRoom < 2) {
      final margin = television ? 1.35 : 1.5;
      if (room > currentRoom * margin) return true;
      if (currentRoom > room * margin) return false;
    }
  }
  if (rate == null || currentRate == null) return rate != null;
  if (room == null || currentRoom == null) {
    if (rate >= currentRate * 1.25) return true;
    if (currentRate >= rate * 1.25) return false;
  }
  if (challenger.readyTime != incumbent.readyTime) {
    return challenger.readyTime < incumbent.readyTime;
  }
  return rate > currentRate;
}

/// A cloud reader can deliver a header and still be unable to feed one
/// second of playback. mpv may stay paused with 1–2s of nominal runway.
/// Count demand, contiguous bytes and actual movement, including after seeks.
class CloudPlaybackWatch {
  ({Duration at, Duration position, int bytes})? _base;
  ({Duration at, int bytes})? _last;
  bool _confirming = false;

  void reset() {
    _base = null;
    _last = null;
    _confirming = false;
  }

  bool stalled({
    required Duration now,
    required Duration position,
    required bool waiting,
    required OriginalReadActivity? read,
    required double? requiredMbps,
    required bool firstFrame,
  }) {
    if (!waiting ||
        read == null ||
        read.pending == 0 ||
        requiredMbps == null ||
        !requiredMbps.isFinite ||
        requiredMbps <= 0) {
      reset();
      return false;
    }
    final base = _base, last = _last;
    _last = (at: now, bytes: read.bytes);
    if (base == null ||
        last == null ||
        now < last.at ||
        now - last.at > const Duration(seconds: 5) ||
        read.bytes < last.bytes ||
        // A delayed request can start flowing just before the deadline.
        (now > last.at &&
            (read.bytes - last.bytes) * 8 >=
                requiredMbps * (now - last.at).inMicroseconds * .75) ||
        position < base.position ||
        position - base.position >= const Duration(milliseconds: 250)) {
      _base = (at: now, position: position, bytes: read.bytes);
      _confirming = false;
      return false;
    }
    final duration = now - base.at;
    if (duration < Duration(seconds: firstFrame ? 8 : 12)) return false;
    if ((read.bytes - base.bytes) * 8 <
        requiredMbps * duration.inMicroseconds * .25) {
      // A presentation event can be queued in the same turn as this tick.
      if (!firstFrame && !_confirming) {
        _confirming = true;
        return false;
      }
      reset();
      return true;
    }
    _confirming = false;
    _base = (at: now, position: position, bytes: read.bytes);
    return false;
  }
}

/// A share may have several IDs. Skip duplicate *slow* routes only within
/// this episode, never a fast mirror or an explicit retry.
class CloudPlaybackMirrors {
  final _dry = <CloudMedia>{};

  void clear() => _dry.clear();

  void remember(OriginalEdition edition) {
    final file = edition.online?.cloud;
    if (file?.head != null) _dry.add(file!);
  }

  Iterable<String> skipped(OriginalMatches? matches) sync* {
    if (_dry.isEmpty || matches == null) return;
    final now = DateTime.now();
    for (final edition in matches.editions) {
      final file = edition.online?.cloud;
      if (file != null &&
          file.limitedAt(now) &&
          _dry.any(file.likelySamePayload)) {
        yield edition.hash;
      }
    }
  }
}

/// Keeps one alternate stream warm alongside the stream handed to the player.
class OriginalPlaybackRace {
  OriginalPlaybackRace({
    required OriginalSelection first,
    OriginalSelection? alternate,
    this.independentCandidate,
    this.miniWaiting,
    required OriginalSelection? Function(Set<String> attempted) nextCandidate,
    required Future<OriginalStream> Function(OriginalSelection, CancelToken)
    prepare,
    Duration hedgeDelay = const Duration(seconds: 2),
    Duration comparisonWindow = Duration.zero,
    bool firstExclusive = false,
    this.deferStandby = false,
    this.fallbackWindow,
    void Function()? onBackupReady,
    void Function(OriginalSelection, Object)? onFailure,
  }) : _first = first,
       _alternate = alternate,
       _nextCandidate = nextCandidate,
       _prepare = prepare,
       _hedgeDelay = hedgeDelay,
       _comparisonWindow = comparisonWindow,
       _firstExclusive = firstExclusive,
       _onBackupReady = onBackupReady,
       _onFailure = onFailure;

  /// Only an automatic pair still waiting for the first byte on the Mini
  /// can borrow the third slot if no other transport was available.
  final bool Function(String hash)? miniWaiting;
  Timer? _miniHedge;
  bool _borrowedSlot = false;

  final OriginalSelection? Function(Set<String>, Set<OriginalTransport>)?
  independentCandidate;
  final _activeKinds = <String, OriginalTransport>{};
  final OriginalSelection _first;
  OriginalSelection? _alternate;
  final OriginalSelection? Function(Set<String> attempted) _nextCandidate;
  final Future<OriginalStream> Function(OriginalSelection, CancelToken)
  _prepare;
  final Duration _hedgeDelay, _comparisonWindow;
  final bool _firstExclusive;

  /// Keep mirrors eligible, without competing with a decoder using the same
  /// cloud account. A failed selection can take the next file immediately.
  final bool deferStandby;

  /// Only bound the wait for replacements once the primary has failed.
  /// A healthy lease handed to the decoder never has a wait timer.
  final Duration? fallbackWindow;
  Timer? _fallback;
  OriginalStartupPhase? _miniProgress;
  bool _replacementTimedOut = false;
  bool get replacementTimedOut => _replacementTimedOut;
  bool get closed => _closed;

  // Only a real first byte or a parsed track can renew a pending backup.
  // Polls, directory entries and repeated stage notifications do not count.
  // At most one extension per milestone for the whole replacement race.
  void miniProgress(String hash, OriginalStartupPhase stage) {
    if (_closed ||
        _taker == null ||
        _fallback == null ||
        !_pending.containsKey(hash) ||
        _miniProgress == OriginalStartupPhase.openingVideo ||
        _miniProgress == stage) {
      return;
    }
    // The host can spend 14 s sampling media or 24 s preparing a remux.
    // Include time for the next authenticated status response.
    final grace = switch (stage) {
      OriginalStartupPhase.readingVideo => const Duration(seconds: 16),
      OriginalStartupPhase.openingVideo => const Duration(seconds: 26),
      _ => null,
    };
    if (grace == null) return;
    _miniProgress = stage;
    _fallback!.cancel();
    _fallback = null;
    _waitForReplacement(grace: grace);
  }

  void _waitForReplacement({Duration? grace}) {
    final limit = grace ?? fallbackWindow;
    if (limit == null || _taker == null || _closed) return;
    _fallback ??= Timer(limit, () {
      if (_closed || _taker == null) return;
      if (_ready.isNotEmpty) {
        _advance(comparisonExpired: true);
      } else {
        _replacementTimedOut = true;
        close();
      }
    });
  }

  final void Function()? _onBackupReady;
  final void Function(OriginalSelection, Object)? _onFailure;

  final _attempted = <String>{};
  final _pending = <String, CancelToken>{};
  final _uhdRequests = <String>{};
  final _ready = Queue<PreparedOriginal>();
  Completer<PreparedOriginal?>? _taker;
  Timer? _hedge, _comparison;
  bool _started = false;
  bool _closed = false;
  bool _hasSelection = false;
  bool _forecastOnly = false;

  /// The decoder already owns a playing primary. Prepare exactly one
  /// alternate, without opening a second decoder or preempting healthy video.
  void prepareStandby() {
    if (_started || _closed) return;
    _started = _forecastOnly = true;
    _start(_first);
  }

  bool _allowsHedge = false;
  bool _reportedBackup = false;
  Object? _lastFailure;
  PreparedOriginal? _retry;
  bool _keptPrevious = false;

  bool get hasSustainableBackup => _ready.any((entry) {
    final evidence = entry.stream.startup;
    return evidence != null && originalSustainedSupply(evidence);
  });

  /// The challenged player can release its decoder while keeping its bytes.
  /// One second chance is bounded to this same selection/race.
  bool keepForRetry(PreparedOriginal previous) {
    if (_closed || _keptPrevious || !hasPreparedBackup) return false;
    _keptPrevious = true;
    _retry = previous;
    return true;
  }

  Set<String> get attempted => Set.unmodifiable(_attempted);
  bool get hasPreparedBackup => _ready.isNotEmpty;
  Object? get lastFailure => _lastFailure;

  /// Transfers ownership of the first ready lease. Call again after releasing
  /// the previous selection to reuse a prepared or still-preparing alternate.
  Future<PreparedOriginal?> take() {
    if (_closed) return Future.value();
    if (_taker != null) throw StateError('Original selection already pending');
    if (_forecastOnly) {
      _forecastOnly = false;
      _allowsHedge = true;
    }
    if (_hasSelection) {
      _hasSelection = false;
      _allowsHedge = true;
    }
    final request = _taker = Completer<PreparedOriginal?>();
    if (_started) _waitForReplacement();
    if (!_started) {
      _started = true;
      if (!_firstExclusive) {
        if (_hedgeDelay <= Duration.zero) {
          _allowsHedge = true;
        } else {
          _hedge = Timer(_hedgeDelay, () {
            _allowsHedge = true;
            _advance();
          });
        }
      }
      _start(_first);
    }
    _advance();
    return request.future;
  }

  /// A lookup can add eligible versions while the main stream is opening.
  void refreshCandidates() {
    if (_started) _advance();
  }

  /// Cancels pending preparation and releases any lease still owned here.
  /// The player owns the lease previously returned by [take].
  void close() {
    if (_closed) return;
    _closed = true;
    _fallback?.cancel();
    _hedge?.cancel();
    _miniHedge?.cancel();
    _comparison?.cancel();
    final request = _taker;
    _taker = null;
    request?.complete(null);
    for (final token in _pending.values) {
      token.cancel('原画换线结束');
    }
    _pending.clear();
    _uhdRequests.clear();
    _activeKinds.clear();
    final retry = _retry;
    _retry = null;
    if (retry != null) unawaited(_release(retry.stream));
    while (_ready.isNotEmpty) {
      unawaited(_release(_ready.removeFirst().stream));
    }
  }

  void _tryMiniHedge() {
    if (_closed ||
        _hasSelection ||
        _taker == null ||
        _ready.isNotEmpty ||
        _pending.length != 2 ||
        !_pending.keys.every(miniWaiting!)) {
      return;
    }
    final extra = _nextCandidate(attempted);
    if (extra == null || _attempted.contains(extra.edition.hash)) return;
    _borrowedSlot = true;
    _start(extra);
  }

  void _returnMiniSlot() {
    _miniHedge?.cancel();
    if (!_borrowedSlot) return;
    _borrowedSlot = false;
    // The decoder and one standby keep their readers. Free the spare Mini
    // slot for a same-input remux. A cancelled probe is not a failed edition.
    if (_pending.isEmpty || _pending.length + _ready.length <= 1) return;
    final hash =
        _pending.keys.where(miniWaiting!).firstOrNull ?? _pending.keys.last;
    final token = _pending.remove(hash);
    _activeKinds.remove(hash);
    _uhdRequests.remove(hash);
    _attempted.remove(hash);
    token?.cancel('已有可用原画和备用线路');
  }

  void _advance({bool comparisonExpired = false}) {
    if (_closed || _forecastOnly) return;
    if (_ready.isNotEmpty && _taker != null) {
      // The manual first remains alone until success or failure. From then
      // on, each take can compare the pair already in flight. A prepared
      // standby never waits for a third version to start.
      // A light Blu-ray encode often completes its first read before
      // an already-started UHD candidate. Give UHD a bounded head start.
      const uhdGrace = Duration(milliseconds: 1800);
      final waitingForUhd = _uhdRequests.isNotEmpty &&
          _ready.every((item) => item.selection.edition.bluRay1080);
      final grace = waitingForUhd && _comparisonWindow < uhdGrace
          ? uhdGrace
          : _comparisonWindow;
      if (!comparisonExpired &&
          (_uhdRequests.isNotEmpty || _ready.first.selection.edition.bluRay1080) &&
          grace > Duration.zero &&
          (_ready.length == 1 || waitingForUhd) &&
          _pending.isNotEmpty) {
        _comparison ??= Timer(
          grace,
          () => _advance(comparisonExpired: true),
        );
        return;
      }
      _fallback?.cancel();
      _fallback = null;
      _miniProgress = null;
      _comparison?.cancel();
      _comparison = null;
      final request = _taker!;
      _taker = null;
      _hasSelection = true;
      var choice = _ready.first;
      for (final version in _ready.skip(1)) {
        if (version.selection.edition.bluRay1080 !=
            choice.selection.edition.bluRay1080) {
          if (!version.selection.edition.bluRay1080) choice = version;
          continue;
        }
        if (preferOriginalStartup(
          version.stream.startup,
          choice.stream.startup,
          television: NakuDevice.isTV,
        )) {
          choice = version;
        }
      }
      _ready.remove(choice);
      _returnMiniSlot();
      request.complete(choice);
      if (_firstExclusive) _allowsHedge = true;
    }
    if (deferStandby && _hasSelection) return;
    if (_ready.isEmpty && _taker != null && _retry != null) {
      final retry = _retry!;
      _retry = null;
      _ready.add(retry);
      _advance();
      return;
    }
    if (independentCandidate != null &&
        _allowsHedge &&
        !_hasSelection &&
        _taker != null &&
        _ready.isEmpty) {
      while (_pending.length < 3) {
        final busy = _activeKinds.values.toSet();
        final extra = independentCandidate!(attempted, busy);
        if (extra == null ||
            busy.contains(extra.edition.transport) ||
            _attempted.contains(extra.edition.hash)) {
          break;
        }
        _start(extra);
      }
    }
    final limit = _allowsHedge && !deferStandby ? 2 : 1;
    // After exhaustion, let the caller observe newly matched versions before
    // claiming them. The next take starts their preparation.
    while (!_closed &&
        (_hasSelection || _taker != null) &&
        _pending.length +
                _ready.length +
                (_retry == null ? 0 : 1) +
                (_hasSelection ? 1 : 0) <
            limit) {
      final alternate = _alternate;
      _alternate = null;
      final selection =
          alternate != null && !_attempted.contains(alternate.edition.hash)
          ? alternate
          : _nextCandidate(attempted);
      if (selection == null || _attempted.contains(selection.edition.hash)) {
        break;
      }
      _start(selection);
    }
    if (!_firstExclusive &&
        miniWaiting != null &&
        !_hasSelection &&
        _pending.length == 2 &&
        _taker != null &&
        _ready.isEmpty) {
      _miniHedge ??= Timer(const Duration(seconds: 7), _tryMiniHedge);
    }
    if (_pending.isEmpty && _taker != null) {
      _fallback?.cancel();
      _fallback = null;
      _miniProgress = null;
      final request = _taker!;
      _taker = null;
      request.complete(null);
    }
    final backup = _hasSelection && hasPreparedBackup;
    final becameReady = backup && !_reportedBackup;
    _reportedBackup = backup;
    if (becameReady) _onBackupReady?.call();
  }

  void _start(OriginalSelection selection) {
    final hash = selection.edition.hash;
    _activeKinds[hash] = selection.edition.transport;
    if (!selection.edition.bluRay1080) _uhdRequests.add(hash);
    final token = _pending[hash] = CancelToken();
    _attempted.add(hash);
    unawaited(_prepareSelection(selection, token));
  }

  Future<void> _prepareSelection(
    OriginalSelection selection,
    CancelToken token,
  ) async {
    OriginalStream stream;
    try {
      stream = await Future.sync(() => _prepare(selection, token));
    } catch (error) {
      if (_closed || token.isCancelled) return;
      _pending.remove(selection.edition.hash);
      _uhdRequests.remove(selection.edition.hash);
      _activeKinds.remove(selection.edition.hash);
      _lastFailure = error;
      if (_firstExclusive && selection.edition.hash == _first.edition.hash) {
        _allowsHedge = true;
      }
      if (selection.edition.hash == _first.edition.hash) _waitForReplacement();
      _onFailure?.call(selection, error);
      _advance();
      return;
    }
    if (_closed || token.isCancelled) {
      await _release(stream);
      return;
    }
    _pending.remove(selection.edition.hash);
    _uhdRequests.remove(selection.edition.hash);
    _activeKinds.remove(selection.edition.hash);
    _ready.add((selection: selection, stream: stream));
    _advance();
  }

  Future<void> _release(OriginalStream stream) async {
    try {
      await stream.close();
    } catch (_) {
      // Releasing an unused alternate cannot invalidate the selected stream.
    }
  }
}
