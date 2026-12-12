import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_show_calendar.dart';
import 'package:kazumi/features/cinema/cinema_show_picker.dart';
import 'package:kazumi/features/cinema/cinema_source_priority.dart';
import 'package:kazumi/features/cinema/cinema_variety_episode.dart';
import 'cinema_variety_episode_picker_test.dart' show guide, source;

void main() {
  testWidgets(
    'equivalent dates keep every regular route and isolate an identically named shorter edit',
    (tester) async {
      CinemaTitle feed(String id, List<String> episodes) =>
          guide(id, episodes, title: '科学之旅 第三季');
      final n = feed('numbered', ['第9期上', '第9期下', '第9期上', '第9期下']);
      final d = feed('dated', [
        '第20261210期上',
        '20261210下',
        '20261211上',
        '20261211下',
      ]);
      final b = feed('labelled', ['第九期上', '第九期下', '第九期加更']);
      final feeds = [n, d, b], picker = CinemaShowGuide();
      final calendarRows = [
        for (final (date, edition, times) in [
          ('2026-12-10', '正片', [4579, 4967]),
          ('2026-12-11', '沉浸', [3692, 3818]),
        ])
          for (final (i, sec) in times.indexed)
            {
              'issue': 9,
              'date': date,
              'half': ['上', '下'][i],
              'edition': edition,
              'seconds': sec,
            },
      ];
      CinemaShowCalendar.register(n, {
        'partial': false,
        'rows': calendarRows,
        'latest': calendarRows[1],
      });
      final catalogue = CinemaPlaybackCatalogue(
        title: n,
        source: source(n),
        variants: feeds,
        sources: feeds.map(source),
        repository: CinemaRepository(),
      );
      List<CinemaShowChoice> regular() => picker
          .build(feeds, source)
          .where((r) => r.info.section == CinemaShowSection.main)
          .toList();
      expect(regular().map((r) => r.label), ['第9期上', '第9期下']);
      expect(
        catalogue.matching(regular().first.candidate).map((r) => r.source.id),
        isNot(contains(n.sourceId)),
      );
      for (final (i, sec) in [4579, 4967, 3692, 3818].indexed) {
        CinemaShowCalendar.of(
          n,
        )!.recordDuration(n.routes.first.episodes[i].url, sec.toDouble());
      }
      final rows = regular();
      for (final (i, row) in rows.indexed) {
        expect(
          catalogue.matching(row.candidate).map((r) => r.episode.url),
          unorderedEquals(feeds.map((t) => t.routes.single.episodes[i].url)),
        );
      }
      final options = catalogue.matching(rows.first.candidate);
      CinemaMediaProbeResult timing(int height, int ms) =>
          CinemaMediaProbeResult(
            ok: true,
            width: height == 1080 ? 1920 : 1280,
            height: height,
            elapsedMs: ms,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
      final timings = {
        options[0].key: timing(720, 4),
        options[1].key: timing(1080, 320),
        options[2].key: timing(1080, 77),
      };
      expect(
        cinemaFastestFullHD(options, timings, supported: (_) => true)?.key,
        options[2].key,
      );
      CinemaShowPlaylist? selection;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaShowPicker(
              choices: picker.build(feeds, source),
              select: (v) => selection = v,
            ),
          ),
        ),
      );
      await tester.tap(find.text('第9期上'));
      await tester.pump();
      expect(selection!.step(1)!.current.showEpisode.part, '下');
      expect(selection!.step(1)!.step(1), isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, '加更'));
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsWidgets);
    },
  );

  test(
    'two separate whole issues on the same day keep ordinal URLs and isolate a full-day file',
    () {
      final n = guide('two-issues', ['第1期', '第2期'], title: '山河同游');
      final d = guide('dated-issues', [
        '20261022-01',
        '20261022-02',
        '20261022',
      ], title: n.title);
      final raw = [
        for (final i in [1, 2])
          {
            'issue': i,
            'date': '2026-10-22',
            'half': '',
            'edition': '正片',
            'seconds': 4500 + i * 100,
          },
      ];
      CinemaShowCalendar.register(n, {'rows': raw, 'latest': raw.last});
      final feeds = [n, d], rows = CinemaShowGuide().build(feeds, source);
      final main = rows
          .where((r) => r.info.section == CinemaShowSection.main)
          .toList();
      expect(main.map((r) => r.label), ['第1期', '第2期']);
      final bank = CinemaPlaybackCatalogue(
        title: n,
        source: source(n),
        variants: feeds,
        sources: feeds.map(source),
        repository: CinemaRepository(),
      );
      for (final (i, r) in main.indexed) {
        expect(
          bank.matching(r.candidate).map((c) => c.episode.url),
          unorderedEquals(feeds.map((t) => t.routes.single.episodes[i].url)),
        );
      }
      expect(
        rows
            .singleWhere((r) => r.info.section == CinemaShowSection.other)
            .candidate
            .episodeIndex,
        2,
      );
    },
  );
  test(
    'two providers can be ahead of the official schedule and one erroneous listing stays separate',
    () {
      final a = guide('next-a', ['第8期下', '第9期上', '第10期上'], title: '跨月舞台');
      final b = guide('next-b', ['第九期上', '第9期加更'], title: '跨月舞台');
      final last = {
        'issue': 8,
        'half': '下',
        'date': '2026-11-28',
        'edition': '正片',
        'seconds': 4000,
      };
      CinemaShowCalendar.register(a, {
        'rows': [last],
        'latest': last,
        'partial': false,
      });
      final rows = CinemaShowGuide().build([a, b], source);
      expect(
        rows
            .where((r) => r.info.section == CinemaShowSection.main)
            .map((r) => r.label),
        ['第8期下', '第9期上'],
      );
      expect(
        rows.any(
          (r) =>
              r.info.section == CinemaShowSection.other &&
              r.info.text == '第10期上',
        ),
        isTrue,
      );
    },
  );
  test(
    'conflicting date-only edits in mixed collections remain outside the main playlist',
    () {
      final a = guide('season', [
        '20261024第3期上',
        '20261025第3期下',
        '20261026第3期加更',
      ], title: '海港周末');
      final b = guide('other-dates', [
        '20261024上',
        '20261024下',
        '20261025下',
        '20261026',
        '第5集',
        '20261024直播回放',
      ], title: '海港周末');
      final rows = CinemaShowGuide().build([a, b], source);
      expect(
        rows
            .where((r) => r.info.section == CinemaShowSection.main)
            .map((r) => r.label),
        ['第3期上', '第3期下'],
      );
      expect(
        rows.any(
          (r) =>
              r.info.section == CinemaShowSection.special &&
              r.info.text.contains('回放'),
        ),
        isTrue,
      );
    },
  );
}
