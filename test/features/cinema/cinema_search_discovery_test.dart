import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';
import 'package:kazumi/features/cinema/cinema_douban_access.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final FutureOr<Object> Function(RequestOptions) reply;
  final calls = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async {
    calls.add(options);
    final response = await reply(options);
    return response is ResponseBody
        ? response
        : ResponseBody.fromString(
            jsonEncode(response),
            200,
            headers: {
              'content-type': ['application/json'],
            },
          );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _claim(Object value) => {
  'mainsnak': {
    'datavalue': {'value': value},
  },
};
Map<String, dynamic> _person(String name, String english, String id) => {
  'labels': {
    'zh': {'value': name},
    'en': {'value': english},
  },
  'claims': {
    'P31': [
      _claim({'id': 'Q5'}),
    ],
    'P5284': [_claim(id)],
  },
};
Map<String, dynamic> _title(String id, {String title = '参演电影'}) => {
  'id': id,
  'title': title,
  'year': '2014',
  'type': 'movie',
  'original_title': 'Interstellar',
  'aka': ['星际启示录'],
  'rating': {'value': 9.4, 'max': 10},
  'actors': [
    {'name': '主演'},
  ],
  'genres': ['科幻'],
  'card_subtitle': '2014 / 美国 / 科幻',
};
Object _restricted() => ResponseBody.fromString(
  '',
  302,
  headers: {
    'location': ['https://sec.douban.com/captcha/'],
  },
);
CinemaSearchDiscoveryRepository _repository(
  _Adapter adapter, {
  DateTime Function()? now,
}) => CinemaSearchDiscoveryRepository(
  dio: Dio()..httpClientAdapter = adapter,
  now: now,
);

void main() {
  test(
    'crosswalk corrects an imprecise year only when supported by the catalogue',
    () async {
      for (final (cardYear, expected) in [('2004', '2004'), ('2020', '2003')]) {
        Map<String, Object> row(String date, String precision) => {
          'work': {'value': 'https://www.wikidata.org/entity/Q7654321'},
          'imdb': {'value': 'tt7654321'},
          'date': {'value': date},
          'precision': {'value': precision},
          'regional': {'value': '旧河'},
          'articleTitle': {'value': 'River Chronicle (film)'},
        };
        final adapter = _Adapter((request) {
          if (request.uri.host == 'query.wikidata.org')
            return {
              'results': {
                'bindings': [
                  row('2003-01-01T00:00:00Z', '9'),
                  row('2004-02-12T00:00:00Z', '11'),
                  row('2020-05-03T00:00:00Z', '11'),
                ],
              },
            };
          return {'search': [], 'subjects': []};
        });
        final result = await _repository(adapter).originalNames(
          '旧河',
          subject: CinemaTitle(
            id: 'entry',
            sourceId: 'archive',
            title: '旧河',
            category: '电影',
            doubanId: '9876543',
            year: cardYear,
          ),
        );
        expect(result.single.year, expected);
        expect(result.single.originalTitle, 'River Chronicle');
      }
    },
  );

  test(
    'a stable movie subject resolves while its name index is stalled',
    () async {
      final nameSearch = Completer<Object>();
      final adapter = _Adapter((request) {
        if (request.uri.host == 'www.wikidata.org') return nameSearch.future;
        if (request.path.endsWith('/movie/1234567')) {
          return {
            ..._title('1234567', title: '家乡旧河'),
            'original_title': 'Old River',
            'imdb_id': 'tt7654321',
            'year': '1979',
          };
        }
        return [];
      });
      try {
        final result = await _repository(adapter)
            .originalNames(
              '旧河',
              subject: const CinemaTitle(
                id: 'title',
                sourceId: 'archive',
                title: '旧河',
                doubanId: '1234567',
                year: '1979',
                category: '电影',
              ),
            )
            .timeout(const Duration(seconds: 1));
        expect(result.single.originalTitle, 'Old River');
        expect(result.single.metadata.imdbId, 'tt7654321');
        expect(
          adapter.calls.any(
            (request) => request.uri.host == 'www.wikidata.org',
          ),
          isTrue,
        );
      } finally {
        nameSearch.complete({'search': []});
      }
    },
  );
  test(
    'original-name cache keeps same-named remakes separate and retrieves the selected subject ID',
    () async {
      CinemaDoubanAccess.resetForTesting();
      addTearDown(CinemaDoubanAccess.resetForTesting);
      final adapter = _Adapter((r) {
        if (r.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              {'id': 'Q8'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          return {
            'entities': {
              'Q8': {
                'labels': {
                  'zh': {'value': '回声'},
                  'en': {'value': 'Echo'},
                },
                'claims': {
                  'P31': [
                    _claim({'id': 'Q11424'}),
                  ],
                  'P4529': [_claim('12341')],
                  'P577': [
                    _claim({'time': '+2014-01-01T00:00:00Z'}),
                  ],
                },
              },
            },
          };
        }
        if (r.path.endsWith('/movie/23456')) {
          return {
            ..._title('23456', title: '回声'),
            'original_title': 'The Echo',
            'year': '2024',
          };
        }
        throw StateError('Unexpected request ${r.path}');
      });
      final repo = _repository(adapter);
      CinemaTitle movie(String id, String year) => CinemaTitle(
        id: id,
        sourceId: 'library',
        title: '回声',
        doubanId: id,
        year: year,
        category: '电影',
      );
      expect(
        (await repo.originalNames(
          '回声',
          subject: movie('12341', '2014'),
        )).single.originalTitle,
        'Echo',
      );
      expect(
        (await repo.originalNames(
          '回声',
          subject: movie('23456', '2024'),
        )).single.originalTitle,
        'The Echo',
      );
      expect(
        adapter.calls.where((r) => r.path.endsWith('/movie/23456')),
        hasLength(1),
      );
    },
  );
  for (final field in ['mul', 'P1476']) {
    test(
      'original search reads a verified film name from $field without rating hydration',
      () async {
        final adapter = _Adapter((request) {
          if (request.queryParameters['action'] == 'wbsearchentities') {
            return {
              'search': [
                {'id': 'Q20856802'},
              ],
            };
          }
          if (request.queryParameters['action'] == 'wbgetentities') {
            expect(
              (request.queryParameters['languages'] as String).split('|'),
              contains('mul'),
            );
            return {
              'entities': {
                'Q20856802': {
                  'labels': {
                    'zh-cn': {'value': '爱乐之城'},
                    if (field == 'mul') 'mul': {'value': 'La La Land'},
                  },
                  'claims': {
                    'P31': [
                      _claim({'id': 'Q11424'}),
                    ],
                    'P577': [
                      _claim({'time': '+2016-08-31T00:00:00Z'}),
                    ],
                    'P4529': [_claim('25934014')],
                    if (field == 'P1476')
                      'P1476': [
                        _claim({'language': 'en', 'text': 'La La Land'}),
                      ],
                  },
                },
              },
            };
          }
          throw StateError('Unexpected request ${request.path}');
        });
        final candidate = (await _repository(
          adapter,
        ).originalNames('爱乐之城')).single;
        expect(candidate.originalTitle, 'La La Land');
        expect(candidate.identityVerified, isTrue);
        expect(adapter.calls, hasLength(2));
      },
    );
  }
  test(
    'a series-only catalogue entry supplies the exact season, root IMDb ID and episode count',
    () async {
      final parent = {
        'id': 'Q123',
        'labels': {
          'zh-cn': {'value': '长街'},
          'en': {'value': 'Long Street'},
        },
        'claims': {
          'P31': [
            _claim({'id': 'Q5398426'}),
          ],
          'P345': [_claim('tt12345678')],
          'P580': [
            _claim({'time': '+2020-08-01T00:00:00Z'}),
          ],
          'P527': [
            {
              ..._claim({'id': 'Q456'}),
              'qualifiers': {
                'P1545': [
                  {
                    'datavalue': {'value': '2'},
                  },
                ],
              },
            },
          ],
        },
      };
      final season = {
        'id': 'Q456',
        'claims': {
          'P31': [
            _claim({'id': 'Q3464665'}),
          ],
          'P179': [
            _claim({'id': 'Q123'}),
          ],
          'P345': [_claim('tt99999999')],
          'P1113': [
            _claim({'amount': '+6'}),
          ],
          'P580': [
            _claim({'time': '+2022-08-01T00:00:00Z'}),
          ],
        },
      };
      final adapter = _Adapter(
        (r) => r.queryParameters['action'] == 'wbsearchentities'
            ? {
                'search': [
                  {'id': 'Q123'},
                ],
              }
            : {
                'entities': r.queryParameters['ids'] == 'Q123'
                    ? {'Q123': parent}
                    : {'Q456': season},
              },
      );
      final repo = _repository(adapter);
      final subject = const CinemaTitle(
        id: '9',
        sourceId: 'test',
        title: '长街 第二季',
        category: '电视剧',
        year: '2022',
      );
      final result = (await repo.originalNames(
        subject.title,
        subject: subject,
      )).single;
      expect(result.imdbId, 'tt12345678');
      expect(result.episodeCount, 6);
      expect(result.seriesPremiere, '2020');
      expect(result.year, '2022');
      expect(result.originalTitle, 'Long Street Season 2');
      expect(adapter.calls.first.queryParameters['search'], '长街');
    },
  );

  test(
    'a verified season name without a Douban ID is only used for original matching',
    () async {
      final adapter = _Adapter((request) {
        if (request.path.endsWith('subject_suggest')) return [];
        if (request.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              if (request.queryParameters['search'] == '基地第二季')
                {'id': 'Q109315487'},
            ],
          };
        }
        if (request.queryParameters['action'] == 'wbgetentities') {
          return {
            'entities': {
              'Q109315487': {
                'labels': {
                  'zh': {'value': '基地第二季'},
                  'en': {'value': 'Foundation, season 2'},
                },
                'claims': {
                  'P31': [
                    _claim({'id': 'Q3464665'}),
                  ],
                  'P345': [_claim('tt12345678')],
                  'P580': [
                    _claim({'time': '+2023-07-14T00:00:00Z'}),
                  ],
                },
              },
            },
          };
        }
        throw StateError('Unexpected request ${request.path}');
      });
      final repo = _repository(adapter);
      final title = (await repo.originalNames('基地 第二季')).single;
      expect(title.originalTitle, 'Foundation, season 2');
      expect(title.imdbId, isEmpty);
      expect(title.kind, 'tv');
      expect(title.year, '2023');
      expect(title.identityVerified, isTrue);
      expect((await repo.searchForIdentity('基地 第二季')).titles, isEmpty);
      expect((await repo.search('基地第二季')).titles, isEmpty);
    },
  );
  test(
    'an undated film needs the same official title ID, type and year',
    () async {
      for (final valid in [true, false]) {
        final adapter = _Adapter((request) {
          final action = request.queryParameters['action'];
          if (action == 'wbsearchentities') return {'search': []};
          if (action == 'query') {
            expect(request.queryParameters['srsearch'], '星河 2026');
            return {
              'query': {
                'search': [
                  {'title': 'Q441'},
                ],
              },
            };
          }
          if (action == 'wbgetentities') {
            return {
              'entities': {
                'Q441': {
                  'labels': {
                    'zh': {'value': '星河！'},
                    'en': {'value': 'Bright River!'},
                  },
                  'claims': {
                    'P31': [
                      _claim({'id': 'Q11424'}),
                    ],
                    'P345': [_claim('tt12345678')],
                  },
                },
              },
            };
          }
          if (request.uri.host == 'v3.sg.media-imdb.com') {
            return {
              'd': [
                {
                  'id': valid ? 'tt12345678' : 'tt99999999',
                  'l': 'Bright River!',
                  'y': 2026,
                  'qid': 'movie',
                },
                {
                  'id': 'tt33333333',
                  'l': 'Bright River!',
                  'y': 1996,
                  'qid': 'movie',
                },
              ],
            };
          }
          return request.path.endsWith('subject_suggest') ? [] : {};
        });
        final names = await _repository(adapter).originalNames(
          '星河',
          subject: const CinemaTitle(
            id: '42',
            sourceId: 'film',
            title: '星河',
            year: '2026',
            category: '动画电影',
          ),
        );
        if (valid) {
          expect(names.single.imdbId, 'tt12345678');
          expect(names.single.originalTitle, 'Bright River!');
          expect(names.single.year, '2026');
          expect(names.single.identityVerified, isTrue);
        } else {
          expect(names.where((t) => t.identityVerified), isEmpty);
        }
      }
    },
  );
  test(
    'series and miniseries identity fallback accepts official start dates and coalesces hydration',
    () async {
      final adapter = _Adapter((r) {
        if (r.uri.host == 'movie.douban.com' || r.uri.host == 'm.douban.com') {
          return _restricted();
        }
        if (r.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              {'id': 'Q123'},
            ],
          };
        }
        return {
          'entities': {
            'Q123': {
              'labels': {
                'zh': {'value': '原名剧集'},
              },
              'claims': {
                'P4529': [_claim('12345')],
                'P31': [
                  _claim({'id': 'Q1259759'}),
                ],
                'P580': [
                  _claim({'time': '+2026-01-01T00:00:00Z'}),
                ],
              },
            },
          },
        };
      });
      final repository = _repository(adapter);
      final results = await Future.wait([
        repository.searchForIdentity('原名剧集'),
        repository.searchForIdentity('原名剧集'),
      ]);
      expect(results.first.titles.single.kind, 'tv');
      expect(results.first.titles.single.year, '2026');
      expect(results.first.titles.single.identityVerified, isTrue);
      expect(
        adapter.calls.where((r) => r.uri.host == 'm.douban.com'),
        hasLength(1),
        reason: 'Verified fallback must not rehydrate the same subject again',
      );
      final count = adapter.calls.length;
      await repository.searchForIdentity('原名剧集');
      expect(adapter.calls.length, count);
    },
  );
  test(
    'identity hydration follows the same-ID TV route and keeps login redirects blocked',
    () async {
      CinemaDoubanAccess.resetForTesting();
      addTearDown(CinemaDoubanAccess.resetForTesting);
      for (final safe in [true, false]) {
        final adapter = _Adapter((request) {
          if (request.path.endsWith('subject_suggest')) {
            return [_title('1292720')];
          }
          if (request.path.endsWith('/movie/1292720')) {
            return ResponseBody.fromString(
              '',
              301,
              headers: {
                'location': [
                  safe
                      ? 'https://m.douban.com/rexxar/api/v2/tv/1292720'
                      : 'https://accounts.douban.com/passport/login',
                ],
              },
            );
          }
          if (request.path.endsWith('/tv/1292720')) {
            return {..._title('1292720'), 'type': 'tv'};
          }
          if (request.uri.host == 'www.wikidata.org') return {'search': []};
          throw StateError('Unexpected request ${request.path}');
        });
        final result = await _repository(adapter).searchForIdentity('参演电影');
        expect(result.titles.single.identityVerified, safe);
        expect(adapter.calls.any((r) => r.path.contains('/tv/1292720')), safe);
        expect(
          adapter.calls.any((r) => r.uri.host == 'accounts.douban.com'),
          isFalse,
        );
      }
    },
  );
  test(
    'identity lookup hydrates suggestions before accepting an automatic match',
    () async {
      final adapter = _Adapter((request) {
        if (request.path.endsWith('subject_suggest')) {
          return [_title('1292720')];
        }
        if (request.path.endsWith('/movie/1292720')) return _title('1292720');
        throw StateError('Unexpected request: ${request.path}');
      });
      final repository = _repository(adapter);
      expect(
        (await repository.search('参演电影')).titles.single.identityVerified,
        false,
      );
      final result = await repository.searchForIdentity('参演电影');
      expect(result.titles.single.identityVerified, true);
      expect(result.titles.single.year, '2014');
      expect(
        adapter.calls
            .where((request) => request.path.endsWith('/movie/1292720'))
            .length,
        1,
      );
    },
  );
  setUp(CinemaDoubanAccess.resetForTesting);
  tearDown(CinemaDoubanAccess.resetForTesting);
  test(
    'captcha redirect uses independent ID mapping preserving score year and aliases',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) return _restricted();
        if (r.queryParameters['action'] == 'wbsearchentities') {
          expect(r.queryParameters['limit'], 5);
          return {
            'search': [
              {'id': 'Q13417189'},
              {'id': 'Q123'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          return {
            'entities': {
              'Q13417189': {
                'labels': {
                  'zh-hans': {'value': '星际穿越'},
                  'en': {'value': 'Interstellar'},
                },
                'aliases': {
                  'zh': [
                    {'value': '星际空间'},
                  ],
                },
                'claims': {
                  'P4529': [_claim('1889243')],
                  'P577': [
                    _claim({'time': '+2014-11-01T00:00:00Z'}),
                  ],
                },
              },
              'Q123': {
                'labels': {
                  'en': {'value': 'Interstellar album'},
                },
                'claims': {},
              },
            },
          };
        }
        expect(r.uri.host, 'm.douban.com');
        return _title('1889243', title: '星际穿越');
      });
      final result = await _repository(adapter).search('Interstellar');
      expect(result.titles.single.metadata.sourceDoubanScore, 9.4);
      expect(result.titles.single.metadata.year, '2014');
      expect(result.titles.single.metadata.aliases, contains('Interstellar'));
      expect(result.titles.single.metadata.aliases, contains('星际空间'));
      expect(result.titles.single.metadata.aliases, contains('星际启示录'));
      expect(result.titles.single.metadata.actors, '主演');
      expect(result.titles.single.metadata.area, '美国');
      expect(result.queries, ['星际穿越', '星际空间']);
      expect(adapter.calls.every((r) => r.followRedirects == false), isTrue);
      expect(adapter.calls.length, 4);
    },
  );

  test(
    'verified actor aliases normalize spaces and middle dots with cached works',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) return _restricted();
        if (r.queryParameters['action'] == 'wbsearchentities') {
          expect(r.queryParameters['search'], '杰森斯坦森');
          return {
            'search': [
              {'id': 'Q169963'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          return {
            'entities': {
              'Q169963': _person('杰森·斯坦森', 'Jason Statham', '1049484'),
            },
          };
        }
        return {
          'total': 1,
          'works': [
            {
              'roles': ['演员 (饰角色)'],
              'work': _title('12345'),
            },
          ],
        };
      });
      final repo = _repository(adapter);
      for (final query in [
        '杰森斯坦森',
        '杰森·斯坦森',
        'Jason Statham',
        'jasonstatham',
      ]) {
        final result = await repo.search(query);
        expect(result.celebrityId, '1049484');
        expect(result.people.single.matches(query), isTrue);
        expect(result.queries, isEmpty);
        expect(result.titles.single.score, 9.4);
      }
      expect(adapter.calls.length, 4);
    },
  );

  test(
    'ambiguous partial actors stay selectable without arbitrary first choice',
    () async {
      final adapter = _Adapter(
        (r) => [
          {
            'id': '10001',
            'title': '汤姆·汉克斯',
            'sub_title': 'Tom Hanks',
            'type': 'celebrity',
          },
          {
            'id': '10002',
            'title': '汤姆·克鲁斯',
            'sub_title': 'Tom Cruise',
            'type': 'celebrity',
          },
        ],
      );
      final result = await _repository(adapter).search('Tom');
      expect(result.people.length, 2);
      expect(result.celebrityId, isEmpty);
      expect(result.queries, isEmpty);
      expect(result.message, contains('请选择'));
      expect(adapter.calls.length, 1);
    },
  );

  test(
    'unique exact actor among multiple candidates uses only that identity',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) {
          return [
            {
              'id': '10001',
              'title': '汤姆·汉克斯',
              'sub_title': 'Tom Hanks',
              'type': 'celebrity',
            },
            {
              'id': '10002',
              'title': '汤姆',
              'sub_title': 'Tom',
              'type': 'celebrity',
            },
          ];
        }
        expect(r.path, contains('/10001/works'));
        return {
          'total': 1,
          'works': [
            {
              'roles': ['演员'],
              'work': _title('12345'),
            },
          ],
        };
      });
      final result = await _repository(adapter).search('Tom Hanks');
      expect(result.celebrityId, '10001');
      expect(result.people.length, 2);
    },
  );

  test(
    'actor page offset counts all server rows while deduplicating acting credits',
    () async {
      final adapter = _Adapter(
        (r) => {
          'total': 8,
          'works': [
            {
              'roles': ['演员'],
              'work': _title('12345'),
            },
            {
              'roles': ['导演'],
              'work': _title('12346'),
            },
            {
              'roles': ['演员'],
              'work': _title('12345'),
            },
            {
              'roles': ['演员'],
              'work': {'id': 'bad', 'title': '坏数据'},
            },
            'malformed',
          ],
        },
      );
      final result = await _repository(adapter).actorWorks('10001', '演员');
      expect(result.titles.map((t) => t.id), ['12345']);
      expect(result.nextStart, 5);
      expect(result.hasMore, isTrue);
    },
  );

  test(
    'empty actor directory falls back once and keeps Wikidata pagination mode',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) return _restricted();
        if (r.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              {'id': 'Q2263'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          return {
            'entities': {'Q2263': _person('汤姆·汉克斯', 'Tom Hanks', '1054450')},
          };
        }
        if (r.path.endsWith('/works')) return {'total': 0, 'works': []};
        if (r.uri.host == 'query.wikidata.org') {
          final query = r.queryParameters['query'].toString();
          expect(query, contains('wdt:P161 wd:Q2263'));
          expect(query, contains('GROUP BY ?work'));
          final offset = query.contains('OFFSET 12') ? 12 : 0;
          return {
            'results': {
              'bindings': List.generate(
                offset == 0 ? 13 : 1,
                (i) => {
                  'douban': {'value': '${20000 + offset + i}'},
                  'workLabel': {'value': '作品${offset + i}'},
                  'date': {'value': '2020-01-01T00:00:00Z'},
                  'original': {'value': 'Original ${offset + i}'},
                },
              ),
            },
          };
        }
        final id = r.uri.pathSegments.last;
        return _title(id, title: '已核实 $id');
      });
      final repo = _repository(adapter);
      final first = await repo.search('Tom Hanks');
      expect(first.celebrityId, 'wikidata:Q2263');
      expect(first.titles.length, 12);
      expect(first.nextStart, 12);
      expect(first.hasMore, isTrue);
      final next = await repo.actorWorks(
        first.celebrityId,
        first.celebrityName,
        start: first.nextStart,
      );
      expect(next.titles.single.id, '20012');
      expect(next.nextStart, 13);
      expect(next.hasMore, isFalse);
      expect(adapter.calls.where((r) => r.path.endsWith('/works')).length, 1);
      expect(
        adapter.calls.where((r) => r.uri.host == 'query.wikidata.org').length,
        2,
      );
      await repo.search('汤姆汉克斯');
      expect(
        adapter.calls.where((r) => r.uri.host == 'query.wikidata.org').length,
        2,
      );
    },
  );

  test(
    'failed Wikidata works are not immediately requested twice and actor remains selectable',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) return _restricted();
        if (r.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              {'id': 'Q2263'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          return {
            'entities': {'Q2263': _person('汤姆·汉克斯', 'Tom Hanks', '1054450')},
          };
        }
        if (r.path.endsWith('/works')) return {'total': 0, 'works': []};
        return ResponseBody.fromString('', 503);
      });
      final result = await _repository(adapter).search('Tom Hanks');
      expect(result.people.single.id, '1054450');
      expect(result.message, contains('暂时无法'));
      expect(
        adapter.calls.where((r) => r.uri.host == 'query.wikidata.org').length,
        1,
      );
    },
  );

  test(
    'empty results expire quickly and restricted suggest is not hammered',
    () async {
      var now = DateTime(2026);
      final adapter = _Adapter(
        (r) =>
            r.path.endsWith('subject_suggest') ? _restricted() : {'search': []},
      );
      final repo = _repository(adapter, now: () => now);
      await repo.search('Unlisted');
      await repo.search('UNLISTED');
      expect(adapter.calls.length, 2);
      now = now.add(const Duration(seconds: 31));
      await repo.search('Unlisted');
      expect(adapter.calls.length, 3);
      expect(
        adapter.calls.where((r) => r.path.endsWith('subject_suggest')).length,
        1,
      );
    },
  );

  test('cancellation never triggers external fallback', () async {
    final token = CancelToken();
    final adapter = _Adapter((r) {
      token.cancel();
      throw token.cancelError!;
    });
    await expectLater(
      _repository(adapter).search('Tom Hanks', cancelToken: token),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(adapter.calls.length, 1);
  });

  test(
    'invalid actor IDs and out of range cursors never issue requests',
    () async {
      final adapter = _Adapter((r) => {});
      final repo = _repository(adapter);
      await expectLater(
        repo.actorWorks('Q1 UNION', 'bad'),
        throwsFormatException,
      );
      await expectLater(
        repo.actorWorks('123', 'bad', start: -1),
        throwsFormatException,
      );
      expect(adapter.calls, isEmpty);
    },
  );

  test(
    'identity assurance rejects ambiguous mappings and unknown types',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) return _restricted();
        if (r.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              {'id': 'Q1'},
              {'id': 'Q2'},
              {'id': 'Q3'},
              {'id': 'Q4'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          Map<String, dynamic> entity(
            String name,
            List<String> ids,
            String type,
          ) => {
            'labels': {
              'zh': {'value': name},
            },
            'claims': {
              'P4529': ids.map(_claim).toList(),
              'P31': [
                _claim({'id': type}),
              ],
              'P577': [
                _claim({'time': '+2020-01-01T00:00:00Z'}),
              ],
            },
          };
          return {
            'entities': {
              'Q1': entity('歧义', ['12345', '12346'], 'Q11424'),
              'Q2': entity('未知类型', ['12347'], 'Q999'),
              'Q3': entity('第二季', ['12348'], 'Q3464665'),
              'Q4': entity('明确电影', ['12349'], 'Q11424'),
            },
          };
        }
        return ResponseBody.fromString('', 403);
      });
      final result = await _repository(adapter).search('候选');
      expect(result.titles.map((t) => t.id), ['12347', '12348', '12349']);
      expect(result.titles.first.kind, isEmpty);
      expect(result.titles.first.metadata.category, isEmpty);
      expect(result.titles.first.identityVerified, isFalse);
      expect(result.titles[1].kind, 'tv');
      expect(result.titles[1].identityVerified, isTrue);
      expect(result.titles[2].kind, 'movie');
      expect(result.titles[2].identityVerified, isTrue);
    },
  );

  test(
    'ambiguous celebrity mapping keeps Wikidata identity instead of choosing first Douban ID',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) return _restricted();
        if (r.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              {'id': 'Q2263'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          final person = _person('汤姆·汉克斯', 'Tom Hanks', '1054450');
          (person['claims'] as Map)['P5284'] = [
            _claim('1054450'),
            _claim('1054451'),
          ];
          return {
            'entities': {'Q2263': person},
          };
        }
        expect(r.uri.host, 'query.wikidata.org');
        return {
          'results': {'bindings': []},
        };
      });
      final result = await _repository(adapter).search('Tom Hanks');
      expect(result.people.single.id, 'wikidata:Q2263');
      expect(result.celebrityId, 'wikidata:Q2263');
      expect(
        adapter.calls.where((r) => r.path.contains('/celebrity/')),
        isEmpty,
      );
    },
  );

  test(
    'actor fallback preserves known TV types and leaves unknown types unclassified',
    () async {
      final adapter = _Adapter((r) {
        if (r.uri.host == 'query.wikidata.org') {
          expect(
            r.queryParameters['query'],
            contains('COUNT(DISTINCT ?subject) = 1'),
          );
          return {
            'results': {
              'bindings': [
                {
                  'douban': {'value': '12345'},
                  'workLabel': {'value': '第二季'},
                  'types': {'value': 'http://www.wikidata.org/entity/Q3464665'},
                },
                {
                  'douban': {'value': '12346'},
                  'workLabel': {'value': '未知'},
                  'types': {'value': 'http://www.wikidata.org/entity/Q999'},
                },
              ],
            },
          };
        }
        return ResponseBody.fromString('', 403);
      });
      final result = await _repository(
        adapter,
      ).actorWorks('wikidata:Q2263', '汤姆');
      expect(result.titles.first.kind, 'tv');
      expect(result.titles.last.kind, isEmpty);
      expect(result.titles.every((t) => !t.identityVerified), isTrue);
    },
  );

  test(
    'only exact subject metadata with type and year sets official identity assurance',
    () {
      expect(
        CinemaDiscoveryTitle.parse(_title('12345'))!.identityVerified,
        isFalse,
      );
      expect(
        CinemaDiscoveryTitle.parse(
          _title('12345'),
          verifyIdentity: true,
        )!.identityVerified,
        isTrue,
      );
      expect(
        CinemaDiscoveryTitle.parse({
          ..._title('12345'),
          'year': '',
          'card_subtitle': '',
        }, verifyIdentity: true)!.identityVerified,
        isFalse,
      );
      expect(
        CinemaDiscoveryTitle.parse({
          ..._title('12345'),
          'type': 'unknown',
        }, verifyIdentity: true)!.identityVerified,
        isFalse,
      );
    },
  );

  test(
    'subject rate limiting stops remaining hydration and retains public works',
    () async {
      final adapter = _Adapter((r) {
        if (r.uri.host == 'query.wikidata.org') {
          return {
            'results': {
              'bindings': List.generate(
                12,
                (i) => {
                  'douban': {'value': '${30000 + i}'},
                  'workLabel': {'value': '作品$i'},
                  'date': {'value': '2020-01-01T00:00:00Z'},
                  'types': {'value': 'http://www.wikidata.org/entity/Q11424'},
                },
              ),
            },
          };
        }
        return ResponseBody.fromString(
          jsonEncode({'code': 1309, 'msg': 'subject_ip_rate_limit'}),
          400,
          headers: {
            'content-type': ['application/json'],
          },
        );
      });
      final repo = _repository(adapter);
      final result = await repo.actorWorks('wikidata:Q2263', '汤姆');
      expect(result.titles.length, 12);
      expect(result.titles.every((t) => t.score == null), isTrue);
      expect(result.message, contains('评分将在稍后重试'));
      expect(
        adapter.calls.where((r) => r.uri.host == 'm.douban.com').length,
        lessThanOrEqualTo(2),
      );
      final before = adapter.calls.length;
      await repo.actorWorks('wikidata:Q2263', '汤姆', start: 12);
      expect(adapter.calls.length, before + 1); // Only a new public works page.
    },
  );

  test(
    'failed known actor alias results use a short cache instead of retrying on each render',
    () async {
      var now = DateTime(2026);
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) {
          return [
            {
              'id': '1049484',
              'title': '杰森·斯坦森',
              'sub_title': 'Jason Statham',
              'type': 'celebrity',
            },
          ];
        }
        return ResponseBody.fromString('', 503);
      });
      final repo = _repository(adapter, now: () => now);
      await repo.search('Jason Statham');
      await repo.search('杰森斯坦森');
      final before = adapter.calls.length;
      await repo.search('杰森·斯坦森');
      expect(adapter.calls.length, before);
      now = now.add(const Duration(seconds: 31));
      await repo.search('杰森斯坦森');
      expect(adapter.calls.length, before + 1);
    },
  );

  test(
    'search respects cooldown from another caller while actor directory remains independent',
    () async {
      CinemaDoubanAccess.noteResponse(400, {'code': 1309});
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) return _restricted();
        if (r.queryParameters['action'] == 'wbsearchentities') {
          return {
            'search': [
              {'id': 'Q1'},
            ],
          };
        }
        if (r.queryParameters['action'] == 'wbgetentities') {
          return {
            'entities': {
              'Q1': {
                'labels': {
                  'zh': {'value': '星际穿越'},
                  'en': {'value': 'Interstellar'},
                },
                'claims': {
                  'P4529': [_claim('1889243')],
                  'P31': [
                    _claim({'id': 'Q11424'}),
                  ],
                  'P577': [
                    _claim({'time': '+2014-01-01T00:00:00Z'}),
                  ],
                },
              },
            },
          };
        }
        expect(r.path, contains('/celebrity/1049484/works'));
        return {
          'total': 1,
          'works': [
            {
              'roles': ['演员'],
              'work': _title('12345'),
            },
          ],
        };
      });
      final result = await _repository(adapter).search('Interstellar');
      expect(result.titles.single.id, '1889243');
      expect(result.message, contains('评分将在稍后重试'));
      final works = await _repository(adapter).actorWorks('1049484', '杰森·斯坦森');
      expect(works.titles.single.score, 9.4);
      expect(
        adapter.calls.where((r) => r.path.contains('/api/v2/movie/')),
        isEmpty,
      );
    },
  );

  test(
    'ratings retain their ten point scale and reject wrong scale or nonfinite values',
    () {
      for (final rating in [
        {'value': 11},
        {'value': 'NaN'},
        {'value': 4, 'max': 5},
      ]) {
        expect(
          CinemaDiscoveryTitle.parse({
            ..._title('12345'),
            'rating': rating,
          })!.metadata.sourceDoubanScore,
          isNull,
        );
      }
      expect(
        CinemaDiscoveryTitle.parse(_title('12345'))!.metadata.sourceDoubanScore,
        9.4,
      );
    },
  );
  test(
    'punctuation-distinct movie names keep separate query cache entries',
    () async {
      final adapter = _Adapter((r) {
        final query = r.queryParameters['q'];
        expect(r.path, endsWith('subject_suggest'));
        return [
          {
            'id': query == 'A-B' ? '12345' : '12346',
            'title': query,
            'type': 'movie',
            'year': '2020',
          },
        ];
      });
      final repository = _repository(adapter);
      expect((await repository.search('A-B')).titles.single.id, '12345');
      expect((await repository.search('AB')).titles.single.id, '12346');
      expect((await repository.search('a-b')).titles.single.id, '12345');
      expect((await repository.search('ab')).titles.single.id, '12346');
      expect(adapter.calls.length, 2);
    },
  );
  const suggestion = {
    'type': 'movie',
    'episode': '26',
    'title': '三口之家',
    'sub_title': '3人家族',
    'year': '1968',
    'id': '3821075',
  };
  const subject = {
    'type': 'tv',
    'title': '三口之家',
    'year': '1968',
    'id': '3821075',
    'original_title': '3人家族',
    'aka': ['佳偶天成，三人家族', '三口之家'],
    'episodes_count': 26,
    'rating': {'max': 10, 'value': 8.9},
    'card_subtitle': '1968 / 日本 / 爱情',
  };
  test(
    'interactive discovery enriches a dated series and rejects namesake movie and remake alias hits',
    () async {
      final adapter = _Adapter((r) {
        if (r.path.endsWith('subject_suggest')) {
          return [
            {'type': 'movie', 'title': '三口之家', 'year': '2024', 'id': '2345678'},
            suggestion,
          ];
        }
        expect(r.path, endsWith('/tv/3821075'));
        return subject;
      });
      final repo = _repository(adapter);
      final previews = <CinemaSearchDiscovery>[];
      final result = await repo.searchCatalog('三口之家', onPreview: previews.add);
      expect(previews.single.titles.last.kind, 'tv');
      expect(previews.single.titles.last.identityVerified, isFalse);
      expect(result.titles.last.identityVerified, isTrue);
      expect(result.titles.last.episodeCount, 26);
      expect(result.titles.last.metadata.sourceDoubanScore, 8.9);
      expect(result.titles.last.metadata.routes, isEmpty);
      expect(result.queries, ['3人家族', '佳偶天成', '三人家族']);
      CinemaTitle edition(
        String id,
        String year,
        String kind, [
        String subject = '',
      ]) => CinemaTitle(
        id: id,
        sourceId: 'provider',
        title: '佳偶天成',
        year: year,
        category: kind,
        doubanId: subject,
      );
      final rows = result.matchingAlternatives(
        [
          edition('1', '1968', '日本剧', '3821075'),
          edition('2', '1968', '喜剧片'),
          edition('3', '2026', '国产剧'),
          edition('4', '1968', '日本剧', '7654321'),
        ],
        '三口之家',
        '佳偶天成',
      );
      expect(rows.map((row) => row.id), ['1']);
      final unlinked = edition('5', '1968', '日本剧');
      expect(result.matchingAlternatives([unlinked], '三口之家', '佳偶天成'), [
        unlinked,
      ]);
      expect(
        result.matchingAlternatives(
          [unlinked, edition('6', '1968', '日本剧', '7654321')],
          '三口之家',
          '佳偶天成',
        ),
        isEmpty,
      );
      await repo.searchCatalog('三口之家');
      expect(adapter.calls, hasLength(2));
    },
  );
  test(
    'empty successful suggestions use typed public subjects and verify regional names',
    () async {
      for (final query in ['三口之家', '3人家族', '三人家族', '三口之家 1968']) {
        final adapter = _Adapter((r) {
          if (r.path.endsWith('subject_suggest')) return [];
          if (r.path.endsWith('/search')) {
            expect(r.queryParameters['q'], query);
            return {
              'contents': {
                'items': [
                  {
                    'target_type': 'tv',
                    'target': {...subject, 'id': '2222222'},
                  },
                ],
              },
              'subjects': {
                'items': [
                  {
                    'target_type': 'movie',
                    'target': {...subject, 'id': '3333333'},
                  },
                  {
                    'target_type': 'tv',
                    'target': {
                      'title': '三口之家',
                      'id': '3821075',
                      'year': '1968',
                    },
                  },
                ],
              },
            };
          }
          expect(r.path, endsWith('/tv/3821075'));
          return subject;
        });
        final result = await _repository(adapter).searchCatalog(query);
        expect(result.titles.single.id, '3821075');
        expect(result.titles.single.identityVerified, isTrue);
        expect(result.queries, isNot(contains(query)));
      }
    },
  );
  test(
    'a recent chart match survives a blocked suggestions service and expires',
    () async {
      var clock = DateTime(2026, 12, 24);
      CinemaDoubanAccess.rememberFeedSubject({
        ...subject,
        'card': 'subject',
      }, now: clock);
      CinemaDoubanAccess.noteResponse(400, {'code': 1309}, now: clock);
      final adapter = _Adapter(
        (r) =>
            r.path.endsWith('subject_suggest') ? _restricted() : {'search': []},
      );
      final repo = _repository(adapter, now: () => clock);
      final result = await repo.searchCatalog('三人家族');
      expect(result.titles.single.score, 8.9);
      expect(result.titles.single.metadata.routes, isEmpty);
      expect(adapter.calls.any((r) => r.uri.host == 'm.douban.com'), isFalse);
      clock = clock.add(const Duration(minutes: 16));
      expect((await repo.searchCatalog('三人家族')).titles, isEmpty);
    },
  );
  test(
    'a conflicting TV detail cannot overwrite the exact suggestion',
    () async {
      for (final invalid in [
        {'id': '9999999'},
        {'type': 'movie'},
        {'year': '2025'},
        {'title': '无关作品', 'original_title': '', 'aka': []},
      ]) {
        final adapter = _Adapter(
          (r) => r.path.endsWith('subject_suggest')
              ? [suggestion]
              : {...subject, ...invalid},
        );
        final result = await _repository(adapter).searchCatalog('三口之家');
        expect(result.titles.single.score, isNull);
        expect(result.titles.single.identityVerified, isFalse);
        expect(result.queries, ['3人家族']);
      }
    },
  );
}
