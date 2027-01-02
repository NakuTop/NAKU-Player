import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';

import 'cinema_video_metadata_test.dart' show metadataMp4;

void main() {
  test('four slots and a staggered hedge favour a fresh CDN', () async {
    final budget = CinemaMediaReadBudget.macStartup();
    for (var i = 0; i < 4; i++) {
      expect(await budget.acquire(CancelToken(), host: 'busy'), isTrue);
    }
    final cancel = CancelToken();
    final queued = budget.acquire(cancel, host: 'busy');
    var admitted = false;
    final next = budget
        .acquire(CancelToken(), host: 'fresh')
        .then((value) => admitted = value);
    await Future<void>.delayed(Duration.zero);
    expect(admitted, isFalse);
    expect(await next.timeout(const Duration(seconds: 2)), isTrue);
    cancel.cancel();
    expect(await queued, isFalse);
    budget.release(host: 'fresh');
    for (var i = 0; i < 4; i++) {
      budget.release(host: 'busy');
    }
  });

  if (!Platform.isMacOS) return;

  late HttpServer server;
  late Dio dio;
  late CinemaMediaProbe probe;
  late Completer<void> segmentStarted, letGo;
  final seen = <String, int>{};
  const master =
      '#EXTM3U\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=18000000,RESOLUTION=3840x2160\n'
      '4k.m3u8\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080\n'
      'labelled.m3u8\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=5000000,CODECS="mp4a.40.2"\n'
      'audio.m3u8\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=4500000,CODECS="avc1.640028,mp4a.40.2"\n'
      'hidden.m3u8\n';
  String url(String path) => 'http://127.0.0.1:${server.port}$path';
  var exactFirst = false, stall = false;

  setUp(() async {
    seen.clear();
    exactFirst = stall = false;
    segmentStarted = Completer();
    letGo = Completer();
    dio = Dio();
    probe = CinemaMediaProbe.detail(
      transport: CinemaMediaTransport(dio: dio),
      preferFullHD: true,
      allowHlsVariantFallback: true,
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      final out = req.response;
      seen[path] = (seen[path] ?? 0) + 1;
      try {
        if (path == '/master.m3u8') {
          out.write(master);
        } else if (path == '/duplicates.m3u8' || path == '/denied.m3u8' ||
            path == '/blocked.m3u8' || path == '/crowded.m3u8') {
          final extra = path == '/crowded.m3u8'
              ? [
                  for (var i = 3; i <= 6; i++)
                    '#EXT-X-STREAM-INF:BANDWIDTH=2200000,RESOLUTION=1920x1080\n'
                    'crop$i.m3u8\n',
                ].join()
              : '';
          final first = path == '/denied.m3u8' ? 'reject' : 'crop';
          final alternate = path == '/blocked.m3u8' ? 'stall' : 'crop2';
          final dimensions = path == '/denied.m3u8' ? '1280x650' : '1920x1080';
          out.write(
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080\n'
            '$first.m3u8\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=$dimensions\n'
            '$alternate.m3u8\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=$dimensions\n'
            '$alternate.m3u8\n'
            '$extra'
            '#EXT-X-STREAM-INF:BANDWIDTH=4000000,CODECS="avc1.640028,mp4a.40.2"\n'
            'hidden.m3u8\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=15000000,RESOLUTION=3840x2160\n'
            '4k.m3u8\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=5000000,CODECS="mp4a.40.2"\n'
            'audio.m3u8\n',
          );
        } else if (path == '/recover-a.ts' && !exactFirst) {
          out.statusCode = 503;
        } else if (path == '/reject-a.ts') {
          out.statusCode = 403;
        } else if (path.startsWith('/crop') && path.endsWith('.ts')) {
          out.add(Uint8List(96 * 1024)
            ..setAll(0, metadataMp4(width: 1280, height: 650)));
        } else if (path == '/mapped.m3u8' || path == '/bad-map.m3u8') {
          final init = path == '/mapped.m3u8' ? 'init' : 'bad';
          out.write(
            '#EXTM3U\n#EXT-X-MAP:URI="$init.mp4"\n'
            '#EXTINF:6,\nmedia.m4s\n#EXT-X-ENDLIST\n',
          );
        } else if (path == '/init.mp4') {
          // A sequential implementation waits for the map, so it can never
          // start the media request and complete this handshake.
          await segmentStarted.future;
          out.add(metadataMp4());
        } else if (path == '/bad.mp4') {
          out.statusCode = 404;
        } else if (path == '/media.m4s') {
          if (!segmentStarted.isCompleted) segmentStarted.complete();
          out.add(Uint8List(64 * 1024));
        } else if (path.endsWith('.m3u8')) {
          final name = path.split('.').first;
          out.write(
            '#EXTM3U\n#EXTINF:10,\n$name-a.ts\n'
            '#EXTINF:10,\n$name-b.ts\n#EXT-X-ENDLIST\n',
          );
        } else {
          if (path.startsWith('/hidden') && stall ||
              path.startsWith('/stall')) {
            await letGo.future;
          }
          final low = path.startsWith('/labelled') && !exactFirst;
          final bytes = Uint8List(96 * 1024)
            ..setAll(
              0,
              low ? metadataMp4(width: 1280, height: 720) : metadataMp4(),
            );
          out.contentLength = bytes.length;
          out.add(bytes);
        }
        await out.close();
      } on IOException {
        // A probe deadline is allowed to close the connection.
      }
    });
  });

  tearDown(() async {
    if (!segmentStarted.isCompleted) segmentStarted.complete();
    if (!letGo.isCompleted) letGo.complete();
    dio.close(force: true);
    await server.close(force: true);
  });

  test(
    'verify and pin an unlabelled 1080p sibling after a false HD tag',
    () async {
      final source = url('/master.m3u8');
      final result = await probe.measure(source, {}, hls: true);
      expect(result.exactFullHD, isTrue, reason: result.reason);
      expect(result.hlsVariants, [Uri.parse(url('/hidden.m3u8'))]);
      expect(result.hasUhdVariant, isTrue);
      expect(seen['/master.m3u8'], 1);
      expect(seen['/labelled-a.ts'], 1);
      expect(seen['/hidden-a.ts'], 1);
      expect(seen['/audio.m3u8'], isNull);
      expect(seen['/4k.m3u8'], isNull);
      final selected = cinemaPinMeasuredFullHDHls(
        master,
        Uri.parse(source),
        result,
      );
      expect(selected, contains('hidden.m3u8'));
      expect(selected, isNot(contains('labelled.m3u8')));
    },
  );

  test(
    'a genuine 1080p master winner never spends on the unlabelled peer',
    () async {
      exactFirst = true;
      final result = await probe.measure(url('/master.m3u8'), {}, hls: true);
      expect(result.exactFullHD, isTrue);
      expect(seen['/hidden.m3u8'], isNull);
    },
  );

  for (final scenario in ['duplicates', 'denied', 'blocked', 'crowded']) {
    test('real 1080p beats a 650p fallback after $scenario', () async {
      final source = url('/$scenario.m3u8');
      final result = await probe.measure(
        source, {}, hls: true, timeout: const Duration(seconds: 2),
      );
      expect(result.exactFullHD, isTrue, reason: result.qualityLabel);
      expect(result.hlsVariants, [Uri.parse(url('/hidden.m3u8'))]);
      expect(seen['/$scenario.m3u8'], 1);
      expect(seen['/hidden-a.ts'], 1);
      expect(seen['/audio.m3u8'], isNull);
      expect(seen['/4k.m3u8'], isNull);
      expect(seen['/crop2.m3u8'] ?? 0, lessThanOrEqualTo(1));
      if (scenario == 'blocked') expect(letGo.isCompleted, isFalse);
    });
  }

  test('a slow unlabelled 1080p rendition gets the remaining HLS budget', () async {
    stall = true;
    final pending = probe.measure(url('/master.m3u8'), {}, hls: true,
        timeout: const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    letGo.complete();
    final result = await pending;
    expect(result.exactFullHD, isTrue, reason: result.reason);
    expect(result.hlsVariants, [Uri.parse(url('/hidden.m3u8'))]);
  });

  test(
    'a delayed second rendition cannot erase a measured fallback at timeout',
    () async {
      stall = true;
      final result = await probe.measure(
        url('/master.m3u8'),
        {},
        hls: true,
        timeout: const Duration(milliseconds: 600),
      );
      expect(seen['/hidden-a.ts'], 1);
      expect(result.confirmedQualityTier, 720, reason: result.reason);
      expect(result.hlsVariants, [Uri.parse(url('/labelled.m3u8'))]);
    },
  );

  test(
    'map and media are read in parallel, but either can fail the sample',
    () async {
      final result = await probe.measure(
        url('/mapped.m3u8'),
        {},
        hls: true,
        timeout: const Duration(seconds: 2),
      );
      expect(result.exactFullHD, isTrue, reason: result.reason);
      expect(seen['/media.m4s'], 1);
      expect(seen['/init.mp4'], 1);
      final bad = await probe.measure(url('/bad-map.m3u8'), {}, hls: true);
      expect(bad.ok, isFalse);
    },
  );

  for (final path in ['/labelled.m3u8', '/recover.m3u8']) {
    test('Mac next race rechecks a weak or failed cached video: $path', () async {
      final first = await probe.measure(url(path), {}, hls: true);
      expect(first.exactFullHD, isFalse);
      expect(first.ok, path == '/labelled.m3u8');
      exactFirst = true;
      final fresh = await probe.measure(url(path), {}, hls: true);
      expect(fresh.exactFullHD, isTrue, reason: fresh.qualityLabel);
      expect(seen[path], 2);
      expect(await probe.measure(url(path), {}, hls: true), same(fresh));
      expect(seen[path], 2);
    });
  }

  test(
    'handoff reuses only the same measured VOD segment and request headers',
    () async {
      Future<CinemaMediaProbeResult> at(int pos, {String language = 'zh'}) =>
          probe.measureAt(
            url('/resume.m3u8'),
            {'Accept-Language': language},
            hls: true,
            positionSeconds: pos,
          );
      final first = await at(11);
      expect(first.exactFullHD, isTrue);
      expect(first.sampledAt, isNotNull);
      expect(await at(12), same(first));
      expect(seen['/resume-b.ts'], 1);
      expect(await at(12, language: 'en'), isNot(same(first)));
      expect(seen['/resume-b.ts'], 2);
      expect(await at(9), isNot(same(first)));
      expect(seen['/resume-a.ts'], 1);
    },
  );

  test(
    'five silent media servers cannot consume the full race deadline',
    () async {
      final token = CancelToken();
      final pending = [
        for (var i = 0; i < 5; i++)
          probe.measure(url('/stall$i.ts'), {}, cancel: token),
      ];
      try {
        final available = await probe.measure(
          url('/fresh.ts'),
          {},
          timeout: const Duration(seconds: 3),
        );
        expect(available.exactFullHD, isTrue, reason: available.reason);
        expect(seen.keys.where((k) => k.startsWith('/stall')), hasLength(5));
        expect(seen['/fresh.ts'], 1);
        expect(available.mediaQueueMs, greaterThan(0));
      } finally {
        token.cancel();
        await Future.wait(pending);
      }
    },
  );
}
