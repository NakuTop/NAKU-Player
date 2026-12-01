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
  }) => monitor.sample(
    now: epoch.add(Duration(seconds: second)),
    position: Duration(seconds: position),
    expectedPlaying: playing,
    buffering: buffering,
    bufferedAhead: Duration(milliseconds: (ahead * 1000).round()),
    renderedFrames: rendered,
    droppedFrames: dropped,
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

  test('separate starvation spells add up during the rolling window', () {
    for (var t = 0; t <= 3; t++) {
      expect(sample(t, buffering: true, ahead: 0.5), isNull);
    }
    expect(sample(4, position: 1), isNull);
    for (var t = 5; t < 9; t++) {
      expect(sample(t, position: 1, buffering: true, ahead: 1), isNull);
    }
    expect(
      sample(9, position: 1, buffering: true, ahead: 1),
      OriginalStallReason.starvation,
    );
  });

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

  test('healthy or unavailable buffer does not qualify as starvation', () {
    for (final ahead in [4.0, -1.0]) {
      monitor.reset();
      for (var t = 0; t <= 12; t++) {
        expect(sample(t, buffering: true, ahead: ahead), isNull);
      }
    }
  });

  test('two healthy-buffer windows with high frame loss signal decoding', () {
    expect(sample(0, rendered: 0, dropped: 0), isNull);
    expect(sample(1, position: 1, rendered: 20, dropped: 4), isNull);
    expect(sample(2, position: 2, rendered: 40, dropped: 8), isNull);
    expect(sample(3, position: 3, rendered: 59, dropped: 13), isNull);
    expect(
      sample(4, position: 4, rendered: 78, dropped: 18),
      OriginalStallReason.decoder,
    );
  });

  test('sparse dropped frames and unavailable counters do not trigger', () {
    expect(sample(0, rendered: 0, dropped: 0), isNull);
    expect(sample(2, position: 2, rendered: 3, dropped: 1), isNull);
    expect(sample(4, position: 4, rendered: 6, dropped: 2), isNull);
    expect(sample(6, position: 6, rendered: 42, dropped: 16), isNull);
    expect(sample(8, position: 8), isNull);
    expect(sample(10, position: 10, rendered: 85, dropped: 40), isNull);
  });

  test('a low buffer or decoder counter reset ends a frame loss streak', () {
    expect(sample(0, rendered: 100, dropped: 10), isNull);
    expect(sample(2, position: 2, rendered: 140, dropped: 20), isNull);
    expect(
      sample(3, position: 3, ahead: 1.5, rendered: 160, dropped: 30),
      isNull,
    );
    expect(sample(4, position: 4, rendered: 180, dropped: 50), isNull);
    expect(sample(6, position: 6, rendered: 220, dropped: 60), isNull);
    expect(sample(7, position: 7, rendered: 0, dropped: 0), isNull);
    expect(sample(9, position: 9, rendered: 36, dropped: 12), isNull);
    expect(
      sample(11, position: 11, rendered: 72, dropped: 24),
      OriginalStallReason.decoder,
    );
  });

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
