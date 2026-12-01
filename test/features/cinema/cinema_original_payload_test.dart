import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

void main() {
  test('uses the structural Cluster offset and real Matroska duration', () {
    final prefix = Uint8List.fromList([
      0x1a,
      0x45,
      0xdf,
      0xa3,
      0x80,
      0x18,
      0x53,
      0x80,
      0x67,
      0xff,
      0x15,
      0x49,
      0xa9,
      0x66,
      0x87,
      0x44,
      0x89,
      0x84,
      0x46,
      0x1c,
      0x40,
      0x00,
      0x1f,
      0x43,
      0xb6,
      0x75,
      0x40,
      0x80,
      0xa3,
    ]);
    expect(cinemaOriginalPayload(prefix, 4000), (
      offset: 28,
      duration: const Duration(seconds: 10),
      mp4: false,
    ));
  });

  test('reads MP4 mdat offset and duration across partial media bytes', () {
    final bytes = Uint8List(64);
    final data = ByteData.sublistView(bytes);
    data
      ..setUint32(0, 16)
      ..setUint32(4, 0x66747970)
      ..setUint32(16, 36)
      ..setUint32(20, 0x6d6f6f76)
      ..setUint32(24, 28)
      ..setUint32(28, 0x6d766864)
      ..setUint32(44, 1000)
      ..setUint32(48, 12000)
      ..setUint32(52, 600)
      ..setUint32(56, 0x6d646174);
    expect(cinemaOriginalPayload(bytes, 652), (
      offset: 60,
      duration: const Duration(seconds: 12),
      mp4: true,
    ));
    expect(cinemaOriginalPayload(bytes, 80), isNull);
  });
}
