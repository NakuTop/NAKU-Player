import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_models.dart';
import 'cinema_tv_focus.dart';

/// A compact resume card. Its single activation still belongs to the poster
/// link, so the existing mode, position and prewarming policy are preserved.
class CinemaTVResumeTile extends StatelessWidget {
  const CinemaTVResumeTile({
    super.key,
    required this.history,
    required this.title,
    required this.poster,
    this.ratings,
  });

  final CinemaHistory history;
  final String title;
  final Widget poster;
  final Widget? ratings;

  @override
  Widget build(BuildContext context) {
    final duration = history.durationSeconds;
    final position = history.positionSeconds;
    final route = history.routeIndex < 0
        ? null
        : history.title.routes.elementAtOrNull(history.routeIndex);
    final episode = history.episodeIndex < 0
        ? null
        : route?.episodes.elementAtOrNull(history.episodeIndex);
    final detail = [
      if (route != null && route.episodes.length > 1 && episode != null)
        episode.name.trim(),
      if (duration > position)
        '剩余 ${((duration - position) / 60).ceil()} 分钟'
      else if (position >= 60)
        '已看 ${position ~/ 60} 分钟'
      else
        '已看 $position 秒',
    ].where((s) => s.isNotEmpty).join(' · ');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xff1d1f25),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.all(9),
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: poster,
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 12, 18, 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      color: Color(0xffcbced8),
                    ),
                  ),
                  if (ratings != null) ...[const SizedBox(height: 8), ratings!],
                  if (duration > 0) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: (position / duration).clamp(0.0, 1.0),
                      borderRadius: BorderRadius.circular(2),
                      minHeight: 4,
                      semanticsLabel: '观看进度',
                      color: Colors.white,
                      backgroundColor: const Color(0xff535764),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A TV season is a series of short grids. Only one group is mounted.
/// Keep the current episode in sight without a nested vertical scroll view.
class CinemaTVEpisodeShelf extends StatefulWidget {
  const CinemaTVEpisodeShelf({
    super.key,
    required this.episodes,
    required this.current,
    required this.select,
    this.onExit,
  }) : assert(episodes.length > 0);

  final List<CinemaEpisode> episodes;
  final int current;
  final ValueChanged<int> select;
  final VoidCallback? onExit;

  @override
  State<CinemaTVEpisodeShelf> createState() => _CinemaTVEpisodeShelfState();
}

class _CinemaTVEpisodeShelfState extends State<CinemaTVEpisodeShelf> {
  static const _batch = 20;
  int get _current => widget.current.clamp(0, widget.episodes.length - 1);
  late int _cursor = _current;
  int get _page => _cursor ~/ _batch;
  int get _last => widget.episodes.length - 1;
  int _columns = 1;
  final _ranges = <int, FocusNode>{};
  final _tiles = List.generate(
    _batch,
    (i) => FocusNode(debugLabel: 'TV episode slot $i'),
  );

  @override
  void initState() {
    super.initState();
    _arrive();
  }

  @override
  void didUpdateWidget(CinemaTVEpisodeShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_last < 0 || _cursor <= _last) return;
    final active =
        _tiles.any((n) => n.hasFocus) || _ranges.values.any((n) => n.hasFocus);
    _cursor = _last;
    if (active) _arrive();
  }

  void _reveal(FocusNode node) {
    final box = node.context?.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      box.showOnScreen(rect: box.paintBounds.inflate(6));
    }
  }

  void _arrive() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      final target = _ranges[_page]?.context;
      final box = target?.findRenderObject();
      if (target != null && box != null) {
        // Only move the horizontal strip. The tile owns vertical scrolling.
        Scrollable.of(target).position.ensureVisible(box, alignment: .5);
      }
      _focus(_tiles[_cursor % _batch]);
    });
  }

  void _focus(FocusNode node) {
    if (node.context?.mounted != true) return;
    node.requestFocus();
    _reveal(node);
  }

  void _move(int index) {
    final next = index.clamp(0, _last);
    if (_page == next ~/ _batch) {
      _cursor = next;
      _focus(_tiles[next % _batch]);
    } else {
      setState(() => _cursor = next);
      _arrive();
    }
  }

  void _open(int page) => _move(
    page == _page
        ? _cursor
        : page == _current ~/ _batch
        ? _current
        : page * _batch,
  );

  // Spatial traversal cannot reach an unmounted page and can land on an
  // unrelated action above a short last row. Navigate by episode instead.
  KeyEventResult _navigate(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent || _last < 0) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final left = key == LogicalKeyboardKey.arrowLeft;
    final right = key == LogicalKeyboardKey.arrowRight;
    final up = key == LogicalKeyboardKey.arrowUp;
    final down = key == LogicalKeyboardKey.arrowDown;
    if (!left && !right && !up && !down) return KeyEventResult.ignored;
    final range = _ranges.entries.where((e) => e.value.hasFocus).firstOrNull;
    final slot = _cursor % _batch;
    if (up && (range != null || slot < _columns && _last < _batch)) {
      if (widget.onExit == null) return KeyEventResult.ignored;
      widget.onExit!();
    } else if (range != null) {
      if (down) {
        _open(range.key);
      } else {
        final next = _ranges[range.key + (left ? -1 : 1)];
        if (next != null) _focus(next);
      }
    } else if (left || right) {
      _move(_cursor + (left ? -1 : 1));
    } else if (up) {
      if (slot < _columns) {
        _focus(_ranges[_page]!);
      } else {
        _move(_cursor - _columns);
      }
    } else {
      final nextRow = (slot ~/ _columns + 1) * _columns;
      final start = _page * _batch;
      if (start + math.min(nextRow, _batch) <= _last) {
        final column = slot % _columns;
        _move(
          nextRow >= _batch
              ? start + _batch + column
              : start + math.min(nextRow + column, _batch - 1),
        );
      }
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    for (final node in [..._tiles, ..._ranges.values]) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.episodes.length;
    if (total == 0) return const SizedBox.shrink();
    final pages = (total + _batch - 1) ~/ _batch;
    final start = _page * _batch;
    final end = math.min(start + _batch, total);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _navigate,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (pages > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              primary: false,
              child: Row(
                children: [
                  for (var p = 0; p < pages; p++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, bottom: 10),
                      child: TextButton(
                        key: ValueKey('tv-episode-range-$p'),
                        focusNode: _ranges.putIfAbsent(
                          p,
                          () => FocusNode(debugLabel: 'TV group $p'),
                        ),
                        style: CinemaTVButtons.style(chosen: p == _page),
                        onPressed: () => _open(p),
                        child: Text(
                          '${p * _batch + 1}–${math.min((p + 1) * _batch, total)}',
                        ),
                      ),
                    ),
                ],
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final tileWidth = MediaQuery.textScalerOf(context).scale(128);
              _columns = ((constraints.maxWidth + 8) / (tileWidth + 8))
                  .floor()
                  .clamp(1, 5);
              final width =
                  (constraints.maxWidth - (_columns - 1) * 8) / _columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = start; i < end; i++)
                    SizedBox(
                      width: width,
                      child: TextButton(
                        focusNode: _tiles[i - start],
                        onFocusChange: (active) {
                          if (active && i ~/ _batch == _page) _cursor = i;
                        },
                        onPressed: () => widget.select(i),
                        style:
                            CinemaTVButtons.style(
                              chosen: i == widget.current,
                            ).copyWith(
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 10,
                                ),
                              ),
                            ),
                        child: SizedBox(
                          key: ValueKey('tv-episode-$i'),
                          width: double.infinity,
                          child: Text(
                            widget.episodes[i].name.trim().isEmpty
                                ? '第 ${i + 1} 集'
                                : widget.episodes[i].name,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// A visible resume point without adding another D-pad stop.
class CinemaTVDetailProgress extends StatelessWidget {
  const CinemaTVDetailProgress({super.key, required this.history});
  final CinemaHistory history;

  @override
  Widget build(BuildContext context) {
    final route = history.routeIndex < 0
        ? null
        : history.title.routes.elementAtOrNull(history.routeIndex);
    final episode =
        route == null || history.episodeIndex < 0 || route.episodes.length < 2
        ? null
        : route.episodes.elementAtOrNull(history.episodeIndex);
    final seconds = history.positionSeconds;
    final duration = history.durationSeconds;
    final time = seconds >= 60 ? '已看 ${seconds ~/ 60} 分钟' : '已看 $seconds 秒';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (duration > 0) ...[
            LinearProgressIndicator(
              key: const ValueKey('tv-detail-progress'),
              value: (seconds / duration).clamp(0.0, 1.0),
              semanticsLabel: '观看进度',
              backgroundColor: const Color(0xff47474c),
              color: const Color(0xffffb74d),
              borderRadius: BorderRadius.circular(2),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            [
              if (episode != null && episode.name.trim().isNotEmpty)
                episode.name.trim(),
              time,
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, color: Color(0xffdad7d2)),
          ),
        ],
      ),
    );
  }
}

/// One focus stop for the full synopsis. The remote can scroll the copy
/// directly, with Up returning to the controls at the start of the text.
class CinemaTVSynopsis extends StatefulWidget {
  const CinemaTVSynopsis({super.key, required this.title});
  final CinemaTitle title;
  @override
  State<CinemaTVSynopsis> createState() => _CinemaTVSynopsisState();
}

class _CinemaTVSynopsisState extends State<CinemaTVSynopsis> {
  final _scroll = ScrollController();
  bool _focused = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _read(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final down = key == LogicalKeyboardKey.arrowDown;
    if (!down && key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final pos = _scroll.position;
    if (!down && pos.pixels <= pos.minScrollExtent) {
      return KeyEventResult.ignored;
    }
    final delta = pos.viewportDimension * .72;
    _scroll.jumpTo(
      (pos.pixels + (down ? delta : -delta)).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      ),
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final text = [
      if (title.description.isNotEmpty) title.description,
      if (title.director.isNotEmpty) '导演　${title.director}',
      if (title.actors.isNotEmpty) '主演　${title.actors}',
    ].join('\n');
    return Focus(
      key: const ValueKey('tv-detail-synopsis'),
      onKeyEvent: _read,
      onFocusChange: (focused) {
        setState(() => _focused = focused);
        if (focused) {
          final box = context.findRenderObject();
          if (box is RenderBox && box.attached && box.hasSize) {
            box.showOnScreen(rect: box.paintBounds.inflate(10));
          }
        }
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              width: 4,
              color: _focused ? Colors.white : const Color(0xffad7831),
            ),
          ),
          color: _focused ? CinemaTVButtons.surface : Colors.transparent,
        ),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .44,
        ),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            primary: false,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(
                text,
                style: const TextStyle(
                  fontSize: 18,
                  height: 1.55,
                  color: Color(0xffd6d6dc),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
