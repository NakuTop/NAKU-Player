import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_nas_playback.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_route_probe.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';
import 'package:kazumi/features/cinema/cinema_source_priority.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/platform/naku_device.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'system proxy honors exclusions and explicit proxy remains authoritative',
    () async {
      final environment = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {
          'key': 'network-a',
          'proxyHost': 'proxy.example',
          'proxyPort': 8080,
          'proxyExclusionList': ['*.direct.example'],
          'hasPac': false,
        },
      );
      await environment.refresh();
      expect(
        environment
            .proxyFor(
              Uri.parse('https://cdn.example/video'),
              const NetworkConfig(),
            )
            ?.host,
        'proxy.example',
      );
      expect(
        environment.proxyFor(
          Uri.parse('https://cdn.direct.example/video'),
          const NetworkConfig(),
        ),
        isNull,
      );
      expect(
        environment.proxyFor(
          Uri.parse('http://192.168.1.10/video'),
          const NetworkConfig(),
        ),
        isNull,
      );
      expect(
        environment
            .proxyFor(
              Uri.parse('https://cdn.example/video'),
              const NetworkConfig(proxyHost: 'manual.example', proxyPort: 8181),
            )
            ?.host,
        'manual.example',
      );
    },
  );
  test('All clients check actual VOD payload and rechecks a slow 256 KiB HD prefix', () {
    CinemaMediaProbeResult sample(double speed, {bool vod = true, int bytes = 262144}) =>
        CinemaMediaProbeResult(
          ok: true, elapsedMs: 5034, mbps: speed, bitrate: 800000,
          sampleBytes: bytes, segmentBytes: vod ? 3000000 : 0,
          sampledRange: vod ? (start: 90.0, end: 94.0) : null,
          width: 1920, height: 800, qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
    expect(cinemaTVStartupBitrate(sample(6)), 6000000);
    expect(cinemaSustainableStartup(sample(6), television: true), isFalse);
    expect(cinemaSustainableStartup(sample(6), television: false), isFalse);
    expect(cinemaSustainableStartup(sample(8), television: true), isTrue);
    expect(cinemaSustainableStartup(sample(8), television: true, playbackRate: 2), isFalse);
    final prefix = sample(2.11, vod: false);
    expect(cinemaSustainableStartup(prefix, television: true), isFalse);
    expect(cinemaTVNeedsFullSample(prefix, playbackRate: 1), isTrue);
    expect(cinemaSustainableStartup(prefix, television: false), isFalse);
    expect(cinemaTVNeedsFullSample(sample(2, bytes: 196608), playbackRate: 1), isTrue);
    expect(cinemaTVNeedsFullSample(sample(2.11, bytes: 1572864), playbackRate: 1), isFalse);
  });

  test('TV fallback distinguishes failed manifests, soft range errors and pending reads', () {
    const source = CinemaSource(
      id: 'test', name: 'fixture', kind: CinemaSourceKind.maccms,
      url: 'https://example.invalid/api',
    );
    final title = CinemaTitle(
      id: 'movie', sourceId: source.id, title: '电影', category: '电影',
      routes: [
        for (final name in ['main', 'range', 'pending'])
          CinemaRoute(name: name, episodes: [
            CinemaEpisode(name: '正片', url: 'https://example.invalid/$name.m3u8'),
          ]),
      ],
    );
    final choices = [
      for (var i = 0; i < 3; i++)
        CinemaPlaybackCandidate(title: title, source: source, routeIndex: i, episodeIndex: 0),
    ];
    const denied = CinemaMediaProbeResult(
      ok: false, elapsedMs: 10, stage: CinemaMediaStage.playlist,
      reason: 'HTTP 403 · 片源鉴权失败',
    );
    const range = CinemaMediaProbeResult(
      ok: false, elapsedMs: 20, stage: CinemaMediaStage.segment,
      playlistRead: true, reason: 'HTTP 403 · 片源鉴权失败',
    );
    final samples = {choices[0].key: denied, choices[1].key: range};
    expect(cinemaTVUnmeasuredRegular(choices, samples), choices[2]);
    samples[choices[2].key] = denied;
    expect(cinemaTVUnmeasuredRegular(choices, samples), choices[1]);
    samples[choices[1].key] = denied;
    expect(cinemaTVUnmeasuredRegular(choices, samples), isNull);
  });

  testWidgets('TV handoff timeout releases only the overdue source', (tester) async {
    const source = CinemaSource(
      id: 'tv', name: 'fixture', kind: CinemaSourceKind.maccms,
      url: 'https://example.invalid/api',
    );
    const title = CinemaTitle(
      id: 'movie', sourceId: 'tv', title: '电影', routes: [
        CinemaRoute(name: 'hls', episodes: [
          CinemaEpisode(name: '正片', url: 'https://example.invalid/movie.m3u8'),
        ]),
      ],
    );
    final target = CinemaRouteProbeBatch.plan(const [
      CinemaPlaybackCandidate(title: title, source: source, routeIndex: 0, episodeIndex: 0),
    ]).single;
    final other = CinemaRouteProbeTarget('https://other.invalid/movie.m3u8', {}, true);
    final slow = CancelToken(), alternate = CancelToken();
    final handoff = CinemaProbeHandoff({target: slow, other: alternate});
    final inherited = handoff.take(target, maxWait: const Duration(milliseconds: 1500))!;
    await tester.pump(const Duration(milliseconds: 1501));
    expect(await inherited, isNull);
    expect(slow.isCancelled, isTrue);
    expect(alternate.isCancelled, isFalse);
    handoff.complete(target, const CinemaMediaProbeResult(ok: true, elapsedMs: 2200));
    handoff.cancel();
    await handoff.drained;
  });

  test('TV selects stable 1920x1080 before faster cropped streams', () {
    const source = CinemaSource(
      id: 'same', name: 'fixture', kind: CinemaSourceKind.maccms,
      url: 'https://example.invalid/api',
    );
    final title = CinemaTitle(
      id: 'movie', sourceId: source.id, title: '同一电影', category: '电影',
      routes: [
        for (final name in ['scope', 'hd', 'sd'])
          CinemaRoute(name: name, episodes: [
            CinemaEpisode(name: '正片', url: 'https://example.invalid/$name.m3u8'),
          ]),
      ],
    );
    final choices = [
      for (var i = 0; i < 3; i++)
        CinemaPlaybackCandidate(title: title, source: source, routeIndex: i, episodeIndex: 0),
    ];
    CinemaMediaProbeResult sample(int height, double mbps, int ms, {int width = 1920}) =>
        CinemaMediaProbeResult(
          ok: true, elapsedMs: ms, mbps: mbps, bitrate: 6000000,
          width: height == 720 ? 1280 : width, height: height,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
          sampleBytes: 262144, segmentBytes: 2097152,
        );
    final results = {
      choices[0].key: sample(800, 3, 80),
      choices[1].key: sample(1080, 12, 180),
      choices[2].key: sample(720, 90, 25),
    };
    int? selected() => cinemaTVBestRegularCandidate(choices, results)?.routeIndex;
    expect(selected(), 1);
    expect(cinemaTVNeedsFullSample(results[choices[0].key]!, playbackRate: 1), isTrue);
    expect(cinemaTVNeedsFullSample(results[choices[1].key]!, playbackRate: 1), isFalse);
    expect(cinemaTVNeedsFullSample(results[choices[1].key]!, playbackRate: 2), isTrue);
    final previous = NakuDevice.isTV;
    addTearDown(() => NakuDevice.isTV = previous);
    NakuDevice.isTV = true;
    for (final cropped in [
      sample(800, 21, 30), sample(1080, 25, 20, width: 1800),
      sample(1080, 23, 10, width: 1440),
    ]) {
      results[choices[0].key] = cropped;
      expect(selected(), 1);
      expect(cinemaFullHDComparisonWindow(cropped), isNull);
      expect(cinemaFastestFullHD(choices, results, supported: (_) => true), choices[1]);
      final full = results.remove(choices[1].key)!;
      expect(cinemaFastestFullHD(choices, results, supported: (_) => true), isNull);
      expect(selected(), 0);
      results[choices[1].key] = full;
    }
    results[choices[0].key] = sample(1080, 21, 250);
    expect(selected(), 1, reason: 'Both sustain 1080p. The 180ms route starts sooner.');
    results[choices[0].key] = sample(1080, 21, 180);
    expect(selected(), 0, reason: 'More reserve wins identical startup time.');
    results[choices[0].key] = sample(800, 4, 80);
    results[choices[1].key] = sample(1080, 5, 90);
    expect(selected(), 2);
    results.remove(choices[2].key);
    // Faster HTTP completion must not win against greater playout reserve.
    expect(selected(), 1);
    results[choices[0].key] = sample(800, 6, 175);
    expect(selected(), 0);
  });

  test('only actual Full HD gets the TV resume shortcut', () {
    expect(cinemaIsFullHDRaster(1920, 1080), isTrue);
    for (final size in [(1920, 800), (1800, 1080), (1440, 1080), (1280, 720)]) {
      expect(cinemaIsFullHDRaster(size.$1, size.$2), isFalse);
      expect(cinemaTVMayUpgradeRaster(size.$1, size.$2), isTrue);
    }
    for (final size in [(0, 0), (1920, 1080), (3840, 2160)]) {
      expect(cinemaTVMayUpgradeRaster(size.$1, size.$2), isFalse);
    }
    final full = CinemaHlsVariant(Uri.parse('https://test.invalid/hd'), 5000000, 1920, 1080);
    final wide = CinemaHlsVariant(Uri.parse('https://test.invalid/wide'), 8000000, 2048, 1080);
    final previous = NakuDevice.isTV;
    addTearDown(() => NakuDevice.isTV = previous);
    NakuDevice.isTV = true;
    for (final variants in [[full, wide], [wide, full]]) {
      expect(cinemaTVHlsCandidates(variants, regularOnly: true).first, full);
      expect(cinemaPreferredHlsVariant(variants, fullHD: true), full);
      expect(cinemaPreferredHlsVariant(variants), wide);
    }
  });

  test('unresolved PAC is not silently bypassed', () async {
    final environment = CinemaTVMediaEnvironment(
      supported: () => true,
      reader: () async => {'key': 'pac', 'hasPac': true},
    );
    await environment.refresh();
    expect(
      () => environment.proxyFor(
        Uri.parse('https://cdn.example/video'),
        const NetworkConfig(),
      ),
      throwsFormatException,
    );
    expect(
      environment.proxyFor(
        Uri.parse('https://192.168.1.10/video'),
        const NetworkConfig(),
      ),
      isNull,
    );
  });
  test('TV chooses HDR10 over DV5 even when DV-only variant has more pixels', () async {
    final environment = CinemaTVMediaEnvironment(
      supported: () => true,
      reader: () async => {
        'decoderCapabilities': [
          {'codec': 'HEVC', 'maxWidth': 3840, 'maxHeight': 2160},
          {'codec': 'AVC', 'maxWidth': 1920, 'maxHeight': 1080},
        ],
        'displayCapabilities': {
          'known': true,
          'dolbyVision': false,
          'hdr10': true,
          'hlg': true,
        },
      },
    );
    await environment.refresh();
    const manifest =
        '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=20000000,RESOLUTION=3840x2160,CODECS="dvhe.05.06",VIDEO-RANGE=PQ\n'
        'dv5.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=15000000,RESOLUTION=3840x2160,CODECS="dvh1.08.06",VIDEO-RANGE=PQ\n'
        'dv8.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=10000000,RESOLUTION=3840x2160,CODECS="hvc1.2.4.L153",VIDEO-RANGE=PQ\n'
        'hdr10.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028",VIDEO-RANGE=SDR\n'
        'sdr.m3u8\n';
    final variants = cinemaHlsVariants(
      manifest,
      Uri.parse('https://fixture.invalid/master.m3u8'),
    );
    expect(variants.first.codec, 'HEVC');
    expect(variants.first.codecs, 'dvhe.05.06');
    expect(variants.where(environment.supportsVariant).map((v) => v.uri.path), [
      '/dv8.m3u8',
      '/hdr10.m3u8',
      '/sdr.m3u8',
    ]);
    final sdr = CinemaTVMediaEnvironment(
      supported: () => true,
      reader: () async => {
        'displayCapabilities': {
          'known': true,
          'dolbyVision': false,
          'hdr10': false,
          'hlg': false,
        },
      },
    );
    await sdr.refresh();
    expect(variants.where(sdr.supportsVariant).map((v) => v.uri.path), [
      '/sdr.m3u8',
    ]);
  });

  test('incomplete TV hardware reports do not eliminate ordinary AVC', () async {
    for (final rows in [
      [],
      [{'codec': 'HEVC', 'maxWidth': 3840, 'maxHeight': 2160}],
    ]) {
      final environment = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {'key': 'decoder', 'decoderCapabilities': rows},
      );
      await environment.refresh();
      expect(environment.supports(const CinemaMediaProbeResult(
        ok: true, elapsedMs: 1, width: 1920, height: 800, codec: 'AVC',
      )), true);
      expect(environment.supports(const CinemaMediaProbeResult(
        ok: true, elapsedMs: 1, width: 3840, height: 2160, codec: 'AVC',
      )), rows.isEmpty);
    }
  });

  test('one codec maximum does not claim support for another codec', () async {
    final environment = CinemaTVMediaEnvironment(
      supported: () => true,
      reader: () async => {
        'key': 'decoder',
        'decoderCapabilities': [
          {'codec': 'AVC', 'maxWidth': 1920, 'maxHeight': 1080},
          {'codec': 'HEVC', 'maxWidth': 3840, 'maxHeight': 2160},
        ],
      },
    );
    await environment.refresh();
    CinemaMediaProbeResult result(String codec) => CinemaMediaProbeResult(
      ok: true,
      elapsedMs: 1,
      codec: codec,
      width: 3840,
      height: 2160,
    );
    expect(environment.supports(result('H.264')), false);
    expect(environment.supports(result('HEVC')), true);
    expect(environment.supports(result('AV1')), false);
  });
  test(
    'TV NAS profiles use numeric dimensions within decoder limit, not list order',
    () {
      final options = CinemaNASPlaybackOptions.fromMap({
        'isRelayOrigin': true,
        'profiles': [
          {'id': '854x480', 'label': '4K label is not evidence'},
          {'id': '3840x2160', 'label': '2160p'},
          {'id': '1920x1080', 'label': '1080p'},
          {'id': '1280x720', 'label': '720p'},
        ],
      });
      expect(options.tvProfiles(), ['1920x1080', '1280x720', '854x480']);
      expect(
        options.tvProfiles(maxWidth: 3840, maxHeight: 2160).first,
        '3840x2160',
      );
    },
  );
  test(
    'TV picks highest measured sustainable quality, not fastest lower quality',
    () {
      const source = CinemaSource(
        id: 'fixture',
        name: 'fixture',
        kind: CinemaSourceKind.maccms,
        url: 'https://example.invalid/api',
      );
      final title = CinemaTitle(
        id: 'one',
        sourceId: source.id,
        title: '同一集',
        routes: [
          for (final name in ['high', 'low'])
            CinemaRoute(
              name: name,
              episodes: [
                CinemaEpisode(
                  name: '第1集',
                  url: 'https://example.invalid/$name.mp4',
                ),
              ],
            ),
        ],
      );
      CinemaRouteMeasurement measure(
        int route,
        int width,
        int height,
        double mbps,
        int bitrate,
      ) => CinemaRouteMeasurement(
        CinemaPlaybackCandidate(
          title: title,
          source: source,
          routeIndex: route,
          episodeIndex: 0,
        ),
        CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 100,
          width: width,
          height: height,
          mbps: mbps,
          bitrate: bitrate,
        ),
      );
      final high = measure(0, 3840, 2160, 50, 20000000),
          low = measure(1, 1920, 1080, 100, 4000000);
      expect(cinemaBestMeasuredTVRoute([low, high])?.candidate.routeIndex, 0);
      expect(
        cinemaBestMeasuredTVRoute([
          low,
          measure(0, 3840, 2160, 10, 20000000),
        ])?.candidate.routeIndex,
        1,
      );
      expect(
        cinemaBestMeasuredTVRoute([
          low,
          high,
        ], supported: (result) => result.width! <= 1920)?.candidate.routeIndex,
        1,
      );
    },
  );
  test(
    'HLS quality filtering retains rendition groups, headers and relative URI',
    () {
      const master =
          '#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="中文",URI="audio/index.m3u8"\n#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="简中",URI="sub/index.m3u8"\n#EXT-X-STREAM-INF:BANDWIDTH=20000000,RESOLUTION=3840x2160,CODECS="hvc1.1.6.L120,mp4a.40.2",AUDIO="audio",SUBTITLES="subs"\n4k/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",AUDIO="audio",SUBTITLES="subs"\n1080/index.m3u8\n';
      final base = Uri.parse('https://example.invalid/title/master.m3u8');
      final selected = cinemaTVSelectHlsVariant(
        master,
        base,
        base.resolve('1080/index.m3u8'),
      );
      expect(selected, contains('#EXT-X-VERSION:6'));
      expect(selected, contains('URI="audio/index.m3u8"'));
      expect(selected, contains('URI="sub/index.m3u8"'));
      expect(selected, contains('AUDIO="audio",SUBTITLES="subs"'));
      expect(selected, contains('1080/index.m3u8'));
      expect(selected, isNot(contains('4k/index.m3u8')));
      expect(cinemaHlsVariants(selected, base).single.codec, 'AVC');
    },
  );

  group('TV original fallback', () {
    test('handoff accepts only the same request and episode on another provider', () {
      const source = CinemaSource(id: 'a', name: 'original',
          kind: CinemaSourceKind.maccms, url: 'https://a.invalid/');
      CinemaTitle show(String id) => CinemaTitle(
        id: id, sourceId: id, title: '测试剧 第一季', year: '2024', category: '电视剧',
        routes: [CinemaRoute(name: id, episodes: [
          for (final n in [1, 2])
            CinemaEpisode(name: '第$n集', url: 'https://$id.invalid/$n.mp4'),
        ])],
      );
      final sent = CinemaPlaybackCandidate(
        title: show('a'), source: source, routeIndex: 0, episodeIndex: 1,
      );
      bool accepts(String? key, int episode) => cinemaTVOriginalCastFallback(
        requestKey: key, sent: sent, title: show('b'),
        routeIndex: 0, episodeIndex: episode,
      );
      expect(accepts(sent.key, 1), true);
      expect(accepts(sent.key, 0), false);
      expect(accepts('retired', 1), false);
      expect(accepts(null, 1), false);
    });

    final uhd = CinemaHlsVariant(Uri.parse('https://test.invalid/4k'), 20000000, 3840, 2160);
    final hd = CinemaHlsVariant(Uri.parse('https://test.invalid/hd'), 5000000, 1920, 1080);
    final low = CinemaHlsVariant(Uri.parse('https://test.invalid/low'), 2000000, 1280, 720);
    final unknown = CinemaHlsVariant(Uri.parse('https://test.invalid/unknown'), 0, null, null);
    test('ordinary HLS cannot drift back to UHD after a master URL changes', () {
      final variants = [low, uhd, unknown, hd];
      expect(cinemaTVHlsCandidates(variants, regularOnly: true), [hd, low, unknown]);
      expect(cinemaTVHlsCandidates(variants, regularOnly: false).first, uhd);
      expect(cinemaTVHlsCandidates([uhd], regularOnly: true), isEmpty);
    });
    test('verified and single TV renditions do not repeat measurements', () async {
      for (final variants in [[hd], [hd, low]]) {
        var attempts = 0;
        final result = await cinemaTVResolveHlsVariant(
          variants, playbackRate: 1, supported: (_) => true,
          verified: variants.length == 1 ? [] : [hd.uri],
          measure: (_) async {
            attempts++;
            return const CinemaMediaProbeResult(ok: false, elapsedMs: 0);
          },
        );
        expect(attempts, 0);
        expect(result, hd);
      }
    });
    test('TV can upgrade an expensive 720p to efficient HD without selecting UHD', () {
      final lower = CinemaHlsVariant(Uri.parse('https://test.invalid/720'), 7000000, 1280, 720);
      final other = CinemaHlsVariant(Uri.parse('https://test.invalid/alt'), 5500000, 1920, 1080);
      final scope = CinemaHlsVariant(Uri.parse('https://test.invalid/scope'), 2000000, 1920, 800);
      final variants = [uhd, lower, scope, other, hd, low];
      expect(cinemaTVHlsUpgradeTarget(variants, lower.uri.toString(), {}), hd);
      expect(cinemaTVHlsUpgradeTarget(variants, lower.uri.toString(), {hd.uri.toString()}), other);
      expect(cinemaTVHlsUpgradeTarget(variants, 'expired', {}), isNull);
    });
    test('TV bills one request delay per segment, but rejects a slow body or tiny burst', () {
      CinemaMediaProbeResult probe(int wait, int bytes) => CinemaMediaProbeResult(
        ok: true, elapsedMs: 525, firstByteMs: wait, mbps: 4, bitrate: 5000000,
        sampleBytes: bytes, segmentBytes: 2500000,
        width: 1920, height: 1080, qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
      expect(cinemaSustainableStartup(probe(410, 262144)), true);
      expect(cinemaSustainableStartup(probe(410, 262144), playbackRate: 2), false);
      expect(cinemaSustainableStartup(probe(30, 262144)), false);
      expect(cinemaSustainableStartup(probe(40, 32768)), false);
      expect(probe(410, 262144).mbps, 4);
    });
    test('TV checks a sibling when the advertised HD variant is cropped or unverified', () async {
      for (final size in [(1920, 800), (1800, 1080), (1920, 1080)]) {
        final selected = await cinemaTVResolveHlsVariant(
          [hd, low], regularOnly: true, playbackRate: 1, supported: (_) => true,
          measure: (v) async => CinemaMediaProbeResult(
            ok: true, elapsedMs: v == low ? 180 : 30, mbps: 20,
            width: v == low ? 1920 : size.$1, height: v == low ? 1080 : size.$2,
            qualityEvidence: v == hd && size == (1920, 1080)
                ? CinemaQualityEvidence.manifest : CinemaQualityEvidence.videoHeader,
          ),
        );
        expect(selected, low);
      }
    });
    test('TV picks the actual HD stream over inverted master labels', () async {
      final selected = await cinemaTVResolveHlsVariant(
        [hd, low],
        playbackRate: 1,
        supported: (_) => true,
        measure: (v) async => CinemaMediaProbeResult(
          ok: true, elapsedMs: 30, mbps: 20,
          width: v == low ? 1920 : 1280, height: v == low ? 1080 : 720,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        ),
      );
      expect(selected, low);
    });
    test('TV does not drop to an untested third variant after two timeouts', () async {
      final selected = await cinemaTVResolveHlsVariant(
        [hd, low, unknown],
        playbackRate: 1,
        supported: (_) => true,
        measure: (v) async => throw TimeoutException('origin'),
      );
      expect(selected, hd);
    });
    testWidgets('a sustainable TV Full HD rendition does not wait for the spare', (tester) async {
      final pending = Completer<CinemaMediaProbeResult>();
      CinemaHlsVariant? result;
      final picked = cinemaTVResolveHlsVariant(
        [hd, low], playbackRate: 1, supported: (_) => true,
        measure: (v) async {
          if (v == low) return pending.future;
          return const CinemaMediaProbeResult(
            ok: true, elapsedMs: 20, mbps: 12, width: 1920, height: 1080,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
        },
      );
      unawaited(picked.then((v) => result = v));
      await tester.pump();
      expect(result, hd);
      pending.complete(const CinemaMediaProbeResult(ok: false, elapsedMs: 0));
      await tester.pump();
      expect(result, hd);
    });
    testWidgets('TV probes two variants together and closes one two-second window', (tester) async {
      final attempts = <CinemaHlsVariant>[];
      final pending = Completer<CinemaMediaProbeResult>();
      final picked = cinemaTVResolveHlsVariant(
        [hd, low, unknown], playbackRate: 1, supported: (_) => true,
        measure: (v) async {
          attempts.add(v);
          if (v == hd) return pending.future;
          return const CinemaMediaProbeResult(
            ok: true, elapsedMs: 20, mbps: 12, width: 1920, height: 1080,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
        },
      );
      expect(attempts, [hd, low]);
      await tester.pump(const Duration(seconds: 2));
      expect(await picked, low);
      pending.complete(const CinemaMediaProbeResult(ok: true, elapsedMs: 2200, mbps: 50));
      await tester.pump();
      expect(await picked, low);
    });
  });

  group('measured Full HD HLS pin', () {
    final base = Uri.parse('https://example.invalid/title/master.m3u8');
    const master = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="中文",URI="audio/index.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=7000000,RESOLUTION=1920x1080,AUDIO="audio"
advertised/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,AUDIO="audio"
measured/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720,AUDIO="audio"
720/index.m3u8
''';
    final child = base.resolve('measured/index.m3u8');
    const nested = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=5000000
clip.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720
preview.m3u8
''';
    final leaf = child.resolve('clip.m3u8');
    final measured = CinemaMediaProbeResult(
      ok: true,
      elapsedMs: 50,
      width: 1920,
      height: 1080,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
      hlsVariants: [child, leaf],
    );

    test('keeps only the measured path at each level and retains audio', () {
      final pinned = cinemaPinMeasuredFullHDHls(master, base, measured);
      expect(cinemaHlsVariants(pinned, base).single.uri, child);
      expect(pinned, contains('URI="audio/index.m3u8"'));
      expect(pinned, contains('AUDIO="audio"'));

      final pinnedNested = cinemaPinMeasuredFullHDHls(nested, child, measured);
      expect(cinemaHlsVariants(pinnedNested, child).single.uri, leaf);
    });

    test(
      'does not replace a missing measured child with an advertised one',
      () {
        final changed = master.replaceFirst(
          'measured/index.m3u8',
          'new/index.m3u8',
        );
        expect(
          () => cinemaPinMeasuredFullHDHls(changed, base, measured),
          throwsFormatException,
        );
      },
    );

    test('rejects any master that lacks a confirmed Full HD result', () {
      final unconfirmed = CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 80,
        width: 1920,
        height: 1080,
        qualityEvidence: CinemaQualityEvidence.manifest,
        hlsVariants: [child],
      );
      expect(
        () => cinemaPinMeasuredFullHDHls(master, base, unconfirmed),
        throwsFormatException,
      );
      expect(
        () => cinemaPinMeasuredFullHDHls(master, base, null),
        throwsFormatException,
      );
    });

    test('leaves a segment playlist unchanged', () {
      const segments = '#EXTM3U\n#EXTINF:6,\nsegment.ts\n#EXT-X-ENDLIST\n';
      expect(cinemaPinMeasuredFullHDHls(segments, leaf, null), segments);
    });
  });
}
