import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_caption_translation.dart';
import 'package:kazumi/features/cinema/cinema_external_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_appearance.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_plain.dart';

void main() {
  const dirty = r'''{\an8}(加州西好莱坞){\fs24\fn微软雅黑}
{\i0}
{\pos(32,64)\bord1}West Hollywood {CA}{\rDefault}''';
  const expected = '(加州西好莱坞)\nWest Hollywood {CA}';

  for (final first in [
    '1\n00:00:01,000 --> 00:00:03,123',
    'WEBVTT\n\n00:01.000 --> 00:03.123 align:start',
  ]) {
    test(
      'TV sidecar strips ASS layout but keeps bilingual cue and timing $first',
      () {
        final timed = cinemaSubtitleCues(cinemaSubtitleSrt('$first\n$dirty'));
        expect(timed, hasLength(1));
        expect(timed.single.text, expected);
        expect(timed.single.start, 1000);
        expect(timed.single.end, 3123);
      },
    );
  }

  test(
    'ASS / SSA overrides do not erase spoken braces, formulas or drawing resets',
    () {
      final cue = cinemaSubtitleCues(r'''[Events]
Format: Start, End, Text
Dialogue: 0:00:01.00,0:00:03.123,{\an8\c&HFFFFFF&}{她说} 保留 {a,b}\N{\p1}m 0 0 l 10 10{\p0}{\fn宋体}Keep {\unknown} {1,2}{\i0}
''').single;
      expect(cue.text, '{她说} 保留 {a,b}\nKeep {\\unknown} {1,2}');
      expect(cinemaPlainSubtitleText(r'{我在\这里} {a:b}'), r'{我在\这里} {a:b}');
      expect(cinemaPlainSubtitleText(r'{\an8'), r'{\an8');
      expect(cinemaPlainSubtitleText(r'{\1c&H131233&}甲{\b1}乙{\b0}'), '甲乙');
      expect(cinemaPlainSubtitleText(r'{\fad(0,500)\i1}上\N下'), '上\n下');
    },
  );

  test(
    'TV translation submits dialogue only and strips returned styling',
    () async {
      const source =
          '1\n00:00:01,000 --> 00:00:03,000\n'
          r'{\an8}West Hollywood {\i0}{CA}';
      final translated = await CinemaCaptionTranslation.chineseSrt(
        source,
        current: () => true,
        progress: (_) {},
        pairedBatch: (batch) async {
          expect(batch, ['West Hollywood {CA}']);
          return [r'{\fs28}西好莱坞 {加州}'];
        },
      );
      expect(cinemaSubtitleCues(translated!).single.text, '西好莱坞 {加州}');
      expect(translated, isNot(contains(r'\fs28')));
    },
  );

  testWidgets(
    'TV live overlay filters styling-only and cached unparsed captions',
    (tester) async {
      Future<void> show(String cue) => tester.pumpWidget(
        MaterialApp(
          home: CinemaTVSubtitleText(
            text: cue,
            appearance: const CinemaSubtitleAppearance(),
          ),
        ),
      );
      await show(dirty);
      expect(find.text(expected), findsOneWidget);
      await show(r'{\an8\fnArial}');
      expect(find.byType(Text), findsNothing);
    },
  );
}
