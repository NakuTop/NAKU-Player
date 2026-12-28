import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_archive_films.dart';
import 'package:kazumi/features/cinema/cinema_classic_sources.dart';
import 'package:kazumi/features/cinema/cinema_public_series.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart'
    show cinemaNASSource;

const _movie = CinemaTitle(
  id: '775',
  sourceId: 'douban-discovery',
  title: '月球旅行记',
  year: '1902',
  category: '电影',
  aliases: 'A Trip to the Moon / Le Voyage dans la Lune',
  imdbId: 'tt0000417',
);
final _file = (
  identifier: 'lune',
  title: 'A Trip to the Moon',
  year: '1902',
  fileName: 'Lune.mp4',
  videoUrl: Uri.parse('https://archive.org/download/lune/Lune.mp4'),
  detailsUrl: Uri.parse('https://archive.org/details/lune'),
  bytes: 309254080,
  width: 1440,
  height: 1072,
);

class _Public extends CinemaPublicSeries {
  @override
  Future<List<CinemaTitle>> searchFilm(
    CinemaTitle work, {
    bool Function()? cancelled,
  }) async => [];
}

class _Library extends CinemaArchiveFilms {
  final pending = Completer<List<CinemaArchiveFilm>>();
  int calls = 0;
  bool closed = false;
  @override
  Future<List<CinemaArchiveFilm>> search({
    required String title,
    required String year,
    Iterable<String> aliases = const [],
    String imdbId = '',
    bool Function()? cancelled,
  }) {
    calls++;
    expect(title, _movie.title);
    expect(year, '1902');
    expect(aliases, contains('A Trip to the Moon'));
    expect(imdbId, _movie.imdbId);
    return pending.future;
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

void main() {
  test(
    'only public catalogue titles reach search, not private files or tokens',
    () {
      for (final work in [
        _movie.copyWith(sourceId: cinemaNASSource.id),
        _movie.copyWith(sourceId: cinemaDirectSource.id),
        for (final title in [
          'file:///Users/root/file.mp4',
          'https://media/path?session=secret',
          'movie?token=secret',
          '/Users/name/Our Movie',
          'movie\nsecret',
        ])
          CinemaTitle(id: 'x', sourceId: 'douban-discovery', title: title),
      ]) {
        expect(cinemaCanFindPublicSeries(work), isFalse);
        expect(cinemaCanFindArchiveMovie(work), isFalse);
      }
      const series = CinemaTitle(
        id: '4023708',
        sourceId: 'douban-discovery',
        title: '二人世界',
        year: '1970',
        category: '电视剧',
      );
      expect(cinemaCanFindPublicSeries(series), isTrue);
      expect(
        cinemaCanFindPublicSeries(
          series.copyWith(sourceId: cinemaNASSource.id),
        ),
        isFalse,
      );
      expect(cinemaCanFindPublicSeries(_movie), isFalse);
      expect(cinemaCanFindArchiveMovie(series), isFalse);
      expect(cinemaCanFindArchiveMovie(_movie.copyWith(year: '')), isFalse);
      expect(cinemaCanFindArchiveMovie(_movie), isTrue);
    },
  );
  test(
    'lookup provides actual direct player candidates and deduplicates files',
    () async {
      final library = _Library();
      final lookup = CinemaClassicSources(archive: library, series: _Public());
      addTearDown(lookup.close);
      final pending = lookup.search(_movie);
      expect(library.calls, 1);
      library.pending.complete([_file, _file]);
      final choice = (await pending).single;
      expect(choice.source.kind, CinemaSourceKind.direct);
      expect(choice.source.name, '公开片库');
      expect(choice.title.isDirectMedia, isTrue);
      expect(choice.episode.url, _file.videoUrl.toString());
      expect(choice.title.imdbId, _movie.imdbId);
      expect(choice.title.title, _movie.title);
      expect(choice.title.originalReference, isNull);
      expect(
        CinemaTitle.fromJson(
          choice.title.toJson(),
        ).routes.single.episodes.single.url,
        choice.episode.url,
      );
    },
  );

  test('closing a detail suppresses late public matches', () async {
    final library = _Library();
    final lookup = CinemaClassicSources(archive: library, series: _Public());
    final pending = lookup.search(_movie);
    lookup.close();
    expect(library.closed, isTrue);
    library.pending.complete([_file]);
    expect(await pending, isEmpty);
  });
}
