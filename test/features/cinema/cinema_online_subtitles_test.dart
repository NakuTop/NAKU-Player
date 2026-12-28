import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_online_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_macos_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_catalogs.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_fallbacks.dart';
import 'package:media_kit/media_kit.dart';

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  dynamic answer = <String, dynamic>{};
  List<int>? subtitleBytes;
  dynamic Function(RequestOptions)? respond;
  String Function(RequestOptions)? subtitleText;
  String? webListings;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.uri.host == 'www.subhd.tv' && webListings != null) {
      return ResponseBody.fromString(webListings!, 200);
    }
    if (options.uri.host == 'subs.example') {
      if (options.uri.path.contains('bad')) {
        return ResponseBody.fromString('<html>blocked</html>', 200);
      }
      if (subtitleBytes != null) {
        return ResponseBody.fromBytes(subtitleBytes!, 200);
      }
      return ResponseBody.fromString(
        subtitleText?.call(options) ??
            '1\n00:00:01,000 --> 00:00:02,000\n字幕内容\n',
        200,
      );
    }
    return ResponseBody.fromString(
      jsonEncode(respond?.call(options) ?? answer),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Player implements Player {
  @override
  Future<void> pause() async {}
  @override
  PlatformPlayer? get platform => null;
  SubtitleTrack? selected;
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selected = track;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('macOS playback subtitle metadata', () {
    test(
      'regional scripts and bilingual language labels preserve actual dialogue checks',
      () {
        for (final tag in [
          'Chinese (Simplified)',
          'cmn-Hant',
          'zhHans',
          'ChsEng',
          'Cantonese',
          '简中英',
          '繁中',
          '簡英雙語',
        ]) {
          expect(cinemaSubtitleLanguageMatches(tag, 'zh'), isTrue, reason: tag);
        }
        expect(cinemaSubtitleLanguageMatches('French', 'zh'), isFalse);
        expect(
          cinemaVerifiedChineseDialogue(
            '1\n00:00:01,000 --> 00:00:02,000\nEnglish only',
          ),
          isFalse,
        );
        expect(
          cinemaVerifiedChineseDialogue(
            '1\n00:00:01,000 --> 00:00:02,000\n中文对白',
          ),
          isTrue,
        );
        final query = CinemaSubtitleQuery.parse(
          '剧名',
          episodeName: 'EP.12',
          fallbackEpisode: 1,
        );
        expect(query.type, 'series');
        expect(query.episode, 12);
      },
    );

    test('mixed release titles require exact aliases, year and season', () {
      final aliases = cinemaMacSubtitleAliases([
        '剧名 第二季',
        'Original Season 2',
        'Other Season 3',
        'file:///private/title',
        'private.mkv',
      ], season: 2);
      expect(aliases, ['剧名', 'Original']);
      expect(cinemaMacSubtitleSearchNames(['剧名', '地方译名', '别名', 'Original']), [
        '剧名',
        'Original',
        '地方译名',
      ]);
      bool matches(String name) => cinemaSubtitleCandidateMatches(
        {'subtitleFileName': name, 'kind': 'package'},
        const CinemaSubtitleQuery('以他人之名', 'movie', 1, 1),
        workNames: const ['Proxies'],
      );
      expect(matches('以他人之名/[发布组]Proxies.2026.1080p.NF.WEB-DL'), isTrue);
      expect(
        matches('[发布组]以他人之名.Proxies.A.K.A.En.nombre.de.otro.2026'),
        isTrue,
      );
      expect(matches('[发布组]以他人之名.Proxies.2.2026'), isFalse);
      expect(matches('Other.Proxies.2026.1080p'), isFalse);
      expect(cinemaMacMovieYearMatches('Proxies.1921.WEB-DL', '2026'), isFalse);
      expect(cinemaMacMovieYearMatches('Proxies.2026.WEB-DL', '2026年'), isTrue);
    });

    test('single-hit Assrt redirect and interactive SubHD pages stay distinct', () async {
      final hit = CinemaSubtitleCatalogs.parseAssrt(
        '<h1><span id="movietitle1">峡湾/Fjord.2026.WEB-DL</span></h1><a id="btn_download"></a>',
        detail: Uri.parse('https://assrt.net/xml/sub/123/123456.xml'),
      );
      expect(hit.single['kind'], 'package');
      final adapter = _Adapter()
        ..webListings =
            '<input name="subhd_search">'
            '<div><div class="view-text"><a href="/a/okay">峡湾.Fjord.2026.chs</a></div>简体 双语</div>'
            '<div><div class="view-text"><a href="/a/old">峡湾.Fjord.2020.chs</a></div>简体 双语</div>'
            '<div><div class="view-text"><a href="/a/image">Fjord.2026.chs</a></div>简体 SUP</div>'
            '<div><div class="view-text"><a href="/a/no">Other.Fjord.2026.chs</a></div>简体</div>'
        ..answer = {'subtitles': <dynamic>[]};
      final client = CinemaOnlineSubtitles(
        dio: Dio()..httpClientAdapter = adapter,
      )..useOriginalTitles(['Fjord']);
      addTearDown(client.close);
      final result = await client.aggregate(
        '峡湾',
        'movie',
        imdbId: 'tt35410859',
        year: '2026',
      );
      expect(result.rows, isEmpty);
      expect(
        result.chineseWeb.single.page.toString(),
        'https://www.subhd.tv/a/okay',
      );
      expect(
        adapter.requests.every((request) => request.method == 'GET'),
        isTrue,
      );
    });

    testWidgets(
      'manual search uses the selected original episode and drops aliases on title change',
      (tester) async {
        final adapter = _Adapter()
          ..answer = {'subtitles': <dynamic>[], 'metas': <dynamic>[]};
        final client = CinemaOnlineSubtitles(
          dio: Dio()..httpClientAdapter = adapter,
        );
        addTearDown(client.close);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CinemaOnlineSubtitlesPanel(
                player: _Player(),
                title: '测试作品',
                episodeNumber: 1,
                imdbId: 'tt1234567',
                client: client,
                playback: const (
                  query: CinemaSubtitleQuery('测试作品', 'series', 3, 9),
                  names: ['Test Name', 'file:///private/movie.mkv'],
                  release: '/private/secret.S03E09.mkv',
                ),
              ),
            ),
          ),
        );
        Future<void> search() async {
          await tester.ensureVisible(find.text('聚合搜索字幕'));
          await tester.tap(find.text('聚合搜索字幕'));
          await tester.pumpAndSettle();
        }

        await search();
        expect(
          adapter.requests.any(
            (r) => r.uri.path == '/subtitles/series/tt1234567:3:9.json',
          ),
          isTrue,
        );
        expect(
          adapter.requests.any(
            (r) => r.uri.queryParameters['searchword'] == 'Test Name S03E09',
          ),
          isTrue,
        );
        expect(
          adapter.requests.any((r) => r.uri.toString().contains('private')),
          isFalse,
        );
        adapter.requests.clear();
        await tester.enterText(find.byType(TextField).first, 'Another');
        await search();
        expect(
          adapter.requests.any(
            (r) =>
                r.uri.toString().contains('tt1234567') ||
                r.uri.queryParameters['searchword'] == 'Test Name S03E09',
          ),
          isFalse,
        );
      },
    );
  }, skip: !Platform.isMacOS);

  test(
    'international original name and year disambiguate releases, not the first hit',
    () async {
      final a = _Adapter();
      final client = CinemaOnlineSubtitles(dio: Dio()..httpClientAdapter = a);
      addTearDown(client.close);
      final hits = [
        {
          'name': 'Heart of the Beast',
          'type': 'movie',
          'releaseInfo': '2017',
          'id': 'tt7291682',
        },
        {
          'name': 'Heart of the Beast',
          'type': 'movie',
          'releaseInfo': '2026',
          'id': 'tt7526136',
        },
        {
          'name': 'The Heart of the Beast',
          'type': 'movie',
          'releaseInfo': '2026',
          'id': 'tt0852974',
        },
      ];
      a.answer = {'metas': hits};
      Future<String> resolve() => client.resolveOriginal(
        type: 'movie',
        year: '2026',
        imdbId: '',
        names: [
          '野兽之心',
          'http://127.0.0.1/movie.mp4',
          'Heart of the Beast',
          '狂野雄心',
        ],
      );
      expect(await resolve(), 'tt7526136');
      expect(a.requests.single.uri.host, 'v3-cinemeta.strem.io');
      expect(a.requests.single.uri.toString(), isNot(contains('127.0.0.1')));
      hits.add({
        'name': 'Heart of the Beast',
        'type': 'movie',
        'releaseInfo': '2026',
        'id': 'tt1234567',
      });
      expect(await resolve(), '');
      a.answer = {
        'meta': {'id': 'tt7526136', 'type': 'movie', 'runtime': '102 min'},
      };
      expect(
        await client.originalMovieRuntime('tt7526136'),
        const Duration(minutes: 102),
      );
      expect(await client.originalMovieRuntime('tt1234567'), isNull);
      expect(cinemaMovieRuntime('全24集'), isNull);
      expect(
        cinemaMovieRuntime('02:45:19'),
        const Duration(hours: 2, minutes: 45, seconds: 19),
      );
      expect(cinemaMovieRuntime('102分钟'), const Duration(minutes: 102));
      expect(cinemaMovieRuntime('2026'), isNull);
    },
  );

  test(
    'metadata selects the matching film rather than the first search hit',
    () async {
      final adapter = _Adapter()
        ..respond = (o) {
          if (o.uri.path.startsWith('/catalog/')) {
            return {
              'metas': [
                {
                  'id': 'tt0000001',
                  'name': 'Shakugan no Shana',
                  'type': 'series',
                  'year': '2005',
                },
                {
                  'id': 'tt0120338',
                  'name': 'Titanic',
                  'type': 'movie',
                  'year': '1997',
                },
                {
                  'id': 'tt0000002',
                  'name': 'Titanic',
                  'type': 'movie',
                  'year': '2012',
                },
              ],
            };
          }
          if (o.uri.host == 'opensubtitles-v3.strem.io') {
            expect(o.uri.path, '/subtitles/movie/tt0120338.json');
            return {
              'subtitles': [
                {
                  'url': 'https://subs.example/titanic.srt',
                  'lang': 'zh',
                  'subtitleFileName': 'Titanic.1997.chs.srt',
                },
              ],
            };
          }
          return {};
        };
      final client = CinemaOnlineSubtitles(
        useFallbackCatalog: false,
        dio: Dio()..httpClientAdapter = adapter,
      );
      try {
        final result = await client.aggregate(
          '泰坦尼克号（普通话版）',
          'movie',
          year: '1997',
        );
        expect(result.rows, hasLength(1));
        expect(result.rows.single['matchedWorkId'], 'tt0120338');
      } finally {
        client.close();
      }
    },
  );

  test(
    'unrelated metadata cannot change a film query into a series query',
    () async {
      final adapter = _Adapter()
        ..respond = (o) {
          if (o.uri.path.startsWith('/catalog/')) {
            expect(o.uri.path, startsWith('/catalog/movie/'));
            return {
              'metas': [
                {
                  'id': 'tt0000001',
                  'name': 'Shakugan no Shana',
                  'type': 'series',
                },
              ],
            };
          }
          expect(o.uri.host, isNot('opensubtitles-v3.strem.io'));
          return {};
        };
      final client = CinemaOnlineSubtitles(
        useFallbackCatalog: false,
        dio: Dio()..httpClientAdapter = adapter,
      );
      try {
        final result = await client.aggregate('泰坦尼克号（普通话版）', 'movie');
        expect(result.rows, isEmpty);
        expect(
          adapter.requests.any(
            (r) => r.uri.path.contains('/subtitles/series/'),
          ),
          isFalse,
        );
      } finally {
        client.close();
      }
    },
  );

  test('explicit Chinese episode names identify an uncategorized series', () {
    final query = CinemaSubtitleQuery.parse(
      '自写连续剧',
      episodeName: '第12集',
      fallbackEpisode: 1,
    );
    expect(query.type, 'series');
    expect(query.episode, 12);
    expect(query.season, 1);
    expect(CinemaSubtitleQuery.parse('自写电影', episodeName: '正片').type, 'movie');
  });

  test(
    'fallback metadata is episode-specific and never substitutes another work',
    () {
      List<Map<String, dynamic>> find(String name, String id, int episode) =>
          cinemaSubtitleFallbacks(
            title: name,
            imdbId: id,
            type: 'series',
            season: 10,
            episode: episode,
          );
      expect(find('美国恐怖故事', '', 2), hasLength(2));
      expect(
        find(
          'American Horror Story',
          '',
          2,
        ).every((row) => row['bilingual'] == true),
        isTrue,
      );
      expect(find('unrelated', 'tt1844624', 2), hasLength(2));
      expect(find('美国恐怖故事', 'tt9999999', 2), isEmpty);
      for (var episode = 1; episode <= 10; episode++) {
        if (episode == 2) continue;
        final rows = find('美国恐怖故事', '', episode);
        expect(rows, hasLength(1));
        expect(
          rows.single['archiveEntry'],
          contains('S10E${episode.toString().padLeft(2, '0')}'),
        );
        expect(rows.single['archiveEntry'], isNot(contains('S10E02')));
      }
      expect(find('美国恐怖故事', '', 11), isEmpty);
      expect(find('美国恐怖故事', '', 0), isEmpty);
      expect(
        cinemaSubtitleFallbacks(
          title: '美国恐怖故事',
          imdbId: '',
          type: 'series',
          season: 9,
          episode: 3,
        ),
        isEmpty,
      );
      expect(find('美国恐怖故事集', '', 2), isEmpty);
      expect(find('美国恐怖故事：双面 第十季', '', 2), hasLength(2));
      expect(find('美国恐怖故事 (American Horror Story)', '', 2), hasLength(2));
      expect(
        cinemaSubtitleAliases('美国恐怖故事 第十季'),
        contains('American Horror Story'),
      );
    },
  );
  test(
    'IMDb metadata resolves a standard search name without Chinese title lookup',
    () async {
      final adapter = _Adapter()
        ..respond = (request) {
          if (request.uri.path == '/meta/series/tt1844624.json') {
            return {
              'meta': {
                'id': 'tt1844624',
                'name': 'American Horror Story',
                'type': 'series',
              },
            };
          }
          return {'subtitles': <dynamic>[]};
        };
      final client = CinemaOnlineSubtitles(
        useFallbackCatalog: false,
        dio: Dio()..httpClientAdapter = adapter,
      );
      await client.aggregate(
        '不同发行片名',
        'series',
        imdbId: 'tt1844624',
        season: 10,
        episode: 2,
      );
      expect(
        adapter.requests.any(
          (request) => request.uri.path.startsWith('/catalog/'),
        ),
        isFalse,
      );
      expect(
        adapter.requests.any(
          (request) =>
              request.uri.queryParameters['searchword'] ==
              'American Horror Story S10E02',
        ),
        isTrue,
      );
      client.close();
    },
  );
  test(
    'current Chinese season, episode and release filename are parsed locally',
    () {
      final query = CinemaSubtitleQuery.parse('美国恐怖故事 第十季第二集');
      expect(query.title, '美国恐怖故事');
      expect(query.type, 'series');
      expect(query.season, 10);
      expect(query.episode, 2);
      final file = CinemaSubtitleQuery.parse(
        'American Horror Story',
        category: '电视剧',
        episodeName: 'American.Horror.Story.S10E02.1080p.mkv',
      );
      expect(file.season, 10);
      expect(file.episode, 2);
      final underscore = CinemaSubtitleQuery.parse(
        '作品',
        episodeName: 'American_Horror_Story_S10E02_1080p.mkv',
      );
      expect(underscore.season, 10);
      expect(underscore.episode, 2);
      expect(
        CinemaSubtitleQuery.parse(
          'American.Horror.Story.S10E02.1080p.mkv',
        ).title,
        'American Horror Story',
      );
      expect(
        CinemaSubtitleQuery.parse(
          'American Horror Story S10',
          episodeName: '02',
        ).season,
        10,
      );
      final special = CinemaSubtitleQuery.parse(
        '作品',
        category: '电视剧',
        episodeName: 'S00E03',
        fallbackEpisode: 8,
      );
      expect(special.season, 0);
      expect(special.episode, 3);
      expect(
        CinemaSubtitleQuery.parse(
          '作品',
          category: '电视剧',
          fallbackEpisode: 12,
        ).episode,
        12,
      );
      expect(CinemaSubtitleQuery.parse('Se7en').type, 'movie');
      expect(CinemaSubtitleQuery.parse('1917').title, '1917');
    },
  );

  test('regional Chinese and ISO language variants remain visible', () {
    for (final code in ['zh-CN', 'zh_TW', 'zho', 'chi', 'chs', 'cht']) {
      expect(cinemaSubtitleLanguageMatches(code, 'zh'), isTrue);
    }
    expect(cinemaSubtitleLanguageMatches('en', 'eng'), isTrue);
    expect(cinemaSubtitleLanguageMatches('ja', 'jpn'), isTrue);
    expect(cinemaSubtitleLanguageMatches('eng', 'zh'), isFalse);
    expect(cinemaSubtitleLanguageMatches('eng', 'zh-eng'), isTrue);
    expect(cinemaSubtitleLanguageMatches('zh-CN', 'zh-eng'), isTrue);
    expect(cinemaSubtitleLanguageMatches('jpn', 'zh-eng'), isFalse);
    expect(cinemaSubtitleLanguageMatches('spa', 'zh-eng'), isFalse);
  });

  test(
    'UTF16 subtitle download decodes and invalid web responses are rejected',
    () async {
      final adapter = _Adapter();
      final client = CinemaOnlineSubtitles(
        useFallbackCatalog: false,
        dio: Dio()..httpClientAdapter = adapter,
      );
      const text = '1\n00:00:01,000 --> 00:00:02,000\n中文字幕\n';
      for (final little in [true, false]) {
        adapter.subtitleBytes = [
          if (little) ...[0xff, 0xfe] else ...[0xfe, 0xff],
          for (final unit in text.codeUnits)
            ...(little ? [unit & 255, unit >> 8] : [unit >> 8, unit & 255]),
        ];
        expect(await client.download('https://subs.example/test.srt'), text);
      }
      adapter.subtitleBytes = utf8.encode('<html><!-- --> blocked</html>');
      await expectLater(
        client.download('https://subs.example/error'),
        throwsFormatException,
      );
      adapter.subtitleBytes = utf8.encode('not a subtitle');
      await expectLater(
        client.download('https://subs.example/error'),
        throwsFormatException,
      );
      await expectLater(
        client.download('file:///private'),
        throwsFormatException,
      );
    },
  );

  test(
    'search encodes keywords and series requests preserve season and episode',
    () async {
      final adapter = _Adapter()
        ..answer = {
          'metas': [
            {'id': 'tt123', 'name': '电影'},
          ],
        };
      final client = CinemaOnlineSubtitles(
        useFallbackCatalog: false,
        dio: Dio()..httpClientAdapter = adapter,
      );
      expect((await client.search('电影 & name', 'movie')).single['id'], 'tt123');
      final uri = adapter.requests.single.uri;
      expect(uri.host, 'v3-cinemeta.strem.io');
      expect(
        Uri.decodeComponent(uri.path),
        '/catalog/movie/top/search=电影 & name.json',
      );
      expect(uri.toString(), contains('%26'));
      adapter.answer = {
        'subtitles': [
          {'url': 'https://subs.example/1.srt', 'lang': 'zht'},
          {'url': 'https://subs.example/1.srt', 'lang': 'zht'},
          {'url': 'file:///private/1.srt'},
          {'url': 'https://user:pass@host/sub'},
        ],
      };
      expect(
        await client.subtitles('tt123', 'series', season: 2, episode: 3),
        hasLength(1),
      );
      expect(
        adapter.requests.last.uri.path,
        '/subtitles/series/tt123:2:3.json',
      );
      await expectLater(
        client.subtitles('../bad', 'movie'),
        throwsFormatException,
      );
      expect(adapter.requests, hasLength(2));
      adapter.answer = {'unexpected': []};
      await expectLater(
        client.subtitles('tt123', 'movie'),
        throwsFormatException,
      );
    },
  );

  test('season archives only supply members proven to match the episode', () {
    bool matches(String entry, String pack) =>
        cinemaSubtitleArchiveEpisodeMatches(entry, pack, 1, 2);
    expect(
      matches('Slow.Horses.S01E02.CHS.ass', 'Slow Horses S01 complete'),
      isTrue,
    );
    expect(matches('Slow.Horses.1x01.ass', 'Slow Horses S01'), isFalse);
    expect(matches('简体/02.chs.srt', 'Slow Horses 第一季'), isTrue);
    expect(matches('第两集.ass', 'Slow Horses S02'), isFalse);
    expect(matches('第二集.ass', 'Slow Horses S01'), isTrue);
    expect(matches('中文.srt', 'Slow Horses S01'), isFalse);
    expect(matches('中文.srt', 'Slow Horses S01E02'), isTrue);
    expect(matches('中文.srt', 'Slow Horses S01E02-E06'), isFalse);
    expect(matches('02.srt', 'Slow Horses'), isFalse);
  });

  test(
    'only matching episodes survive and matching release tags rank higher',
    () {
      expect(cinemaSubtitleEpisodeMatches('AHS.S10E02.ass', 10, 2), isTrue);
      expect(cinemaSubtitleEpisodeMatches('AHS.S10E01.ass', 10, 2), isFalse);
      expect(cinemaSubtitleEpisodeMatches('AHS.S01E02.ass', 10, 2), isFalse);
      expect(cinemaSubtitleEpisodeMatches('美国恐怖故事 第九季.ass', 10, 2), isFalse);
      expect(
        cinemaSubtitleEpisodeMatches('AHS.S10.complete.ass', 10, 2),
        isTrue,
      );
      const release = 'American.Horror.Story.S10E02.1080p.AMZN.WEB-DL.FLUX.mkv';
      expect(
        cinemaSubtitleReleaseScore('AHS.S10E02.AMZN.WEB-DL.FLUX.srt', release),
        greaterThan(
          cinemaSubtitleReleaseScore('AHS.S10E02.HDTV.TBS.srt', release),
        ),
      );
      expect(cinemaSubtitleReleaseScore('unknown.srt', release), 0);
      expect(
        cinemaSubtitleLanguageLabel({
          'lang': 'zh',
          'bilingual': true,
          'subtitleFileName': '简体中英.ass',
        }),
        '简体中文 / English 双语',
      );
    },
  );

  test('Windows GBK Chinese dialogue decodes without losing timecodes', () {
    final text = CinemaOnlineSubtitles.decodeSubtitle([
      ...utf8.encode('1\n00:00:01,000 --> 00:00:02,000\n'),
      0xd6,
      0xd0,
      0xce,
      0xc4,
      0xd7,
      0xd6,
      0xc4,
      0xbb,
      0x0a,
    ]);
    expect(text, contains('中文字幕'));
  }, skip: !Platform.isWindows);

  test(
    'default aggregate retains Chinese after many English rows, rejects other languages and wrong episodes',
    () async {
      final adapter = _Adapter()
        ..subtitleText = (request) {
          final name = request.uri.path;
          final dialogue = name.contains('chinese')
              ? '中文字幕 $name'
              : 'English dialogue $name';
          return '1\n00:00:01,000 --> 00:00:02,000\n$dialogue\n';
        }
        ..respond = (request) {
          if (request.uri.path.startsWith('/catalog/')) {
            return {
              'metas': [
                {
                  'id': 'tt1844624',
                  'name': 'American Horror Story',
                  'type': 'series',
                },
              ],
            };
          }
          return {
            'subtitles': [
              for (var i = 0; i < 16; i++)
                {
                  'url': 'https://subs.example/english-$i.srt',
                  'lang': 'eng',
                  'subtitleFileName': 'AHS.S10E02.HDTV.TBS.$i.srt',
                },
              {
                'url': 'https://subs.example/chinese.srt',
                'lang': 'zh',
                'subtitleFileName': 'AHS.S10E02.AMZN.WEB-DL.FLUX.简体.ass',
              },
              {
                'url': 'https://subs.example/spanish.srt',
                'lang': 'spa',
                'subtitleFileName': 'AHS.S10E02.spa.srt',
              },
              {
                'url': 'https://subs.example/wrong.srt',
                'lang': 'eng',
                'subtitleFileName': 'AHS.S10E01.srt',
              },
              {
                'url': 'https://subs.example/fake-chs.srt',
                'lang': 'zh',
                'subtitleFileName': 'AHS.S10E02.中文.srt',
              },
            ],
          };
        };
      final client = CinemaOnlineSubtitles(
        useFallbackCatalog: false,
        dio: Dio()..httpClientAdapter = adapter,
      );
      try {
        final result = await client.aggregate(
          '美国恐怖故事',
          'series',
          season: 10,
          episode: 2,
          mediaRelease: 'AHS.S10E02.AMZN.WEB-DL.FLUX.mkv',
        );
        expect(result.rows.first['lang'], 'zh');
        expect(result.rows.first['chineseCueCount'], 1);
        expect(result.rows.where((row) => row['lang'] == 'eng'), hasLength(12));
        expect(
          result.rows.any((row) => '${row['url']}'.contains('spanish')),
          isFalse,
        );
        expect(
          result.rows.any((row) => '${row['url']}'.contains('wrong')),
          isFalse,
        );
        expect(
          result.rows.any((row) => '${row['url']}'.contains('fake-chs')),
          isFalse,
        );
        expect(
          adapter.requests.any(
            (request) => request.uri.path.contains('spanish'),
          ),
          isFalse,
        );
        expect(
          adapter.requests.any((request) => request.uri.path.contains('wrong')),
          isFalse,
        );
      } finally {
        client.close();
      }
    },
  );

  test(
    'known series identity survives an invalid NAS external id without querying an invalid IMDb path',
    () async {
      final adapter = _Adapter()
        ..respond = (request) {
          if (request.uri.path.startsWith('/catalog/')) {
            return {'metas': <dynamic>[]};
          }
          return {'subtitles': <dynamic>[]};
        };
      final client = CinemaOnlineSubtitles(
        useFallbackCatalog: false,
        dio: Dio()..httpClientAdapter = adapter,
      );
      try {
        await client.aggregate(
          '美国恐怖故事 第十季',
          'movie',
          imdbId: '1844624',
          season: 10,
          episode: 2,
        );
        expect(
          adapter.requests.any(
            (request) =>
                request.uri.path == '/subtitles/series/tt1844624:10:2.json',
          ),
          isTrue,
        );
        expect(
          adapter.requests.any(
            (request) => request.uri.path == '/subtitles/movie/1844624.json',
          ),
          isFalse,
        );
      } finally {
        client.close();
      }
    },
  );

  testWidgets(
    'one click aggregates, validates and loads without choosing a work',
    (tester) async {
      final adapter = _Adapter()
        ..respond = (request) {
          if (request.uri.path.startsWith('/catalog/')) {
            return {
              'metas': [
                {
                  'id': 'tt1844624',
                  'name': 'American Horror Story',
                  'type': 'series',
                },
              ],
            };
          }
          return {
            'subtitles': [
              {
                'id': '1',
                'url': 'https://subs.example/zh.srt',
                'lang': 'zh-TW',
                'subtitleFileName': 'AHS.S10E02.繁体.srt',
              },
              {
                'id': 'bad',
                'url': 'https://subs.example/bad.srt',
                'lang': 'zho',
                'subtitleFileName': '失效字幕.srt',
              },
            ],
          };
        };
      final player = _Player();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaOnlineSubtitlesPanel(
              player: player,
              title: '美国恐怖故事 第十季',
              category: '电视剧',
              episodeName: '第2集',
              client: CinemaOnlineSubtitles(
                useFallbackCatalog: false,
                dio: Dio()..httpClientAdapter = adapter,
              ),
            ),
          ),
        ),
      );
      expect(find.text('中文 + English（默认）'), findsOneWidget);
      expect(find.text('日语'), findsNothing);
      expect(find.text('全部语言'), findsNothing);
      expect(find.text('10'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      await tester.ensureVisible(find.text('聚合搜索字幕'));
      await tester.tap(find.text('聚合搜索字幕'));
      await tester.pumpAndSettle();
      expect(find.text('American Horror Story'), findsNothing);
      expect(find.text('失效字幕.srt'), findsNothing);
      expect(find.text('AHS.S10E02.繁体.srt'), findsOneWidget);
      expect(
        adapter.requests.any(
          (r) => r.uri.path == '/subtitles/series/tt1844624:10:2.json',
        ),
        true,
      );
      final count = adapter.requests.length;
      await tester.ensureVisible(find.text('AHS.S10E02.繁体.srt'));
      await tester.tap(find.text('AHS.S10E02.繁体.srt'));
      await tester.pumpAndSettle();
      expect(player.selected?.id, contains('字幕内容'));
      expect(adapter.requests.length, count);
    },
  );
}
