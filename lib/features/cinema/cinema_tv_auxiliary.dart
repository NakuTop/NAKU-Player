import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'cinema_tv_motion.dart';
import 'cinema_tv_focus.dart';

const _panelMargin = 24.0;

double _panelWidth(double available, double maximum) => math.min(
  maximum,
  math.min(
    500,
    math.min(
      math.max(360, available * .42),
      math.max(0, available - _panelMargin * 2),
    ),
  ),
);

/// Keep player captions in the unobstructed part of the picture.
double cinemaTVPanelRightClearance(double available) =>
    _panelWidth(available, 620) + _panelMargin;

/// A remote-first modal: no drag handle, no hidden hover actions, and focus
/// remains visible when a result list scrolls.
Future<T?> showCinemaTVPanel<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
  double width = 620,
}) => showDialog<T>(
  context: context,
  useRootNavigator: false,
  requestFocus: true,
  barrierColor: const Color(0x26000000),
  animationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: CinemaTVMotion.panel,
          reverseDuration: CinemaTVMotion.focus,
          curve: CinemaTVMotion.curve,
        ),
  builder: (dialogContext) {
    final media = MediaQuery.of(dialogContext);
    return Dialog(
      backgroundColor: Colors.transparent,
      alignment: Alignment.centerRight,
      insetPadding: const EdgeInsets.all(_panelMargin),
      child: SizedBox(
        width: _panelWidth(media.size.width, width),
        height: math.max(180, media.size.height - media.viewInsets.bottom - 48),
        child: Material(
          key: const ValueKey('cinema-tv-panel-surface'),
          color: const Color(0xff191a1e),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Color(0x29ffffff)),
          ),
          clipBehavior: Clip.antiAlias,
          child: FocusTraversalGroup(
            child: Column(
              // Let a panel without a selected item fall back to its first
              // action before the close button, while keeping the header up top.
              verticalDirection: VerticalDirection.up,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: Builder(builder: builder)),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 18, 20, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 25,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('tv-panel-return'),
                        style: CinemaTVButtons.style(),
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('返回'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  },
);

class CinemaTVAuxiliaryAction extends StatelessWidget {
  const CinemaTVAuxiliaryAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.subtitle,
    this.autofocus = false,
    this.focusNode,
    this.selected = false,
    this.onFocused,
  });
  final String label;
  final String? subtitle;
  final VoidCallback? onPressed;
  final bool autofocus, selected;
  final FocusNode? focusNode;
  final VoidCallback? onFocused;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused) {
          onFocused?.call();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) {
              Scrollable.ensureVisible(
                context,
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                duration: CinemaTVMotion.duration(
                  context,
                  CinemaTVMotion.focus,
                ),
              );
            }
          });
        }
      },
      child: TextButton(
        focusNode: focusNode,
        autofocus: autofocus,
        onPressed: onPressed,
        style: CinemaTVButtons.style(chosen: selected, centered: false)
            .copyWith(
              minimumSize: const WidgetStatePropertyAll(Size.fromHeight(56)),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              ),
            ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 20)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (selected)
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: Icon(Icons.check, size: 22),
              ),
          ],
        ),
      ),
    ),
  );
}
