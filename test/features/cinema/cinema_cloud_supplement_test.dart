import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';
import 'cinema_video_metadata_test.dart' show metadataBox, metadataMp4;

class _Worker extends CinemaPanSearch {
  final calls = <List<String>>[];
  @override
  bool get available => true;
  @override
  Future<void> search(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    calls.add(names);
    result({
      'merged_by_type': {
        'other': [
          {'url': 'https://pan.baidu.com/s/abcd123', 'note': '浮桥 (1978) 1080p'},
        ],
      },
    });
  }
}

void main() {
  final film = OriginalWork(names: ['浮桥', 'The Bridge'], years: {'1978'});
  final series = OriginalWork(
    names: ['往日之城', 'Old Town'],
    years: {'1989'},
    season: 2,
    episode: 3,
  );

  test(
    'broader discovery remains opted in, signed in and Quark only',
    () async {
      final worker = _Worker();
      final index = CinemaCloudIndex.quark(
        const CinemaCloudConfig(quark: true),
        worker,
      );
      Future<void> search(bool explicit) async {
        await index.search(
          film,
          (_) => fail('unexpected result'),
          current: () => true,
          share: (_) => fail('not a Quark link'),
          supplemental: true,
          explicit: explicit,
        );
      }

      await search(false);
      expect(worker.calls, isEmpty);
      await search(true);
      expect(
        worker.calls.expand((e) => e),
        containsAll(['浮桥', 'The Bridge', '浮桥 1978', '浮桥 1080p']),
      );
      expect(
        worker.calls.expand((e) => e).join(' '),
        isNot(matches(RegExp('2160|4K|UHD'))),
      );
      worker.calls.clear();
      index.configure(const CinemaCloudConfig(bundled: true));
      await search(true);
      expect(worker.calls, isEmpty);
      expect(cloudQueryNames(film), contains('浮桥 4K'));
    },
  );

  test('low resolution listings are leads only in the supplement lane', () {
    const url = 'https://pan.quark.cn/s/filmsabc';
    const row = {'url': url, 'note': '浮桥 (1978) 1080P'};
    expect(CloudShare.parse(film, row), isNull);
    expect(CloudShare.parse(film, row, supplemental: true), isNotNull);
    for (final note in [
      '浮桥 (1979) 1080P',
      '浮桥 2 (1978) 1080P',
      '浮桥 (1978) 解说 720p',
    ]) {
      expect(
        CloudShare.parse(film, {'url': url, 'note': note}, supplemental: true),
        isNull,
        reason: note,
      );
    }
  });

  test(
    'film identity retains year and rejects commentary and unrelated files',
    () {
      bool accepts(String path) => CinemaCloudIndex.matches(
        film,
        path,
        supplemental: true,
        listingTitle: '浮桥 (1978) 1080p',
      );
      for (final path in [
        '浮桥.1978.1080p.mkv',
        '浮桥 (1978)/720p/浮桥.mp4',
        '/浮桥.mp4',
        'The.Bridge.1978.1920x1080.mkv',
      ]) {
        expect(accepts(path), isTrue, reason: path);
        expect(CinemaCloudIndex.matches(film, path), isFalse, reason: path);
      }
      for (final path in [
        '浮桥.1979.1080p.mkv',
        '浮桥.1979/浮桥.mp4',
        '浮桥2.1978.1080p.mkv',
        '浮桥.1978.S01E02.mkv',
        '浮桥.1978.片段.mkv',
        '浮桥.1978/花絮/浮桥.mp4',
        '浮桥.1978.预告.mp4',
        '浮桥.1978.解说.mp4',
        '浮桥.1978.Part.1.mp4',
        '浮桥.1978.txt',
      ]) {
        expect(accepts(path), isFalse, reason: path);
      }
    },
  );

  test(
    'episodes inherit coordinates only from a matching series and season',
    () {
      bool accepts(String path) =>
          CinemaCloudIndex.matches(series, path, supplemental: true);
      for (final path in [
        '/Old Town/Season 2/720p/03.1080p.mkv',
        '/往日之城.S02E03.1920x1080.mkv',
      ]) {
        expect(accepts(path), isTrue, reason: path);
        expect(CinemaCloudIndex.matches(series, path), isFalse, reason: path);
      }
      for (final path in [
        '/Old Town/Season 2/720p/04.1080p.mkv',
        '/往日之城.S01E03.1920x1080.mkv',
        '/另一座城/Season 2/03.720p.mp4',
        '/往日之城.1990.S02E03.1080p.mp4',
        '/番外/往日之城.S02E03.1080p.mp4',
        '/往日之城 S02E03.花絮.720p.mp4',
      ]) {
        expect(accepts(path), isFalse, reason: path);
      }
    },
  );

  test('dated catalogues can put a premiere before the title and runtime', () {
    bool accepts(String name) =>
        CinemaCloudIndex.matches(film, '经典动画合集/$name', supplemental: true);
    expect(accepts('1978.浮桥_潮起潮落.25分钟.mkv'), isTrue);
    expect(accepts('1978.浮桥.25分钟.MKV'), isTrue);
    expect(accepts('1978.The Bridge.720p.avi'), isTrue);
    for (final wrong in [
      '1977.浮桥_潮起潮落.25分钟.mkv',
      '1978.浮桥_续集.25分钟.mkv',
      '1978.浮桥_第二部.25分钟.mp4',
      '1978.浮桥_重制.25分钟.mkv',
      '1978.浮桥2.25分钟.mp4',
      '1978.浮桥_另一部.mkv',
      '1978.浮桥_预告片.2分钟.avi',
    ]) {
      expect(accepts(wrong), isFalse, reason: wrong);
    }
  });

  test('split files are paired only once on a complete coordinate', () {
    const upper = '第一集上.rmvb', lower = '第一集下.rmvb';
    expect(cloudSupplementPairs([lower, upper]), {
      cloudSupplementPart(upper)!.pair,
    });
    expect(
      cloudSupplementPairs(['第一集上.1080p.rmvb', '第一集下.1080p.rmvb']),
      isNotEmpty,
    );
    expect(
      cloudSupplementPairs(['第一集上.720p.rmvb', '第一集下.1080p.rmvb']),
      isEmpty,
    );
    expect(cloudSupplementPairs([upper]), isEmpty);
    expect(cloudSupplementPairs([upper, lower, upper]), isEmpty);
    expect(cloudSupplementPairs([upper, '第二集下.rmvb', '第一集下.avi']), isEmpty);
  });

  const size = 200000000;
  QuarkFile sample([int bytes = size]) =>
      QuarkFile('/浮桥.1978.1080p.mp4', bytes, 1920, 1080, supplemental: true);
  Future<Uint8List> midpoint(int start, int end) async {
    expect(start, size ~/ 2);
    expect(end, start + 4096);
    return Uint8List(end - start);
  }

  test(
    'same work via an alias pack is a directory lead, never an unrelated file',
    () {
      const url = 'https://pan.quark.cn/s/share-check';
      final pack = CloudShare.parse(series, {
        'url': url,
        'note': '怀旧剧集《Old Town》全集合并版丨9.3分',
      }, supplemental: true);
      expect(pack?.level, 0);
      expect(
        CinemaCloudIndex.matches(
          series,
          '/未知/03.mp4',
          supplemental: true,
          listingTitle: pack!.title,
        ),
        isFalse,
      );
      final numbered = OriginalWork(
        names: ['33'],
        years: {'1964'},
        season: 1,
        episode: 1,
      );
      expect(
        CloudShare.parse(numbered, {
          'url': url,
          'note': '长街 全集 33集',
          'listed': '33',
        }, supplemental: true),
        isNull,
      );
      final dated = CloudShare.parse(film, {
        'url': url,
        'note': 'The Bridge 720p',
        'year': '1978',
      }, supplemental: true);
      expect(dated, isNotNull);
      expect(
        CinemaCloudIndex.matches(
          film,
          'The Bridge.mp4',
          listingTitle: dated!.title,
          supplemental: true,
        ),
        isTrue,
      );
    },
  );

  test(
    'number-only old season packs need a dated match and the correct coordinate',
    () {
      final first = OriginalWork(
        names: series.names,
        years: series.years,
        season: 1,
        episode: 3,
        episodeCount: 9,
      );
      const label = '往日之城 Old Town (1989) 全9集+原著丨9.0分';
      bool accepts(String path, {String title = label}) =>
          CinemaCloudIndex.matches(
            first,
            path,
            supplemental: true,
            listingTitle: title,
          );
      for (final leaf in ['第三集上.rmvb', '第三集下.rmvb', '03.avi', '第三集.rm']) {
        expect(
          accepts('/F-往日之城1989【2024-03-10】/F-往日之城1989/$leaf'),
          isTrue,
          reason: leaf,
        );
        expect(accepts('往日之城1987/$leaf'), isFalse);
        expect(accepts('另一座城/$leaf'), isFalse);
        expect(accepts('第二季/往日之城/$leaf'), isFalse);
        expect(accepts(leaf, title: '往日之城 (1989) 全8集'), isFalse);
        expect(accepts(leaf, title: '往日之城 (1990) 全9集'), isFalse);
        expect(
          CinemaCloudIndex.matches(
            series,
            leaf,
            supplemental: true,
            listingTitle: label,
          ),
          isFalse,
        );
        expect(CinemaCloudIndex.matches(first, leaf, tagged4K: true), isFalse);
      }
      expect(accepts('第二集上.rmvb'), isFalse);
      expect(accepts('番外/第三集上.rmvb'), isFalse);
      expect(
        cloudSupplementPart('第三集上.rmvb')?.pair,
        cloudSupplementPart('第三集下.rmvb')?.pair,
      );
      expect(cloudSupplementPart('第三集上.rmvb')?.number, 1);
      expect(cloudSupplementPart('第三集下.rmvb')?.number, 2);
      expect(
        cloudSupplementPart('第三集上.rmvb')?.pair,
        isNot(cloudSupplementPart('第二集下.rmvb')?.pair),
      );
    },
  );

  Uint8List realMedia() {
    final header = Uint8List(18 + 40 + 1 + 1 + 4 + 34)
      ..setAll(0, '.RMF'.codeUnits)
      ..setAll(18, 'MDPR'.codeUnits)
      ..setAll(18 + 46 + 4, 'VIDORV40'.codeUnits);
    ByteData.sublistView(header)
      ..setUint32(4, 18)
      ..setUint32(18 + 4, header.length - 18)
      ..setUint32(18 + 42, 34)
      ..setUint32(18 + 46, 34)
      ..setUint16(18 + 46 + 12, 512)
      ..setUint16(18 + 46 + 14, 384);
    return header;
  }

  Uint8List avi() {
    final b = Uint8List(12 + 12 + 12 + 8 + 56 + 8 + 40)
      ..setAll(0, 'RIFF'.codeUnits)
      ..setAll(8, 'AVI LIST'.codeUnits)
      ..setAll(20, 'hdrlLIST'.codeUnits)
      ..setAll(32, 'strlstrh'.codeUnits)
      ..setAll(44, 'vids'.codeUnits)
      ..setAll(100, 'strf'.codeUnits)
      ..setAll(124, 'XVID'.codeUnits);
    ByteData.sublistView(b)
      ..setUint32(4, b.length - 8, Endian.little)
      ..setUint32(16, b.length - 20, Endian.little)
      ..setUint32(28, b.length - 32, Endian.little)
      ..setUint32(40, 56, Endian.little)
      ..setUint32(104, 40, Endian.little)
      ..setUint32(108, 40, Endian.little)
      ..setUint32(112, 640, Endian.little)
      ..setUint32(116, 480, Endian.little)
      ..setUint16(120, 1, Endian.little);
    return b;
  }

  test(
    'RealVideo and AVI are supplemental only and require structured headers',
    () async {
      for (final pair in [(realMedia(), '512×384'), (avi(), '640×480')]) {
        final bytes = pair.$1;
        expect(CinemaQuarkDrive.mediaHeader(bytes), isFalse);
        final file = sample();
        await file.verifySupplement(bytes, midpoint);
        expect(file.verifiedSize, pair.$2);
        for (var i = 0; i < bytes.length; i++) {
          expect(
            CinemaQuarkDrive.supplementMetadata(
              Uint8List.sublistView(bytes, 0, i),
            ),
            isNull,
            reason: 'truncated at $i',
          );
        }
        final invalid = Uint8List.fromList(bytes)
          ..setAll(4, [255, 255, 255, 255]);
        if (pair.$2 == '640×480') invalid.setAll(44, 'auds'.codeUnits);
        expect(CinemaQuarkDrive.supplementMetadata(invalid), isNull);
      }
    },
  );

  test(
    'a measured video track and a complete midpoint read are required',
    () async {
      final file = sample();
      final header = metadataMp4(width: 1280, height: 720);
      expect(file.verifiedSize, isEmpty);
      file.checkVideo(header);
      expect(file.verifiedSize, isEmpty);
      await expectLater(
        file.verifySupplement(header, (a, b) async => Uint8List(3)),
        throwsFormatException,
      );
      expect(file.verifiedSize, isEmpty);
      await file.verifySupplement(header, midpoint);
      expect(file.verifiedSupplement, isTrue);
      expect(file.verifiedSize, '1280×720');
      expect(file.eligible(tagged: true), isFalse);
      await file.verifySupplement(
        metadataMp4(width: 3840, height: 2160),
        midpoint,
      );
      expect(file.verifiedSize, '3840×2160');
      expect(file.eligible(tagged: true), isFalse);
      for (final invalid in [
        metadataMp4(width: 8500, height: 4600),
        Uint8List(30),
        metadataBox('ftyp', List.filled(20, 0)),
      ]) {
        await file.verifySupplement(
          invalid,
          (a, b) async => fail('unneeded range'),
        );
        expect(file.verifiedSize, isEmpty);
      }
      await sample(
        41000000000,
      ).verifySupplement(header, (a, b) async => fail('size limit'));
    },
  );

  test(
    'MP4 with moov at end probes box offsets without fetching mdat',
    () async {
      final file = sample();
      final ftyp = metadataBox('ftyp', List.filled(16, 0));
      final movie = metadataMp4();
      final tail = size - movie.length;
      final prefix = Uint8List(ftyp.length + 32)
        ..setAll(0, ftyp)
        ..setAll(ftyp.length + 4, 'mdat'.codeUnits);
      ByteData.sublistView(prefix).setUint32(ftyp.length, tail - ftyp.length);
      final reads = <int>[];
      await file.verifySupplement(prefix, (start, end) async {
        reads.add(start);
        if (start == tail) {
          expect(end, size);
          return movie;
        }
        return midpoint(start, end);
      });
      expect(reads, [tail, size ~/ 2]);
      expect(file.verifiedSize, '1920×1080');
    },
  );
}
