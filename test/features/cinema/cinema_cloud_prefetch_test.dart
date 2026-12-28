import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_prefetch.dart';

void main() {
  test(
    'small busy groups earn startup capacity only after consecutive data',
    () {
      final window = CinemaCloudStartupWindow();
      bool group(int block, {int waiting = 512 << 10}) => window.delivered(
        contiguous: block * (128 << 10),
        elapsedMs: 500 * block,
        outstanding: waiting,
        target: 2 << 20,
      );
      expect(group(1), isFalse);
      expect(group(1), isFalse);
      expect(group(2, waiting: 2 << 20), isFalse);
      expect(group(3), isFalse);
      expect(group(4), isTrue);
      expect(group(5), isFalse);
    },
  );

  test('a fast or idle link cannot trigger extra startup lanes', () {
    for (final milliseconds in [200, 4000]) {
      final window = CinemaCloudStartupWindow();
      for (var i = 1; i <= 3; i++) {
        expect(
          window.delivered(
            contiguous: i * (256 << 10),
            elapsedMs: milliseconds * i,
            outstanding: 64 << 10,
            target: 1 << 20,
          ),
          isFalse,
        );
      }
    }
  });

  test(
    'an oversized saved capacity is bounded on seeking the same file',
    () async {
      final hold = Completer<void>();
      final ready = Completer<void>();
      var count = 0;
      var stopped = false;
      const end = 24 << 20;
      final reader = CinemaCloudPrefetch(
        horizon: () => end,
        warmCapacity: 192,
        verifiedCapacity: 192,
        fastStart: true,
        adaptiveLead: true,
        mediaRead: true,
        measuredRamp: true,
        playing: () => true,
        cancelled: () => stopped,
        fetch: (a, b) async* {
          if (++count == 80) ready.complete();
          yield Uint8List(1);
          await hold.future;
          yield Uint8List(b - a - 1);
        },
      );
      final task = reader.read(0, end).drain<void>();
      try {
        await ready.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);
        expect(count, 80);
      } finally {
        stopped = true;
        hold.complete();
        await task;
      }
    },
  );

  test('unconfirmed packets cannot fan out a direct media reader', () async {
    final hold = Completer<void>();
    final ready = Completer<void>();
    var count = 0;
    var stopped = false;
    const end = 16 << 20;
    final reader = CinemaCloudPrefetch(
      horizon: () => end,
      warmCapacity: 192,
      fastStart: true,
      adaptiveLead: true,
      mediaRead: true,
      measuredRamp: true,
      playing: () => true,
      cancelled: () => stopped,
      fetch: (a, b) async* {
        if (++count == 20) ready.complete();
        yield Uint8List(1);
        await hold.future;
        yield Uint8List(b - a - 1);
      },
    );
    final task = reader.read(0, end).drain<void>();
    try {
      await ready.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(count, 20);
    } finally {
      stopped = true;
      hold.complete();
      await task;
    }
  });

  test('catch-up behind a stalled segment cannot confirm a wider seek window', () {
    final feedback = CinemaCloudRangeFeedback();
    int? sample(int lanes, double read, double wire) => feedback.step(
      limit: lanes,
      target: 3000000,
      delivered: read,
      incoming: wire,
      saturated: true,
    );
    expect(sample(72, 810000, 900000), isNull);
    expect(sample(72, 810000, 900000), 104);
    expect(sample(104, 1500000, 900000), isNull);
    expect(feedback.confirmed(104), 72);
    expect(sample(104, 1020000, 910000), 72);
  });

  test('when both clocks improve a wider window is kept', () {
    final feedback = CinemaCloudRangeFeedback();
    int? sample(int lanes, double read, double wire) => feedback.step(
      limit: lanes,
      target: 3000000,
      delivered: read,
      incoming: wire,
      saturated: true,
    );
    expect(sample(72, 810000, 900000), isNull);
    expect(sample(72, 810000, 900000), 104);
    expect(sample(104, 1200000, 1300000), isNull);
    expect(feedback.confirmed(104), 104);
  });

  test('contiguous supply permits widening and a failed trial rolls back', () {
    final feedback = CinemaCloudRangeFeedback();
    int? sample(int n, double delivered, double arrival) => feedback.step(
      limit: n,
      target: 2000000,
      delivered: delivered,
      incoming: arrival,
      saturated: true,
    );
    expect(sample(20, 100000, 1000000), isNull);
    expect(sample(20, 750000, 750000), isNull);
    final trial = sample(20, 800000, 800000);
    expect(trial, greaterThan(20));
    expect(feedback.confirmed(trial!), 20);
    expect(sample(trial, 300000, 340000), 20);
    expect(sample(20, 740000, 740000), isNull);
  });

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
