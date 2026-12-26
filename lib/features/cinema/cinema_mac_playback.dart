import 'dart:math' as math;

/// Only the unconsumed part of the media budget is available for disk spill.
/// Committed rewind slots are reusable. Never spend the quota a second time.
abstract final class MacPlaybackBudget {
  static const mib = 1 << 20;

  // Preserve more RAM for decoder surfaces and playback windows on large
  // streams. These are ceilings, never a reason to grow the app's caches.
  static ({int images, int frames}) visuals({
    required bool limited,
    required bool original,
    required int playerBytes,
  }) => limited
      ? (images: 16 * mib, frames: 2)
      : original || playerBytes >= 128 * mib
      ? (images: 32 * mib, frames: 6)
      : (images: 48 * mib, frames: 12);

  static int reserve({
    required double mbps,
    required int quota,
    required int occupied,
    required bool enabled,
    required bool metered,
    required bool battery,
    required bool constrained,
    required bool paused,
    required bool economy,
    required bool hidden,
    required bool atRisk,
    required int preferredSeconds,
    double rate = 1,
  }) {
    if (!enabled ||
        !mbps.isFinite ||
        mbps <= 0 ||
        metered ||
        constrained ||
        (paused && (hidden || battery) && economy)) {
      return 0;
    }
    final room = math.min(1536 * mib, quota - occupied);
    if (room < 3 * mib) return 0;
    // Respect a deliberately short user setting. The automatic extension
    // is only available with the default horizon or a longer one.
    final chosen = preferredSeconds.clamp(30, 600);
    final horizon = battery
        ? math.min(chosen, 60)
        : (atRisk || paused && !economy) && chosen >= 300
        ? 600
        : chosen;
    final speed = rate.isFinite ? rate.clamp(1.0, 3.0) : 1.0;
    final target = (horizon * (mbps.clamp(0.1, 512) * 125000) * speed).ceil();
    return math.min(target, room) ~/ (3 * mib) * (3 * mib);
  }

  static bool mayPrepare({
    required bool pinned,
    required bool metered,
    required bool constrained,
    required bool buffering,
    required bool playing,
    required bool atRisk,
    required int localSeconds,
  }) =>
      atRisk &&
      !pinned &&
      !metered &&
      !constrained &&
      playing &&
      localSeconds < 4 &&
      !buffering;
}

/// Avoid toggling video filters at every sample. Restore the user's choices
/// only after sustained healthy playback. Decoder selection stays unchanged.
class MacVideoLoad {
  bool light = false;
  Duration? _healthy;
  bool update({
    required Duration now,
    required bool hot,
    required bool overloaded,
    required bool stable,
    required bool softwareUhd,
  }) {
    final before = light;
    if (hot || overloaded || softwareUhd) {
      light = true;
      _healthy = null;
    } else if (!stable) {
      _healthy = null;
    } else if (light &&
        now - (_healthy ??= now) >= const Duration(seconds: 12)) {
      light = false;
      _healthy = null;
    }
    return before != light;
  }
}
