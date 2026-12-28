import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'cinema_video_metadata_test.dart' show metadataBox, metadataMp4;

class _OfflineChannel extends CinemaPanSearch {
  int runs = 0;
  @override
  bool get available => true;
  @override
  Future<void> search(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    runs++;
    if (runs == 1) result({'channels_unreachable': true});
  }
}

class _IndependentCatalogue extends _OfflineChannel {
  _IndependentCatalogue(this.permitted);
  final bool permitted;
  final followups = <List<String>>[];
  @override
  Future<void> search(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    runs++;
    result({'channels_unreachable': true});
    result({'catalogue_retry_allowed': permitted});
  }

  @override
  Future<void> retryCatalogue(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    followups.add(publicCatalogueNames(names));
  }
}

void main() {
  test(
    'unreachable local channels only retry a healthy independent directory once',
    () async {
      for (final permitted in [true, false]) {
        final worker = _IndependentCatalogue(permitted);
        final service = CinemaCloudIndex.quark(
          const CinemaCloudConfig(bundled: true, quark: true),
          worker,
        );
        await service.search(
          OriginalWork(names: ['春水', 'Spring Water'], years: {'2000'}),
          (_) => fail('no physical media'),
          current: () => true,
        );
        expect(worker.runs, 1);
        expect(worker.followups, hasLength(permitted ? 1 : 0));
        if (permitted) {
          expect(worker.followups.single.first, 'Spring Water');
          expect(worker.followups.single, contains('春水 2160p'));
        }
      }
    },
  );
  test(
    'one failed channel host does not permanently suppress other routes',
    () {
      final at = DateTime.utc(2026);
      final health = PanSearchHealth();
      expect(health.environment(1, at), isEmpty);
      health.channelsFailed(1, at);
      expect(health.environment(1, at), {'NAKU_CHANNEL_PAUSE': '1'});
      expect(health.environment(2, at), isEmpty);
      health.rateLimited(95, at);
      health.rateLimited(1, at);
      expect(health.environment(2, at), {'NAKU_MEDIA_PAUSE': '1'});
      expect(health.environment(1, at.add(const Duration(seconds: 60))), {
        'NAKU_MEDIA_PAUSE': '1',
      });
      expect(
        health.environment(1, at.add(const Duration(seconds: 95))),
        isEmpty,
      );
    },
  );

  test(
    'catalogue URL is fixed HTTPS and result rows contain only public IDs',
    () {
      const endpoint = 'https://index.example.test/v1/catalogue';
      expect(publicCatalogueUri(endpoint).toString(), endpoint);
      for (final value in [
        '',
        'http://index.example.test/v1/catalogue',
        'https://name:pass@index.example.test/v1/catalogue',
        'https://index.example.test:8080/v1/catalogue',
        '$endpoint?k=q',
        '$endpoint#secret',
        '$endpoint/redirect',
      ]) {
        expect(publicCatalogueUri(value), isNull, reason: value);
      }
      expect(publicCatalogueRows(null), isEmpty);
      final data = publicCatalogueRows({
        'hits': [
          {'id': 'q12abc', 'title': '秋日（2002）'},
          {'id': '../outside', 'title': '秋日（2002）'},
          {'id': 'q12abc', 'title': '秋日（2002）', 'url': 'https://other.invalid'},
          {'id': 'q12abc', 'title': '秋日 提取码 T123'},
          {'id': 'q12abc', 'title': 'https://other.invalid'},
          {'id': 'q12abc', 'title': '另一行\n秋日'},
          {'id': 'x?pwd=11', 'title': '秋日'},
          {'id': 'q12abc', 'title': '秋日', 'password': 'code'},
        ],
      });
      expect(data.single, {
        'source': 'nakuCatalogue',
        'note': '秋日（2002）',
        'url': 'https://pan.quark.cn/s/q12abc',
      });
      expect(
        CloudShare.parse(
          OriginalWork(names: ['秋日'], years: {'2012'}),
          data.single,
        ),
        isNull,
      );
      expect(
        CloudShare.parse(
          OriginalWork(names: ['秋日'], years: {'2002'}),
          data.single,
        ),
        isNotNull,
      );
    },
  );

  test(
    'short titles try known year and season without exposing account data',
    () {
      expect(publicCatalogueNames(['秋日', 'Autumn', '秋日 4K', '秋日 2002', '别名']), [
        '秋日',
        'Autumn',
        '秋日 4K',
        '秋日 2002',
      ]);
      expect(
        publicCatalogueNames(['短剧', 'Series', '短剧 S01', '短剧 S01', '短剧 第一季']),
        ['短剧', 'Series', '短剧 S01'],
      );
      expect(publicCatalogueNames(['长长的冬季', 'Winter', '长长的冬季 4K']), [
        '长长的冬季',
        'Winter',
      ]);
      expect(
        publicCatalogueNames([
          'http://x.test',
          '提取码 aa',
          'a\nb',
          '-',
          'Cookie: abc',
          'Token: test',
        ]),
        isEmpty,
      );
    },
  );

  test('long shows reserve one slot for local and one for season code', () {
    expect(
      publicCatalogueNames([
        '远方的城市',
        'Distant City',
        '远方的城市 S02',
        '远方的城市第二季',
        'Distant City S02',
        '远方的城市第2季',
      ]),
      ['远方的城市', 'Distant City', '远方的城市 S02', '远方的城市第二季'],
    );
  });

  test(
    'catalogue streams complete UTF-8 records through malformed or truncated rows',
    () async {
      const first = '{"hits":[{"title":"春水","id":"q12345"}]}';
      const next =
          '{"hits":[{"title":"春水","id":"q12345"},{"title":"春水 1995","id":"q22222"}]}';
      final bytes = utf8.encode('$first\nmalformed\n$next\n{"hits":');
      final items = await catalogueBatches(
        Stream.fromIterable(bytes.map((e) => [e])),
        streaming: true,
      ).toList();
      expect(items.map((v) => v.single['note']), ['春水', '春水 1995']);
      final cached = await catalogueBatches(
        Stream.value(utf8.encode(next)),
        streaming: false,
      ).single;
      expect(cached.map((v) => v['note']), ['春水', '春水 1995']);
    },
  );

  test(
    'reject excessive bytes but retain prior batches and cap total records',
    () async {
      String block(int start) => jsonEncode({
        'hits': [
          for (int i = 0; i < 60; i++)
            {'id': 'q12345_${i + start}', 'title': '片名'},
        ],
      });
      final a = utf8.encode('${block(0)}\n');
      final b = utf8.encode('${block(45)}\n');
      final items = await catalogueBatches(
        Stream.fromIterable([a, b]),
        streaming: true,
      ).toList();
      expect(items.expand((r) => r).length, 100);
      await expectLater(
        catalogueBatches(
          Stream.fromIterable([a, Uint8List(128 * 1024)]),
          streaming: true,
        ),
        emitsInOrder([
          hasLength(60),
          emitsError(isA<FormatException>()),
          emitsDone,
        ]),
      );
    },
  );

  test(
    'a consumer can finish before the remaining directory response',
    () async {
      var stopped = false;
      Stream<List<int>> stream() async* {
        try {
          yield utf8.encode('{"hits":[{"title":"春水","id":"q12345"}]}\n');
          fail('more data requested after cancellation');
        } finally {
          stopped = true;
        }
      }

      expect(
        (await catalogueBatches(
          stream(),
          streaming: true,
        ).first).single['note'],
        '春水',
      );
      expect(stopped, isTrue);
    },
  );

  test('ranked and bilingual titles nominate actual directories only', () {
    final work = OriginalWork(names: ['寒潮', 'Cold Wave'], years: {'2015'});
    CloudShare? find(String title) => CloudShare.parse(work, {
      'note': title,
      'url': 'https://pan.quark.cn/s/test11',
      'source': 'yunsou',
    });
    for (final title in ['Top009.寒潮.mkv', '012.寒潮（2015）', '寒潮 Cold Wave']) {
      final result = find(title);
      expect(result, isNotNull, reason: title);
      expect(result!.files, isEmpty);
    }
    for (final title in [
      '009.寒潮2（2015）',
      '009.寒潮（2016）',
      '009.寒潮 预告',
      '寒潮 Cold Wave 2',
      '012.寒潮.1080p.mkv',
      '009.寒潮 S02E01.mkv',
    ]) {
      expect(find(title), isNull, reason: title);
    }
  });

  test('channel exceptions never override the route of other catalogues', () {
    addTearDown(() => MacOSSystemProxy.setConfiguration({}));
    void configure(List<String> exceptions) =>
        MacOSSystemProxy.setConfiguration({
          'HTTPSEnable': 1,
          'HTTPSProxy': '127.0.0.1',
          'HTTPSPort': 7897,
          'ExceptionsList': exceptions,
        });
    const proxy = 'http://127.0.0.1:7897';
    configure(['t.me', '*.aipan.me', 'unknown.test']);
    expect(CinemaPanSearch.workerProxyEnvironment(), {
      'HTTPS_PROXY': proxy,
      'NO_PROXY': 't.me,www.aipan.me',
    });
    configure(['quark4k.com', 'wpys.cc', '*.451024.xyz']);
    expect(CinemaPanSearch.workerProxyEnvironment(), {
      'HTTPS_PROXY': proxy,
      'NO_PROXY': 'quark4k.com,apis.451024.xyz,wpys.cc',
    });
    configure([]);
    expect(CinemaPanSearch.workerProxyEnvironment(), {'HTTPS_PROXY': proxy});
    MacOSSystemProxy.setConfiguration({});
    expect(CinemaPanSearch.workerProxyEnvironment(), isEmpty);
  });

  test(
    'transport failure suppresses the redundant retry only in this search',
    () async {
      final worker = _OfflineChannel();
      final service = CinemaCloudIndex.quark(
        const CinemaCloudConfig(bundled: true, quark: true),
        worker,
      );
      final reports = <String>[];
      Future<void> search() => service.search(
        OriginalWork(names: ['春水', 'Spring Water'], years: {'2000'}),
        (_) => fail('no match'),
        current: () => true,
        unavailable: reports.add,
      );
      await search();
      expect(worker.runs, 1);
      expect(reports, ['PanSou']);
      await search();
      expect(worker.runs, 2);
      expect(reports, ['PanSou']);
    },
  );

  const folder = '沧S风D_2004_剧情爱情_张小云_b7z2';
  const features = '/$folder/$folder.2004.2160p.HEVC.mkv';
  OriginalWork local([String actors = '张小云 / 林阳']) => OriginalWork(
    names: ['苍山风笛', 'Summer Song'],
    years: {'2004'},
    actors: actors,
  );
  test('masked name needs title, year, repeated release and cast for auto', () {
    CloudFolderIdentity match(
      OriginalWork w,
      String file, {
      String label = '苍山风笛',
    }) => cloudFolderIdentity(w, file, listing: label);
    expect(match(local(), features), CloudFolderIdentity.exact);
    expect(match(local(''), features), CloudFolderIdentity.manual);
    expect(match(local('林阳'), features), CloudFolderIdentity.none);
    expect(match(local(), features, label: '苍山风笛2'), CloudFolderIdentity.none);
    expect(
      match(local(), features, label: '苍山风笛 (2007)'),
      CloudFolderIdentity.none,
    );
    for (final wrong in [
      features.replaceFirst('2004', '2003'),
      features.replaceFirst('b7z2', 't7z2'),
      features.replaceAll('2004', '2003'),
      features.replaceAll('2160p', '1080p'),
      features.replaceFirst('HEVC', 'HEVC.preview.trailer'),
      features.replaceAll('沧S风D', '另一部电影'),
      '/合集$features',
    ]) {
      expect(match(local(), wrong), CloudFolderIdentity.none, reason: wrong);
    }
    expect(
      match(
        OriginalWork(names: ['苍山风笛'], years: {'2004'}, season: 1, episode: 2),
        features,
      ),
      CloudFolderIdentity.none,
    );
    expect(cloudQueryNames(local()).join(' '), isNot(contains('张小云')));
  });

  test(
    'dated folder + complete international title can include a subtitle',
    () {
      CloudFolderIdentity check(String path) =>
          cloudFolderIdentity(local(), path, listing: '苍山风笛 (2004)');
      const good = '/苍山风笛 (2004)/Summer.Song.A.Day.In.Spring.2004.2160p.mkv';
      expect(check(good), CloudFolderIdentity.exact);
      for (final other in [
        good.replaceFirst('2004', '2014'),
        good.replaceFirst('2004.', '2009.'),
        good.replaceFirst('Song.', 'Songbook.'),
        good.replaceFirst('2004.', 'Part.II.2004.'),
        good.replaceFirst('In.Spring', 'Trailer'),
        good.replaceFirst('2160p', '720p'),
        good.replaceFirst('苍山风笛', '苍山风笛2'),
      ]) {
        expect(check(other), CloudFolderIdentity.none, reason: other);
      }
    },
  );
  test(
    'MP4 at end reads only a bounded description, ignoring advertised quality',
    () async {
      const size = 12000000000, tail = size - 5000000;
      final ftyp = metadataBox('ftyp', List.filled(16, 0));
      final head = Uint8List(4096)
        ..setAll(0, ftyp)
        ..setAll(ftyp.length + 4, 'mdat'.codeUnits);
      ByteData.sublistView(head)
        ..setUint32(ftyp.length, 1)
        ..setUint64(ftyp.length + 8, tail - ftyp.length);
      final reads = <int>[];
      Future<Uint8List> read(int start, int end) async {
        reads.add(start);
        expect(start, tail);
        expect(end - start, lessThanOrEqualTo(96 << 10));
        final result = Uint8List(end - start)
          ..setAll(0, metadataMp4(width: 3840, height: 1600));
        ByteData.sublistView(result).setUint32(0, size - tail);
        return result;
      }

      final track = await inspectOriginalMp4(head, size, read);
      expect((track?.width, track?.height), (3840, 1600));
      expect(reads, [tail]);
      expect(
        await inspectOriginalMp4(head, size, (a, b) async => Uint8List(3)),
        isNull,
      );
      expect(
        await inspectOriginalMp4(head, size, (a, b) async {
          final fake = await read(a, b);
          ByteData.sublistView(fake).setUint32(0, size - tail + 1);
          return fake;
        }),
        isNull,
      );
      expect(
        await inspectOriginalMp4(
          Uint8List(9),
          size,
          (a, b) => fail('no media magic'),
        ),
        isNull,
      );
    },
  );
}
