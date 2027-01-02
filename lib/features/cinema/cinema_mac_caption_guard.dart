import 'dart:async';
import 'dart:typed_data';

/// Only a small, transient greyscale band crosses the Flutter bridge. The
/// decoder supplies a video-only BGRA buffer, with possible per-row padding.
Map<String, Object>? cinemaCaptionBand(
  Uint8List pixels,
  int width,
  int height,
) {
  if (width < 320 ||
      height < 160 ||
      width > 8192 ||
      height > 4320 ||
      pixels.length % height != 0) {
    return null;
  }
  final stride = pixels.length ~/ height;
  if (stride < width * 4 || stride > width * 4 + 512) return null;
  // Keep a consistent OCR glyph size. Integer strides collapsed 1080p
  // samples to 960px and lost small bilingual lines in dark scenes.
  final w = width > 1280 ? 1280 : width;
  final h = height * w ~/ (3 * width);
  if (w * h > 1024 * 1024 || h < 36) return null;
  final band = Uint8List(w * h);
  final base = height - height ~/ 3;
  final columns = Uint16List(w);
  for (int x = 0; x < w; x++) {
    columns[x] = (x * width ~/ w) * 4;
  }
  var dst = 0;
  for (int y = 0; y < h; y++) {
    final row = (base + y * height ~/ (3 * h)) * stride;
    for (int x = 0; x < w; x++) {
      final p = row + columns[x];
      band[dst++] = (pixels[p] + 2 * pixels[p + 1] + pixels[p + 2]) >> 2;
    }
  }
  return {'pixels': band, 'width': w, 'height': h};
}

typedef CinemaCaptionMark = ({int id, double y, bool pair});

/// One guard per playing file. No timer, saved frames, subtitle strings or
/// cross-file detection state. Advance on media time, not time spent buffering.
class CinemaMacCaptionGuard {
  CinemaMacCaptionGuard(this.read, {this.reserve});
  final void Function(double fraction)? reserve;
  final Future<CinemaCaptionMark?> Function() read;
  final _seen = <int, CinemaCaptionMark>{};
  Duration _next = Duration.zero;
  Duration? _position;
  int _epoch = 0, _misses = 0, _probes = 0;
  bool _busy = false, _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    reserve?.call(0);
    _epoch++;
    _seen.clear();
  }

  void tick(
    Duration now, {
    required bool dialogue,
    required bool Function() current,
    required void Function() confirmed,
  }) {
    if (_closed) return;
    final last = _position;
    _position = now;
    if (last != null &&
        (now < last || now - last > const Duration(seconds: 5))) {
      _next = now;
      reserve?.call(0);
      _epoch++;
      _misses = 0;
      _seen.clear();
    }
    if (now < _next || _busy || !dialogue || !current()) return;
    // Cap work for protected or permanently unreadable surfaces, even if
    // the viewer repeatedly seeks and resets the media-time backoff.
    if (_probes >= 64 && _seen.isEmpty || _probes >= 68) {
      close();
      return;
    }
    _probes++;
    _busy = true;
    _next = now + const Duration(milliseconds: 1800);
    unawaited(_sample(now, _epoch, current, confirmed));
  }

  Future<void> _sample(
    Duration now,
    int ticket,
    bool Function() current,
    void Function() confirmed,
  ) async {
    try {
      CinemaCaptionMark? mark;
      try {
        mark = await read();
      } catch (_) {
        // A busy surface or unavailable Vision request cannot disable captions.
      }
      if (_closed || ticket != _epoch || !current()) return;
      if (mark == null ||
          mark.id == 0 ||
          !mark.y.isFinite ||
          mark.y < .03 ||
          mark.y > .86 ||
          _seen.containsKey(mark.id)) {
        _misses++;
        if (_misses >= 3) reserve?.call(0);
        if (_misses >= 4) _seen.clear();
        if (_misses >= 3) {
          final gap = _misses < 6
              ? 7
              : _misses < 10
              ? 20
              : _misses < 16
              ? 60
              : 240;
          _next = now + Duration(seconds: gap);
        }
        return;
      }
      _misses = 0;
      if (_seen.length >= 6) _seen.remove(_seen.keys.first);
      _seen[mark.id] = mark;
      final line = mark;
      final aligned = _seen.values.where((v) => (v.y - line.y).abs() <= .10);
      // Two changing bilingual captions or three changing Chinese lines at
      // the same baseline. A logo or a paused title card cannot qualify.
      if (aligned.length >= 3 || aligned.where((v) => v.pair).length >= 2) {
        close();
        confirmed();
      } else {
        // Vision coordinates are bottom-up in the lower third of the frame.
        // Separate a possible second line without discarding any dialogue.
        reserve?.call((line.y / 3 + .085).clamp(.16, .34));
      }
    } finally {
      _busy = false;
    }
  }
}
