import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_detail_comparison.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_player_page.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_series_episodes.dart';

const giant = CinemaSource(
  id: 'giant',
  name: '巨量',
  kind: CinemaSourceKind.maccms,
  url: 'https://giant.example',
);
const local = CinemaSource(
  id: 'local',
  name: '非凡',
  kind: CinemaSourceKind.maccms,
  url: 'https://local.example',
);

CinemaTitle fixture(
  CinemaSource source,
  int first,
  int last, {
  String? scopeId,
  String title = '死神 千年血战篇 相克谭',
}) => CinemaTitle(
  id: 'arc',
  sourceId: source.id,
  title: title,
  year: '2024',
  category: '日本动漫',
  doubanId: scopeId ?? '',
  routes: [
    CinemaRoute(
      name: 'hls',
      episodes: [
        for (var n = first; n <= last; n++)
          CinemaEpisode(
            name: '第$n集',
            url: 'https://${source.id}.example/$n.m3u8',
          ),
      ],
    ),
  ],
);

CinemaHistory history(CinemaTitle title, int index) => CinemaHistory(
  title: title,
  routeIndex: 0,
  episodeIndex: index,
  positionSeconds: 77,
  updatedAt: DateTime.utc(2026),
);
CinemaPlaybackCandidate candidate(
  CinemaTitle title,
  CinemaSource source,
  int index,
) => CinemaPlaybackCandidate(
  title: title,
  source: source,
  routeIndex: 0,
  episodeIndex: index,
);

class _Probe extends CinemaMediaProbe {
  _Probe() : super(transport: CinemaMediaTransport(dio: Dio()));
  final measured = <String>[];
  @override
  Future<CinemaMediaProbeResult> measure(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
  }) async {
    measured.add(url);
    return CinemaMediaProbeResult(
      ok: true,
      width: 1920,
      height: 1080,
      elapsedMs: 16,
      mbps: url.contains('giant') ? 35 : 15,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    );
  }
}

void main() {
  test(
    '40-entry provider list opens at absolute episode 27 and offers exactly 14',
    () async {
      final cumulative = fixture(giant, 1, 40);
      final independent = fixture(local, 1, 14, scopeId: '36189164');
      final probe = _Probe();
      final details = CinemaDetailComparison(
        title: cumulative,
        source: giant,
        variants: [independent],
        sources: [giant, local],
        repository: CinemaRepository(),
        probe: probe,
        preferFullHD: true,
      );
      addTearDown(details.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      final initial = await details.load(cumulative);
      expect(
        initial.routes.single.episodes.first.url,
        'https://giant.example/27.m3u8',
      );
      final choices = details.episodeChoices();
      expect(choices, hasLength(14));
      expect(choices.map((e) => e.episode.name), [
        for (var n = 27; n <= 40; n++) '第$n集',
      ]);
      await details.start();
      expect(
        probe.measured,
        unorderedEquals([
          'https://giant.example/27.m3u8',
          'https://local.example/1.m3u8',
        ]),
      );
      expect(
        details.measuredRecommendation?.episode.url,
        'https://giant.example/27.m3u8',
      );
      final current = candidate(initial, giant, 0);
      final alternates = details.catalogue.matching(current);
      expect(alternates.map((e) => e.episode.url), [
        'https://giant.example/27.m3u8',
        'https://local.example/1.m3u8',
      ]);
      expect(
        cinemaMatchPlaybackEpisode(
          current: candidate(independent, local, 13),
          target: initial,
          routeIndex: 0,
        ),
        13,
      );
      expect(
        cinemaEpisodeLookupLabel(current.episode, title: initial),
        '第3季 第1集',
      );
    },
  );

  test(
    'legacy cumulative history rebinds by URL after filtering and keeps progress',
    () {
      final before = fixture(giant, 1, 40);
      final after = cinemaScopedPlaybackTitle(before);
      expect(cinemaResumeSelection(after, history(before, 29)), (
        routeIndex: 0,
        episodeIndex: 3,
      ));
      expect(cinemaResumePosition(after, history(before, 29), 0, 3), 77);
      expect(cinemaResumeSelection(after, history(before, 25)), isNull);
      final rotatedLocal = fixture(giant, 1, 14);
      expect(cinemaResumeSelection(rotatedLocal, history(before, 26)), (
        routeIndex: 0,
        episodeIndex: 0,
      ));
      expect(cinemaResumeSelection(rotatedLocal, history(before, 0)), isNull);
      final roundTrip = CinemaTitle.fromJson(after.toJson());
      expect(roundTrip.routes.single.episodes.first.seasonEpisode, 1);
      expect(roundTrip.routes.single.episodes.first.name, '第27集');
      expect(
        identical(cinemaScopedPlaybackTitle(roundTrip), roundTrip),
        isTrue,
      );
    },
  );

  test(
    'explicit seasonal routes exclude other seasons but keep original packs intact',
    () {
      const route = CinemaRoute(
        name: 'mixed',
        episodes: [
          CinemaEpisode(name: 'S01E01', url: 'https://x.example/s1'),
          CinemaEpisode(name: 'S02E01', url: 'https://x.example/s2'),
          CinemaEpisode(name: 'S03E01', url: 'https://x.example/s3'),
        ],
      );
      const whole = CinemaTitle(
        id: 'ids',
        sourceId: 'test',
        title: '测试剧',
        category: '欧美剧',
        routes: [route],
      );
      const second = CinemaTitle(
        id: 'ids',
        sourceId: 'test',
        title: '测试剧：新篇',
        aliases: '测试剧 第2季',
        category: '欧美剧',
        routes: [route],
      );
      const film = CinemaTitle(
        id: 'film',
        sourceId: 'test',
        title: '测试剧 第2季',
        category: '电影',
        routes: [route],
      );
      expect(cinemaScopedPlaybackTitle(whole), same(whole));
      expect(cinemaScopedPlaybackTitle(film), same(film));
      expect(
        cinemaScopedPlaybackTitle(second).routes.single.episodes.single.name,
        'S02E01',
      );
    },
  );

  test(
    'an isolated bonus beyond normal length does not rebase valid episodes',
    () {
      final regular = fixture(local, 1, 14, scopeId: '36189164');
      final bonus = fixture(local, 40, 40).routes.single.episodes.single;
      final mixed = regular.copyWith(
        routes: [
          CinemaRoute(
            name: 'hls',
            episodes: [...regular.routes.single.episodes, bonus],
          ),
        ],
      );
      final scoped = cinemaScopedPlaybackTitle(mixed);
      expect(scoped.routes.single.episodes.map((e) => e.name), [
        for (var n = 1; n <= 14; n++) '第$n集',
      ]);
    },
  );
}
