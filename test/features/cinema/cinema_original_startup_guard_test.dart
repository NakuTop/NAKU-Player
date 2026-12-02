import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_startup_guard.dart';

void main() {
  CinemaOriginalStartupTimeout? tick(
    CinemaOriginalStartupGuard guard, {
    bool finallyVisible = true,
    bool backup = true,
    bool primed = true,
  }) => guard.tick(
    foreground: finallyVisible,
    backupReady: backup,
    primed: primed,
  );

  test('late ongoing payload and recent track metadata keep the primary', () {
    final guard = CinemaOriginalStartupGuard();
    for (var second = 1; second <= 31; second++) {
      guard.observe(
        deliveredBytes: second * 128 * 1024,
        readIdle: const Duration(milliseconds: 87),
        videoTrackReady: second >= 27,
      );
      expect(tick(guard), isNull);
    }
  });

  test(
    'an in-flight range that already supplied media survives a short peer gap',
    () {
      final guard = CinemaOriginalStartupGuard();
      for (var second = 0; second < 15; second++) {
        guard.observe(
          deliveredBytes: 1024 * 1024,
          waitingForPayload: true,
          readIdle: Duration(seconds: second),
          videoTrackReady: false,
        );
        expect(tick(guard), isNull);
      }
      for (var second = 15; second <= 16; second++) {
        guard.observe(
          deliveredBytes: 1024 * 1024,
          waitingForPayload: true,
          readIdle: Duration(seconds: second),
          videoTrackReady: false,
        );
        expect(
          tick(guard),
          second == 15 ? isNull : CinemaOriginalStartupTimeout.noProgress,
        );
      }
    },
  );

  test('standby takes over only after confirming no input progress', () {
    final guard = CinemaOriginalStartupGuard();
    for (var second = 1; second <= 12; second++) {
      expect(tick(guard), isNull);
    }
    expect(tick(guard), CinemaOriginalStartupTimeout.noProgress);
  });

  test('data at the switch boundary withdraws the outstanding decision', () {
    final guard = CinemaOriginalStartupGuard();
    for (var second = 1; second <= 12; second++) {
      expect(tick(guard), isNull);
    }
    guard.observe(deliveredBytes: 128 * 1024, videoTrackReady: false);
    expect(tick(guard), isNull);
    expect(guard.hasRecentProgress, isTrue);
  });

  test(
    'background and an open panel never advance the foreground deadline',
    () {
      final guard = CinemaOriginalStartupGuard();
      for (var i = 0; i < 12; i++) {
        expect(tick(guard), isNull);
      }
      for (var i = 0; i < 60; i++) {
        expect(tick(guard, finallyVisible: false), isNull);
      }
      expect(guard.foregroundSeconds, 12);
      guard.observe(videoTrackReady: true);
      expect(tick(guard), isNull);
    },
  );

  test(
    'progress with no usable frame has a hard cap and bounded track grace',
    () {
      final guard = CinemaOriginalStartupGuard();
      for (var second = 1; second <= 50; second++) {
        guard.observe(decoderInputs: second * 5, videoTrackReady: second >= 46);
        expect(tick(guard, backup: false), isNull);
      }
      expect(tick(guard, backup: false), isNull);
      expect(tick(guard, backup: false), CinemaOriginalStartupTimeout.deadline);
    },
  );

  test('tiny or stale traffic cannot indefinitely extend startup', () {
    final guard = CinemaOriginalStartupGuard();
    for (var i = 0; i < 12; i++) {
      guard.observe(
        deliveredBytes: 100000 + i,
        readIdle: const Duration(seconds: 10),
        videoTrackReady: false,
      );
      expect(tick(guard), isNull);
    }
    expect(tick(guard), CinemaOriginalStartupTimeout.noProgress);
  });
}
