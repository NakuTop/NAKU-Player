import 'dart:collection';

enum OriginalStallReason { starvation, decoder }

/// Samples playback evidence from one original rendition after its first frame.
///
/// A negative `bufferedAhead` indicates unavailable telemetry. The caller
/// supplies play intent, which remains true during a network rebuffer.
class CinemaOriginalStallMonitor {
  static const _maxSampleGap = Duration(seconds: 5);
  static const _nearlyEmpty = Duration(milliseconds: 1200);
  static const _minimalProgress = Duration(milliseconds: 80);
  static const _continuousStarvation = Duration(seconds: 10);
  static const _spellMinimum = Duration(seconds: 2);
  static const _rollingWindow = Duration(seconds: 24);
  static const _rollingStarvation = Duration(seconds: 7);
  static const _healthyBuffer = Duration(seconds: 3);
  static const _frameWindow = Duration(seconds: 2);

  ({DateTime time, Duration position, int? rendered, int? dropped})? _last;
  DateTime? _starvingSince;
  final _spells = ListQueue<({DateTime start, DateTime end})>();
  ({DateTime time, int rendered, int dropped})? _frameBaseline;
  int _highDropWindows = 0;

  void reset() {
    _last = null;
    _starvingSince = null;
    _spells.clear();
    _frameBaseline = null;
    _highDropWindows = 0;
  }

  OriginalStallReason? sample({
    required DateTime now,
    required Duration position,
    required bool expectedPlaying,
    required bool buffering,
    required Duration bufferedAhead,
    int? renderedFrames,
    int? droppedFrames,
  }) {
    if (!expectedPlaying) {
      reset();
      return null;
    }

    var last = _last;
    if (last != null) {
      final elapsed = now.difference(last.time);
      final movement = position - last.position;
      // Allow normal playback rates and sparse position updates. An explicit
      // seek should reset the monitor even when it lands close to the playhead.
      if (elapsed <= Duration.zero ||
          elapsed > _maxSampleGap ||
          movement.isNegative ||
          movement > elapsed * 3 + const Duration(seconds: 1)) {
        reset();
        last = null;
      }
    }
    _last = (
      time: now,
      position: position,
      rendered: renderedFrames,
      dropped: droppedFrames,
    );

    final noProgress =
        last == null || position - last.position <= _minimalProgress;
    final starving =
        buffering &&
        noProgress &&
        !bufferedAhead.isNegative &&
        bufferedAhead <= _nearlyEmpty;
    if (_sampleStarvation(now, starving, last?.time)) {
      reset();
      return OriginalStallReason.starvation;
    }

    if (buffering ||
        bufferedAhead < _healthyBuffer ||
        renderedFrames == null ||
        droppedFrames == null ||
        renderedFrames < 0 ||
        droppedFrames < 0) {
      _frameBaseline = null;
      _highDropWindows = 0;
      return null;
    }
    final previousRendered = last?.rendered;
    final previousDropped = last?.dropped;
    if ((previousRendered != null && renderedFrames < previousRendered) ||
        (previousDropped != null && droppedFrames < previousDropped)) {
      _frameBaseline = null;
      _highDropWindows = 0;
    }
    if (_sampleDecoder(now, renderedFrames, droppedFrames)) {
      reset();
      return OriginalStallReason.decoder;
    }
    return null;
  }

  bool _sampleStarvation(DateTime now, bool starving, DateTime? lastTime) {
    final windowStart = now.subtract(_rollingWindow);
    while (_spells.isNotEmpty && !_spells.first.end.isAfter(windowStart)) {
      _spells.removeFirst();
    }
    final start = _starvingSince;
    if (!starving) {
      if (start != null &&
          lastTime != null &&
          lastTime.difference(start) >= _spellMinimum) {
        _spells.addLast((start: start, end: lastTime));
      }
      _starvingSince = null;
      return false;
    }
    if (start == null) {
      _starvingSince = now;
      return false;
    }

    final continuous = now.difference(start);
    if (continuous >= _continuousStarvation) return true;
    if (continuous < _spellMinimum || _spells.isEmpty) return false;

    var rolling = continuous;
    var spells = 1;
    for (final spell in _spells) {
      final clippedStart = spell.start.isBefore(windowStart)
          ? windowStart
          : spell.start;
      final duration = spell.end.difference(clippedStart);
      if (duration >= _spellMinimum) {
        spells++;
        rolling += duration;
      }
    }
    return spells >= 2 && rolling >= _rollingStarvation;
  }

  bool _sampleDecoder(DateTime now, int rendered, int dropped) {
    final baseline = _frameBaseline;
    if (baseline != null && now.difference(baseline.time) < _frameWindow) {
      return false;
    }
    _frameBaseline = (time: now, rendered: rendered, dropped: dropped);
    if (baseline == null) return false;

    final lost = dropped - baseline.dropped;
    final frames = rendered - baseline.rendered + lost;
    // Require an appreciable stream in two adjacent windows. Three drops in
    // 24 frames is the lowest sample that can be treated as decoder pressure.
    final highLoss = frames >= 24 && lost * 8 >= frames;
    _highDropWindows = highLoss ? _highDropWindows + 1 : 0;
    return _highDropWindows >= 2;
  }
}
