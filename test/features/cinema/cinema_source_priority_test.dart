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
  test('measured disc ranks above regular HD but never above UHD', () {
    final regular = candidate(0);
    final uhd = candidate(1);
    const disc = CinemaPlaybackCandidate(
      source: other,
      routeIndex: 0,
      episodeIndex: 0,
      title: CinemaTitle(
        id: 'd',
        sourceId: 'other',
        title: '同片',
        category: '电影',
        routes: [
          CinemaRoute(
            name: '线路',
            episodes: [
              CinemaEpisode(
                name: '1080p BluRay',
                url: 'https://test.invalid/b',
              ),
            ],
          ),
        ],
      ),
    );
    CinemaMediaProbeResult track(int width, int height, {bool header = true}) =>
        CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 1,
          width: width,
          height: height,
          qualityEvidence: header
              ? CinemaQualityEvidence.videoHeader
              : CinemaQualityEvidence.manifest,
        );
    final results = {
      regular.key: track(1920, 1080),
      disc.key: track(1920, 800),
    };
    CinemaPlaybackCandidate? select() => cinemaRecommendedCandidate(
      [regular, disc, if (results.containsKey(uhd.key)) uhd],
      sourceOrder: [preferred.id, other.id],
      results: results,
    );
    expect(select(), disc);
    results[uhd.key] = track(3840, 2160);
    expect(select(), uhd);
    results.remove(uhd.key);
    results[disc.key] = track(1920, 1080, header: false);
    expect(select(), regular);
    results[disc.key] = track(1280, 720);
    expect(select(), regular);
    expect(cinemaMeasuredDisc(regular, track(1920, 1080)), isFalse);
  });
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
