import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_frame_captions.dart';

typedef _Frame = Map<String, Object>;

_Frame _row(int id, {int score = 92, bool pair = true, double top = .83}) => {
  'fingerprint': id,
  'score': score,
  'bilingual': pair,
  'top': top,
};

void main() {
  late CinemaTVFrameCaptions captions;
  late Future<_Frame?> Function() read;
  late List<bool> masks;
  late int reads;
  late bool current;

  setUp(() {
    reads = 0;
    current = true;
    masks = [];
    read = () async => _row(reads);
    captions = CinemaTVFrameCaptions(
      read: () {
        reads++;
        return read();
      },
      mask: masks.add,
    );
  });
  tearDown(() => captions.dispose());

  void tick(int sec, {bool text = true, bool automatic = true}) {
    captions.tick(
      Duration(seconds: sec),
      hasText: text,
      automatic: automatic,
      current: () => current,
    );
  }

  Future<void> sample(int sec, _Frame frame) async {
    read = () async => frame;
    tick(sec);
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'one strong bilingual cue keeps a safe band through brief gaps',
    () async {
      await sample(0, _row(10, top: .90));
      for (int i = 1; i <= 9; i++) {
        await sample(i, _row(0, score: 0, pair: false));
      }
      expect(captions.value, TVCaptionPlacement.lifted);
      expect(captions.confirmed, isFalse);
      await sample(10, _row(20, top: .91, pair: false));
      await sample(11, _row(30, top: .90, pair: false));
      expect(captions.confirmed, isTrue);
      expect(masks, [true]);
      captions.showAdditional(true);
      expect(masks, [true, false]);
    },
  );

  test(
    'a lone opening credit cannot lock detection or accelerate probes forever',
    () async {
      await sample(0, _row(10, top: .91));
      for (int i = 1; i <= 80; i++) {
        await sample(i, _row(0, score: 0, pair: false));
      }
      expect(captions.value, TVCaptionPlacement.normal);
      expect(reads, lessThan(40));
      expect(masks, isEmpty);
    },
  );

  test(
    'a previously readable surface recovers from transient copy failures',
    () async {
      await sample(0, _row(1));
      read = () => throw StateError('busy');
      for (var i = 1; i <= 5; i++) {
        tick(i);
        await Future<void>.delayed(Duration.zero);
      }
      expect(captions.hidden, isFalse);
      await sample(21, _row(2));
      expect(captions.hidden, isTrue);
    },
  );

  test(
    'normal dialogue stays in the safe band when the video has no text',
    () async {
      for (var n = 0; n < 5; n++) {
        await sample(n, _row(0, score: 0, pair: false));
        expect(captions.value, TVCaptionPlacement.normal);
      }
      expect(masks, isEmpty);
    },
  );

  test(
    'mixed single and paired lines confirm after several changing cues',
    () async {
      // Geometry only. These cues include weak, overlapping rows and a strong
      // single-language line on the same baseline.
      await sample(0, _row(1, score: 65, pair: false, top: .913));
      await sample(1, _row(2, score: 65, top: .874));
      await sample(2, _row(3, score: 65, top: .874));
      await sample(3, _row(4, pair: false, top: .874));
      await sample(4, _row(5, score: 65, pair: false, top: .874));
      expect(captions.value, TVCaptionPlacement.lifted);
      await sample(5, _row(6, score: 65, top: .874));
      expect(captions.hidden, isTrue);
      captions.reset();
      await sample(0, _row(0, score: 0, pair: false));
      expect(masks, [true, false]);
      expect(captions.value, TVCaptionPlacement.normal);
    },
  );

  test(
    'two distinct strong bilingual cues suppress only the extra layer',
    () async {
      await sample(0, _row(1));
      expect(captions.value, TVCaptionPlacement.lifted);
      expect(masks, isEmpty);
      await sample(1, _row(2, top: .84));
      expect(captions.confirmed, isTrue);
      expect(captions.value, TVCaptionPlacement.original);
      expect(masks, [true]);
      tick(4);
      tick(20);
      expect(reads, 2);
      expect(masks, [true]);
    },
  );

  test(
    'static overlays, faint text and different baselines do not hide dialogue',
    () async {
      for (var i = 0; i < 6; i++) {
        await sample(i, _row(42));
      }
      expect(captions.confirmed, isFalse);
      captions.reset();
      for (var i = 0; i < 6; i++) {
        await sample(i, _row(i + 1, score: 70));
      }
      expect(captions.confirmed, isFalse);
      captions.reset();
      for (final (i, top) in [.31, .54, .68, .76, .86, .97, .99].indexed) {
        await sample(i, _row(i + 1, top: top));
      }
      expect(reads, 19);
      expect(masks, isEmpty);
      expect(captions.confirmed, isFalse);
    },
  );

  test('single rows require four distinct strong detections', () async {
    for (var i = 0; i < 3; i++) {
      await sample(i, _row(i + 1, pair: false));
    }
    expect(masks, isEmpty);
    await sample(3, _row(4, pair: false));
    expect(masks, [true]);
  });

  test(
    'empty and manual cues are not sampled; manual choice restores the layer',
    () async {
      tick(0, text: false);
      tick(1, automatic: false);
      expect(reads, 0);
      await sample(2, _row(10));
      await sample(3, _row(11));
      tick(4, automatic: false);
      tick(5, automatic: false);
      expect(captions.value, TVCaptionPlacement.normal);
      expect(masks, [true, false]);
      expect(reads, 2);
    },
  );

  test(
    'per-file reveal, restore and new media reset each change the mask once',
    () async {
      await sample(0, _row(1));
      await sample(1, _row(2));
      captions.showAdditional(true);
      captions.showAdditional(true);
      tick(10);
      expect(captions.value, TVCaptionPlacement.normal);
      expect(captions.confirmed, isTrue);
      expect(reads, 2);
      captions.showAdditional(false);
      expect(captions.hidden, isTrue);
      captions.reset();
      expect(captions.confirmed, isFalse);
      expect(captions.value, TVCaptionPlacement.normal);
      expect(masks, [true, false, true, false]);
      await sample(0, _row(3));
      expect(reads, 3);
      expect(captions.confirmed, isFalse);
    },
  );

  for (final change in ['seek', 'manual', 'reveal', 'reset']) {
    test(
      'a delayed frame after $change cannot suppress new dialogue',
      () async {
        await sample(0, _row(1));
        final delayed = Completer<_Frame?>();
        read = () => delayed.future;
        tick(1);
        tick(3);
        expect(reads, 2, reason: 'a second capture must not run in parallel');
        switch (change) {
          case 'seek':
            current = false;
          case 'manual':
            tick(4, automatic: false);
          case 'reveal':
            captions.showAdditional(true);
          case 'reset':
            captions.reset();
        }
        delayed.complete(_row(2));
        await Future<void>.delayed(Duration.zero);
        expect(captions.confirmed, isFalse);
        expect(masks, isEmpty);
        if (change == 'reset') {
          await sample(0, _row(3));
          expect(captions.confirmed, isFalse);
        }
      },
    );
  }

  test(
    'a backwards clock jump does not block probes until the old timestamp',
    () async {
      await sample(7200, _row(0));
      await sample(30, _row(1));
      await sample(31, _row(2));
      await sample(32, _row(3));
      expect(captions.confirmed, isTrue);
      expect(masks, [true]);
    },
  );

  test(
    'protected video falls back to visible subtitles and bounds retries',
    () async {
      read = () async => throw StateError('unsupported surface');
      for (var i = 0; i < 10; i++) {
        tick(i * 20);
        await Future<void>.delayed(Duration.zero);
      }
      expect(reads, 4);
      expect(masks, isEmpty);
      expect(captions.value, TVCaptionPlacement.normal);
      captions.reset();
      await sample(0, _row(1));
      await sample(1, _row(2));
      expect(masks, [true]);
    },
  );

  testWidgets('timed-out frames cannot overwrite a later decision', (
    tester,
  ) async {
    final stale = Completer<_Frame?>();
    read = () => stale.future;
    tick(0);
    await tester.pump(const Duration(seconds: 1));
    read = () async => _row(2);
    tick(1);
    await tester.pump();
    expect(reads, 2);
    stale.complete(_row(1));
    await tester.pump();
    expect(captions.confirmed, isFalse);
    expect(masks, isEmpty);
  });
}
