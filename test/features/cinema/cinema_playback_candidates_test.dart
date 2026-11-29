import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';

const a = CinemaSource(
  id: 'a',
  name: 'A',
  kind: CinemaSourceKind.maccms,
  url: 'https://a.example',
);
const b = CinemaSource(
  id: 'b',
  name: 'B',
  kind: CinemaSourceKind.maccms,
  url: 'https://b.example',
);
CinemaTitle work(
  String source, {
  String year = '2022',
  String category = '欧美剧',
  String name = '流人第一季',
  List<String> episodes = const ['第01集', '第02集'],
}) => CinemaTitle(
  id: '1',
  sourceId: source,
  title: name,
  year: year,
  category: category,
  routes: [
    CinemaRoute(
      name: 'HLS',
      episodes: [
        for (final e in episodes)
          CinemaEpisode(name: e, url: 'https://$source.example/$e.m3u8'),
      ],
    ),
  ],
);
CinemaPlaybackCandidate candidate(CinemaTitle t, {int episode = 0}) =>
    CinemaPlaybackCandidate(
      title: t,
      source: t.sourceId == 'a' ? a : b,
      routeIndex: 0,
      episodeIndex: episode,
    );

class Repo extends CinemaRepository {
  int calls = 0;
  CinemaTitle? result;
  @override
  Future<CinemaTitle> detail(CinemaSource s, CinemaTitle t) async {
    calls++;
    if (result != null) return result!;
    throw const CinemaSourceException('offline');
  }
}

void main() {
  test('detects explicit CDN expiry without treating an ID or a TTL as a timestamp', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1800000000000);
    for (final expired in ['?expires=1700000000', '?Expires=1700000000000']) {
      expect(cinemaSavedAddressExpired('https://a.org/m.mp4$expired', now), isTrue);
    }
    for (final valid in ['?exp=1900000000', '?id=1700000000', '?expires=600', '?token=opaque']) {
      expect(cinemaSavedAddressExpired('https://a.org/m.mp4$valid', now), isFalse);
    }
  });

  test('rotation keeps episode, edition, season and source identity', () {
    final old = work('a', episodes: ['第01集', '第02集']);
    final saved = candidate(old);
    final rotated = work('a', episodes: ['EP02', 'EP01']);
    expect(cinemaRefreshedRoute(saved, rotated)?.episodeIndex, 1);
    expect(cinemaRefreshedRoute(saved, work('b')), isNull);
    expect(cinemaRefreshedRoute(saved, work('a', year: '2023')), isNull);
    expect(cinemaRefreshedRoute(saved, work('a', name: '流人第二季')), isNull);
    expect(cinemaRefreshedRoute(saved, work('a', episodes: ['EP01', '第1集'])), isNull);
    final wrongEdition = old.copyWith(routes: [
      CinemaRoute(name:'另一剪辑版',episodes:rotated.routes.single.episodes),
    ]);
    expect(cinemaRefreshedRoute(saved, wrongEdition), isNull);
  });

  test(
    'ordinary fallback maps explicit season and episode independent of row order',
    () {
      final anchor = work('a', episodes: ['第2集', '第三集']);
      final target = work('b', episodes: ['S02E03', 'E03', '第一集']);
      expect(
        cinemaMatchPlaybackEpisode(
          current: candidate(anchor, episode: 1),
          target: target,
          routeIndex: 0,
        ),
        1,
      );
      final ambiguous = work('b', episodes: ['S01E03', '第三集']);
      expect(
        cinemaMatchPlaybackEpisode(
          current: candidate(anchor, episode: 1),
          target: ambiguous,
          routeIndex: 0,
        ),
        isNull,
      );
    },
  );
  test('fallback matches the same half of a split episode', () {
    final current = candidate(work('a', episodes: ['第2集（下）']));
    final other = work('b', episodes: ['第02集上', '第02集下']);
    expect(
      cinemaMatchPlaybackEpisode(
        current: current,
        target: other,
        routeIndex: 0,
      ),
      1,
    );
    expect(
      cinemaMatchPlaybackEpisode(
        current: current,
        target: work('b', episodes: ['第02集上']),
        routeIndex: 0,
      ),
      isNull,
    );
  });
  test(
    'an unseasoned library label cannot select a different explicit season',
    () {
      final anchor = work('a', name: '长街', episodes: ['第三集']);
      final other = work('b', name: '长街', episodes: ['S02E03']);
      expect(
        cinemaMatchPlaybackEpisode(
          current: candidate(anchor),
          target: other,
          routeIndex: 0,
        ),
        isNull,
      );
    },
  );
  test('full-film provider labels include 播放, 正片 and TC/HD editions', () {
    final anchor = work(
      'a',
      name: '生化危机：爆发夜',
      episodes: ['播放'],
      category: '恐怖片',
    );
    for (final labels in [
      <String>['正片'],
      <String>['TC', 'HD'],
    ]) {
      final other = work(
        'b',
        name: '生化危机：爆发夜',
        episodes: labels,
        category: '恐怖片',
      );
      final catalogue = CinemaPlaybackCatalogue(
        title: anchor,
        source: a,
        variants: [other],
        sources: [a, b],
        repository: Repo(),
      );
      expect(
        catalogue
            .matching(candidate(anchor))
            .where((c) => c.source.id == 'b')
            .length,
        labels.length,
      );
      expect(
        cinemaMatchPlaybackEpisode(
          current: candidate(anchor),
          target: other,
          routeIndex: 0,
        ),
        labels.length - 1,
      );
    }
    for (final labels in [
      <String>['上集', '下集'],
      <String>['预告'],
      <String>['第01集'],
    ]) {
      final other = work(
        'b',
        name: anchor.title,
        episodes: labels,
        category: '恐怖片',
      );
      expect(
        cinemaMatchPlaybackEpisode(
          current: candidate(anchor),
          target: other,
          routeIndex: 0,
        ),
        isNull,
      );
    }
    expect(
      cinemaMatchPlaybackEpisode(
        current: candidate(work('a', episodes: ['播放'])),
        target: work('b', episodes: ['正片']),
        routeIndex: 0,
      ),
      isNull,
    );
  });
  test('refresh replaces a saved route and rejects a different work', () async {
    final repo = Repo();
    final title = work('a');
    final catalogue = CinemaPlaybackCatalogue(
      title: title,
      source: a,
      variants: [],
      sources: [a, b],
      repository: repo,
    );
    repo.result = title.copyWith(
      routes: [
        const CinemaRoute(
          name: 'HLS',
          episodes: [
            CinemaEpisode(name: '第02集', url: 'https://a.example/fresh.m3u8'),
          ],
        ),
      ],
    );
    final fresh = await catalogue.refresh(title);
    expect(repo.calls, 1);
    expect(catalogue.loaded(title), same(fresh));
    expect(
      catalogue.matching(candidate(title, episode: 1)).single.episode.url,
      'https://a.example/fresh.m3u8',
    );
    repo.result = work('b');
    await expectLater(
      catalogue.refresh(title),
      throwsA(isA<CinemaSourceException>()),
    );
    expect(catalogue.loaded(title), isNull);
  });
  test('same episode matches reordered provider numbers rather than index', () {
    expect(
      cinemaMatchPlaybackEpisode(
        current: candidate(work('a')),
        target: work('b', episodes: ['EP02', 'EP01']),
        routeIndex: 0,
      ),
      1,
    );
  });
  test('duplicate names, different year or season never auto-switch', () {
    for (final target in [
      work('b', episodes: ['EP01', '第1集']),
      work('b', year: '2023'),
      work('b', name: '流人第二季'),
    ]) {
      expect(
        cinemaMatchPlaybackEpisode(
          current: candidate(work('a')),
          target: target,
          routeIndex: 0,
        ),
        isNull,
      );
    }
  });
  test('attempt ledger cannot repeat routes or exceed budget', () {
    final attempts = CinemaFailoverAttempts(limit: 2);
    expect(attempts.claim(candidate(work('a'))), isTrue);
    expect(attempts.claim(candidate(work('a'))), isFalse);
    expect(attempts.claim(candidate(work('b'))), isTrue);
    expect(attempts.claim(candidate(work('b'), episode: 1)), isFalse);
    expect(attempts.exhausted, isTrue);
  });
  test(
    'catalogue excludes unrelated works and reuses available route data',
    () async {
      final repo = Repo();
      final catalogue = CinemaPlaybackCatalogue(
        title: work('a'),
        source: a,
        variants: [
          work('b'),
          work('b', name: '其他剧'),
        ],
        sources: [a, b],
        repository: repo,
      );
      expect(catalogue.variants.length, 2);
      expect((await catalogue.load(work('b'))).sourceId, 'b');
      expect(repo.calls, 0);
      expect(catalogue.matching(candidate(work('a'))).length, 2);
    },
  );
  test(
    'failed detail is cached and only explicit retry reissues request',
    () async {
      final repo = Repo();
      final other = work('b').copyWith(routes: []);
      final catalogue = CinemaPlaybackCatalogue(
        title: work('a'),
        source: a,
        variants: [other],
        sources: [a, b],
        repository: repo,
      );
      await expectLater(
        catalogue.load(other),
        throwsA(isA<CinemaSourceException>()),
      );
      await expectLater(
        catalogue.load(other),
        throwsA(isA<CinemaSourceException>()),
      );
      expect(repo.calls, 1);
      await expectLater(
        catalogue.load(other, retry: true),
        throwsA(isA<CinemaSourceException>()),
      );
      expect(repo.calls, 2);
    },
  );
}
