import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_mac_caption_guard.dart';

void main() {
  test('video-only padded BGRA is sampled from the bottom at bounded size', () {
    const width = 3840, height = 2160, stride = width * 4 + 64;
    final pixels = Uint8List(stride * height);
    for (int y = 1440; y < height; y++) {
      pixels.fillRange(y * stride, y * stride + width * 4, 90);
    }
    final band = cinemaCaptionBand(pixels, width, height)!;
    expect(band['width'], 1280);
    expect(band['height'], 240);
    final gray = band['pixels'] as Uint8List;
    expect(gray.every((p) => p == 90), isTrue);
    expect(cinemaCaptionBand(Uint8List(1), width, height), isNull);
    final hd = cinemaCaptionBand(Uint8List(1920 * 1080 * 4), 1920, 1080)!;
    expect(hd['width'], 1280);
    expect(hd['height'], 240);
  });

  late CinemaMacCaptionGuard guard;
  late Future<CinemaCaptionMark?> Function() read;
  late int requests, masked;
  late double reserved;
  late bool current;
  setUp(() {
    requests = masked = 0;
    reserved = 0;
    current = true;
    read = () async => (id: requests, y: .39, pair: true);
    guard = CinemaMacCaptionGuard(() {
      requests++;
      return read();
    }, reserve: (value) => reserved = value);
  });
  tearDown(() => guard.close());
  Future<void> tick(int second, {bool dialogue = true}) async {
    guard.tick(
      Duration(seconds: second),
      dialogue: dialogue,
      current: () => current,
      confirmed: () => masked++,
    );
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'defers until actual dialogue, recovers from busy surface and stops',
    () async {
      for (var i = 0; i < 145; i++) {
        await tick(i, dialogue: false);
      }
      expect(requests, 0);
      read = () async => throw StateError('surface rebuilding');
      await tick(145);
      read = () async => (id: requests, y: .43, pair: true);
      await tick(147);
      await tick(147);
      expect(masked, 0);
      expect(reserved, greaterThan(.16));
      await tick(150);
      expect(reserved, 0);
      await tick(155);
      expect(masked, 1);
      expect(requests, 3);
    },
  );

  test(
    'logo, same line, unrelated locations and empty opening are insufficient',
    () async {
      read = () async => (id: 2, y: .29, pair: true);
      await tick(1);
      await tick(3);
      read = () async => (id: 3, y: .75, pair: true);
      await tick(5);
      expect(masked, 0);
      read = () async => null;
      for (int i = 6; i < 540; i++) {
        await tick(i);
      }
      expect(requests, lessThan(23));
      expect(masked, 0);
    },
  );

  test(
    'seek, manual changes, and close invalidate in-flight evidence',
    () async {
      await tick(60);
      final copy = Completer<CinemaCaptionMark?>();
      read = () => copy.future;
      await tick(62);
      await tick(22);
      copy.complete((id: 4, y: .39, pair: true));
      await Future<void>.delayed(Duration.zero);
      await tick(24);
      expect(masked, 0);
      current = false;
      await tick(27);
      expect(requests, 3);
      current = true;
      final pending = Completer<CinemaCaptionMark?>();
      read = () => pending.future;
      await tick(29);
      guard.close();
      pending.complete((id: 8, y: .39, pair: true));
      await tick(31);
      expect(masked, 0);
    },
  );

  test('single row Chinese needs three different aligned cues', () async {
    read = () async => (id: requests, y: .4, pair: false);
    await tick(0);
    await tick(2);
    expect(masked, 0);
    await tick(4);
    expect(masked, 1);
  });
}
