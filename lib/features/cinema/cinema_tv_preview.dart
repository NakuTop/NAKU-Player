import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Per playback. Retain recent low-resolution frames already presented by
/// the SurfaceView. Never request a seek, a second decoder or a network read.
class CinemaTVRecentFrames {
  static const limit = 30;
  static const _spacing = Duration(seconds: 9);
  final _frames = <Duration, MemoryImage>{};
  Duration? _last;
  bool _busy = false, _closed = false;
  int _failures = 0;

  MemoryImage? near(Duration target) {
    if (_closed || _frames.isEmpty) return null;
    MemoryImage? hit;
    var distance = const Duration(seconds: 4);
    for (final frame in _frames.entries) {
      final gap = (frame.key - target).abs();
      if (gap <= distance) {
        distance = gap;
        hit = frame.value;
      }
    }
    return hit;
  }

  Future<void> sample({
    required Duration now,
    required Duration position,
    required Future<Uint8List?> Function() capture,
    required bool Function() current,
  }) async {
    if (_closed ||
        _busy ||
        _failures >= 2 ||
        position.isNegative ||
        _last != null && now - _last! < _spacing ||
        near(position) != null) {
      return;
    }
    _last = now;
    _busy = true;
    try {
      final bytes = await capture();
      if (_closed || !current()) return;
      if (bytes == null ||
          bytes.length < 4 ||
          bytes.length > 56 * 1024 ||
          bytes[0] != 0xff ||
          bytes[1] != 0xd8) {
        _failures++;
        return;
      }
      _failures = 0;
      if (_frames.length >= limit) {
        unawaited(_frames.remove(_frames.keys.first)!.evict());
      }
      _frames[position] = MemoryImage(bytes);
    } catch (_) {
      _failures++;
    } finally {
      _busy = false;
    }
  }

  void close() {
    _closed = true;
    for (final image in _frames.values) {
      unawaited(image.evict());
    }
    _frames.clear();
  }
}

class CinemaTVRecentStill extends StatelessWidget {
  const CinemaTVRecentStill({super.key, required this.frame});
  final MemoryImage frame;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(9),
    child: Image(
      image: frame,
      fit: BoxFit.contain,
      height: MediaQuery.sizeOf(context).height < 480 ? 72 : 108,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  );
}
