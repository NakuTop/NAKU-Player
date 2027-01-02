import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';

const _movie = CinemaTitle(
  id: 'film',
  sourceId: 'test',
  title: '秋灯',
  aliases: 'Autumn Lights',
  category: '电影',
  year: '2025',
  imdbId: 'tt9912398',
  releaseDateText: '重映',
);

Object _empty(Uri uri) => switch (uri.host) {
  'apibay.org' => [],
  'torrentio.strem.fun' => {'streams': []},
  'api.knaben.org' => {'hits': []},
  _ => {'torrents': []},
};

Object _rows(Uri uri, List<String> names, {bool series = false}) {
  final knaben = uri.host == 'api.knaben.org';
  return {
    knaben ? 'hits' : 'torrents': [
      for (final (i, name) in names.indexed)
        {
          if (knaben) 'category': series ? 'TV' : 'Movies',
          knaben ? 'title' : 'name': name,
          knaben ? 'hash' : 'infohash': 'abcdef'[i] * 40,
          knaben ? 'bytes' : 'size_bytes': 7000000000,
          'seeders': 3,
        },
    ],
  };
}

void main() {
  for (final alias in ['Autumn Lights', 'Lantern at Dusk']) {
    test(
      'trusted movie metadata restores a missing premiere for $alias',
      () async {
        final terms = <String>[];
        final search = CinemaOriginalSearch(
          identity: (_) async => [],
          get: (uri) async {
            if (uri.host == 'v3-cinemeta.strem.io') {
              return {
                'meta': {
                  'type': 'movie',
                  'id': _movie.imdbId,
                  'name': alias,
                  'releaseInfo': '1981',
                },
              };
            }
            final term = uri.queryParameters['q'] ?? '';
            terms.add(term);
            if (uri.host == 'torrents-csv.com' && term == '$alias 1981') {
              return _rows(uri, [
                '$alias 1981 4K',
                '$alias 2025 4K',
                '$alias 1981 UHD 1080p',
                '$alias II 1981 2160p',
                '$alias 1981 Trailer 2160p',
              ]);
            }
            return _empty(uri);
          },
        ).find(_movie, '正片');
        await search.finished;
        expect(terms.where((term) => term.contains('2025')), isEmpty);
        expect(search.work?.years, {'1981'});
        expect(search.matches?.editions.single.hash, 'a' * 40);
      },
    );
  }

  for (final indexFirst in [true, false]) {
    test(
      'retain the alternate title and catalogue premiere in both orders, indexFirst=$indexFirst',
      () async {
        final catalogue = Completer<List<CinemaDiscoveryTitle>>();
        final index = Completer<Object?>();
        final lookup = CinemaOriginalSearch(
          identity: (_) => catalogue.future,
          get: (uri) async {
            if (uri.host == 'v3-cinemeta.strem.io') return index.future;
            if (uri.host == 'api.knaben.org' &&
                uri.queryParameters['q'] == 'Brilliant Lanterns 1981') {
              return _rows(uri, [
                'Brilliant Lanterns 1981 UHD',
                'Brilliant Lanterns 2007 UHD',
              ]);
            }
            return _empty(uri);
          },
        ).find(_movie, '正片');
        void meta() => index.complete({
          'meta': {
            'id': _movie.imdbId,
            'type': 'movie',
            'name': 'Brilliant Lanterns',
            'year': 2007,
          },
        });
        void verify() => catalogue.complete([
          const CinemaDiscoveryTitle(
            id: '123456',
            title: '秋灯',
            originalTitle: 'Autumn Lights',
            imdbId: 'tt9912398',
            year: '1981',
            identityVerified: true,
          ),
        ]);
        if (indexFirst) {
          meta();
        } else {
          verify();
        }
        await Future<void>.delayed(Duration.zero);
        if (indexFirst) {
          verify();
        } else {
          meta();
        }
        await lookup.finished;
        expect(
          lookup.work?.names,
          containsAll(['Brilliant Lanterns', 'Autumn Lights', '秋灯']),
        );
        expect(lookup.work?.years, {'1981'});
        expect(lookup.matches?.editions.single.hash, 'a' * 40);
      },
    );
  }

  test('a mismatched ID or media type cannot donate a premiere', () async {
    for (final (id, type) in [
      ('tt9999999', 'movie'),
      (_movie.imdbId, 'series'),
    ]) {
      final search = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (uri) async => uri.host == 'v3-cinemeta.strem.io'
            ? {
                'meta': {
                  'id': id,
                  'type': type,
                  'name': 'Autumn Lights',
                  'year': 1981,
                },
              }
            : _empty(uri),
      ).find(_movie, '正片');
      await search.finished;
      expect(search.work?.years, isEmpty);
    }
  });

  test(
    'the local title also receives a dated search without a resolution suffix',
    () async {
      final search = CinemaOriginalSearch(
        identity: (_) async => [
          const CinemaDiscoveryTitle(
            id: '123456',
            title: '秋灯',
            originalTitle: 'Autumn Lights',
            imdbId: 'tt9912398',
            year: '1981',
            identityVerified: true,
          ),
        ],
        get: (uri) async =>
            uri.host == 'api.knaben.org' &&
                uri.queryParameters['q'] == '秋灯 1981'
            ? _rows(uri, ['秋灯 1981 3840x1608', '秋灯 2000 4K', '秋灯 1981 1080p'])
            : _empty(uri),
      ).find(_movie, '正片');
      await search.finished;
      expect(search.matches?.editions.single.hash, 'a' * 40);
    },
  );

  test(
    'localized season packs and individual episodes still require exact identity',
    () async {
      const show = CinemaTitle(
        id: 'tv',
        sourceId: 'test',
        title: '江城旧影第二季',
        aliases: 'River Archives',
        category: '电视剧',
        year: '2020',
      );
      final reads = <Uri>[];
      final engine = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (uri) async {
          reads.add(uri);
          final q = uri.queryParameters['q'] ?? '';
          if (uri.host == 'api.knaben.org' && q == '江城旧影 第二季') {
            return _rows(uri, [
              '江城旧影 第二季 UHD',
              '江城旧影 第三季 UHD',
              '江城旧影 第二季 第5集 4K',
              '江城旧影 第二季 1080p',
              '江城旧影续篇 第二季 4K',
            ], series: true);
          }
          if (uri.host == 'torrents-csv.com' && q == '江城旧影 第2季') {
            return _rows(uri, [
              '江城旧影 第1季 第4集 4K',
              '江城旧影 第2季 第4集 4K',
            ], series: true);
          }
          return _empty(uri);
        },
      );
      final episode = engine.find(show, '第4集');
      await episode.finished;
      expect(
        episode.matches?.editions.map((e) => e.hash),
        unorderedEquals(['a' * 40, 'b' * 40]),
      );
      expect(episode.matches!.editions.where((e) => e.pack), hasLength(1));
      final next = engine.find(show, '第6集');
      await next.finished;
      expect(next.matches?.editions.single.hash, 'a' * 40);
      for (final term in ['江城旧影 第二季', '江城旧影 第2季']) {
        expect(
          reads.where((u) => u.queryParameters['q'] == term),
          hasLength(1),
        );
      }
    },
  );

  for (final first in [true, false]) {
    test(
      'a late episode count unlocks an exact first-season pack, explicit=$first',
      () async {
        final title = first ? '南山剧场第一季' : '南山剧场';
        final verified = Completer<List<CinemaDiscoveryTitle>>();
        final queries = <String>[];
        final lookup =
            CinemaOriginalSearch(
              identity: (_) => verified.future,
              get: (uri) async {
                final q = uri.queryParameters['q'] ?? '';
                if (uri.host == 'torrents-csv.com' && q == '南山剧场 2003') {
                  queries.add(q);
                  return _rows(uri, [
                    '南山剧场 2003 全10集 4K',
                    '南山剧场 2003 全8集 4K',
                    '南山剧场 2003 全10集 1080p',
                    '南山剧场 2009 全10集 4K',
                  ], series: true);
                }
                return _empty(uri);
              },
            ).find(
              CinemaTitle(
                id: 'one',
                sourceId: 'test',
                title: title,
                year: '2003',
                category: '电视剧',
              ),
              '第3集',
            );
        await Future<void>.delayed(Duration.zero);
        expect(lookup.matches, isNull);
        verified.complete([
          CinemaDiscoveryTitle(
            id: '1234567',
            title: title,
            originalTitle: title,
            kind: 'tv',
            year: '2003',
            episodeCount: 10,
            identityVerified: true,
          ),
        ]);
        await lookup.finished;
        expect(queries, hasLength(1));
        expect(lookup.work?.episodeCount, 10);
        expect(lookup.matches?.editions.single.hash, 'a' * 40);
      },
    );
  }

  for (final shared in [false, true]) {
    testWidgets(
      'expired aliases run only for a second live reader, shared=$shared',
      (tester) async {
        final parked = Completer<Object?>();
        final reads = <String>[];
        final engine = CinemaOriginalSearch(
          identity: (_) async => [],
          lookupBudget: const Duration(milliseconds: 200),
          get: (uri) async {
            if (uri.host != 'api.knaben.org') return _empty(uri);
            final query = uri.queryParameters['q']!;
            reads.add(query);
            if (query == 'Luci 2160p') return _rows(uri, ['Luci 1981 2160p']);
            return parked.future;
          },
        );
        final card = _movie.copyWith(
          originalReference: const CinemaOriginalReference(
            imdbId: 'tt9912398',
            premiere: '1981',
          ),
          aliases:
              'Autumn Lights / Lanterns / Der Herbst / La Luz / Herbst / La Luce / Luci',
        );
        final result = engine.find(card, '正片');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 101));
        final next = shared
            ? engine.find(card.copyWith(id: 'two'), '正片')
            : null;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(result.done, isTrue);
        expect(result.incomplete, isTrue);
        expect(reads, hasLength(6));
        expect(next?.done, shared ? false : null);
        parked.complete({'hits': []});
        await tester.pump();
        if (shared) {
          expect(next?.matches?.editions.single.hash, 'a' * 40);
          expect(reads.where((q) => q == 'Luci 2160p'), hasLength(1));
        } else {
          expect(reads, hasLength(6));
        }
        expect(result.matches, isNull);
      },
    );
  }
}
