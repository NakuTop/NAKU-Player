import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';

void main() {
  testWidgets('paused Mini reserve changes without extending the local seek bar',
      (tester) async {
    final updates = StreamController<int>();
    final preview = CinemaTVSeekPreview(), focus = FocusNode();
    addTearDown(updates.close);
    addTearDown(preview.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 690,
          child: CinemaTVTimeline(
            position: const Duration(seconds: 60),
            duration: const Duration(hours: 2),
            buffered: const Duration(seconds: 72),
            miniAhead: updates.stream,
            preview: preview,
            focusNode: focus,
            onCommit: (_) {},
            onActivity: () {},
            compact: true,
          ),
        ),
      ),
    ));
    for (final n in [32, 1024, 0]) {
      updates.add(n);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Mini 预读'), n > 0 ? findsOneWidget : findsNothing);
      if (n > 0) expect(find.text('Mini 预读 $n MiB'), findsOneWidget);
      expect(find.text('已缓冲至 1:12'), findsOneWidget);
      expect(find.text('总时长 2:00:00'), findsOneWidget);
      final rail = tester.widget<FractionallySizedBox>(find.byKey(const ValueKey('tv-buffered')));
      expect(rail.widthFactor, closeTo(.01, .00001));
    }
    updates.add(60);
    await tester.pumpAndSettle();
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(find.textContaining('Mini 预读'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(updates.hasListener, isFalse);
  });

  testWidgets(
    'unknown, estimated, and exact lengths update independently while paused',
    (tester) async {
      final preview = CinemaTVSeekPreview(), focus = FocusNode();
      addTearDown(preview.dispose);
      addTearDown(focus.dispose);
      Future<void> draw(
        int duration,
        int buffered, {
        bool estimate = false,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 390,
                child: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.6),
                  ),
                  child: CinemaTVTimeline(
                    compact: true,
                    position: const Duration(seconds: 15),
                    duration: Duration(seconds: duration),
                    buffered: Duration(seconds: buffered),
                    estimated: estimate,
                    seekLimit: Duration(seconds: duration == 0 ? 60 : duration),
                    preview: preview,
                    focusNode: focus,
                    onCommit: (_) {},
                    onActivity: () {},
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await draw(0, 43);
      expect(find.text('总时长 --:--'), findsOneWidget);
      expect(find.text('已缓冲至 0:43'), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-buffered')), findsNothing);
      await draw(6120, 50, estimate: true);
      expect(find.text('总时长 约 1:42:00'), findsOneWidget);
      expect(find.text('已缓冲至 0:50'), findsOneWidget);
      await draw(6118, 6200);
      expect(find.text('总时长 1:41:58'), findsOneWidget);
      expect(find.text('已缓冲至 1:41:58'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'timeline keeps elapsed, downloaded endpoint and whole film distinct',
    (tester) async {
      final preview = CinemaTVSeekPreview();
      final focus = FocusNode();
      addTearDown(preview.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaTVTimeline(
              position: const Duration(seconds: 258),
              duration: const Duration(minutes: 102),
              buffered: const Duration(seconds: 286),
              preview: preview,
              focusNode: focus,
              onActivity: () {},
              onCommit: (_) {},
              compact: true,
            ),
          ),
        ),
      );
      expect(find.text('4:18'), findsOneWidget);
      expect(find.text('总时长 1:42:00'), findsOneWidget);
      expect(find.text('已缓冲至 4:46'), findsOneWidget);
      double? width(String id) => tester
          .widget<FractionallySizedBox>(find.byKey(ValueKey(id)))
          .widthFactor;
      expect(width('tv-played'), closeTo(258 / 6120, .00001));
      expect(width('tv-buffered'), closeTo(286 / 6120, .00001));
      preview.preview(
        const Duration(seconds: 258),
        const Duration(minutes: 102),
        30,
      );
      await tester.pump();
      expect(find.text('跳至 4:48'), findsOneWidget);
      expect(find.text('总时长 1:42:00'), findsOneWidget);
      expect(find.text('已缓冲至 4:46'), findsOneWidget);
    },
  );
  testWidgets(
    'preview leaves played and buffered progress intact while duration settles',
    (tester) async {
      final preview = CinemaTVSeekPreview(), focus = FocusNode();
      addTearDown(preview.dispose);
      addTearDown(focus.dispose);
      final commits = <Duration>[];
      Future<void> draw(int seconds) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 584,
                child: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.8),
                  ),
                  child: CinemaTVTimeline(
                    position: const Duration(seconds: 80),
                    duration: Duration(seconds: seconds),
                    buffered: const Duration(seconds: 90),
                    estimated: seconds == 200,
                    step: 15,
                    preview: preview,
                    focusNode: focus,
                    onActivity: () {},
                    onCommit: commits.add,
                    compact: true,
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await draw(200);
      focus.requestFocus();
      await tester.pump();
      final bar = find.byType(CinemaTVTimeline);
      final before = tester.getSize(bar);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(tester.getSize(bar), before);
      expect(find.text('跳至 2:20'), findsOneWidget);
      expect(find.text('已缓冲至 1:30'), findsOneWidget);
      expect(find.text('总时长 约 3:20'), findsOneWidget);
      final played = tester.widget<FractionallySizedBox>(
        find.byKey(const ValueKey('tv-played')),
      );
      expect(played.widthFactor, .4);
      expect(commits, isEmpty);
      await draw(110);
      expect(find.text('跳至 1:50'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('跳至 1:35'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(commits, [const Duration(seconds: 95)]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'native TV row keeps all eight actions visible with enlarged text',
    (tester) async {
      final actions = List.generate(8, (_) => FocusNode());
      addTearDown(() {
        for (final node in actions) {
          node.dispose();
        }
      });
      for (final width in [584.0, 664.0, 904.0, 1224.0]) {
        tester.view.physicalSize = Size(width, 540);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(1.8)),
                child: CinemaTVActionRow(
                  actions: [
                    for (final node in actions)
                      CinemaTVPlaybackAction(
                        node,
                        Icons.info_outline,
                        '播放信息',
                        () {},
                        compact: '信息',
                        weight: 14,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        for (final node in actions) {
          expect(node.rect.center.dy, closeTo(actions.first.rect.center.dy, 1));
          expect(node.rect.left, greaterThanOrEqualTo(0));
          expect(node.rect.right, lessThanOrEqualTo(width));
          expect(node.rect.height, greaterThanOrEqualTo(44));
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('D-pad follows wrapped rows and restores the previous action', (
    tester,
  ) async {
    final timeline = FocusNode();
    final actions = List.generate(4, (_) => FocusNode());
    addTearDown(timeline.dispose);
    for (final node in actions) {
      addTearDown(node.dispose);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: CinemaTVControlNavigation(
              timeline: timeline,
              actions: actions,
              onActivity: () {},
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextButton(
                    focusNode: timeline,
                    onPressed: () {},
                    child: const Text('Timeline'),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (var i = 0; i < actions.length; i++)
                        SizedBox(
                          width: 120,
                          child: TextButton(
                            focusNode: actions[i],
                            onPressed: () {},
                            child: Text('Action $i'),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    actions[1].requestFocus();
    await tester.pump();
    Future<void> arrow(LogicalKeyboardKey key, FocusNode expected) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, expected);
    }

    await arrow(LogicalKeyboardKey.arrowRight, actions[1]);
    await arrow(LogicalKeyboardKey.arrowDown, actions[3]);
    await arrow(LogicalKeyboardKey.arrowLeft, actions[2]);
    await arrow(LogicalKeyboardKey.arrowUp, actions[0]);
    await arrow(LogicalKeyboardKey.arrowUp, timeline);
    await arrow(LogicalKeyboardKey.arrowDown, actions[0]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('no preview until duration is known; holding at the end stays idle', () {
    final preview = CinemaTVSeekPreview();
    var changes = 0;
    preview.addListener(() => changes++);
    preview.preview(Duration.zero, Duration.zero, 10);
    expect(preview.take(), isNull);
    preview.preview(Duration.zero, const Duration(seconds: 8), 10);
    preview.preview(Duration.zero, const Duration(seconds: 8), 30);
    expect(changes, 1);
    expect(preview.take(), const Duration(seconds: 8));
    preview.dispose();
  });
  testWidgets(
    'remote timeline previews, cancels and explicitly commits without player toggles',
    (tester) async {
      final preview = CinemaTVSeekPreview(), focus = FocusNode();
      final commits = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaTVTimeline(
              position: const Duration(seconds: 20),
              duration: const Duration(seconds: 40),
              preview: preview,
              focusNode: focus,
              onCommit: commits.add,
              onActivity: () {},
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(preview.target, const Duration(seconds: 30));
      expect(commits, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(preview.active, false);
      expect(commits, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(preview.target, const Duration(seconds: 40));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(commits, [const Duration(seconds: 40)]);
      expect(preview.active, false);
      await tester.pumpWidget(const SizedBox());
      focus.dispose();
      preview.dispose();
    },
  );
  testWidgets(
    'TV episode list scrolls focus to offscreen episodes with D-pad',
    (tester) async {
      int? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 350,
              child: CinemaTVEpisodePicker(
                labels: [for (var i = 1; i <= 30; i++) '第 $i 集'],
                current: 17,
                onSelected: (value) => selected = value,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(selected, 29);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
