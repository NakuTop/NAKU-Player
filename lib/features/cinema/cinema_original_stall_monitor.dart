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
  // A TV may show a preview frame before Media3 opens its 3.5 s start
  // gate. After 6 s of rebuffering it can resume at the normal 2.5 s gate.
  static const _tvStartBuffer = Duration(milliseconds: 3500);
  static const _tvResumeBuffer = Duration(milliseconds: 2500);
  static const _tvRebufferGrace = Duration(seconds: 6);
  static const _tvStartupGrace = Duration(seconds: 14);
  static const _growthWindow = Duration(seconds: 4);
  static const _decoderSettle = Duration(seconds: 6);
  static const _frameWindow = Duration(seconds: 2);
  static const _sustainedDecoderPressure = Duration(seconds: 8);

  ({DateTime time, Duration position, int? rendered, int? dropped})? _last;
  DateTime? _starvingSince, _healthySince, _decoderReadySince, _dropSince;
  final _spells = ListQueue<({DateTime start, DateTime end})>();
  final _tvBuffer = ListQueue<({DateTime time, Duration ahead})>();
  bool _tvAdvanced = false;
  ({DateTime time, Duration position, int rendered, int dropped})?
  _frameBaseline;
  ({DateTime time, int inputs, int rendered, Duration position})? _frozenVideo;

  void reset() {
    _last = null;
    _starvingSince = null;
    _healthySince = null;
    _spells.clear();
    _tvBuffer.clear();
    _tvAdvanced = false;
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
    bool television = false,
    bool awaitingRefill = false,
    bool readingMini = false,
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
    if (television && !_tvAdvanced && !noProgress) {
      // The initial fill is not evidence of a repeated stall.
      _tvAdvanced = true;
      _starvingSince = null;
      _spells.clear();
    }
    final starving =
        buffering &&
        noProgress &&
        !wallBuffer.isNegative &&
        (television ? wallBuffer < _tvStartBuffer : wallBuffer <= _nearlyEmpty);
    if (television && starving) {
      _tvBuffer.addLast((time: now, ahead: wallBuffer));
      while (_tvBuffer.length > 1 &&
          now.difference(_tvBuffer.elementAt(1).time) >= _growthWindow) {
        _tvBuffer.removeFirst();
      }
    } else {
      _tvBuffer.clear();
    }
    // A recovered stream earns a clean slate. Short gaps separated by sustained
    // healthy playback are weaker evidence than persistent rebuffers.
    if (!buffering && !noProgress && wallBuffer >= _healthyBuffer) {
      final healthySince = _healthySince ??= now;
      if (now.difference(healthySince) >= _starvationRecovery) _spells.clear();
    } else {
      _healthySince = null;
    }
    if (_sampleStarvation(now, starving, last?.time) &&
        (!television || !_allowTVRefill(now, awaitingRefill, readingMini))) {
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

  bool _allowTVRefill(DateTime now, bool awaiting, bool reading) {
    final stalled = now.difference(_starvingSince!);
    // Respect the native refill gate, even during the second stall. A missing
    // callback or a trickle of packets must not suppress recovery indefinitely.
    if (awaiting && stalled < const Duration(seconds: 11)) return true;
    if (reading && stalled < const Duration(seconds: 15)) return true;
    if (stalled < (_tvAdvanced ? _tvRebufferGrace : _tvStartupGrace)) {
      return true;
    }
    final first = _tvBuffer.first;
    final last = _tvBuffer.last;
    final gain = last.ahead - first.ahead;
    final elapsed = last.time.difference(first.time);
    // A Mini can deliver a preview before Media3's paced opening gate.
    // Keep that data instead of reopening the same remote file from scratch.
    // Credit only measurable playout growth and only during the first fill.
    if (!_tvAdvanced &&
        reading &&
        stalled < const Duration(seconds: 24) &&
        elapsed >= const Duration(seconds: 3) &&
        last.ahead >= _tvResumeBuffer &&
        gain >= const Duration(milliseconds: 125)) {
      return true;
    }
    // Ignore timestamp noise. Require a recent burst, or enough sustained
    // growth to reach the gate within one more short allowance. A plateau
    // loses the allowance without resetting the accumulated waiting time.
    if (gain < const Duration(milliseconds: 250) || elapsed <= Duration.zero) {
      return false;
    }
    final target = _tvAdvanced ? _tvResumeBuffer : _tvStartBuffer;
    final grace = _tvAdvanced ? const Duration(seconds: 2) : _tvRebufferGrace;
    return gain * 2 >= elapsed ||
        last.ahead + gain * (grace.inMicroseconds / elapsed.inMicroseconds) >=
            target;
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

/// A bitrate alone cannot distinguish backpressure from a drying buffer.
/// Use the change in *playable time* (position + buffered duration) instead.
/// This works for HTTP, HLS, swarm and cloud even without a declared bitrate.
class CinemaSupplyForecast {
  final _samples = ListQueue<({Duration t, Duration pos, Duration ahead})>();
  Duration? _emptySince;
  double? secondsToEmpty;
  bool get atRisk => secondsToEmpty != null && secondsToEmpty! <= 10;
  void reset() {
    _samples.clear();
    _emptySince = null;
    secondsToEmpty = null;
  }

  bool sample({
    required Duration elapsed,
    required Duration position,
    required Duration ahead,
    required bool playing,
    required bool buffering,
    required double rate,
  }) {
    if (!playing ||
        rate <= 0 ||
        !rate.isFinite ||
        ahead.isNegative ||
        ahead > const Duration(seconds: 30)) {
      reset();
      return false;
    }
    if (_samples.isNotEmpty) {
      final last = _samples.last;
      final dt = (elapsed - last.t).inMilliseconds;
      final delta = (position - last.pos).inMilliseconds;
      if (dt < 0 || dt > 3000 || delta < -300 || delta > rate * dt + 1200) {
        reset();
      } else if (dt < 240) {
        return false;
      }
    }
    _samples.add((t: elapsed, pos: position, ahead: ahead));
    while (elapsed - _samples.first.t > const Duration(seconds: 8)) {
      _samples.removeFirst();
    }
    final base = _samples.first;
    final ms = (elapsed - base.t).inMilliseconds;
    final gained = (position + ahead - base.pos - base.ahead).inMilliseconds;
    secondsToEmpty = null;
    if (ms >= 4500 &&
        ahead < const Duration(seconds: 9) &&
        base.ahead - ahead > const Duration(milliseconds: 1600)) {
      final drain = rate - (gained / ms).clamp(0, rate);
      if (drain > 0.25) secondsToEmpty = ahead.inMilliseconds / (1000 * drain);
    }
    if (!buffering || ahead > const Duration(milliseconds: 600)) {
      _emptySince = null;
      return false;
    }
    _emptySince ??= elapsed;
    // Never interrupt healthy video based on a projection alone.
    return atRisk &&
        elapsed - _emptySince! >= const Duration(milliseconds: 1300);
  }
}
