import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_route_probe.dart';
import 'package:kazumi/features/cinema/cinema_source_priority.dart';

const preferred = CinemaSource(
  id: 'maccms-juliang',
  name: '巨量资源',
  kind: CinemaSourceKind.maccms,
  url: 'https://api.juliang.live/api/provide/vod/',
);
const other = CinemaSource(
  id: 'other',
  name: 'Other',
  kind: CinemaSourceKind.maccms,
  url: 'https://other.invalid/api',
);
CinemaPlaybackCandidate candidate(int route, {bool juliang = true}) {
  final source = juliang ? preferred : other;
  return CinemaPlaybackCandidate(
    source: source,
    title: CinemaTitle(
      id: '1',
      sourceId: source.id,
      title: '同片',
      year: '2025',
      category: '电影',
      routes: const [
        CinemaRoute(
          name: 'jlm3u8',
          episodes: [
            CinemaEpisode(name: '正片', url: 'https://media.invalid/a.m3u8'),
          ],
        ),
        CinemaRoute(
          name: 'jlplayer',
          episodes: [
            CinemaEpisode(name: '正片', url: 'https://media.invalid/page'),
          ],
        ),
        CinemaRoute(
          name: 'other',
          episodes: [
            CinemaEpisode(name: '正片', url: 'https://media.invalid/other.mp4'),
          ],
        ),
      ],
    ),
    routeIndex: route,
    episodeIndex: 0,
  );
}

CinemaMediaProbeResult result(double speed, {bool ok = true}) =>
    CinemaMediaProbeResult(ok: ok, elapsedMs: 20, firstByteMs: 10, mbps: speed);

void main() {
  test(
    'near-simultaneous Full HD only compares matching media, never CDN speed or hints',
    () {
      final first = candidate(0),
          richer = candidate(2),
          late = candidate(0, juliang: false);
      CinemaMediaProbeResult sample(
        int ms,
        int bytes, {
        double start = 30,
        String codec = 'H.264',
        double speed = 24,
        int? declared,
      }) => CinemaMediaProbeResult(
        ok: true,
        elapsedMs: ms,
        mbps: speed,
        width: 1920,
        height: 1080,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
        codec: codec,
        sampleBytes: 262144,
        segmentBytes: bytes,
        bitrate: declared,
        sampledRange: (start: start, end: start + 4),
      );
      CinemaPlaybackCandidate? pick(CinemaMediaProbeResult second) =>
          cinemaFastestFullHD(
            [late, richer, first],
            {
              first.key: sample(150, 1500000),
              richer.key: second,
              late.key: sample(250, 4500000),
            },
            supported: (_) => true,
          );
      expect(pick(sample(210, 3000000)), richer);
      expect(pick(sample(210, 3000000, codec: 'HEVC')), first);
      expect(pick(sample(210, 3000000, start: 70)), first);
      expect(pick(sample(210, 3000000, speed: 8.1)), first);
      expect(pick(sample(210, 1800000, speed: 80)), first);
      expect(pick(sample(210, 0, declared: 9000000)), first);
      expect(pick(sample(231, 3000000)), first);
    },
  );

  test(
    'Android respects playback rate, measured raster and speed in that order',
    () {
      final hd = candidate(0),
          alternate = candidate(2),
          low = candidate(2, juliang: false);
      CinemaMediaProbeResult sample(int height, double mbps, int elapsed) =>
          CinemaMediaProbeResult(
            ok: true,
            width: height == 720 ? 1280 : 1920,
            height: height,
            bitrate: height == 720 ? 2000000 : 6000000,
            mbps: mbps,
            elapsedMs: elapsed,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
      final results = {
        low.key: sample(720, 50, 20),
        hd.key: sample(1080, 10, 80),
        alternate.key: sample(1080, 20, 125),
      };
      CinemaPlaybackCandidate? best(double rate) => cinemaAndroidRegularWinner(
        [low, hd, alternate],
        results,
        playbackRate: rate,
        supported: (_) => true,
      );
      expect(best(1), hd);
      expect(best(2), alternate);
      results[alternate.key] = sample(1080, 1, 10);
      expect(best(2), low);
      results[alternate.key] = sample(800, 55, 20);
      expect(best(1), hd);
    },
  );

  test(
    'Android startup rejects stale throughput and backward clock changes',
    () {
      final now = DateTime.utc(2027, 1, 1);
      final sample = CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 50,
        sampledAt: now,
      );
      expect(
        sample.freshForStartup(now.add(const Duration(seconds: 11))),
        isTrue,
      );
      expect(
        sample.freshForStartup(now.add(const Duration(seconds: 12))),
        isFalse,
      );
      expect(
        sample.freshForStartup(now.subtract(const Duration(seconds: 1))),
        isFalse,
      );
    },
  );

  test('standby diversity uses measured media hosts and preserves mirrors', () {
    final active = candidate(0),
        alias = candidate(2),
        independent = candidate(2, juliang: false);
    CinemaMediaProbeResult measured(String domain) =>
        CinemaMediaProbeResult(ok: true, elapsedMs: 200, segmentHost: domain);
    final samples = {
      active.key: measured('shared.example'),
      alias.key: measured('shared.example'),
      independent.key: measured('other.example'),
    };
    expect(
      CinemaRouteProbeBatch.independentFirst(
        [alias, independent],
        samples,
        avoid: active,
      ),
      [independent, alias],
    );
  });
  test('race excludes scheduling delay and accounts for playback rate', () {
    final late = candidate(0), fast = candidate(2);
    CinemaMediaProbeResult hd(int ms, int queue, double mbps, int bytes) =>
        CinemaMediaProbeResult(
          ok: true,
          elapsedMs: ms,
          mediaQueueMs: queue,
          mbps: mbps,
          bitrate: 5000000,
          sampleBytes: bytes,
          width: 1920,
          height: 1080,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
    final thin = hd(200, 0, 7, 65536), solid = hd(570, 420, 16, 262144);
    final samples = {late.key: thin, fast.key: solid};
    expect(
      cinemaFastestFullHD([late, fast], samples, supported: (_) => true),
      fast,
    );
    expect(cinemaFullHDComparisonWindow(solid), Duration.zero);
    expect(
      cinemaFullHDComparisonWindow(thin),
      const Duration(milliseconds: 60),
    );
    expect(cinemaFullHDComparisonWindow(thin, playbackRate: 2), isNull);
  });
  test('sustained speed outranks a fast but starving 1080p sample', () {
    final starved = candidate(0), stable = candidate(2);
    CinemaMediaProbeResult hd(int elapsed, double mbps) =>
        CinemaMediaProbeResult(
          ok: true,
          elapsedMs: elapsed,
          mbps: mbps,
          bitrate: 5000000,
          width: 1920,
          height: 1080,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
    final samples = {starved.key: hd(120, 2), stable.key: hd(280, 16)};
    expect(
      cinemaFastestFullHD([starved, stable], samples, supported: (_) => true),
      stable,
    );
  });
  test(
    'regular direct video wins over proxy video and prefers full HD within direct',
    () {
      final proxy = candidate(0);
      final direct = candidate(2, juliang: false);
      final directHD = candidate(2);
      CinemaMediaProbeResult measured(
        int height,
        bool viaProxy,
        double speed,
      ) => CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 20,
        mbps: speed,
        width: height == 1080 ? 1920 : 1280,
        height: height,
        viaProxy: viaProxy,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
      final results = {
        proxy.key: measured(1080, true, 50),
        direct.key: measured(720, false, 10),
        directHD.key: measured(1080, false, 6),
      };
      expect(
        cinemaBestRegularCandidate([proxy, direct], results: results),
        direct,
      );
      expect(
        cinemaBestRegularCandidate([direct, proxy, directHD], results: results),
        directHD,
      );
      expect(
        cinemaBestConfirmedCandidate(
          [proxy, direct],
          results: results,
          preferSpeed: true,
        ),
        direct,
      );
    },
  );

  test('user order beats provider names and later-source speed', () {
    final a = CinemaRouteMeasurement(candidate(0), result(900));
    final b = CinemaRouteMeasurement(candidate(2, juliang: false), result(2));
    expect(
      cinemaBestSourcePriorityRoute(
        [a, b],
        sourceOrder: [other.id, preferred.id],
      )!.candidate,
      b.candidate,
    );
    expect(
      cinemaBestSourcePriorityRoute(
        [b, a],
        sourceOrder: [preferred.id, other.id],
      )!.candidate,
      a.candidate,
    );
  });
  test('actual resolution wins over speed within one source', () {
    final hd = CinemaRouteMeasurement(
      candidate(0),
      const CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 10,
        mbps: 900,
        width: 1920,
        height: 1080,
      ),
    );
    final uhd = CinemaRouteMeasurement(
      candidate(1),
      const CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 50,
        mbps: 15,
        width: 3840,
        height: 2160,
      ),
    );
    expect(
      cinemaBestSourcePriorityRoute(
        [hd, uhd],
        sourceOrder: [preferred.id],
      )!.candidate.routeIndex,
      1,
    );
  });
  test('equal quality uses speed without changing source priority', () {
    final a = CinemaRouteMeasurement(candidate(0), result(8));
    final b = CinemaRouteMeasurement(candidate(1), result(30));
    expect(
      cinemaBestSourcePriorityRoute(
        [a, b],
        sourceOrder: [preferred.id],
      )!.candidate.routeIndex,
      1,
    );
  });
  test(
    'unavailable or decoder-incompatible source permits ordered fallback',
    () {
      final a = CinemaRouteMeasurement(candidate(0), result(0, ok: false));
      final b = CinemaRouteMeasurement(candidate(2, juliang: false), result(2));
      expect(
        cinemaBestSourcePriorityRoute(
          [a, b],
          sourceOrder: [preferred.id, other.id],
        )!.candidate.source.id,
        other.id,
      );
      expect(
        cinemaBestSourcePriorityRoute(
          [CinemaRouteMeasurement(candidate(0), result(5)), b],
          sourceOrder: [preferred.id, other.id],
          supported: (r) => r.mbps != 5,
        )!.candidate.source.id,
        other.id,
      );
    },
  );
  test(
    'unmeasured earlier source keeps its placement while comparison is pending',
    () {
      final a = candidate(0), b = candidate(2, juliang: false);
      expect(
        cinemaRecommendedCandidate(
          [b, a],
          sourceOrder: [preferred.id, other.id],
          results: {b.key: result(999)},
        ),
        a,
      );
    },
  );
}
