import 'dart:async';

/// Order probes only within the same quality tier. No names or URLs are saved.
/// Measurements are scoped to the network epoch, in memory, as on macOS.
class CinemaTVRouteExperience {
  static final shared = CinemaTVRouteExperience();
  final _entries = <(int, String), ({int ms, DateTime time})>{};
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

/// Local jumps get a leading seek. Cross-window jumps wait for the user
/// to settle before asking Mini to create a replacement decoder.
class CinemaTVSeekGate {
  Timer? _timer;
  Duration? pending;
  bool _closed = false;

  void issue(
    Duration target, {
    required bool cold,
    required void Function(Duration) send,
  }) {
    if (_closed) return;
    final wait = cold || _timer != null;
    _timer?.cancel();
    pending = target;
    _timer = Timer(Duration(milliseconds: cold ? 155 : 95), () {
      _timer = null;
      pending = null;
      if (wait && !_closed) send(target);
    });
    if (!wait) send(target);
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    pending = null;
  }
}
