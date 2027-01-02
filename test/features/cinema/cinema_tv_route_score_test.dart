import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_tv_route_score.dart';

CinemaPlaybackCandidate route(String id) => CinemaPlaybackCandidate(
  title: CinemaTitle(
    id: 'episode',
    sourceId: id,
    title: '节目',
    category: '电影',
    routes: [
      CinemaRoute(
        name: 'hls',
        episodes: [
          CinemaEpisode(name: '正片', url: 'https://$id.invalid/v.m3u8'),
        ],
      ),
    ],
  ),
  source: CinemaSource(
    id: id,
    name: id,
    kind: CinemaSourceKind.maccms,
    url: 'https://$id.invalid/api',
  ),
  routeIndex: 0,
  episodeIndex: 0,
);
CinemaMediaProbeResult measured({
  int ms = 190,
  int size = 2000000,
  double speed = 24,
  int revision = 3,
  String codec = 'H.264',
  int width = 1920,
  int height = 1080,
  int? advertised,
  double start = 0,
}) => CinemaMediaProbeResult(
  ok: true,
  elapsedMs: ms,
  mbps: speed,
  bitrate: advertised,
  width: width,
  height: height,
  qualityEvidence: CinemaQualityEvidence.videoHeader,
  sampleBytes: 262144,
  segmentBytes: size,
  codec: codec,
  sampledRange: (start: start, end: start + 4),
  segmentHost: 'hls.test',
  networkRevision: revision,
);
void main() {
  final a = route('a'), b = route('b');
  var now = DateTime.utc(2027);
  late CinemaTVRouteHistory history;
  setUp(() {
    history = CinemaTVRouteHistory(now: () => now);
  });
  String? choose(
    CinemaMediaProbeResult first,
    CinemaMediaProbeResult second, {
    double rate = 1,
  }) => history
      .choose(
        [a, b],
        {a.key: first, b.key: second},
        supported: (_) => true,
        playbackRate: rate,
      )
      ?.source
      .id;

  test(
    'actual segment density can outweigh a small lead, never a bitrate label alone',
    () {
      expect(choose(measured(), measured(ms: 300, size: 4000000)), 'b');
      expect(choose(measured(), measured(ms: 300, advertised: 8000000)), 'a');
      expect(
        choose(measured(), measured(ms: 300, codec: 'HEVC', size: 4000000)),
        'a',
      );
      expect(
        choose(measured(), measured(ms: 300, start: 100, size: 4000000)),
        'a',
      );
    },
  );
  test(
    'adequate supply under actual playback speed beats a high bitrate stalling source',
    () {
      expect(choose(measured(speed: 8, size: 4000000), measured(ms: 400)), 'b');
      expect(
        choose(measured(speed: 15, size: 4000000), measured(ms: 380), rate: 2),
        'b',
      );
      expect(choose(measured(width: 1440), measured(ms: 1500)), 'b');
      expect(choose(measured(height: 650), measured(height: 720)), isNull);
    },
  );
  test(
    'stalls outweigh HTTP speed but never carry across network changes or indefinitely',
    () {
      final fast = measured();
      final steady = measured(ms: 440);
      expect(choose(fast, steady), 'a');
      history.observe(
        a,
        fast,
        playedMs: 15000,
        stalls: 2,
        stalledMs: 1500,
        mediaBps: 4000000,
        networkMbps: 12,
      );
      expect(choose(fast, steady), 'b');
      expect(choose(measured(revision: 4), steady), 'a');
      now = now.add(const Duration(minutes: 46));
      expect(choose(fast, steady), 'a');
    },
  );
  test(
    'observed slow delivery and actual bitrate prevent a fast cached prefix winning',
    () {
      final prefix = measured(speed: 16);
      final steady = measured(ms: 360);
      history.observe(
        a,
        prefix,
        playedMs: 12000,
        stalls: 0,
        stalledMs: 0,
        mediaBps: 8000000,
        networkMbps: 3,
      );
      expect(choose(prefix, steady), 'b');
    },
  );
  test('disk cache and short visits do not penalise unmeasured network', () {
    final fast = measured();
    history.observe(
      a,
      fast,
      playedMs: 600,
      stalls: 0,
      stalledMs: 0,
      mediaBps: 4000000,
      networkMbps: .1,
    );
    history.observe(
      a,
      fast,
      playedMs: 23000,
      stalls: 0,
      stalledMs: 0,
      mediaBps: 4000000,
      networkMbps: 0,
    );
    expect(choose(fast, measured(ms: 280)), 'a');
  });
  test(
    'only extend comparisons during the original search or while evidence is thin',
    () {
      int grace(int routes, bool waiting) => cinemaTVRaceAllowance(
        prefixGrace: const Duration(milliseconds: 80),
        independentHD: routes,
        waitingForMini: waiting,
      ).inMilliseconds;
      expect(grace(1, true), greaterThan(grace(1, false)));
      expect(grace(1, false), greaterThan(grace(2, false)));
      expect(grace(3, false), 80);
    },
  );
}
