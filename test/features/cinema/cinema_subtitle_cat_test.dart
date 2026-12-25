import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_online_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_season_subtitle_controller.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_cat.dart';

class _Http extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('only exact year and work, same-site Chinese SRT for the selected cut', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final requested = <Uri>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requested.add(request.uri);
          const index =
              '<table>'
              '<tr><td><a href="subs/8/Other.Test.2026.html">Other</a></td></tr>'
              '<tr><td><a href="subs/8/Test.2025.html">Older remake</a></td></tr>'
              '<tr><td><a href="subs/8/Test.2026.trailer.html">Trailer</a></td></tr>'
              '<tr><td><a href="//bad.example/subs/8/Test.2026.html">Off-site</a></td></tr>'
              '<tr><td><a href="subs/8/Test.2026.WEB-DL.html">Good</a></td></tr>'
              '</table>';
          const detail =
              '<a href="/subs/8/Test.2026.WEB-DL-zh-TW.srt">TW</a>'
              '<a href="/subs/9/Other.Test.2026.WEB-DL-zh-CN.srt">wrong</a>'
              '<a href="//bad.example/subs/8/Test.2026.WEB-DL-zh-CN.srt">off site</a>'
              '<a href="/subs/9/Test.2026.WEB-DL-zh-CN.srt">CN</a>';
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              data: request.uri.path == '/index.php' ? index : detail,
            ),
          );
        },
      ),
    );
    final api = CinemaSubtitleCat(dio);
    for (final pair in [
      ('Test', ''),
      ('http://bad.example/secret', '2026'),
      ('/home/Test.mkv', '2026'),
    ]) {
      expect(
        await api.movies(title: pair.$1, year: pair.$2, releaseScore: (_) => 0),
        isEmpty,
      );
    }
    expect(requested, isEmpty);
    final rows = await api.movies(
      title: 'Test',
      year: '2026',
      releaseScore: (_) => 0,
    );
    expect(requested, hasLength(2));
    expect(requested.first.queryParameters, {'search': 'Test 2026'});
    expect(
      rows.single['url'],
      'https://www.subtitlecat.com/subs/9/Test.2026.WEB-DL-zh-CN.srt',
    );
    expect(rows.single['machineTranslated'], true);
    expect(rows.single['verified'], isNull);
  });
  test(
    'Chinese-only search verifies and reads full matching SRT without original title supplied',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final client = CinemaOnlineSubtitles();
        try {
          final result = await client.aggregate(
            '峡湾',
            'movie',
            imdbId: 'tt35410859',
            year: '2026',
            language: 'zh',
            mediaRelease: '2160p.WEB-DL.SDR',
          );
          final choices = chooseCinemaAutomaticSubtitles(
            result.rows,
            query: CinemaSubtitleQuery.parse('峡湾'),
            mediaRelease: '2160p.WEB-DL.SDR',
          );
          // ignore: avoid_print
          print(
            'Fjord zh-only: ${result.status}, ${choices.map((v) => [v["provider"], v["chineseCueCount"], v["lastCueMilliseconds"]]).toList()}',
          );
          expect(choices, isNotEmpty);
          final best = choices.first;
          expect(best['lang'], 'zh');
          expect(best['chineseCueCount'], greaterThan(100));
          final text = await client.download(
            best['url'] as String,
            archiveEntry: best['archiveEntry'] as String?,
          );
          expect(cinemaVerifiedChineseDialogue(text), isTrue);
        } finally {
          client.close();
        }
      }, _Http());
    },
    skip:
        !Platform.isMacOS ||
        !const bool.fromEnvironment('NAKU_MAC_SUBTITLE_LIVE'),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
