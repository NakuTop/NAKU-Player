import 'cinema_grouping.dart';
import 'cinema_models.dart';
import 'cinema_movie_versions.dart';
import 'cinema_nas_media.dart' show cinemaNASSource;

/// Resolve known external identities before incomplete source metadata. This
/// prevents a no-ID entry encountered first from bridging two conflicting IDs.
/// The existing catalogue rules still preserve season, year and media kind.
List<CinemaTitleGroup> groupCinemaLibraryTitles(Iterable<CinemaTitle> values) {
  final titles = values.toList();
  final order = <String, int>{};
  for (var i = 0; i < titles.length; i++) {
    order.putIfAbsent(titles[i].key, () => i);
  }
  final prioritized = titles.indexed.toList()
    ..sort((a, b) {
      final left = a.$2.doubanId.trim().isNotEmpty ? 0 : 1;
      final right = b.$2.doubanId.trim().isNotEmpty ? 0 : 1;
      return left == right ? a.$1.compareTo(b.$1) : left.compareTo(right);
    });
  final groups = groupCinemaTitles(prioritized.map((item) => item.$2));
  final reordered = groups.map((group) {
    final variants = group.variants.toList()
      ..sort((a, b) => order[a.key]!.compareTo(order[b.key]!));
    return CinemaTitleGroup(key: variants.first.key, variants: variants);
  }).toList();
  reordered.sort((a, b) => order[a.key]!.compareTo(order[b.key]!));
  return reordered;
}

final _catalogueBili = RegExp(r'^bili-BV[0-9a-zA-Z]{10}$');

bool _linkedPlayback(CinemaTitle title) {
  if (!title.isDirectMedia) return false;
  // Only the automatic catalogue matcher issues these IDs. A manually chosen
  // upload (bili-upload-...) can be an interview, trailer or commentary.
  if (_catalogueBili.hasMatch(title.id)) return true;
  final route = title.routes.firstOrNull;
  if (route == null || route.name != '公开片库') return false;
  final file = route.episodes.firstOrNull?.url ?? '';
  return file.startsWith('https://archive.org/download/');
}

/// One desktop shelf card per work. Never mix timestamps, episode indexes, URLs or
/// UHD selections across different cuts. All source records remain available
/// to exact-source resume, sync and backups.
List<CinemaHistory> cinemaDisplayHistory(List<CinemaHistory> newestFirst) {
  final linked = {
    for (final row in newestFirst)
      if (_linkedPlayback(row.title)) row.title.key,
  };
  if (linked.isEmpty || newestFirst.length < 2) return newestFirst;
  final byKey = {for (final row in newestFirst) row.title.key: row};
  final groups = groupCinemaTitles(
    newestFirst
        .map((row) => row.title)
        .where((t) => t.sourceId != cinemaNASSource.id),
    linkedDirectKeys: linked,
  );
  final visible = <String, CinemaHistory>{};
  final folded = <String>{};
  for (final group in groups) {
    final items = group.variants;
    if (items.length < 2 || !items.any((t) => linked.contains(t.key))) continue;
    final latest = byKey[items.first.key]!;
    final main = items.where((t) => !t.isDirectMedia).firstOrNull;
    // A short trial of a supplemental movie must not displace the main cut.
    // Once the viewer has watched it, resume that cut and its own timeline.
    final primary = main == null ? null : byKey[main.key];
    final trial =
        latest.title.isDirectMedia &&
        latest.positionSeconds > 0 &&
        latest.positionSeconds < 60 &&
        cinemaHasMovieVersions(latest.title, latest.routeIndex) &&
        primary != null &&
        primary.positionSeconds > 0 &&
        (primary.durationSeconds <= 0 ||
            primary.positionSeconds < primary.durationSeconds * .95);
    visible[items.first.key] = trial ? primary : latest;
    folded.addAll(items.skip(1).map((item) => item.key));
  }
  return [
    for (final row in newestFirst)
      if (!folded.contains(row.title.key)) visible[row.title.key] ?? row,
  ];
}
