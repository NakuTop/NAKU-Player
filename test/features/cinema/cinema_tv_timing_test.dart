import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_route_probe.dart';
import 'package:kazumi/features/cinema/cinema_source_priority.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';
import 'package:kazumi/features/cinema/cinema_tv_startup.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_video_metadata_test.dart' show hevcTs;

CinemaSource source(String id, {String header = 'a'}) => CinemaSource(
  id: id,
  name: id,
  kind: CinemaSourceKind.maccms,
  url: 'https://$id.invalid/api',
  requestHeaders: {'Referer': header},
);

CinemaPlaybackCandidate episode(
  CinemaSource s, {
  int index = 0,
  String? address,
  String category = '电视剧',
}) => CinemaPlaybackCandidate(
  source: s,
  title: CinemaTitle(
    id: 'saved',
    sourceId: s.id,
    title: '同一作品 第一季',
    year: '2024',
    category: category,
    routes: [
      CinemaRoute(
        name: 'm3u8',
        episodes: [
          for (final i in [1, 2])
            CinemaEpisode(
              name: '第$i集',
              url: address ?? 'https://${s.id}.invalid/$i.m3u8',
            ),
        ],
      ),
    ],
  ),
  routeIndex: 0,
  episodeIndex: index,
);

class _Library extends CinemaRepository {
  final requests = <String>[];
  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async {
    requests.add(source.id);
    return episode(source).title;
  }
}

class _Probe extends CinemaMediaProbe {
  _Probe(this.connection) : super(transport: CinemaMediaTransport(dio: Dio()));
  final CinemaMediaNetwork connection;
  final calls = <String>[];
  @override
  Future<CinemaMediaProbeResult> measureAt(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
    int positionSeconds = 0,
  }) async {
    calls.add('$url@$positionSeconds');
    return CinemaMediaProbeResult(
      ok: true,
      elapsedMs: 25,
      mbps: url.contains('one.') ? 50 : 14,
      width: 1920,
      height: url.contains('one.') ? 800 : 1080,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
      networkRevision: connection.revision,
      sampledRange: (start: 70.0, end: 80.0),
    );
  }
}

void main() {
  setUp(() {
    final tv = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = tv);
  });

  for (final tv in [true, false]) {
    test('exact stable Full HD beats a fast crop and a false bitrate (tv=$tv)', () {
      NakuDevice.isTV = tv;
      final bank = ['crop','narrow','slow','good','faster'].map((s) => episode(source(s))).toList();
      CinemaMediaProbeResult sample(int width, int height, double speed, int ms) =>
          CinemaMediaProbeResult(ok: true, elapsedMs: ms, mbps: speed,
            width: width, height: height, bitrate: 500000, segmentBytes: 3000000,
            sampleBytes: 262144, sampledRange: (start: 0, end: 4),
            qualityEvidence: CinemaQualityEvidence.videoHeader);
      final results = {
        bank[0].key: sample(1920, 800, 80, 30),
        bank[1].key: sample(1800, 1080, 90, 20),
        bank[2].key: sample(1920, 1080, 6, 10),
        bank[3].key: sample(1920, 1080, 12, 300),
        bank[4].key: sample(1920, 1080, 20, 190),
      };
      expect(cinemaFastestFullHD(bank, results, supported: (r) => cinemaSustainableStartup(r)), bank.last);
      expect(cinemaFullHDComparisonWindow(results[bank.first.key]!), isNull);
      expect(cinemaFullHDComparisonWindow(results[bank[2].key]!), isNull);
      expect(cinemaSustainableStartup(results[bank[3].key]!, playbackRate: 2), isFalse);
      expect(cinemaFastestFullHD(bank.take(2), results, supported: (_) => true), isNull);
    });
    test('resume probes hand off only the requested HLS position (tv=$tv)', () async {
      NakuDevice.isTV = tv;
      final network = CinemaMediaNetwork(readAndroidNetwork: () async => 'wifi');
      final probe = _Probe(network);
      final target = CinemaRouteProbeBatch.plan([episode(source('two'))]).single;
      final transfer = CinemaProbeHandoff({target: CancelToken()}, positionSeconds: 74);
      addTearDown(transfer.cancel);
      addTearDown(() => probe.closeWhenIdle());
      expect(transfer.take(target, position: 0), isNull);
      final pending = transfer.take(target, position: 74);
      await CinemaRouteProbeBatch(probe).run([target], positionSeconds: 74,
        onResult: transfer.complete);
      expect(probe.calls.single, endsWith('@74'));
      expect((await pending)?.matchesFullHD, isTrue);
      expect(transfer.take(target, position: 74), isNull);
    });
  }

  test(
    'focused history samples only the resumed episode, bounds work and invalidates on network or identity change',
    () async {
      final sources = [
        'one',
        'two',
        'three',
        'four',
        'five',
      ].map((id) => source(id)).toList();
      final anchor = episode(sources[0], index: 1);
      final library = _Library();
      var wifi = 'a';
      final network = CinemaMediaNetwork(readAndroidNetwork: () async => wifi);
      final probe = _Probe(network);
      final focus = CinemaTVStartup(
        anchor: anchor,
        offset: 74,
        sources: sources,
        variants: [
          for (final s in sources.skip(1))
            episode(s).title.copyWith(routes: const []),
        ],
        repository: library,
        probe: probe,
        network: network,
      );
      addTearDown(focus.cancel);
      await focus.start();
      expect(probe.calls, hasLength(3));
      expect(probe.calls, everyElement(endsWith('/2.m3u8@74')));
      expect(library.requests, hasLength(3));
      final choices = focus.catalogue.matching(anchor);
      final ready = focus.measurements(choices, 74);
      expect(ready, hasLength(3));
      final winner = cinemaTVBestRegularCandidate(choices, ready);
      expect(ready[winner!.key]!.exactFullHD, isTrue);
      expect(focus.matches(anchor, 74, sources), isTrue);
      expect(focus.matches(episode(sources.first), 74, sources), isFalse);
      expect(focus.matches(anchor, 75, sources), isFalse);
      expect(focus.measurements(choices, 75), isEmpty);
      expect(
        focus.measurements([episode(source('one', header: 'b'), index: 1)], 74),
        isEmpty,
      );
      expect(focus.matches(anchor, 74, sources.reversed.toList()), isFalse);
      wifi = 'b';
      await network.refresh(force: true);
      expect(focus.matches(anchor, 74, sources), isFalse);
      expect(focus.measurements(choices, 74), isEmpty);
    },
  );
  test(
    'a cancelled focus cannot claim a player read or start a new one',
    () async {
      final s = source('one');
      final a = episode(s);
      final network = CinemaMediaNetwork(
        readAndroidNetwork: () async => 'wifi',
      );
      final probe = _Probe(network);
      final intent = CinemaTVStartup(
        anchor: a,
        offset: 74,
        sources: [s],
        variants: [],
        repository: _Library(),
        probe: probe,
        network: network,
      );
      final pending = intent.start();
      intent.cancel();
      await pending;
      await intent.start();
      expect(probe.calls, isEmpty);
      expect(intent.matches(a, 74, [s]), isFalse);
      expect(CinemaTVStartup.eligible(episode(s, category: '综艺')), isFalse);
      expect(
        CinemaTVStartup.eligible(
          episode(s, address: 'https://one.invalid/1.m3u8?exp=1000000000'),
        ),
        isFalse,
      );
    },
  );

  test(
    'a single source, mirrored URL, insufficient reserve and labels cannot terminate discovery',
    () {
      final first = episode(source('one'));
      final second = episode(source('two'));
      const stable = CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 200,
        mbps: 17,
        width: 1800,
        height: 1080,
        bitrate: 4000000,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
      bool done(
        CinemaPlaybackCandidate other, [
        CinemaMediaProbeResult result = stable,
      ]) => cinemaTVHasStableAlternatives(
        CinemaRouteProbeBatch.plan([first, other]),
        {first.key: stable, other.key: result},
        playbackRate: 1,
        supported: (_) => true,
      );
      expect(done(second), isTrue);
      expect(done(episode(first.source, index: 1)), isFalse);
      expect(done(episode(second.source, address: first.episode.url)), isFalse);
      expect(
        done(
          second,
          const CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 50,
            mbps: 88,
            width: 1920,
            height: 1080,
            qualityEvidence: CinemaQualityEvidence.manifest,
          ),
        ),
        isFalse,
      );
      expect(
        done(
          second,
          const CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 50,
            mbps: 1,
            width: 1920,
            height: 1080,
            bitrate: 4000000,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          ),
        ),
        isFalse,
      );
    },
  );

  test(
    'two exact seeks share one VOD manifest, each reads its own bytes and the player takes over once',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final transport = CinemaMediaTransport(dio: Dio());
      final probe = CinemaMediaProbe(
        transport: transport,
        tvStartup: true,
        quick: true,
        preferFullHD: true,
      );
      final url = Uri.parse('http://127.0.0.1:${server.port}/index.m3u8');
      final seen = <String>[];
      server.listen((r) async {
        seen.add(r.uri.path);
        if (r.uri.path == '/index.m3u8') {
          r.response.headers.set('cache-control', 'max-age=10');
          r.response.write(
            '#EXTM3U\n#EXTINF:10,\nfirst.ts\n#EXTINF:10,\nsecond.ts\n#EXT-X-ENDLIST\n',
          );
        } else {
          final body = Uint8List(210000)
            ..setAll(
              0,
              hevcTs(
                width: 1920,
                height: r.uri.path == '/first.ts' ? 800 : 1080,
              ),
            );
          r.response.contentLength = body.length;
          r.response.add(body);
        }
        await r.response.close();
      });
      try {
        final a = await probe.measureAt(url.toString(), {}, positionSeconds: 2);
        final b = await probe.measureAt(
          url.toString(),
          {},
          positionSeconds: 12,
        );
        expect(a.height, 800, reason: "$seen, #${a.reason}, #${b.reason}");
        expect(b.exactFullHD, isTrue);
        expect(b.covers(12), isTrue);
        final doc = await transport.document(url, {});
        expect(doc.text, contains('second.ts'));
        final media = await transport.playbackStream(
          url.resolve('second.ts'),
          {},
        );
        expect(await media.data!.stream.expand((v) => v).length, 210000);
        expect(seen, ['/index.m3u8', '/first.ts', '/second.ts']);
      } finally {
        transport.dio.close(force: true);
        await server.close(force: true);
      }
    },
  );
}
