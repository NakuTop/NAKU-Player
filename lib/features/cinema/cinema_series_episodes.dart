import 'cinema_catalog_categories.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_original_match.dart' show originalEpisode, originalNumber;
import 'cinema_seasons.dart'
    show cinemaIsSeasonProjection, cinemaNamedSeasonFamily, cinemaTitleSeason;

typedef CinemaEpisodeWindow = ({int season, int first, int last});

// Verified subject metadata, independent of provider episode totals. Keep the
// absolute publisher numbering separate from a season-local playback index.
// https://bleach-anime.com/story/3rd/?id=28
const _theConflict = (season: 3, first: 27, last: 40);
const _verifiedRanges = {'36189164': _theConflict};

CinemaEpisodeWindow? _verifiedRange(CinemaTitle title) {
  final id = parseCinemaDoubanId(title.doubanId);
  if (id.isNotEmpty) return _verifiedRanges[id];
  // Older saved entries may have only the dated source title before metadata
  // was joined. An exact normalized alias can recover the same subject.
  if (title.year != '2024') return null;
  return const {
        '死神千年血战篇相克谭',
        '死神千年血战篇相剋譚',
        '死神千年血战篇相剋谭',
        '死神千年血战篇第三季',
        '死神千年血战篇第3季',
        'bleachthousandyearbloodwarpart3theconflict',
      }.contains(
        cinemaMediaTitleKey(
          cinemaProviderWorkTitle(title.title, title.year, title.category),
        ),
      )
      ? _theConflict
      : null;
}

typedef _Label = ({int? season, int? episode, int? local, int? absolute});
final _absoluteNumber = RegExp(
  r'(?:总第\s*|總第\s*|(?:overall|absolute)\s*(?:ep(?:isode)?\s*|#\s*)?)([0-9一二两兩三四五六七八九十百]+)(?:\s*[集话話])?',
  caseSensitive: false,
);

_Label _label(CinemaEpisode episode) {
  final label = cinemaIdentityTypography(episode.name);
  final absolutes = _absoluteNumber.allMatches(label).toList();
  final absolute = absolutes.length == 1
      ? originalNumber(absolutes.single[1])
      : null;
  final scoped = originalEpisode(label.replaceAll(_absoluteNumber, ' '));
  final local = episode.seasonEpisode ?? scoped.episode;
  return (
    season: scoped.season,
    episode: local ?? absolute,
    local: local,
    absolute:
        absolute ?? (episode.seasonEpisode != null ? scoped.episode : null),
  );
}

bool _usesSeriesEpisodes(CinemaTitle title) =>
    !cinemaVarietyCategory(title.category) &&
    !RegExp(
      r'电影|電影|^(?:动作|喜剧|科幻|爱情|恐怖|剧情)片$|\b(?:movie|film)\b',
      caseSensitive: false,
    ).hasMatch(title.category);

/// Only a season in the actual title, metadata, or one unambiguous alias of
/// the named arc establishes scope. The parent series remains a series pack.
int? cinemaPlaybackSeason(CinemaTitle title) {
  final primary = cinemaProviderWorkTitle(
    title.title,
    title.year,
    title.category,
  );
  final own =
      cinemaSeasonName(primary)?.number ??
      title.originalReference?.season ??
      _verifiedRange(title)?.season;
  if (own != null) return own;
  if (cinemaNamedSeasonFamily(primary) != null) {
    final scoped = cinemaTitleSeason(title);
    if (scoped != null) return scoped.number;
  }
  if (!_usesSeriesEpisodes(title)) return null;
  final tagged = <int, Set<int>>{};
  for (final route in title.routes) {
    for (final episode in route.episodes) {
      final label = _label(episode);
      if (label.episode == null) continue;
      if (label.season == null) return null;
      (tagged[label.season!] ??= {}).add(label.episode!);
    }
  }
  return tagged.length == 1 && tagged.values.single.length >= 2
      ? tagged.keys.single
      : null;
}

({int? season, int? episode}) cinemaPlaybackEpisodeCoordinate(
  CinemaTitle title,
  CinemaEpisode episode,
) {
  final label = _label(episode);
  return (
    season: label.season ?? cinemaPlaybackSeason(title),
    episode: label.episode,
  );
}

typedef _EpisodeManifest = ({
  String origin,
  bool projected,
  List<({CinemaEpisode episode, _Label label})> entries,
});

Iterable<_EpisodeManifest> _manifests(
  Iterable<({CinemaTitle title, String origin})> sources,
  int season,
) sync* {
  for (final source in sources) {
    if (!_usesSeriesEpisodes(source.title) ||
        cinemaPlaybackSeason(source.title) != season) {
      continue;
    }
    for (final route in source.title.routes) {
      yield (
        origin: source.origin,
        projected: cinemaIsSeasonProjection(source.title),
        entries: [
          for (final episode in route.episodes)
            if (_label(episode) case final label
                when label.episode != null &&
                    (label.season == null || label.season == season))
              (episode: episode, label: label),
        ],
      );
    }
  }
}

({int first, int last})? _contiguous(Iterable<int> numbers) {
  final sorted = numbers.toSet().toList()..sort();
  if (sorted.length < 2 ||
      sorted.first < 1 ||
      sorted.last > 9999 ||
      sorted.last - sorted.first + 1 != sorted.length) {
    return null;
  }
  return (first: sorted.first, last: sorted.last);
}

/// Derive a complete season window from corroborated numbered manifests. The
/// caller supplies only sources already matched to the selected work and
/// season. Exact media URLs can bridge local and cumulative labels; otherwise
/// two independent catalogue origins must agree on a declared absolute range
/// and directly corroborate the local ordinal coverage.
CinemaEpisodeWindow? cinemaEpisodeWindow(
  CinemaTitle anchor,
  Iterable<({CinemaTitle title, String origin})> sources,
) {
  final verified = _verifiedRange(anchor);
  if (verified != null) return verified;
  if (!_usesSeriesEpisodes(anchor)) return null;
  final season = cinemaPlaybackSeason(anchor);
  if (season == null || season < 2) return null;
  final manifests = _manifests(sources, season).toList();
  final localByUrl = <String, Set<int>>{};
  final declared = <(int, int), Set<String>>{};
  final localCounts = <int, Set<String>>{};
  final offsets = <int, Set<int>>{};
  for (final route in manifests) {
    final local = route.entries.where(
      (row) =>
          row.label.local != null &&
          (route.projected ||
              row.episode.seasonEpisode != null ||
              row.label.season == season),
    );
    for (final row in local) {
      final episode = row.label.episode!;
      if (row.episode.url.isNotEmpty) {
        (localByUrl[row.episode.url] ??= {}).add(episode);
      }
      if (row.label.absolute case final absolute? when absolute > episode) {
        (offsets[absolute - episode] ??= {}).add(episode);
      }
    }
    final localRun = _contiguous(local.map((row) => row.label.episode!));
    if (localRun?.first == 1 && route.origin.isNotEmpty) {
      (localCounts[localRun!.last] ??= {}).add(route.origin);
    }
    if (route.entries.isNotEmpty &&
        route.entries.every((row) => row.label.absolute != null) &&
        route.origin.isNotEmpty) {
      final range = _contiguous(
        route.entries.map((row) => row.label.absolute!),
      );
      if (range != null && range.first > 1) {
        (declared[(range.first, range.last)] ??= {}).add(route.origin);
      }
    }
  }
  // One media URL must have one season-local coordinate. Identical mirrors
  // can prove the mapping but do not count as separate catalogue votes.
  for (final route in manifests) {
    for (final row in route.entries) {
      if (row.label.season != null || row.label.absolute != null) continue;
      final local = localByUrl[row.episode.url]?.singleOrNull;
      final total = row.label.episode!;
      if (local != null && total > local) {
        (offsets[total - local] ??= {}).add(local);
      }
    }
  }
  final ranges = <CinemaEpisodeWindow>{};
  if (offsets.keys.singleOrNull case final offset?) {
    // Only extrapolate to episode one when both endpoints of the complete
    // local run are linked to the same offset. A partial mirror is insufficient.
    final run = offsets[offset]!;
    final bound = localCounts.keys
        .where(run.contains)
        .fold(0, (a, b) => a > b ? a : b);
    if (run.contains(1) && bound > 1) {
      ranges.add((season: season, first: offset + 1, last: offset + bound));
    }
  }
  for (final entry in declared.entries) {
    final (first, last) = entry.key;
    final local = localCounts[last - first + 1];
    if (entry.value.length >= 2 &&
        local != null &&
        local.difference(entry.value).isNotEmpty &&
        offsets.keys.every((offset) => offset == first - 1)) {
      ranges.add((season: season, first: first, last: last));
    }
  }
  return ranges.singleOrNull;
}

String cinemaEpisodeLookupLabel(CinemaEpisode episode, {CinemaTitle? title}) {
  final label = episode.seasonEpisode == null
      ? episode.name
      : '第${episode.seasonEpisode}集';
  if (title == null) return label;
  final raw = originalEpisode(label), season = cinemaPlaybackSeason(title);
  return raw.episode == null || raw.season != null || season == null
      ? label
      : '第$season季 $label';
}

/// Project a season's routes once before indexes are handed to the player.
/// Keep titles without a season, film editions, provider URLs and display
/// labels intact. Unproved cumulative ranges are never shifted by list length.
CinemaTitle cinemaScopedPlaybackTitle(
  CinemaTitle title, {
  CinemaEpisodeWindow? window,
}) {
  if (title.routes.isEmpty || !_usesSeriesEpisodes(title)) {
    return title;
  }
  final season = cinemaPlaybackSeason(title);
  if (season == null) return title;
  final verified = _verifiedRange(title);
  final range = verified ?? (window?.season == season ? window : null);
  final count = range == null ? null : range.last - range.first + 1;
  final routes = <CinemaRoute>[];
  var changed = false;
  for (final route in title.routes) {
    final labels = route.episodes.map(_label).toList();
    final eligible = labels
        .where((label) => label.season == null || label.season == season)
        .map((label) => label.absolute ?? label.episode)
        .nonNulls
        .toSet();
    final absolute =
        range != null &&
        route.episodes.every((e) => e.seasonEpisode == null) &&
        eligible.any(
          (number) => number >= range.first && number <= range.last,
        ) &&
        (labels.any((label) => label.absolute != null) ||
            (eligible.every((number) => number >= range.first) &&
                eligible.any((number) => number > count!)) ||
            (eligible.contains(range.last) &&
                eligible.contains(range.first) &&
                eligible.contains(range.first + 1) &&
                (count == 2 || eligible.contains(range.first + 2))));
    final episodes = <CinemaEpisode>[];
    for (final (index, episode) in route.episodes.indexed) {
      final label = labels[index];
      if (label.season != null && label.season != season) continue;
      final number = absolute ? label.absolute ?? label.episode : label.episode;
      if (range != null &&
          count != null &&
          number != null &&
          (absolute || episode.seasonEpisode != null || verified != null)) {
        final local =
            episode.seasonEpisode ??
            (absolute ? number - range.first + 1 : number);
        if (local < 1 || local > count) continue;
        if (absolute) {
          episodes.add(
            CinemaEpisode(
              name: episode.name,
              url: episode.url,
              seasonEpisode: local,
            ),
          );
          continue;
        }
      }
      episodes.add(episode);
    }
    if (episodes.length == route.episodes.length &&
        episodes.indexed.every(
          (row) => identical(row.$2, route.episodes[row.$1]),
        )) {
      routes.add(route);
    } else {
      changed = true;
      if (episodes.isNotEmpty) {
        routes.add(CinemaRoute(name: route.name, episodes: episodes));
      }
    }
  }
  return changed ? title.copyWith(routes: routes) : title;
}
