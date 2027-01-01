import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_prefetch.dart';

void main() {
  test('Mini cancels the consumer while the remote request is still blocked', () async {
    final entered = Completer<void>(), release = Completer<void>();
    final stream = CinemaCloudPrefetch(
      adaptiveLead: true,
      mediaRead: true,
      miniProfile: CinemaMiniRangeProfile(),
      playing: () => true,
      cancelled: () => false,
      horizon: () => 1 << 20,
      fetch: (a, b) async* {
        if (!entered.isCompleted) entered.complete();
        await release.future;
        yield Uint8List(b - a);
      },
    );
    final request = stream.read(0, 1 << 20).toList();
    await entered.future.timeout(const Duration(seconds: 1));
    try {
      stream.cancel();
      stream.cancel();
      expect(await request.timeout(const Duration(seconds: 1)), isEmpty);
    } finally {
      release.complete();
    }
  });

  test('Mini divides active dispatch fairly and restores the only reader', () async {
    Future<List<int>> measure(int readers) async {
      const length = 1 << 20;
      final start = Completer<void>(), release = Completer<void>();
      final counts = List.filled(readers, 0), peaks = List.filled(readers, 0);
      Future<void> run(int index) async {
        final stream = CinemaCloudPrefetch(
          adaptiveLead: true,
          mediaRead: true,
          miniProfile: CinemaMiniRangeProfile(),
          fastStart: true,
          warmCapacity: 192,
          playing: () => true,
          cancelled: () => false,
          horizon: () => length,
          fetch: (a, b) async* {
            counts[index]++;
            peaks[index] = max(peaks[index], counts[index]);
            try {
              if (counts.every((n) => n > 0) && !start.isCompleted) start.complete();
              await start.future;
              yield Uint8List(1);
              await release.future;
              yield Uint8List(b - a - 1);
            } finally {
              counts[index]--;
            }
          },
        );
        await stream.read(0, length).drain<void>();
      }
      final tasks = Future.wait(List.generate(readers, run));
      await start.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      final initial = peaks.toList();
      release.complete();
      await tasks;
      expect(counts, everyElement(0));
      return initial;
    }

    expect(await measure(2), [128, 128]);
    expect(await measure(1), [192]);
  });

  group('Mini paced range feedback', () {
    late CinemaMiniRangeFeedback feedback;
    setUp(() => feedback = CinemaMiniRangeFeedback());
    int? sample(int cap, double delivered, double received, {bool busy = true}) =>
        feedback.step(limit: cap, target: 3300, delivered: delivered,
            incoming: received, saturated: busy);

    test('a slow plateau needs two full measurements and a real gain', () {
      expect(sample(67, 1650, 1640), isNull);
      expect(sample(67, 1750, 1780), 99);
      expect(feedback.confirmed(99), 67);
      expect(sample(99, 2440, 2540), isNull);
      expect(feedback.confirmed(99), 99);
      // The two consecutive rates average 2500, so 99 * 3300 / 2500.
      expect(sample(99, 2560, 2590), 131);
      expect(sample(131, 3380, 3380), isNull);
      expect(sample(131, 3600, 3590), isNull);
    });
    test('a flat shared link is rolled back and cooled down', () {
      expect(sample(64, 1100, 1130), isNull);
      expect(sample(64, 1150, 1140), 96);
      expect(sample(96, 1151, 1150), isNull);
      expect(sample(96, 1149, 1151), 64);
      expect(feedback.confirmed(64), 64);
      for (var i = 0; i < 5; i++) {
        expect(sample(64, 1149, 1151), isNull);
      }
    });
    test('a blocked head, pause, collapse or burst never widens the window', () {
      for (var i = 0; i < 4; i++) {
        expect(sample(64, 1100, 1800), isNull);
        expect(sample(64, 1800, 1040), isNull);
        expect(sample(64, 1400, 1400, busy: false), isNull);
        expect(sample(64, 1700, 1700), isNull);
        expect(sample(64, 750, 700), isNull);
      }
    });
    test('adjacent out-of-phase deliveries still reveal a slow link', () {
      // A contiguous block is often delivered in the next sampling window.
      expect(sample(67, 700, 940), isNull);
      expect(sample(67, 1110, 929), 99);
      expect(feedback.confirmed(99), 67);
      expect(sample(99, 840, 1300), isNull);
      expect(feedback.confirmed(99), 67);
      expect(sample(99, 1420, 1300), isNull);
      expect(feedback.confirmed(99), 99);
    });
    test('all incoming data with no new contiguous bytes aborts a trial', () {
      expect(sample(67, 980, 1000), isNull);
      expect(sample(67, 1020, 1010), 99);
      expect(sample(99, 0, 2500), 67);
      expect(feedback.confirmed(67), 67);
    });
    test('the paced ceiling stays bounded even far below target', () {
      expect(sample(180, 200, 200), isNull);
      expect(sample(180, 200, 200), 192);
      expect(sample(192, 250, 250), isNull);
      expect(sample(192, 250, 250), isNull);
    });
    test('Mini trials near playback speed stay within the existing host budget', () {
      // A 20.5 Mbps file needs ~2.56 MB/s, the scheduling target includes 30% headroom.
      int? read(int n, int bytes, {bool busy = true}) => feedback.step(
        limit: n, target: 3330500, delivered: bytes.toDouble(),
        incoming: bytes.toDouble(), saturated: busy,
      );
      expect(read(192, 1950000), isNull);
      expect(read(192, 1950000, busy: false), isNull);
      expect(read(192, 1950000), isNull);
      expect(read(192, 1950000), 224);
      expect(feedback.confirmed(224), 192);
      expect(read(224, 2275000), isNull);
      expect(feedback.confirmed(224), 224);
      expect(read(224, 2275000), 256);
      expect(read(256, 2620000), isNull);
      expect(feedback.confirmed(256), 256);
      expect(read(256, 2620000), isNull);
      expect(read(256, 2620000), isNull);
    });
    test('Mini never keeps an extra window on a flat or stalled link', () {
      int? read(int n, int rate) => feedback.step(
        limit: n, target: 3330500, delivered: rate.toDouble(),
        incoming: rate.toDouble(), saturated: true,
      );
      for (var i = 0; i < 5; i++) {
        expect(read(192, 850000), isNull);
      }
      expect(read(192, 2110000), isNull);
      expect(read(192, 2110000), 224);
      expect(read(224, 2110000), isNull);
      expect(read(224, 2110000), 192);
      for (var i = 0; i < 12; i++) {
        expect(read(192, 2110000), isNull);
      }
    });
  });

  test('Mini learns a paced link after actual payload on six distinct ranges', () async {
    // First replies are immediate. Only the second packet of each request
    // is slow. A delayed first packet alone must never enable the profile.
    const length = 6 << 20;
    for (final paced in [false, true]) {
      var running = 0, peak = 0, requests = 0, delivered = 0;
      final ranges = <(int, int)>[];
      final transfer = CinemaCloudPrefetch(
        playing: () => true,
        cancelled: () => false,
        adaptiveLead: true,
        mediaRead: true,
        targetBytesPerSecond: 2535000,
        warmCapacity: 39,
        horizon: () => length,
        fetch: (a, b) async* {
          final order = ++requests;
          ranges.add((a, b));
          peak = max(peak, ++running);
          try {
            if (!paced || order > 39) {
              await Future<void>.delayed(Duration(milliseconds: !paced && order <= 8 ? 230 : 3));
              yield Uint8List(b - a);
            } else {
              yield Uint8List(4096);
              await Future<void>.delayed(const Duration(milliseconds: 260));
              yield Uint8List(8192);
              await Future<void>.delayed(const Duration(milliseconds: 25));
              yield Uint8List(b - a - 12288);
            }
          } finally {
            running--;
          }
        },
      );
      await for (final chunk in transfer.read(0, length)) {
        delivered += chunk.length;
      }
      expect(delivered, length);
      expect(peak, paced ? inInclusiveRange(65, 71) : lessThanOrEqualTo(39));
      expect(running, 0);
      var pos = 0;
      for (final range in ranges) {
        expect(range.$1, pos);
        pos = range.$2;
      }
      expect(pos, length);
    }
  });

  test('Mini re-evaluates slow ranges after a cached fast prefix', () async {
    const fast = 3 << 20, length = 12 << 20;
    var peak = 0, active = 0, delivered = 0, largest = 0;
    final reader = CinemaCloudPrefetch(
      playing: () => true,
      cancelled: () => false,
      adaptiveLead: true,
      mediaRead: true,
      targetBytesPerSecond: 3330500,
      warmCapacity: 48,
      horizon: () => length,
      fetch: (start, end) async* {
        peak = max(peak, ++active);
        try {
          if (start >= fast) {
            largest = max(largest, end - start);
            yield Uint8List(4096);
            await Future<void>.delayed(const Duration(milliseconds: 190));
            yield Uint8List(8192);
            yield Uint8List(end - start - 12288);
          } else {
            for (var i = start; i < end; i += 4096) {
              yield Uint8List(min(4096, end - i));
            }
          }
        } finally {
          active--;
        }
      },
    );
    await for (final chunk in reader.read(0, length)) {
      delivered += chunk.length;
    }
    expect(delivered, length);
    expect(largest, lessThanOrEqualTo(64 << 10));
    expect(peak, greaterThan(48));
    expect(active, 0);
  });

  test('Mini retries the head when no lanes were free at its first timeout', () async {
    final blocked = Completer<void>();
    addTearDown(() { if (!blocked.isCompleted) blocked.complete(); });
    const size = 2 << 20;
    int head = 0, running = 0, peak = 0;
    final reader = CinemaCloudPrefetch(
      adaptiveLead: true, mediaRead: true, playing: () => true,
      canRepairGap: () => true, gapTimeout: const Duration(milliseconds: 10),
      horizon: () => size, cancelled: () => false,
      fetch: (a,b) async* {
        peak = max(peak, ++running);
        try {
          if (a == 0 && ++head == 1) {
            await blocked.future;
          } else if (a != 0 && a < 512 << 10) {
            await Future<void>.delayed(const Duration(milliseconds: 55));
          }
          yield Uint8List(b-a)..fillRange(0,b-a,19);
        } finally { running--; }
      },
    );
    int count = 0;
    await for (final part in reader.read(0,size).timeout(const Duration(seconds: 2))) {
      expect(part.every((b) => b == 19),isTrue);
      count += part.length;
    }
    expect(count,size);
    expect(head,2);
    expect(peak,lessThanOrEqualTo(8));
  });

  for (final slow in [false, true]) {
    test('Mini startup uses short lead only for measured slow media, slow=$slow', () async {
      const length = 4 << 20;
      final ranges = <(int, int)>[];
      final stream = CinemaCloudPrefetch(
        playing: () => true,
        cancelled: () => false,
        fastStart: slow,
        adaptiveLead: true,
        mediaRead: true,
        targetBytesPerSecond: 2535000,
        warmCapacity: slow ? 78 : 39,
        horizon: () => length,
        fetch: (a, b) async* {
          ranges.add((a, b));
          yield Uint8List(b - a);
        },
      );
      var bytes = 0;
      await for (final part in stream.read(0, length)) {
        bytes += part.length;
      }
      expect(ranges.first, (0, slow ? 16 << 10 : 32 << 10));
      expect(bytes, length);
      var next = 0;
      for (final range in ranges) {
        expect(range.$1, next);
        next = range.$2;
      }
      expect(next, length);
    });
  }

  test(
    'manual warm-up expands on valid data without waiting for EOF',
    () async {
      const start = 591, end = start + (8 << 20);
      final hold = Completer<void>();
      final ready = Completer<void>();
      final ranges = <(int, int)>[];
      var stopped = false;
      final task = CinemaCloudPrefetch(
        horizon: () => end,
        warmCapacity: 96,
        fastStart: true,
        playing: () => true,
        cancelled: () => stopped,
        fetch: (a, b) async* {
          ranges.add((a, b));
          final ordinal = ranges.length;
          if (ordinal == 96) ready.complete();
          if (ordinal <= 8) yield Uint8List(1);
          await hold.future;
          yield Uint8List(b - a - (ordinal <= 8 ? 1 : 0));
        },
      );
      var delivered = 0;
      final read = task.read(start, end).forEach((v) => delivered += v.length);
      try {
        await ready.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);
        expect(ranges.length, 96);
        expect(delivered, 1);
        var next = start;
        for (final (a, b) in ranges) {
          expect(a, next);
          expect(b, lessThanOrEqualTo(end));
          next = b;
        }
      } finally {
        stopped = true;
        hold.complete();
        await read;
      }
      expect(ranges.length, 96);
    },
  );

  test(
    'a delayed first slice does not idle workers or reorder bytes',
    () async {
      final data = Uint8List.fromList(
        List.generate(7 * (1 << 20) + 17, (i) => i % 251),
      );
      final release = Completer<void>();
      final ready = Completer<void>();
      final calls = <(int, int)>[];
      int active = 0, peak = 0;
      final task = CinemaCloudPrefetch(
        horizon: () => data.length,
        cancelled: () => false,
        playing: () => true,
        fetch: (a, b) async* {
          active++;
          peak = max(peak, active);
          calls.add((a, b));
          if (calls.length == 12) ready.complete();
          if (a == 0) {
            yield Uint8List.sublistView(data, a, 13);
            await release.future;
            a = 13;
          }
          await Future<void>.delayed(Duration.zero);
          yield Uint8List.sublistView(data, a, b);
          active--;
        },
      );
      final received = BytesBuilder(copy: false);
      final done = task.read(0, data.length).forEach(received.add);
      await ready.future.timeout(const Duration(seconds: 2));
      expect(received.length, 13);
      expect(
        calls.last.$2,
        lessThanOrEqualTo(CinemaCloudPrefetch.maxAhead + 13),
      );
      expect(peak, lessThanOrEqualTo(CinemaCloudPrefetch.maxConnections));
      release.complete();
      await done.timeout(const Duration(seconds: 5));
      expect(listEquals(received.takeBytes(), data), isTrue);
      var next = 0;
      for (final (a, b) in calls) {
        expect(a, next);
        next = b;
      }
      expect(next, data.length);
      expect(active, 0);
    },
  );

  for (final oversized in [true, false]) {
    test(
      'never bridge a bad slice with later data, oversized=$oversized',
      () async {
        final task = CinemaCloudPrefetch(
          horizon: () => 8 << 20,
          cancelled: () => false,
          playing: () => false,
          fetch: (a, b) async* {
            if (a == 0) {
              await Future<void>.delayed(const Duration(milliseconds: 15));
            }
            yield Uint8List(b - a + (a == 32768 ? (oversized ? 1 : -1) : 0));
          },
        );
        var read = 0;
        await expectLater(
          task.read(0, 8 << 20).forEach((v) => read += v.length),
          throwsFormatException,
        );
        expect(read, lessThan(65536));
      },
    );
  }

  test('a new playback horizon resumes the exact end of the standby', () async {
    const start = 1301, edge = start + 6 * 1048576, end = edge + 4321087;
    var until = edge;
    var planned = start;
    var read = start;
    final task = CinemaCloudPrefetch(
      horizon: () => until,
      cancelled: () => false,
      playing: () => until == end,
      fetch: (a, b) async* {
        expect(a, planned);
        expect(b, lessThanOrEqualTo(until));
        planned = b;
        yield Uint8List(b - a);
      },
    );
    await for (final piece in task.read(start, end)) {
      read += piece.length;
      if (read == edge) until = end;
    }
    expect(read, end);
    expect(planned, end);
  });
  test(
    'a fresh media seek starts small and grows again on a fast origin',
    () async {
      final sizes = <int>[];
      const end = 10 << 20;
      final reader = CinemaCloudPrefetch(
        horizon: () => end,
        cancelled: () => false,
        playing: () => true,
        fastStart: true,
        mediaRead: true,
        warmCapacity: 16,
        fetch: (a, b) async* {
          sizes.add(b - a);
          yield Uint8List(b - a);
        },
      );
      final total = await reader
          .read(0, end)
          .fold<int>(0, (n, b) => n + b.length);
      expect(total, end);
      expect(sizes.first, 8 << 10);
      expect(sizes.reduce(max), greaterThanOrEqualTo(128 << 10));
    },
  );

  test(
    'high demand keeps the short seek window until supply is measured',
    () async {
      for (final demand in [3, 5]) {
        const end = 6 << 20;
        final sizes = <int>[];
        final reader = CinemaCloudPrefetch(
          targetBytesPerSecond: demand << 20,
          fastStart: true,
          mediaRead: true,
          warmCapacity: 192,
          horizon: () => end,
          cancelled: () => false,
          playing: () => true,
          fetch: (a, b) async* {
            if (a >= 4 << 20) sizes.add(b - a);
            // Keep the first responses slower than the fast-origin threshold.
            await Future<void>.delayed(const Duration(milliseconds: 80));
            yield Uint8List(b - a);
          },
        );
        final total = await reader
            .read(0, end)
            .fold<int>(0, (n, bytes) => n + bytes.length);
        expect(total, end);
        expect(sizes.first, (demand == 5 ? 8 : 16) << 10);
      }
    },
  );

  test(
    'one late short range keeps other media lanes busy without increasing sockets',
    () async {
      const length = 16 << 20;
      const warm = 192;
      final stalled = Completer<void>();
      final filled = Completer<void>();
      var active = 0, peak = 0, maxEnd = 0, cancelled = false;
      final task = CinemaCloudPrefetch(
        horizon: () => length,
        cancelled: () => cancelled,
        playing: () => true,
        warmCapacity: warm,
        fastStart: true,
        mediaRead: true,
        fetch: (a, b) async* {
          active++;
          peak = max(active, peak);
          maxEnd = max(maxEnd, b);
          if (a == 0) {
            await stalled.future;
          } else {
            if (b > 2 * warm * 8192 && !filled.isCompleted) filled.complete();
            await Future<void>.delayed(const Duration(milliseconds: 72));
          }
          active--;
          yield Uint8List(b - a);
        },
      );
      var delivered = 0;
      final read = task
          .read(0, length)
          .forEach((bytes) => delivered += bytes.length);
      try {
        await filled.future.timeout(const Duration(seconds: 3));
        expect(delivered, 0);
        expect(peak, lessThanOrEqualTo(warm));
        expect(maxEnd, lessThanOrEqualTo(4 * warm * 8192));
      } finally {
        cancelled = true;
        stalled.complete();
        await read;
      }
    },
  );

  test('cancelled seek cannot dispatch additional requests', () async {
    var calls = 0, stop = false;
    final gate = Completer<void>();
    final task = CinemaCloudPrefetch(
      horizon: () => 24 << 20,
      cancelled: () => stop,
      playing: () => true,
      fetch: (a, b) async* {
        calls++;
        if (a != 0) await gate.future;
        yield Uint8List(b - a);
      },
    );
    final seen = Completer<int>();
    await for (final _ in task.read(0, 24 << 20)) {
      stop = true;
      seen.complete(calls);
      gate.complete();
    }
    await Future<void>.delayed(Duration.zero);
    expect(calls, await seen.future);
    expect(calls, lessThanOrEqualTo(CinemaCloudPrefetch.maxConnections));
  });

  test(
    'a short requested interval wins over the wider playback horizon',
    () async {
      const start = 312, end = start + 257190;
      final intervals = <(int, int)>[];
      final task = CinemaCloudPrefetch(
        horizon: () => 8 << 20,
        cancelled: () => false,
        playing: () => true,
        fetch: (a, b) async* {
          intervals.add((a, b));
          yield Uint8List(b - a);
        },
      );
      final count = await task
          .read(start, end)
          .fold<int>(0, (n, data) => n + data.length);
      expect(count, end - start);
      expect(intervals.last.$2, end);
    },
  );

  test('a trailing error cannot mark the last block complete', () async {
    final task = CinemaCloudPrefetch(
      horizon: () => 32768,
      cancelled: () => false,
      playing: () => true,
      fetch: (a, b) async* {
        yield Uint8List(b - a);
        await Future<void>.delayed(Duration.zero);
        yield Uint8List(1);
      },
    );
    var bytes = 0;
    await expectLater(
      task.read(0, 32768).forEach((v) => bytes += v.length),
      throwsFormatException,
    );
    expect(bytes, lessThan(32768));
  });

  test(
    'a warm reader keeps standby probes bounded even after a fast seek',
    () async {
      const limit = 12 << 20;
      var active = 0, peak = 0;
      final task = CinemaCloudPrefetch(
        horizon: () => limit,
        cancelled: () => false,
        playing: () => false,
        warmCapacity: CinemaCloudPrefetch.maxConnections,
        fetch: (a, b) async* {
          active++;
          peak = max(peak, active);
          await Future<void>.delayed(Duration.zero);
          yield Uint8List(b - a);
          active--;
        },
      );
      await task.read(0, limit).drain<void>();
      expect(peak, lessThanOrEqualTo(6));
      expect(active, 0);
    },
  );

  test(
    'seek restores capacity on valid out-of-order replies before the first range finishes',
    () async {
      const length = 8 << 20;
      final gate = Completer<void>();
      final seen = Completer<void>();
      var active = 0, peak = 0, stop = false, calls = 0;
      final task = CinemaCloudPrefetch(
        horizon: () => length,
        warmCapacity: 96,
        playing: () => true,
        cancelled: () => stop,
        fetch: (a, b) async* {
          active++;
          peak = max(peak, active);
          if (active == 96 && !seen.isCompleted) seen.complete();
          if (++calls > 8 || a == 0) await gate.future;
          yield Uint8List(b - a);
          active--;
        },
      );
      var delivered = 0;
      final reader = task.read(0, length).forEach((v) => delivered += v.length);
      try {
        await seen.future.timeout(const Duration(seconds: 2));
        expect(peak, 96);
        expect(delivered, 0);
      } finally {
        stop = true;
        gate.complete();
        await reader;
      }
    },
  );
}
