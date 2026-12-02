enum CinemaOriginalStartupTimeout { noProgress, deadline }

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
  int? _lastProgress, _trackAt;
  bool _awaitingMedia = false;
  CinemaOriginalStartupTimeout? _pending;

  int get foregroundSeconds => _foregroundSeconds;

  bool get hasRecentProgress =>
      _lastProgress != null &&
      _foregroundSeconds - _lastProgress! < _quietLimit;

  void observe({
    int? deliveredBytes,
    Duration? readIdle,
    bool waitingForPayload = false,
    int? decoderInputs,
    required bool videoTrackReady,
  }) {
    _awaitingMedia =
        waitingForPayload &&
        (deliveredBytes ?? 0) >= _minimumBytes &&
        readIdle != null &&
        readIdle < const Duration(seconds: 15);
    if (deliveredBytes != null &&
        deliveredBytes - _bytesAtLastProgress >= _minimumBytes) {
      _bytesAtLastProgress = deliveredBytes;
      _lastProgress = (_foregroundSeconds - (readIdle?.inSeconds ?? 0)).clamp(
        _lastProgress ?? 0,
        _foregroundSeconds,
      );
    }
    if (decoderInputs != null) {
      if (decoderInputs > _decoderInputs) _lastProgress = _foregroundSeconds;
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
  }) {
    if (!foreground) {
      _pending = null;
      return null;
    }
    _foregroundSeconds++;
    final absolute = ((_trackAt ?? 0) + _trackGrace).clamp(
      _hardLimit,
      _maxLimit,
    );
    final decision = _foregroundSeconds >= absolute
        ? CinemaOriginalStartupTimeout.deadline
        : _foregroundSeconds >=
                  (backupReady
                      ? 12
                      : primed
                      ? 30
                      : 22) &&
              !_awaitingMedia &&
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
