import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'cinema_theme.dart';
import 'cinema_tv_motion.dart';
import 'cinema_tv_focus.dart';

/// Remote arrows follow the rendered action rows, including controls that wrap.
class CinemaTVControlNavigation extends StatefulWidget {
  const CinemaTVControlNavigation({
    super.key,
    required this.timeline,
    required this.actions,
    required this.onActivity,
    required this.child,
  });
  final FocusNode timeline;
  final List<FocusNode> actions;
  final VoidCallback onActivity;
  final Widget child;
  @override
  State<CinemaTVControlNavigation> createState() => _TVControlNavigationState();
}

class _TVControlNavigationState extends State<CinemaTVControlNavigation> {
  FocusNode? _lastAction;

  FocusNode? _verticalTarget(
    List<FocusNode> nodes,
    FocusNode current, {
    required bool down,
  }) {
    final center = current.rect.center;
    FocusNode? best;
    var bestRow = double.infinity;
    var bestColumn = double.infinity;
    for (final node in nodes) {
      final to = node.rect.center;
      final row = (to.dy - center.dy) * (down ? 1 : -1);
      final column = (to.dx - center.dx).abs();
      if (row <= 1) continue;
      if (row < bestRow - 1 ||
          (row - bestRow).abs() <= 1 && column < bestColumn) {
        best = node;
        bestRow = row;
        bestColumn = column;
      }
    }
    return best;
  }

  FocusNode? _horizontalTarget(
    List<FocusNode> nodes,
    FocusNode current, {
    required bool right,
  }) {
    final center = current.rect.center;
    FocusNode? best;
    var bestDistance = double.infinity;
    for (final node in nodes) {
      final to = node.rect.center;
      if ((to.dy - center.dy).abs() > 1) continue;
      final distance = (to.dx - center.dx) * (right ? 1 : -1);
      if (distance > 1 && distance < bestDistance) {
        best = node;
        bestDistance = distance;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        widget.onActivity();
        final nodes = widget.actions
            .where((n) => n.canRequestFocus && n.context?.mounted == true)
            .toList();
        if (nodes.isEmpty) return KeyEventResult.ignored;
        final index = nodes.indexWhere((node) => node.hasFocus),
            key = event.logicalKey;
        if (widget.timeline.hasFocus) {
          if (key == LogicalKeyboardKey.arrowDown) {
            (nodes.contains(_lastAction) ? _lastAction! : nodes.first)
                .requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        if (index < 0) return KeyEventResult.ignored;
        final current = nodes[index];
        _lastAction = current;
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          _horizontalTarget(
            nodes,
            current,
            right: key == LogicalKeyboardKey.arrowRight,
          )?.requestFocus();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown) {
          final down = key == LogicalKeyboardKey.arrowDown;
          final target = _verticalTarget(nodes, current, down: down);
          (target ?? (down ? null : widget.timeline))?.requestFocus();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            (key == LogicalKeyboardKey.gameButtonA ||
                key == LogicalKeyboardKey.numpadEnter)) {
          final target = nodes[index].context;
          if (target != null) {
            Actions.maybeInvoke(target, const ActivateIntent());
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: widget.child,
    ),
  );
}

class CinemaTVSeekPreview extends ChangeNotifier {
  Duration? _target;
  Duration? get target => _target;
  bool get active => _target != null;
  void preview(Duration position, Duration duration, int seconds) {
    if (duration <= Duration.zero) return;
    final next = Duration(
      milliseconds: ((_target ?? position).inMilliseconds + seconds * 1000)
          .clamp(0, duration.inMilliseconds),
    );
    if (next == _target) return;
    _target = next;
    notifyListeners();
  }

  Duration? take() {
    final result = _target;
    cancel();
    return result;
  }

  void cancel() {
    if (_target == null) return;
    _target = null;
    notifyListeners();
  }
}

/// A focusable progress bar with reversible, explicit remote seeking.
class CinemaTVTimeline extends StatelessWidget {
  const CinemaTVTimeline({
    super.key,
    required this.position,
    required this.duration,
    this.buffered = Duration.zero,
    this.estimated = false,
    this.seekLimit,
    required this.preview,
    required this.focusNode,
    required this.onCommit,
    required this.onActivity,
    this.compact = false,
  });
  final Duration position, duration, buffered;
  final Duration? seekLimit;
  final bool estimated;
  final CinemaTVSeekPreview preview;
  final FocusNode focusNode;
  final ValueChanged<Duration> onCommit;
  final VoidCallback onActivity;
  final bool compact;
  static String time(Duration value) {
    final seconds = value.inSeconds.clamp(0, 999999);
    final h = seconds ~/ 3600, m = seconds % 3600 ~/ 60, s = seconds % 60;
    return '${h > 0 ? '$h:' : ''}${h > 0 ? '$m'.padLeft(2, '0') : m}:${'$s'.padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([preview, focusNode]),
    builder: (context, _) {
      final target = preview.target ?? position;
      final known = duration > Duration.zero;
      final end = buffered < position ? position : buffered;
      final loaded = known && end > duration ? duration : end;
      final totalText = known
          ? '总时长 ${estimated ? "约 " : ""}${time(duration)}'
          : '总时长 --:--';
      final bufferText = buffered > Duration.zero ? '已缓冲至 ${time(loaded)}' : '';
      final playText = preview.active ? '跳至 ${time(target)}' : time(target);
      const bufferedColor = Color(0xff8cbed7);
      final fraction = duration.inMilliseconds <= 0
          ? 0.0
          : (target.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
      return Focus(
        focusNode: focusNode,
        onFocusChange: (focused) {
          if (!focused) preview.cancel();
        },
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          onActivity();
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight) {
            preview.preview(
              position,
              seekLimit ?? duration,
              (key == LogicalKeyboardKey.arrowLeft ? -1 : 1) *
                  (event is KeyRepeatEvent ? 30 : 10),
            );
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.gameButtonA) {
            final selection = preview.take();
            if (selection != null) onCommit(selection);
            return KeyEventResult.handled;
          }
          if (preview.active &&
              (key == LogicalKeyboardKey.escape ||
                  key == LogicalKeyboardKey.goBack)) {
            preview.cancel();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Semantics(
          label: '播放进度 $playText，$bufferText，$totalText，左右预览，确定跳转，返回取消',
          slider: true,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: 10,
              vertical: compact ? 4 : 12,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: focusNode.hasFocus ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
            child: Column(
              children: [
                DefaultTextStyle(
                  style: TextStyle(
                    fontSize: compact ? 14 : 17,
                    color: Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  child: Row(
                    children: [
                      for (final (text, alignment, color) in [
                        (playText, Alignment.centerLeft, Colors.white),
                        (bufferText, Alignment.center, bufferedColor),
                        (totalText, Alignment.centerRight, Colors.white),
                      ])
                        Expanded(
                          child: Align(
                            alignment: alignment,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                text,
                                maxLines: 1,
                                style: TextStyle(color: color),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(height: compact ? 5 : 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    height: compact ? 4 : 5,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: Colors.white24),
                        if (known && buffered > position)
                          FractionallySizedBox(
                            key: const ValueKey('tv-buffered'),
                            alignment: Alignment.centerLeft,
                            widthFactor:
                                (loaded.inMilliseconds /
                                        duration.inMilliseconds)
                                    .clamp(0.0, 1.0),
                            child: const ColoredBox(color: bufferedColor),
                          ),
                        FractionallySizedBox(
                          key: const ValueKey('tv-played'),
                          alignment: Alignment.centerLeft,
                          widthFactor: fraction,
                          child: ColoredBox(
                            color: focusNode.hasFocus
                                ? CinemaTheme.copper
                                : Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (preview.active)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      '确定跳转 · 返回取消',
                      style: TextStyle(fontSize: 15, color: CinemaTheme.copper),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Keep every D-pad target on screen, including the native diagnostics action.
/// Compress the two long captions before sacrificing icons or text size.
class CinemaTVActionRow extends StatelessWidget {
  const CinemaTVActionRow({super.key, required this.actions});
  final List<CinemaTVPlaybackAction> actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final font = MediaQuery.textScalerOf(context).scale(17);
      final gap = box.maxWidth < 760 ? 6.0 : 8.0;
      final usable = box.maxWidth - (actions.length - 1) * gap;
      final units = actions.fold<int>(0, (sum, action) => sum + action.weight);
      final full = usable * 10 / units >= 54 + 2 * font;
      final icons = full || usable / actions.length >= 39 + 2 * font;
      final height = (font * 1.3 + 14).clamp(46.0, 58.0);
      return Row(
        spacing: gap,
        children: [
          for (final action in actions)
            Expanded(
              key: ObjectKey(action.node),
              flex: full ? action.weight : 10,
              child: SizedBox(
                height: height,
                child: FilledButton(
                  key: action.key,
                  focusNode: action.node,
                  autofocus: action == actions.first,
                  onPressed: action.onPressed,
                  style: CinemaTVButtons.style(primary: action == actions.first)
                      .copyWith(
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 4),
                        ),
                        minimumSize: const WidgetStatePropertyAll(Size.zero),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const WidgetStatePropertyAll(
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                        ),
                      ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icons) ...[
                          Icon(action.icon, size: 21),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          full ? action.label : action.compact ?? action.label,
                          semanticsLabel: action.label,
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class CinemaTVPlaybackAction {
  const CinemaTVPlaybackAction(
    this.node,
    this.icon,
    this.label,
    this.onPressed, {
    this.key,
    this.compact,
    this.weight = 10,
  });
  final FocusNode node;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final Key? key;
  final String? compact;
  final int weight;
}

/// A compact, unblurred bottom scrim keeps the picture visible above controls.
class CinemaTVControlSurface extends StatelessWidget {
  const CinemaTVControlSurface({super.key, required this.child});
  final Widget child;
  static const subtitleClearance = 168.0;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: CinemaTVMotion.duration(context, CinemaTVMotion.panel),
    curve: CinemaTVMotion.curve,
    builder: (_, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, 12 * (1 - value)),
        child: child,
      ),
    ),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xE609090B)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 12, 28, 14),
        child: child,
      ),
    ),
  );
}

class CinemaTVEpisodePicker extends StatefulWidget {
  const CinemaTVEpisodePicker({
    super.key,
    required this.labels,
    required this.current,
    required this.onSelected,
    this.focusOnOpen = true,
    this.onFilters,
  });
  final bool focusOnOpen;
  final VoidCallback? onFilters;
  final List<String> labels;
  final int current;
  final ValueChanged<int> onSelected;
  @override
  State<CinemaTVEpisodePicker> createState() => _CinemaTVEpisodePickerState();
}

class _CinemaTVEpisodePickerState extends State<CinemaTVEpisodePicker> {
  late final nodes = List.generate(
    widget.labels.length,
    (i) => FocusNode(debugLabel: 'TV episode ${i + 1}'),
  );
  late int selected = widget.current.clamp(0, widget.labels.length - 1);
  late final scroll = ScrollController(initialScrollOffset: selected * 66.0);
  void reveal(int index) {
    selected = index.clamp(0, nodes.length - 1);
    if (scroll.hasClients) {
      scroll.jumpTo(
        (selected * 66.0).clamp(0, scroll.position.maxScrollExtent),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) nodes[selected].requestFocus();
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.focusOnOpen) reveal(selected);
    });
  }

  @override
  void didUpdateWidget(CinemaTVEpisodePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A late programme or route may insert rows above the remote cursor.
    final wasFocused = nodes.any((n) => n.hasFocus);
    final oldLabel = oldWidget.labels[selected];
    while (nodes.length > widget.labels.length) {
      nodes.removeLast().dispose();
    }
    while (nodes.length < widget.labels.length) {
      nodes.add(FocusNode(debugLabel: 'TV episode ${nodes.length + 1}'));
    }
    final follow =
        widget.current >= 0 &&
        (widget.focusOnOpen || selected == oldWidget.current && wasFocused);
    final previous = widget.labels.indexOf(oldLabel);
    final target = follow
        ? widget.current
        : previous < 0
        ? selected.clamp(0, nodes.length - 1)
        : previous;
    if (widget.focusOnOpen || wasFocused && target != selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) reveal(target);
      });
    }
    selected = target;
  }

  @override
  void dispose() {
    scroll.dispose();
    for (final node in nodes) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      if (widget.onFilters != null &&
          (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
              selected == 0 &&
                  event.logicalKey == LogicalKeyboardKey.arrowUp)) {
        widget.onFilters!();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        reveal(selected + 1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        reveal(selected - 1);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Padding(
      padding: const EdgeInsets.fromLTRB(19, 8, 19, 12),
      child: ListView.builder(
        controller: scroll,
        itemExtent: 66,
        itemCount: widget.labels.length,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.fromLTRB(5, 4, 5, 4),
          child: OutlinedButton(
            focusNode: nodes[i],
            autofocus: widget.focusOnOpen && i == selected,
            onFocusChange: (focus) {
              if (focus) selected = i;
            },
            onPressed: () => widget.onSelected(i),
            style: CinemaTVButtons.style(chosen: i == widget.current).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) => BorderSide(
                  color: states.contains(WidgetState.focused)
                      ? Colors.white
                      : i == widget.current
                      ? CinemaTheme.copper
                      : CinemaTheme.border,
                  width: states.contains(WidgetState.focused) ? 2 : 1,
                ),
              ),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.labels[i],
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, height: 1.15),
                    ),
                  ),
                  if (i == widget.current && widget.onFilters != null)
                    const Icon(
                      Icons.graphic_eq_rounded,
                      size: 20,
                      semanticLabel: '正在播放',
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
