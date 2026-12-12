import 'cinema_catalog_categories.dart';
import 'cinema_models.dart';
import 'cinema_media_identity.dart';
import 'cinema_original_match.dart' show originalEpisode;

/// Chinese catalogue names often omit the spaces used by metadata providers.
/// Preserve English word boundaries and spaces around punctuation.
String cinemaSourceQuery(String title) => title.trim().replaceAll(
  RegExp(
    r'(?<=[\u3400-\u9fff])\s+(?=[\u3400-\u9fff0-9])|(?<=[0-9])\s+(?=[\u3400-\u9fff])',
  ),
  '',
);

final _seasonId = RegExp(r'^(\d+)~s([1-9][0-9]?)$');
final _episode = RegExp(
  r'^(?:第\s*([0-9一二两兩三四五六七八九十]{1,4})\s*季[\s._-]*第\s*([0-9一二两兩三四五六七八九十]{1,4})\s*[集话話]|s(\d{1,2})[\s._-]*e(\d{1,4}))$',
  caseSensitive: false,
);

String cinemaCatalogId(String id) => _seasonId.firstMatch(id)?[1] ?? id;

bool cinemaMatchesWorkQuery(CinemaTitle title, String query) {
  if (cinemaSameSearchTitle(title.title, query, title.year)) return true;
  if (RegExp(
    '解说|解說|影评|影評|预告|預告|花絮',
  ).hasMatch('${title.title} ${title.category}')) {
    return false;
  }
  return [
    if (title.doubanId.isNotEmpty) cinemaRegionalTitle(title.title, title.year),
    ...cinemaTitleAliases(title.aliases),
  ].any((name) => cinemaSameSearchTitle(name, query, title.year));
}

CinemaSeasonName? cinemaShortVarietySeason(String value) {
  final match = RegExp(
    r'^(.{2,}?[^\d])\s*([1-9]\d?)$',
  ).firstMatch(cinemaIdentityTypography(value).trim());
  return match == null
      ? null
      : (work: match[1]!.trim(), number: int.parse(match[2]!));
}

/// A themed season may have a numbered provider alias. Only accept a unique
/// coordinate belonging to the same programme, consistent with its own label.
CinemaSeasonName? cinemaVarietyAliasSeason(CinemaTitle title) {
  final base = title.title.replaceFirst(cinemaVarietyEdition, '').trim();
  final explicit = cinemaSeasonName(base);
  final key = cinemaGroupedWorkTitleKey(explicit?.work ?? base, '');
  final candidates = <String, CinemaSeasonName>{};
  for (final alias in cinemaTitleAliases(title.aliases)) {
    final season = cinemaSeasonName(
      alias.replaceFirst(cinemaVarietyEdition, '').trim(),
    );
    if (season == null ||
        (explicit != null && season.number != explicit.number))
      continue;
    final family = cinemaGroupedWorkTitleKey(season.work, '');
    if (family.length < 2 || !key.startsWith(family)) continue;
    candidates['$family#${season.number}'] = season;
  }
  return candidates.length == 1 ? candidates.values.single : null;
}

bool cinemaMatchesSeasonQuery(CinemaTitle title, CinemaSeasonName query) {
  if (cinemaTitleSeasonKeys(title).contains(cinemaSeasonLookupKey(query))) {
    return true;
  }
  if (!cinemaVarietyCategory(title.category)) return false;
  final primary = cinemaSeasonName(
    cinemaCleanWorkTitle(
      title.title.replaceFirst(cinemaVarietyEdition, ''),
      title.year,
    ),
  );
  final hint =
      cinemaVarietyAliasSeason(title) ??
      cinemaShortVarietySeason(
        title.title.replaceFirst(cinemaVarietyEdition, '').trim(),
      );
  if ((primary == null || primary.number == query.number) &&
      hint?.number == query.number &&
      cinemaSameSearchTitle(hint!.work, query.work, title.year))
    return true;
  if (primary == null &&
      query.number == 1 &&
      !cinemaVarietyEdition.hasMatch(title.title)) {
    return cinemaSameSearchTitle(title.title, query.work, title.year);
  }
  if (primary?.number != query.number) return false;
  if (cinemaSameSearchTitle(primary!.work, query.work, title.year)) return true;
  return cinemaTitleAliases(title.aliases).any((alias) {
    final alternate = cinemaSeasonName(alias);
    if (alternate != null && alternate.number != query.number) return false;
    return cinemaSameSearchTitle(
      alternate?.work ?? alias,
      query.work,
      title.year,
    );
  });
}

final _seasonChapterSeparator = RegExp(r'[:：]');
final _crampedSeasonAlias = RegExp(
  r'^(?:[A-Z]{2,10}(\d{1,2})\s+|[\u3400-\u9fff]+\s+)([A-Za-z].+)$',
);
final _seasonEpisodePrefix = RegExp(
  r'^(?:第\s*([0-9一二两兩三四五六七八九十]+)\s*季[\s._-]*第\s*[0-9一二两兩三四五六七八九十百]+\s*[集话話期]|s(\d{1,2})[\s._-]*e\d{1,4})(?!\d)',
  caseSensitive: false,
);

String cinemaSeasonLookupKey(CinemaSeasonName season) =>
    '${cinemaGroupedWorkTitleKey(season.work, '')}#${season.number}';

String _seasonTitle(CinemaTitle title) => cinemaProviderWorkTitle(
  cinemaVarietyCategory(title.category)
      ? title.title.replaceFirst(cinemaVarietyEdition, '')
      : title.title,
  title.year,
  title.category,
);

Iterable<String> _seasonAliases(CinemaTitle title) sync* {
  for (final alias in cinemaTitleAliases(title.aliases)) {
    final name = cinemaProviderWorkTitle(alias, title.year, title.category);
    yield name;
    // Feeds sometimes concatenate a local alias or an abbreviated season code
    // with the complete English name without the normal alias delimiter.
    final cramped = _crampedSeasonAlias.firstMatch(name);
    if (cramped == null) continue;
    final english = cinemaSeasonName(cramped[2]!);
    if (english != null &&
        (cramped[1] == null ||
            cinemaSeasonNumber(cramped[1]!) == english.number)) {
      yield cramped[2]!;
    }
  }
}

/// The family before a named chapter is useful only with numeric or subject
/// evidence. Term boundaries keep similarly prefixed series distinct.
String? cinemaNamedSeasonFamily(String name) {
  final base = cinemaSeasonName(name)?.work ?? name;
  final parts = cinemaIdentityTypography(base).split(_seasonChapterSeparator);
  final family = parts.first.trim();
  return parts.length == 2 && family.length >= 2 && parts.last.trim().isNotEmpty
      ? family
      : null;
}

/// A single explicitly tagged season may be filed under its chapter name.
/// A whole-series bundle can never assign its aliases to one season.
Set<int> _taggedSeasons(CinemaTitle title) {
  final seasons = <int>{};
  for (final episode in title.routes.expand((route) => route.episodes)) {
    final match = _seasonEpisodePrefix.firstMatch(
      cinemaIdentityTypography(episode.name).trim(),
    );
    if (match == null) continue;
    final number = cinemaSeasonNumber(match[1] ?? match[2]!);
    if (number != null && number > 0) seasons.add(number);
    if (seasons.length > 1) break;
  }
  return seasons;
}

/// A different primary spelling can borrow a numbered alias only when another
/// row corroborates it. Keep collection aliases out of that comparison.
Set<String> cinemaUnlabelledSeasonKeys(CinemaTitle title) {
  final aliases = _seasonAliases(title).map(cinemaSeasonName).nonNulls.toSet();
  if (aliases.map((season) => season.number).toSet().length != 1 ||
      _taggedSeasons(title).length > 1) {
    return {};
  }
  return aliases.map(cinemaSeasonLookupKey).toSet();
}

CinemaSeasonName? cinemaTitleSeason(CinemaTitle title) {
  final primary = _seasonTitle(title);
  final labelled = cinemaSeasonName(primary);
  if (labelled != null) return labelled;
  final family = cinemaNamedSeasonFamily(primary);
  final tags = _taggedSeasons(title);
  final tagged =
      title.originalReference?.season ??
      (tags.length == 1 ? tags.single : null);
  if (tagged != null) return (work: family ?? primary, number: tagged);
  // A family-level alias on its own cannot turn a series or a compilation
  // into one of its seasons.
  if (family == null) return null;
  final key = cinemaGroupedWorkTitleKey(family, '');
  final aliases = _seasonAliases(title)
      .map(cinemaSeasonName)
      .nonNulls
      .where((season) => cinemaGroupedWorkTitleKey(season.work, '') == key)
      .toSet();
  return aliases.map((season) => season.number).toSet().length == 1
      ? aliases.first
      : null;
}

Set<String> cinemaTitleSeasonKeys(
  CinemaTitle title, {
  bool includeUnnumberedAliases = true,
}) {
  final season = cinemaTitleSeason(title);
  if (season == null) return {};
  final keys = {cinemaSeasonLookupKey(season)};
  final projectedFamily = cinemaIsSeasonProjection(title)
      ? cinemaNamedSeasonFamily(season.work)
      : null;
  if (projectedFamily != null) {
    keys.add(
      cinemaSeasonLookupKey((work: projectedFamily, number: season.number)),
    );
  }
  for (final alias in _seasonAliases(title)) {
    final labelled = cinemaSeasonName(alias);
    if (labelled != null) {
      if (labelled.number == season.number) {
        keys.add(cinemaSeasonLookupKey(labelled));
      }
    } else if (includeUnnumberedAliases) {
      final family = cinemaNamedSeasonFamily(alias) ?? alias;
      keys.add(cinemaSeasonLookupKey((work: family, number: season.number)));
    }
  }
  return keys;
}

final cinemaVarietyEdition = RegExp(
  r'\s*[（(【\[]?\s*(?:加更版?|沉浸版|[抢搶][鲜鮮]版|(?:会员|會員|VIP)\s*(?:Plus|加长|加長)?\s*版|番外篇|下饭版|下飯版|独享版|獨享版|舞台纯享版|舞台純享版|纯享版?|純享版?|精编版|精編版|完整版)\s*[）)】\]]?\s*$',
  caseSensitive: false,
);
final _showCoordinate = RegExp(
  r'^(?:第\s*([0-9一二两兩三四五六七八九十]+)\s*季[\s._-]*第\s*([0-9一二两兩三四五六七八九十百]+)\s*([集期])|S(\d{1,2})[\s._-]*E(\d+))\s*(.*)$',
  caseSensitive: false,
);
final _specialSeason = RegExp(r'^第\s*([0-9一二两兩三四五六七八九十]+)\s*季\s*(.+)$');
final _datedShow = RegExp(
  r'(?<!\d)((?:19|20)\d{2})(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])(?!\d)',
);

List<CinemaTitle> _varietySeasons(CinemaTitle title) {
  final groups = <int, List<CinemaRoute>>{};
  var unlabelled = false;
  for (final route in title.routes) {
    final parts = <int, List<CinemaEpisode>>{};
    bool special(CinemaEpisode e) => RegExp(
      r'^(?:第\s*0+\s*季|s0+[\s._-]*e)',
      caseSensitive: false,
    ).hasMatch(e.name.trim());
    for (final e in [
      ...route.episodes.where((e) => !special(e)),
      ...route.episodes.where(special),
    ]) {
      final m = _showCoordinate.firstMatch(
        cinemaIdentityTypography(e.name).trim(),
      );
      if (m == null) {
        unlabelled = true;
        continue;
      }
      var season = cinemaSeasonNumber(m[1] ?? m[4]!);
      var label = m[6]!.trim();
      final period = m[2] ?? m[5]!, unit = m[3] ?? '集';
      if (label.isEmpty || RegExp(r'^[（(]?[上中下][）)]?$').hasMatch(label)) {
        label =
            '第${cinemaSeasonNumber(period) ?? period}$unit' +
            label.replaceAll(RegExp('[（()）]'), '');
      }
      if (RegExp(r'^0+$').hasMatch(m[1] ?? m[4]!)) {
        final inner = _specialSeason.firstMatch(label);
        if (inner == null) continue;
        season = cinemaSeasonNumber(inner[1]!);
        label = inner[2]!;
      }
      if (season == null || season < 1 || season > 99) continue;
      (parts[season] ??= []).add(CinemaEpisode(name: label, url: e.url));
    }
    for (final part in parts.entries) {
      (groups[part.key] ??= []).add(
        CinemaRoute(name: route.name, episodes: part.value),
      );
    }
  }
  if (groups.isEmpty || (groups.length == 1 && unlabelled)) return [title];
  final base = title.title.replaceFirst(cinemaVarietyEdition, '').trim();
  final work = cinemaSeasonName(base)?.work ?? base;
  final edition = title.title.substring(base.length).trim();
  final seasons = groups.keys.toList()..sort();
  return [
    for (final season in seasons)
      CinemaTitle.fromJson({
        ...title.toJson(),
        'id': '${title.id}~s$season',
        'title': '$work 第$season季$edition',
        'routes': groups[season]!.map((r) => r.toJson()).toList(),
        'year':
            (groups[season]!
                    .expand((r) => r.episodes)
                    .expand((e) => _datedShow.allMatches(e.name))
                    .map((m) => m[1]!)
                    .toList()
                  ..sort())
                .firstOrNull ??
            '',
        'releaseDateText': '',
        'doubanId': '',
        'imdbId': '',
        'rottenTomatoesId': '',
        'sourceDoubanScore': null,
      }),
  ];
}

bool cinemaIsSeasonProjection(CinemaTitle title) =>
    _seasonId.hasMatch(title.id);

List<String> cinemaWorkQueries(CinemaTitle title) {
  final name = cinemaSourceQuery(cinemaCleanWorkTitle(title.title, title.year));
  return {
    ...cinemaWorkSearchQueries(name),
    for (final alias in _seasonAliases(title).take(4)) cinemaSourceQuery(alias),
  }.where((query) => query.isNotEmpty).take(6).toList();
}

/// The same bounded query set is used regardless of how the season was typed.
List<String> cinemaSeasonQueries(CinemaSeasonName season) {
  final work = cinemaSourceQuery(season.work);
  final number = season.number;
  return [
    if (RegExp(r'[\u3400-\u9fff]').hasMatch(work)) ...[
      '$work第$number季',
      '$work第${cinemaChineseSeasonNumber(number)}季',
    ] else ...[
      '$work Season $number',
      '$work S${number.toString().padLeft(2, '0')}',
    ],
    work,
  ];
}

/// Split explicitly season-labelled bundles, never infer a season from order.
/// Virtual IDs retain the original API ID losslessly (including 64-bit IDs).
List<CinemaTitle> cinemaSplitSeasons(CinemaTitle title) {
  if (cinemaVarietyCategory(title.category) &&
      RegExp(r'^\d+$').hasMatch(title.id)) {
    return _varietySeasons(title);
  }
  if (!RegExp(r'^\d+$').hasMatch(title.id) ||
      !RegExp('剧|劇|动漫|動漫|動畫|动画').hasMatch(title.category) ||
      cinemaSeasonName(title.title) != null ||
      title.routes.isEmpty) {
    return [title];
  }
  final seasons = <int, List<CinemaRoute>>{};
  var unlabelled = false;
  for (final route in title.routes) {
    final groups = <int, List<CinemaEpisode>>{};
    for (final episode in route.episodes) {
      final label = cinemaIdentityTypography(episode.name).trim();
      final coordinate = originalEpisode(label);
      final season = coordinate.season, number = coordinate.episode;
      if (season == null ||
          season < 1 ||
          season > 99 ||
          number == null ||
          number < 1) {
        unlabelled = true;
        continue;
      }
      groups
          .putIfAbsent(season, () => [])
          .add(
            CinemaEpisode(
              name: _episode.hasMatch(label)
                  ? '第${number.toString().padLeft(2, '0')}集'
                  : episode.name,
              url: episode.url,
              seasonEpisode: episode.seasonEpisode,
            ),
          );
    }
    for (final entry in groups.entries) {
      seasons
          .putIfAbsent(entry.key, () => [])
          .add(CinemaRoute(name: route.name, episodes: entry.value));
    }
  }
  if (seasons.isEmpty ||
      seasons.length == 1 &&
          (unlabelled ||
              cinemaNamedSeasonFamily(_seasonTitle(title)) != null)) {
    return [title];
  }
  final numbers = seasons.keys.toList()..sort();
  return [
    // Keep unassigned extras on the whole-series entry. They must not leak
    // into the independently proven season selectors.
    if (unlabelled) title,
    for (final season in numbers)
      CinemaTitle.fromJson({
        ...title.toJson(),
        'id': '${title.id}~s$season',
        'title': '${title.title} 第$season季',
        'routes': seasons[season]!.map((r) => r.toJson()).toList(),
        // Providers often attach the latest season's metadata to the whole box set.
        if (seasons.length > 1 || season != 1) ...{
          'year': '',
          'releaseDateText': '',
          'doubanId': '',
          'imdbId': '',
          'rottenTomatoesId': '',
          'sourceDoubanScore': null,
        },
      }),
  ];
}
