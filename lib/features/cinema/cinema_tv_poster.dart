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

Widget cinemaTVSizedPoster(Widget Function(int width) build) =>
    _SizedPoster(build);

class _SizedPoster extends StatefulWidget {
  const _SizedPoster(this.image);
  final Widget Function(int) image;
  @override
  State<_SizedPoster> createState() => _SizedPosterState();
}

class _SizedPosterState extends State<_SizedPoster> {
  Listenable? _waiting;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _waiting?.removeListener(_resume);
    _waiting = null;
    // A horizontal rail can itself be moving vertically. Delay the *builder*
    // (including its disk lookup and discovery fallback) for newly mounted
    // posters until a fast scroll ends. Existing images never disappear.
    for (final axis in Axis.values) {
      final position = Scrollable.maybeOf(context, axis: axis)?.position;
      if (position != null &&
          position.isScrollingNotifier.value &&
          position.recommendDeferredLoading(context)) {
        _waiting = position.isScrollingNotifier..addListener(_resume);
        break;
      }
    }
  }

  void _resume() {
    _waiting?.removeListener(_resume);
    setState(() => _waiting = null);
  }

  @override
  void dispose() {
    _waiting?.removeListener(_resume);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_waiting != null) return const ColoredBox(color: Color(0xff1c1d20));
    _started = true;
    // Invalidate when the parent supplies a fresh image, including a NAS
    // URL resolved after the cell first appeared. Within this build, only
    // crossing a resolution bucket requires replacing the image subtree.
    Widget? child;
    int? lastWidth;
    return LayoutBuilder(
      builder: (context, bounds) {
        final width = cinemaTVPosterDecodeWidth(
          bounds.maxWidth,
          MediaQuery.devicePixelRatioOf(context),
        );
        if (width != lastWidth) {
          child = widget.image(width);
          lastWidth = width;
        }
        return child!;
      },
    );
  }
}
