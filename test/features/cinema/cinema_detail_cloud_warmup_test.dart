import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_cloud_read_hints.dart';
import 'package:kazumi/features/cinema/cinema_detail_cloud_warmup.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

void main() {
  test(
    'first-frame directory survives later probes for the same episode only',
    () async {
      final folder = await Directory.systemTemp.createTemp('detail-priority');
      addTearDown(() => folder.delete(recursive: true));
      final library = CloudSeasonLibrary(
        () async => File('${folder.path}/test.json'),
      );
      final now = DateTime.now();
      OriginalWork show(int episode) => OriginalWork(
        names: ['Probe Drama'],
        years: {'2022'},
        season: 2,
        episode: episode,
        episodeCount: 8,
      );
      CloudShare directory(String key, List<int> episodes) =>
          CloudShare(
              '夸克',
              'Probe Drama Season 2',
              Uri.https('pan.quark.cn', '/s/$key'),
              '',
            )
            ..seasonEpisodes.addAll(episodes)
            ..files.add(
              QuarkFile('Probe Drama S02E03.mkv', 10 * 1000000000, 3840, 2160)
                ..video = const CinemaVideoMetadata(3840, 2160, 'hevc')
                ..resolve = (_) async => throw StateError('no grant reuse'),
            );
      final watched = directory('watched', [1, 2, 3, 4]);
      await library.markDisplayed(show(3), watched, now);
      await library.remember(show(3), watched, now);
      for (final n in [1, 2, 3, 4, 5]) {
        await library.remember(
          show(3),
          directory('fresh$n', [1, 2, 3, 4, 5, 6, 7, 8]),
          now,
        );
      }
      final leads = await library.recall(show(3), now);
      expect(leads.first.link, watched.link);
      expect(leads.first.played, isTrue);
      expect(leads.first.files, isEmpty);
      expect((await library.recall(show(4), now)).first.played, isFalse);
      expect(
        (await library.recall(show(3), now.add(const Duration(days: 15)))),
        isEmpty,
      );
    },
  );

  for (final mode in [
    'resume MP4',
    'MKV',
    'cancel',
    'version change',
    'no permission',
  ]) {
    test('detail warm-up $mode', () async {
      final hints = CloudReadHints.instance..clear();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final service = Uri.parse('http://127.0.0.1:${server.port}');
      final client = cloudClient();
      final warmup = CinemaDetailCloudWarmup();
      addTearDown(() async {
        hints.clear();
        warmup.cancel();
        client.close(force: true);
        await server.close(force: true);
      });
      final prefix = Uint8List.fromList([
        0x1a,
        0x45,
        0xdf,
        0xa3,
        0x80,
        0x18,
        0x53,
        0x80,
        0x67,
        0xff,
        0x16,
        0x54,
        0xae,
        0x6b,
        0x80,
        0x19,
        0x41,
        0xa4,
        0x69,
        0x10,
        0x20,
        0,
        0,
      ]);
      final start = prefix.length + (2 << 20);
      final length = start + CinemaDetailCloudWarmup.maxCluster;
      final grant = (url: service, version: 'fixture', length: length);
      final sample = CloudOrigin(
        CloudMedia(
          Uri.parse('naku-cloud:fixture'),
          service,
          length,
          (_) async => grant,
          segmented: true,
        ),
      );
      final requests = <String>[];
      final done = Completer<void>();
      server.listen((req) async {
        requests.add(req.headers.value('range')!);
        final first = requests.length == 1;
        final data = first
            ? prefix
            : (Uint8List(length - start)
                ..setAll(0, [0x1f, 0x43, 0xb6, 0x75, 0x83, 7, 8, 9]));
        req.response
          ..statusCode = 206
          ..contentLength = data.length;
        req.response.headers
          ..set(
            'content-range',
            'bytes ${first ? 0 : start}-${first ? prefix.length - 1 : length - 1}/$length',
          )
          ..set(
            'etag',
            mode == 'version change' && !first ? '"other"' : '"ok"',
          );
        req.response.add(data);
        await req.response.close();
        if (!first && !done.isCompleted) done.complete();
      });
      await (await sample.range(client, 0, prefix.length)).drain<void>();
      final head = CloudHead.capture(grant, '"ok"', prefix)!;
      final file = CloudMedia(
        Uri.parse('naku-cloud:target'),
        service,
        length,
        (_) async => grant,
        segmented: true,
        verifiedSize: '3840×2160',
        head: head,
      );
      CinemaDetailCloudWarmup.register(
        head,
        sample,
        prefix,
        mp4: mode == 'resume MP4'
            ? (offset: 500000, data: Uint8List.fromList([1, 2, 3, 4]))
            : null,
      );
      for (var i = 0; i < 8; i++) {
        warmup.schedule(
          file,
          resume: false,
          active: () => mode != 'no permission',
        );
      }
      if (mode == 'cancel') warmup.cancel();
      if (mode == 'MKV' || mode == 'version change') {
        await done.future.timeout(const Duration(seconds: 4));
        await Future<void>.delayed(const Duration(milliseconds: 55));
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      final actual = CloudOrigin(file);
      expect(await actual.takeHead(client, CloudHead.limit), prefix);
      final identity = actual.indexIdentity;
      expect(identity, isNotNull);
      if (mode == 'MKV') {
        expect(requests, hasLength(2));
        expect(
          hints.takeCluster('other', start, length, DateTime.now()),
          isNull,
        );
        expect(
          hints.takeCluster(identity, start, length, DateTime.now()),
          hasLength(length - start),
        );
        expect(
          hints.takeCluster(identity, start, length, DateTime.now()),
          isNull,
        );
      } else if (mode == 'resume MP4') {
        expect(requests, hasLength(1));
        expect(
          await hints.readIndex(
            identity,
            500000,
            500004,
            (_, _) async => throw StateError('read again'),
            DateTime.now(),
          ),
          [1, 2, 3, 4],
        );
      } else {
        expect(requests, hasLength(mode == 'version change' ? 2 : 1));
        expect(hints.bytes, 0);
      }
    });
  }
}
