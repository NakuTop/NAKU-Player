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

  // Long episode/source menus rebuild on selection. Share their immutable
  // base styles so equivalent rows also compare equal to ThemeData.
  static final _styles = [
    for (final active in [false, true])
      for (final centered in [false, true]) _style(active, centered),
  ];

  static ButtonStyle style({
    bool primary = false,
    bool chosen = false,
    bool centered = true,
  }) => _styles[(primary || chosen ? 2 : 0) + (centered ? 1 : 0)];

  static ButtonStyle _style(bool active, bool centered) => ButtonStyle(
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
      if (active) return selected;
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
      TextStyle(
        fontFamily: 'MI_Sans_Regular',
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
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

class _CinemaTVFocusState extends State<CinemaTVFocus>
    with SingleTickerProviderStateMixin {
  bool _focused = false;
  bool _reduced = false;
  AnimationController? _lift;

  void _changeFocus(bool focused) {
    if (focused == _focused) return;
    setState(() => _focused = focused);
    // Never keep a chain of partly raised posters animating behind a held
    // D-pad key. Unvisited cards have no ticker at all.
    if (!focused) {
      _lift?.stop();
      return;
    }
    if (!_reduced && widget.scale != 1) {
      (_lift ??= AnimationController(
        vsync: this,
        duration: CinemaTVMotion.focus,
      )).forward(from: 0);
    }
    if (Scrollable.maybeOf(context) == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focused) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      // A restored focus can lie before the leading edge, including in
      // horizontal rails nested inside the home page's vertical scroller.
      final scale = _reduced ? 1.0 : widget.scale;
      box.showOnScreen(
        rect: Rect.fromCenter(
          center: box.size.center(Offset.zero),
          width: box.size.width * scale,
          height: box.size.height * scale,
        ),
        duration: _reduced ? Duration.zero : CinemaTVMotion.focus,
        curve: CinemaTVMotion.curve,
      );
    });
  }

  @override
  void dispose() {
    _lift?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!NakuDevice.isTV) return widget.child;
    _reduced = MediaQuery.disableAnimationsOf(context);
    final lift = _lift;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _changeFocus,
      child: ScaleTransition(
        scale: !_focused || _reduced || lift == null
            ? const AlwaysStoppedAnimation(1.0)
            : lift
                  .drive(CurveTween(curve: CinemaTVMotion.curve))
                  .drive(Tween<double>(begin: 1, end: widget.scale)),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Reuse the artwork and text display list while the outer
            // transform and focus ring change.
            RepaintBoundary(child: widget.child),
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
