import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_tv_shelf.dart';

void main() {
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  void focused(WidgetTester tester, String key) {
    final box = tester.getRect(find.byKey(ValueKey(key)));
    final focus = FocusManager.instance.primaryFocus!.rect;
    expect(box.contains(focus.center), isTrue, reason: key);
    expect(focus.top, greaterThanOrEqualTo(0), reason: key);
    expect(focus.bottom, lessThanOrEqualTo(300), reason: key);
    expect(focus.left, greaterThanOrEqualTo(0), reason: key);
    expect(focus.right, lessThanOrEqualTo(800), reason: key);
  }

  Future<void> open(
    WidgetTester tester,
    int current,
    ValueChanged<int> select, {
    int count = 203,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 240),
                  CinemaTVEpisodeShelf(
                    episodes: List.generate(
                      count,
                      (i) => CinemaEpisode(
                        name: '第 ${i + 1} 集',
                        url: 'https://example.invalid/$i.mp4',
                      ),
                    ),
                    current: current,
                    select: select,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('TV episode arrows cross rows and pages without losing OK', (
    tester,
  ) async {
    int? selected;
    await open(tester, 198, (i) => selected = i);
    focused(tester, 'tv-episode-198');
    await press(tester, LogicalKeyboardKey.arrowRight);
    focused(tester, 'tv-episode-199');
    await press(tester, LogicalKeyboardKey.arrowRight);
    focused(tester, 'tv-episode-200');
    expect(find.byKey(const ValueKey('tv-episode-199')), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    focused(tester, 'tv-episode-199');
    await press(tester, LogicalKeyboardKey.arrowDown);
    focused(tester, 'tv-episode-202');
    await press(tester, LogicalKeyboardKey.arrowRight);
    focused(tester, 'tv-episode-202');
    await press(tester, LogicalKeyboardKey.select);
    expect(selected, 202);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV episode up goes to the active range and down opens a range', (
    tester,
  ) async {
    int? selected;
    await open(tester, 181, (i) => selected = i);
    focused(tester, 'tv-episode-181');
    await press(tester, LogicalKeyboardKey.arrowUp);
    focused(tester, 'tv-episode-range-9');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    focused(tester, 'tv-episode-range-8');
    await press(tester, LogicalKeyboardKey.arrowDown);
    focused(tester, 'tv-episode-160');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown);
    focused(tester, 'tv-episode-166');
    await press(tester, LogicalKeyboardKey.enter);
    expect(selected, 166);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV episode first and last boundaries stay put during repeat', (
    tester,
  ) async {
    int? selected;
    await open(tester, -1, (i) => selected = i, count: 6);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    focused(tester, 'tv-episode-0');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    focused(tester, 'tv-episode-5');
    await press(tester, LogicalKeyboardKey.enter);
    expect(selected, 5);
    expect(tester.takeException(), isNull);
  });
  testWidgets('TV synopsis scrolls by D-pad and lets Up return to actions', (
    tester,
  ) async {
    final title = CinemaTitle(
      id: 'long',
      sourceId: 'tv',
      title: '电影',
      description: '剧情内容' * 500,
      director: '导演',
      actors: '演员',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextButton(
                autofocus: true,
                onPressed: () {},
                child: const Text('开始观看'),
              ),
              CinemaTVSynopsis(title: title),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(scrollable.position.pixels, greaterThan(0));
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(scrollable.position.pixels, 0);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(
      tester
          .getRect(find.byType(TextButton))
          .contains(FocusManager.instance.primaryFocus!.rect.center),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV detail resume marker uses actual position and episode', (
    tester,
  ) async {
    const title = CinemaTitle(
      id: 'progress',
      sourceId: 'tv',
      title: '作品',
      routes: [
        CinemaRoute(
          name: '线路',
          episodes: [
            CinemaEpisode(name: '第一集', url: 'a'),
            CinemaEpisode(name: '第二集', url: 'b'),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 170,
            child: CinemaTVDetailProgress(
              history: CinemaHistory(
                title: title,
                routeIndex: 0,
                episodeIndex: 1,
                positionSeconds: 120,
                durationSeconds: 300,
                updatedAt: DateTime(2026),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('tv-detail-progress')),
          )
          .value,
      .4,
    );
    expect(find.text('第二集 · 已看 2 分钟'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
