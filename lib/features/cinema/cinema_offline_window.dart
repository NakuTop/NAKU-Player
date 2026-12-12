import 'dart:math' as math;
import 'cinema_catalog_categories.dart';
import 'cinema_models.dart';
import 'cinema_movie_versions.dart';
import 'cinema_original_match.dart' show originalEpisode;
import 'cinema_playback_candidates.dart';
import 'cinema_show_picker.dart';
import 'cinema_variety_episode.dart';

typedef CinemaOfflineWindow = ({
  List<int> indexes,
  CinemaShowSection? section,
  int minutes,
  int already,
});

final _supplement = RegExp(
  r'预告|預告|花絮|特辑|特輯|幕后|幕後|解说|解說|片段|trailer|teaser|番外|先[导導]|加更|纯享|特[别別]篇|彩蛋|^(?:SP|OVA|OAD)\b',
  caseSensitive: false,
);

/// The returned indexes belong to the untouched provider route. Nothing is
/// queued until the user confirms, even if the entire window is available.
CinemaOfflineWindow? cinemaOfflineWindow({
  required CinemaTitle title,
  required CinemaSource source,
  required int routeIndex,
  required Set<String> queuedUrls,
  CinemaShowSection? section,
  CinemaPlaybackCandidate? current,
  int positionSeconds = 0,
  int durationSeconds = 0,
  int targetSeconds = 7200,
}) {
  final episodes = title.routes[routeIndex].episodes;
  if (episodes.length < 2 || cinemaHasMovieVersions(title, routeIndex)) {
    return null;
  }
  final index = current == null
      ? null
      : cinemaMatchPlaybackEpisode(
          current: current,
          target: title,
          routeIndex: routeIndex,
        );
  final rows = <({int index, int? order, int seconds})>[];
  if (cinemaVarietyCategory(title.category)) {
    // Existing classification uses every discovered source. Opening this one
    // route must not change the ambiguity evidence used by the player.
    final guide = CinemaShowGuide().build(
      [title],
      (_) => source,
      road: routeIndex,
      classify: false,
    );
    section ??=
        guide
            .where((r) => r.candidate.episodeIndex == index)
            .firstOrNull
            ?.info
            .section ??
        CinemaShowSection.main;
    if (section == CinemaShowSection.other) return null;
    for (final row in guide) {
      if (row.info.section != section) continue;
      rows.add((
        index: row.candidate.episodeIndex,
        order: null,
        seconds: row.info.broadcastSeconds.round(),
      ));
    }
  } else {
    section = null;
    for (final (i, episode) in episodes.indexed) {
      if (_supplement.hasMatch(episode.name.trim())) continue;
      rows.add((
        index: i,
        order: episode.seasonEpisode ?? originalEpisode(episode.name).episode,
        seconds: 0,
      ));
    }
    if (rows.every((r) => (r.order ?? 0) > 0)) {
      rows.sort((a, b) {
        final ordinal = a.order!.compareTo(b.order!);
        return ordinal == 0 ? a.index.compareTo(b.index) : ordinal;
      });
    }
  }
  final first = rows.indexWhere((row) => row.index == index);
  final fallback = switch (section) {
    CinemaShowSection.extra => 25,
    CinemaShowSection.pure => 6,
    CinemaShowSection.special => 15,
    _ => 45,
  };
  final seen = <String>{}, indexes = <int>[];
  var covered = 0, already = 0;
  for (final row in rows.skip(math.max(first, 0))) {
    final url = episodes[row.index].url;
    if (url.isEmpty || !seen.add(url)) continue;
    final elapsed = row.index == index ? math.max(0, positionSeconds) : 0;
    final known = row.index == index && durationSeconds > 0
        ? durationSeconds
        : row.seconds;
    final span = known > 0
        ? known - elapsed
        : math.max(60, fallback * 60 - elapsed);
    if (span <= 0) continue;
    if (queuedUrls.contains(url)) {
      already++;
    } else {
      indexes.add(row.index);
    }
    covered += span;
    if (covered >= targetSeconds) break;
  }
  if (covered == 0) return null;
  return (
    indexes: indexes,
    section: section,
    minutes: math.max(1, (covered / 60).round()),
    already: already,
  );
}
