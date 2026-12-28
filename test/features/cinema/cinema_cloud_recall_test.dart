import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';

import 'cinema_video_metadata_test.dart' show metadataBox, metadataMp4;

void main() {
  final series = OriginalWork(
    names: ['长夜之城', 'Night City'],
    years: {'2018'},
    season: 2,
    episode: 3,
    episodeCount: 8,
  );
  final film = OriginalWork(
    names: ['海边来信', 'Letters of 1900'],
    years: {'1998'},
  );
  CloudFilmHint? hint(OriginalWork work, String label) =>
      cloudFilmHint(work, {'note': label, 'source': 'yunsou'}, quark: true);

  test(
    'SE numbering needs the full identity, premiere, show scope and episode',
    () {
      OriginalWork target(int season) => OriginalWork(
        names: ['遥远世界', 'Far World'],
        years: {'2019'},
        season: season,
        episode: 1,
        episodeCount: 8,
      );
      const name =
          '遥远世界.Far.World.2019.NETFLIX.HEVC.2160P.ENGLISH.CHS.SE01 森林.mkv';
      expect(
        CinemaCloudIndex.matches(target(1), '/遥远世界/$name', tagged4K: true),
        isTrue,
      );
      expect(cloudNamedEpisodeNumber(target(1), name), 1);
      expect(
        CinemaCloudIndex.matches(target(2), '/遥远世界/$name', tagged4K: true),
        isFalse,
      );
      for (final bad in [
        '/另一部/$name',
        '/遥远世界 S02/$name',
        '/遥远世界/没有名字.SE01.mkv',
        for (final (old, next) in [
          ('SE01', 'SE02'),
          ('森林', '幕后特辑'),
          ('2019', '2020'),
          ('Far.World', 'Far.Town'),
          ('SE01', 'S02.SE01'),
          ('SE01', 'SE01-SE02'),
          ('2160P', '1080P'),
        ])
          '/遥远世界/${name.replaceFirst(old, next)}',
      ]) {
        expect(
          CinemaCloudIndex.matches(target(1), bad, tagged4K: true),
          isFalse,
          reason: bad,
        );
      }
    },
  );

  test(
    '2160-line academy ratio keeps its measured width and cannot upgrade HD',
    () {
      final f = QuarkFile('Film.2000.2160p.mkv', 38000000000, 2960, 2160);
      expect(f.eligible(tagged: true), isTrue);
      expect(f.verifiedSize, isEmpty);
      f.checkVideo(metadataMp4(width: 2960, height: 2160));
      expect(f.verifiedSize, '2960×2160');
      for (final (width, height) in [
        (1920, 1080),
        (2160, 3840),
        (2560, 1440),
        (2960, 1600),
      ]) {
        f.checkVideo(metadataMp4(width: width, height: height));
        expect(f.verifiedSize, isEmpty);
      }
      expect(
        QuarkFile(
          'Film.2000.2160p.mkv',
          40000000000,
          2960,
          2160,
        ).eligible(tagged: true),
        isFalse,
      );
    },
  );

  test(
    'masked full-width release checks space-delimited cast with exact names',
    () {
      const folder = '夏日K。_2016_剧情动画_东山次郎_v92r';
      const path = '/$folder/$folder.2016.2160p.UHD.BluRay.mkv';
      CloudFolderIdentity identity(
        String actors, {
        String label = '夏日记。 (2016) ⭐8.5',
      }) => cloudFolderIdentity(
        OriginalWork(
          names: ['夏日记。', 'Summer Story'],
          years: {'2016'},
          actors: actors,
        ),
        path,
        listing: label,
      );
      expect(identity('东山次郎 关原佳代子 林子'), CloudFolderIdentity.exact);
      expect(identity('李青　东山次郎'), CloudFolderIdentity.exact);
      expect(identity('东山次郎君 关原佳代子'), CloudFolderIdentity.none);
      expect(
        identity('东山次郎 关原佳代子', label: '夏日记2 (2016)'),
        CloudFolderIdentity.none,
      );
      expect(
        identity('东山次郎 关原佳代子', label: '夏日记 (2019)'),
        CloudFolderIdentity.none,
      );
    },
  );

  test(
    'season ranges and catch-up notes nominate a folder, never a different episode',
    () {
      for (final title in [
        '长夜之城 S01-S03季全集 4K 高码率 1080P 国英双语',
        '长夜之城1-3季（更新S03E06集）',
        '美剧：长夜之城1～4季中文字幕',
        '长夜之城 第五季 [2025][附前4季]',
        '长夜之城 Night City (2018) S06E01-S06E04 4K [附前五季]',
        '【收藏版】长夜之城 5季全 4K 中字外挂字幕',
        'C 长夜之城 1-4季',
      ]) {
        expect(hint(series, title), isNotNull, reason: title);
        expect(
          CinemaCloudIndex.matches(
            series,
            '/长夜之城/第三季/03.mkv',
            tagged4K: true,
            listingTitle: title,
          ),
          isFalse,
        );
      }
      for (final title in [
        '长夜之城 S03-S05 4K',
        '长夜之城 第五季 [附前1季]',
        '长夜之城 前传 全3季 4K',
        '长夜之城第三季',
        '长夜之城 1-4季 1080P',
        '长夜之城第五季 幕后花絮 [附前4季]',
        '另一个长夜之城 全4季 4K',
      ]) {
        expect(hint(series, title), isNull, reason: title);
      }
    },
  );
  test(
    'mixed resolution parent cannot hide a real 2160p child or qualify the 1080p one',
    () {
      QuarkFile file(String name) =>
          QuarkFile('/长夜之城 1080p+4K/$name', 3000000000, 3840, 2160);
      expect(
        file('Night.City.S02E03.2160p.mkv').eligible(tagged: false),
        isTrue,
      );
      expect(
        file('Night.City.S02E03.1080p.mkv').eligible(tagged: true),
        isFalse,
      );
      expect(
        QuarkFile(
          '/1080p/长夜之城.S02E03.2160p.mkv',
          3000000000,
          3840,
          2160,
        ).eligible(tagged: true),
        isFalse,
      );
      expect(
        CinemaCloudIndex.matches(
          series,
          '/长夜之城 全三季 1080P+4K/第2季/03.mkv',
          tagged4K: true,
        ),
        isTrue,
      );
      for (final bad in [
        '/长夜之城 全三季 1080P+4K/03.mkv',
        '/长夜之城 全三季 1080P+4K/S02/04.mkv',
        '/长夜之城 全三季 1080P+4K/S02/03.1080P.mkv',
        '/另一部 全三季 1080P+4K/S02/03.mkv',
      ]) {
        expect(
          CinemaCloudIndex.matches(series, bad, tagged4K: true),
          isFalse,
          reason: bad,
        );
      }
    },
  );
  test('verified title numbers survive rankings and release labels', () {
    const filename =
        '013.海边来信.Letters.of.1900.1998.PROPER.UHD.BluRay.2160p.mkv';
    expect(hint(film, filename)?.level, 3);
    expect(
      CinemaCloudIndex.matches(film, '/榜单/$filename', tagged4K: true),
      isTrue,
    );
    for (final title in [
      '海边来信 内嵌中英双字 1998 4K',
      '海边来信 Letters of 1900 2160p Remux (1998) 中文字幕',
      '042.海边来信 32.13 GB',
      'H-海边来信.Letters.of.1900.1998.UHD.mkv',
    ]) {
      expect(hint(film, title), isNotNull, reason: title);
    }
    for (final title in [
      '海边来信 2 内嵌中英双字 1998 4K',
      '013.海边来信.1997.4K.mkv',
      '042.海边来信2 32.13 GB',
      '海边来信(1998)预告 4K',
      '海边来信(1998) 1080P',
      '海边来信 (2018) (1998) 4K',
    ]) {
      expect(hint(film, title), isNull, reason: title);
    }
    expect(
      CinemaCloudIndex.matches(
        film,
        '/海边来信/013.海边来信2.1998.2160p.mkv',
        tagged4K: true,
      ),
      isFalse,
    );
  });
  test(
    'a parent collection is searched without making an alias for the whole franchise',
    () {
      final work = OriginalWork(
        names: ['漫游者1：深海远航', 'Voyagers: Into the Deep'],
        years: {'2010'},
      );
      final first = cloudQueryNames(work);
      final follow = cloudRetryNames(work, first);
      expect({
        ...publicCatalogueNames(first),
        ...publicCatalogueNames(follow),
      }, containsAll(['深海远航', '漫游者']));
      expect(work.keys, isNot(contains('漫游者')));
      expect(hint(work, '漫游者三部曲合集 4K')?.level, 0);
      expect(hint(work, '漫游者2：重返深海 (2010) 4K'), isNull);
      expect(
        CinemaCloudIndex.matches(
          work,
          '/漫游者三部曲/漫游者2重返深海.2010.2160p.mkv',
          tagged4K: true,
        ),
        isFalse,
      );
      expect(
        CinemaCloudIndex.matches(
          work,
          '/漫游者三部曲/漫游者1深海远航.2010.2160p.mkv',
          tagged4K: true,
        ),
        isTrue,
      );
    },
  );

  test(
    'only corroborated numbered or abbreviated single movies inherit identity',
    () {
      final film = OriginalWork(
        names: ['暮色2', 'Twilight: Part Two'],
        years: {'2024'},
      );
      CloudFolderIdentity identify(
        String path, {
        String listing = '暮色2 (2024) 4K',
      }) => cloudFolderIdentity(film, path, listing: listing);
      const dotted = '/暮色2/T.P.2024.2160p.BluRay.mkv';
      expect(identify(dotted), CloudFolderIdentity.exact);
      expect(identify(dotted, listing: '暮色3 (2024)'), CloudFolderIdentity.none);
      for (final bad in [
        '/暮色/T.P.2024.2160p.mkv',
        '/暮色2/T.S.2024.2160p.mkv',
        '/暮色2/T.P.2025.2160p.mkv',
        '/暮色2/T.P.2024.2160p.trailer.mkv',
        '/暮色2/T.P.2024.1080p.mkv',
        '/暮色2/T.P.2024.2160p.S01E03.mkv',
        '/暮色2/T.P.2024.2160p.1998.mkv',
        '/T.P.2024.2160p.mkv',
      ]) {
        expect(identify(bad), CloudFolderIdentity.none, reason: bad);
      }
      final member = QuarkFile(dotted, 4000000000, 3840, 2160);
      member.matchFolder(identify(dotted), oneMember: false);
      expect(member.manualOnly, isTrue);
      final chapter = OriginalWork(names: ['漫游者1：深海远航'], years: {'2010'});
      CloudFolderIdentity identifyPart(String label) => cloudFolderIdentity(
        chapter,
        '/漫游者1：深海远航/$label.mp4',
        listing: '漫游者1：深海远航 (2010)',
      );
      expect(identifyPart('1.深海远航.60FPS'), CloudFolderIdentity.exact);
      for (final bad in ['2.深海远航', '1.深海远航2', '1.深海远航.预告', '1.深海远航.1999']) {
        expect(identifyPart(bad), CloudFolderIdentity.none, reason: bad);
      }
    },
  );
  test(
    'mixed directory labels survive every directory gate including season coverage',
    () {
      expect(cloudLowerRendition('/全集/4K 1080P/第二季', directory: true), isFalse);
      expect(
        cloudLowerRendition('/全集/4K 1080P/1080P', directory: true),
        isTrue,
      );
      expect(cloudLowerRendition('/全集/第二季 4K 1080P', directory: true), isFalse);
      expect(cloudLowerRendition('/全集/第二季/03.4K.1080P.mkv'), isTrue);
    },
  );
  test('a dated base and repeated season number are directory leads only', () {
    final first = OriginalWork(
      names: ['风之城', 'City of Wind'],
      years: {'2016'},
      season: 1,
      episode: 2,
    );
    expect(hint(first, '风之城 (2016)'), isNotNull);
    expect(hint(first, '风之城 (2017)'), isNull);
    expect(hint(first, '风之城 (2016) 续集'), isNull);
    final second = OriginalWork(
      names: ['风之城', 'City of Wind II'],
      years: {'2020'},
      season: 2,
      episode: 2,
    );
    expect(hint(second, '风之城 第二季 City of Wind Season 2 (2020)'), isNotNull);
    expect(hint(second, '风之城 第二季 City of Wind Season 3 (2020)'), isNull);
    expect(hint(second, '风之城 第二季 City of Wind Season 2 (2016)'), isNull);
    expect(hint(second, '风之城 第二季 City of Light Season 2 (2020)'), isNull);
    expect(hint(second, '风之城 (2020)'), isNull);
    bool episode(
      String leaf, {
      String parent = '风之城 第二季 City of Wind Season 2 (2020)',
    }) => CinemaCloudIndex.matches(second, '/$parent/$leaf', tagged4K: true);
    const file = 'City.of.Wind.II.EP02.2020.HKG.UHD.Blu-ray.2160p.mkv';
    expect(episode(file), isTrue);
    expect(
      episode(file, parent: '风之城 第一季 City of Wind Season 1 (2016)'),
      isFalse,
    );
    expect(episode(file, parent: '另一部剧 S02 (2020)'), isFalse);
    expect(episode(file.replaceFirst('EP02', 'EP01')), isFalse);
    expect(episode(file.replaceFirst('2020', '2021')), isFalse);
    expect(episode(file.replaceFirst('Wind', 'Light')), isFalse);
    expect(episode(file.replaceFirst('EP02', 'EP02-03')), isFalse);
    expect(episode(file.replaceFirst('UHD', 'EP03')), isFalse);
    expect(episode(file.replaceFirst('HKG', 'Special')), isFalse);
  });

  test(
    'a numbered Chinese episode title is neither a whole season nor a different member',
    () {
      bool match(String name) => CinemaCloudIndex.matches(
        series,
        '/长夜之城 1-3季 4K+1080P/长夜之城 S02 2018 4K（全8集）/$name',
        tagged4K: true,
      );
      expect(match('长夜之城 第二季 03 月球.2160p.mkv'), isTrue);
      expect(match('长夜之城 第二季 03 月球2160p.mkv'), isTrue);
      expect(match('长夜之城 S02.03.月球 4K.mkv'), isTrue);
      for (final file in [
        '长夜之城 第二季 02 岛屿.2160p.mkv',
        '长夜之城 第一季 03 月球.2160p.mkv',
        '长夜之城 第二季 03 月球.1080P.mkv',
        '长夜之城 第二季 03-05 月球.2160p.mkv',
        '长夜之城 第二季 03 月球 花絮.2160p.mkv',
        '长夜之城 第二季 03 特别篇.2160p.mkv',
        '长夜之城 第二季 03 集全.2160p.mkv',
        '长夜之城 第二季 03 预告.2160p.mkv',
        '长夜之城 第二季 03 月球 E04.2160p.mkv',
        '另一座城 第二季 03 月球.2160p.mkv',
      ]) {
        expect(match(file), isFalse, reason: file);
      }
    },
  );

  test(
    'series of films is inspected but cannot authorize a sequel or a random file',
    () {
      expect(hint(film, '海边来信(三部合集)【4K】')?.level, 0);
      expect(hint(film, '海边来信2(三部合集) 4K'), isNull);
      expect(hint(film, '海边来信作品解说合集'), isNull);
      for (final file in [
        '海边来信2.1998.2160p.mkv',
        '海边来信.2019.4K.mkv',
        'movie.2160p.mkv',
      ]) {
        expect(
          CinemaCloudIndex.matches(film, '/海边来信(三部合集)/$file', tagged4K: true),
          isFalse,
          reason: file,
        );
      }
    },
  );

  test(
    'directory reuse is exclusive and scoped to a single network and origin',
    () {
      final slot = CatalogueIdleConnection();
      final endpoint = Uri.parse('https://index.example.test/v1/catalogue');
      final first = HttpClient(), second = HttpClient();
      expect(slot.take(endpoint, 1), isNull);
      slot.save(first, endpoint, 1);
      expect(slot.take(endpoint, 1), same(first));
      expect(slot.take(endpoint, 1), isNull);
      slot.save(first, endpoint, 1);
      expect(slot.take(endpoint, 2), isNull);
      slot.save(second, endpoint, 2);
      expect(
        slot.take(Uri.parse('https://other.example.test/v1/catalogue'), 2),
        isNull,
      );
      expect(slot.take(endpoint, 2), isNull);
      slot.close();
    },
  );
  test('a reused connection expires without another lookup', () async {
    final slot = CatalogueIdleConnection(ttl: Duration.zero);
    final uri = Uri.https('index.example.test', '/v1/catalogue');
    slot.save(HttpClient(), uri, 1);
    await Future<void>.delayed(Duration.zero);
    expect(slot.take(uri, 1), isNull);
    slot.close();
  });

  test(
    'MP4 index overlaps sampling, never retries or infers a track from a timeout',
    () async {
      const size = 12000000000, tail = size - 5000000;
      final ftyp = metadataBox('ftyp', List.filled(16, 0));
      final head = Uint8List(4096)
        ..setAll(0, ftyp)
        ..setAll(ftyp.length + 4, 'mdat'.codeUnits);
      ByteData.sublistView(head)
        ..setUint32(ftyp.length, 1)
        ..setUint64(ftyp.length + 8, tail - ftyp.length);
      final complete = Completer<void>();
      var count = 0;
      final probe = QuarkMp4Probe(size, (start, end) async {
        count++;
        expect(start, tail);
        expect(end - start, lessThanOrEqualTo(96 << 10));
        await complete.future;
        final bytes = Uint8List(end - start)
          ..setAll(0, metadataMp4(width: 3840, height: 1600));
        ByteData.sublistView(bytes).setUint32(0, size - tail);
        return bytes;
      });
      probe.start(Uint8List.sublistView(head, 0, 30));
      expect(count, 0);
      probe.start(head);
      expect(count, 1);
      probe.start(head);
      complete.complete();
      final video = await probe.finish(head);
      expect((video?.width, video?.height), (3840, 1600));
      expect(count, 1);
      final denied = QuarkMp4Probe(
        size,
        (_, _) async => throw QuarkRequestError(23018),
      );
      denied.start(head);
      await Future<void>.delayed(Duration.zero);
      await expectLater(denied.finish(head), throwsA(isA<QuarkRequestError>()));
      final timed = QuarkMp4Probe(
        size,
        (_, _) => Completer<Uint8List>().future,
        budget: Duration.zero,
      );
      timed.start(head);
      expect(await timed.finish(head), isNull);
      final bad = QuarkMp4Probe(size, (_, _) => fail('invalid container'));
      bad.start(Uint8List(512));
      expect(await bad.finish(Uint8List(512)), isNull);
    },
  );
}
