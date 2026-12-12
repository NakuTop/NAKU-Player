/// Record only contiguous, visible progress. A seek, frozen position or
/// background gap cannot qualify a transfer or release the startup reserve.
class CinemaPresentationProgress {
  int? _lastOriginalRendered;
  Duration? _wall, _media;
  Duration moving = Duration.zero;
  bool get sustained => moving >= const Duration(minutes: 2);
  void reset() {
    _lastOriginalRendered = null;
    _wall = _media = null;
    moving = Duration.zero;
  }

  bool get handoffReady => moving >= const Duration(milliseconds: 650);

  void sample(
    Duration wall,
    Duration position, {
    required bool playing,
    required double rate,
  }) {
    final before = _media, prior = _wall;
    _media = playing ? position : null;
    _wall = playing ? wall : null;
    if (!playing || prior == null || before == null) {
      moving = Duration.zero;
      return;
    }
    final elapsed = wall - prior, advance = position - before;
    final speed = rate.isFinite && rate > 0 ? rate.clamp(.25, 4) : 1.0;
    if (elapsed <= Duration.zero ||
        elapsed > const Duration(seconds: 4) ||
        advance.inMicroseconds < elapsed.inMicroseconds * speed * .32 ||
        advance.inMicroseconds >
            elapsed.inMicroseconds * speed * 1.8 + 250000) {
      moving = Duration.zero;
      return;
    }
    moving += elapsed;
  }

  /// Media3's position is also advanced by audio. A cumulative count above
  /// one is insufficient: require new output over each observed interval.
  void sampleOriginal(
    Duration wall,
    Duration position, {
    required bool playing,
    required double rate,
    required bool needsFrameCounter,
    int? rendered,
  }) {
    if (needsFrameCounter) {
      if (!playing || rendered == null || rendered < 1) {
        reset();
        return;
      }
      final previous = _lastOriginalRendered;
      if (previous == null || rendered <= previous) reset();
      _lastOriginalRendered = rendered;
    }
    sample(wall, position, playing: playing, rate: rate);
  }

  bool releaseReserve(Duration buffer, double rate) {
    final speed = rate.isFinite && rate > 0 ? rate.clamp(.25, 4) : 1.0;
    return moving >= const Duration(seconds: 8) &&
        buffer.inMilliseconds >= 3000 * speed;
  }
}
