import 'cinema_movie_versions.dart';
import 'cinema_variety_episode.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_models.dart';
import 'cinema_media_identity.dart';
import 'cinema_seasons.dart';

/// One search card, retaining each source's own identity and playback data.
class CinemaTitleGroup {
  CinemaTitleGroup({
    required this.key,
    required Iterable<CinemaTitle> variants,
    String preferredSourceId = 'maccms-feifan',
    this.sourcePriority = const [],
    this.discoverySuggestions = false,
  }) : variants = List.unmodifiable(variants),
       _preferredSourceId = preferredSourceId {
    if (this.variants.isEmpty) {
      throw ArgumentError.value(
        variants,
        'variants',
        'A group cannot be empty',
      );
    }
  }

  final String key;
  final List<CinemaTitle> variants;
  final String _preferredSourceId;
  final List<String> sourcePriority;
  final bool discoverySuggestions;

  CinemaTitle get representative => orderCinemaVariants(variants, [
    ...sourcePriority,
    _preferredSourceId,
  ]).first;

  /// Keep the preferred playback source while sharing only unambiguous rating
  /// identities from variants that already passed the work identity checks.
  /// The original variants remain untouched for playback and persistence.
  late final CinemaTitle catalogTitle = _catalogTitle();

  CinemaTitle _catalogTitle({CinemaTitle? primary}) {
    var selected = primary ?? representative;
    if (cinemaVarietyCategory(selected.category)) {
      final reports = <(int, String), Set<String>>{};
      for (final variant in variants) {
        final info = CinemaShowEpisode(
          variant.remarks,
          collectionEdition:
              cinemaVarietyEdition.stringMatch(variant.title) ?? '',
        );
        final issue = int.tryParse(info.issue);
        if (issue != null &&
            info.section == CinemaShowSection.main &&
            variant.sourceId != 'douban-discovery')
          (reports[(issue, info.part)] ??= <String>{}).add(variant.sourceId);
      }
      final supported =
          reports.keys.where((key) => reports[key]!.length >= 2).toList()
            ..sort((a, b) {
              final issue = b.$1.compareTo(a.$1);
              return issue != 0
                  ? issue
                  : '上中下'.indexOf(b.$2).compareTo('上中下'.indexOf(a.$2));
            });
      if (supported.isNotEmpty) {
        final latest = supported.first;
        selected = selected.copyWith(remarks: '正片至第${latest.$1}期${latest.$2}');
      }
      if (cinemaVarietyEdition.hasMatch(selected.title)) {
        final regular = variants
            .where((t) => !cinemaVarietyEdition.hasMatch(t.title))
            .firstOrNull;
        if (regular != null)
          selected = CinemaTitle.fromJson({
            ...selected.toJson(),
            'title': regular.title,
          });
      }
      final labelled = variants
          .map((v) => cinemaSeasonName(_editionBase(v.title)))
          .nonNulls
          .firstOrNull;
      if (labelled != null &&
          (cinemaSeasonName(selected.title) == null ||
              cinemaVarietyEdition.hasMatch(selected.title))) {
        selected = CinemaTitle.fromJson({
          ...selected.toJson(),
          'title': '${labelled.work} 第${labelled.number}季',
        });
      }
    }
    final concrete = variants
        .where((t) => !cinemaIsSeasonProjection(t))
        .toList();
    // Old stored projections may still carry the box set's last-season IDs.
    final base = cinemaIsSeasonProjection(selected)
        ? CinemaTitle.fromJson({
            ...selected.toJson(),
            'doubanId': '',
            'imdbId': '',
            'rottenTomatoesId': '',
            'sourceDoubanScore': null,
            'year': '',
            'releaseDateText': '',
            'poster':
                concrete
                    .map((t) => t.poster)
                    .where((p) => p.isNotEmpty)
                    .firstOrNull ??
                selected.poster,
          })
        : selected;
    // Home binds verified discovery IDs before grouping. Grouping can still
    // borrow cover art, but a public suggestion cannot supply a source rating.
    final ratingSources =
        discoverySuggestions && base.sourceId != 'douban-discovery'
        ? concrete.where((item) => item.sourceId != 'douban-discovery')
        : concrete;
    Set<String> identities(String Function(CinemaTitle) read) => ratingSources
        .map(read)
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final douban = identities((title) => parseCinemaDoubanId(title.doubanId));
    final imdb = identities((title) => title.imdbId);
    final rotten = identities((title) => title.rottenTomatoesId);
    // A conflicting external ID means the purported variants need inspection.
    // Never transfer a different provider's identity through that conflict.
    if ([douban, imdb, rotten].any((ids) => ids.length > 1)) return base;
    String available(String own, String Function(CinemaTitle) select) =>
        own.isNotEmpty
        ? own
        : concrete.map(select).where((url) => url.isNotEmpty).firstOrNull ?? '';
    final landscape = available(base.landscapePoster, (t) => t.landscapePoster);
    final poster = available(base.poster, (t) => t.poster);
    final doubanId = douban.firstOrNull ?? '';
    double? score = base.sourceDoubanScore;
    if (score == null && doubanId.isNotEmpty) {
      final scores = ratingSources
          .where((title) => title.doubanId.trim() == doubanId)
          .map((title) => title.sourceDoubanScore)
          .whereType<double>()
          .where((value) => value.isFinite && value > 0 && value <= 10)
          .toSet();
      if (scores.length == 1) score = scores.single;
    }
    final imdbId = imdb.firstOrNull ?? '';
    final rottenId = rotten.firstOrNull ?? '';
    final season = cinemaTitleSeason(base);
    final aliases = season == null
        ? base.aliases
        : {
            ...cinemaTitleAliases(base.aliases),
            for (final title in concrete)
              if (title.key != base.key &&
                  (cinemaTitleSeason(title)?.number ?? season.number) ==
                      season.number) ...[
                title.title,
                ...cinemaTitleAliases(title.aliases),
              ],
          }.where((alias) => alias != base.title).take(8).join(' / ');
    final years = concrete
        .map((title) => title.year.trim())
        .where((year) => year.isNotEmpty)
        .toSet();
    final year = base.year.isEmpty && years.length == 1
        ? years.single
        : base.year;
    if (base.landscapePoster == landscape &&
        base.poster == poster &&
        base.year == year &&
        base.aliases == aliases &&
        base.doubanId == doubanId &&
        base.imdbId == imdbId &&
        base.rottenTomatoesId == rottenId &&
        base.sourceDoubanScore == score) {
      return base;
    }
    return base.copyWith(
      landscapePoster: landscape,
      poster: poster,
      year: year,
      aliases: aliases,
      doubanId: doubanId,
      imdbId: imdbId,
      rottenTomatoesId: rottenId,
      sourceDoubanScore: score,
    );
  }
}

/// A refreshed source detail may omit IDs that were already resolved for its
/// card. Preserve those IDs only when the same conservative grouping rules
/// confirm the work; keep all newly loaded source content and playback routes.
CinemaTitle inheritCinemaRatingMetadata(
  CinemaTitle detail,
  CinemaTitle anchor,
) {
  if (!_Group(_Candidate(detail)).accepts(_Candidate(anchor))) return detail;
  return CinemaTitleGroup(
    key: detail.key,
    variants: [detail, anchor],
    preferredSourceId: detail.sourceId,
  )._catalogTitle(primary: detail);
}

/// Conservatively groups only compatible works in first-appearance order.
/// Repeated source/id pairs keep their first occurrence. Preferred sources only
/// choose the representative; they never reorder groups or discard variants.
List<CinemaTitleGroup> groupCinemaTitles(
  Iterable<CinemaTitle> items, {
  String preferredSourceId = 'maccms-feifan',
  List<String> sourcePriority = const [],
  bool discoverySuggestions = false,
  // A history projection may group catalogue-backed public releases. Search,
  // storage and playback keep strict per-link identity.
  Set<String> linkedDirectKeys = const {},
}) {
  final groups = <_Group>[];
  final byName = <String, List<_Group>>{};
  final unique = <String, CinemaTitle>{};
  for (final raw in items) {
    final title = cinemaNormalizeMovieDubs(raw);
    final prior = unique[title.key];
    unique[title.key] = prior?.withKnownIdentity(title) ?? title;
  }
  final order = {
    for (final (index, title) in unique.values.indexed) title.key: index,
  };
  // Resolve ordinary editions and stronger identities first so incomplete
  // metadata or season projections cannot arbitrarily pick a conflicting work.
  final prioritized = unique.values.toList()
    ..sort((a, b) {
      final projection = (cinemaIsSeasonProjection(a) ? 1 : 0).compareTo(
        cinemaIsSeasonProjection(b) ? 1 : 0,
      );
      if (projection != 0) return projection;
      final identity = _identityStrength(b).compareTo(_identityStrength(a));
      if (identity != 0) return identity;
      final year = (_year(b.year, _kind(b.category)) != null ? 1 : 0).compareTo(
        _year(a.year, _kind(a.category)) != null ? 1 : 0,
      );
      if (year != 0) return year;
      // Resolve source editions before attaching an older public suggestion.
      final metadata = (a.sourceId == 'douban-discovery' ? 1 : 0).compareTo(
        b.sourceId == 'douban-discovery' ? 1 : 0,
      );
      return metadata != 0 ? metadata : order[a.key]!.compareTo(order[b.key]!);
    });
  final varietyNames = _varietySeasonNames(prioritized);
  for (final title in prioritized) {
    final customName = varietyNames[title.key];
    final candidate = customName == null && title.routes.isEmpty
        ? (_catalogueCandidates[title] ??= _Candidate(title))
        : _Candidate(title, customName);
    final lookup = {
      candidate.name,
      candidate.regionalName,
      ...candidate.aliases,
      ...candidate.seasonKeys,
      if (candidate.doubanId.isNotEmpty) 'douban:${candidate.doubanId}',
      if (candidate.imdbId.isNotEmpty) 'imdb:${candidate.imdbId}',
    };
    final possible = lookup
        .expand((key) => byName[key] ?? const <_Group>[])
        .toSet()
        .where(
          (group) => group.accepts(candidate, linkedDirectKeys: linkedDirectKeys),
        )
        .toList();
    final exactIdMatches = possible
        .where((group) => group.sharesExternalId(candidate))
        .toList();
    final compatible = exactIdMatches.isNotEmpty ? exactIdMatches : possible;
    final dateMatches = compatible
        .where((group) => group.sharesReleaseDay(candidate))
        .toList();
    final matches = dateMatches.isNotEmpty ? dateMatches : compatible;
    if (matches.length == 1) {
      matches.single.add(candidate);
      for (final key in lookup) {
        final bucket = byName.putIfAbsent(key, () => []);
        if (!bucket.contains(matches.single)) bucket.add(matches.single);
      }
    } else {
      // Ambiguous candidates stay separate rather than bridging two identities.
      final group = _Group(candidate);
      groups.add(group);
      for (final key in lookup) {
        byName.putIfAbsent(key, () => []).add(group);
      }
    }
  }
  final result = groups.map((group) {
    group.variants.sort((a, b) => order[a.key]!.compareTo(order[b.key]!));
    return CinemaTitleGroup(
      key: group.variants.first.key,
      variants: group.variants,
      preferredSourceId: preferredSourceId,
      sourcePriority: sourcePriority,
      discoverySuggestions: discoverySuggestions,
    );
  }).toList();
  return result..sort((a, b) => order[a.key]!.compareTo(order[b.key]!));
}

enum _Kind {
  movie,
  series,
  variety,
  anime,
  documentary,
  commentary,
  shortForm,
  unknown,
}

Set<String> _credits(String value) => value
    .split(RegExp(r'[,，、/|;；]|(?<=[\u3400-\u9fff])\s+(?=[\u3400-\u9fff])'))
    .map(
      (s) => cinemaIdentityTypography(
        s,
      ).toLowerCase().replaceAll(RegExp(r'[\s·・.]+'), ''),
    )
    .where(
      (s) =>
          s.length >= 2 &&
          !const {
            '未知',
            '暂无',
            '不详',
            '佚名',
            '待定',
            '未提供',
            'unknown',
            'null',
          }.contains(s),
    )
    .toSet();

final _featureLabel = RegExp(r'剧场版|劇場版|先行上映|先行剧场|先行劇場|总集篇|總集篇');
final _promoCategory = RegExp(
  r'预告|預告|花絮|宣传片|宣傳片|trailer',
  caseSensitive: false,
);
final _previewBadge = RegExp(r'抢先版|搶先版|先行版');
final _animationFilm = RegExp(r'动画(?:电影|片)|動畫(?:電影|片)|动漫电影|動漫電影');
final _numberedEpisode = RegExp(
  r'第\s*[0-9一二三四五六七八九十百]+\s*[集话話]|\bS\d+\s*E\d+\b|^\d{1,4}$',
  caseSensitive: false,
);
final _releaseDay = RegExp(r'(?:19|20)\d{2}-\d{2}-\d{2}');

bool _episodic(CinemaTitle title, int? season) =>
    season != null ||
    _numberedEpisode.hasMatch(title.remarks) ||
    title.routes.any(
      (route) =>
          route.episodes
              .where(
                (episode) => _numberedEpisode.hasMatch(episode.name.trim()),
              )
              .take(2)
              .length >
          1,
    );

bool _standaloneFeature(CinemaTitle title) =>
    _animationFilm.hasMatch(title.category) ||
    _featureLabel.hasMatch(title.title) ||
    _featureLabel.hasMatch(title.aliases);

_Kind _entryKind(CinemaTitle title) {
  final kind = _kind(title.category);
  if (_promoCategory.hasMatch(title.category)) return _Kind.commentary;
  if (title.sourceId == 'douban-discovery') {
    if (cinemaVarietyCategory(title.genres)) return _Kind.variety;
    if (kind == _Kind.series && _kind(title.genres) == _Kind.anime) {
      return _Kind.anime;
    }
  }
  if (kind == _Kind.anime &&
      _standaloneFeature(title) &&
      !_episodic(title, cinemaSeasonName(title.title)?.number)) {
    return _Kind.movie;
  }
  return kind;
}

String _editionBase(String name) =>
    name.replaceFirst(cinemaVarietyEdition, '').trim();

Map<String, String> _varietySeasonNames(Iterable<CinemaTitle> titles) {
  final numbered = <String, List<(CinemaTitle, String)>>{};
  final unresolved = <CinemaTitle>[];
  final names = <String, String>{};
  final shows = titles.where((t) => _entryKind(t) == _Kind.variety).toList();
  final evidence = <String, Map<String, CinemaSeasonName>>{};
  String key(String s) => cinemaGroupedWorkTitleKey(s, '');
  void record(String name, CinemaSeasonName season) {
    (evidence[key(name)] ??= {})['${key(season.work)}#${season.number}'] =
        season;
  }

  for (final t in shows) {
    final base = _editionBase(t.title),
        explicit = cinemaSeasonName(base),
        alias = cinemaVarietyAliasSeason(t);
    if (explicit != null)
      record('${explicit.work}${explicit.number}', explicit);
    if (alias != null && key(alias.work) != key(explicit?.work ?? base)) {
      record(explicit?.work ?? base, alias);
    }
  }
  for (final t in shows) {
    final base = _editionBase(t.title);
    final direct = cinemaSeasonName(base);
    final peers = evidence[key(direct?.work ?? base)]?.values
        .where((s) => direct == null || s.number == direct.number)
        .toList();
    final season =
        cinemaVarietyAliasSeason(t) ??
        (peers?.length == 1 ? peers!.single : null) ??
        direct;
    if (season == null) {
      unresolved.add(t);
      continue;
    }
    final label = '${season.work} 第${season.number}季';
    names[t.key] = label;
    (numbered[cinemaGroupedWorkTitleKey(season.work, '')] ??= []).add((
      t,
      label,
    ));
  }
  for (final t in unresolved) {
    final base = _editionBase(t.title),
        day = RegExp(r'(?:19|20)\d{6}').firstMatch(t.remarks)?.group(0);
    final matches = <String, String>{};
    for (final (peer, name)
        in numbered[cinemaGroupedWorkTitleKey(base, '')] ??
            const <(CinemaTitle, String)>[]) {
      if (t.doubanId.isNotEmpty &&
          peer.doubanId.isNotEmpty &&
          t.doubanId != peer.doubanId) {
        continue;
      }
      if (t.year.isNotEmpty && peer.year.isNotEmpty && t.year != peer.year) {
        continue;
      }
      if ((t.year.isNotEmpty && t.year == peer.year) ||
          (day != null &&
              peer.remarks.contains(day) &&
              _credits(t.actors).intersection(_credits(peer.actors)).length >=
                  2)) {
        matches[cinemaGroupedWorkTitleKey(name, '')] = name;
      }
    }
    if (matches.length == 1) {
      names[t.key] = matches.values.single;
    } else if (t.year.isNotEmpty) {
      names[t.key] = base;
    }
  }
  return names;
}

int _identityStrength(CinemaTitle title) =>
    (parseCinemaDoubanId(title.doubanId).isNotEmpty ? 4 : 0) +
    (title.imdbId.trim().isNotEmpty ? 2 : 0) +
    (title.rottenTomatoesId.trim().isNotEmpty ? 1 : 0);

// Reuse computed keys between progressive pages. A route-bearing detail or
// contextual season projection must be classified with its current evidence.
final _catalogueCandidates = Expando<_Candidate>();

class _Candidate {
  _Candidate(this.title, [String? identityName])
    : workTitle =
          identityName ??
          cinemaProviderWorkTitle(title.title, title.year, title.category),
      doubanId = cinemaIsSeasonProjection(title)
          ? ''
          : parseCinemaDoubanId(title.doubanId),
      imdbId = cinemaIsSeasonProjection(title) ? '' : title.imdbId.trim(),
      rottenId = cinemaIsSeasonProjection(title)
          ? ''
          : title.rottenTomatoesId.trim(),
      kind = _entryKind(title),
      year = cinemaIsSeasonProjection(title)
          ? null
          : _year(title.year, _kind(title.category)) ??
                (_kind(title.category) == _Kind.anime &&
                        cinemaIsEdgerunnersTitle(title.title, title.year)
                    ? 2022
                    : null);

  final CinemaTitle title;
  final String workTitle;
  late final season =
      (cinemaSeasonName(workTitle) ?? cinemaTitleSeason(title))?.number;
  late final seasonKeys = cinemaTitleSeasonKeys(
    title,
    includeUnnumberedAliases: false,
  );
  late final unlabelledSeasonKeys = season == null
      ? cinemaUnlabelledSeasonKeys(title)
      : const <String>{};
  late final chapterNames = {
    for (final name in [workTitle, ...cinemaTitleAliases(title.aliases)])
      if (cinemaNamedSeasonFamily(name) != null)
        cinemaGroupedWorkTitleKey(
          cinemaSeasonName(name)?.work ?? name,
          title.year,
        ),
  };
  late final name = cinemaGroupedWorkTitleKey(workTitle, title.year);
  late final aliases = cinemaTitleAliases(title.aliases)
      .map((alias) => cinemaGroupedWorkTitleKey(alias, title.year))
      .where((key) => key.isNotEmpty)
      .toSet();
  late final episodic =
      (kind == _Kind.anime || kind == _Kind.series) && _episodic(title, season);
  late final feature = !episodic && _standaloneFeature(title);
  late final releaseDay = cinemaIsSeasonProjection(title)
      ? ''
      : _releaseDay.firstMatch(title.releaseDateText)?[0] ?? '';
  final String doubanId, imdbId, rottenId;
  final _Kind kind;
  final int? year;
  late final regionalName = kind == _Kind.movie && doubanId.isNotEmpty
      ? cinemaGroupedWorkTitleKey(
          cinemaRegionalTitle(title.title, title.year),
          title.year,
        )
      : name;
}

final _broadcastDay = RegExp(
  r'(?<!\d)(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])(?!\d)',
);

Set<String> _broadcastDays(CinemaTitle title, int year) {
  final days = <String>{};
  for (final route in title.routes) {
    for (final episode in route.episodes) {
      final day = _broadcastDay.stringMatch(
        CinemaShowEpisode.searchText(episode.name),
      );
      if (day != null && day.startsWith('$year')) days.add(day);
      if (days.length >= 90) return days;
    }
  }
  return days;
}

class _Group {
  _Group(_Candidate candidate)
    : season = candidate.season,
      name = candidate.name,
      doubanId = candidate.doubanId,
      imdbId = candidate.imdbId,
      rottenId = candidate.rottenId,
      kind = candidate.kind,
      year = candidate.year,
      hasEpisodic = candidate.episodic,
      hasFeature = candidate.feature,
      names = {candidate.name},
      aliases = {...candidate.aliases},
      seasonKeys = {...candidate.seasonKeys},
      unlabelledSeasonKeys = {...candidate.unlabelledSeasonKeys},
      chapterNames = {...candidate.chapterNames},
      releaseDays = {if (candidate.releaseDay.isNotEmpty) candidate.releaseDay},
      variants = [candidate.title];

  int? season;
  final String name;
  String doubanId, imdbId, rottenId;
  _Kind kind;
  int? year;
  bool hasEpisodic, hasFeature;
  final Set<String> names, aliases, releaseDays;
  final Set<String> seasonKeys, unlabelledSeasonKeys, chapterNames;
  final List<CinemaTitle> variants;

  bool sharesReleaseDay(_Candidate candidate) =>
      releaseDays.contains(candidate.releaseDay);

  bool sharesExternalId(_Candidate candidate) =>
      (doubanId.isNotEmpty && doubanId == candidate.doubanId) ||
      (imdbId.isNotEmpty && imdbId == candidate.imdbId) ||
      (rottenId.isNotEmpty && rottenId == candidate.rottenId);

  bool accepts(_Candidate candidate, {Set<String> linkedDirectKeys = const {}}) {
    if ((candidate.title.isDirectMedia &&
            !linkedDirectKeys.contains(candidate.title.key)) ||
        (variants.first.isDirectMedia &&
            !linkedDirectKeys.contains(variants.first.key))) {
      return candidate.title.key == variants.first.key;
    }

    bool conflicts(String first, String second) =>
        first.isNotEmpty && second.isNotEmpty && first != second;
    if (conflicts(doubanId, candidate.doubanId) ||
        conflicts(imdbId, candidate.imdbId) ||
        conflicts(rottenId, candidate.rottenId)) {
      return false;
    }
    const standaloneCategories = {_Kind.commentary, _Kind.shortForm};
    if (kind != candidate.kind &&
        (standaloneCategories.contains(kind) ||
            standaloneCategories.contains(candidate.kind))) {
      return false;
    }
    if ((season != null &&
            candidate.season != null &&
            season != candidate.season) ||
        (hasEpisodic && candidate.feature) ||
        (hasFeature && candidate.episodic)) {
      return false;
    }
    final exactName =
        candidate.name.isNotEmpty && names.contains(candidate.name);
    final sameSubject = doubanId.isNotEmpty && doubanId == candidate.doubanId;
    if (hasEpisodic &&
        !candidate.episodic &&
        _previewBadge.hasMatch(candidate.title.remarks) &&
        !sameSubject &&
        !sharesReleaseDay(candidate)) {
      return false;
    }
    final sharedAlias = aliases.intersection(candidate.aliases);
    final matchingNames =
        exactName ||
        aliases.contains(candidate.name) ||
        names.any(candidate.aliases.contains);
    if (kind == _Kind.movie &&
        candidate.kind == _Kind.movie &&
        season == null &&
        candidate.season == null &&
        sharesExternalId(candidate) &&
        (imdbId.isNotEmpty &&
                imdbId == candidate.imdbId &&
                year != null &&
                year == candidate.year ||
            sameSubject && imdbId.isNotEmpty && imdbId == candidate.imdbId ||
            (matchingNames || sharedAlias.isNotEmpty) &&
                variants.any(
                  (v) => _credits(
                    v.director,
                  ).intersection(_credits(candidate.title.director)).isNotEmpty,
                ))) {
      return true;
    }
    if (year != null && candidate.year != null && year != candidate.year) {
      if (kind == _Kind.variety &&
          candidate.kind == kind &&
          (season != null || name.endsWith('季')) &&
          season == candidate.season &&
          exactName &&
          (year! - candidate.year!).abs() == 1) {
        if (doubanId.isNotEmpty && doubanId == candidate.doubanId) return true;
        return variants.any(
          (v) =>
              _credits(
                v.actors,
              ).intersection(_credits(candidate.title.actors)).length >=
              2,
        );
      }
      if (kind != _Kind.movie ||
          candidate.kind != _Kind.movie ||
          (year! - candidate.year!).abs() != 1) {
        return false;
      }
      // Regional release dates may straddle a year. Require the same subject
      // and name, or a member already verified with this exact name and year.
      return variants.any((v) {
        final known = _Candidate(v);
        if (known.year != null &&
            (known.year! - candidate.year!).abs() == 1 &&
            known.regionalName == candidate.regionalName &&
            known.regionalName.isNotEmpty &&
            _credits(
              v.director,
            ).intersection(_credits(candidate.title.director)).isNotEmpty &&
            (known.doubanId.isNotEmpty &&
                    known.doubanId == candidate.doubanId ||
                _credits(
                      v.actors,
                    ).intersection(_credits(candidate.title.actors)).length >=
                    2)) {
          return true;
        }
        return known.name == candidate.name && known.year == candidate.year ||
            known.doubanId.isNotEmpty &&
                known.doubanId == candidate.doubanId &&
                known.regionalName == candidate.regionalName &&
                (known.regionalName != known.name ||
                    candidate.regionalName != candidate.name ||
                    known.title.releaseDateText.contains(
                      '${candidate.year}-',
                    ) ||
                    candidate.title.releaseDateText.contains('${known.year}-'));
      });
    }
    final sameSeason = season == candidate.season;
    if (kind == _Kind.variety && candidate.kind == kind && !sameSeason) {
      return false;
    }
    final exactSeason = candidate.season != null && sameSeason && exactName;
    final sameYear = year != null && year == candidate.year;
    final regularTv = {_Kind.series, _Kind.anime};
    final sameSeasonKey =
        candidate.season != null &&
        sameSeason &&
        candidate.seasonKeys.any(seasonKeys.contains);
    final exactChapter = chapterNames.any(candidate.chapterNames.contains);
    // A numbered and a themed title may share a season when the same
    // season-specific subject comes with corroborating aliases. Broad family
    // aliases alone may be attached to several seasons.
    final scopedAlias = sharedAlias.any((alias) {
      final ordinal = cinemaSeasonName(alias)?.number;
      return ordinal != null &&
          (season == null || ordinal == season) &&
          (candidate.season == null || ordinal == candidate.season);
    });
    final matchedSeasonSubject =
        sameSubject &&
        (sameYear || sharesReleaseDay(candidate)) &&
        (sameSeasonKey ||
            (season != null || candidate.season != null) && exactChapter ||
            scopedAlias ||
            sharesReleaseDay(candidate) &&
                (matchingNames || sharedAlias.isNotEmpty));
    final corroboratedAlias =
        sharesReleaseDay(candidate) &&
        (season == null &&
                candidate.seasonKeys.any(unlabelledSeasonKeys.contains) ||
            candidate.season == null &&
                candidate.unlabelledSeasonKeys.any(seasonKeys.contains));
    final matchedTranslatedSeason =
        (sameSeasonKey || corroboratedAlias) &&
        regularTv.contains(kind) &&
        regularTv.contains(candidate.kind) &&
        (sameYear ||
            sharesReleaseDay(candidate) ||
            sharesExternalId(candidate) ||
            exactChapter &&
                (cinemaIsSeasonProjection(candidate.title) ||
                    variants.any(cinemaIsSeasonProjection)));
    if (kind != _Kind.unknown &&
        candidate.kind != _Kind.unknown &&
        kind != candidate.kind) {
      // A standalone documentary is a movie on a Douban chart and a
      // documentary in native catalogues. Do not collapse the categories
      // globally: reviews, documentary series and unrelated adaptations
      // sometimes borrow the film's subject identifier.
      if ({
        kind,
        candidate.kind,
      }.containsAll({_Kind.movie, _Kind.documentary})) {
        if (!sameYear ||
            !sameSubject ||
            !exactName ||
            season != null ||
            candidate.season != null) {
          return false;
        }
        final chart = kind == _Kind.movie ? variants.first : candidate.title;
        final docs = kind == _Kind.documentary ? variants : [candidate.title];
        return chart.sourceId == 'douban-discovery' &&
            (chart.genres.isEmpty ||
                _kind(chart.genres) == _Kind.documentary) &&
            docs.every(
              (doc) =>
                  !RegExp(r'剧|劇|系列').hasMatch(doc.category) &&
                  !_episodic(doc, null),
            );
      }
      if ({kind, candidate.kind}.containsAll({_Kind.variety, _Kind.series}) &&
          sameSeason &&
          exactName &&
          sameSubject &&
          (candidate.title.sourceId == 'douban-discovery' ||
              variants.first.sourceId == 'douban-discovery')) {
        return true;
      }
      if (regularTv.contains(kind) && regularTv.contains(candidate.kind)) {
        // Providers and public metadata classify the same animated series
        // differently. Normalized titles with the identical subject are safe.
        final publicMetadata =
            candidate.title.sourceId == 'douban-discovery' ||
            variants.any((v) => v.sourceId == 'douban-discovery');
        return sameSubject &&
                exactName &&
                (publicMetadata ||
                    hasEpisodic &&
                        candidate.episodic &&
                        sharesReleaseDay(candidate)) ||
            matchedSeasonSubject ||
            matchedTranslatedSeason ||
            exactSeason &&
                (sameSubject ||
                    variants.any((v) => _kind(v.category) == candidate.kind));
      }
      final groupMetadata = variants.every(
        (v) => v.sourceId == 'douban-discovery',
      );
      final candidateMetadata = candidate.title.sourceId == 'douban-discovery';
      // Suggestions can report "movie" for TV. Only an identical subject with
      // episodic playback (or an exact numbered season) repairs that claim.
      if (sameSubject &&
          exactName &&
          (sameYear || sharesReleaseDay(candidate)) &&
          ((kind == _Kind.movie &&
                  groupMetadata &&
                  regularTv.contains(candidate.kind) &&
                  (candidate.episodic || exactSeason)) ||
              (candidate.kind == _Kind.movie &&
                  candidateMetadata &&
                  regularTv.contains(kind) &&
                  (hasEpisodic || exactSeason)))) {
        return true;
      }
      // A one-part theatrical release can be filed under either animation or
      // movies. It must share a subject, or a release day and name with a
      // corroborated theatrical candidate. The episodic guard above still wins.
      return {kind, candidate.kind}.containsAll({_Kind.movie, _Kind.anime}) &&
          exactName &&
          (hasFeature || candidate.feature) &&
          (sameSubject || sameYear && sharesReleaseDay(candidate));
    }
    if (!exactName) {
      return matchedSeasonSubject ||
          matchedTranslatedSeason ||
          (sameSeason &&
              kind == candidate.kind &&
              kind != _Kind.unknown &&
              sameYear &&
              matchingNames);
    }
    if (sharesExternalId(candidate)) return true;
    // For an undated programme compare broadcast evidence across providers.
    // Date deduplication keeps two halves or two routes from voting twice.
    final broadcastYear = year ?? candidate.year;
    if (kind == _Kind.variety &&
        candidate.kind == kind &&
        sameSeason &&
        broadcastYear != null &&
        !sameYear &&
        !exactSeason) {
      final days = _broadcastDays(candidate.title, broadcastYear);
      return variants.any(
        (prior) =>
            _credits(
                  prior.actors,
                ).intersection(_credits(candidate.title.actors)).length >=
                3 ||
            days.length >= 2 &&
                _broadcastDays(
                      prior,
                      broadcastYear,
                    ).intersection(days).length >=
                    2,
      );
    }
    if (exactSeason &&
        (kind == _Kind.series ||
            kind == _Kind.anime ||
            kind == _Kind.variety) &&
        candidate.kind == kind) {
      return true;
    }
    if (exactSeason &&
        (kind == _Kind.unknown || candidate.kind == _Kind.unknown) &&
        variants.any((v) => v.sourceId == candidate.title.sourceId)) {
      return true;
    }
    return year != null &&
        year == candidate.year &&
        kind != _Kind.unknown &&
        kind == candidate.kind;
  }

  void add(_Candidate candidate) {
    final metadataOnly = variants.every(
      (v) => v.sourceId == 'douban-discovery',
    );
    variants.add(candidate.title);
    names.add(candidate.name);
    aliases.addAll(candidate.aliases);
    seasonKeys.addAll(candidate.seasonKeys);
    unlabelledSeasonKeys.addAll(candidate.unlabelledSeasonKeys);
    chapterNames.addAll(candidate.chapterNames);
    if (candidate.releaseDay.isNotEmpty) releaseDays.add(candidate.releaseDay);
    hasEpisodic = hasEpisodic || candidate.episodic;
    hasFeature = hasFeature || candidate.feature;
    if (doubanId.isEmpty) doubanId = candidate.doubanId;
    if (imdbId.isEmpty) imdbId = candidate.imdbId;
    if (rottenId.isEmpty) rottenId = candidate.rottenId;
    year ??= candidate.year;
    season ??= candidate.season;
    if (kind == _Kind.unknown ||
        (metadataOnly && candidate.title.sourceId != 'douban-discovery') ||
        (candidate.feature && candidate.kind == _Kind.movie)) {
      kind = candidate.kind;
    }
  }
}

_Kind _kind(String value) {
  final name = value
      .trim()
      .replaceAll('劇', '剧')
      .replaceAll('國', '国')
      .replaceAll('歐', '欧')
      .replaceAll('電', '电');
  if (RegExp('解说|解說|影评|影評|说电影|說电影').hasMatch(name)) return _Kind.commentary;
  if (cinemaVarietyCategory(name)) return _Kind.variety;
  if (RegExp('纪录|记录片|紀錄|記錄片').hasMatch(name)) return _Kind.documentary;
  if (RegExp('动漫|动画|動漫|動畫').hasMatch(name)) return _Kind.anime;
  if (const {
    '现代都市',
    '現代都市',
    '年代穿越',
    '反转爽剧',
    '反轉爽劇',
    '古装仙侠',
    '古裝仙俠',
    '女频恋爱',
    '女頻戀愛',
    '脑洞悬疑',
    '腦洞懸疑',
  }.contains(name)) {
    return _Kind.shortForm;
  }
  if (name.contains('短剧')) return _Kind.shortForm;
  if (RegExp(
    '电视剧|连续剧|剧集|国产剧|大陆剧|内地剧|欧美剧|美国剧|英国剧|美剧|日剧|韩剧|日本剧|韩国剧|香港剧|港澳剧|台湾剧|海外剧|泰国剧|泰剧|Netflix自制剧',
    caseSensitive: false,
  ).hasMatch(name)) {
    return _Kind.series;
  }
  if (RegExp(
    '电影|动作片|喜剧片|爱情片|科幻片|恐怖片|剧情片|战争片|悬疑片|犯罪片|奇幻片|冒险片|惊悚片',
  ).hasMatch(name)) {
    return _Kind.movie;
  }
  return _Kind.unknown;
}

int? _year(String text, _Kind kind) {
  final value = cinemaIdentityTypography(cinemaCatalogYear(text)).trim();
  if (RegExp(r'^[1-9][0-9]{3}$').hasMatch(value)) return int.parse(value);
  if (kind != _Kind.series &&
      kind != _Kind.anime &&
      kind != _Kind.variety &&
      kind != _Kind.shortForm) {
    return null;
  }
  final range = RegExp(
    r'^([1-9][0-9]{3})\s*[-–—]\s*([1-9][0-9]{3})?$',
  ).firstMatch(value);
  if (range == null) return null;
  final first = int.parse(range[1]!);
  final last = int.tryParse(range[2] ?? '');
  return last == null || last >= first ? first : null;
}

/// User source order comes first; editions within that source use quality labels.
List<CinemaTitle> orderCinemaVariants(
  Iterable<CinemaTitle> values,
  Iterable<String> ids,
) {
  final priority = <String, int>{};
  for (final id in ids) {
    priority.putIfAbsent(id, () => priority.length);
  }
  final entries = values.toList().indexed.toList()
    ..sort((a, b) {
      final source = (priority[a.$2.sourceId] ?? priority.length).compareTo(
        priority[b.$2.sourceId] ?? priority.length,
      );
      if (source != 0) return source;
      final quality = cinemaVariantQuality(
        b.$2,
      ).compareTo(cinemaVariantQuality(a.$2));
      return quality == 0 ? a.$1.compareTo(b.$1) : quality;
    });
  return entries.map((e) => e.$2).toList();
}

int cinemaVariantQuality(CinemaTitle title) =>
    title.sourceId == 'douban-discovery'
    ? -100
    : cinemaVersionQuality('${title.title} ${title.remarks} ${title.category}');
