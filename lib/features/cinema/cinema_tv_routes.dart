import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'cinema_tv_auxiliary.dart';

/// A remote navigates the currently playing and recommended choices first.
/// Keep a short list visible. Larger catalogues, retries and alternate cuts
/// are reachable through one disclosure, with no background route selection.
class CinemaTVRegularRoutes extends StatefulWidget {
  const CinemaTVRegularRoutes({
    super.key,
    required this.playing,
    required this.preferred,
    required this.others,
  });
  final Widget? playing, preferred;
  final List<Widget> others;

  @override
  State<CinemaTVRegularRoutes> createState() => _CinemaTVRegularRoutesState();
}

class _CinemaTVRegularRoutesState extends State<CinemaTVRegularRoutes> {
  final _toggle = FocusNode(debugLabel: 'TV all sources');
  final _group = FocusNode(canRequestFocus: false);
  bool _open = false;

  @override
  void didUpdateWidget(CinemaTVRegularRoutes oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Do not close the list around the remote when more sources arrive.
    if (_group.hasFocus && !_toggle.hasFocus) _open = true;
  }

  @override
  void dispose() {
    _toggle.dispose();
    _group.dispose();
    super.dispose();
  }

  void _close() {
    setState(() => _open = false);
    _toggle.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final small =
        widget.others.length +
            (widget.playing == null ? 0 : 1) +
            (widget.preferred == null ? 0 : 1) <=
        3;
    final expanded = _open && !small;
    return PopScope(
      canPop: !expanded,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && expanded) _close();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ?widget.playing,
          ?widget.preferred,
          Focus(
            focusNode: _group,
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if (!expanded ||
                  event.logicalKey != LogicalKeyboardKey.arrowLeft) {
                return KeyEventResult.ignored;
              }
              if (event is KeyDownEvent) _close();
              return KeyEventResult.handled;
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!small)
                  Semantics(
                    expanded: expanded,
                    child: CinemaTVAuxiliaryAction(
                      key: const ValueKey('tv-all-regular'),
                      focusNode: _toggle,
                      label: expanded
                          ? '收起其他线路'
                          : widget.playing == null && widget.preferred == null
                          ? '常规线路'
                          : '其他线路',
                      onPressed: expanded
                          ? _close
                          : () => setState(() => _open = true),
                    ),
                  ),
                if (small || expanded) ...widget.others,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
