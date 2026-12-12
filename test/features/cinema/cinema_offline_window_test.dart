import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_offline_window.dart';
import 'package:kazumi/features/cinema/cinema_show_calendar.dart';
import 'package:kazumi/features/cinema/cinema_variety_episode.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/pages/download/download_episode_sheet.dart';
import 'cinema_variety_episode_picker_test.dart' show guide, source;

void main() {
  final title = guide('a', [
    '第3期下',
    '第3期上',
    '第2期下',
    '第2期加更',
    '第2期上',
    '第1期下',
    '第1期加更',
    '第1期上',
  ], title: '风之旅');
  final list = title.routes.first.episodes;
  final queued = {list[2].url};
  final current = CinemaPlaybackCandidate(
    title: title,
    source: source(title),
    routeIndex: 0,
    episodeIndex: 4,
  );
  CinemaOfflineWindow? plan([CinemaShowSection? section]) =>
      cinemaOfflineWindow(
        title: title,
        source: source(title),
        routeIndex: 0,
        queuedUrls: queued,
        current: current,
        positionSeconds: 1800,
        section: section,
      );
  setUp(() {
    CinemaShowCalendar.register(title, {
      'rows': [
        for (final issue in [1, 2, 3])
          for (final half in ['上', '下'])
            {
              'issue': issue,
              'date': '2026-05-0$issue',
              'half': half,
              'edition': '正片',
              'seconds': 3600,
            },
      ],
    });
  });
  test(
    'remaining broadcast minutes exclude extras; already queued items count toward the trip',
    () {
      final window = plan()!;
      expect(window.indexes, [4, 1]);
      expect(window.minutes, 150);
      expect(window.already, 1);
      expect(plan(CinemaShowSection.extra)!.indexes, [6, 3]);
      expect(plan(CinemaShowSection.other), isNull);
    },
  );
  test(
    'a reversed series excludes trailers and starts at the resume episode',
    () {
      final series = guide('b', [
        '第4集',
        '第3集',
        '花絮',
        '第2集',
        '第1集',
      ]).copyWith(category: '国产剧');
      final window = cinemaOfflineWindow(
        title: series,
        source: source(series),
        routeIndex: 0,
        queuedUrls: {},
        current: CinemaPlaybackCandidate(
          title: series,
          source: source(series),
          routeIndex: 0,
          episodeIndex: 3,
        ),
      );
      expect(window!.indexes, [3, 1, 0]);
      expect(window.minutes, 135);
    },
  );
  testWidgets(
    'the shortcut prepares the correct selection without downloading automatically',
    (tester) async {
      tester.view.physicalSize = const Size(390, 620);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final submitted = <List<int>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeDownloadPicker(
              title: title.title,
              groups: [
                DownloadEpisodeGroup(
                  name: 'HLS',
                  labels: list.map((e) => e.name).toList(),
                  urls: list.map((e) => e.url).toList(),
                  queuedUrls: queued,
                  offlineWindow: plan(),
                ),
              ],
              onDownload: (_, items) async {
                submitted.add(items);
                return items.length;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('正片 · 准备约 2 小时'));
      await tester.pumpAndSettle();
      expect(submitted, isEmpty);
      expect(find.textContaining('约 150 分钟'), findsOneWidget);
      expect(find.text('下载 2 集'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
