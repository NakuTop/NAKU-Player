import 'cinema_catalog_categories.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_original_match.dart' show originalEpisode;

class _EpisodeRange {
  const _EpisodeRange(this.season, this.first, this.last);
  final int season, first, last;
  int get count => last - first + 1;
}

// Verified subject metadata, independent of provider episode totals. Keep the
// absolute publisher numbering separate from a season-local playback index.
// https://bleach-anime.com/story/3rd/?id=28
const _theConflict = _EpisodeRange(3, 27, 40);
const _verifiedRanges = {'36189164': _theConflict};

_EpisodeRange? _verifiedRange(CinemaTitle title) {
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

/// Only a season in the actual title, metadata, or one unambiguous alias of
/// the named arc establishes scope. The parent series remains a series pack.
int? cinemaPlaybackSeason(CinemaTitle title) {
  final own =
      cinemaSeasonName(
        cinemaProviderWorkTitle(title.title, title.year, title.category),
      )?.number ??
      title.originalReference?.season ??
      _verifiedRange(title)?.season;
  if (own != null) return own;
  final name = cinemaWorkTitleKey(
    cinemaProviderWorkTitle(title.title, title.year, title.category),
    title.year,
  );
  final numbers = <int>{};
  for (final alias in cinemaTitleAliases(title.aliases)) {
    final season = cinemaSeasonName(alias);
    if (season == null) continue;
    final parent = cinemaWorkTitleKey(season.work, title.year);
    if (parent.isNotEmpty &&
        name.length > parent.length &&
        name.startsWith(parent)) {
      numbers.add(season.number);
    }
  }
  return numbers.singleOrNull;
}

({int? season, int? episode}) cinemaPlaybackEpisodeCoordinate(
  CinemaTitle title,
  CinemaEpisode episode,
) {
  final label = originalEpisode(episode.name);
  return (
    season: label.season ?? cinemaPlaybackSeason(title),
    episode: episode.seasonEpisode ?? label.episode,
  );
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
CinemaTitle cinemaScopedPlaybackTitle(CinemaTitle title) {
  if (title.routes.isEmpty ||
      cinemaVarietyCategory(title.category) ||
      RegExp(r'电影|電影|^(?:动作|喜剧|科幻|爱情|恐怖|剧情)片$').hasMatch(title.category)) {
    return title;
  }
  final season = cinemaPlaybackSeason(title);
  if (season == null) return title;
  final range = _verifiedRange(title);
  final routes = <CinemaRoute>[];
  var changed = false;
  for (final route in title.routes) {
    final labels = route.episodes.map((e) => originalEpisode(e.name)).toList();
    final eligible = labels
        .where((label) => label.season == null || label.season == season)
        .map((label) => label.episode)
        .nonNulls
        .toSet();
    final absolute =
        range != null &&
        route.episodes.every((e) => e.seasonEpisode == null) &&
        eligible.any(
          (number) => number >= range.first && number <= range.last,
        ) &&
        (eligible.every((number) => number >= range.first) ||
            [
              range.first,
              range.first + 1,
              range.first + 2,
            ].every(eligible.contains));
    final episodes = <CinemaEpisode>[];
    for (final (index, episode) in route.episodes.indexed) {
      final label = labels[index];
      if (label.season != null && label.season != season) continue;
      final number = label.episode;
      if (range != null && number != null) {
        final local =
            episode.seasonEpisode ??
            (absolute ? number - range.first + 1 : number);
        if (local < 1 || local > range.count) continue;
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
