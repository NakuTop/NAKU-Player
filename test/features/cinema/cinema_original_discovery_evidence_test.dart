import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';

const imdb = 'tt9012345',
    name = 'Glass Observatory',
    alias = 'Vetrina del Cielo',
    year = '1982';
const reference = CinemaOriginalReference(imdbId: imdb, premiere: year);
CinemaTitle card({
  bool premiere = false,
  String kind = '电影',
  String aliases = '$name / Alpha Alias / Beta Alias / $alias',
}) => CinemaTitle(
  id: 'one',
  sourceId: 'test',
  title: '玻璃天文台',
  category: kind,
  year: '2026',
  imdbId: imdb,
  releaseDateText: '重映',
  aliases: aliases,
  originalReference: premiere ? reference : null,
);
Object empty(Uri uri) => switch (uri.host) {
  'apibay.org' => [],
  'torrentio.strem.fun' => {'streams': []},
  'api.knaben.org' => {'hits': []},
  _ => {'torrents': []},
};

void main() {
  test(
    'late premiere retries only this work and finds a fourth alias, rejects the wrong identifier',
    () async {
      for (final correct in [true, false]) {
        int hits = 0;
        final engine = CinemaOriginalSearch(
          identity: (_) async => [],
          get: (uri) async {
            final q = uri.queryParameters['q'] ?? '';
            if (uri.host != 'apibay.org' ||
                !q.contains(alias) ||
                !q.contains(year))
              return empty(uri);
            hits++;
            return [
              {
                'name': '$alias $year 2160p.mkv',
                'imdb': correct ? imdb : 'tt9988776',
                'size': '1073741824',
                'info_hash': 'a' * 40,
                'category': '201',
                'seeders': 7,
              },
            ];
          },
        );
        const other = CinemaTitle(
          id: 'two',
          sourceId: 'test',
          title: 'Other Road',
          year: '1990',
          category: '电影',
        );
        final unrelated = engine.find(other, '正片');
        final before = engine.find(card(), '正片');
        await before.finished;
        expect(before.matches, isNull);
        final after = engine.find(card(premiere: true), '正片');
        await after.finished;
        expect(after, same(engine.find(card(premiere: true), '正片')));
        expect(after, isNot(same(before)));
        expect(hits, greaterThan(0));
        expect(after.matches?.editions.length ?? 0, correct ? 1 : 0);
        expect(engine.find(other, '正片'), same(unrelated));
        await unrelated.finished;
      }
    },
  );
  test('genre-only card requires a unique matching IMDb media type', () async {
    for (final mode in ['movie', 'both', 'wrong', 'none']) {
      int queries = 0;
      final engine = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (uri) async {
          if (uri.host == 'v3-cinemeta.strem.io') {
            final type = uri.pathSegments[1];
            if (mode == 'both' || mode == 'wrong' || mode == type)
              return {
                'meta': {
                  'id': mode == 'wrong' ? 'tt9988776' : imdb,
                  'name': name,
                  'type': type,
                  'year': year,
                },
              };
            return {};
          }
          queries++;
          if (uri.host == 'therarbg.com')
            return {
              'torrents': [
                {
                  'imdb': imdb,
                  'infoHash': 'a' * 40,
                  'size': '1073741824',
                  'name': '$name $year 2160p.mkv',
                  'seeders': 2,
                },
              ],
            };
          return empty(uri);
        },
      );
      final result = engine.find(card(kind: '剧情'), '正片');
      await result.finished;
      expect(
        result.matches?.editions.length ?? 0,
        mode == 'movie' ? 1 : 0,
        reason: mode,
      );
      if (mode != 'movie') {
        expect(result.incomplete, isTrue);
        expect(queries, 0);
      }
    }
  });
  test(
    'a verified name arriving after 30 seconds can still find the edition',
    () {
      fakeAsync((clock) {
        final engine = CinemaOriginalSearch(
          identity: (_) async {
            await Future<void>.delayed(const Duration(seconds: 31));
            return const [
              CinemaDiscoveryTitle(
                id: '39876543',
                title: '玻璃天文台',
                imdbId: imdb,
                originalTitle: name,
                aliases: alias,
                year: year,
                kind: 'movie',
                identityVerified: true,
              ),
            ];
          },
          get: (uri) async {
            if (uri.host == 'torrents-csv.com' &&
                (uri.queryParameters['q'] ?? '').contains(alias))
              return {
                'torrents': [
                  {
                    'name': '$alias $year 2160p.mkv',
                    'infohash': 'a' * 40,
                    'size_bytes': '1073741824',
                    'seeders': 9,
                  },
                ],
              };
            return empty(uri);
          },
        );
        final result = engine.find(card(premiere: true, aliases: name), '正片');
        clock.elapse(const Duration(seconds: 30));
        expect(result.matches, isNull);
        clock.elapse(const Duration(seconds: 2));
        expect(result.matches?.editions.length, 1);
      });
    },
  );
}
