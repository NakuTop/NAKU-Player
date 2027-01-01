import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_mini_reserve.dart';

void main() {
  test(
    'Mini reserve refuses low or unknown space without discarding RAM',
    () async {
      for (final free in [-1, 2 << 30, null]) {
        final cache = CinemaMiniReserve(
          () async => free ?? (throw Exception()),
          64,
          128,
        );
        expect(await cache.store(Object(), Uint8List(64)), isNull);
        expect(cache.count, 0);
        expect(cache.full, isTrue);
        expect(cache.blockReason, free == null || free < 0 ? 'disk-unavailable' : 'disk-floor');
        expect(cache.canRecycle, isFalse);
        await cache.close();
      }
    },
  );

  test('A released slot cannot serve bytes to the previous reader', () async {
    final cache = CinemaMiniReserve(() async => 10 << 30, 128, 256);
    addTearDown(cache.close);
    final a = Object(), b = Object(), c = Object();
    final x = (await cache.store(a, Uint8List(128)..fillRange(0, 128, 7)))!;
    final y = (await cache.store(b, Uint8List(128)..fillRange(0, 128, 9)))!;
    expect(await cache.store(c, Uint8List(128)), isNull);
    expect(cache.full, isTrue);
    expect(cache.blockReason, 'disk-limit');
    expect(cache.owns(x, a), isTrue);
    final reads = await Future.wait([cache.load(x, a), cache.load(y, b)]);
    expect(reads.first, everyElement(7));
    expect(reads.last, everyElement(9));
    cache.release(x, a);
    expect(await cache.store(c, Uint8List(128)), x);
    expect(cache.owns(x, a), isFalse);
    expect(cache.owns(x, c), isTrue);
    await expectLater(cache.load(x, a), throwsException);
    cache.release(x, a);
    expect(await cache.load(x, c), everyElement(0));
    expect(await cache.load(y, b), everyElement(9));
    await cache.close();
    expect(cache.count, 0);
    await expectLater(cache.load(y, b), throwsException);
  });

  test(
    'A seek can close an in-flight reservation before the first write',
    () async {
      final space = Completer<int>();
      final cache = CinemaMiniReserve(() => space.future, 64, 128);
      final write = cache.store(Object(), Uint8List(64));
      await Future<void>.delayed(Duration.zero);
      final closing = cache.close();
      space.complete(10 << 30);
      expect(await write, isNull);
      await closing;
      expect(cache.count, 0);
    },
  );
}
