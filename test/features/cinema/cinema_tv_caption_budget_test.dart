import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_playback_pressure.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_appearance.dart';
import 'package:kazumi/features/cinema/cinema_tv_auxiliary.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';

void main() {
  Duration t(int ms) => Duration(milliseconds: ms);
  test(
    'TV repeated short stalls between watchdog samples shed only new comments',
    () {
      final b = CinemaTVCommentBudget();
      void stall(int at, int length) {
        b.buffering(t(at), true);
        b.buffering(t(at + 100), true);
        b.buffering(t(at + length), false);
      }

      stall(0, 120);
      stall(300, 400);
      expect(b.limited, isFalse);
      stall(1000, 400);
      expect(b.limited, isTrue);
      for (var i = 2; i <= 22; i += 2) {
        b.sample(t(i * 1000), healthy: i != 12);
      }
      expect(b.limited, isTrue, reason: 'ten seconds since last interruption');
      b.sample(t(24000), healthy: true);
      expect(b.limited, isTrue);
      b.sample(t(26000), healthy: true);
      expect(b.limited, isFalse);
    },
  );
  test(
    'TV seek and suspended time cannot masquerade as rebuffering or recovery',
    () {
      final b = CinemaTVCommentBudget();
      b.seeking(t(100));
      b.buffering(t(200), true);
      b.buffering(t(5000), false);
      expect(b.limited, isFalse);
      b.buffering(t(8000), true);
      b.buffering(t(10500), false);
      expect(b.limited, isTrue);
      b.sample(t(12000), healthy: true);
      b.sample(t(90000), healthy: true);
      expect(b.limited, isTrue);
      b.reset();
      expect(b.limited, isFalse);
    },
  );
  for (final size in [
    const Size(640, 360),
    const Size(960, 540),
    const Size(1280, 720),
  ]) {
    testWidgets(
      'TV Chinese bilingual caption and comments clear HUD and source panel at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        const appearance = CinemaSubtitleAppearance(fontSize: 52);
        const cue =
            '第一行中文字幕不会让遥控器面板挡住。\nSecond line in English with a long name';
        for (final drawer in [true, false]) {
          final bottom = drawer
              ? 0.0
              : CinemaTVControlSurface.subtitleClearance;
          final right = drawer ? cinemaTVPanelRightClearance(size.width) : 0.0;
          final safe = appearance.tvCaptionBand(
            size.height,
            controlsClearance: bottom,
          );
          final clip = CinemaTVCommentClip(right: right, bottom: safe);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fill(
                      right: right,
                      child: CinemaTVSubtitleText(
                        text: cue,
                        appearance: appearance,
                        controlsClearance: bottom,
                      ),
                    ),
                    if (!drawer)
                      Positioned.fill(
                        bottom: safe,
                        child: const CinemaTVQuickSeekFeedback(
                          origin: Duration(minutes: 1),
                          target: Duration(minutes: 2),
                          duration: Duration(hours: 2),
                          forward: true,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
          final caption = tester.getRect(
            find.descendant(
              of: find.byType(CinemaTVSubtitleText),
              matching: find.byType(FittedBox),
            ),
          );
          expect(caption.bottom, lessThanOrEqualTo(size.height - bottom + .1));
          expect(caption.right, lessThanOrEqualTo(size.width - right));
          expect(caption.height, greaterThan(0));
          expect(caption.overlaps(clip.getClip(size)), isFalse);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
}
