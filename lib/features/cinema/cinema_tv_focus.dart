import 'package:flutter/material.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_tv_motion.dart';

/// White is reserved for the current D-pad target. Selection stays visible
/// independently (a check mark and a quieter, tinted surface).
abstract final class CinemaTVButtons {
  static const ink = Color(0xff101114);
  static const focus = Color(0xfffafafa);
  static const surface = Color(0xff292b31);
  static const disabled = Color(0xff9699a4);
  static const line = Color(0x44ffffff);
  static const selected = Color(0xff424754);

  static ButtonStyle style({
    bool primary = false,
    bool chosen = false,
    bool centered = true,
  }) => ButtonStyle(
    animationDuration: Duration.zero,
    alignment: centered ? Alignment.center : Alignment.centerLeft,
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return disabled;
      if (states.contains(WidgetState.focused)) return ink;
      return Colors.white;
    }),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return const Color(0xff24252a);
      if (states.contains(WidgetState.focused)) return focus;
      if (primary || chosen) return selected;
      return surface;
    }),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    side: WidgetStateProperty.resolveWith(
      (states) => BorderSide(
        color: states.contains(WidgetState.focused) ? focus : line,
        width: states.contains(WidgetState.focused) ? 3 : 1,
      ),
    ),
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
    ),
    minimumSize: const WidgetStatePropertyAll(Size(72, 46)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

/// Draw above poster pixels so the remote focus remains visible on every image.
class CinemaTVFocus extends StatefulWidget {
  const CinemaTVFocus({
    super.key,
    required this.child,
    this.radius = 14,
    this.scale = 1.035,
  });
  final Widget child;
  final double radius, scale;
  @override
  State<CinemaTVFocus> createState() => _CinemaTVFocusState();
}

class _CinemaTVFocusState extends State<CinemaTVFocus> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    if (!NakuDevice.isTV) return widget.child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (v) {
        setState(() => _focused = v);
        if (v) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _focused) {
              Scrollable.ensureVisible(
                context,
                duration: CinemaTVMotion.duration(
                  context,
                  CinemaTVMotion.focus,
                ),
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
              );
            }
          });
        }
      },
      child: AnimatedScale(
        scale: _focused ? widget.scale : 1,
        duration: CinemaTVMotion.duration(context, CinemaTVMotion.focus),
        curve: CinemaTVMotion.curve,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            widget.child,
            if (_focused)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    key: const ValueKey('tv-remote-focus-ring'),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(widget.radius),
                      border: Border.all(color: Colors.white, width: 3),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          (widget.radius - 3).clamp(0, widget.radius),
                        ),
                        border: Border.all(color: Colors.black87, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
