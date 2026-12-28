import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_online_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_season_subtitle_controller.dart';

class _ProductionHttp extends HttpOverrides {}

void main() {
  test(
    'macOS subtitle catalog checks actual Chinese movie dialogue',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        await Future.wait([
          for (final (title, id, names) in [
            ('以他人之名', 'tt38973703', ['En nombre de otro', 'Proxies']),
            ('峡湾', 'tt35410859', ['Fjord']),
          ])
            () async {
              final client = CinemaOnlineSubtitles()..useOriginalTitles(names);
              try {
                final result = await client.aggregate(
                  title,
                  'movie',
                  imdbId: id,
                  year: '2026',
                );
                final available =
                    chooseCinemaAutomaticSubtitles(
                      result.rows,
                      query: CinemaSubtitleQuery.parse(title),
                      workNames: names,
                    ).where(
                      (row) =>
                          row['lang'] == 'zh' &&
                          (row['chineseCueCount'] as int) > 100,
                    );
                // No dialogue or download links in telemetry.
                // ignore: avoid_print
                print(
                  '$title: ${result.status} (中文网页 ${result.chineseWeb.length}, 中文对白 ${available.map((r) => r["chineseCueCount"]).toList()})',
                );
                if (title == '以他人之名') {
                  expect(available, isNotEmpty);
                } else {
                  expect(
                    available.isNotEmpty || result.chineseWeb.isNotEmpty,
                    isTrue,
                  );
                }
              } finally {
                client.close();
              }
            }(),
        ]);
      }, _ProductionHttp());
    },
    skip:
        !Platform.isMacOS ||
        !const bool.fromEnvironment('NAKU_MAC_SUBTITLE_LIVE'),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
