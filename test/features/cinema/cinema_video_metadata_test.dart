import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

Uint8List metadataBox(String type, List<int> body) {
  final bytes = Uint8List(body.length + 8);
  ByteData.sublistView(bytes).setUint32(0, bytes.length);
  bytes.setAll(4, type.codeUnits);
  bytes.setAll(8, body);
  return bytes;
}

Uint8List metadataMp4({
  int width = 1920,
  int height = 1080,
  String codec = 'avc1',
  List<int> children = const [],
}) {
  final entry = Uint8List(78);
  ByteData.sublistView(entry)
    ..setUint16(24, width)
    ..setUint16(26, height);
  var bytes = metadataBox('stsd', [
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
    ...metadataBox(codec, [...entry, ...children]),
  ]);
  for (final type in ['stbl', 'minf', 'mdia', 'trak', 'moov']) {
    bytes = metadataBox(type, bytes);
  }
  return bytes;
}

Uint8List hevcConfig(int level) => Uint8List.fromList([
  1,
  0x22,
  0x20,
  0,
  0,
  0,
  0x90,
  0,
  0,
  0,
  0,
  0,
  level,
  0xf0,
  0,
  0xfc,
  0xfd,
  0xfa,
  0xfa,
  0,
  0,
  0x0f,
  1,
  0xa7,
  0,
  1,
  0,
  3,
  0x4e,
  1,
  0x80,
]);

Uint8List hevcMkv(List<int> config, {String codec = 'V_MPEGH/ISO/HEVC'}) {
  List<int> tag(List<int> id, List<int> body) => [
    ...id,
    128 + body.length,
    ...body,
  ];
  final track = tag(
    [0xae],
    [
      ...tag([0x83], [1]),
      ...tag([0x63, 0xa2], config),
      ...tag([0x86], codec.codeUnits),
      ...tag(
        [0xe0],
        [
          ...tag([0xb0], [0x0f, 0]),
          ...tag([0xba], [0x08, 0x70]),
        ],
      ),
    ],
  );
  return Uint8List.fromList([
    ...tag([0x1a, 0x45, 0xdf, 0xa3], []),
    0x18,
    0x53,
    0x80,
    0x67,
    0xff,
    ...tag([0x16, 0x54, 0xae, 0x6b], track),
  ]);
}

Uint8List metadataTs() {
  // SPS from the project's self-generated 1280x720 native playback fixture.
  const hex = '6742c01fda014016ec0440000003004000000c03c60ca8';
  final sps = [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
  final bytes = Uint8List(188 * 3)..fillRange(0, 188 * 3, 255);
  for (var i = 0; i < 3; i++) {
    bytes.setAll(188 * i, [0x47, i == 0 ? 0x41 : 0x01, 0x00, 0x10 | i]);
  }
  bytes.setAll(4, [0, 0, 1, 0xe0, 0, 0, 0x80, 0, 0, 0, 0, 0, 1, ...sps]);
  return bytes;
}

Uint8List hevcTs({
  int layers = 0,
  int level = 120,
  int width = 3840,
  int height = 2160,
  int bottom = 0,
}) {
  // Controlled SPS prefix: 4:2:0, explicit sub-layer PTLs and conformance crop.
  var bits = '';
  void put(int value, int count) =>
      bits += value.toRadixString(2).padLeft(count, '0');
  void ue(int value) {
    final code = (value + 1).toRadixString(2);
    bits += '${'0' * (code.length - 1)}$code';
  }

  put(0, 4);
  put(layers, 3);
  put(1, 1);
  put(2, 8);
  put(0, 32);
  put(0, 32);
  put(0, 16);
  put(level, 8);
  for (var i = 0; i < layers; i++) {
    put(1, 1);
    put(1, 1);
  }
  if (layers > 0) put(0, (8 - layers) * 2);
  for (var i = 0; i < layers; i++) {
    put(1, 8);
    put(0, 32);
    put(0, 32);
    put(0, 16);
    put(90, 8);
  }
  ue(0);
  ue(1);
  ue(width);
  ue(height);
  put(bottom > 0 ? 1 : 0, 1);
  if (bottom > 0) {
    ue(0);
    ue(0);
    ue(0);
    ue(bottom);
  }
  put(1, 1);
  bits = bits.padRight((bits.length + 7) ~/ 8 * 8, '0');
  final nal = <int>[0x42, 1];
  var zeros = 0;
  for (var i = 0; i < bits.length; i += 8) {
    final byte = int.parse(bits.substring(i, i + 8), radix: 2);
    if (zeros >= 2 && byte <= 3) {
      nal.add(3);
      zeros = 0;
    }
    nal.add(byte);
    zeros = byte == 0 ? zeros + 1 : 0;
  }
  final ts = metadataTs();
  ts.fillRange(4, 188, 255);
  ts.setAll(4, [0, 0, 1, 0xe0, 0, 0, 0x80, 0, 0, 0, 0, 0, 1, ...nal]);
  return ts;
}

void main() {
  test('partial MP4 index trusts only a complete mvhd in the real file', () {
    final body = Uint8List(20);
    ByteData.sublistView(body)
      ..setUint32(12, 1000)
      ..setUint32(16, 600000);
    final header = metadataBox('moov', metadataBox('mvhd', body));
    ByteData.sublistView(header).setUint32(0, 28 << 20);
    expect(cinemaMp4IndexDuration(header), isNull);
    expect(cinemaMp4IndexDuration(header, remaining: 27 << 20), isNull);
    expect(cinemaMp4IndexDuration(header, remaining: 28 << 20),
        const Duration(minutes: 10));
    for (var i = 0; i < header.length; i++) {
      expect(cinemaMp4IndexDuration(Uint8List.sublistView(header, 0, i),
          remaining: 28 << 20), isNull);
    }
  });

  test('HEVC levels come only from the selected track configuration', () {
    final record = hevcConfig(183);
    final mkv = cinemaVideoMetadata(hevcMkv(record));
    expect((mkv?.width, mkv?.height, mkv?.hevcLevelIdc), (3840, 2160, 183));
    expect(
      cinemaVideoMetadata(
        hevcMkv(record, codec: 'V_MPEG4/ISO/AVC'),
      )?.hevcLevelIdc,
      isNull,
    );
    final box = metadataBox('hvcC', record);
    for (final sample in ['hvc1', 'hev1']) {
      final data = metadataMp4(
        codec: sample,
        children: [
          ...metadataBox('pasp', [0, 0, 0, 1, 0, 0, 0, 1]),
          ...box,
        ],
      );
      expect(cinemaVideoMetadata(data)?.hevcLevelIdc, 183);
      expect(
        cinemaVideoMetadata(
          metadataMp4(codec: sample, children: metadataBox('free', box)),
        )?.hevcLevelIdc,
        isNull,
      );
    }
    expect(
      cinemaVideoMetadata(metadataMp4(children: box))?.hevcLevelIdc,
      isNull,
    );
    expect(
      cinemaVideoMetadata(hevcTs(layers: 2, level: 186))?.hevcLevelIdc,
      186,
    );
    expect(cinemaVideoMetadata(hevcTs(level: 255))?.hevcLevelIdc, isNull);
  });

  test('missing or malformed hvcC preserves valid track dimensions', () {
    for (final config in [
      Uint8List(0),
      hevcConfig(183).sublist(0, 13),
      hevcConfig(183).sublist(0, 29),
      hevcConfig(183)..[0] = 2,
      hevcConfig(183)..[25] = 2,
      hevcConfig(0),
      hevcConfig(182),
      hevcConfig(255),
    ]) {
      for (final data in [
        hevcMkv(config),
        metadataMp4(codec: 'hev1', children: metadataBox('hvcC', config)),
      ]) {
        final metadata = cinemaVideoMetadata(data);
        expect(metadata?.codec, 'HEVC');
        expect(metadata?.hevcLevelIdc, isNull);
      }
    }
  });

  test('MP4 dimensions and codec come from the visual sample entry', () {
    for (final entry in {
      'avc1': 'H.264',
      'hvc1': 'HEVC',
      'av01': 'AV1',
      'vp09': 'VP9',
    }.entries) {
      final value = cinemaVideoMetadata(metadataMp4(codec: entry.key));
      expect(value?.width, 1920);
      expect(value?.height, 1080);
      expect(value?.codec, entry.value);
    }
  });
  test('MP4 tail scanning requires a complete moov structure', () {
    final tail = Uint8List.fromList([
      ...List.filled(1000, 99),
      ...metadataMp4(width: 1280, height: 720),
    ]);
    expect(cinemaVideoMetadata(tail), isNull);
    expect(cinemaVideoMetadata(tail, mp4Tail: true)?.height, 720);
    expect(
      cinemaVideoMetadata(
        Uint8List.sublistView(tail, 0, tail.length - 1),
        mp4Tail: true,
      ),
      isNull,
    );
  });
  test('TS video PES yields cropped H264 dimensions from real SPS', () {
    final value = cinemaVideoMetadata(metadataTs());
    expect(value?.width, 1280);
    expect(value?.height, 720);
    expect(value?.codec, 'H.264');
  });
  test(
    'HEVC TS reads sub-layer profiles and cropped dimensions before decoding',
    () {
      expect(cinemaVideoMetadata(hevcTs())?.height, 2160);
      final value = cinemaVideoMetadata(
        hevcTs(layers: 2, width: 1920, height: 1088, bottom: 4),
      );
      expect((value?.width, value?.height, value?.codec), (1920, 1080, 'HEVC'));
      expect(cinemaVideoMetadata(hevcTs(width: 20000)), isNull);
      expect(
        cinemaVideoMetadata(
          Uint8List.fromList([...Uint8List(512), ...metadataTs()]),
        )?.height,
        720,
      );
    },
  );
  test(
    'malformed, oversized and arbitrary data stays unknown without guessing',
    () {
      expect(cinemaVideoMetadata(metadataMp4(height: 0)), isNull);
      expect(cinemaVideoMetadata(metadataMp4(width: 20000)), isNull);
      for (var length = 0; length < 300; length++) {
        expect(
          () => cinemaVideoMetadata(
            Uint8List.fromList(List.generate(length, (i) => (i * 29) % 256)),
          ),
          returnsNormally,
        );
      }
      final bytes = metadataTs();
      bytes[7] = 0x40; // Break the PES start prefix.
      expect(cinemaVideoMetadata(bytes), isNull);
    },
  );
}
