import 'dart:async';
import 'dart:math' as math;

/// Only the unconsumed part of the media budget is available for disk spill.
/// Committed rewind slots are reusable. Never spend the quota a second time.
abstract final class MacPlaybackBudget {
  static bool previewMayFetch({
    required bool hidden,
    required bool paused,
    required Duration ahead,
    required bool draining,
    required bool restricted,
  }) =>
      !hidden &&
      !draining &&
      !restricted &&
      (paused || ahead > const Duration(seconds: 14));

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
    double? supplyRatio,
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
    // A single slow lane is not a deficit. Use smoothed contiguous supply,
    // not the sum of parallel transfers. Do not override a short user cap.
    final marginal =
        supplyRatio != null &&
        supplyRatio.isFinite &&
        supplyRatio > 0 &&
        supplyRatio < 1.25 * rate;
    final horizon = battery
        ? math.min(chosen, 60)
        : (atRisk || paused && !economy) && chosen >= 300
        ? 600
        : marginal && chosen >= 300 && !hidden && !(paused && economy)
        ? math.max(chosen, 450)
        : chosen;
    final speed = rate.isFinite ? rate.clamp(1.0, 3.0) : 1.0;
    final target = (horizon * (mbps.clamp(0.1, 512) * 125000) * speed).ceil();
    return math.min(target, room) ~/ (3 * mib) * (3 * mib);
  }

  /// Avoid fighting the external audio clock. A screen change or a rate
  /// change does not reopen the file or replace the user's preference.
  static bool motion({
    required bool requested,
    required bool light,
    required bool externalAudio,
    required int refreshHz,
    required double? sourceFps,
    required double rate,
  }) {
    if (!requested || light || externalAudio) return false;
    if (sourceFps == null ||
        !sourceFps.isFinite ||
        sourceFps <= 0 ||
        refreshHz <= 0 ||
        !rate.isFinite ||
        rate <= 0) {
      return true;
    }
    return sourceFps * rate < refreshHz * .995;
  }

  /// The embedded Flutter texture is 8-bit BGRA, including on an EDR panel.
  /// Map only media whose decoded transfer function actually requires it.
  static Map<String, String> outputFor(String transfer) => switch (transfer) {
    'pq' || 'hlg' || 'smpte2084' || 'arib-std-b67' => const {
      'target-prim': 'bt.709',
      'target-trc': 'srgb',
      'tone-mapping': 'bt.2390',
    },
    _ => const {},
  };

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

/// Bounded, in-memory only. An observation changes the order in which
/// independent probes start. It cannot qualify a source or force a winner.
class MacRouteExperience {
  static final shared = MacRouteExperience();
  final _entries = <(int, String), ({int ms, DateTime time})>{};
  // Different routes from one provider can use unrelated CDNs. Store a
  // process-local opaque label, never a signed episode URL or viewing history.
  static String routeId(String provider, String route) =>
      '${provider.length}:$provider:${route.trim().toLowerCase().hashCode}';

  void record(
    int? network,
    String source,
    DateTime now, {
    required int width,
    required int height,
    required int firstFrameMs,
    required bool stalled,
  }) {
    if (network == null ||
        source.isEmpty ||
        width != 1920 ||
        height != 1080 ||
        firstFrameMs < 0) {
      return;
    }
    final key = (network, source);
    final old = _entries.remove(key);
    final sample = stalled ? 12000 : firstFrameMs.clamp(50, 8000);
    final prior = old != null && now.difference(old.time).inMinutes < 45;
    final ms = prior && !stalled ? (old.ms + sample * 2) ~/ 3 : sample;
    while (_entries.length >= 96) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = (ms: ms, time: now);
  }

  int priority(int? network, String source, DateTime now) {
    const unknown = 2400;
    if (network == null) return unknown;
    final entry = _entries[(network, source)];
    if (entry == null ||
        now.isBefore(entry.time) ||
        now.difference(entry.time).inMinutes >= (entry.ms >= 8000 ? 5 : 45)) {
      return unknown;
    }
    return entry.ms;
  }

  List<T> schedule<T>(
    Iterable<T> values,
    int? network,
    String Function(T) source,
  ) {
    if (network == null) return values.toList();
    final now = DateTime.now();
    final sorted =
        values.indexed
            .map((v) => (priority(network, source(v.$2), now), v))
            .toList()
          ..sort(
            (a, b) => a.$1 != b.$1
                ? a.$1.compareTo(b.$1)
                : a.$2.$1.compareTo(b.$2.$1),
          );
    return sorted.map((e) => e.$2.$2).toList();
  }
}

/// A single click reaches mpv immediately. Fast repeated keyboard or pointer
/// jumps get one trailing seek to the final destination, with no stale writes.
class MacSeekGate {
  Timer? _timer;
  bool _closed = false;
  void issue(void Function() seek) {
    if (_closed) return;
    final burst = _timer != null;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 100), () {
      _timer = null;
      if (burst && !_closed) seek();
    });
    if (!burst) seek();
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
  }
}

/// The renderer may expose a size before mpv has negotiated its decoder or
/// transfer function. Never interpret a failed property read as hardware.
class MacDecoderProfile {
  (int, int)? _size;
  Duration _next = Duration.zero;
  String? decoder, transfer;
  bool? get software => decoder == null ? null : decoder == 'no';
  bool _mapped = false;
  bool get mapped => _mapped;
  int _misses = 0;
  bool due(Duration now, int width, int height) {
    if (width <= 0 || height <= 0) return false;
    if (_size != (width, height)) {
      _size = (width, height);
      decoder = transfer = null;
      _misses = 0;
      _next = now;
    }
    return now >= _next;
  }

  void accept(Duration now, String? engine, String? gamma) {
    String? known(String? s) => switch (s?.trim().toLowerCase()) {
      null || '' || 'unknown' || 'auto' || 'unavailable' || 'n/a' => null,
      final value => value,
    };
    final hw = known(engine), trc = known(gamma);
    decoder = hw ?? decoder;
    transfer = trc ?? transfer;
    if (hw != null && trc != null) {
      _misses = 0;
      _next = now + const Duration(seconds: 20);
    } else {
      _next = now + Duration(seconds: 1 << math.min(_misses++, 4));
    }
  }

  Map<String, String> get pendingOutput {
    if (transfer == null) return const {};
    final output = MacPlaybackBudget.outputFor(transfer!);
    if (output.isNotEmpty == _mapped) return const {};
    return output.isNotEmpty
        ? output
        : const {
            'target-prim': 'auto',
            'target-trc': 'auto',
            'tone-mapping': 'auto',
          };
  }

  void applied(Map<String, String> output) {
    if (output.isNotEmpty) _mapped = output['target-trc'] == 'srgb';
  }
}

/// A path change invalidates transport measurements but is not a playback
/// failure. Wait for a real gap, without resetting the grace period for every
/// interface notification in the same network transition.
class MacNetworkHandoff {
  Duration? _changed, _blocked;
  Duration _last = Duration.zero;
  Duration _cooldown = Duration.zero;
  bool get pending => _changed != null;

  void changed(Duration now, Duration position) {
    if (now < _cooldown || pending) return;
    _changed = now;
    _last = position;
  }

  void cancel() {
    _changed = _blocked = null;
  }

  bool needsReopen(
    Duration now,
    Duration position, {
    required bool buffering,
    required bool playIntent,
  }) {
    final changed = _changed;
    if (changed == null) return false;
    if (!playIntent || now - changed >= const Duration(seconds: 30)) {
      cancel();
      return false;
    }
    if (!buffering || position != _last) {
      _blocked = null;
      _last = position;
      return false;
    }
    _blocked ??= now;
    if (now - _blocked! < const Duration(seconds: 2)) return false;
    cancel();
    _cooldown = now + const Duration(seconds: 30);
    return true;
  }
}
