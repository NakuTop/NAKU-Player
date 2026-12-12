import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_cut.dart';
import 'package:kazumi/features/cinema/cinema_player_page.dart';

const scope =
    'hls-v1:34af03345cec815ce0613197fda5bd5656543128730cec929113e34ba9f9d2fa';
String manifest(int ad, {String name = 'a.ts'}) =>
    '#EXTM3U\n${ad == 0 ? '' : '#EXT-X-CUE-OUT:$ad\n#EXTINF:$ad,\nintro.ts\n#EXT-X-CUE-IN\n'}#EXTINF:60,\n$name\n#EXTINF:40,\nb.ts\n#EXT-X-ENDLIST';

void main() {
  test(
    'content clock is portable across web and native; only identical ordered content may map',
    () {
      final base = Uri.parse('https://media.example/content/index.m3u8');
      final cut = CinemaPlaybackCut.fromManifest(manifest(8), base)!;
      final anchor = cut.anchorAt(const Duration(seconds: 53))!;
      expect(anchor.toJson(), {
        'scope': scope,
        'positionMs': 45000,
        'durationMs': 100000,
      });
      final web = CinemaContentAnchor.parse({
        'scope': scope,
        'positionMs': 45000,
        'durationMs': 100000,
      });
      for (final ad in [0, 8, 20]) {
        expect(
          CinemaPlaybackCut.fromManifest(manifest(ad), base)!.restore(web),
          Duration(seconds: 45 + ad),
        );
        expect(
          CinemaPlaybackCut.fromManifest(
            manifest(ad, name: 'other.ts'),
            base,
          )!.restore(web),
          isNull,
        );
      }
      expect(
        CinemaContentAnchor.parse({
          'scope': scope,
          'positionMs': 100001,
          'durationMs': 100000,
        }),
        isNull,
      );
      expect(
        CinemaPlaybackCut.fromManifest(
          manifest(8).replaceFirst('#EXT-X-CUE-IN', '#EXT-X-UNRECOGNIZED'),
          base,
        ),
        isNull,
      );
    },
  );
  test(
    'equal names with an identical refreshed file coalesce; different cuts remain ambiguous',
    () {
      CinemaTitle title(List<String> urls) => CinemaTitle(
        id: 'one',
        sourceId: 'source',
        title: '测试剧第一季',
        category: '电视剧',
        year: '2022',
        routes: [
          CinemaRoute(
            name: 'A',
            episodes: [
              for (final url in urls)
                CinemaEpisode(name: '第3集', url: 'https://example.invalid/$url'),
            ],
          ),
        ],
      );
      final previous = title(['old']);
      final history = CinemaHistory(
        title: previous,
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: 3,
        updatedAt: DateTime.utc(2026),
      );
      expect(cinemaResumeSelection(title(['new', 'new']), history), (
        routeIndex: 0,
        episodeIndex: 0,
      ));
      expect(cinemaResumeSelection(title(['new', 'other']), history), isNull);
    },
  );
}
