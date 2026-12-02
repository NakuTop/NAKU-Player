import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_nas_playback.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_route_probe.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';
import 'package:kazumi/request/core/network_config.dart';

void main() {
  test('an empty decoder snapshot lets Media3 try the measured HD route', () async {
    final environment = CinemaTVMediaEnvironment(
      supported: () => true,
      reader: () async => {'decoderCapabilities': []},
    );
    await environment.refresh();
    expect(environment.supports(const CinemaMediaProbeResult(ok: true,
        elapsedMs: 5, width: 1920, height: 800, codec: 'H.264')), isTrue);
  });

  test('original selection keeps a bundled decoder after native encodes', () async {
    final env = CinemaTVMediaEnvironment(supported: () => true, reader: () async => {
      'decoderCapabilities': [
        {'codec': 'AVC', 'maxWidth': 3840, 'maxHeight': 2160},
        {'codec': 'HEVC', 'maxWidth': 1920, 'maxHeight': 1080},
      ],
      'audioDecoders': ['audio/mp4a-latm'],
      'displayCapabilities': {'known': true, 'hdr10': false, 'dolbyVision': false},
    });
    await env.refresh();
    int rank(String encode) => env.originalCompatibility(OriginalEdition(
        name: 'Movie.2160p.$encode', hash: 'a' * 40, size: 100,
        seeds: 1, pack: false, magnet: ''));
    expect(rank('AVC.SDR.AAC5.1'), 0);
    expect(rank('AVC.TrueHD.AAC5.1'), 0);
    expect(rank('AVC.TrueHD'), 1);
    expect(rank('AVC.HDR10'), 1);
    expect(rank('HEVC.SDR.AAC'), 2);
    expect(rank('HEVC.TrueHD'), 2);
    expect(rank('HEVC.DV.Profile.5'), -1);
    expect(rank('AV1'), -1);
  });

  test('4K original selection respects the reported Dolby Vision capability', () async {
    Future<CinemaTVMediaEnvironment> screen({required bool dolbyVision}) async {
      final environment = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {
          'decoderCapabilities': [
            {'codec': 'HEVC', 'maxWidth': 3840, 'maxHeight': 2160},
          ],
          'displayCapabilities': {
            'known': true, 'hdr10': true, 'hlg': true, 'dolbyVision': dolbyVision,
          },
        },
      );
      await environment.refresh();
      return environment;
    }

    final hdrScreen = await screen(dolbyVision: false);
    final dvScreen = await screen(dolbyVision: true);
    int rank(CinemaTVMediaEnvironment screen, String tag) =>
        screen.originalCompatibility(OriginalEdition(
          name: 'Movie.2160p.HEVC.$tag', hash: 'a' * 40, size: 100,
          seeds: 1, pack: false, magnet: '',
        ));
    for (final tag in ['dvhe.05.06', 'dvh1.05.06']) {
      expect(rank(hdrScreen, tag), -1);
      expect(rank(dvScreen, tag), 0);
    }
    expect(rank(hdrScreen, 'dvh1.08.06.HDR10'), 0);
    expect(rank(hdrScreen, 'HDR10'), 0);
    expect(rank(hdrScreen, 'SDR'), 0);
  });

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
