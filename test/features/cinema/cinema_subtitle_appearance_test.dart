import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_appearance.dart';

void main() {
  test('persisted subtitle settings configure the actual Flutter renderer', () {
    final value = CinemaSubtitleAppearance.from({'fontSize': 48, 'bottom': 72});
    final restored = CinemaSubtitleAppearance.from(value.toJson());
    expect(restored.configuration.style.fontSize, 48);
    expect(restored.configuration.padding.bottom, 72);
    expect(restored.configuration.visible, isTrue);
  });
  test('invalid saved appearance cannot break subtitle layout', () {
    final corrupt = CinemaSubtitleAppearance.from({
      'fontSize': double.nan,
      'bottom': 'invalid',
    });
    expect(corrupt.configuration.style.fontSize, 32);
    expect(corrupt.configuration.padding.bottom, 24);
    expect(CinemaSubtitleAppearance.from({'fontSize': 10000}).fontSize, 64);
    expect(CinemaSubtitleAppearance.from({'bottom': -99}).bottom, 0);
  });
  test('TV captions use the saved font and a transparent, outlined style', () {
    const defaults = CinemaSubtitleAppearance();
    const larger = CinemaSubtitleAppearance(fontSize: 48, bottom: 72);
    expect(defaults.tvTextSizeFraction, .048);
    expect(larger.tvTextSizeFraction, closeTo(.072, 0.00001));
    expect(defaults.tvBottomInset(720), closeTo(57.6, 0.01));
    expect(larger.tvBottomInset(720), closeTo(105.6, 0.01));
    expect(larger.tvBottomInset(720, controlsClearance: 168), 168);
    final tv = defaults.configurationFor(television: true).style;
    expect(tv.backgroundColor, isNull);
    expect(tv.shadows, hasLength(2));
    expect(defaults.configuration.style.backgroundColor, isNotNull);
  });

  testWidgets('TV bilingual text stays above the controls and fits long cues', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);
    const cue = '场景切换：第一段字幕。\nSecond line is the English subtitle.';
    Future<void> show(String text, double clearance) => tester.pumpWidget(
      MaterialApp(
        home: CinemaTVSubtitleText(
          text: text,
          appearance: const CinemaSubtitleAppearance(),
          controlsClearance: clearance,
        ),
      ),
    );

    await show(cue, 0);
    expect(tester.getBottomLeft(find.text(cue)).dy, closeTo(662.4, .1));
    await show(cue, 168);
    expect(tester.getBottomLeft(find.text(cue)).dy, closeTo(552, .1));
    final long = List.filled(10, cue).join('\n');
    await show(long, 168);
    expect(
      tester.getSize(find.byType(FittedBox)).height,
      lessThanOrEqualTo(230.4),
    );
    expect(tester.getBottomLeft(find.text(long)).dy, closeTo(552, .1));
    expect(tester.takeException(), isNull);
  });
}
