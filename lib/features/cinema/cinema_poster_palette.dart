import 'dart:ui' as ui;
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show compute, defaultTargetPlatform, TargetPlatform, listEquals;

import 'package:flutter/painting.dart';

const cinemaNeutralLampColor = Color(0xFFE3E7ED);

/// Retain an actual sampled hue, lifting only its lightness for a visible tube.
/// Neutral artwork remains neutral instead of acquiring an invented accent.
Color cinemaPosterLampColor(List<Color> palette) {
  if (palette.isEmpty) return cinemaNeutralLampColor;
  var tint = HSLColor.fromColor(palette.first);
  for (final color in palette.skip(1)) {
    final candidate = HSLColor.fromColor(color);
    if (candidate.saturation > tint.saturation) tint = candidate;
  }
  return tint
      .withAlpha(1)
      .withLightness(tint.lightness.clamp(.68, .82))
      .toColor();
}

/// Sample once per decoded artwork, with a small bounded readback. The caller
/// retains ownership of [image]; no full-size pixel buffer is ever requested.
Future<List<Color>> cinemaPosterPalette(ui.Image image) async {
  const width = 36, height = 24;
  final source = image.clone();
  ui.Picture? picture;
  ui.Image? thumbnail;
  try {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      source,
      Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      const Rect.fromLTWH(0, 0, 36, 24),
      Paint()..filterQuality = FilterQuality.low,
    );
    picture = recorder.endRecording();
    thumbnail = await picture.toImage(width, height);
    final pixels = await thumbnail.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    if (pixels == null) return const [];
    final bytes = Uint8List.view(
      pixels.buffer,
      pixels.offsetInBytes,
      pixels.lengthInBytes,
    );
    if (defaultTargetPlatform != TargetPlatform.macOS) return _sample(bytes);
    // Coalesce repeated sampling of the same artwork without retaining the
    // decoded poster. Only thumbnail bytes travel to the worker isolate.
    for (final entry in _recent.entries) {
      if (listEquals(entry.key, bytes)) return await entry.value;
    }
    if (_recent.length >= 8) _recent.remove(_recent.keys.first);
    final sample = compute(_sample, bytes, debugLabel: 'NAKU poster colors');
    _recent[bytes] = sample;
    try {
      return await sample;
    } catch (_) {
      _recent.remove(bytes);
      return _sample(bytes);
    }
  } finally {
    thumbnail?.dispose();
    picture?.dispose();
    source.dispose();
  }
}

final _recent = <Uint8List, Future<List<Color>>>{};

List<Color> _sample(Uint8List pixels) {
  final sums = List.generate(3, (_) => List<double>.filled(4, 0));
  for (int offset = 0; offset + 3 < pixels.length; offset += 4) {
    if (pixels[offset + 3] < 128) continue;
    final r = pixels[offset] / 255,
        g = pixels[offset + 1] / 255,
        b = pixels[offset + 2] / 255;
    final high = math.max(r, math.max(g, b));
    final low = math.min(r, math.min(g, b));
    if (high < .08 || (low > .92 && high - low < .08)) continue;
    final weight = .25 + (high - low) * .75;
    final bucket = sums[offset ~/ 4 % 36 ~/ 12];
    bucket[0] += r * weight;
    bucket[1] += g * weight;
    bucket[2] += b * weight;
    bucket[3] += weight;
  }
  final valid = sums.where((sum) => sum[3] > 0).toList();
  if (valid.isEmpty) return const [];
  return List.unmodifiable([
    for (final sum in sums)
      Color.from(
        alpha: 1,
        red: (sum[3] == 0 ? valid.first[0] / valid.first[3] : sum[0] / sum[3])
            .clamp(0.0, 1.0),
        green: (sum[3] == 0 ? valid.first[1] / valid.first[3] : sum[1] / sum[3])
            .clamp(0.0, 1.0),
        blue: (sum[3] == 0 ? valid.first[2] / valid.first[3] : sum[2] / sum[3])
            .clamp(0.0, 1.0),
      ),
  ]);
}
