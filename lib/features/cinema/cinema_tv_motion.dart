import 'package:flutter/material.dart';

/// Short, compositor-friendly TV movement. The system's Reduce Motion wins.
abstract final class CinemaTVMotion {
  static const focus = Duration(milliseconds: 110);
  static const panel = Duration(milliseconds: 150);
  static const page = Duration(milliseconds: 150);
  static const curve = Curves.easeOutCubic;
  static Duration duration(BuildContext context, Duration value) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : value;
}

class CinemaTVPageTransitions extends PageTransitionsBuilder {
  const CinemaTVPageTransitions();
  @override
  Duration get transitionDuration => CinemaTVMotion.page;
  @override
  Duration get reverseTransitionDuration => CinemaTVMotion.focus;
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    // A full-screen fade blends both routes and forces an opacity layer on
    // the TV. Move only the incoming page on a solid matte instead.
    final slide = SlideTransition(
      position: animation.drive(
        Tween(
          begin: const Offset(.014, 0),
          end: Offset.zero,
        ).chain(CurveTween(curve: CinemaTVMotion.curve)),
      ),
      child: child,
    );
    return route.opaque
        ? ColoredBox(color: const Color(0xff09090b), child: slide)
        : slide;
  }
}
