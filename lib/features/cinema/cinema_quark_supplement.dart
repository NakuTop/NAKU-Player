import 'dart:async';

import 'cinema_cloud_index.dart';
import 'cinema_cloud_quark.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_original_match.dart';
import 'cinema_public_work.dart';

/// Only catalogue metadata may become a public query. Keep an explicit season
/// and episode out of the alias list so they cannot broaden a series match.
OriginalWork? cinemaQuarkSupplementWork(
  CinemaTitle title, {
  String episodeLabel = '',
}) {
  final series = cinemaCanFindPublicSeries(title);
  if (!series && !cinemaCanFindArchiveMovie(title)) return null;
  final year = cinemaCatalogYear(title.year);
  if (year.isEmpty) return null;
  final primary = cinemaPublicQueryTitle(title);
  final aliases = cinemaTitleAliases(
    title.aliases,
  ).where(cinemaPublicName).toList();
  // A suffix digit can belong to a film title. Infer a season only when
  // another name on this exact series explicitly spells out the same number.
  final season = !series
      ? null
      : cinemaSeasonName(primary) ??
            aliases
                .map(cinemaSeasonName)
                .whereType<CinemaSeasonName>()
                .where(
                  (s) =>
                      s.number > 1 &&
                      originalNameKey(s.work).length >= 2 &&
                      originalNameKey(primary) ==
                          '${originalNameKey(s.work)}${s.number}',
                )
                .firstOrNull;
  final part = originalEpisode(episodeLabel);
  if (series &&
      episodeLabel.trim().isNotEmpty &&
      (part.episode == null || part.episode! <= 0)) {
    return null;
  }
  if (series &&
      part.season != null &&
      season != null &&
      part.season != season.number) {
    return null;
  }
  final number = series ? season?.number ?? part.season ?? 1 : null;
  final names = <String>{};
  for (final name in [primary, ...aliases]) {
    if (!cinemaPublicName(name)) continue;
    final alias = series ? cinemaSeasonName(name) : null;
    if (alias != null && alias.number != number) continue;
    final work = alias?.work ?? name.trim();
    if (work.isNotEmpty && cinemaPublicName(work)) names.add(work);
  }
  if (names.isEmpty) return null;
  return OriginalWork(
    names: names.toList(),
    years: {year},
    doubanId: title.doubanId,
    imdbId: title.imdbId,
    season: number,
    episode: series ? part.episode ?? 1 : null,
  );
}

bool cinemaQuarkSupplementUhd(OriginalEdition edition) {
  final file = edition.online?.cloud;
  if (file?.supplemental != true && edition.online?.verifiedMiniAlternative != true) return false;
  final dims = edition.online!.resolution.split('×');
  return dims.length == 2 &&
      QuarkFile.isOriginalFrame(
        int.tryParse(dims.first) ?? 0,
        int.tryParse(dims.last) ?? 0,
      );
}

bool cinemaQuarkSupplementCandidate(OriginalEdition edition) {
  final file = edition.online?.cloud;
  if (edition.online?.verifiedMiniAlternative == true) return true;
  return file != null &&
      file.supplemental &&
      file.segmented &&
      file.service == CinemaQuarkDrive.service &&
      file.id == edition.online?.uri &&
      !file.manualOnly &&
      file.dvProfile != 5 &&
      file.length == edition.size &&
      file.verifiedSize.isNotEmpty &&
      CinemaQuarkDrive.acceptsMedia(file);
}

Future<OriginalMatches?> cinemaQuarkSupplements(
  OriginalWork work, {
  required bool Function() current,
  bool explicit = false,
  CinemaCloudIndex? index,
  Iterable<CloudShare> directories = const [],
  void Function(OriginalMatches)? onResults,
  void Function(CloudShare)? share,
  void Function(String)? unavailable,
}) async {
  final service = index ?? CinemaCloudIndex.instance;
  final config = await service.configuration;
  if (!current() || !config.quark || (!config.bundled && !explicit)) {
    return null;
  }
  final generation = service.revision;
  final found = <String, OriginalEdition>{};
  bool active() => current() && generation == service.revision;
  int area(OriginalEdition e) => e.online!.resolution
      .split('×')
      .fold(1, (a, x) => a * (int.tryParse(x) ?? 0));
  OriginalMatches snapshot() {
    final now = DateTime.now();
    int limited(OriginalEdition e) {
      final source = e.online!;
      return (source.cloud?.limitedAt(now) ?? (source.miniRank >= 2)) ? 1 : 0;
    }
    final list = found.values.toList()
      ..sort((a, b) {
        final part = (a.online!.part ?? 0).compareTo(
          b.online!.part ?? 0,
        );
        if (part != 0) return part;
        final slow = limited(a) - limited(b);
        return slow != 0 ? slow : area(b).compareTo(area(a));
      });
    return OriginalMatches(work, list);
  }

  try {
    await service.search(
      work,
      (edition) {
        if (!active() ||
            !cinemaQuarkSupplementCandidate(edition) ||
            found.containsKey(edition.hash)) {
          return;
        }
        found[edition.hash] = edition;
        onResults?.call(snapshot());
      },
      current: active,
      explicit: explicit,
      supplemental: true,
      directories: directories,
      share: share,
      unavailable: unavailable,
    );
  } on TimeoutException {
    // A slow index must not discard grants already checked by other providers.
    if (found.isEmpty) rethrow;
  }
  return !active() || found.isEmpty ? null : snapshot();
}
