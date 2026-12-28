import 'dart:async';
import 'cinema_archive_films.dart';
import 'cinema_public_video_index.dart';
import 'cinema_direct_media.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_public_work.dart';
export 'cinema_public_work.dart'
    show cinemaCanFindArchiveMovie, cinemaCanFindPublicSeries;
import 'cinema_playback_candidates.dart';
import 'cinema_public_series.dart';
export 'cinema_public_series.dart' show CinemaPublicVideo;

bool cinemaIsClassicWork(CinemaTitle work) {
  final year = int.tryParse(cinemaCatalogYear(work.year));
  return year != null &&
      year <= DateTime.now().year - 20 &&
      (cinemaCanFindArchiveMovie(work) || cinemaCanFindPublicSeries(work));
}

CinemaTitle cinemaArchivePlayback(CinemaTitle work, CinemaArchiveFilm film) {
  final direct = createCinemaDirectMedia(
    film.videoUrl.toString(),
    name: work.title,
  );
  return work.copyWith(
    id: direct.id,
    sourceId: direct.sourceId,
    routes: [
      CinemaRoute(
        name: '公开片库',
        episodes: [CinemaEpisode(name: '正片', url: film.videoUrl.toString())],
      ),
    ],
  );
}

/// A lookup belongs to one open detail. Normal providers and the original
/// picker continue independently. Never turn a web search into a media row.
class CinemaClassicSources {
  CinemaClassicSources({
    CinemaArchiveFilms? archive,
    CinemaPublicSeries? series,
    bool privateMode = false,
    CinemaPublicVideoIndex? videoIndex,
  }) : _archive = archive ?? CinemaArchiveFilms(),
       _series =
           series ??
           CinemaPublicSeries(
             index:
                 videoIndex ??
                 (privateMode ? CinemaPublicVideoIndex.private() : null),
           );

  void Function(List<CinemaPlaybackCandidate>)? onFirst;
  final CinemaArchiveFilms _archive;
  final CinemaPublicSeries _series;
  bool get limited => _series.limited;
  Duration get retryIn => _series.retryIn;
  bool get unavailable => _series.unavailable;
  bool _closed = false;
  final _endSearch = Completer<void>();
  void close() {
    if (_closed) return;
    _closed = true;
    _endSearch.complete();
    _archive.close();
    _series.close();
  }

  Future<List<CinemaPublicVideo>> titleVideos(CinemaTitle work) =>
      _series.titleVideos(work);

  Future<CinemaTitle> selectedVideo(CinemaPublicVideo hit) =>
      _series.selectedVideo(hit);

  Future<CinemaPlaybackCandidate> preparePart(
    CinemaTitle title,
    int part,
  ) async {
    final ready = await _series.preparePart(title, part);
    return CinemaPlaybackCandidate(
      title: ready,
      source: cinemaDirectSource.copyWith(name: ready.routes.first.name),
      routeIndex: 0,
      episodeIndex: part,
    );
  }

  Future<List<CinemaPlaybackCandidate>> search(CinemaTitle work) async {
    if (_closed) return const [];
    final found = <CinemaTitle>[];
    Future<void> collect(Future<List<CinemaTitle>> result) async {
      try {
        // Disposal must cancel both provider deadlines even when an index
        // is still waiting for disk I/O or a shared search slot.
        final matches = await Future.any([
          result, _endSearch.future.then<List<CinemaTitle>>((_) => const []),
        ]).timeout(const Duration(seconds: 29));
        if (_closed || matches.isEmpty) return;
        if (found.isEmpty) onFirst?.call(_candidates(matches));
        found.addAll(matches);
      } on Exception {
        // The other provider remains independently usable.
      }
    }

    if (cinemaCanFindArchiveMovie(work)) {
      await Future.wait([
        collect(
          _archive
              .search(
                title: cinemaPublicQueryTitle(work),
                year: cinemaCatalogYear(work.year),
                aliases: cinemaTitleAliases(
                  work.aliases,
                ).where(cinemaPublicName),
                imdbId: work.imdbId,
                cancelled: () => _closed,
              )
              .then(
                (matches) => [
                  for (final file in matches) cinemaArchivePlayback(work, file),
                ],
              ),
        ),
        collect(_series.searchFilm(work, cancelled: () => _closed)),
      ]);
    } else if (cinemaCanFindPublicSeries(work)) {
      await collect(_series.search(work, cancelled: () => _closed));
    }
    return _closed ? const [] : _candidates(found);
  }

  List<CinemaPlaybackCandidate> _candidates(List<CinemaTitle> found) {
    final seen = <(String, int)>{};
    return [
      for (final item in found)
        if (item.isDirectMedia)
          for (final (index, route) in item.routes.indexed)
            if (route.episodes.isNotEmpty && seen.add((item.key, index)))
              CinemaPlaybackCandidate(
                title: item,
                source: cinemaDirectSource.copyWith(name: route.name),
                routeIndex: index,
                episodeIndex: 0,
              ),
    ];
  }
}
