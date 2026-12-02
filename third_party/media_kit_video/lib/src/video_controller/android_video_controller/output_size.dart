import 'dart:math' as math;

/// Texture dimensions in physical pixels. The decoder retains its input size.
(int, int) androidOutputSize(int width, int height, (int, int)? display) {
  if (display == null || width <= 0 || height <= 0) return (width, height);
  final (panelWidth, panelHeight) = display;
  if (panelWidth < 64 || panelHeight < 64) return (width, height);
  final scale = math.min(panelWidth / width, panelHeight / height);
  if (scale >= 1) return (width, height);
  int fit(int input, int limit) =>
      ((input * scale / 2).round() * 2).clamp(2, limit & ~1);
  return (fit(width, panelWidth), fit(height, panelHeight));
}
