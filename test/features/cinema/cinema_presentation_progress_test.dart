import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_presentation_progress.dart';

void main() {
  test('original reserve survives an audio-only clock, frozen frames and decoder reset', () {
    final p = CinemaPresentationProgress();
    void tick(int at, int? rendered) => p.sampleOriginal(
      Duration(seconds: at),
      Duration(seconds: at),
      playing: true,
      rate: 1,
      needsFrameCounter: true,
      rendered: rendered,
    );
    bool stable() => p.releaseReserve(const Duration(seconds: 6), 1);
    tick(0, 1);
    for (var i = 2; i <= 12; i += 2) {
      tick(i, 2);
      expect(stable(), isFalse);
    }
    tick(14, null);
    tick(16, 51);
    tick(18, 99);
    tick(20, 148);
    tick(22, 1);
    tick(24, 48);
    tick(26, 96);
    tick(28, 144);
    expect(stable(), isFalse);
    tick(30, 192);
    expect(stable(), isTrue);
    tick(32, 192);
    expect(stable(), isFalse);
  });
  test('source evidence requires two uninterrupted wall-clock minutes', () {
    final sample = CinemaPresentationProgress();
    void tick(int at) => sample.sample(
      Duration(seconds: at),
      Duration(seconds: at * 2),
      playing: true,
      rate: 2,
    );
    for (var i = 0; i <= 117; i += 3) {
      tick(i);
    }
    expect(sample.sustained, false);
    sample.reset();
    tick(120);
    expect(sample.sustained, false);
    for (var i = 123; i <= 240; i += 3) {
      tick(i);
    }
    expect(sample.sustained, true);
  });
  test(
    'first frame, seek, suspension and paused audio clock alone cannot cause handoff',
    () {
      final p = CinemaPresentationProgress();
      void step(int ms, int media, {bool playing = true}) => p.sample(
        Duration(milliseconds: ms),
        Duration(milliseconds: media),
        playing: playing,
        rate: 1,
      );
      step(0, 0);
      step(500, 0);
      step(1000, 50000);
      step(7000, 56000);
      step(7500, 56500);
      expect(p.handoffReady, isFalse);
      step(8000, 57000);
      expect(p.handoffReady, isTrue);
      step(9000, 58000, playing: false);
      expect(p.handoffReady, isFalse);
    },
  );
  test(
    'a healthy reserve is measured in wall seconds and resets on starvation',
    () {
      final p = CinemaPresentationProgress();
      for (int i = 0; i <= 4; i++) {
        p.sample(
          Duration(seconds: i * 2),
          Duration(seconds: i * 4),
          playing: true,
          rate: 2,
        );
      }
      expect(p.releaseReserve(const Duration(seconds: 4), 2), isFalse);
      expect(p.releaseReserve(const Duration(seconds: 7), 2), isTrue);
      p.sample(
        const Duration(seconds: 10),
        const Duration(seconds: 16),
        playing: true,
        rate: 2,
      );
      expect(p.releaseReserve(const Duration(seconds: 8), 2), isFalse);
    },
  );
}
