import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'cinema_optical_glass.dart';
import 'cinema_theme.dart';

Future<T?> showCinemaPlayerAnchoredMenu<T>({
  required BuildContext context,
  required GlobalKey trigger,
  required List<PopupMenuEntry<T>> items,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay?.context.findRenderObject();
  return showMenu<T>(
    context: context,
    useRootNavigator: true,
    requestFocus: true,
    items: items,
    color: const Color(0xff252529),
    surfaceTintColor: Colors.transparent,
    constraints: const BoxConstraints(
      minWidth: 168,
      maxWidth: 244,
      maxHeight: 320,
    ),
    popUpAnimationStyle:
        MediaQuery.disableAnimationsOf(context) ||
            CinemaAppearanceScope.of(context).reduceMotion
        ? AnimationStyle.noAnimation
        : null,
    positionBuilder: (_, constraints) {
      final anchor = trigger.currentContext?.findRenderObject();
      if (anchor is! RenderBox ||
          !anchor.attached ||
          !anchor.hasSize ||
          overlay is! RenderBox ||
          !overlay.attached) {
        return const RelativeRect.fromLTRB(16, 16, 16, 16);
      }
      final bounds =
          anchor.localToGlobal(Offset.zero, ancestor: overlay) & anchor.size;
      final room = constraints.biggest;
      final rowsHeight = items.fold<double>(
        16,
        (sum, item) => sum + item.height,
      );
      final menuHeight = rowsHeight.clamp(0.0, 320.0);
      final fitsBelow = room.height - bounds.bottom - 16 >= menuHeight;
      final top = fitsBelow
          ? bounds.bottom + 6
          : (bounds.top - menuHeight - 6).clamp(8.0, room.height);
      return RelativeRect.fromRect(
        Rect.fromLTRB(bounds.left, top, bounds.right, top),
        Offset.zero & room,
      );
    },
  );
}

Future<T?> showCinemaPlayerPanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  required String title,
  bool isScrollControlled = true,
  BoxConstraints? constraints,
  Color? backgroundColor,
}) {
  if (defaultTargetPlatform != TargetPlatform.macOS) {
    return showModalBottomSheet<T>(
      context: context,
      builder: builder,
      isScrollControlled: isScrollControlled,
      constraints: constraints,
      backgroundColor: backgroundColor,
    );
  }
  return showCinemaSettingsDialog<T>(
    context: context,
    builder: (panel) => SafeArea(
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: (MediaQuery.sizeOf(panel).width - 88).clamp(0.0, 400.0),
            child: CinemaOpticalGlass(
              opacity: .94,
              interactive: false,
              reduceTransparency: CinemaAppearanceScope.of(
                panel,
              ).reduceTransparency,
              reduceMotion: CinemaAppearanceScope.of(panel).reduceMotion,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: Theme.of(panel).textTheme.titleSmall,
                            ),
                          ),
                          CloseButton(onPressed: () => Navigator.pop(panel)),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Flexible(child: ClipRect(child: builder(panel))),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<T?> showCinemaSettingsDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = true,
  AnimationStyle? animationStyle,
}) {
  if (defaultTargetPlatform != TargetPlatform.macOS) {
    return showDialog<T>(
      context: context,
      builder: builder,
      useRootNavigator: useRootNavigator,
      animationStyle: animationStyle,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  return navigator.push(
    _CinemaSettingsRoute<T>(
      context: context,
      builder: builder,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      animationStyle:
          animationStyle ??
          (MediaQuery.disableAnimationsOf(context) ||
                  CinemaAppearanceScope.of(context).reduceMotion
              ? AnimationStyle.noAnimation
              : null),
    ),
  );
}

class _CinemaSettingsRoute<T> extends DialogRoute<T> {
  _CinemaSettingsRoute({
    required super.context,
    required super.builder,
    required super.themes,
    super.animationStyle,
  }) : super(barrierColor: Colors.black26);

  @override
  Widget buildModalBarrier() => ModalBarrier(
    color: barrierColor,
    semanticsLabel: barrierLabel,
    dismissible: true,
    onDismiss: () {
      if (isCurrent) {
        navigator?.popUntil((route) => route is! _CinemaSettingsRoute);
      }
    },
  );
}
