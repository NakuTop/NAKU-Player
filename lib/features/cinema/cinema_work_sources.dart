import 'dart:async';

import 'cinema_grouping.dart';
import 'cinema_models.dart';
import 'cinema_media_identity.dart';
import 'cinema_repository.dart';
import 'cinema_seasons.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_variety_episode.dart';

/// Discover additional compatible variants without blocking the initial detail.
/// Errors leave other sources usable. Playback may search different
/// providers concurrently without multiplying the requests to one API.
Stream<List<CinemaTitle>> discoverCinemaWorkSources({
  required CinemaTitle anchor,
  required List<CinemaTitle> known,
  required Iterable<CinemaSource> sources,
  required CinemaRepository repository,
  required bool Function() isCurrent,
  void Function(CinemaSource source, Object error)? onSourceError,
  void Function(CinemaSource source)? onSourceChecked,
  Duration? maxDuration,
  bool fillAvailableSlots = false,
  bool parallelSources = false,
  int? maxParallelSources,
}) async* {
  if (anchor.isDirectMedia) return;
  CinemaTitle classify(CinemaTitle item) {
    if (anchor.sourceId == 'douban-discovery' &&
        anchor.category == '综艺' &&
        item.year.isEmpty &&
        cinemaVarietyCategory(item.category) &&
        RegExp(r'^\d{4}$').hasMatch(anchor.year)) {
      final years = <String>{};
      for (final label in [
        item.remarks,
        for (final route in item.routes)
          for (final episode in route.episodes) episode.name,
      ]) {
        final day = CinemaShowEpisode(label).day;
        if (day.isNotEmpty) years.add(day.substring(0, 4));
        if (years.length > 1) break;
      }
      if (years.length == 1 && years.single == anchor.year) {
        // The grouping pass still checks title, season, kind and external IDs.
        return item.copyWith(year: anchor.year);
      }
    }
    // A verified theatrical release may be filed under a provider's ethics label.
    if (anchor.sourceId != 'douban-discovery' ||
        anchor.category != '电影' ||
        item.category != '伦理片' ||
        !RegExp(r'^\d{4}$').hasMatch(anchor.year) ||
        item.year != anchor.year ||
        (item.doubanId.isNotEmpty && item.doubanId != anchor.doubanId)) {
      return item;
    }
    String name(String value) => cinemaGroupedWorkTitleKey(
      value.replaceFirst(RegExp(r'[（(](?:完整版|未删减版)[）)]$'), ''),
      anchor.year,
    );
    final official = {
      name(anchor.title),
      ...cinemaTitleAliases(anchor.aliases).map(name),
    };
    return official.contains(name(item.title))
        ? item.copyWith(
            category: anchor.category,
            doubanId: anchor.doubanId,
            aliases: [
              item.aliases,
              anchor.title,
              anchor.aliases,
            ].where((s) => s.isNotEmpty).join(' / '),
          )
        : item;
  }

  final variants = groupCinemaTitles([
    anchor,
    ...known,
  ]).first.variants.toList();
  final choices = sources
      .where((s) => s.enabled && s.kind == CinemaSourceKind.maccms)
      .toList();
  final end = maxDuration == null ? null : DateTime.now().add(maxDuration);
  var subscribed = true;
  bool active() => subscribed && isCurrent();
  Future<List<CinemaTitle>> fetch(
    CinemaSource source,
    void Function(List<CinemaTitle>) publish,
  ) async {
    final result = <CinemaTitle>[];
    try {
      final perSource = DateTime.now().add(const Duration(seconds: 18));
      final deadline = end != null && end.isBefore(perSource) ? end : perSource;
      List<CinemaTitle> matches() => groupCinemaTitles([anchor, ...result])
          .first
          .variants
          .where((t) => t.sourceId == source.id && t.key != anchor.key)
          .toList();
      final pages = <String, int>{};
      Object? failure;
      for (var page = 1; page <= 3 && active(); page++) {
        for (final query in cinemaWorkQueries(anchor)) {
          if (!active() || page > (pages[query] ?? 1)) continue;
          final remaining = deadline.difference(DateTime.now());
          if (remaining <= Duration.zero) break;
          var listening = true;
          final partialResults = <String, CinemaTitle>{};
          try {
            // An exact match can arrive while another alias is still waiting
            // on its server. Do not drop it when the total query budget ends.
            final request = parallelSources
                ? repository.searchProgressive(
                    source,
                    query,
                    page: page,
                    onBatch: (items) {
                      if (!listening || !active()) return;
                      for (final item in items.where(
                        (t) => t.sourceId == source.id,
                      )) {
                        partialResults[item.key] = classify(item);
                      }
                      final partial =
                          groupCinemaTitles([
                                anchor,
                                ...result,
                                ...partialResults.values,
                              ])
                              .firstWhere(
                                (g) =>
                                    g.variants.any((v) => v.key == anchor.key),
                              )
                              .variants
                              .where(
                                (t) =>
                                    t.sourceId == source.id &&
                                    t.key != anchor.key,
                              )
                              .toList();
                      if (partial.isNotEmpty) publish(partial);
                    },
                  )
                : repository.search(source, query, page: page);
            final found = await request.timeout(
              remaining < const Duration(seconds: 6)
                  ? remaining
                  : const Duration(seconds: 6),
            );
            if (!active()) return result;
            pages[query] = found.pageCount;
            result.addAll(
              found.items.where((t) => t.sourceId == source.id).map(classify),
            );
            if (parallelSources && active()) {
              final partial = matches();
              if (partial.isNotEmpty) publish(partial);
            }
          } catch (error) {
            result.addAll(partialResults.values);
            pages[query] = 0;
            failure ??= error;
          } finally {
            listening = false;
          }
        }
        if (!active()) return result;
        final matched = matches();
        if (matched.any((t) => cinemaVariantQuality(t) > 0) ||
            parallelSources && matched.any((t) => t.routes.isNotEmpty)) {
          break;
        }
      }
      if (!active()) return result;
      if (failure != null) {
        onSourceError?.call(source, failure);
      } else {
        onSourceChecked?.call(source);
      }
      return result;
    } catch (error) {
      if (active()) onSourceError?.call(source, error);
      // A later page may fail after an earlier page found usable variants.
      return result;
    }
  }

  final pending = <int>{};
  final results = List<List<CinemaTitle>>.generate(choices.length, (_) => []);
  var changed = false;
  var updated = Completer<void>();
  void wake() {
    if (!updated.isCompleted) updated.complete();
  }

  var next = 0;
  final parallelism = parallelSources
      ? (maxParallelSources ?? choices.length).clamp(1, choices.length + 1)
      : 3;
  try {
    while (active()) {
      updated = Completer<void>();
      final startMore = fillAvailableSlots || pending.isEmpty;
      while (startMore &&
          next < choices.length &&
          pending.length < parallelism) {
        if (end != null && !DateTime.now().isBefore(end)) {
          onSourceError?.call(choices[next], TimeoutException('本轮片源检查已到时限'));
          next = choices.length;
          break;
        }
        final index = next++;
        pending.add(index);
        unawaited(
          fetch(choices[index], (items) {
            results[index] = items;
            changed = true;
            wake();
          }).then<void>((items) {
            if (!active()) {
              pending.remove(index);
              wake();
              return;
            }
            results[index] = items;
            pending.remove(index);
            changed = true;
            wake();
          }),
        );
      }
      if (!changed) {
        if (pending.isEmpty) return;
        await updated.future;
        if (!active()) return;
        if (!changed) continue;
      }
      changed = false;
      // Completion order controls when results appear, never source priority.
      final grouped = groupCinemaTitles([
        anchor,
        ...variants,
        ...results.expand((r) => r),
      ]);
      yield List.unmodifiable(
        grouped
            .firstWhere((g) => g.variants.any((v) => v.key == anchor.key))
            .variants,
      );
    }
  } finally {
    subscribed = false;
  }
}
