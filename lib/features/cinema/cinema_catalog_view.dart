import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cinema_aggregate_catalog.dart'
    show CinemaAggregateKind, cinemaMatchesAggregateKind;
import 'cinema_filters.dart';
import 'cinema_grouping.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';

typedef _FilterKey = (String, String, String, bool, bool, String);
typedef _CatalogInput = ({
  List<CinemaTitle> items,
  List<CinemaTitle> discovery,
  CinemaFilters filters,
  List<String> sourcePriority,
  _FilterKey key,
  String search,
});
typedef _GroupedCatalog = ({
  List<CinemaTitleGroup> groups,
  List<CinemaTitle> representatives,
  Map<String, List<CinemaTitle>> variants,
});
typedef _SearchRank = ({int tier, int gap, String family, int season});
typedef _PreparedCatalogue = ({
  _GroupedCatalog catalogue,
  Map<String, _SearchRank> ranks,
});

_PreparedCatalogue _prepareCatalog(_CatalogInput input) {
  final catalogue = _groupCatalog(input);
  final query = _CinemaSearchQuery(input.search);
  return (
    catalogue: catalogue,
    ranks: {
      if (query.needle.isNotEmpty)
        for (final title in catalogue.representatives)
          title.key: query.rank(title, catalogue.variants[title.key]),
    },
  );
}

_GroupedCatalog _groupCatalog(_CatalogInput input) {
  final (_, _, _, grouped, searching, _) = input.key;
  final all = input.discovery.isEmpty
      ? input.items
      : mergeCinemaSearchPage(input.items, input.discovery);
  final filters = input.filters;
  final filtered = filters.isEmpty ? all : all.where(filters.matches).toList();
  final groups = !grouped
      ? const <CinemaTitleGroup>[]
      : !searching
      ? groupCinemaTitles(filtered, sourcePriority: input.sourcePriority)
      : groupCinemaTitles(
              all,
              sourcePriority: input.sourcePriority,
              discoverySuggestions: input.discovery.isNotEmpty,
            )
            .where(
              (group) =>
                  filters.matches(group.catalogTitle) ||
                  group.variants.any(filters.matches),
            )
            .toList();
  return (
    groups: groups,
    representatives: grouped
        ? groups.map((group) => group.catalogTitle).toList()
        : filtered,
    variants: {
      for (final group in groups) group.catalogTitle.key: group.variants,
    },
  );
}

/// One destination's derived catalogue. Callers replace the input list when
/// its contents change. Score updates only re-sort; they never re-group works.
class CinemaCatalogViewCache {
  List<CinemaTitle>? _items, _discovery;
  _FilterKey? _filterKey;
  (CinemaCatalogSort?, String, int, String, CinemaAggregateKind?)? _sortKey;
  List<CinemaTitle> _representatives = const [];
  List<CinemaTitleGroup> _groups = const [];
  Map<String, List<CinemaTitle>> _variants = const {};
  CinemaCatalogView? _view;
  String _query = '';
  _CatalogInput? _wanted, _failed;
  (_CatalogInput, _PreparedCatalogue)? _prepared;
  Map<String, _SearchRank>? _ranks;
  String _rankQuery = '';
  void Function()? _notifyPrepared;
  bool _workerRunning = false;

  bool get isPreparing => _wanted != null;

  static bool _sameInput(_CatalogInput? old, _CatalogInput next) =>
      old != null &&
      identical(old.items, next.items) &&
      identical(old.discovery, next.discovery) &&
      old.key == next.key &&
      old.search == next.search;

  bool _dense(_CatalogInput input) {
    // Keep the first small batch immediate. Once the same query is visible,
    // merge late arrivals off the UI isolate while preserving the old grid.
    final adding = defaultTargetPlatform == TargetPlatform.macOS &&
        _view != null && _query == input.search && _filterKey == input.key;
    if (input.items.length + input.discovery.length >= (adding ? 40 : 80)) {
      return true;
    }
    var episodes = 0;
    for (final title in input.items) {
      for (final route in title.routes) {
        episodes += route.episodes.length;
        if (episodes >= (adding ? 160 : 320)) return true;
      }
    }
    return false;
  }

  Future<void> _prepareLatest() async {
    _workerRunning = true;
    try {
      while (_wanted != null) {
        final input = _wanted!;
        _PreparedCatalogue? result;
        try {
          result = await compute(_prepareCatalog, input);
        } catch (_) {
          // The same inputs can still use the synchronous path.
          if (_sameInput(_wanted, input)) _failed = input;
        }
        if (!_sameInput(_wanted, input)) continue;
        _wanted = null;
        if (result != null) _prepared = (input, result);
        final notify = _notifyPrepared;
        _notifyPrepared = null;
        notify?.call();
      }
    } finally {
      _workerRunning = false;
    }
  }

  static const _emptyView = CinemaCatalogView(
    groups: [],
    representatives: [],
    visible: [],
    variants: {},
    indices: {},
  );

  CinemaCatalogView resolve({
    required List<CinemaTitle> items,
    List<CinemaTitle> discovery = const [],
    required CinemaFilters filters,
    required bool grouped,
    CinemaCatalogSort? sort,
    String provider = '',
    String search = '',
    CinemaAggregateKind? preferredKind,
    List<String> sourcePriority = const [],
    int ratingRevision = 0,
    double? Function(CinemaTitle)? scoreOf,
    void Function()? onBackgroundReady,
  }) {
    final filterKey = (
      filters.year,
      filters.region,
      filters.genre,
      grouped,
      search.trim().isNotEmpty,
      sourcePriority.join('|'),
    );
    if (!identical(_items, items) ||
        !identical(_discovery, discovery) ||
        _filterKey != filterKey) {
      final input = (
        items: items,
        discovery: discovery,
        filters: filters,
        sourcePriority: sourcePriority,
        key: filterKey,
        search: search,
      );
      final prepared = _prepared;
      if (!_sameInput(prepared?.$1, input) &&
          !_sameInput(_failed, input) &&
          onBackgroundReady != null &&
          grouped &&
          search.trim().isNotEmpty &&
          _dense(input)) {
        _wanted = input;
        _notifyPrepared = onBackgroundReady;
        if (!_workerRunning) unawaited(_prepareLatest());
        // A new filter or query must never momentarily show a previous grid.
        return _query == search && _filterKey == filterKey
            ? _view ?? _emptyView
            : _emptyView;
      }
      final ready = _sameInput(prepared?.$1, input) ? prepared!.$2 : null;
      final data = ready?.catalogue ?? _groupCatalog(input);
      _items = items;
      _discovery = discovery;
      _filterKey = filterKey;
      _groups = data.groups;
      _representatives = data.representatives;
      _variants = data.variants;
      _ranks = ready?.ranks;
      _rankQuery = search;
      _sortKey = null;
      _wanted = null;
      _prepared = null;
      _failed = null;
      _notifyPrepared = null;
    } else if (_wanted != null) {
      // Returning to the last committed results invalidates a pending batch.
      _wanted = null;
      _notifyPrepared = null;
    }
    final sortKey = (
      sort,
      sort == CinemaCatalogSort.rating ? provider : '',
      sort == CinemaCatalogSort.rating ? ratingRevision : 0,
      search,
      preferredKind,
    );
    if (_sortKey == sortKey && _view != null) return _view!;
    _sortKey = sortKey;
    var visible = sort == null
        ? _representatives
        : sortCinemaTitles(_representatives, sort, scoreOf: scoreOf);
    final slots = <String, String>{};
    if (search.trim().isNotEmpty) {
      final previous = _query == search ? _view : null;
      final priorOrder = <String, int>{
        for (final entry in (previous?.visible ?? <CinemaTitle>[]).indexed)
          previous!.slotOf(entry.$2): entry.$1,
      };
      for (final title in visible) {
        // Keep the card whose source identity is still a member. If an
        // ambiguous work splits, only that member inherits the old focus.
        slots[title.key] =
            (_variants[title.key] ?? [title])
                .map((v) => v.key)
                .where(priorOrder.containsKey)
                .firstOrNull ??
            title.key;
      }
      final originalOrder = {for (final (i, t) in visible.indexed) t.key: i};
      if (sort != CinemaCatalogSort.rating) {
        visible = [...visible]
          ..sort((a, b) {
            final next = priorOrder.length;
            final i = priorOrder[slots[a.key]] ?? next + originalOrder[a.key]!;
            final j = priorOrder[slots[b.key]] ?? next + originalOrder[b.key]!;
            return i.compareTo(j);
          });
      }
      visible = _orderCinemaSearch(
        visible,
        search,
        variants: _variants,
        preferredKind: preferredKind,
        ranks: _rankQuery == search ? _ranks : null,
      );
    }
    _query = search;
    return _view = CinemaCatalogView(
      slots: slots,
      groups: _groups,
      representatives: _representatives,
      visible: visible,
      variants: _variants,
      indices: {for (var i = 0; i < visible.length; i++) visible[i].key: i},
    );
  }
}

List<CinemaTitle> mergeCinemaSearchPage(
  Iterable<CinemaTitle> known,
  Iterable<CinemaTitle> updates,
) {
  final latest = <String, CinemaTitle>{};
  var changed = false;
  for (final item in known) {
    final prior = latest[item.key];
    if (prior != null) changed = true;
    latest[item.key] = item.withKnownIdentity(prior);
  }
  for (final item in updates) {
    final prior = latest[item.key];
    if (identical(prior, item)) continue;
    latest[item.key] = item.withKnownIdentity(prior);
    changed = true;
  }
  // Keep the projection (and its focus slots) when a progressive final page
  // simply replays the same row references.
  if (!changed && known is List<CinemaTitle>) return known;
  return latest.values.toList();
}

final _supplementalTitle = RegExp('解说|解說|影评|影評|预告|預告|花絮');

class _CinemaSearchQuery {
  _CinemaSearchQuery(this.query) : requested = cinemaSeasonName(query);

  final String query;
  final CinemaSeasonName? requested;
  late final String needle = cinemaSearchKey(requested?.work ?? query);

  _SearchRank rank(CinemaTitle title, List<CinemaTitle>? variants) {
    var tier = 8, distance = 0, season = 0, family = title.key;
    for (final variant in [title, ...?variants]) {
      final name = cinemaProviderWorkTitle(
        variant.title,
        variant.year,
        variant.category,
      );
      final numbered = cinemaSeasonName(name);
      final extra = _supplementalTitle.hasMatch('${variant.category} $name');
      for (final candidate in [name, ...cinemaTitleAliases(variant.aliases)]) {
        final parsed = cinemaSeasonName(candidate);
        final base = cinemaSearchKey(parsed?.work ?? candidate);
        if (base.isEmpty) continue;
        final number = numbered?.number ?? parsed?.number ?? 0;
        final exact =
            base == needle ||
            cinemaSameSearchTitle(
              parsed?.work ?? candidate,
              requested?.work ?? query,
              variant.year,
            );
        final match = exact
            ? (requested == null || number == requested!.number ? 0 : 1)
            : base.startsWith(needle)
            ? 2
            : base.contains(needle)
            ? 3
            : 6;
        final rank = extra ? match + 4 : match;
        final gap = match >= 6 || exact
            ? 0
            : (base.length - needle.length).abs();
        if (rank < tier || rank == tier && gap < distance) {
          tier = rank;
          distance = gap;
          season = number;
          family = exact
              ? needle
              : match < 6
              ? base
              : title.key;
        }
      }
    }
    return (tier: tier, gap: distance, family: family, season: season);
  }
}

/// Relevance belongs to a work. The existing catalogue order breaks ties
/// between families, while numbered seasons within a family stay together.
List<CinemaTitle> rankCinemaSearch(
  List<CinemaTitle> titles,
  String query, {
  Map<String, List<CinemaTitle>> variants = const {},
  CinemaAggregateKind? preferredKind,
}) => _orderCinemaSearch(
  titles,
  query,
  variants: variants,
  preferredKind: preferredKind,
);

List<CinemaTitle> _orderCinemaSearch(
  List<CinemaTitle> titles,
  String query, {
  required Map<String, List<CinemaTitle>> variants,
  required CinemaAggregateKind? preferredKind,
  Map<String, _SearchRank>? ranks,
}) {
  final search = _CinemaSearchQuery(query);
  if (search.needle.isEmpty) return titles;
  final familyOrder = <String, int>{};
  final rows = titles.indexed.map((entry) {
    final (index, title) = entry;
    final rank = ranks?[title.key] ?? search.rank(title, variants[title.key]);
    final order = familyOrder.putIfAbsent(rank.family, () => index);
    return (
      title: title,
      tier: rank.tier,
      gap: rank.gap,
      preferred:
          preferredKind != null &&
          cinemaMatchesAggregateKind(title, preferredKind),
      family: order,
      season: rank.season,
      index: index,
    );
  }).toList();
  // Some sources ignore the keyword or search plot summaries. Once the
  // catalogue identifies an exact series, keep actual name and credit hits
  // rather than filling the search wall with an unrelated provider feed.
  if (search.requested == null &&
      rows.any(
        (row) =>
            row.tier == 0 &&
            row.title.sourceId == 'douban-discovery' &&
            row.title.category == '电视剧',
      )) {
    final local = CinemaLocalQuery(query);
    rows.removeWhere(
      (row) =>
          row.tier >= 6 &&
          row.title.sourceId != 'douban-discovery' &&
          !(variants[row.title.key] ?? [row.title]).any(local.accepts),
    );
  }
  rows.sort((a, b) {
    if (a.tier != b.tier) return a.tier.compareTo(b.tier);
    if (a.gap != b.gap) return a.gap.compareTo(b.gap);
    if (a.preferred != b.preferred) return a.preferred ? -1 : 1;
    if (a.family != b.family) return a.family.compareTo(b.family);
    if (a.season != b.season) return a.season.compareTo(b.season);
    return a.index.compareTo(b.index);
  });
  return rows.map((r) => r.title).toList();
}

class CinemaCatalogView {
  const CinemaCatalogView({
    required this.groups,
    required this.representatives,
    required this.visible,
    required this.variants,
    required this.indices,
    this.slots = const {},
  });
  final Map<String, String> slots;
  String slotOf(CinemaTitle title) => slots[title.key] ?? title.key;
  final List<CinemaTitleGroup> groups;
  final List<CinemaTitle> representatives, visible;
  final Map<String, List<CinemaTitle>> variants;
  final Map<String, int> indices;
}
