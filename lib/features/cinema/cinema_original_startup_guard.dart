import 'dart:collection';

enum CinemaOriginalStartupTimeout { noProgress, deadline, insufficientSupply }

/// A single clock for the interval between handing off the stream and a frame.
/// Only foreground samples count. File headers and decoder setup are not
/// success, but fresh input can keep a progressing route alive up to the cap.
class CinemaOriginalStartupGuard {
  static const _minimumBytes = 64 * 1024;
  static const _quietLimit = 8;
  static const _hardLimit = 48;
  static const _trackGrace = 6;
  static const _maxLimit = _hardLimit + _trackGrace;

  int _foregroundSeconds = 0;
  int _bytesAtLastProgress = 0, _decoderInputs = 0;
  int? _lastProgress, _trackAt, _lastDecoderInput;
  final _inputWindow = Queue<({int second, int bytes})>();
  CinemaOriginalStartupTimeout? _pending;

  int get foregroundSeconds => _foregroundSeconds;

  // A second output is cheap only when the Mini is sharing this exact input.
  // A queued video packet vetoes promotion, even if counters later reset.
  bool get canWarmMini => _foregroundSeconds >= 6 && _lastDecoderInput == null;

  bool get canPromoteMini =>
      canWarmMini &&
      _foregroundSeconds >= 8 &&
      (_lastProgress == null || _foregroundSeconds - _lastProgress! >= 3) &&
      (_trackAt == null || _foregroundSeconds - _trackAt! >= _trackGrace);

  /// Only diagnose a byte bottleneck while the decoder is still requesting
  /// data and received no new packet during the last observation window.
  /// A single packet from the container header is not sustained input.
  bool miniUnderfed({required bool pending, required double? neededMbps}) {
    if (!pending ||
        _inputWindow.length < 5 ||
        _lastDecoderInput != null && _foregroundSeconds - _lastDecoderInput! < 8) {
      return false;
    }
    final dt = _inputWindow.last.second - _inputWindow.first.second;
    final bytes = _inputWindow.last.bytes - _inputWindow.first.bytes;
    if (dt < 4 || bytes < 0) return false;
    final floorMbps = neededMbps != null && neededMbps.isFinite && neededMbps > 0
        ? (neededMbps * .25).clamp(.25, 4.0)
        : .25;
    return bytes * 8 < floorMbps * dt * 1e6;
  }

  bool get hasRecentProgress =>
      _lastProgress != null &&
      _foregroundSeconds - _lastProgress! < _quietLimit;

  void observe({
    int? deliveredBytes,
    Duration? readIdle,
    int? decoderInputs,
    required bool videoTrackReady,
  }) {
    if (deliveredBytes != null) {
      if (_inputWindow.isNotEmpty &&
          (deliveredBytes < _inputWindow.last.bytes ||
              _inputWindow.last.second == _foregroundSeconds)) {
        if (deliveredBytes < _inputWindow.last.bytes)
          _inputWindow.clear();
        else
          _inputWindow.removeLast();
      }
      _inputWindow.add((second: _foregroundSeconds, bytes: deliveredBytes));
      while (_inputWindow.length > 9) {
        _inputWindow.removeFirst();
      }
    }
    if (deliveredBytes != null &&
        deliveredBytes - _bytesAtLastProgress >= _minimumBytes) {
      _bytesAtLastProgress = deliveredBytes;
      _lastProgress = (_foregroundSeconds - (readIdle?.inSeconds ?? 0)).clamp(
        _lastProgress ?? 0,
        _foregroundSeconds,
      );
    }
    if (decoderInputs != null) {
      if (decoderInputs > _decoderInputs) {
        _lastDecoderInput = _lastProgress = _foregroundSeconds;
      }
      _decoderInputs = decoderInputs;
    }
    if (videoTrackReady && _trackAt == null) {
      _trackAt = _lastProgress = _foregroundSeconds;
    }
  }

  CinemaOriginalStartupTimeout? tick({
    required bool foreground,
    required bool backupReady,
    required bool primed,
    bool awaitingBytesWithHealthyBackup = false,
    double? neededMbps,
  }) {
    if (!foreground) {
      _pending = null;
      _inputWindow.clear();
      return null;
    }
    _foregroundSeconds++;
    final absolute = ((_trackAt ?? 0) + _trackGrace).clamp(
      _hardLimit,
      _maxLimit,
    );
    bool constrained = false;
    if (backupReady &&
        awaitingBytesWithHealthyBackup &&
        neededMbps != null &&
        neededMbps.isFinite &&
        neededMbps > 0 &&
        _inputWindow.length >= 8 &&
        (_lastDecoderInput == null ||
            _foregroundSeconds - _lastDecoderInput! > 4) &&
        (_trackAt == null || _foregroundSeconds - _trackAt! >= _trackGrace)) {
      final elapsed = _inputWindow.last.second - _inputWindow.first.second;
      final bytes = _inputWindow.last.bytes - _inputWindow.first.bytes;
      // Demand from the decoder distinguishes a starved reader from a decoder
      // that already has everything needed and is still producing its frame.
      constrained =
          elapsed >= 7 && bytes * 8 < neededMbps * 1e6 * elapsed * .25;
    }
    final decision = _foregroundSeconds >= absolute
        ? CinemaOriginalStartupTimeout.deadline
        : constrained
        ? CinemaOriginalStartupTimeout.insufficientSupply
        : _foregroundSeconds >=
                  (backupReady
                      ? 12
                      : primed
                      ? 30
                      : 22) &&
              !hasRecentProgress
        ? CinemaOriginalStartupTimeout.noProgress
        : null;
    // Give frame and new-input events queued on the boundary another sample
    // before we release the active lease or open another decoder.
    final confirmed = decision != null && _pending == decision;
    _pending = decision;
    return confirmed ? decision : null;
  }
}
