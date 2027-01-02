import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';

void main() {
  final work = OriginalWork(
    names: [
      'Spirited Away',
      'Sen to Chihiro no Kamikakushi',
      'Chihiros Reise',
      '千与千寻',
      '千と千尋の神隠し',
    ],
    years: {'2001'},
  );
  test('a late and malformed batch cannot block other Quark results', () async {
    final dir = await Directory.systemTemp.createTemp('naku-test-search-');
    addTearDown(() => dir.delete(recursive: true));
    final script = File('${dir.path}/search');
    await script.writeAsString(r'''#!/bin/sh
cat >/dev/null
echo 'not-json'
echo '{"merged_by_type":{"uc":[{}]}}'
echo '{"merged_by_type":{"quark":[{"note":"first"}],"aliyun":[{}]}}'
echo '{"merged_by_type":{"quark":[{"note":"next"}]}}'
''');
    final mode = await Process.run('/bin/chmod', ['700', script.path]);
    expect(mode.exitCode, 0);
    final search = CinemaPanSearch(binary: script.path);
    final matches = <Map>[];
    await search.search(['电影'], matches.add, () => true);
    expect(matches.length, 2);
    expect(matches.first['merged_by_type'].keys, ['quark']);
    expect(matches.last['merged_by_type']['quark'].single['note'], 'next');
    await search.search(['电影'], matches.add, () => false);
    expect(matches.length, 2);
  }, skip: !Platform.isMacOS);
  test(
    'dated film folder passes identity to an exact technical filename only',
    () {
      for (final file in [
        '千与千寻.mkv',
        'Spirited.Away.2160p.BluRay.x265.10bit.DTS-HD.MA.5.1.mkv',
        '千与千寻 HDR 国语.mp4',
      ]) {
        expect(
          cloudScopedFilm(work, '/千与千寻 (2001) 4K/$file', tagged: true),
          isTrue,
          reason: file,
        );
      }
      for (final name in [
        '千与千寻2.2160p.mkv',
        '千与千寻.2026.4K.mkv',
        '千与千寻.1080p.mkv',
        '千与千寻.花絮.mkv',
        '另一部电影.mkv',
        'movie.mkv',
        'Spirited.Away.Part.II.2160p.mkv',
      ]) {
        expect(
          cloudScopedFilm(work, '/千与千寻 (2001) 4K/$name', tagged: true),
          isFalse,
          reason: name,
        );
      }
      for (final parent in [
        '千与千寻 (2002)',
        '千与千寻',
        '千与千寻 (2001) 1080p',
        '千与千寻 (2001) 合集',
        '花絮',
      ]) {
        expect(
          cloudScopedFilm(work, '/$parent/千与千寻.2160p.mkv', tagged: true),
          isFalse,
          reason: parent,
        );
      }
    },
  );
  test(
    'first three queries leave space for Chinese, Latin and native title',
    () {
      final names = cloudQueryNames(work);
      expect(names.take(3), ['千与千寻', 'Spirited Away', '千と千尋の神隠し']);
      expect(names, contains('千与千寻 4K'));
      expect(names.length, lessThanOrEqualTo(6));
    },
  );
  test(
    'variant queries keep regional titles and recover punctuation variants',
    () {
      final movie = OriginalWork(
        names: [
          '色，戒',
          'Lust, Caution',
          '色戒',
          '色·诱',
          '色，戒',
          'https://bad.invalid/x',
        ],
        years: {'2007'},
      );
      final names = cloudQueryNames(movie);
      expect(names, containsAll(['色,戒', '色戒', 'Lust, Caution', '色·诱']));
      expect(names, isNot(contains('https://bad.invalid/x')));
      expect(names.length, names.toSet().length);
      expect(
        cloudQueryNames(OriginalWork(names: ['11.2'], years: {})),
        isNot(contains('112')),
      );
    },
  );
  test(
    'technical tags and two equivalent E01 labels are not multi-episode ranges',
    () {
      final target = OriginalWork(
        names: ['流人', 'Slow Horses'],
        years: {'2022'},
        season: 1,
        episode: 1,
      );
      for (final f in [
        'Slow Horses S01E01 - 第 1 集 - 2160p WEB-DL DV HDR H265 DDP 5.1 Atmos.mkv',
        'Slow Horses S01E01-第1集-4K.mkv',
        'Slow Horses S01E01 - 3840x1920.mkv',
        'Slow Horses S01E01 - 10bit 2160p.mkv',
      ]) {
        expect(CinemaCloudIndex.matches(target, f), isTrue, reason: f);
        expect(originalEpisode(f), (season: 1, episode: 1), reason: f);
      }
      for (final f in [
        'Slow Horses S01E01 - 第 2 集 - 2160p.mkv',
        'Slow Horses S01E01-02 - 2160p.mkv',
        'Slow Horses S01E01 - 4 - 2160p.mkv',
        'Slow Horses S01E01-E03 - 4K.mkv',
        'Slow Horses S02E01 - 4K.mkv',
        'Slow Horses S01E01 - 1080p.mkv',
      ]) {
        expect(CinemaCloudIndex.matches(target, f), isFalse, reason: f);
      }
      expect(
        cloudFilmHint(target, {
          'note': '【标题】流人 (2022) 4K HDR 全集 中英外挂字幕',
        }, quark: true),
        isNotNull,
      );
      expect(
        cloudFilmHint(target, {
          'note': '流人 Slow Horses',
          'year': '2022',
        }, quark: true),
        isNotNull,
      );
      expect(
        cloudFilmHint(target, {'note': '流人 第三季 (2022) 4K HDR 全集'}, quark: true),
        isNull,
      );
    },
  );
  test(
    'unlabelled multi-season listings are leads and enforce the season range',
    () {
      final target = OriginalWork(
        names: ['流人', 'Slow Horses'],
        years: {'2022', '2023'},
        season: 2,
        episode: 3,
        episodeCount: 6,
      );
      expect(cloudQueryNames(target), contains('流人 S02'));
      CloudFilmHint? hint(String value) =>
          cloudFilmHint(target, {'note': value}, quark: true);
      for (final title in [
        '流人 第一至四季 合集 4K',
        '流人 第1-4季',
        'Slow Horses S01-S03',
        'Slow Horses S02',
        '流人全集',
        '流人 第二季 第三集',
        '流人 第二季 Slow Horses Season 2',
        'Slow Horses S02 / 流人 第2季（2022） 4K',
      ]) {
        expect(hint(title), isNotNull, reason: title);
      }
      for (final title in [
        '流人 第一季',
        '流人 第二季 第四集',
        'Slow Horses S03-S05',
        '流人 第三至四季',
        '流人 第二季 Slow Horses Season 3',
        '流人 第三季 Slow Horses Season 2',
        '流人 第二季 Wrong Movie Season 2',
        '流人 第二季 Slow Horses Season 2 E04',
        '流人 第二季 Slow Horses Season 2 (2012)',
        '流人第1-4季 720p',
        '流人第2季预告',
        '别的剧 第1-4季 4K',
      ]) {
        expect(hint(title), isNull, reason: title);
      }
    },
  );
  test(
    'bare episodes require a matching title, explicit season and exact member',
    () {
      final target = OriginalWork(
        names: ['流人', 'Slow Horses'],
        years: {'2022', '2023'},
        season: 2,
        episode: 3,
        episodeCount: 6,
      );
      for (final path in [
        '/流人/第二季/03.mkv',
        '/流人 第二季 Slow Horses Season 2/03.mkv',
        '/Slow Horses/S02/EP03.2160p.mkv',
        '流人第二季/4K/第三集.mp4',
        '/Slow Horses (2022)/Season 2/003.mkv',
        '流人第二季/S02E03.mkv',
        '/流人/第2季/4K/[03].mp4',
      ]) {
        expect(
          CinemaCloudIndex.matches(target, path, tagged4K: true),
          isTrue,
          reason: path,
        );
      }
      for (final path in [
        '/流人/第三季/03.mkv',
        '/流人 第二季 Slow Horses Season 3/03.mkv',
        '/流人/第二季/04.mkv',
        '/流人/03.mkv',
        '错剧/第二季/03.mp4',
        '/流人第二季/第3季/03.mkv',
        '/流人/第二季/03.1080p.mkv',
        '/流人/第二季/03.预告.mkv',
        '/流人/第二季/03-04.mkv',
        '/流人/第二季/03.srt',
        '/流人/第二季/花絮/03.mkv',
        '/流人第二季/S01E03.mkv',
        '/Slow Horses (1999)/Season 2/03.mp4',
      ]) {
        expect(
          CinemaCloudIndex.matches(target, path, tagged4K: true),
          isFalse,
          reason: path,
        );
      }
      expect(CinemaCloudIndex.matches(target, '/流人/第二季/03.mkv'), isFalse);
    },
  );
  test(
    'yearless Quark titles can trigger inspection without admitting unverified movies',
    () {
      final work = OriginalWork(
        names: ['恋恋风尘', 'Dust in the Wind'],
        years: {'1986'},
      );
      CloudFilmHint? hint(String value) =>
          cloudFilmHint(work, {'note': value}, quark: true);
      expect(hint('恋恋风尘 4K HDR')?.level, 3);
      expect(hint('《恋恋风尘》+《悲情城市》电影合集')?.level, 0);
      expect(hint('恋恋风尘2 4K HDR'), isNull);
      expect(hint('恋恋风尘 2025 4K'), isNull);
      expect(hint('恋恋风尘 1080p'), isNull);
      expect(
        CinemaCloudIndex.matches(work, '/恋恋风尘 4K HDR/恋恋风尘.mkv', tagged4K: true),
        isFalse,
      );
    },
  );
  CloudShare? parse(
    String note, {
    String year = '',
    String source = 'quarkres',
    String host = 'pan.quark.cn',
  }) => CloudShare.parse(work, {
    'note': note,
    'url': 'https://$host/s/movie123',
    'source': source,
    'year': year,
  });
  test(
    'unlabelled catalogue and full-width titles merit a directory lookup only',
    () {
      expect(parse('千与千寻')?.level, 1);
      expect(parse('🎬 千与千寻 （２００１） ⭐9.4')?.level, 2);
      expect(parse('千与千寻 千と千尋の神隠し', year: '2001', source: 'aipan')?.level, 2);
      expect(parse('🗄 资源名称：千与千寻 (2001) 4K')?.level, 3);
      expect(parse('Spirited.Away.2001.2160p')?.level, 3);
      expect(parse('千与千寻', host: 'pan.baidu.com'), isNull);
    },
  );
  test(
    'remakes, albums, commentaries and misleading subtitles are not film results',
    () {
      for (final text in [
        '千与千寻2 (2001) 4K',
        '千与千寻前传',
        '千与千寻 (2020) 4K',
        '千与千寻 (2001) 1080P',
        '千与千寻(2001) 4K 原声专辑',
        '千与千寻(2001) 4K 花絮',
        'Spirited Away (2001) soundtrack',
        '千与千寻(2001) 院线解说 4K',
        '千与千寻第二季 4K',
      ]) {
        expect(parse(text), isNull, reason: text);
      }
      expect(parse('千与千寻', year: '2020', source: 'aipan'), isNull);
      expect(parse('千与千寻 Part II', year: '2001', source: 'aipan'), isNull);
    },
  );
  test(
    'per-file resolution dominates the share text and hidden names remain separate',
    () {
      expect(
        QuarkFile(
          'movie.4K.mkv',
          9000000000,
          1920,
          1080,
        ).eligible(tagged: true),
        isFalse,
      );
      expect(
        QuarkFile(
          'movie.1080p.mkv',
          9000000000,
          3840,
          2160,
        ).eligible(tagged: true),
        isFalse,
      );
      expect(
        QuarkFile('movie.mkv', 9000000000, 3840, 1600).eligible(tagged: false),
        isTrue,
      );
      expect(
        QuarkFile('movie.mkv', 9000000000, 0, 0).eligible(tagged: false),
        isFalse,
      );
      expect(
        (QuarkFile(
          'movie.mkv',
          9000000000,
          3840,
          2160,
        )..needsIdentity = true).status,
        '片名待核对',
      );
      expect(
        (QuarkFile(
          'movie.mkv',
          9000000000,
          3840,
          2160,
        )..blocked = 23018).status,
        '未获免转存权限',
      );
    },
  );
  test('signed links must be first party, HTTPS, and on the default port', () {
    expect(
      CinemaQuarkDrive.servesFile(Uri.parse('https://files.quark.cn/movie')),
      isTrue,
    );
    for (final raw in [
      'http://files.quark.cn/movie',
      'https://files.quark.cn:444/movie',
      'https://quark.cn.evil.example/movie',
      'https://user@files.quark.cn/movie',
      'https://notquark.cn/movie',
    ]) {
      expect(CinemaQuarkDrive.servesFile(Uri.parse(raw)), isFalse, reason: raw);
    }
  });
  test('check actual video signature before presenting a playback action', () {
    expect(
      CinemaQuarkDrive.mediaHeader([
        0x1a,
        0x45,
        0xdf,
        0xa3,
        ...List.filled(8, 0),
      ]),
      isTrue,
    );
    expect(
      CinemaQuarkDrive.mediaHeader([0, 0, 0, 24, ...'ftypisom'.codeUnits]),
      isTrue,
    );
    expect(
      CinemaQuarkDrive.mediaHeader('<html>login required</html>'.codeUnits),
      isFalse,
    );
    expect(CinemaQuarkDrive.mediaHeader([]), isFalse);
  });
  test(
    'first-party headers never follow even a same-server redirect',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final base = Uri.parse('http://127.0.0.1:${server.port}');
      final client = cloudClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      final arrivals = <String?>[];
      server.listen((r) async {
        arrivals.add(r.headers.value('x-test-scope'));
        if (r.uri.path == '/file') {
          r.response.statusCode = 302;
          r.response.headers.set('location', '/cdn');
        } else {
          r.response.statusCode = 206;
          r.response.headers.set('content-range', 'bytes 0-1/123');
          r.response.add([42, 25]);
        }
        await r.response.close();
      });
      final file = CloudMedia(
        Uri.parse('naku-cloud:test'),
        base,
        123,
        (_) async => (url: base.resolve('/file'), length: 123, version: 'v1'),
        authorizeFirstHop: (r, url) async {
          r.headers.set('x-test-scope', 'first');
        },
      );
      final res = await CloudOrigin(file).range(client, 0, 2);
      expect(await res.expand((e) => e).toList(), [42, 25]);
      expect(arrivals, ['first', null]);
    },
  );

  test(
    'director collections are only directory leads with explicit film evidence',
    () {
      final target = OriginalWork(
        names: ['恋恋风尘', 'Dust in the Wind'],
        years: {'1986'},
      );
      CloudShare? hint(String listed) => CloudShare.parse(target, {
        'url': 'https://pan.quark.cn/s/movie123',
        'source': 'gotopan',
        'note': '【标题】：侯孝贤 导演作品合集',
        'listed': listed,
      });
      expect(hint('恋恋风尘')?.level, 0);
      expect(hint('恋恋风尘')?.files, isEmpty);
      expect(hint('悲情城市'), isNull);
      expect(hint(''), isNull);
      expect(
        target.matchRelease('Dust.in.the.Wind.1986.BluRay.mkv', tagged4K: true),
        isNotNull,
      );
      expect(
        target.matchRelease('Dust.in.the.Wind.2025.BluRay.mkv', tagged4K: true),
        isNull,
      );
    },
  );
  test('catalogue translations stay local to an exact dated hit', () {
    final target = OriginalWork(names: ['千与千寻'], years: {'2001'});
    CloudShare? hint(String year) => CloudShare.parse(target, {
      'url': 'https://pan.quark.cn/s/movie123',
      'source': 'aipan',
      'note': '千与千寻 千と千尋の神隠し',
      'aka': 'Spirited Away / 神隐少女(台)|信息',
      'year': year,
    });
    expect(
      hint('2001')?.localWork?.names,
      containsAll(['千と千尋の神隠し', 'Spirited Away', '神隐少女']),
    );
    expect(target.names, ['千与千寻']);
    expect(hint('2002'), isNull);
  });
  test('the known title can occur only in a dated catalogue alias', () {
    final title = OriginalWork(
      names: ['The Shawshank Redemption'],
      years: {'1994'},
    );
    CloudShare? candidate(String name, String year, String alias) =>
        CloudShare.parse(title, {
          'url': 'https://pan.quark.cn/s/movie123',
          'note': name,
          'source': 'aipan',
          'year': year,
          'aka': alias,
        });
    const alias = '刺激1995(台) / The Shawshank Redemption';
    final hit = candidate('肖申克的救赎', '1994', alias);
    expect(hit?.localWork?.names, contains('肖申克的救赎'));
    expect(
      CinemaCloudIndex.matches(hit!.localWork!, '/肖申克的救赎.1994.2160p.mkv'),
      isTrue,
    );
    expect(title.names, ['The Shawshank Redemption']);
    expect(candidate('肖申克的救赎', '1995', alias), isNull);
    expect(candidate('肖申克的救赎', '', 'The Shawshank Redemption'), isNull);
    expect(candidate('肖申克的救赎', '1994', 'The Shawshank Redemption 2'), isNull);
    expect(candidate('肖申克的救赎2', '1994', alias), isNull);
  });
  test(
    'reject non-video grants, separate first byte from slow sustained reads',
    () async {
      final header = [0, 0, 0, 24, ...'ftypisom'.codeUnits];
      expect(
        await CinemaQuarkDrive.slowStream(Stream.value(header), 12),
        isFalse,
      );
      expect(
        await CinemaQuarkDrive.slowStream(
          Stream.fromIterable([
            header,
            [1, 2, 3],
          ]),
          15,
          budget: Duration.zero,
        ),
        isTrue,
      );
      await expectLater(
        CinemaQuarkDrive.slowStream(Stream.value(header), 15),
        throwsFormatException,
      );
      await expectLater(
        CinemaQuarkDrive.slowStream(
          Stream.value('<html>error page</html>'.codeUnits),
          100,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'a slow grant loses the automatic race but stays available for manual play',
    () {
      final now = DateTime.now();
      OriginalEdition edition(String key, DateTime? slow) {
        final id = Uri.parse('naku-cloud:$key');
        final file = CloudMedia(
          id,
          Uri.parse('https://files.quark.cn'),
          10000000000,
          (_) async => throw UnimplementedError(),
          slowAt: slow,
        );
        return OriginalEdition.fromOnline(
          key,
          OriginalOnline(OriginalTransport.cloud, id, cloud: file),
          size: file.length,
        );
      }

      final slow = edition('slow', now), normal = edition('normal', null);
      final matches = OriginalMatches(work, [slow, normal]);
      final engine = CinemaOriginalEngine();
      expect(engine.preferred(matches)?.edition, normal);
      expect(
        engine.preferred(matches, preferredHash: slow.hash)?.edition,
        slow,
      );
      expect(
        engine.preferred(matches, excluding: {normal.hash})?.edition,
        slow,
      );
      expect(
        slow.online!.cloud!.limitedAt(now.add(const Duration(minutes: 3))),
        isFalse,
      );
    },
  );

  test('FLAC is a valid audio track on a film, not always a music album', () {
    final movie = OriginalWork(names: ['恋恋风尘'], years: {'1986'});
    const path =
        '/侯孝贤作品合集【2025-01-21】/侯孝贤作品合集/恋恋风尘/[恋恋风尘].Dust.In.The.Wind.1986.BluRay.1080p.x264.FLAC-CMCT.mkv';
    expect(cloudDirectoryMatch(movie, path), isTrue);
    expect(
      cloudDirectoryMatch(movie, path.replaceAll('1986', '2025')),
      isFalse,
    );
    expect(
      cloudDirectoryMatch(movie, path.replaceAll('.mkv', '.flac')),
      isFalse,
    );
    expect(
      cloudDirectoryMatch(movie, path.replaceAll('BluRay', 'Trailer')),
      isFalse,
    );
    expect(CinemaCloudIndex.matches(movie, path, tagged4K: true), isFalse);
  });
  test(
    'dual script catalogue can lead to an independently matching dated file',
    () {
      final work = OriginalWork(
        names: ['无间道', 'Infernal Affairs'],
        years: {'2002'},
      );
      final share = CloudShare.parse(work, {
        'source': 'aipan',
        'note': '无间道 無間道',
        'year': '2002',
        'url': 'https://pan.quark.cn/s/movie123',
      });
      expect(share?.level, 2);
      expect(
        CinemaCloudIndex.matches(
          share?.localWork ?? work,
          '/Infernal Affairs (2002) - 2160p UHD HDR10 HEVC DTS-HD MA 5.1.mkv',
        ),
        isTrue,
      );
      expect(
        CinemaCloudIndex.matches(
          share?.localWork ?? work,
          '/Infernal Affairs II (2003) 2160p.mkv',
        ),
        isFalse,
      );
    },
  );
  test(
    'keep the numbered translated subtitle and reject other franchise instalments',
    () {
      final work = OriginalWork(names: ['大话西游之大圣娶亲'], years: {'1995'});
      final share = CloudShare.parse(work, {
        'source': 'aipan',
        'note': '大话西游之大圣娶亲 西遊記大結局之仙履奇緣',
        'year': '1995',
        'aka': 'A Chinese Odyssey Part Two - Cinderella / 西遊記大結局之仙履奇緣',
        'url': 'https://pan.quark.cn/s/movie123',
      });
      final local = share!.localWork!;
      const path =
          '/大话西游之大圣娶亲.A.Chinese.Odyssey.Part.II.Cinderella.1995.2160p.UHD.Blu-Ray.60fps.mkv';
      expect(CinemaCloudIndex.matches(local, path), isTrue);
      expect(
        CinemaCloudIndex.matches(local, path.replaceFirst('Part.II', 'Part.I')),
        isFalse,
      );
      expect(
        CinemaCloudIndex.matches(local, path.replaceFirst('.Cinderella', '')),
        isFalse,
      );
      expect(CinemaCloudIndex.matches(work, path), isFalse);
    },
  );
  test(
    'large range sampling stops at its byte limit instead of reading the rest',
    () async {
      final header = [0, 0, 0, 24, ...'ftypisom'.codeUnits];
      Stream<List<int>> packets() async* {
        yield header;
        yield List.filled(512 << 10, 0);
        fail('Should stop sampling the file');
      }

      expect(await CinemaQuarkDrive.slowStream(packets(), 12 << 20), isFalse);
    },
  );

  test(
    'an added subtitle on a bilingual file still needs exact ordinal, title and date',
    () {
      final film = OriginalWork(
        names: ['大话西游之大圣娶亲', 'A Chinese Odyssey Part Two'],
        years: {'1995'},
      );
      const path =
          '/大话西游之大圣娶亲.A.Chinese.Odyssey.Part.II.Cinderella.1995.2160p.UHD.Blu-Ray.60fps.mkv';
      expect(CinemaCloudIndex.matches(film, path), isTrue);
      final disc = path.replaceFirst('2160p', '1080p');
      expect(CinemaCloudIndex.matches(film, disc), isTrue);
      expect(originalLowerResolution(disc), isTrue);
      // A release name may nominate the encode but cannot prove its track.
      final unprobed = QuarkFile(disc, 4000000000, 1920, 1080);
      expect(unprobed.verifiedSize, isEmpty);
      expect(unprobed.bluRay1080, isFalse);
      for (final other in [
        path.replaceFirst('Part.II', 'Part.I'),
        path.replaceFirst('1995', '2021'),
        path.replaceFirst('Cinderella', 'Trailer'),
        disc.replaceFirst('Part.II', 'Part.I'),
        disc.replaceFirst('1995', '2021'),
        disc.replaceFirst('Cinderella', 'Trailer'),
        disc.replaceFirst('UHD.Blu-Ray.', ''),
        disc.replaceFirst('UHD.Blu-Ray', 'WEB-DL'),
        disc.replaceFirst('1080p', '720p'),
        path.replaceFirst('大话西游之大圣娶亲', '大话西游之月光宝盒'),
        path.replaceFirst('Cinderella', 'Chapter.II'),
        path.replaceFirst('A.Chinese.Odyssey', 'Other.Story'),
      ]) {
        expect(CinemaCloudIndex.matches(film, other), isFalse, reason: other);
      }
    },
  );
  test(
    'retry hints preserve no media grants and expire or clear on configuration changes',
    () {
      final now = DateTime.now();
      final hints = CloudDirectoryHints();
      final share = parse('千与千寻')!;
      hints.remember(work, share, now);
      expect(hints.recall(work, now), isEmpty);
      final file = QuarkFile('video.mkv', 9999999999, 3840, 2160)
        ..resolve = (_) async => throw UnimplementedError();
      share.files.add(file);
      hints.remember(work, share, now);
      final next = hints.recall(work, now).single;
      expect(next.files, isEmpty);
      expect(next.inspected, isFalse);
      expect(next.link, share.link);
      expect(
        hints.recall(OriginalWork(names: work.names, years: {'1999'}), now),
        isEmpty,
      );
      expect(hints.recall(work, now.add(const Duration(minutes: 11))), isEmpty);
      for (final s in [
        CloudShare('夸克', 'movie', share.link, 'pass'),
        CloudShare('夸克', 'movie', share.link.replace(query: 'q=any'), ''),
      ]) {
        s.files.add(file);
        hints.remember(work, s, now);
      }
      expect(hints.recall(work, now), isEmpty);
      hints.remember(work, share, now);
      hints.clear();
      expect(hints.recall(work, now), isEmpty);
    },
  );
}
