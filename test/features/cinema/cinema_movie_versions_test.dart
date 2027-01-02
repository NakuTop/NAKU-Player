import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_movie_versions.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';

CinemaTitle movie(List<String> names, {String category = '科幻片'}) => CinemaTitle(
  id: 'movie',
  sourceId: 'zuid',
  title: '同片测试',
  year: '2022',
  category: category,
  routes: [
    CinemaRoute(
      name: 'zuidam3u8',
      episodes: [
        for (final name in names)
          CinemaEpisode(name: name, url: 'https://fixture.invalid/$name.m3u8'),
      ],
    ),
  ],
);

void main() {
  test('Blu-ray movie editions keep episode and split-film boundaries', () {
    for (final label in ['蓝光原盘 1080p', 'Blu-ray 1080p', '1080p.BDRemux', 'BD1080p']) {
      final value = movie(['正片', label, '2160p']);
      expect(cinemaHasMovieVersions(value,0), isTrue, reason:label);
      expect(cinemaPreferredEpisode(value,0), 2);
      expect(cinemaVersionQuality(label), 3);
    }
    expect(cinemaHasMovieVersions(movie(['蓝光1080p 上集','蓝光1080p 下集']),0),isFalse);
    expect(cinemaHasMovieVersions(movie(['S01E01.BluRay.1080p']),0),isFalse);
  });
  test('a mixed dub and HD movie does not lose Android language editions', () {
    for (final category in ['动漫电影', '动画片', '電影']) {
      final title = movie(['国语', '粤语', 'HD-1080p 英语双语字幕'], category: category);
      expect(cinemaHasMovieVersions(title, 0), isTrue);
      expect(cinemaPreferredEpisode(title, 0), 2);
    }
    expect(
      cinemaHasMovieVersions(movie(['国语', '粤语'], category: '动漫'), 0),
      isFalse,
    );
  });

  test('mixed full-film descriptors join the same playable movie', () {
    const source = CinemaSource(
      id: 'zuid',
      name: 'Z',
      kind: CinemaSourceKind.maccms,
      url: 'https://fixture.invalid',
    );
    final regular = movie(['正片']);
    final other = movie([
      'HD国语中字',
      'HD1080P',
      'HD高清中字',
      '蓝光中字',
      'BD-1080p（中英双字）',
      '正片【英语中字】',
    ]).copyWith(sourceId: 'other');
    final catalogue = CinemaPlaybackCatalogue(
      title: regular,
      source: source,
      variants: [other],
      sources: [
        source,
        source.copyWith(id: 'other'),
      ],
      repository: CinemaRepository(),
    );
    final anchor = CinemaPlaybackCandidate(
      title: regular,
      source: source,
      routeIndex: 0,
      episodeIndex: 0,
    );
    expect(cinemaHasMovieVersions(other, 0), isTrue);
    expect(cinemaPreferredEpisode(other, 0), 1);
    expect(
      catalogue.matching(anchor).map((c) => c.episode.name),
      unorderedEquals([
        '正片',
        ...other.routes.first.episodes.map((e) => e.name),
      ]),
    );
  });

  test('compound labels never combine a cut, part or episode into a movie', () {
    for (final label in [
      '第2集 HD1080P',
      'HD1080P 上',
      'HD中字(下集)',
      'HD国语中字预告',
      'HD国语中字花絮',
      'HD1080P 导演剪辑版',
      'HD1080P未删减版',
      '正片 CD1',
      'HD粤语中字 Part 2',
      '1080p加长版',
      'HD解说',
      'HD中字01',
      'HD1-080P',
      'HD1080p抢先版',
      '第1080集',
      'HD国语中字-特辑',
    ]) {
      expect(
        cinemaHasMovieVersions(movie(['HD国语中字', label]), 0),
        isFalse,
        reason: label,
      );
    }
    final film = movie(['HD1080P']);
    for (final name in [
      '预告',
      '花絮',
      '加长版',
      '导演剪辑版',
      '第2集',
      'Disc 1',
      '下部',
      'Trailer',
    ]) {
      final split = film.copyWith(
        routes: [CinemaRoute(name: name, episodes: film.routes.first.episodes)],
      );
      expect(cinemaHasMovieVersions(split, 0), isFalse, reason: name);
    }
    for (final genre in [
      '电视剧',
      '综艺',
      '真人秀',
      '日剧',
      '剧集',
      '短剧',
      '纪录片',
      '动漫',
      '',
    ]) {
      expect(
        cinemaHasMovieVersions(movie(['HD国语中字'], category: genre), 0),
        isFalse,
        reason: genre,
      );
    }
  });

  test('TC and TD editions yield to HD, then 1080p and 4K', () {
    expect(cinemaPreferredEpisode(movie(['TC', 'HD']), 0), 1);
    expect(cinemaPreferredEpisode(movie(['TD', 'HD', '1080P', '4K']), 0), 3);
    expect(
      cinemaVersionQuality('HDCAM 1080P'),
      lessThan(cinemaVersionQuality('HD')),
    );
  });
  test(
    'numbered episodes, multipart movies and series are not movie editions',
    () {
      for (final title in [
        movie(['第01集', '第02集']),
        movie(['上', '下']),
        movie(['TC', 'HD'], category: '欧美剧'),
      ]) {
        expect(cinemaHasMovieVersions(title, 0), false);
        expect(cinemaPreferredEpisode(title, 0), 0);
      }
    },
  );
  test('empty titles and unknown edition labels retain safe defaults', () {
    expect(cinemaPreferredRoute(movie([])), -1);
    expect(cinemaPreferredEpisode(movie(['未知', 'HD']), 0), 0);
  });
}
