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
  static const _rollingStarvation = Duration(seconds: 8);
  static const _activeSpellMinimum = Duration(seconds: 4);
  static const _starvationRecovery = Duration(seconds: 6);
  static const _healthyBuffer = Duration(seconds: 3);
  static const _decoderSettle = Duration(seconds: 6);
  static const _frameWindow = Duration(seconds: 2);
  static const _sustainedDecoderPressure = Duration(seconds: 8);

  ({DateTime time, Duration position, int? rendered, int? dropped})? _last;
  DateTime? _starvingSince, _healthySince, _decoderReadySince, _dropSince;
  final _spells = ListQueue<({DateTime start, DateTime end})>();
  ({DateTime time, Duration position, int rendered, int dropped})?
  _frameBaseline;
  ({DateTime time, int inputs, int rendered, Duration position})? _frozenVideo;

  void reset() {
    _last = null;
    _starvingSince = null;
    _healthySince = null;
    _spells.clear();
    _resetDecoder();
  }

  void _resetDecoder() {
    _frameBaseline = null;
    _frozenVideo = null;
    _decoderReadySince = null;
    _dropSince = null;
  }

  OriginalStallReason? sample({
    required DateTime now,
    required Duration position,
    required bool expectedPlaying,
    required bool buffering,
    required Duration bufferedAhead,
    int? renderedFrames,
    int? droppedFrames,
    int? decoderInputs,
    double playbackRate = 1,
    double? videoFrameRate,
  }) {
    if (!expectedPlaying) {
      reset();
      return null;
    }

    final rate = playbackRate.isFinite && playbackRate > 0
        ? playbackRate.clamp(.25, 4).toDouble()
        : 1.0;
    final wallBuffer = bufferedAhead.isNegative
        ? bufferedAhead
        : Duration(microseconds: (bufferedAhead.inMicroseconds / rate).round());
    var last = _last;
    if (last != null) {
      final elapsed = now.difference(last.time);
      final movement = position - last.position;
      // Allow normal playback rates and sparse position updates. An explicit
      // seek should reset the monitor even when it lands close to the playhead.
      if (elapsed <= Duration.zero ||
          elapsed > _maxSampleGap ||
          movement.isNegative ||
          movement > elapsed * (rate + 1) + const Duration(seconds: 1)) {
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

    final previousRendered = last?.rendered;
    final videoAdvanced =
        previousRendered != null &&
        previousRendered >= 0 &&
        renderedFrames != null &&
        renderedFrames > previousRendered;
    final noProgress =
        !videoAdvanced &&
        (last == null || position - last.position <= _minimalProgress);
    final starving =
        buffering &&
        noProgress &&
        !wallBuffer.isNegative &&
        wallBuffer <= _nearlyEmpty;
    // A recovered stream earns a clean slate. Short gaps separated by sustained
    // healthy playback are weaker evidence than persistent rebuffers.
    if (!buffering && !noProgress && wallBuffer >= _healthyBuffer) {
      final healthySince = _healthySince ??= now;
      if (now.difference(healthySince) >= _starvationRecovery) _spells.clear();
    } else {
      _healthySince = null;
    }
    if (_sampleStarvation(now, starving, last?.time)) {
      reset();
      return OriginalStallReason.starvation;
    }

    if (buffering ||
        wallBuffer < _healthyBuffer ||
        // Intentional skips at fast playback rates can raise drop counters
        // even when the decoder and source are still functioning normally.
        rate > 1.25 ||
        renderedFrames == null ||
        droppedFrames == null ||
        renderedFrames < 0 ||
        droppedFrames < 0) {
      _resetDecoder();
      return null;
    }
    final previousDropped = last?.dropped;
    if ((previousRendered != null && renderedFrames < previousRendered) ||
        (previousDropped != null && droppedFrames < previousDropped)) {
      _resetDecoder();
    }
    final readySince = _decoderReadySince ??= now;
    if (now.difference(readySince) < _decoderSettle) return null;
    if (_videoInputsWithoutOutput(
          now,
          position,
          renderedFrames,
          decoderInputs,
          videoFrameRate,
        ) ||
        _sampleDecoder(
          now,
          position,
          renderedFrames,
          droppedFrames,
          videoFrameRate,
        )) {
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
    if (continuous < _activeSpellMinimum || _spells.isEmpty) return false;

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

  bool _videoInputsWithoutOutput(
    DateTime now,
    Duration position,
    int rendered,
    int? inputs,
    double? fps,
  ) {
    if (inputs == null ||
        inputs <= 0 ||
        fps == null ||
        !fps.isFinite ||
        fps < 8) {
      _frozenVideo = null;
      return false;
    }
    final baseline = _frozenVideo;
    if (baseline == null ||
        rendered != baseline.rendered ||
        inputs < baseline.inputs) {
      _frozenVideo = (
        time: now,
        inputs: inputs,
        rendered: rendered,
        position: position,
      );
      return false;
    }
    // Audio can continue to advance the clock while no video reaches the
    // surface. A held still frame alone does not prove the decoder is stuck.
    return now.difference(baseline.time) >= _sustainedDecoderPressure &&
        position - baseline.position >= const Duration(seconds: 4) &&
        inputs - baseline.inputs >= 16;
  }

  bool _sampleDecoder(
    DateTime now,
    Duration position,
    int rendered,
    int dropped,
    double? videoFrameRate,
  ) {
    final baseline = _frameBaseline;
    if (baseline != null && now.difference(baseline.time) < _frameWindow) {
      return false;
    }
    _frameBaseline = (
      time: now,
      position: position,
      rendered: rendered,
      dropped: dropped,
    );
    if (baseline == null) return false;

    final shown = rendered - baseline.rendered;
    final lost = dropped - baseline.dropped;
    final frames = shown + lost;
    final playedSeconds =
        (position - baseline.position).inMicroseconds / 1000000;
    final expected =
        videoFrameRate != null &&
            videoFrameRate.isFinite &&
            videoFrameRate >= 8 &&
            videoFrameRate <= 120
        ? playedSeconds * videoFrameRate
        : 0.0;
    // Cadence changes, keyframe catch-up and intermittent counter noise do
    // not prove overload when the displayed frame rate is near the source.
    final outputLagging = expected < 16 || shown < expected * .85;
    if (frames < 24 || lost * 5 < frames || !outputLagging) {
      _dropSince = null;
      return false;
    }
    final dropSince = _dropSince ??= baseline.time;
    return now.difference(dropSince) >= _sustainedDecoderPressure;
  }
}
