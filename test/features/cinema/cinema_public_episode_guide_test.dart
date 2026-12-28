import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_public_episode_guide.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';

import 'cinema_live_proxy.dart';

const _series = CinemaTitle(
  id: '3134486',
  sourceId: 'douban-discovery',
  doubanId: '3134486',
  title: '神勇斗士',
  aliases: 'The Champions / 谍海传奇(台)',
  year: '1968',
  category: '剧集',
);
const _sample = '《神勇斗士》- The Beginning';
const _show = {'id': 11330, 'name': 'The Champions', 'premiered': '1968-09-25'};
const _pilot = {
  'season': 1,
  'number': 1,
  'airdate': '1968-09-25',
  'name': 'The Beginning',
  'runtime': 50,
  'type': 'regular',
};
const _episode = {
  'season': 1,
  'number': 30,
  'airdate': '1969-04-30',
  'name': 'Autokill',
  'runtime': 50,
  'type': 'regular',
};

http.Response _json(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

void main() {
  test(
    'only identified, safe public series with a separate episode name',
    () async {
      expect(cinemaMayHavePublicEpisode(_series, _sample), isTrue);
      for (final work in [
        _series.copyWith(doubanId: '1'),
        _series.copyWith(doubanId: ''),
        _series.copyWith(category: '电影'),
        _series.copyWith(aliases: 'file:///private/Film'),
        const CinemaTitle(
          sourceId: 'douban-discovery',
          doubanId: '30008',
          id: '30008',
          category: '剧集',
          year: '1968',
          title: 'https://example.test/a',
        ),
        _series.copyWith(year: ''),
      ]) {
        expect(cinemaMayHavePublicEpisode(work, _sample), isFalse);
        expect(
          await CinemaPublicEpisodeGuide.lookup(
            work,
            client: MockClient((_) async => fail('unexpected request')),
          ),
          isNull,
        );
      }
      for (final text in [
        '神勇斗士',
        '神勇斗士归来 - The Beginning',
        '神勇斗士 - The Beginning 剪辑',
        '神勇斗士 - 30',
        '神勇斗士 第二季 The Beginning',
      ]) {
        expect(
          cinemaMayHavePublicEpisode(_series, text),
          isFalse,
          reason: text,
        );
      }
    },
  );

  test(
    'full series and title match real episode numbers regardless of runtime',
    () async {
      final calls = <String>[];
      final guide = await CinemaPublicEpisodeGuide.lookup(
        _series,
        client: MockClient((req) async {
          final url = req.url;
          calls.add(url.path);
          expect(url.host, 'api.tvmaze.com');
          expect(url.scheme, 'https');
          expect(req.headers.containsKey('Cookie'), isFalse);
          if (url.path == '/search/shows') {
            expect(url.queryParameters, {'q': 'The Champions'});
            return _json([
              {
                'show': {..._show, 'id': 23, 'premiered': '2018-09-25'},
              },
              {'show': _show},
            ]);
          }
          return _json([
            _pilot,
            _episode,
            {
              ..._episode,
              'number': 2,
              'type': 'special',
              'name': 'Deleted Scenes',
            },
            {..._episode, 'number': 3, 'name': 'The Repeat'},
            {..._episode, 'number': 4, 'name': 'The Repeat'},
          ]);
        }),
      );
      expect(calls, ['/search/shows', '/shows/11330/episodes']);
      expect(guide!.match(title: _sample), 1);
      expect(guide.match(title: 'THE CHAMPIONS S01E30 — Autokill'), 30);
      for (final title in [
        '神勇斗士 30集',
        '神勇斗士 S02E01 The Beginning',
        '神勇斗士 - The Beginning Part Two',
        '神勇斗士 第1集 Autokill',
        '神勇斗士 The Repeat',
        '神勇斗士 Deleted Scenes',
        '神勇斗士归来 - The Beginning',
      ]) {
        expect(guide.match(title: title), isNull, reason: title);
      }
    },
  );

  test(
    'IMDb binds correct season, duplicate names need explicit season',
    () async {
      const card = CinemaTitle(
        sourceId: 'douban-discovery',
        doubanId: '77777',
        id: '77777',
        category: '剧集',
        title: '昨日旅人 第二季',
        aliases: 'The Traveller',
        imdbId: 'tt1234567',
        year: '1971',
      );
      final guide = await CinemaPublicEpisodeGuide.lookup(
        card,
        client: MockClient((req) async {
          if (req.url.path == '/lookup/shows') {
            expect(req.url.queryParameters, {'imdb': 'tt1234567'});
            return http.Response(
              '',
              301,
              headers: {'location': 'https://api.tvmaze.com/shows/505'},
            );
          }
          expect(
            req.url.toString(),
            'https://api.tvmaze.com/shows/505?embed=episodes',
          );
          return _json({
            'id': 505,
            'name': 'The Traveller',
            'premiered': '1970-09-09',
            'externals': {'imdb': 'tt1234567'},
            '_embedded': {
              'episodes': [
                {..._pilot, 'name': 'Back Home', 'airdate': '1970-09-09'},
                {
                  ..._pilot,
                  'season': 2,
                  'name': 'Second Dawn',
                  'airdate': '1971-06-09',
                },
                {
                  ..._pilot,
                  'season': 2,
                  'number': 4,
                  'name': 'Back Home',
                  'airdate': '1971-07-01',
                },
              ],
            },
          });
        }),
      );
      expect(guide!.match(title: '昨日旅人 - Back Home'), isNull);
      expect(guide.match(title: '昨日旅人 第二季 - Back Home'), 4);
      expect(guide.match(title: '昨日旅人 第一季 - Back Home'), isNull);
    },
  );

  test(
    'ambiguous works, wrong premiere, conflicting IMDb and unrelated redirects fail closed',
    () async {
      final byId = _series.copyWith(imdbId: 'tt0062551');
      for (final (work, response) in [
        (
          _series,
          _json([
            {'show': _show},
            {
              'show': {..._show, 'id': 68},
            },
          ]),
        ),
        (
          _series,
          _json([
            {
              'show': {..._show, 'premiered': '2018-01-01'},
            },
          ]),
        ),
        (
          byId,
          _json({
            ..._show,
            'externals': {'imdb': 'tt1234567'},
          }),
        ),
        (
          byId,
          http.Response(
            '',
            301,
            headers: {'location': 'https://not.example/shows/11330'},
          ),
        ),
      ]) {
        var count = 0;
        expect(
          await CinemaPublicEpisodeGuide.lookup(
            work,
            client: MockClient((_) async {
              count++;
              return response;
            }),
          ),
          isNull,
        );
        expect(count, 1);
      }
    },
  );

  test(
    'cancellation while reading the search prevents episode requests',
    () async {
      final stop = Completer<void>();
      var requests = 0;
      final guide = await CinemaPublicEpisodeGuide.lookup(
        _series,
        client: MockClient((req) async {
          requests++;
          stop.complete();
          return _json([
            {'show': _show},
          ]);
        }),
        abortTrigger: stop.future,
      );
      expect(guide, isNull);
      expect(requests, 1);
    },
  );

  test(
    'an unmapped IMDb can use an unambiguous original title and year',
    () async {
      final response = await CinemaPublicEpisodeGuide.lookup(
        _series.copyWith(imdbId: 'tt0062551'),
        client: MockClient((req) async {
          switch (req.url.path) {
            case '/lookup/shows':
              return http.Response('', 404);
            case '/search/shows':
              return _json([
                {'show': _show},
              ]);
            case '/shows/11330/episodes':
              return _json([_pilot]);
            default:
              fail('unexpected guide URL');
          }
        }),
      );
      expect(response?.match(title: _sample), 1);
    },
  );

  test('live TVmaze name, IMDb and episode directory verification', () async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    await useLiveSystemProxy();
    final client = IOClient(
      HttpClient()..findProxy = MacOSSystemProxy.findProxy,
    );
    addTearDown(client.close);
    for (final work in [_series, _series.copyWith(imdbId: 'tt0062551')]) {
      final guide = await CinemaPublicEpisodeGuide.lookup(work, client: client);
      expect(
        guide,
        isNotNull,
        reason: 'TVmaze lookup with IMDb=${work.imdbId}',
      );
      expect(guide!.match(title: _sample), 1);
      expect(guide.match(title: 'The Champions - Autokill'), 30);
      stdout.writeln(
        'TVMAZE public guide ${work.imdbId.isEmpty ? 'by title' : 'by IMDb'} matched #1 / #30',
      );
    }
  }, skip: Platform.environment['NAKU_GUIDE_LIVE'] != '1');
}
