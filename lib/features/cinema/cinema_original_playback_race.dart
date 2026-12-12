import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart' show CancelToken;

import 'cinema_original_engine.dart';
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
  return rate == null || required == null || required <= 0
      ? null
      : rate / required;
}

bool preferOriginalStartup(
  OriginalStartupEvidence? challenger,
  OriginalStartupEvidence? incumbent,
) {
  if (challenger == null) return false;
  if (incumbent == null) return challenger.confirmed4K;
  if (challenger.confirmed4K != incumbent.confirmed4K) {
    return challenger.confirmed4K;
  }
  final rate = originalStartupMbps(challenger);
  final currentRate = originalStartupMbps(incumbent);
  final room = originalStartupHeadroom(challenger);
  final currentRoom = originalStartupHeadroom(incumbent);
  if (room != null && currentRoom != null) {
    final safe = room >= 1.3, currentSafe = currentRoom >= 1.3;
    if (safe != currentSafe) return safe;
    if (!safe && room != currentRoom) return room > currentRoom;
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

/// Keeps one alternate stream warm alongside the stream handed to the player.
class OriginalPlaybackRace {
  OriginalPlaybackRace({
    required OriginalSelection first,
    OriginalSelection? alternate,
    required OriginalSelection? Function(Set<String> attempted) nextCandidate,
    required Future<OriginalStream> Function(OriginalSelection, CancelToken)
    prepare,
    Duration hedgeDelay = const Duration(seconds: 2),
    Duration comparisonWindow = Duration.zero,
    bool firstExclusive = false,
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

  final OriginalSelection _first;
  OriginalSelection? _alternate;
  final OriginalSelection? Function(Set<String> attempted) _nextCandidate;
  final Future<OriginalStream> Function(OriginalSelection, CancelToken)
  _prepare;
  final Duration _hedgeDelay, _comparisonWindow;
  final bool _firstExclusive;
  final void Function()? _onBackupReady;
  final void Function(OriginalSelection, Object)? _onFailure;

  final _attempted = <String>{};
  final _pending = <String, CancelToken>{};
  final _ready = Queue<PreparedOriginal>();
  Completer<PreparedOriginal?>? _taker;
  Timer? _hedge, _comparison;
  bool _comparisonFinished = false;
  bool _started = false;
  bool _closed = false;
  bool _hasSelection = false;
  bool _allowsHedge = false;
  bool _reportedBackup = false;
  Object? _lastFailure;
  PreparedOriginal? _retry;
  bool _keptPrevious = false;

  bool get hasSustainableBackup => _ready.any((entry) {
    final evidence = entry.stream.startup;
    if (evidence == null ||
        !evidence.confirmed4K ||
        evidence.mediaBytes < 64 << 10)
      return false;
    return (originalStartupHeadroom(evidence) ?? 0) >= 1.3;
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
    if (_hasSelection) {
      _hasSelection = false;
      _allowsHedge = true;
    }
    final request = _taker = Completer<PreparedOriginal?>();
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
    _hedge?.cancel();
    _comparison?.cancel();
    final request = _taker;
    _taker = null;
    request?.complete(null);
    for (final token in _pending.values) {
      token.cancel('原画换线结束');
    }
    _pending.clear();
    final retry = _retry;
    _retry = null;
    if (retry != null) unawaited(_release(retry.stream));
    while (_ready.isNotEmpty) {
      unawaited(_release(_ready.removeFirst().stream));
    }
  }

  void _advance() {
    if (_closed) return;
    if (_ready.isNotEmpty && _taker != null) {
      if (!_firstExclusive &&
          !_comparisonFinished &&
          _comparisonWindow > Duration.zero &&
          _ready.length == 1 &&
          _pending.isNotEmpty) {
        _comparison ??= Timer(_comparisonWindow, () {
          _comparisonFinished = true;
          _advance();
        });
        return;
      }
      _comparison?.cancel();
      _comparisonFinished = true;
      final request = _taker!;
      _taker = null;
      _hasSelection = true;
      var choice = _ready.first;
      if (!_firstExclusive) {
        for (final version in _ready.skip(1)) {
          if (preferOriginalStartup(
            version.stream.startup,
            choice.stream.startup,
          )) {
            choice = version;
          }
        }
      }
      _ready.remove(choice);
      request.complete(choice);
      if (_firstExclusive) _allowsHedge = true;
    }
    if (_ready.isEmpty && _taker != null && _retry != null) {
      final retry = _retry!;
      _retry = null;
      _ready.add(retry);
      _advance();
      return;
    }
    final limit = _allowsHedge ? 2 : 1;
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
    if (_pending.isEmpty && _taker != null) {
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
      if (_closed) return;
      _pending.remove(selection.edition.hash);
      _lastFailure = error;
      if (_firstExclusive && selection.edition.hash == _first.edition.hash) {
        _allowsHedge = true;
      }
      _onFailure?.call(selection, error);
      _advance();
      return;
    }
    if (_closed) {
      await _release(stream);
      return;
    }
    _pending.remove(selection.edition.hash);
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
