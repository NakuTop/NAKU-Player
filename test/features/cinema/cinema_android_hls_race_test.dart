import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';
import 'package:kazumi/services/platform/naku_device.dart';

import 'cinema_video_metadata_test.dart' show metadataMp4;

void main() {
  for (final tv in [true, false]) {
    group(tv ? 'TV HLS race' : 'Phone HLS race', () {
      late HttpServer server;
      late Dio dio;
      late CinemaMediaProbe probe;
      late Completer<void> release, entered;
      final requests = <String, int>{};
      var recovered = false;
      Uri url(String path) =>
          Uri.parse('http://127.0.0.1:${server.port}/$path');

      String ladder(String first, String second) => [
        '#EXTM3U',
        '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="mixed",NAME="English",URI="en.m3u8"',
        '#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080',
        '$first.m3u8',
        for (final child in [
          second,
          second,
          'crop3',
          'crop4',
          'crop5',
          'crop6',
        ]) ...[
          '#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080',
          '$child.m3u8',
        ],
        '#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=3840x2160',
        'uhd.m3u8',
        '#EXT-X-STREAM-INF:BANDWIDTH=8000000,CODECS="mp4a.40.2"',
        'audio.m3u8',
        '#EXT-X-STREAM-INF:BANDWIDTH=7000000,CODECS="av01.0.04M.08"',
        'incompatible.m3u8',
        '#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.640028",AUDIO="mixed"',
        'hidden.m3u8',
      ].join('\n');

      setUp(() async {
        final oldTV = NakuDevice.isTV;
        final oldPlatform = debugDefaultTargetPlatformOverride;
        NakuDevice.isTV = tv;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() {
          NakuDevice.isTV = oldTV;
          debugDefaultTargetPlatformOverride = oldPlatform;
        });
        recovered = false;
        requests.clear();
        release = Completer();
        entered = Completer();
        dio = Dio();
        probe = CinemaMediaProbe.detail(
          transport: CinemaMediaTransport(dio: dio),
          tvStartup: true,
          preferFullHD: true,
          allowHlsVariantFallback: true,
          supportsVariant: (v) => v.codec != 'AV1',
        );
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          final name = request.uri.pathSegments.single;
          final out = request.response;
          requests[name] = (requests[name] ?? 0) + 1;
          try {
            if (name.startsWith('master-')) {
              final parts = name.split('-');
              out.write(ladder(parts[1], parts[2].split('.').first));
            } else if (name.endsWith('.m3u8')) {
              final variant = name.split('.').first;
              final segment = recovered && variant.startsWith('stale')
                  ? 'fixed'
                  : variant;
              out.write(
                '#EXTM3U\n#EXTINF:6,\n$segment-0.ts\n#EXTINF:6,\n$segment-1.ts\n#EXT-X-ENDLIST\n',
              );
            } else if (name.startsWith('refused') ||
                name.startsWith('staleFail')) {
              out.statusCode = name.startsWith('staleFail') ? 503 : 403;
            } else {
              if (name.startsWith('stall') ||
                  name.startsWith('hidden') &&
                      requests.containsKey('slow-0.ts')) {
                if (!entered.isCompleted) entered.complete();
                await release.future;
              }
              final hd = name.startsWith('fixed') || name.startsWith('hidden');
              final body = Uint8List(96 * 1024)
                ..setAll(
                  0,
                  hd ? metadataMp4() : metadataMp4(width: 1152, height: 650),
                );
              out.contentLength = body.length;
              out.add(body);
            }
            await out.close();
          } on IOException {
            // A losing request may already have been cancelled by the winner.
          }
        });
      });

      tearDown(() async {
        if (!release.isCompleted) release.complete();
        probe.invalidate();
        dio.close(force: true);
        await server.close(force: true);
      });

      for (final (first, second) in [
        ('crop', 'crop2'),
        ('refused', 'crop2'),
        ('staleFail', 'crop2'),
        ('crop', 'stall'),
      ]) {
        test(
          'finds and pins the hidden HD path behind $first and $second',
          () async {
            final master = url('master-$first-$second.m3u8');
            final result = await probe.measureAt(
              master.toString(),
              {},
              hls: true,
              positionSeconds: 7,
              timeout: const Duration(seconds: 2),
            );
            expect(result.exactFullHD, isTrue, reason: result.qualityLabel);
            expect(result.covers(7), isTrue);
            expect(result.hlsVariants, [url('hidden.m3u8')]);
            expect(requests['hidden-1.ts'], 1);
            expect(requests['hidden-0.ts'], isNull);
            expect(requests['$second.m3u8'] ?? 0, lessThanOrEqualTo(1));
            expect(requests[master.pathSegments.single], 1);
            expect(
              requests.keys.where((k) => k.endsWith('.ts')).length,
              lessThanOrEqualTo(5),
            );
            for (final bad in ['uhd', 'audio', 'incompatible']) {
              expect(requests['$bad.m3u8'], isNull);
            }
            final pinned = cinemaPinMeasuredFullHDHls(
              ladder(first, second),
              master,
              result,
            );
            expect(pinned, contains('hidden.m3u8'));
            expect(pinned, contains('en.m3u8'));
            expect(pinned, isNot(contains('crop2.m3u8')));
            expect(release.isCompleted, isFalse);
          },
        );
      }

      test(
        'seek shares a VOD index but a recheck refreshes that position',
        () async {
          final item = url('staleLow.m3u8').toString();
          Future<CinemaMediaProbeResult> at(int seconds) =>
              probe.measureAt(item, {}, hls: true, positionSeconds: seconds);
          expect((await at(1)).height, 650);
          expect((await at(8)).height, 650);
          expect(requests['staleLow.m3u8'], 1);
          expect(requests['staleLow-0.ts'], 1);
          expect(requests['staleLow-1.ts'], 1);
          recovered = true;
          expect((await at(8)).exactFullHD, isTrue);
          expect(requests['staleLow.m3u8'], 2);
          expect(requests['fixed-1.ts'], 1);
        },
      );

      for (final route in ['staleLow', 'staleFail']) {
        test(
          'next race refreshes $route including a changed VOD document',
          () async {
            final item = url('$route.m3u8').toString();
            final first = await probe.measure(item, {}, hls: true);
            expect(first.exactFullHD, isFalse);
            recovered = true;
            final next = await probe.measure(item, {}, hls: true);
            expect(next.exactFullHD, isTrue, reason: next.reason);
            expect(await probe.measure(item, {}, hls: true), same(next));
            expect(requests['fixed-0.ts'], 1);
            expect(requests['$route.m3u8'], 2);
          },
        );
      }

      test(
        'one deadline preserves playback fallback while a longer subscriber still wins',
        () async {
          final master = url('master-slow-crop2.m3u8').toString();
          final quick = probe.measure(
            master,
            {},
            hls: true,
            timeout: const Duration(milliseconds: 600),
          );
          final long = probe.measure(
            master,
            {},
            hls: true,
            timeout: const Duration(seconds: 4),
          );
          await entered.future.timeout(const Duration(seconds: 2));
          expect((await quick).confirmedQualityTier, 650);
          await Future<void>.delayed(const Duration(milliseconds: 510));
          release.complete();
          expect((await long).exactFullHD, isTrue);
          expect(requests['hidden-0.ts'], 1);
          expect(requests['master-slow-crop2.m3u8'], 1);
        },
      );

      test(
        'closing a race cancels branch readers and allows a fresh start',
        () async {
          final master = url('master-slow-stall.m3u8').toString();
          final token = CancelToken();
          final first = probe.measure(master, {}, hls: true, cancel: token);
          await entered.future.timeout(const Duration(seconds: 2));
          token.cancel();
          expect((await first).ok, isFalse);
          release.complete();
          final next = await probe.measure(master, {}, hls: true);
          expect(next.exactFullHD, isTrue);
          expect(requests['master-slow-stall.m3u8'], 2);
        },
      );

      test('a confirmed first rendition never starts other reads', () async {
        final result = await probe.measure(
          url('master-fixed-crop2.m3u8').toString(),
          {},
          hls: true,
        );
        expect(result.exactFullHD, isTrue);
        expect(requests.keys.where((k) => k.endsWith('.ts')), ['fixed-0.ts']);
      });
    });
  }
}
