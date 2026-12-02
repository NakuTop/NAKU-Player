import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_player_page.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_seasons.dart';
import 'package:kazumi/features/cinema/cinema_series_episodes.dart';

CinemaSource source(String id, {String? host}) => CinemaSource(
  id: id,
  name: id,
  kind: CinemaSourceKind.maccms,
  url: 'https://${host ?? id}.example',
);
CinemaRoute route(String name, Iterable<(String, int)> episodes) => CinemaRoute(
  name: name,
  episodes: [
    for (final (label, n) in episodes)
      CinemaEpisode(name: label, url: 'https://media.example/$n.m3u8'),
  ],
);
CinemaTitle show(
  CinemaSource provider,
  List<CinemaRoute> routes, {
  String name = '流人 第3季',
  String year = '2023',
  String subject = '35918976',
  String id = '6',
  String category = '欧美剧',
}) => CinemaTitle(
  id: id,
  sourceId: provider.id,
  title: name,
  year: year,
  doubanId: subject,
  category: category,
  routes: routes,
);
Iterable<(String, int)> episodes(
  int first,
  int last, {
  String Function(int)? label,
  int mediaOffset = 0,
}) sync* {
  for (var n = first; n <= last; n++) {
    yield (label?.call(n) ?? '第$n集', n + mediaOffset);
  }
}

CinemaHistory saved(CinemaTitle title, int index) => CinemaHistory(
  title: title,
  routeIndex: 0,
  episodeIndex: index,
  positionSeconds: 53,
  updatedAt: DateTime.utc(2026),
);
CinemaPlaybackCandidate choice(
  CinemaTitle title,
  CinemaSource provider,
  int episode,
) => CinemaPlaybackCandidate(
  title: title,
  source: provider,
  routeIndex: 0,
  episodeIndex: episode,
);

class _Repository extends CinemaRepository {
  _Repository(this.value);
  final CinemaTitle value;
  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async =>
      value;
}

void main() {
  final aggregate = source('aggregate'), local = source('scoped');
  final all = show(aggregate, [route('full', episodes(1, 18))]);
  final scoped = show(local, [
    route('part', episodes(1, 6, label: (n) => 'S03E0$n', mediaOffset: 12)),
  ]);

  for (final (name, selected, counts) in [
    ('流人', 3, [6, 6, 6, 6, 6, 6]),
    ('西部世界', 1, [10, 10, 8, 8]),
    ('美国恐怖故事', 12, [12, 13, 13, 13, 12, 10, 11, 10, 9, 10, 10, 9, 13]),
  ]) {
    test(
      '$name projects only its requested season from a multi-season source',
      () {
        final numbered = [
          for (final (index, count) in counts.indexed)
            for (var n = 1; n <= count; n++)
              ('第 ${index + 1} 季 第 $n 集', (index + 1) * 100 + n),
        ];
        final bundle = show(
          aggregate,
          [route('hls', numbered)],
          name: name,
          subject: '36689816',
        );
        final parts = cinemaSplitSeasons(bundle);
        final season = parts.singleWhere((title) => title.id == '6~s$selected');
        expect(season.doubanId, isEmpty);
        expect(season.routes.single.episodes, hasLength(counts[selected - 1]));
        expect(
          season.routes.single.episodes.first.url,
          'https://media.example/${selected * 100 + 1}.m3u8',
        );
        expect(cinemaPlaybackSeason(season), selected);
      },
    );
  }

  test(
    'rotating a mapped cumulative route to local numbering preserves the episode',
    () {
      final prepared = cinemaScopedPlaybackTitle(
        all,
        window: (season: 3, first: 13, last: 18),
      );
      final fresh = show(aggregate, [
        route('full', episodes(1, 6, mediaOffset: 200)),
      ]);
      expect(
        cinemaRefreshedRoute(
          choice(prepared, aggregate, 1),
          fresh,
        )?.episode.url,
        'https://media.example/202.m3u8',
      );
      expect(cinemaResumePosition(fresh, saved(prepared, 1), 0, 1), 53);
    },
  );

  test(
    'suffixes survive projection and unlabelled extras remain on the whole pack',
    () {
      final original = show(
        aggregate,
        [
          route('hls', [('S01E01 A', 101), ('第2季 第1集 归来', 201), ('花絮', 900)]),
        ],
        name: '未编号节目',
        subject: '10101',
      );
      final results = cinemaSplitSeasons(original);
      expect(results.map((row) => row.id), ['6', '6~s1', '6~s2']);
      expect(results.first, same(original));
      expect(results[1].routes.single.episodes.single.name, 'S01E01 A');
      expect(results[2].routes.single.episodes.single.name, '第2季 第1集 归来');
    },
  );

  test('single season named chapter keeps subject and original labels', () {
    final named = show(
      aggregate,
      [route('hls', episodes(1, 10, label: (n) => '第10季 第$n集'))],
      name: '美国恐怖故事：双面',
      subject: '30301247',
    );
    expect(cinemaSplitSeasons(named).single, same(named));
  });

  test(
    'two exact media anchors map a cumulative third season into local ordinals',
    () {
      final window = cinemaEpisodeWindow(all, [
        (title: all, origin: 'a'),
        (title: scoped, origin: 'b'),
      ]);
      expect(window, (season: 3, first: 13, last: 18));
      final result = cinemaScopedPlaybackTitle(all, window: window);
      expect(result.routes.single.episodes.map((e) => e.name), [
        for (var n = 13; n <= 18; n++) '第$n集',
      ]);
      expect(result.routes.single.episodes.map((e) => e.seasonEpisode), [
        1,
        2,
        3,
        4,
        5,
        6,
      ]);
      expect(
        cinemaMatchPlaybackEpisode(
          current: choice(result, aggregate, 1),
          target: scoped,
          routeIndex: 0,
        ),
        1,
      );
      expect(cinemaResumePosition(result, saved(all, 13), 0, 1), 53);
      expect(cinemaResumeSelection(result, saved(all, 10)), isNull);
    },
  );

  test(
    'a late corroborating route changes the expected first episode without reusing measurements',
    () async {
      final catalogue = CinemaPlaybackCatalogue(
        title: all,
        source: aggregate,
        variants: [scoped.copyWith(routes: [])],
        sources: [aggregate, local],
        repository: _Repository(scoped),
      );
      final before = catalogue.loaded(all)!;
      final provisional = choice(before, aggregate, 0);
      final selected = choice(before, aggregate, 12);
      expect(provisional.episode.name, '第1集');
      await catalogue.load(scoped);
      final after = catalogue.loaded(all)!;
      expect(after.routes.single.episodes.first.name, '第13集');
      expect(choice(after, aggregate, 0).key, isNot(provisional.key));
      expect(catalogue.rebased(provisional), isNull);
      expect(catalogue.rebased(selected)?.episodeIndex, 0);
      expect(catalogue.matching(selected).map((c) => c.episodeIndex), [0, 0]);
    },
  );

  test(
    'two independent declared windows and a separate local run define cumulative scope',
    () {
      final names = ['alpha', 'beta'];
      final rows = [
        for (final id in names)
          (
            title: show(source(id), [
              route(
                'absolute',
                episodes(13, 18, label: (n) => '总第$n集', mediaOffset: 50),
              ),
            ]),
            origin: id,
          ),
      ];
      final nonMatching = show(local, [
        route(
          'local',
          episodes(1, 6, label: (n) => '第3季 第$n集', mediaOffset: 100),
        ),
      ]);
      expect(
        cinemaEpisodeWindow(all, [
          ...rows,
          (title: nonMatching, origin: 'gamma'),
        ]),
        (season: 3, first: 13, last: 18),
      );
      expect(
        cinemaEpisodeWindow(all, [
          rows.first,
          (title: rows.last.title, origin: rows.first.origin),
          (title: nonMatching, origin: 'gamma'),
        ]),
        isNull,
      );
    },
  );

  test(
    'untagged cumulative-looking length and conflicting URL evidence do not guess scope',
    () {
      final conflicts = show(source('conflict'), [
        route(
          'conflict',
          episodes(1, 6, label: (n) => 'S03E0$n', mediaOffset: 10),
        ),
      ]);
      final plainLocal = show(local, [
        route('part', episodes(1, 6, mediaOffset: 13)),
      ]);
      expect(
        cinemaEpisodeWindow(all, [
          (title: all, origin: 'a'),
          (title: plainLocal, origin: 'b'),
        ]),
        isNull,
      );
      expect(
        cinemaEpisodeWindow(all, [
          (title: all, origin: 'a'),
          (title: scoped, origin: 'b'),
          (title: conflicts, origin: 'c'),
        ]),
        isNull,
      );
      expect(cinemaScopedPlaybackTitle(all), same(all));
    },
  );

  test(
    'explicit themed labels work for a late season and leave unscoped packs and films alone',
    () {
      final themed = show(
        local,
        [route('tv', episodes(1, 9, label: (n) => 'S12E0$n'))],
        name: '美国恐怖故事：敏感',
        subject: '34942478',
      );
      final pack = show(
        aggregate,
        [
          route('bundle', [('S01E01', 1), ('S02E01', 11), ('S02E02', 12)]),
        ],
        name: '西部世界',
        year: '2016',
        subject: '',
      );
      final film = show(
        local,
        pack.routes,
        name: '西部世界',
        year: '1973',
        subject: '1297907',
        category: '电影',
      );
      expect(cinemaPlaybackSeason(themed), 12);
      expect(
        cinemaScopedPlaybackTitle(themed).routes.single.episodes,
        hasLength(9),
      );
      expect(cinemaPlaybackSeason(pack), isNull);
      expect(cinemaScopedPlaybackTitle(pack), same(pack));
      expect(cinemaScopedPlaybackTitle(film), same(film));
    },
  );

  test(
    'legacy 相克谭 keeps the verified 27–40 interval and local route numbers',
    () {
      final title = show(
        aggregate,
        [route('all', episodes(1, 40))],
        name: '死神 千年血战篇 相克谭',
        year: '2024',
        subject: '',
      );
      final result = cinemaScopedPlaybackTitle(title);
      expect(result.routes.single.episodes.first.name, '第27集');
      expect(result.routes.single.episodes.last.name, '第40集');
      expect(result.routes.single.episodes, hasLength(14));
      expect(result.routes.single.episodes.first.seasonEpisode, 1);
    },
  );
}
