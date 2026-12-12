import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_stall_monitor.dart';

void main() {
  late CinemaOriginalStallMonitor monitor;
  final epoch = DateTime.utc(2026);

  setUp(() => monitor = CinemaOriginalStallMonitor());

  OriginalStallReason? sample(
    int second, {
    int position = 0,
    bool playing = true,
    bool buffering = false,
    double ahead = 6,
    int? rendered,
    int? dropped,
    int? inputs,
    double rate = 1,
    double? fps,
  }) => monitor.sample(
    now: epoch.add(Duration(seconds: second)),
    position: Duration(seconds: position),
    expectedPlaying: playing,
    buffering: buffering,
    bufferedAhead: Duration(milliseconds: (ahead * 1000).round()),
    renderedFrames: rendered,
    droppedFrames: dropped,
    decoderInputs: inputs,
    playbackRate: rate,
    videoFrameRate: fps,
  );

  test(
    'clock and input continue but no video output with a healthy buffer',
    () {
      for (var second = 0; second < 14; second += 2) {
        expect(
          sample(
            second,
            position: second,
            rendered: 120,
            dropped: 0,
            inputs: 120 + second * 24,
            fps: 24,
          ),
          isNull,
        );
      }
      expect(
        sample(
          14,
          position: 14,
          rendered: 120,
          dropped: 0,
          inputs: 456,
          fps: 24,
        ),
        OriginalStallReason.decoder,
      );
      for (var second = 0; second <= 24; second += 2) {
        expect(
          sample(
            second,
            position: second,
            rendered: 120,
            dropped: 0,
            inputs: 120,
            fps: 24,
          ),
          isNull,
        );
      }
    },
  );

  test('classifies ten seconds of continuously empty buffer while playing', () {
    for (var t = 0; t < 10; t++) {
      expect(sample(t, buffering: true, ahead: 0), isNull);
    }
    expect(
      sample(10, buffering: true, ahead: 0),
      OriginalStallReason.starvation,
    );
    expect(sample(11, buffering: true, ahead: 0), isNull);
  });

  test('recent recurrent starvation requires a sustained present spell', () {
    for (var t = 0; t <= 4; t++) {
      expect(sample(t, buffering: true, ahead: 0.5), isNull);
    }
    expect(sample(5, position: 1), isNull);
    for (var t = 6; t < 10; t++) {
      expect(sample(t, position: 1, buffering: true, ahead: 1), isNull);
    }
    expect(
      sample(10, position: 1, buffering: true, ahead: 1),
      OriginalStallReason.starvation,
    );
  });

  test(
    'stable playback clears a recent stall instead of adding unrelated gaps',
    () {
      for (var t = 0; t <= 4; t++) {
        expect(sample(t, buffering: true, ahead: 0), isNull);
      }
      for (var t = 5; t <= 11; t++) {
        expect(sample(t, position: t - 4), isNull);
      }
      for (var t = 12; t <= 20; t++) {
        expect(sample(t, position: 7, buffering: true, ahead: 0), isNull);
      }
      expect(
        sample(22, position: 7, buffering: true, ahead: 0),
        OriginalStallReason.starvation,
      );
    },
  );

  test('a finished early spell ages out of the rolling window', () {
    for (var t = 0; t <= 3; t++) {
      expect(sample(t, buffering: true, ahead: 0), isNull);
    }
    for (var t = 4; t <= 28; t++) {
      expect(sample(t, position: t - 3), isNull);
    }
    for (var t = 29; t <= 33; t++) {
      expect(sample(t, position: 25, buffering: true, ahead: 0), isNull);
    }
  });

  test('buffering does not imply starvation while video advances', () {
    for (var t = 0; t <= 12; t++) {
      expect(sample(t, position: t, buffering: true, ahead: 0), isNull);
    }
  });

  test('rendered frames confirm progress during delayed position updates', () {
    for (var t = 0; t <= 12; t += 2) {
      expect(sample(t, buffering: true, ahead: 0, rendered: 24 * t), isNull);
    }
    for (var t = 14; t < 24; t += 2) {
      expect(sample(t, buffering: true, ahead: 0, rendered: 288), isNull);
    }
    expect(
      sample(24, buffering: true, ahead: 0, rendered: 288),
      OriginalStallReason.starvation,
    );
  });

  test('healthy or unavailable buffer does not qualify as starvation', () {
    for (final ahead in [4.0, -1.0]) {
      monitor.reset();
      for (var t = 0; t <= 12; t++) {
        expect(sample(t, buffering: true, ahead: ahead), isNull);
      }
    }
  });

  test('startup and a brief decoder spike do not interrupt moving video', () {
    for (var t = 0; t <= 20; t += 2) {
      // The first two seconds are deliberately rough, and another brief
      // loss streak follows. Neither persists after the render cadence settles.
      final dropped = switch (t) {
        0 => 0,
        <= 6 => 9 * t,
        <= 10 => 54 + 8 * (t - 6),
        _ => 86,
      };
      expect(
        sample(
          t,
          position: t,
          rendered: 24 * t - dropped,
          dropped: dropped,
          fps: 24,
        ),
        isNull,
        reason: 't=$t',
      );
    }
  });

  test(
    'healthy buffer and sustained, corroborated frame loss trigger decoding',
    () {
      for (var t = 0; t < 14; t += 2) {
        expect(
          sample(t, position: t, rendered: 15 * t, dropped: 9 * t, fps: 24),
          isNull,
          reason: 't=$t',
        );
      }
      expect(
        sample(14, position: 14, rendered: 210, dropped: 126, fps: 24),
        OriginalStallReason.decoder,
      );
      expect(
        sample(16, position: 16, rendered: 240, dropped: 144, fps: 24),
        isNull,
      );
    },
  );

  test(
    'healthy visible cadence and intentional fast playback suppress drop noise',
    () {
      for (var t = 0; t <= 18; t += 2) {
        expect(
          sample(t, position: t, rendered: 23 * t, dropped: 12 * t, fps: 24),
          isNull,
        );
      }
      monitor.reset();
      for (var t = 0; t <= 18; t += 2) {
        expect(
          sample(
            t,
            position: 2 * t,
            rendered: 26 * t,
            dropped: 22 * t,
            rate: 2,
            fps: 24,
          ),
          isNull,
        );
      }
    },
  );

  test('sparse dropped frames and unavailable counters do not trigger', () {
    expect(sample(0, rendered: 0, dropped: 0), isNull);
    expect(sample(2, position: 2, rendered: 3, dropped: 1), isNull);
    expect(sample(4, position: 4, rendered: 6, dropped: 2), isNull);
    expect(sample(6, position: 6, rendered: 42, dropped: 16), isNull);
    expect(sample(8, position: 8), isNull);
    expect(sample(10, position: 10, rendered: 85, dropped: 40), isNull);
  });

  test(
    'a low buffer or a reset decoder counter requires a new settle window',
    () {
      for (var t = 0; t <= 12; t += 2) {
        expect(
          sample(t, position: t, rendered: 120 + 15 * t, dropped: 9 * t),
          isNull,
        );
      }
      expect(
        sample(14, position: 14, ahead: 1.5, rendered: 330, dropped: 126),
        isNull,
      );
      for (var t = 16; t <= 26; t += 2) {
        expect(
          sample(t, position: t, rendered: 120 + 15 * t, dropped: 9 * t),
          isNull,
        );
      }
      expect(sample(28, position: 28, rendered: 0, dropped: 0), isNull);
      for (var t = 30; t < 42; t += 2) {
        expect(
          sample(
            t,
            position: t,
            rendered: 15 * (t - 28),
            dropped: 9 * (t - 28),
          ),
          isNull,
        );
      }
      expect(
        sample(42, position: 42, rendered: 210, dropped: 126),
        OriginalStallReason.decoder,
      );
    },
  );

  test('pause, seek and a background-sized sampling gap clear evidence', () {
    for (var t = 0; t <= 7; t++) {
      expect(sample(t, buffering: true, ahead: 0), isNull);
    }
    expect(sample(8, playing: false, buffering: true, ahead: 0), isNull);
    for (var t = 9; t <= 16; t++) {
      expect(sample(t, buffering: true, ahead: 0), isNull);
    }
    expect(sample(17, position: 80, buffering: true, ahead: 0), isNull);
    for (var t = 18; t <= 24; t++) {
      expect(sample(t, position: 80, buffering: true, ahead: 0), isNull);
    }
    expect(sample(25, position: 40, buffering: true, ahead: 0), isNull);
    expect(sample(29, position: 40, buffering: true, ahead: 0), isNull);
    expect(sample(38, position: 40, buffering: true, ahead: 0), isNull);
    for (var t = 39; t < 48; t++) {
      expect(sample(t, position: 40, buffering: true, ahead: 0), isNull);
    }
    expect(
      sample(48, position: 40, buffering: true, ahead: 0),
      OriginalStallReason.starvation,
    );
  });
}
