import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_comfort.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';
import 'package:kazumi/features/cinema/cinema_tv_preview.dart';
import 'package:kazumi/features/cinema/cinema_tv_routes.dart';

void main() {
  testWidgets('TV Mini estimate stays separate from decoder coverage', (
    tester,
  ) async {
    final updates = StreamController<int>();
    final preview = CinemaTVSeekPreview(), focus = FocusNode();
    addTearDown(updates.close);
    addTearDown(preview.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CinemaTVTimeline(
            position: const Duration(seconds: 360),
            duration: const Duration(hours: 2),
            buffered: const Duration(seconds: 390),
            miniAhead: updates.stream,
            miniFileBytes: 7200 << 20,
            preview: preview,
            focusNode: focus,
            onCommit: (_) {},
            onActivity: () {},
          ),
        ),
      ),
    );
    updates.add(90);
    await tester.pumpAndSettle();
    expect(find.text('Mini 预读约 1:30'), findsOneWidget);
    expect(find.text('已缓冲至 6:30'), findsOneWidget);
    expect(
      tester
          .widget<FractionallySizedBox>(
            find.byKey(const ValueKey('tv-buffered')),
          )
          .widthFactor,
      closeTo(390 / 7200, .00001),
    );
    updates.add(0);
    await tester.pumpAndSettle();
    expect(find.textContaining('Mini 预读'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'TV source disclosure closes one level, preserves the chosen focus',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CinemaTVRegularRoutes(
                playing: const Text('本片'),
                preferred: const Text('同集稳定线路'),
                others: List.generate(
                  12,
                  (i) => TextButton(onPressed: () {}, child: Text('源 $i')),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('本片'), findsOneWidget);
      expect(find.text('同集稳定线路'), findsOneWidget);
      expect(find.text('源 0'), findsNothing);
      await tester.tap(find.text('其他线路'));
      await tester.pumpAndSettle();
      expect(find.text('源 11'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('其他线路'), findsOneWidget);
      expect(find.text('源 0'), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV all sources');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('源 0'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('源 0'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TV held preview cache is private, single flight, bounded, and target-scoped',
    (tester) async {
      final frames = CinemaTVRecentFrames();
      final pending = Completer<Uint8List?>();
      final jpeg = Uint8List.fromList([255, 216, 255, 217]);
      var attempts = 0;
      Future<void> sample(int second, {bool current = true}) => frames.sample(
        now: Duration(seconds: second),
        position: Duration(seconds: second),
        capture: () {
          attempts++;
          return pending.future;
        },
        current: () => current,
      );
      final first = sample(1);
      await sample(10);
      expect(attempts, 1);
      pending.complete(jpeg);
      await first;
      expect(frames.near(const Duration(seconds: 4)), isNotNull);
      expect(frames.near(const Duration(seconds: 6)), isNull);
      await sample(6);
      expect(attempts, 1);
      await sample(20, current: false);
      expect(frames.near(const Duration(seconds: 20)), isNull);
      for (var i = 3; i < CinemaTVRecentFrames.limit + 3; i++) {
        await sample(i * 10);
      }
      expect(frames.near(const Duration(seconds: 1)), isNull);
      expect(frames.near(const Duration(seconds: 30)), isNotNull);
      frames.close();
      expect(frames.near(const Duration(seconds: 30)), isNull);
      final before = attempts;
      await sample(500);
      expect(attempts, before);
    },
  );

  testWidgets('TV preview stops requesting after unavailable native frames', (
    tester,
  ) async {
    final frames = CinemaTVRecentFrames();
    var attempts = 0;
    for (var second = 10; second <= 60; second += 10) {
      await frames.sample(
        position: Duration(seconds: second),
        now: Duration(seconds: second),
        current: () => true,
        capture: () async {
          attempts++;
          return null;
        },
      );
    }
    expect(attempts, 2);
    frames.close();
  });

  test(
    'TV comfort never shrinks system scaling or overrides reduced motion',
    () {
      const base = MediaQueryData(
        textScaler: TextScaler.linear(1.8),
        disableAnimations: true,
      );
      final comfort = CinemaTVComfort({
        CinemaTVComfort.storage: {
          'larger': true,
          'contrast': true,
          'still': true,
        },
      });
      final hud = comfort.hudMedia(base);
      expect(hud.textScaler.scale(10), 18);
      expect(hud.highContrast, isTrue);
      expect(hud.disableAnimations, isTrue);
      expect(comfort.hudMedia(const MediaQueryData()).textScaler.scale(16), 20);
      expect(CinemaTVComfort({}).hudMedia(base).disableAnimations, isTrue);
    },
  );

  test(
    'TV danmaku avoids side panel and raised playback controls without resizing',
    () {
      const clip = CinemaTVCommentClip(right: 360, bottom: 156);
      expect(
        clip.getClip(const Size(960, 540)),
        const Rect.fromLTWH(0, 0, 600, 384),
      );
      expect(clip.shouldReclip(clip), isFalse);
      expect(
        clip.shouldReclip(const CinemaTVCommentClip(right: 0, bottom: 156)),
        isTrue,
      );
    },
  );

  testWidgets(
    'TV remote recovers focus when an asynchronous action disappears',
    (tester) async {
      final timeline = FocusNode();
      final buttons = List.generate(
        3,
        (i) => FocusNode(debugLabel: 'button$i'),
      );
      addTearDown(() {
        timeline.dispose();
        for (final node in buttons) {
          node.dispose();
        }
      });
      Future<void> show(List<FocusNode> actions) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CinemaTVControlNavigation(
                singleRow: true,
                timeline: timeline,
                actions: actions,
                onActivity: () {},
                child: CinemaTVActionRow(
                  actions: [
                    for (final node in actions)
                      CinemaTVPlaybackAction(
                        node,
                        Icons.play_arrow,
                        node.debugLabel!,
                        () {},
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(buttons);
      buttons[1].requestFocus();
      await tester.pumpAndSettle();
      await show([buttons.first, buttons.last]);
      expect(buttons.last.hasFocus, isTrue);
      await show(buttons);
      expect(buttons.last.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
