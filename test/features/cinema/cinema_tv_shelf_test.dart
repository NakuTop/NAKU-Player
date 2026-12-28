import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_tv_shelf.dart';

void main() {
  for (final width in [550.0, 936.0]) {
    testWidgets(
      'TV shelf enters the saved group and plays the exact episode at $width',
      (tester) async {
        int? chosen;
        final episodes = List.generate(
          123,
          (index) => CinemaEpisode(
            name: '第 ${index + 1} 集',
            url: 'https://example.invalid/$index.mp4',
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: width,
                  child: CinemaTVEpisodeShelf(
                    episodes: episodes,
                    current: 105,
                    select: (index) => chosen = index,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('第 106 集'), findsOneWidget);
        expect(find.text('第 1 集'), findsNothing);
        expect(find.text('第 121 集'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(chosen, 105);
        final lastGroup = find.byKey(const ValueKey('tv-episode-range-6'));
        await tester.ensureVisible(lastGroup);
        await tester.tap(lastGroup);
        await tester.pumpAndSettle();
        expect(find.text('第 106 集'), findsNothing);
        expect(find.text('第 123 集'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(chosen, 121);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'TV resume shows the correct episode and determinate progress even with a long name',
    (tester) async {
      const title = CinemaTitle(
        id: 'fixture',
        sourceId: 'fixture',
        title: '电视剧',
        routes: [
          CinemaRoute(
            name: '剧集',
            episodes: [
              CinemaEpisode(name: '第 1 集', url: 'a'),
              CinemaEpisode(name: '第 2 集', url: 'b'),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 340,
              height: 150,
              child: CinemaTVResumeTile(
                history: CinemaHistory(
                  title: title,
                  routeIndex: 0,
                  episodeIndex: 1,
                  positionSeconds: 150,
                  durationSeconds: 600,
                  updatedAt: DateTime(2026),
                ),
                poster: const ColoredBox(color: Colors.black),
                title: '很长的名称' * 10,
              ),
            ),
          ),
        ),
      );
      expect(find.text('第 2 集 · 剩余 8 分钟'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .25,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
