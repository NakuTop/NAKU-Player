import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_public_series.dart';

import 'package:kazumi/features/cinema/cinema_public_video_index.dart';

import 'cinema_live_proxy.dart';

const _drama = CinemaTitle(
  id: '1',
  sourceId: 'douban-discovery',
  category: '日剧',
  title: '候鸟之家',
  year: '1971',
  actors: '主演甲,主演乙',
);
const _bv = 'BV1234567890';
const _stable = 'https://www.bilibili.com/video/$_bv?cid=1';

void main() {
  _generalCases();
  _fixtures();
  _filmFixtures();
  test(
    'real single-file film lookup and MP4 validation',
    () async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      await useLiveSystemProxy();
      final service = CinemaPublicSeries();
      addTearDown(service.close);
      for (final (title, year, minutes) in [
        ('小城之春', '1948', 93),
        ('神女', '1934', 78),
      ]) {
        final result = await service.searchFilm(
          CinemaTitle(
            title: title,
            year: year,
            sourceId: 'douban-discovery',
            id: '1',
            category: '电影',
            durationText: '$minutes 分钟',
          ),
        );
        expect(result, hasLength(1), reason: title);
        final film = result.single.routes.single.episodes.single;
        expect(film.name, '正片');
        expect(isCinemaPublicVideo(film.url), isTrue);
        final playable = await resolveCinemaPublicVideo(film.url);
        expect(playable.host.endsWith('.bilivideo.com'), isTrue);
        stdout.writeln('PUBLIC_FILM $title $year single=MP4');
      }
    },
    skip: Platform.environment['NAKU_PUBLIC_FILMS_LIVE'] != '1',
    timeout: const Timeout(Duration(seconds: 40)),
  );
  test(
    'public series lookup with the local macOS proxy and real range reads',
    () async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      await useLiveSystemProxy();
      final service = CinemaPublicSeries();
      addTearDown(service.close);
      for (final (title, year, count) in [
        ('二人世界', '1970', 26),
        ('三口之家', '1968', 4),
      ]) {
        final results = await service.search(
          CinemaTitle(
            title: title,
            year: year,
            sourceId: 'douban-discovery',
            id: '1',
            category: '日剧',
          ),
        );
        expect(results, hasLength(1), reason: title);
        final episodes = results.single.routes.single.episodes;
        expect(episodes, hasLength(count));
        if (count == 4) {
          expect(episodes.map((e) => e.name), [
            '1-7',
            '8-15',
            '16-21',
            '22-26',
          ]);
        } else {
          expect(
            episodes.map((e) => e.seasonEpisode),
            List.generate(count, (i) => i + 1),
          );
        }
        for (final e in [episodes.first, episodes.last]) {
          final uri = await resolveCinemaPublicVideo(e.url);
          expect(uri.host.endsWith('.bilivideo.com'), isTrue);
        }
        stdout.writeln(
          'PUBLIC_SERIES $title $year files=$count first+last=MP4',
        );
      }
    },
    skip: Platform.environment['NAKU_PUBLIC_SERIES_LIVE'] != '1',
    timeout: const Timeout(Duration(seconds: 70)),
  );
}

typedef _Json = Map<String, dynamic>;
const _show = '【候鸟之家】(1971)';
const _file = {'url': 'https://media.bilivideo.com/stream.mp4?test=temporary'};
_Json _page(int cid, String name) => {
  'cid': cid,
  'part': name,
  'duration': 1320,
};
_Json _row(String title) => {'title': title, 'bvid': _bv};
_Json _episode(int first, {String? title}) {
  final name = title ?? '候鸟之家 (第$first集，1971)';
  return {
    'title': name,
    'bvid': first == 1 ? _bv : 'BV123456789$first',
    'cid': first,
    'page': _page(first, name),
    'arc': {'title': name, 'duration': 1320, 'videos': 1},
  };
}

class _Fixture {
  List<_Json> hits = [_row('<em>候鸟之家</em> (1971)')];
  _Json view = {
    ..._row(_show),
    'pages': [
      _page(1, '1-7'),
      _page(2, '8-15'),
      _page(3, '16-21'),
      _page(4, '22-26'),
    ],
  };
  _Json video = {
    'format': 'mp4720',
    'timelength': 1320000,
    'durl': [_file],
  };
  int playCode = 0;
  final viewCodes = <String, int>{};
  final playCodes = <String, int>{};
  int? primaryStatus;
  bool readable = true;
  final requests = <http.Request>[];
  List<_Json> Function(Uri)? searchHits;
  Object? Function(Uri)? directory;

  http.Response _api(_Json data, {int code = 0}) => http.Response.bytes(
    utf8.encode(jsonEncode({'code': code, 'data': data})),
    200,
  );
  CinemaPublicSeries setup({CinemaPublicVideoIndex? index}) {
    final service = CinemaPublicSeries(
      index: index,
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'api.tvmaze.com') {
          if (directory == null) fail('Unexpected catalogue request');
          return http.Response.bytes(
            utf8.encode(jsonEncode(directory!(request.url))),
            200,
          );
        }
        final bv = request.url.queryParameters['bvid'];
        switch (request.url.path) {
          case '/x/web-interface/wbi/search/type':
            return _api({'result': searchHits?.call(request.url) ?? hits});
          case '/x/web-interface/view':
            return _api({...view, 'bvid': bv}, code: viewCodes[bv] ?? 0);
          case '/x/player/playurl':
            return _api(video, code: playCodes[bv] ?? playCode);
          case '/stream.mp4':
            if (request.url.host == 'media.bilivideo.com' &&
                primaryStatus != null) {
              return http.Response(
                '',
                primaryStatus!,
                headers: {'location': 'https://example.com/external'},
              );
            }
            if (readable) {
              return http.Response.bytes([
                0,
                0,
                0,
                20,
                ...ascii.encode('ftypisom'),
              ], 206);
            }
            return http.Response('VPN login page', 200);
          default:
            return http.Response('not found', 404);
        }
      }),
    );
    addTearDown(service.close);
    return service;
  }
}

void _fixtures() {
  test(
    'try a same-file MP4 mirror on CDN failure but never retry a restriction',
    () async {
      for (final status in [502, 302, 403, 429]) {
        final f = _Fixture()..primaryStatus = status;
        f.video['durl'] = [
          {
            ..._file,
            'backup_url': [
              'https://mirror.bilivideo.com/stream.mp4',
              'https://example.com/stream.mp4',
            ],
          },
        ];
        final found = await f.setup().search(_drama);
        expect(f.requests.any((r) => r.url.host == 'example.com'), isFalse);
        final recovered = status == 502 || status == 302;
        expect(found.isNotEmpty, recovered);
        expect(
          f.requests.where((r) => r.url.host == 'mirror.bilivideo.com').length,
          recovered ? 1 : 0,
        );
      }
    },
  );

  test(
    'isolated numbered episodes need precise identity and runtime',
    () async {
      final show = _drama.copyWith(
        durationText: '50分钟',
        aliases: 'Birds Return',
      );
      _Fixture data(String label) => _movie(seconds: 2880)
        ..hits = [_row(label)..['duration'] = '48:00']
        ..view['title'] = label
        ..view['pages'][0]['part'] = label;
      for (final title in ['1971 Birds Return 候鸟之家 02', '1971 候鸟之家 第2集']) {
        final rows = await data(title).setup().search(show);
        expect(rows.single.routes.single.episodes.single.seasonEpisode, 2);
      }
      for (final title in [
        '候鸟之家 1971 02',
        '候鸟之家 1971 2集',
        '1971 候鸟之家 第2集 cut',
        '1971 候鸟之家 第2集 特别剪辑',
      ]) {
        expect(await data(title).setup().search(show), isEmpty, reason: title);
      }
    },
  );
  test(
    'anthology ordinal requires exact short title, independent of length',
    () async {
      const film = CinemaTitle(
        id: 'a',
        title: '从春天到冬天',
        year: '1971',
        category: '电影',
        sourceId: 'douban-discovery',
        genres: '剧情 / 短片',
        durationText: '6分53秒',
        aliases: 'Spring to Winter',
      );
      _Fixture part(String label, int seconds) => _movie(seconds: seconds)
        ..hits = [_row(label)..['duration'] = '6:53']
        ..view['title'] = label
        ..view['pages'][0]['part'] = label;
      const title = '第076集 从春天到冬天';
      expect(await part(title, 413).setup().searchFilm(film), hasLength(1));
      expect(await part(title, 403).setup().searchFilm(film), hasLength(1));
      expect(
        await part(
          '动画集[1940-1977] 148 从春天到冬天 Spring to Winter',
          413,
        ).setup().searchFilm(film),
        hasLength(1),
      );
      expect(
        await part(
          '动画集[1940-1967] 148 从春天到冬天 Spring to Winter',
          413,
        ).setup().searchFilm(film),
        isEmpty,
      );
      expect(
        await part('动画集[1940-1977] 148 从春天到冬天', 413).setup().searchFilm(film),
        isEmpty,
      );
    },
  );

  test(
    'episodic upload needs an independent, unique episode name and a full playable MP4',
    () async {
      const show = CinemaTitle(
        id: '3',
        sourceId: 'douban-discovery',
        doubanId: '1234567',
        title: '神勇斗士',
        category: '英剧',
        year: '1968',
        aliases: 'The Champions',
      );
      const label = '《神勇斗士》- The Beginning';
      _Fixture single() => _movie(seconds: 3331)
        ..hits = [_row(label)..['duration'] = '55:31']
        ..view['title'] = label
        ..view['pages'] = [_page(1, label)..['duration'] = 3331]
        ..directory = (url) {
          if (url.path == '/search/shows') {
            expect(url.queryParameters, {'q': 'The Champions'});
            return [
              {
                'show': {
                  'id': 11330,
                  'name': 'The Champions',
                  'premiered': '1968-09-25',
                },
              },
            ];
          }
          expect(url.path, '/shows/11330/episodes');
          return [
            {
              'season': 1,
              'number': 1,
              'airdate': '1968-09-25',
              'runtime': 50,
              'name': 'The Beginning',
              'type': 'regular',
            },
          ];
        };
      final f = single();
      final plays = await f.setup().search(show);
      final ep = plays.single.routes.single.episodes.single;
      expect(ep.name, '第1集');
      expect(ep.seasonEpisode, 1);
      expect(ep.url, _stable);
      expect(f.requests.where((r) => r.url.host == 'api.tvmaze.com').length, 2);
      expect(f.requests.where((r) => r.url.path.endsWith('playurl')).length, 1);
      for (final bad in [
        single()..view['title'] = '《神勇斗士》- Some Other Episode',
        single()..view['pages'][0]['part'] = '第2集',
        single()..view['rights'] = {'pay': 1},
        single()..video['timelength'] = 60000,
        single()..view['pages'][0]['duration'] = 2200,
      ]) {
        expect(await bad.setup().search(show), isEmpty);
      }
      final mixed = single()
        ..view['pages'] = [
          _page(1, '精彩片段')..['duration'] = 463,
          _page(2, 'S01E01 - The Beginning (plus audio commentary)')
            ..['duration'] = 2868,
        ]
        ..view['videos'] = 2
        ..view['duration'] = 3331
        ..video['timelength'] = 2868000;
      final selected = await mixed.setup().search(show);
      expect(
        selected.single.routes.single.episodes.single.url,
        'https://www.bilibili.com/video/$_bv?cid=2',
      );
      final direct = single()
        ..view['pages'] = mixed.view['pages']
        ..view['videos'] = 2
        ..view['duration'] = 3331
        ..video['timelength'] = 2868000;
      final limited = CinemaPublicVideoIndex()..pause();
      limited.rememberEpisodes(show, [_bv]);
      final viaIndex = await direct.setup(index: limited).search(show);
      expect(
        viaIndex.single.routes.single.episodes.single.url,
        selected.single.routes.single.episodes.single.url,
      );
      expect(
        direct.requests.where((r) => r.url.path.endsWith('/type')),
        isEmpty,
      );
      expect(
        direct.requests.where((r) => r.url.path.endsWith('/view')).length,
        1,
      );
      mixed.view['pages'][1]['part'] = 'S01E01 - Wrong episode';
      expect(await mixed.setup().search(show), isEmpty);
      final full = single()
        ..hits.add(_row('神勇斗士 1968 全集')..['bvid'] = 'BV1111111111')
        ..view['title'] = '神勇斗士 1968 全集'
        ..view['pages'] = [
          for (final n in [1, 2]) _page(n, '第$n集')..['duration'] = 3331,
        ]
        ..directory = null;
      expect(
        (await full.setup().search(show)).single.routes.single.episodes.length,
        2,
      );
      expect(
        full.requests.where((r) => r.url.host == 'api.tvmaze.com'),
        isEmpty,
      );
    },
  );

  test(
    'dated volume labels preserve grouped SxxExx ranges without crossing volumes',
    () async {
      const work = CinemaTitle(
        id: '17',
        sourceId: 'douban-discovery',
        title: '候鸟之家 第二部',
        category: '日剧',
        year: '1971',
      );
      const upload = '《候鸟之家 第二部(1971)》国语 12集全';
      final f = _Fixture()
        ..hits = [_row(upload)]
        ..view['title'] = upload
        ..view['pages'] = [
          _page(1, 'S02E01～06'),
          _page(2, 'S02E07～12'),
          _page(3, 'S03E13～18'),
        ];
      final parts = (await f.setup().search(
        work,
      )).single.routes.single.episodes;
      expect(parts.map((e) => e.name), ['S02E01~06', 'S02E07~12']);
      expect(parts.every((e) => e.seasonEpisode == null), isTrue);
      expect(await f.setup().search(_drama), isEmpty);
    },
  );
  test(
    'titles plus numbered season slugs require bilingual and ordinal evidence when undated',
    () async {
      const work = CinemaTitle(
        id: '18',
        sourceId: 'douban-discovery',
        title: '候鸟之家 第一季',
        category: '日剧',
        year: '1971',
        aliases: 'Migratory Birds Season 1',
        durationText: '22分钟',
      );
      const upload = '《候鸟之家》Migratory Birds-第一季';
      final f = _Fixture()
        ..hits = [_row(upload)..['duration'] = '66:00']
        ..view['title'] = upload
        ..view['duration'] = 3960
        ..view['videos'] = 3
        ..view['pages'] = [
          for (var i = 1; i <= 3; i++) _page(i, '《候鸟之家》Migratory Birds1-$i'),
        ];
      final episodes = (await f.setup().search(
        work,
      )).single.routes.single.episodes;
      expect(episodes.map((e) => e.seasonEpisode), [1, 2, 3]);
      expect(await f.setup().search(work.copyWith(aliases: '')), isEmpty);
      f.view['pages'][1]['part'] = '《候鸟之家》Migratory Birds2-2';
      expect(await f.setup().search(work), isEmpty);
      f.view['pages'][1]['part'] = '《候鸟之家》Migratory Birds1-2';
      f.view['pages'][1]['duration'] = 2700;
      expect(await f.setup().search(work), hasLength(1));
    },
  );
  test(
    'UGC display titles can omit ordinals but cannot override conflicts',
    () async {
      final f = _Fixture();
      f.view['pages'] = [_page(1, '第1集')];
      f.view['ugc_season'] = {
        'title': _show,
        'sections': [
          {
            'title': '正片',
            'episodes': [
              _episode(1)..['title'] = '新生活',
              _episode(2)..['title'] = '追梦',
              _episode(3)..['title'] = '第6集',
              _episode(4)..['title'] = '片尾花絮',
            ],
          },
          {
            'title': '第二季',
            'episodes': [_episode(5), _episode(6)],
          },
        ],
      };
      final result = await f.setup().search(_drama);
      expect(result.single.routes.single.episodes.map((e) => e.seasonEpisode), [
        1,
        2,
      ]);
    },
  );

  test('group ranges round trip without extra or expiring data', () async {
    final f = _Fixture();
    final service = f.setup();
    final show = (await service.search(_drama)).single;
    expect(show.id, 'bili-$_bv');
    expect(show.sourceId, cinemaDirectSource.id);
    expect(show.routes.single.name, 'B站');
    expect(jsonEncode(show.toJson()), isNot(contains('temporary')));
    final episodes = CinemaTitle.fromJson(show.toJson()).routes.single.episodes;
    expect(episodes.map((e) => e.name), ['1-7', '8-15', '16-21', '22-26']);
    expect(episodes.every((e) => e.seasonEpisode == null), isTrue);
    expect(episodes.first.url, _stable);
    expect(isCinemaPublicVideo(_stable), isTrue);
    await service.resolve(episodes.first.url);
    expect(f.requests, hasLength(4));
    expect(f.requests.first.url.queryParameters, {
      'keyword': '候鸟之家',
      'search_type': 'video',
    });
    expect(f.requests[2].url.queryParameters, {
      'bvid': _bv,
      'cid': '1',
      'qn': '64',
      'fnval': '0',
    });
    for (final request in f.requests) {
      expect(request.followRedirects, isFalse);
      expect(request.headers['cookie'], isNull);
      expect(request.headers['authorization'], isNull);
      for (final entry in cinemaPublicVideoHeaders.entries) {
        expect(request.headers[entry.key], entry.value);
      }
    }
    expect(f.requests.last.headers['range'], 'bytes=0-4095');
  });
  test(
    'UGC single episode videos ordered by metadata, extras excluded',
    () async {
      final f = _Fixture();
      f.view['pages'] = [_page(1, '第1集')];
      f.view['ugc_season'] = {
        'title': _show,
        'sections': [
          {
            'title': '正片',
            'episodes': [
              _episode(3),
              _episode(1),
              _episode(2),
              _episode(2),
              _episode(4, title: '候鸟之家 第4集 精彩混剪'),
              _episode(5, title: '月亮之家 第5集'),
              _episode(6, title: '候鸟之家 全6集 合集'),
              _episode(7)..['arc']['rights'] = {'ugc_pay': 1},
            ],
          },
        ],
      };
      final result = (await f.setup().search(_drama)).single;
      final episodes = result.routes.single.episodes;
      expect(episodes.map((e) => e.name), ['第1集', '第2集', '第3集']);
      expect(episodes.map((e) => e.seasonEpisode), [1, 2, 3]);
      expect(episodes.first.url, _stable);
      expect(f.requests, hasLength(4));
    },
  );
  test('matching credit can confirm a release without a date', () async {
    final f = _Fixture();
    f.hits = [_row('候鸟之家 (主演乙)')];
    f.view['title'] = '候鸟之家';
    f.view['desc'] = '主演甲，主演乙';
    expect(await f.setup().search(_drama), hasLength(1));
  });
  test(
    'namesakes, similar names or clips do not pass on a title fragment',
    () async {
      final f = _Fixture();
      f.hits = [
        _row('候鸟之家 1987 主演乙'),
        _row('候鸟之家'),
        _row('候鸟之家归来 1971'),
        _row('新候鸟之家 1971'),
        _row('候鸟之家 1971 花絮'),
        _row('候鸟之家 1971 预告'),
        _row('候鸟之家 1971 剧情解说'),
      ];
      expect(await f.setup().search(_drama), isEmpty);
      // Start with the yearless query, but reject every candidate
      // before any detail or media request if the evidence conflicts.
      expect(f.requests.map((r) => r.url.queryParameters['keyword']), [
        '候鸟之家',
        '候鸟之家 1971',
      ]);
      expect(
        f.requests.every((r) => r.url.path.endsWith('/search/type')),
        isTrue,
      );
      expect(
        f.requests.every((r) => !r.url.queryParameters.containsKey('duration')),
        isTrue,
      );
    },
  );
  test('private names and cancelled searches never go out', () async {
    final f = _Fixture();
    final service = f.setup();
    expect(
      await service.search(_drama.copyWith(sourceId: cinemaDirectSource.id)),
      isEmpty,
    );
    expect(await service.search(_drama, cancelled: () => true), isEmpty);
    expect(await service.search(_drama.copyWith(category: '电影')), isEmpty);
    expect(f.requests, isEmpty);
  });
  test('reject noncanonical references without fetching anything', () async {
    final f = _Fixture();
    final service = f.setup();
    for (final bad in [
      '$_stable&test=1',
      '$_stable#1',
      _stable.replaceFirst('www.', ''),
      _stable.replaceFirst('https', 'http'),
      _stable.replaceFirst('cid=1', 'cid=-1'),
    ]) {
      expect(isCinemaPublicVideo(bad), isFalse);
      await expectLater(service.resolve(bad), throwsFormatException);
    }
    expect(f.requests, isEmpty);
  });
  test(
    'reject stale cid, restricted collections, paywalls and invalid content',
    () async {
      for (final fixture in [
        _Fixture()..view['rights'] = {'ugc_pay': 1},
        _Fixture()..view['ugc_season'] = {'is_pay_season': true},
        _Fixture()..view['pages'] = [_page(1, '1-10'), _page(2, '5-8')],
        _Fixture()..playCode = -403,
        _Fixture()..video['is_preview'] = true,
        _Fixture()..video['timelength'] = 30000,
        _Fixture()..video['is_drm'] = true,
        _Fixture()..video['dash'] = {'audio': []},
        _Fixture()..video['durl'] = [_file, _file],
        _Fixture()
          ..video['durl'] = [
            {'url': 'http://media.bilivideo.com/stream.mp4'},
          ],
        _Fixture()
          ..video['durl'] = [
            {'url': 'https://notbilivideo.com/stream.mp4'},
          ],
        _Fixture()..readable = false,
      ]) {
        expect(await fixture.setup().search(_drama), isEmpty);
        if (fixture.readable) {
          expect(
            fixture.requests.any((r) => r.url.host != 'api.bilibili.com'),
            isFalse,
          );
        }
      }
      final f = _Fixture();
      await expectLater(
        f.setup().resolve('${_stable}5'),
        throwsFormatException,
      );
      expect(f.requests, hasLength(1));
    },
  );
}

const _film = CinemaTitle(
  title: '候鸟之家',
  year: '1971',
  sourceId: 'douban-discovery',
  id: '1',
  category: '电影',
  durationText: '92 分钟',
  actors: '主演甲',
);

_Fixture _movie({int seconds = 5566}) => _Fixture()
  ..view['pages'] = [_page(1, '正片')..['duration'] = seconds]
  ..video['timelength'] = seconds * 1000;

void _filmFixtures() {
  test('TV opens only the selected public section and validates each BV and CID again',() async {
    final previous=NakuDevice.isTV;
    NakuDevice.isTV=true;
    addTearDown(()=>NakuDevice.isTV=previous);
    const second='BV123456789a';
    Map<String,dynamic> segment(String bv,String label,int cid) => {
      'bvid':bv,'cid':cid,'title':label,'arc':{'videos':1,'title':label},
      'page':_page(cid,label),
    };
    final f=_movie()..view['ugc_season']={
      'sections':[
        {'episodes':[segment('BV123456789b','Other',1)]},
        {'episodes':[
          segment(_bv,'First',1), segment(second,'Second',1),
          segment(second,'Second',1),
          {...segment('BV123456789c','Paid',1),'need_pay':true},
          {...segment('BV123456789d','Mismatch',9),'cid':51},
        ]},
      ],
    };
    final service=f.setup();
    final rows=await service.titleVideos(_film);
    final item=await service.selectedVideo(rows.first);
    expect(item.routes.single.episodes.map((e)=>e.name),['First','Second']);
    final ready=await service.preparePart(item,1);
    expect(ready.routes.single.episodes[1].url,contains(second));
    expect(f.requests.where((r)=>r.url.path.endsWith('/playurl')).single.url.queryParameters['bvid'],second);
    final forged=item.copyWith(routes:[CinemaRoute(name:'B站',episodes:const [
      CinemaEpisode(name:'wrong',url:'https://www.bilibili.com/video/BV123456789x?cid=1'),
    ])]);
    await expectLater(service.preparePart(forged,0),throwsFormatException);
  });

  test(
    'a quoted anthology name can corroborate a movie under its individual episode title',
    () async {
      final film = _film.copyWith(
        aliases: '"The Book of Summer" Return of the Wild Birds',
      );
      _Fixture data(String label) => _movie(seconds: 5490)
        ..hits = [_row(label)..['duration'] = '91:30']
        ..view['title'] = label;
      expect(
        await data('候鸟之家 ReturnoftheWildBirds').setup().searchFilm(film),
        hasLength(1),
      );
      expect(
        await data('ReturnoftheWildBirds 1971').setup().searchFilm(film),
        isEmpty,
      );
      expect(
        await data('候鸟之家 Return of the Wild').setup().searchFilm(film),
        isEmpty,
      );
      expect(
        await data(
          '候鸟之家 Return of the Wild Birds 1987',
        ).setup().searchFilm(film),
        isEmpty,
      );
    },
  );

  test('short and extended cuts use identity, not length', () async {
    const short = CinemaTitle(
      id: '2',
      sourceId: 'douban-discovery',
      title: '候鸟之家',
      year: '1971',
      category: '电影',
      genres: '喜剧 / 短片',
      durationText: '7 分钟',
    );
    for (final label in ['6分53秒', 'US: 7 分钟', '德国：7 分钟']) {
      expect(
        await _movie(
          seconds: 415,
        ).setup().searchFilm(short.copyWith(durationText: label)),
        hasLength(1),
      );
    }
    final result = await _movie(seconds: 415).setup().searchFilm(short);
    expect(result.single.routes.single.episodes.single.url, _stable);
    expect(
      (await _movie(seconds: 415).setup().resolve(_stable)).host,
      'media.bilivideo.com',
    );
    expect(
      await _movie(
        seconds: 415,
      ).setup().searchFilm(short.copyWith(durationText: '92分钟')),
      hasLength(1),
    );
    expect(
      await _movie(
        seconds: 415,
      ).setup().searchFilm(_film.copyWith(durationText: '7分钟')),
      hasLength(1),
    );
    expect(await _movie(seconds: 330).setup().searchFilm(short), hasLength(1));
    final clip = _movie(seconds: 415)..view['title'] = '候鸟之家 1971 剪辑';
    expect(await clip.setup().searchFilm(short), isEmpty);
  });

  test(
    'only a complete ordered movie split within a single upload can be played',
    () async {
      _Fixture split([String last = '下集']) => _movie(seconds: 2760)
        ..view['videos'] = 2
        ..view['title'] = '【候鸟之家】(1971) 上下集'
        ..view['pages'] = [
          _page(1, '候鸟之家（上集）')..['duration'] = 2760,
          _page(2, last)..['duration'] = 2760,
        ];
      final f = split();
      final result = await f.setup().searchFilm(_film);
      expect(result.single.routes.single.episodes.single.name, '正片');
      expect(result.single.routes.single.episodes.single.url, '$_stable,2');
      expect(
        f.requests
            .where((r) => r.url.path.endsWith('playurl'))
            .map((r) => r.url.queryParameters['cid']),
        ['1', '2'],
      );
      _Fixture numbered([String last = '02.候鸟之家1971(中文字幕版)']) =>
          split(last)..view['pages'][0]['part'] = '01.候鸟之家1971(中文字幕版)';
      final pair = await numbered().setup().searchFilm(_film);
      expect(pair.single.routes.single.episodes.single.url, '$_stable,2');
      for (final bad in [
        numbered('02.另一部电影1971(中文字幕版)'),
        numbered('01.候鸟之家1971(中文字幕版)'),
        numbered('下集'),
        numbered('02.候鸟之家1971(花絮)'),
        split('上集'),
        split('第二部'),
        split('另一部电影 下集'),
        split()..view['pages'][1]['cid'] = 1,
        split()..view['pages'][1]['duration'] = 2270,
        split()..view['pages'][1]['need_pay'] = true,
        split()..view['pages'][1]['duration'] = 2700,
        split()..view['videos'] = 1,
      ]) {
        expect(await bad.setup().searchFilm(_film), isEmpty);
      }
    },
  );

  test('film search keeps one full MP4 and never sends cast or path', () async {
    final f = _movie();
    final service = f.setup();
    expect(await service.searchFilm(_drama), isEmpty);
    expect(
      await service.searchFilm(_film.copyWith(sourceId: cinemaDirectSource.id)),
      isEmpty,
    );
    expect(await service.searchFilm(_film.copyWith(year: '')), isEmpty);
    expect(f.requests, isEmpty);
    final title = (await service.searchFilm(_film)).single;
    expect(title.id, 'bili-$_bv');
    expect(title.routes.single.name, 'B站');
    expect(title.routes.single.episodes.single.name, '正片');
    expect(title.routes.single.episodes.single.url, _stable);
    expect(f.requests.first.url.queryParameters['keyword'], '候鸟之家');
    expect(f.requests.last.headers['range'], 'bytes=0-4095');
  });
  test(
    'film candidates need identity evidence and no episode labels',
    () async {
      for (final f in [
        _movie()..view['title'] = '候鸟之家',
        _movie()..view['title'] = '候鸟之家 1987',
        _movie()..view['title'] = '候鸟之家 1971 (1987)',
        _movie()..view['title'] = '候鸟之家 1971 第三季',
        _movie()..view['title'] = '候鸟之家 1971 第一集',
        _movie()..view['title'] = '候鸟之家 1971 插曲',
        _movie()..view['title'] = '候鸟之家 1971 混剪',
        _movie()..view['title'] = '候鸟之家 1971 剧情解说',
        _movie()..view['title'] = '候鸟之家 1971 预告片',
        _movie()..view['pages'][0]['part'] = '上集',
        _movie()..view['videos'] = 2,
        _movie()..view['ugc_season'] = {'ep_count': 12, 'title': '候鸟之家'},
        _movie()..view['rights'] = {'pay': 1},
        _movie()..view['pages'].add(_page(2, '第二部')),
      ]) {
        expect(await f.setup().searchFilm(_film), isEmpty);
        expect(
          f.requests.any((r) => r.url.path == '/x/player/playurl'),
          isFalse,
        );
      }
      expect(
        await _movie(
          seconds: 3000,
        ).setup().searchFilm(_drama.copyWith(category: '电影')),
        hasLength(1),
      );
      expect(
        await _movie(
          seconds: 3001,
        ).setup().searchFilm(_drama.copyWith(category: '电影')),
        hasLength(1),
      );
    },
  );
  test(
    'a missing first view and a restricted second player allow the third independent upload',
    () async {
      for (final movie in [true, false]) {
        final f = movie ? _movie() : _Fixture();
        const second = 'BV0000000002', third = 'BV0000000003';
        f.hits = [
          for (final id in [_bv, second, third]) _row(_show)..['bvid'] = id,
        ];
        f.viewCodes[_bv] = -404;
        f.playCodes[second] = -403;
        final service = f.setup();
        final result = movie
            ? await service.searchFilm(_film)
            : await service.search(_drama);
        expect(result.single.id, 'bili-$third');
        expect(
          f.requests.where((r) => r.url.path.endsWith('/view')),
          hasLength(3),
        );
        expect(
          f.requests.where((r) => r.url.host.endsWith('.bilivideo.com')),
          hasLength(1),
        );
      }
    },
  );
  test(
    'a platform block ends a lookup and cannot be retried on other uploads',
    () async {
      final f = _movie();
      f.hits.add(_row(_show)..['bvid'] = 'BV1111111111');
      f.viewCodes[_bv] = -412;
      expect(await f.setup().searchFilm(_film), isEmpty);
      expect(f.requests, hasLength(2));
    },
  );
  test(
    'a whole-lookup deadline prevents further requests after a late response',
    () async {
      final lateResponse = Completer<http.Response>();
      var count = 0;
      final service = CinemaPublicSeries(
        searchTimeout: const Duration(milliseconds: 25),
        client: MockClient((r) {
          count++;
          return lateResponse.future;
        }),
      );
      addTearDown(service.close);
      expect(
        await service.searchFilm(_film).timeout(const Duration(seconds: 1)),
        isEmpty,
      );
      lateResponse.complete(
        _Fixture()._api({
          'result': [_row(_show)],
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(count, 1);
    },
  );
}

void _generalCases() {
  test(
    'separately matched multilingual names can confirm a yearless upload',
    () async {
      const film = CinemaTitle(
        title: '美丽噤声',
        year: '1981',
        sourceId: 'douban-discovery',
        id: '5052792',
        category: '电影',
        aliases: 'Sois belle et tais-toi / Be Pretty and Shut Up!',
        durationText: '115分钟 / 110分钟(柏林电影节)',
      );
      const label =
          '【纪录/女性】德菲因·塞里格作品：美丽噤声 Be Pretty and Shut Up! Sois belle et tais-toi 小把戏字幕组';
      _Fixture data(String title, int runtime) => _movie(seconds: runtime)
        ..hits = [_row(title)..['duration'] = '110:54']
        ..view['title'] = title
        ..view['duration'] = runtime;
      final result = await data(label, 6654).setup().searchFilm(film);
      expect(result, hasLength(1));
      expect(result.single.routes.single.episodes.single.url, _stable);
      expect(
        await data(
          label,
          6654,
        ).setup().searchFilm(film.copyWith(durationText: '115分钟')),
        hasLength(1),
      );
      for (final bad in [
        '美丽噤声 美丽噤声',
        '美丽噤声 美麗噤聲',
        'Sois belle et tais-toi Sois Belle et Tais-toi',
        '美丽噤声 Be Pretty',
        '美丽噤声2 Sois belle et tais-toi',
        '美丽噤声 Sois belle et tais-toi (2001)',
        '美丽噤声 Sois belle et tais-toi 影评',
      ]) {
        expect(
          await data(bad, 6654).setup().searchFilm(film),
          isEmpty,
          reason: bad,
        );
      }
      expect(await data(label, 5760).setup().searchFilm(film), hasLength(1));
    },
  );
  test(
    'yearless series with precise declared count needs the full episode run',
    () async {
      final work = _drama.copyWith(durationText: '24 分钟(3 episodes)');
      const label = '【经典剧场】候鸟之家 3集 外语中字';
      final f = _Fixture()
        ..hits = [_row(label)..['duration'] = '23:00']
        ..view['title'] = label
        ..view['pages'] = [for (var i = 1; i <= 3; i++) _page(i, '第$i集')];
      final result = await f.setup().search(work);
      expect(result.single.routes.single.episodes, hasLength(3));
      f.view['pages'].removeLast();
      expect(await f.setup().search(work), isEmpty);
      f.view['pages'].add(_page(3, '第3集')..['duration'] = 610);
      expect(await f.setup().search(work), hasLength(1));
      f.view['pages'] = [_page(1, label)];
      expect(await f.setup().search(work), isEmpty);
    },
  );

  test(
    'catalogue slash punctuation can match an upload without the separator',
    () async {
      const movie = CinemaTitle(
        id: '9900735',
        doubanId: '9900735',
        title: '长夏：风/松林',
        year: '1971',
        sourceId: 'douban-discovery',
        category: '电影',
        durationText: '92 分钟',
      );
      final f = _movie()..hits = [_row('长夏风松林 (1971)')];
      f.view['title'] = '长夏 风 松林 (1971)';
      expect(await f.setup().searchFilm(movie), hasLength(1));
      expect(
        f.requests.first.url.queryParameters['keyword'],
        isNot(contains('/')),
      );
      expect(
        await _movie().setup().searchFilm(movie.copyWith(doubanId: '')),
        isEmpty,
      );
    },
  );
  test(
    'a yearless search can recover a dated upload without admitting a remake',
    () async {
      final fixture = _movie();
      fixture.searchHits = (u) =>
          u.queryParameters['keyword'] == '候鸟之家' ? [_row('候鸟之家 (1971)')] : [];
      expect(await fixture.setup().searchFilm(_film), hasLength(1));
      fixture.view['title'] = '候鸟之家 (2004)';
      expect(await fixture.setup().searchFilm(_film), isEmpty);
    },
  );
  test('success with a challenge pauses later searches across pages', () async {
    final index = CinemaPublicVideoIndex();
    var count = 0;
    final service = CinemaPublicSeries(
      index: index,
      client: MockClient((r) async {
        count++;
        return http.Response(
          '{"code":0,"data":{"v_voucher":"challenge"}}',
          200,
        );
      }),
    );
    addTearDown(service.close);
    expect(await service.search(_drama), isEmpty);
    expect(service.limited, isTrue);
    final next = _Fixture();
    expect(await next.setup(index: index).searchFilm(_film), isEmpty);
    expect(next.requests, isEmpty);
    expect(count, 1);
  });
  test(
    'reopened work checks public ID, title and bytes without retaining the URL',
    () async {
      final dir = await Directory.systemTemp.createTemp('public-index-');
      addTearDown(() => dir.delete(recursive: true));
      final data = File('${dir.path}/hints.json');
      CinemaPublicVideoIndex open() => CinemaPublicVideoIndex(() async => data);
      expect(await _Fixture().setup(index: open()).search(_drama), isNotEmpty);
      final stored = await data.readAsString();
      expect(stored, contains(_bv));
      for (final private in ['temporary', '候鸟之家', 'https:']) {
        expect(stored, isNot(contains(private)));
      }
      final index = open();
      expect(await index.lookup(_film, true), isNull);
      expect(await index.lookup(_drama.copyWith(year: '1988'), false), isNull);
      final hit = _Fixture()..hits = [];
      expect(await hit.setup(index: index).search(_drama), isNotEmpty);
      expect(hit.requests.first.url.path, endsWith('/view'));
      expect(hit.requests.last.url.path, '/stream.mp4');
      expect(hit.requests.any((r) => r.url.path.contains('/search/')), isFalse);
      final wrong = _Fixture()
        ..hits = []
        ..view['title'] = '候鸟之家 (1987)';
      expect(await wrong.setup(index: open()).search(_drama), isEmpty);
      expect(
        wrong.requests.any((r) => r.url.path.endsWith('/playurl')),
        isFalse,
      );
      final gone = _Fixture()
        ..hits = []
        ..readable = false;
      expect(await gone.setup(index: open()).search(_drama), isEmpty);
    },
  );

  test(
    'listing privacy and incomplete catalogue metadata do not conflict',
    () async {
      final f = _Fixture();
      final service = f.setup();
      for (final title in [
        _film.copyWith(sourceId: cinemaDirectSource.id),
        const CinemaTitle(
          id: '2',
          sourceId: 'douban-discovery',
          title: '/Users/me/Desktop/clip.mp4',
          doubanId: '123456',
        ),
        const CinemaTitle(
          id: '3',
          sourceId: 'douban-discovery',
          title: 'https://example.invalid',
          doubanId: '123456',
        ),
      ]) {
        expect(await service.titleVideos(title), isEmpty);
      }
      expect(f.requests, isEmpty);
      expect(
        await service.titleVideos(
          _film.copyWith(doubanId: '123456', year: '', category: ''),
        ),
        hasLength(1),
      );
      expect(f.requests.single.url.queryParameters['keyword'], '候鸟之家');
    },
  );
  test(
    'padded single episodes still require the right season and ordinal',
    () async {
      const label = '候鸟之家 1971 第3集';
      final drama = _drama.copyWith(durationText: '24 分钟(12集)');
      final f = _Fixture()
        ..hits = [_row(label)..['duration'] = '90:00']
        ..view['title'] = label
        ..view['pages'] = [_page(1, '第3集')..['duration'] = 5400]
        ..video['timelength'] = 5400000;
      final media = await f.setup().search(drama);
      expect(media.single.routes.first.episodes.single.seasonEpisode, 3);
      f.view['pages'][0]['part'] = '第4集';
      expect(await f.setup().search(drama), isEmpty);
    },
  );
  test(
    'the title query preserves platform order and does not resolve ten videos',
    () async {
      final f = _movie()
        ..hits = [
          for (var i = 0; i < 15; i++)
            {
              ..._row('<em>候鸟之家</em> $i'),
              'bvid': 'BV${i.toString().padLeft(10, '0')}',
              'author': '上传者',
              'duration': i == 1 ? '183:20' : '0:15',
              if (i == 6) 'need_pay': true,
            },
        ];
      final service = f.setup();
      final rows = await service.titleVideos(_film);
      expect(rows.map((r) => r.rank), List.generate(10, (i) => i + 1));
      expect(rows[1].seconds, 11000);
      expect(rows[0].title, '候鸟之家 0');
      expect(rows.last.title, '候鸟之家 9');
      expect(rows[6].restricted, isTrue);
      await expectLater(service.selectedVideo(rows[6]), throwsFormatException);
      expect(f.requests.single.url.queryParameters, {
        'search_type': 'video',
        'keyword': '候鸟之家',
      });
      final video = await service.selectedVideo(rows.last);
      expect(video.id, 'bili-upload-${rows.last.bv}');
      expect(video.doubanId, isEmpty);
      expect(f.requests, hasLength(2));
      final ready = await service.preparePart(video, 0);
      expect(ready.routes.first.episodes.single.url, contains(rows.last.bv));
      expect(
        f.requests.where((r) => r.url.path.endsWith('/view')),
        hasLength(1),
      );
    },
  );
  test(
    'catalogue and listing lengths do not suppress a verified full upload',
    () async {
      for (final length in [1600, 5687, 15500]) {
        final f = _movie(seconds: length)
          ..hits = [_row('候鸟之家 原版全场 主演甲')..['duration'] = '255:09']
          ..view['title'] = '候鸟之家 原版全场 主演甲';
        final service = f.setup();
        await service.titleVideos(_film);
        expect(await service.searchFilm(_film), hasLength(1));
        expect(
          f.requests.where((r) => r.url.path.endsWith('/type')),
          hasLength(1),
        );
        expect(
          f.requests.first.url.queryParameters.containsKey('duration'),
          isFalse,
        );
      }
    },
  );
  test(
    'director and full upload take precedence over part one and a namesake',
    () async {
      final f = _movie(seconds: 5687);
      const label = '【日本舞台剧】《候鸟之家》（わが家）原版全场 | 导演乙';
      f.hits = [
        _row('《候鸟之家》 导演乙 part1')..['bvid'] = 'BV0000000001',
        _row(label)..['duration'] = '94:47',
        _row('候鸟之家 (2019)')..['bvid'] = 'BV0000000003',
      ];
      f.view['title'] = label;
      final film = _film.copyWith(
        durationText: '84分钟',
        aliases: 'わが家',
        director: '导演乙',
      );
      final media = await f.setup().searchFilm(film);
      expect(media.single.routes.first.episodes.single.url, _stable);
      expect(
        f.requests.where((r) => r.url.path.endsWith('/view')),
        hasLength(1),
      );
    },
  );
  test(
    'fallback query uses only nonprivate aliases and recovers punctuation variants',
    () async {
      final f = _movie();
      f.searchHits = (u) => u.queryParameters['keyword'] == 'Birds Return 1971'
          ? [_row('Birds.Return (1971)')]
          : [];
      f.view['title'] = 'Birds - Return 1971';
      final result = await f.setup().searchFilm(
        _film.copyWith(
          aliases:
              'file:///Users/private/video.mp4 / access_token=private / Birds Return / 归雁（台）',
        ),
      );
      expect(result, hasLength(1));
      expect(
        f.requests
            .where((r) => r.url.path.endsWith('/type'))
            .map((r) => r.url.queryParameters['keyword']),
        ['候鸟之家', '候鸟之家 1971', 'Birds Return', '归雁', 'Birds Return 1971'],
      );
      for (final r in f.requests) {
        expect(r.url.toString(), isNot(contains('private')));
      }
    },
  );
  test(
    'a known original premiere takes precedence only on matching IMDb identity',
    () async {
      final f = _movie();
      final work = _film.copyWith(
        year: '1999',
        imdbId: 'tt23456789',
        originalReference: const CinemaOriginalReference(
          imdbId: 'tt23456789',
          premiere: '1971',
        ),
      );
      expect(await f.setup().searchFilm(work), hasLength(1));
      expect(f.requests.first.url.queryParameters['keyword'], '候鸟之家');
      expect(
        await _movie().setup().searchFilm(work.copyWith(imdbId: 'tt7654321')),
        isEmpty,
      );
    },
  );
  test(
    'titles containing a year retain release and edition boundaries',
    () async {
      const movie = CinemaTitle(
        id: '42',
        sourceId: 'douban-discovery',
        title: '2099：星海',
        year: '1971',
        category: '电影',
      );
      final f = _movie()..hits = [_row('《2099星海》(1971)')];
      f.view['title'] = '2099:星海 (1971)';
      expect(await f.setup().searchFilm(movie), hasLength(1));
      f.view['title'] = '2099:星海 (1978)';
      expect(await f.setup().searchFilm(movie), isEmpty);
    },
  );
  test(
    'full description can establish a year, but never an unrelated date',
    () async {
      for (final (desc, ok) in [
        ('该片于1971年3月首映。', true),
        ('主演甲，导演乙', true),
        ('该片1973年上映，主演甲。', false),
        ('主演生于1971年', false),
        ('全集', false),
      ]) {
        final f = _movie();
        f.hits = [_row('候鸟之家')..['duration'] = '92:46'];
        f.view['title'] = '候鸟之家';
        f.view['desc'] = desc;
        f.view['duration'] = 5566;
        expect(
          await f.setup().searchFilm(_film),
          ok ? isNotEmpty : isEmpty,
          reason: desc,
        );
      }
    },
  );
  test('a verified film need not match any catalogue runtime', () async {
    final f = _movie(seconds: 2710);
    expect(
      await f.setup().searchFilm(_film.copyWith(durationText: '45 分钟')),
      hasLength(1),
    );
    expect(
      await f.setup().searchFilm(_film.copyWith(durationText: '')),
      hasLength(1),
    );
    expect(
      await f.setup().searchFilm(_film.copyWith(durationText: '20 分钟')),
      hasLength(1),
    );
  });
  test(
    'season labels, titles on episodes and full-width digits survive without extras',
    () async {
      const show = CinemaTitle(
        id: '2',
        sourceId: 'douban-discovery',
        title: '候鸟之家 第二季',
        category: '日剧',
        year: '1971',
      );
      final f = _Fixture();
      f.hits = [_row('候鸟之家 第2季 1971')];
      f.view['title'] = '【候鸟之家】S02 1971';
      f.view['pages'] = [
        _page(1, '01.春天'),
        _page(2, '０２第二日'),
        _page(3, '第三话 雨'),
        _page(4, 'S02E04 漫长的梦'),
        _page(5, '第五话 版权问题暂不能播放'),
        _page(6, 'S03E06 重逢'),
        _page(7, '第七集 片段'),
      ];
      final outcome = (await f.setup().search(show)).single;
      expect(outcome.routes.single.episodes.map((e) => e.seasonEpisode), [
        1,
        2,
        3,
        4,
      ]);
      f.view['title'] = '候鸟之家 第一季 1971';
      expect(await f.setup().search(show), isEmpty);
      f.view['title'] = '候鸟之家 1971';
      expect(await f.setup().search(show), isEmpty);
    },
  );
  test(
    'platform challenge or throttle never triggers a second query',
    () async {
      for (final code in [403, 412, 429]) {
        var calls = 0;
        final api = CinemaPublicSeries(
          client: MockClient((_) async {
            calls++;
            return http.Response('blocked', code);
          }),
        );
        addTearDown(api.close);
        expect(await api.searchFilm(_film), isEmpty);
        expect(calls, 1);
      }
    },
  );

  test(
    'public films and series resolve across catalogue genres',
    () async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      await useLiveSystemProxy();
      final service = CinemaPublicSeries();
      addTearDown(service.close);
      for (final (title, year, minutes, episodes) in [
        ('血疑', '1975', 0, 29),
        ('小兵张嘎', '1963', 101, 1),
        ('追捕', '1976', 151, 1),
        ('拾下拾下', '1999', 0, 1),
        ('东京物语', '1953', 136, 1),
        ('回首又见他', '1993', 0, 11),
      ]) {
        final movie = episodes == 1;
        final work = CinemaTitle(
          title: title,
          year: year,
          category: movie ? '电影' : '电视剧',
          durationText: minutes == 0 ? '' : '$minutes 分钟',
          sourceId: 'douban-discovery',
          id: '1',
        );
        final r = await (movie
            ? service.searchFilm(work)
            : service.search(work));
        final e = r.firstOrNull?.routes.first.episodes;
        stdout.writeln(
          'PUBLIC_DISCOVERY $title $year items=${e?.length} first=${e?.first.name} last=${e?.last.name}',
        );
        expect(e, isNotNull, reason: title);
        final uri = await service.resolve(e!.first.url);
        expect(uri.host.endsWith('.bilivideo.com'), isTrue);
        expect(e.length, episodes, reason: title);
      }
    },
    skip: Platform.environment['NAKU_PUBLIC_CATALOG_LIVE'] != '1',
    timeout: const Timeout(Duration(seconds: 100)),
  );
}
