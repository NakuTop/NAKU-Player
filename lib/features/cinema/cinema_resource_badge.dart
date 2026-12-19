import 'dart:async';
import 'package:flutter/material.dart';
import 'cinema_models.dart';
import 'cinema_resource_availability.dart';
import 'cinema_scroll_activity.dart';
import 'cinema_theme.dart';

class CinemaResourceBadge extends StatefulWidget {
  const CinemaResourceBadge({
    super.key,
    required this.title,
    required this.sources,
    required this.service,
    this.compact = false,
    this.variants = const [],
  });
  final CinemaTitle title;
  final List<CinemaTitle> variants;
  final List<CinemaSource> sources;
  final CinemaResourceAvailabilityService service;
  final bool compact;
  @override
  State<CinemaResourceBadge> createState() => _CinemaResourceBadgeState();
}

class _CinemaResourceBadgeState extends State<CinemaResourceBadge> {
  CinemaScrollActivity? _scroll;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = CinemaScrollActivityScope.maybeOf(context);
    if (!identical(scroll, _scroll)) {
      _scroll?.removeListener(_check);
      _scroll = scroll;
      _scroll?.addListener(_check);
    }
    _schedule();
  }

  @override
  void didUpdateWidget(CinemaResourceBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  void _schedule() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  void _check() {
    if (!mounted || (_scroll?.value ?? false)) return;
    final entry = widget.service.entry(widget.title, widget.sources);
    unawaited(
      widget.service.check(
        widget.title,
        widget.sources,
        known: widget.variants,
        isCurrent: () =>
            mounted &&
            !(_scroll?.covered ?? false) &&
            identical(
              entry,
              widget.service.entry(widget.title, widget.sources),
            ),
      ),
    );
  }

  @override
  void dispose() {
    _scroll?.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<CinemaResourceAvailability>(
        valueListenable: widget.service.entry(widget.title, widget.sources),
        builder: (_, value, _) {
          final label = widget.compact
              ? switch (value.state) {
                  CinemaResourceState.waiting ||
                  CinemaResourceState.checking => '',
                  CinemaResourceState.found =>
                    value.confirmedQualityTier >= 4320
                        ? '8K'
                        : value.confirmedQualityTier >= 2160
                        ? '4K'
                        : '有片源',
                  CinemaResourceState.missing => '暂未匹配',
                  CinemaResourceState.incomplete => '尚未查完',
                  CinemaResourceState.noSources => '未启用片源',
                }
              : value.label;
          if (label.isEmpty) return const SizedBox.shrink();
          return Tooltip(
            message: switch (value.state) {
              CinemaResourceState.found => '打开详情查看播放线路',
              CinemaResourceState.incomplete => '部分片源未响应',
              CinemaResourceState.noSources => '前往设置启用片源',
              _ => '已查询 ${value.checked}/${value.total} 个片源',
            },
            child: Container(
              key: ValueKey('resource-${value.state.name}'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              decoration: BoxDecoration(
                color: widget.compact
                    ? const Color(0xC3242529)
                    : value.state == CinemaResourceState.found
                    ? const Color(0xF2225445)
                    : Colors.black.withValues(alpha: .85),
                borderRadius: BorderRadius.circular(widget.compact ? 7 : 5),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10, color: CinemaTheme.text),
              ),
            ),
          );
        },
      );
}
