import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';

void main() {
  test(
    'an unnumbered drama gets dated and format-specific index searches',
    () async {
      final queries = <String>{};
      final lookup =
          CinemaOriginalSearch(
            identity: (_) async => [],
            get: (uri) async {
              final query = uri.queryParameters['q'] ?? '';
              queries.add(query);
              if (uri.host != 'api.knaben.org' || query != '南城旧事 1998 2160p') {
                return uri.host == 'api.knaben.org' ? {'hits': []} : {};
              }
              return {
                'hits': [
                  for (final (title, hash) in [
                    ('南城旧事 (1998) 第03集 2160p', 'a'),
                    ('南城旧事 (1998) 第04集 2160p', 'b'),
                    ('南城旧事 (2012) 第03集 2160p', 'c'),
                    ('南城旧事之后 (1998) 第03集 2160p', 'd'),
                    ('南城旧事 (1998) S02E03 2160p', 'e'),
                  ])
                    {
                      'title': title,
                      'hash': hash * 40,
                      'category': 'TV',
                      'bytes': 8000000000,
                      'seeders': 5,
                    },
                ],
              };
            },
          ).find(
            const CinemaTitle(
              id: 'drama',
              sourceId: 'test',
              title: '南城旧事',
              year: '1998',
              category: '国产剧',
            ),
            '第3集',
          );
      await lookup.finished;
      expect(queries, contains('南城旧事 1998 2160p'));
      expect(lookup.matches!.editions.map((e) => e.hash), ['a' * 40]);
    },
  );
}
