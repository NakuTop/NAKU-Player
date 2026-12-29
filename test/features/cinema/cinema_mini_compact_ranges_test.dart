import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_prefetch.dart';

void main() {
  test(
    'only sustained fast Mini payload crosses the small-block seek window',
    () async {
      const end = 24 << 20;
      final profile = CinemaMiniRangeProfile();
      final spans = <(int, int)>[];
      final source = CinemaCloudPrefetch(
        miniProfile: profile,
        adaptiveLead: true,
        mediaRead: true,
        cancelled: () => false,
        playing: () => true,
        targetBytesPerSecond: 1 << 20,
        warmCapacity: 8,
        horizon: () => end,
        fetch: (a, b) async* {
          spans.add((a, b - a));
          yield Uint8List(b - a);
        },
      );
      final total = await source
          .read(0, end)
          .fold<int>(0, (n, b) => n + b.length);
      expect(total, end);
      expect(profile.compact, isFalse);
      expect(spans.first.$2, 4 << 10);
      expect(spans.every((r) => r.$2 <= 512 << 10), isTrue);
      expect(spans.where((r) => r.$2 > 256 << 10).first.$1,
          greaterThanOrEqualTo(4 << 20));
      expect(
        spans.where((r) => r.$2 > 64 << 10).first.$1,
        greaterThanOrEqualTo(4 << 20),
      );
      expect(spans.length, lessThan(280));
    },
  );

  test('a paced tail is learned once, not on every cold Mini seek', () async {
    final profile = CinemaMiniRangeProfile();
    var active = 0, peak = 0;
    for (final start in [0, 197 << 20, 83 << 20]) {
      final end = start + (3 << 20) + 83;
      final ranges = <int>[];
      final source = CinemaCloudPrefetch(
        miniProfile: profile,
        adaptiveLead: true,
        mediaRead: true,
        targetBytesPerSecond: 4330000,
        cancelled: () => false,
        playing: () => true,
        warmCapacity: 48,
        horizon: () => end,
        fetch: (a, b) async* {
          peak = max(peak, ++active);
          ranges.add(b - a);
          try {
            final initial = min(7085, b - a);
            await Future<void>.delayed(Duration(milliseconds: (a % 7) + 2));
            yield Uint8List(initial)..fillRange(0, initial, a % 251);
            if (a + initial < b) {
              await Future<void>.delayed(const Duration(milliseconds: 260));
              yield Uint8List(b - a - initial)
                ..fillRange(0, b - a - initial, (a + initial) % 251);
            }
          } finally {
            active--;
          }
        },
      );
      var at = start;
      await for (final bytes in source.read(start, end)) {
        expect(bytes.first, at % 251);
        at += bytes.length;
      }
      expect(at, end);
      expect(profile.compact, isTrue);
      expect(active, 0);
      if (start == 0) {
        expect(ranges.where((n) => n > 6144).length, inInclusiveRange(6, 8));
      } else {
        expect(ranges.every((n) => n <= 6144), isTrue);
      }
    }
    expect(peak, inInclusiveRange(49, 192));
  });

  test(
    'a measured slow Mini does not repeat the long probe ahead of a keyframe',
    () async {
      const end = 5 << 20;
      final profile = CinemaMiniRangeProfile();
      final ranges = <int>[];
      var delayed = 0;
      final reader = CinemaCloudPrefetch(
        miniProfile: profile,
        fastStart: true,
        adaptiveLead: true,
        mediaRead: true,
        cancelled: () => false,
        playing: () => true,
        targetBytesPerSecond: 4 << 20,
        warmCapacity: 80,
        horizon: () => end,
        fetch: (a, b) async* {
          final length = b - a;
          ranges.add(length);
          if (length > 4096) {
            delayed++;
            yield Uint8List(4096);
            await Future<void>.delayed(const Duration(milliseconds: 325));
            yield Uint8List(length - 4096);
          } else {
            yield Uint8List(length);
          }
        },
      );
      expect(
        await reader.read(0, end).fold<int>(0, (n, b) => n + b.length),
        end,
      );
      expect(delayed, greaterThanOrEqualTo(128));
      expect(ranges.every((n) => n <= 5120), isTrue);
      expect(ranges.skip(ranges.length - 80).every((n) => n <= 4096), isTrue);
    },
  );

  test(
    'fast single and multi-packet responses leave the small window',
    () async {
      for (final split in [false, true]) {
        final profile = CinemaMiniRangeProfile();
        var requests = 0;
        const end = 6 << 20;
        final reader = CinemaCloudPrefetch(
          miniProfile: profile,
          adaptiveLead: true,
          mediaRead: true,
          cancelled: () => false,
          playing: () => true,
          warmCapacity: 24,
          horizon: () => end,
          fetch: (a, b) async* {
            ++requests;
            if (split && b - a > 4096) {
              yield Uint8List(4096);
              a += 4096;
            }
            yield Uint8List(b - a);
          },
        );
        expect(
          await reader.read(0, end).fold<int>(0, (n, b) => n + b.length),
          end,
        );
        expect(profile.compact, isFalse);
        expect(requests, lessThan(200));
      }
    },
  );

  test(
    'standby, metadata and non-Mini reads stay on their own budgets',
    () async {
      for (final (mini, media, active) in [
        (false, true, true),
        (true, false, true),
        (true, true, false),
      ]) {
        final profile = CinemaMiniRangeProfile();
        var first = 0;
        final reader = CinemaCloudPrefetch(
          miniProfile: profile,
          adaptiveLead: mini,
          mediaRead: media,
          cancelled: () => false,
          playing: () => active,
          horizon: () => 1 << 20,
          fetch: (a, b) async* {
            if (a == 0) first = b;
            yield Uint8List(b - a);
          },
        );
        await reader.read(0, 1 << 20).drain<void>();
        expect(first, 32 << 10);
        expect(profile.compact, isFalse);
      }
    },
  );
}
