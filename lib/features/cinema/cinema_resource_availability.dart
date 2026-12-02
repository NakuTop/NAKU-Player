import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'cinema_grouping.dart';
import 'cinema_home_cache.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_repository.dart';
import 'cinema_work_sources.dart';

enum CinemaResourceState {
  waiting,
  checking,
  found,
  missing,
  incomplete,
  noSources,
}

class CinemaResourceAvailability {
  const CinemaResourceAvailability({
    this.state = CinemaResourceState.waiting,
    this.variants = const [],
    this.checked = 0,
    this.total = 0,
    this.confirmedQualityTier = 0,
  });
  final CinemaResourceState state;
  final List<CinemaTitle> variants;
  final int checked, total, confirmedQualityTier;
  bool get has4K => variants.any((t) => cinemaVariantQuality(t) > 0);
  String get label => switch (state) {
    CinemaResourceState.waiting => '待查找资源',
    CinemaResourceState.checking => '正在查找资源',
    CinemaResourceState.found => switch (confirmedQualityTier) {
      >= 4320 => '有资源 · 8K',
      >= 2160 => '有资源 · 4K',
      0 => '有资源 · 画质待检测',
      _ => '有资源',
    },
    CinemaResourceState.missing => '暂未找到资源',
    CinemaResourceState.incomplete => '资源查询未完成',
    CinemaResourceState.noSources => '未启用片源',
  };
}

class CinemaResourceEntry extends ValueNotifier<CinemaResourceAvailability> {
  CinemaResourceEntry() : super(const CinemaResourceAvailability());
  DateTime? completedAt;
  DateTime? retryAfter;
  Future<CinemaResourceAvailability>? pending;
  final consumers = <bool Function()>[];
  bool get observed => hasListeners;
}

/// Only mounted cards enqueue work. Two work lookups at once, with the shared
/// discovery routine limiting each to three providers. Cache keys include the
/// entire enabled-source configuration, so a new URL cannot reuse old results.
class CinemaResourceAvailabilityService {
  CinemaResourceAvailabilityService(
    this.repository, {
    DateTime Function()? now,
    CinemaHomeCache? cache,
  }) : _now = now ?? DateTime.now,
       _cache = cache;
  static const _matchingVersion = 3;
  final CinemaRepository repository;
  final DateTime Function() _now;
  final CinemaHomeCache? _cache;
  final _entries = <String, CinemaResourceEntry>{};
  final _queue = <Future<void> Function()>[];
  int _active = 0;
  bool _disposed = false;

  List<CinemaSource> _sources(Iterable<CinemaSource> sources) => sources
      .where((s) => s.enabled && s.kind == CinemaSourceKind.maccms)
      .toList();

  String _key(CinemaTitle title, Iterable<CinemaSource> sources) => jsonEncode([
    'work-scope',
    _matchingVersion,
    repository.hideShortDramas,
    cinemaGroupedWorkTitleKey(
      cinemaProviderWorkTitle(title.title, title.year, title.category),
      title.year,
    ),
    title.year,
    title.doubanId,
    title.imdbId,
    title.rottenTomatoesId,
    title.category,
    title.releaseDateText,
    _sources(sources).map((s) => s.toJson()).toList(),
  ]);

  CinemaResourceEntry entry(CinemaTitle title, Iterable<CinemaSource> sources) {
    final key = _key(title, sources);
    // Evict only unobserved completed entries. Active cards retain their state.
    if (_entries.length >= 160 && !_entries.containsKey(key)) {
      final stale = _entries.entries
          .where((e) => !e.value.observed && e.value.pending == null)
          .map((e) => e.key)
          .toList();
      for (final key in stale.take(40)) {
        _entries.remove(key)?.dispose();
      }
    }
    return _entries.putIfAbsent(key, () {
      final entry = CinemaResourceEntry();
      final stored = _cache?.get('resource', key);
      if (stored != null) {
        try {
          final state = CinemaResourceState.values.byName(
            stored['state'] as String,
          );
          if (stored['matchingVersion'] != _matchingVersion) return entry;
          if (state != CinemaResourceState.found &&
              state != CinemaResourceState.missing &&
              state != CinemaResourceState.incomplete &&
              state != CinemaResourceState.noSources) {
            return entry;
          }
          final allowedIds = _sources(sources).map((s) => s.id).toSet();
          final variants = jsonMaps(stored['variants'])
              .map(CinemaTitle.fromJson)
              .where(
                (t) =>
                    allowedIds.contains(t.sourceId) &&
                    t.routes.any(
                      (r) => r.episodes.any((e) => e.url.isNotEmpty),
                    ),
              )
              .toList();
          if (state == CinemaResourceState.found && variants.isEmpty) {
            return entry;
          }
          entry.completedAt = DateTime.parse(stored['at'] as String);
          entry.retryAfter = DateTime.tryParse(
            stored['retryAfter']?.toString() ?? '',
          );
          entry.value = CinemaResourceAvailability(
            state: state,
            variants: variants,
            checked: stored['checked'] as int,
            total: allowedIds.length,
          );
        } catch (_) {
          // Ignore just this optional entry, without clearing other results.
        }
      }
      return entry;
    });
  }

  void confirmQuality(
    CinemaTitle title,
    Iterable<CinemaSource> sources,
    int tier,
  ) {
    if (_disposed) return;
    final target = _entries[_key(title, sources)];
    if (target == null) return;
    final value = target.value;
    if (value.confirmedQualityTier == tier) return;
    target.value = CinemaResourceAvailability(
      state: value.state,
      variants: value.variants,
      checked: value.checked,
      total: value.total,
      confirmedQualityTier: tier,
    );
  }

  CinemaResourceAvailability? peek(
    CinemaTitle title,
    Iterable<CinemaSource> sources,
  ) => entry(title, sources).value;

  Future<CinemaResourceAvailability> check(
    CinemaTitle title,
    Iterable<CinemaSource> sources, {
    bool Function()? isCurrent,
    bool force = false,
    List<CinemaTitle> known = const [],
  }) {
    if (_disposed) return Future.value(const CinemaResourceAvailability());
    final selected = _sources(sources);
    final target = entry(title, selected);
    bool playable(CinemaTitle item) =>
        item.routes.any((r) => r.episodes.any((e) => e.url.isNotEmpty));
    final sourceIds = selected.map((s) => s.id).toSet();
    final evidence = [
      title,
      ...known,
    ].where((v) => sourceIds.contains(v.sourceId) && playable(v)).toList();
    List<CinemaTitle> matchingEvidence() {
      if (evidence.isEmpty || known.isEmpty) return evidence;
      final variants = <String, CinemaTitle>{
        for (final item in [...target.value.variants, ...evidence])
          if (sourceIds.contains(item.sourceId) && playable(item)) item.key: item,
      };
      final members = groupCinemaTitles([
        variants[title.key] ?? title,
        ...variants.values,
      ]).first.variants;
      return orderCinemaVariants(
        members.where((item) => variants.containsKey(item.key)),
        sourceIds,
      );
    }

    late final matched = matchingEvidence();
    final cachedKeys = target.value.variants.map((item) => item.key).toSet();
    final freshMatch =
        matched.isNotEmpty &&
        (target.value.state != CinemaResourceState.found ||
            matched.any((item) => !cachedKeys.contains(item.key)));
    final ttl = target.value.state == CinemaResourceState.incomplete
        ? const Duration(seconds: 30)
        : target.value.state == CinemaResourceState.found
        ? const Duration(hours: 6)
        : const Duration(minutes: 10);
    if (!force &&
        !freshMatch &&
        ((target.retryAfter?.isAfter(_now()) ?? false) ||
            target.completedAt != null &&
                _now().difference(target.completedAt!) < ttl)) {
      return Future.value(target.value);
    }
    target.consumers.add(isCurrent ?? () => true);
    final pending = target.pending;
    if (pending != null) {
      if (!freshMatch) return pending;
      // An earlier metadata-only check may still finish empty. The next
      // check uses the catalogue response that arrived in the meantime.
      return pending.then(
        (value) => _disposed || isCurrent?.call() == false
            ? value
            : check(title, selected, known: known, isCurrent: isCurrent),
      );
    }
    final done = Completer<CinemaResourceAvailability>();
    target.pending = done.future;
    bool current() => !_disposed && target.consumers.any((f) => f());
    _queue.add(() async {
      final previous = target.value;
      var checked = 0;
      var failed = false;
      var variants = <CinemaTitle>[];
      final checkedSources = <String>{};
      void sourceChecked(CinemaSource source) {
        if (checkedSources.add(source.id)) checked++;
      }

      void publish(CinemaResourceState state) {
        if (_disposed) return;
        // Revalidation must not turn a saved badge into a loading placeholder.
        if (state == CinemaResourceState.checking &&
            (previous.state == CinemaResourceState.found ||
                previous.state == CinemaResourceState.missing)) {
          return;
        }
        if (state == CinemaResourceState.incomplete &&
            (previous.state == CinemaResourceState.found ||
                previous.state == CinemaResourceState.missing)) {
          target.value = previous;
          target.retryAfter = _now().add(const Duration(seconds: 30));
          return;
        }
        target.value = CinemaResourceAvailability(
          state: state,
          variants: List.unmodifiable(variants),
          checked: checked,
          total: selected.length,
          confirmedQualityTier: target.value.confirmedQualityTier,
        );
      }

      try {
        if (!current()) return;
        if (selected.isEmpty) {
          publish(CinemaResourceState.noSources);
          target.completedAt = _now();
          return;
        }
        if (matched.isNotEmpty) {
          variants = matched;
          checked = variants.map((v) => v.sourceId).toSet().length;
          publish(CinemaResourceState.found);
          target.completedAt = _now();
          target.retryAfter = null;
          return;
        }
        publish(CinemaResourceState.checking);
        final ownSource = selected
            .where((source) => source.id == title.sourceId)
            .firstOrNull;
        var hydratedAnchor = false;
        if (ownSource != null) {
          // A source-native card already identifies an exact catalogue entry.
          // Confirm that entry before paying for a name search across sources.
          var ownTitle = title;
          sourceChecked(ownSource);
          if (!playable(ownTitle)) {
            hydratedAnchor = true;
            try {
              ownTitle = await repository
                  .detail(ownSource, ownTitle)
                  .timeout(const Duration(seconds: 8));
            } catch (_) {
              failed = true;
            }
          }
          if (!current()) {
            if (previous.state == CinemaResourceState.found ||
                previous.state == CinemaResourceState.missing) {
              target.value = previous;
            } else {
              publish(CinemaResourceState.waiting);
            }
            return;
          }
          if (ownTitle.key == title.key && playable(ownTitle)) {
            variants = [ownTitle];
            publish(CinemaResourceState.found);
            target.completedAt = _now();
            target.retryAfter = null;
            return;
          }
          if (ownTitle.key != title.key) failed = true;
        }
        await for (final found in discoverCinemaWorkSources(
          anchor: title,
          known: known,
          fillAvailableSlots: true,
          sources: selected,
          repository: repository,
          isCurrent: current,
          maxDuration: const Duration(seconds: 25),
          onSourceChecked: sourceChecked,
          onSourceError: (_, _) {
            failed = true;
          },
        )) {
          if (!current()) break;
          // Some list APIs omit playback lines: hydrate the exact source ID
          // before claiming that a resource exists. Never probe a video here.
          final playable = <CinemaTitle>[];
          for (var item in found.where(
            (t) => selected.any((source) => source.id == t.sourceId),
          )) {
            if (item.routes.isEmpty) {
              // The discovery stream also includes its anchor. Do not repeat
              // an empty or failed exact-entry lookup during the same check.
              if (hydratedAnchor && item.key == title.key) continue;
              final source = selected
                  .where((s) => s.id == item.sourceId)
                  .firstOrNull;
              if (source == null || !current()) continue;
              try {
                item = await repository
                    .detail(source, item)
                    .timeout(const Duration(seconds: 8));
              } catch (_) {
                failed = true;
                continue;
              }
            }
            if (!current()) break;
            if (item.routes.any(
              (r) => r.episodes.any((e) => e.url.isNotEmpty),
            )) {
              playable.add(item);
            }
          }
          if (!current()) break;
          variants = orderCinemaVariants(playable, selected.map((s) => s.id));
          publish(
            variants.isEmpty
                ? CinemaResourceState.checking
                : CinemaResourceState.found,
          );
          // A positive badge needs one confirmed catalogue resource. Other
          // providers and additional editions are discovered on the detail
          // page, keeping the next visible card out of a long source queue.
          if (variants.isNotEmpty) break;
        }
        if (!current()) {
          if (variants.isEmpty &&
              (previous.state == CinemaResourceState.found ||
                  previous.state == CinemaResourceState.missing)) {
            target.value = previous;
            return;
          }
          publish(
            variants.isEmpty
                ? CinemaResourceState.waiting
                : CinemaResourceState.found,
          );
          return;
        }
        publish(
          variants.isNotEmpty
              ? CinemaResourceState.found
              : failed
              ? CinemaResourceState.incomplete
              : CinemaResourceState.missing,
        );
        if (!failed ||
            variants.isNotEmpty ||
            previous.state != CinemaResourceState.found &&
                previous.state != CinemaResourceState.missing) {
          target.completedAt = _now();
          target.retryAfter = null;
        }
      } catch (_) {
        publish(
          variants.isEmpty
              ? CinemaResourceState.incomplete
              : CinemaResourceState.found,
        );
        if (previous.state != CinemaResourceState.found &&
            previous.state != CinemaResourceState.missing) {
          target.completedAt = _now();
        }
      } finally {
        if (!_disposed && target.completedAt != null) {
          await _cache?.put('resource', _key(title, selected), {
            'matchingVersion': _matchingVersion,
            'at': target.completedAt!.toIso8601String(),
            'retryAfter': target.retryAfter?.toIso8601String(),
            'state': target.value.state.name,
            'checked': target.value.checked,
            'variants': target.value.variants
                .take(6)
                .map((t) => t.toJson())
                .toList(),
          });
        }
        target.pending = null;
        target.consumers.clear();
        done.complete(target.value);
      }
    });
    _drain();
    return done.future;
  }

  void _drain() {
    while (_active < 2 && _queue.isNotEmpty) {
      final run = _queue.removeAt(0);
      _active++;
      unawaited(
        run().whenComplete(() {
          _active--;
          _drain();
        }),
      );
    }
  }

  void dispose() {
    _disposed = true;
    // Queued jobs still complete their futures; they observe disposed first.
    _drain();
    // ValueNotifiers may still have mounted listeners during parent disposal;
    // let those widgets detach naturally instead of notifying disposed state.
    _entries.clear();
  }
}
