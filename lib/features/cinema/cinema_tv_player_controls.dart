import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'cinema_theme.dart';
import 'cinema_tv_motion.dart';
import 'cinema_tv_focus.dart';
import 'cinema_tv_preview.dart';

/// Remote arrows follow the rendered action rows, including controls that wrap.
class CinemaTVControlNavigation extends StatefulWidget {
  const CinemaTVControlNavigation({
    super.key,
    required this.timeline,
    required this.actions,
    this.singleRow = false,
    required this.onActivity,
    required this.child,
  });
  final FocusNode timeline;
  final List<FocusNode> actions;
  // The production bar never wraps. Navigate by order without reading screen
  // transforms for every button on every key repeat.
  final bool singleRow;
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
  void didUpdateWidget(CinemaTVControlNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Route discovery can add/remove action buttons while the HUD is open.
    // Move only a lost focus. Never steal it from a panel or the timeline.
    final old = oldWidget.actions.indexWhere((node) => node.hasFocus);
    if (old < 0 || widget.actions.contains(oldWidget.actions[old])) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          widget.timeline.hasFocus ||
          widget.actions.any((n) => n.hasFocus)) {
        return;
      }
      final active = widget.actions
          .where((n) => n.canRequestFocus && n.context?.mounted == true)
          .toList();
      if (active.isNotEmpty) {
        active[old.clamp(0, active.length - 1)].requestFocus();
      }
    });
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
        final key = event.logicalKey;
        final arrow =
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown;
        final activate =
            key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.gameButtonA ||
            key == LogicalKeyboardKey.numpadEnter;
        if (!arrow && !activate) return KeyEventResult.ignored;
        if (activate && event is KeyRepeatEvent) return KeyEventResult.handled;
        widget.onActivity();
        final nodes = widget.actions
            .where((n) => n.canRequestFocus && n.context?.mounted == true)
            .toList();
        if (nodes.isEmpty) return KeyEventResult.ignored;
        final index = nodes.indexWhere((node) => node.hasFocus);
        if (widget.timeline.hasFocus) {
          if (key == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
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
        if (arrow && widget.singleRow) {
          if (key == LogicalKeyboardKey.arrowUp) {
            widget.timeline.requestFocus();
          } else if (key != LogicalKeyboardKey.arrowDown) {
            final right = key == LogicalKeyboardKey.arrowRight;
            final rtl = Directionality.of(context) == TextDirection.rtl;
            final next = index + (right != rtl ? 1 : -1);
            if (next >= 0 && next < nodes.length) nodes[next].requestFocus();
          }
          return KeyEventResult.handled;
        }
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
    final from = (_target ?? position).inMilliseconds.clamp(
      0,
      duration.inMilliseconds,
    );
    final next = Duration(
      milliseconds: (from + seconds * 1000).clamp(0, duration.inMilliseconds),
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
    this.miniAhead,
    this.miniFileBytes,
    this.estimated = false,
    this.seekLimit,
    required this.preview,
    required this.focusNode,
    required this.onCommit,
    required this.onActivity,
    this.compact = false,
    this.step = 10,
  });
  final Duration position, duration, buffered;
  final Stream<int>? miniAhead;
  final int? miniFileBytes;
  final Duration? seekLimit;
  final bool estimated;
  final CinemaTVSeekPreview preview;
  final FocusNode focusNode;
  final ValueChanged<Duration> onCommit;
  final VoidCallback onActivity;
  final bool compact;
  final int step;
  static String time(Duration value) {
    final seconds = value.inSeconds.clamp(0, 999999);
    final h = seconds ~/ 3600, m = seconds % 3600 ~/ 60, s = seconds % 60;
    return '${h > 0 ? '$h:' : ''}${h > 0 ? '$m'.padLeft(2, '0') : m}:${'$s'.padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => miniAhead == null
      ? _timeline(0)
      : StreamBuilder<int>(
          key: ObjectKey(miniAhead),
          stream: miniAhead,
          builder: (_, state) => _timeline(state.data ?? 0),
        );

  Widget _timeline(int ahead) => ListenableBuilder(
    listenable: Listenable.merge([preview, focusNode]),
    builder: (context, _) {
      final focused = focusNode.hasFocus;
      final limit = seekLimit ?? duration;
      final target =
          preview.active && limit > Duration.zero && preview.target! > limit
          ? limit
          : preview.target ?? position;
      final known = duration.inMilliseconds > 0;
      final end = buffered < position ? position : buffered;
      final loaded = known && end > duration ? duration : end;
      final totalText = known
          ? '总时长 ${estimated ? "约 " : ""}${time(duration)}'
          : '总时长 --:--';
      final bufferText = buffered > Duration.zero ? '已缓冲至 ${time(loaded)}' : '';
      // The Mini reports *continuous* bytes at its own cursor. Estimate
      // their media span from the average bitrate. It can overlap Media3's
      // queue, so never add these bytes to the TV's buffered endpoint.
      final bytes = miniFileBytes ?? 0;
      final span =
          ahead > 0 &&
              known &&
              !estimated &&
              bytes > 0 &&
              (ahead << 20) <= bytes
          ? (duration.inMilliseconds * (ahead << 20) / bytes / 1000).floor()
          : 0;
      final extra = ahead > 0 && !focused && !preview.active
          ? span >= 1
                ? 'Mini 预读约 ${time(Duration(seconds: span))}'
                : 'Mini 预读 $ahead MiB'
          : '';
      final playText = preview.active ? '跳至 ${time(target)}' : time(target);
      const bufferedColor = Color(0xff8cbed7);
      double fraction(Duration at) => known
          ? (at.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
          : 0.0;
      void seek(int direction, {bool repeat = false}) {
        preview.preview(position, limit, direction * step * (repeat ? 3 : 1));
      }

      String nextValue(int direction) => time(
        Duration(
          milliseconds: (target.inMilliseconds + direction * step * 1000).clamp(
            0,
            limit.inMilliseconds,
          ),
        ),
      );

      void commit() {
        final selection = preview.take();
        if (selection != null && limit > Duration.zero) {
          onCommit(selection > limit ? limit : selection);
        }
      }

      final hint = preview.active
          ? '确定跳转 · 返回取消'
          : limit > Duration.zero
          ? '←  $step 秒  →'
          : '';
      final captions = [
        (
          playText,
          Alignment.centerLeft,
          preview.active ? CinemaTheme.copper : Colors.white,
        ),
        if (focused && hint.isNotEmpty)
          (hint, Alignment.center, CinemaTheme.copper),
        if (bufferText.isNotEmpty)
          (bufferText, Alignment.center, bufferedColor),
        if (extra.isNotEmpty)
          (extra, Alignment.center, const Color(0xff96efd3)),
        (totalText, Alignment.centerRight, Colors.white),
      ];
      return Focus(
        focusNode: focusNode,
        onFocusChange: (focused) {
          if (!focused) preview.cancel();
        },
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight) {
            onActivity();
            seek(
              key == LogicalKeyboardKey.arrowLeft ? -1 : 1,
              repeat: event is KeyRepeatEvent,
            );
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.gameButtonA) {
            if (event is KeyDownEvent) {
              onActivity();
              commit();
            }
            return KeyEventResult.handled;
          }
          if (preview.active &&
              (key == LogicalKeyboardKey.escape ||
                  key == LogicalKeyboardKey.goBack ||
                  key == LogicalKeyboardKey.gameButtonB)) {
            preview.cancel();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Semantics(
          label: '播放进度',
          value: [
            playText,
            if (bufferText.isNotEmpty) bufferText,
            if (extra.isNotEmpty) extra,
            totalText,
          ].join('，'),
          hint: limit > Duration.zero ? '左右预览，确定跳转，返回取消' : null,
          excludeSemantics: true,
          slider: true,
          increasedValue: limit > Duration.zero ? nextValue(1) : null,
          decreasedValue: limit > Duration.zero ? nextValue(-1) : null,
          onIncrease: limit > Duration.zero ? () => seek(1) : null,
          onDecrease: limit > Duration.zero ? () => seek(-1) : null,
          onTap: preview.active ? commit : null,
          child: Container(
            key: const ValueKey('tv-timeline-surface'),
            padding: EdgeInsets.symmetric(
              horizontal: 10,
              vertical: compact ? 4 : 10,
            ),
            decoration: BoxDecoration(
              color: focused ? const Color(0xe623252a) : null,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: focused ? CinemaTVButtons.focus : Colors.transparent,
                width: 2,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Keep caption and rail height fixed when previewing. Moving
                // the bottom bar would also force a subtitle relayout.
                SizedBox(
                  height: MediaQuery.textScalerOf(
                    context,
                  ).scale(compact ? 20 : 25),
                  child: Row(
                    children: [
                      for (final (text, alignment, color) in captions)
                        Expanded(
                          child: Align(
                            alignment: alignment,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                text,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: compact ? 15 : 17,
                                  height: 1.15,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: color,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: compact ? 14 : 18,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        height: focused ? 6 : 4,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const ColoredBox(color: Colors.white24),
                              if (known && buffered > position)
                                FractionallySizedBox(
                                  key: const ValueKey('tv-buffered'),
                                  alignment: Alignment.centerLeft,
                                  widthFactor: fraction(loaded),
                                  child: const ColoredBox(color: bufferedColor),
                                ),
                              FractionallySizedBox(
                                key: const ValueKey('tv-played'),
                                alignment: Alignment.centerLeft,
                                widthFactor: fraction(position),
                                child: ColoredBox(
                                  color: focused && !preview.active
                                      ? CinemaTheme.copper
                                      : Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (known && (focused || preview.active))
                        Align(
                          key: const ValueKey('tv-timeline-thumb'),
                          alignment: Alignment(2 * fraction(target) - 1, 0),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: CinemaTheme.copper,
                              border: Border.fromBorderSide(
                                BorderSide(color: Colors.white, width: 2),
                              ),
                            ),
                            child: SizedBox.square(dimension: 14),
                          ),
                        ),
                    ],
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

/// Lightweight key-hold preview. It never seeks the decoder itself.
class CinemaTVQuickSeekFeedback extends StatelessWidget {
  const CinemaTVQuickSeekFeedback({
    super.key,
    required this.origin,
    required this.forward,
    this.frame,
    required this.target,
    required this.duration,
    this.estimated = false,
  });

  final Duration origin, target, duration;
  final MemoryImage? frame;
  final bool estimated, forward;

  @override
  Widget build(BuildContext context) {
    final delta = target - origin;
    final known = duration.inMilliseconds > 0;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: RepaintBoundary(
          child: Container(
            width: 328,
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xf0131418),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: CinemaTVButtons.line),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (frame case final image?) ...[
                  CinemaTVRecentStill(frame: image),
                  const SizedBox(height: 10),
                ],
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        forward
                            ? Icons.fast_forward_rounded
                            : Icons.fast_rewind_rounded,
                        size: 28,
                        color: CinemaTheme.copper,
                        semanticLabel: forward ? '快进' : '快退',
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${forward ? "+" : "−"}${CinemaTVTimeline.time(delta.abs())}',
                        style: const TextStyle(
                          color: CinemaTheme.copper,
                          fontSize: 19,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text(
                        CinemaTVTimeline.time(target),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (known)
                        Text(
                          '  /  ${estimated ? "约 " : ""}${CinemaTVTimeline.time(duration)}',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 16,
                          ),
                        ),
                    ],
                  ),
                ),
                if (known) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: (target.inMilliseconds / duration.inMilliseconds)
                        .clamp(0.0, 1.0),
                    color: CinemaTheme.copper,
                    backgroundColor: Colors.white24,
                    borderRadius: BorderRadius.circular(3),
                    stopIndicatorRadius: 0,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep every D-pad target on screen, including the native diagnostics action.
/// Compress the two long captions before sacrificing icons or text size.
class CinemaTVActionRow extends StatelessWidget {
  const CinemaTVActionRow({super.key, required this.actions});
  final List<CinemaTVPlaybackAction> actions;

  static ButtonStyle _style(
    bool first,
  ) => CinemaTVButtons.style(primary: first).copyWith(
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
    minimumSize: const WidgetStatePropertyAll(Size.zero),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const WidgetStatePropertyAll(
      TextStyle(
        fontFamily: 'MI_Sans_Regular',
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
    ),
    shape: const WidgetStatePropertyAll(StadiumBorder()),
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: Color(0xff96efd3), width: 2)
          : const BorderSide(color: Color(0x1affffff)),
    ),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) return CinemaTVButtons.focus;
      if (states.contains(WidgetState.pressed)) return CinemaTVButtons.selected;
      return first ? const Color(0xff294449) : const Color(0xd6222c31);
    }),
  );
  static final _primary = _style(true);
  static final _secondary = _style(false);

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
                  style: action == actions.first ? _primary : _secondary,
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
    builder: (_, value, child) =>
        Transform.translate(offset: Offset(0, 12 * (1 - value)), child: child),
    child: DecoratedBox(
      decoration: MediaQuery.highContrastOf(context)
          ? const BoxDecoration(color: Color(0xff071319))
          : const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Color(0xc408141b),
                  Color(0xf5061016),
                ],
                stops: [0, .12, 1],
              ),
            ),
      child: Padding(
        padding: MediaQuery.sizeOf(context).width < 760
            ? const EdgeInsets.fromLTRB(14, 16, 14, 10)
            : const EdgeInsets.fromLTRB(28, 16, 28, 14),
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
  static const _extent = 66.0;
  static const _step = 10;
  // Only visible rows and the ListView cache own nodes. A long catalogue
  // shouldn't allocate a FocusNode for every episode when the panel opens.
  final _rows = <int, FocusNode>{};
  late int selected = widget.labels.isEmpty
      ? 0
      : widget.current.clamp(0, widget.labels.length - 1);
  late final scroll = ScrollController(initialScrollOffset: selected * _extent);
  bool _scheduled = false;
  bool _focusRequested = false;

  void _scrollIntoView() {
    if (!scroll.hasClients || !scroll.position.hasContentDimensions) return;
    final p = scroll.position;
    final top = selected * _extent;
    final dy = top < p.pixels
        ? top
        : top + _extent > p.pixels + p.viewportDimension
        ? top + _extent - p.viewportDimension
        : p.pixels;
    final target = dy.clamp(0.0, p.maxScrollExtent);
    if ((target - p.pixels).abs() > .5) scroll.jumpTo(target);
  }

  void reveal(int index) {
    if (widget.labels.isEmpty) return;
    selected = index.clamp(0, widget.labels.length - 1);
    _scrollIntoView();
    _requestRow();
  }

  void _requestRow() {
    _focusRequested = true;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_focusRequested || widget.labels.isEmpty) return;
      _scrollIntoView();
      final node = _rows[selected];
      if (node != null && node.context?.mounted == true) {
        _focusRequested = false;
        node.requestFocus();
      } else if (scroll.hasClients) {
        // An insert before the cursor may need one layout for the new offset.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_focusRequested) return;
          _focusRequested = false;
          _rows[selected]?.requestFocus();
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.focusOnOpen && widget.labels.isNotEmpty) _requestRow();
  }

  @override
  void didUpdateWidget(CinemaTVEpisodePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.labels.isEmpty) {
      selected = 0;
      _focusRequested = false;
      return;
    }
    if (oldWidget.labels.isEmpty) {
      selected = widget.current.clamp(0, widget.labels.length - 1);
      if (widget.focusOnOpen) _requestRow();
      return;
    }
    // A progress notification or new route must never take focus from a
    // viewer browsing other episodes or from the header/filter controls.
    final wasFocused = _rows[selected]?.hasFocus == true || _focusRequested;
    final old = selected;
    final label = oldWidget.labels[old];
    final followsPlaying =
        widget.current >= 0 &&
        old == oldWidget.current &&
        widget.current != oldWidget.current;
    if (followsPlaying) {
      selected = widget.current.clamp(0, widget.labels.length - 1);
    } else if (old >= widget.labels.length || widget.labels[old] != label) {
      final at = widget.labels.indexOf(label);
      selected = at >= 0 ? at : old.clamp(0, widget.labels.length - 1);
    }
    if (wasFocused && old != selected) _requestRow();
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  bool get _jump =>
      widget.labels.length > _step * 2 && widget.onFilters == null;

  @override
  Widget build(BuildContext context) {
    if (widget.labels.isEmpty) return const Center(child: Text('暂无集数'));
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (widget.onFilters != null &&
            (key == LogicalKeyboardKey.arrowLeft ||
                selected == 0 && key == LogicalKeyboardKey.arrowUp)) {
          _focusRequested = false;
          widget.onFilters!();
          return KeyEventResult.handled;
        }
        final delta = switch (key) {
          LogicalKeyboardKey.arrowDown => 1,
          LogicalKeyboardKey.arrowUp when selected > 0 => -1,
          LogicalKeyboardKey.arrowLeft when _jump => -_step,
          LogicalKeyboardKey.arrowRight when _jump => _step,
          LogicalKeyboardKey.pageDown => _step,
          LogicalKeyboardKey.pageUp => -_step,
          _ => 0,
        };
        if (delta == 0) return KeyEventResult.ignored;
        reveal(selected + delta);
        return KeyEventResult.handled;
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(19, 8, 19, 12),
        child: Column(
          children: [
            if (_jump)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '←  前 10 集     ·     后 10 集  →',
                  style: const TextStyle(
                    fontSize: 15,
                    color: Color(0xffc6c7cf),
                  ),
                ),
              ),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                itemExtent: _extent,
                itemCount: widget.labels.length,
                itemBuilder: (_, i) => _TVEpisodeTile(
                  key: ValueKey(i),
                  owner: this,
                  index: i,
                  title: widget.labels[i],
                  current: i == widget.current,
                  autofocus: widget.focusOnOpen && i == selected,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TVEpisodeTile extends StatefulWidget {
  const _TVEpisodeTile({
    required super.key,
    required this.owner,
    required this.index,
    required this.title,
    required this.current,
    required this.autofocus,
  });

  final _CinemaTVEpisodePickerState owner;
  final int index;
  final String title;
  final bool current, autofocus;

  @override
  State<_TVEpisodeTile> createState() => _TVEpisodeTileState();
}

class _TVEpisodeTileState extends State<_TVEpisodeTile> {
  late final node = FocusNode(debugLabel: 'TV episode ${widget.index + 1}');

  @override
  void initState() {
    super.initState();
    widget.owner._rows[widget.index] = node;
  }

  @override
  void dispose() {
    if (identical(widget.owner._rows[widget.index], node)) {
      widget.owner._rows.remove(widget.index);
    }
    node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(5, 4, 5, 4),
    child: OutlinedButton(
      focusNode: node,
      autofocus: widget.autofocus,
      onFocusChange: (focus) {
        if (focus && !widget.owner._focusRequested) {
          widget.owner.selected = widget.index;
        }
      },
      onPressed: () => widget.owner.widget.onSelected(widget.index),
      style: CinemaTVButtons.style(chosen: widget.current).copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.focused)
                ? Colors.white
                : widget.current
                ? CinemaTheme.copper
                : CinemaTheme.border,
            width: states.contains(WidgetState.focused) ? 2 : 1,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, height: 1.15),
            ),
          ),
          if (widget.current)
            const Icon(
              Icons.graphic_eq_rounded,
              size: 20,
              semanticLabel: '正在播放',
            ),
        ],
      ),
    ),
  );
}

/// Keep the danmaku canvas at full video size. A resize would move existing
/// messages or recreate the native canvas on every remote key press.
class CinemaTVCommentClip extends CustomClipper<Rect> {
  const CinemaTVCommentClip({required this.right, required this.bottom});
  final double right, bottom;
  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    0,
    0,
    (size.width - right).clamp(0.0, size.width),
    (size.height - bottom).clamp(0.0, size.height),
  );

  @override
  bool shouldReclip(CinemaTVCommentClip oldClipper) =>
      oldClipper.right != right || oldClipper.bottom != bottom;
}
