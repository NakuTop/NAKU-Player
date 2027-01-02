import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_route_probe.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'cinema_video_metadata_test.dart' show hevcTs;

import 'package:kazumi/features/cinema/cinema_work_sources.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/services/platform/naku_device.dart';

class _TVDiscovery extends CinemaRepository {
  int pending = 0, peak = 0;
  final seen = <String>{};
  @override
  Future<CinemaPage> searchProgressive(
    CinemaSource source,
    String keyword, {
    int page = 1,
    required void Function(List<CinemaTitle>) onBatch,
  }) async {
    seen.add(source.id);
    pending++;
    if (pending > peak) peak = pending;
    await Future<void>.delayed(const Duration(milliseconds: 4));
    pending--;
    return const CinemaPage(items: []);
  }
}

void main() {
  test(
    'TV progressive discovery recycles slots and visits all eligible sources',
    () async {
      final repo = _TVDiscovery();
      await discoverCinemaWorkSources(
        anchor: const CinemaTitle(
          id: 'id',
          sourceId: 'home',
          title: '测试',
          category: '电影',
        ),
        known: [],
        sources: [
          for (int i = 0; i < 10; i++)
            CinemaSource(
              id: 's$i',
              name: 'source$i',
              kind: CinemaSourceKind.maccms,
              url: 'https://example.invalid/api$i',
            ),
        ],
        repository: repo,
        isCurrent: () => true,
        fillAvailableSlots: true,
        parallelSources: true,
        maxParallelSources: 4,
      ).drain<void>();
      expect(repo.peak, 4);
      expect(repo.seen, hasLength(10));
    },
  );
  test(
    'TV reopens a completed cacheable VOD once, respecting origin and header boundaries',
    () async {
      final prior = NakuDevice.isTV;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dio = Dio();
      final transport = CinemaMediaTransport(dio: dio);
      final requests = <String, int>{};
      server.listen((req) async {
        final path = req.uri.path;
        requests[path] = (requests[path] ?? 0) + 1;
        req.response.headers.set(
          'Cache-Control',
          path == '/private'
              ? 'private'
              : path == '/disabled'
              ? 'no-store'
              : 'public,max-age=90',
        );
        req.response.writeln('#EXTM3U');
        if (path == '/encrypted') {
          req.response.writeln('#EXT-X-KEY:METHOD=AES-128,URI="key"');
        }
        req.response.writeln('#EXTINF:5,\nsegment.ts');
        if (path != '/live') req.response.writeln('#EXT-X-ENDLIST');
        await req.response.close();
      });
      try {
        NakuDevice.isTV = true;
        for (final name in [
          'vod',
          'live',
          'private',
          'disabled',
          'encrypted',
          'changed',
          'anonymous',
        ]) {
          final url = Uri.parse('http://127.0.0.1:${server.port}/$name');
          await transport.document(url, {}, rememberVOD: name != 'anonymous');
          await transport.document(url, {
            if (name == 'changed') 'Referer': 'https://example.invalid',
          });
          expect(requests['/$name'], name == 'vod' ? 1 : 2, reason: name);
          if (name == 'vod') {
            await transport.document(url, {});
            expect(requests['/$name'], 2);
          }
        }
      } finally {
        NakuDevice.isTV = prior;
        dio.close(force: true);
        await server.close(force: true);
      }
    },
  );
  group('TV resume reuses rendered HD only inside the observed window', () {
    final at = DateTime.utc(2026);
    CinemaPlaybackCandidate candidate({
      String header = 'a',
      int episode = 0,
      String url = 'https://example.invalid/movie.m3u8',
    }) => CinemaPlaybackCandidate(
      source: CinemaSource(
        id: 'source',
        name: 'fixture',
        kind: CinemaSourceKind.maccms,
        url: 'https://example.invalid/api',
        requestHeaders: {'Referer': header},
      ),
      title: CinemaTitle(
        id: 'movie',
        sourceId: 'source',
        title: '剧集',
        category: '剧集',
        routes: [
          CinemaRoute(
            name: 'main',
            episodes: [
              CinemaEpisode(name: '第1集', url: url),
              CinemaEpisode(name: '第2集', url: url),
            ],
          ),
        ],
      ),
      routeIndex: 0,
      episodeIndex: episode,
    );
    CinemaTVResumeWindow record(CinemaPlaybackCandidate c) =>
        CinemaTVResumeWindow(
          candidate: c,
          revision: 5,
          at: at,
          position: 151,
          bufferedUntil: 172,
          rate: 1,
        );
    final window = record(candidate());
    bool matches({
      CinemaPlaybackCandidate? choice,
      int network = 5,
      int offset = 150,
      double speed = 1,
      int age = 10,
    }) => window.covers(
      choice ?? candidate(),
      network: network,
      offset: offset,
      speed: speed,
      now: at.add(Duration(seconds: age)),
    );

    test('permits a small persistence lag but retains playback reserve', () {
      expect(matches(), isTrue);
      expect(matches(offset: 147), isTrue);
      expect(matches(offset: 168), isTrue);
      expect(matches(offset: 169), isFalse);
      expect(matches(offset: 146), isFalse);
      expect(matches(offset: 0), isFalse);
      expect(matches(speed: 2), isFalse);
    });
    test('isolates episode, headers, signed address and network', () {
      expect(matches(network: 6), isFalse);
      expect(matches(choice: candidate(episode: 1)), isFalse);
      expect(matches(choice: candidate(header: 'b')), isFalse);
      expect(
        matches(choice: candidate(url: 'https://example.invalid/other')),
        isFalse,
      );
    });
    test(
      'expires after two minutes, on clock reversal or signed URL expiry',
      () {
        expect(matches(age: 119), isTrue);
        expect(matches(age: 120), isFalse);
        expect(matches(age: -1), isFalse);
        final c = candidate(
          url: 'https://example.invalid/movie.m3u8?exp=1767225610',
        );
        expect(
          record(c).covers(
            c,
            network: 5,
            offset: 151,
            speed: 1,
            now: at.add(const Duration(seconds: 11)),
          ),
          isFalse,
        );
      },
    );
  });

  test(
    'real TV low-bitrate VOD can win without accepting unknown or insufficient prefixes',
    () {
      CinemaMediaProbeResult sample({
        int segment = 466256,
        int? bitrate = 358085,
        double rate = .94,
        int size = 131072,
      }) => CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 1400,
        firstByteMs: 430,
        mbps: rate,
        bitrate: bitrate,
        width: 1800,
        height: 1080,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
        sampleBytes: size,
        segmentBytes: segment,
        sampledRange: (start: 0, end: 10.417),
      );
      bool eligible(CinemaMediaProbeResult r) =>
          cinemaSustainableStartup(r, television: true);
      expect(eligible(sample()), isTrue);
      expect(eligible(sample(size: 262144)), isTrue);
      expect(eligible(sample(rate: .55)), isFalse);
      expect(eligible(sample(segment: 1500000)), isFalse);
      expect(eligible(sample(bitrate: 2000000)), isFalse);
      expect(eligible(sample(segment: 0)), isFalse);
      expect(eligible(sample(size: 8192)), isFalse);
      expect(
        cinemaSustainableStartup(sample(), television: true, playbackRate: 2),
        isFalse,
      );
      expect(
        cinemaTVComparisonGrace(sample(), playbackRate: 1),
        greaterThan(cinemaTVComparisonGrace(sample(rate: 16), playbackRate: 1)),
      );
    },
  );

  test(
    'a measured two-second HD segment has a bounded comparison window, not a false stable rating',
    () {
      const short = CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 1800,
        firstByteMs: 1100,
        sampleBytes: 131072,
        segmentBytes: 479400,
        sampledRange: (start: 24, end: 26),
        mbps: 0.80,
        bitrate: 1917600,
        width: 1920,
        height: 1080,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
      for (final size in [(1800, 1080), (1920, 800)]) {
        expect(
          cinemaTVProvisionalGrace(
            CinemaMediaProbeResult(
              ok: true, elapsedMs: 1800, firstByteMs: 1100,
              sampleBytes: 131072, segmentBytes: 479400,
              sampledRange: (start: 24, end: 26),
              mbps: 0.80, bitrate: 1917600,
              width: size.$1, height: size.$2,
              qualityEvidence: CinemaQualityEvidence.videoHeader,
            ),
            playbackRate: 1,
          ),
          isNull,
        );
      }
      expect(cinemaSustainableStartup(short, television: true), isFalse);
      expect(
        cinemaTVProvisionalGrace(short, playbackRate: 1),
        const Duration(milliseconds: 850),
      );
      expect(
        cinemaTVProvisionalGrace(short, playbackRate: 2),
        const Duration(milliseconds: 1450),
      );
      expect(
        cinemaTVProvisionalGrace(
          const CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 1,
            width: 1920,
            height: 1080,
            qualityEvidence: CinemaQualityEvidence.manifest,
          ),
          playbackRate: 1,
        ),
        isNull,
      );
    },
  );

  for (final status in [200, 206]) {
    test(
      'TV accepts $status once, forwards prefix + unread tail without a second download',
      () async {
        final wasTV = NakuDevice.isTV;
        NakuDevice.isTV = true;
        addTearDown(() => NakuDevice.isTV = wasTV);
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final dio = Dio();
        final transport = CinemaMediaTransport(dio: dio);
        final probe = CinemaMediaProbe(
          transport: transport,
          quick: true,
          preferFullHD: true,
          tvStartup: true,
        );
        final root = Uri.parse('http://127.0.0.1:${origin.port}/vod.m3u8');
        final tail = Completer<void>();
        final rest = Completer<void>();
        final body = Uint8List(status == 206 ? 1519604 : 466256)
          ..setAll(0, hevcTs(width: 1920, height: 1080));
        for (var i = 131072; i < body.length; i++) {
          body[i] = i % 251;
        }
        int reads = 0;
        origin.listen((req) async {
          final out = req.response;
          try {
            if (req.uri.path.endsWith('m3u8')) {
              out.write(
                '#EXTM3U\n#EXTINF:10,\nfirst.ts\n#EXTINF:10,\nsecond.ts\n#EXT-X-ENDLIST\n',
              );
            } else {
              reads++;
              out.statusCode = status;
              if (status == 206) {
                out.headers.set(
                  'content-range',
                  'bytes 0-${body.length - 1}/${body.length}',
                );
              }
              out.contentLength = body.length;
              out.add(body.sublist(0, 149721));
              await out.flush();
              await tail.future;
              // Delimit the response at the verification boundary. The
              // loopback socket can otherwise coalesce the entire tail.
              if (status == 206) {
                out.add(body.sublist(149721, 512 * 1024));
                await out.flush();
                await rest.future;
                out.add(body.sublist(512 * 1024));
              } else {
                out.add(body.sublist(149721));
              }
            }
            await out.close();
          } on IOException {
            /* client cancelled */
          }
        });
        try {
          final result = await probe.measureAt(
            root.toString(),
            {},
            positionSeconds: 12,
            timeout: const Duration(seconds: 2),
          );
          expect(result.confirmedQualityTier, 1080, reason: result.reason);
          expect(result.sampleBytes, 131072);
          expect(result.covers(12), isTrue);
          expect(result.covers(0), isFalse);
          final response = await transport.playbackStream(
            root.resolve('second.ts'),
            {},
            range: status == 206 ? 'bytes=0-' : null,
          );
          expect(response.statusCode, status);
          expect(response.extra['nakuFreshOriginRead'], isNull);
          tail.complete();
          final verified = await result.tvCompletion?.timeout(const Duration(seconds: 2));
          expect(verified?.sampleBytes, status == 206 ? 512 * 1024 : body.length);
          rest.complete();
          final bytes = await response.data!.stream
              .expand((chunk) => chunk)
              .toList();
          expect(reads, 1);
          expect(bytes, orderedEquals(body));
          expect(verified?.exactFullHD, isTrue);
          expect(verified?.segmentBytes, body.length);
          final second = await transport.playbackStream(
            root.resolve('second.ts'),
            {},
          );
          await second.data!.stream.drain<void>();
          expect(second.extra['nakuFreshOriginRead'], isTrue);
          expect(reads, 2);
        } finally {
          if (!tail.isCompleted) tail.complete();
          if (!rest.isCompleted) rest.complete();
          dio.close(force: true);
          await origin.close(force: true);
        }
      },
    );
  }
}
