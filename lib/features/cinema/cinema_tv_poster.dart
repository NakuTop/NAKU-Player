import 'package:flutter/widgets.dart';

/// Keep the decoded poster LRU small enough to leave room for MediaCodec.
/// Live image listeners and disk entries have independent lifetimes.
void limitCinemaTVImageCache(ImageCache cache) {
  const bytes = 48 * 1024 * 1024;
  if (cache.maximumSizeBytes > bytes) cache.maximumSizeBytes = bytes;
  if (cache.maximumSize > 128) cache.maximumSize = 128;
}

/// Decode once at the focused size. Small layout differences should reuse
/// the same resized image rather than decoding it again when focus moves.
int cinemaTVPosterDecodeWidth(double logicalWidth, double pixelRatio) {
  final physical = logicalWidth * pixelRatio * 1.1;
  if (!physical.isFinite) return 640;
  return (physical.clamp(256, 640) / 64).ceil() * 64;
}

Widget cinemaTVSizedPoster(Widget Function(int width) build) => LayoutBuilder(
  builder: (context, bounds) => build(
    cinemaTVPosterDecodeWidth(
      bounds.maxWidth,
      MediaQuery.devicePixelRatioOf(context),
    ),
  ),
);
