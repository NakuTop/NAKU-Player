import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_startup_guard.dart';


void main() {

  test('slow Mini bytes before the first decoder input are not a codec error', () {
    final guard = CinemaOriginalStartupGuard();
    for (var s = 0; s <= 48; s++) {
      guard.observe(deliveredBytes: 2450000 + 9000 * s, decoderInputs: 0,
          videoTrackReady: false, readIdle: const Duration(milliseconds: 790));
      guard.tick(foreground: true, backupReady: false, primed: true);
    }
    expect(guard.miniUnderfed(pending: true, neededMbps: 16), isTrue);
    expect(guard.miniUnderfed(pending: false, neededMbps: 16), isFalse);
    guard.observe(deliveredBytes: 2920000, decoderInputs: 1, videoTrackReady: true);
    expect(guard.miniUnderfed(pending: true, neededMbps: 16), isFalse);
    for (var s = 0; s < 10; s++) {
      guard.observe(deliveredBytes: 2920000 + 9000 * s, decoderInputs: 1, videoTrackReady: true);
      guard.tick(foreground: true, backupReady: false, primed: true);
    }
    expect(guard.miniUnderfed(pending: true, neededMbps: 16), isTrue);
  });
  test('a healthy delivery and a short observation never imply Mini underflow', () {
    final guard = CinemaOriginalStartupGuard();
    for (var s = 0; s < 14; s++) {
      guard.observe(deliveredBytes: s * 2000000, decoderInputs: 0, videoTrackReady: false);
      guard.tick(foreground: true, backupReady: false, primed: true);
      expect(guard.miniUnderfed(pending: true, neededMbps: 16), isFalse);
    }
  });

  test(
    'Mini prepares on stalled direct input, promotes only after a quiet interval',
    () {
      final guard = CinemaOriginalStartupGuard();
      void advance(int n, {bool active = true}) {
        for (var i = 0; i < n; i++) {
          guard.tick(foreground: active, backupReady: false, primed: true);
        }
      }

      advance(20, active: false);
      advance(5);
      expect(guard.canWarmMini, isFalse);
      advance(1);
      expect(guard.canWarmMini, isTrue);
      expect(guard.canPromoteMini, isFalse);
      advance(2);
      expect(guard.canPromoteMini, isTrue);
      guard.observe(deliveredBytes: 300000, videoTrackReady: false);
      expect(guard.canPromoteMini, isFalse);
      advance(3);
      expect(guard.canPromoteMini, isTrue);
      guard.observe(videoTrackReady: true);
      advance(5);
      expect(guard.canPromoteMini, isFalse);
      advance(1);
      expect(guard.canPromoteMini, isTrue);
      guard.observe(decoderInputs: 1, videoTrackReady: true);
      guard.observe(decoderInputs: 0, videoTrackReady: true);
      advance(5);
      expect(guard.canPromoteMini, isFalse);
      expect(guard.canWarmMini, isFalse);
    },
  );

  test('only persistent read demand below media bitrate hands off early', () {
    CinemaOriginalStartupTimeout? decision({
      required bool backup,
      required bool demanding,
      required bool decoding,
      required int bytesPerSecond,
    }) {
      final guard = CinemaOriginalStartupGuard();
      for (var t = 0; t < 11; t++) {
        guard.observe(
          deliveredBytes: t * bytesPerSecond,
          videoTrackReady: true,
          decoderInputs: decoding ? t : 0,
        );
        final result = guard.tick(
          foreground: true,
          backupReady: backup,
          primed: true,
          awaitingBytesWithHealthyBackup: demanding,
          neededMbps: 12,
        );
        if (result != null) return result;
      }
      return null;
    }

    expect(
      decision(
        backup: true,
        demanding: true,
        decoding: false,
        bytesPerSecond: 128 << 10,
      ),
      CinemaOriginalStartupTimeout.insufficientSupply,
    );
    expect(
      decision(
        backup: true,
        demanding: false,
        decoding: false,
        bytesPerSecond: 128 << 10,
      ),
      isNull,
    );
    expect(
      decision(
        backup: false,
        demanding: true,
        decoding: false,
        bytesPerSecond: 128 << 10,
      ),
      isNull,
    );
    expect(
      decision(
        backup: true,
        demanding: true,
        decoding: true,
        bytesPerSecond: 128 << 10,
      ),
      isNull,
    );
    expect(
      decision(
        backup: true,
        demanding: true,
        decoding: false,
        bytesPerSecond: 1 << 20,
      ),
      isNull,
    );
  });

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
