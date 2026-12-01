import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';

void main() {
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
