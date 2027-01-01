import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'package:kazumi/features/cinema/mini/mini_output.dart';

import 'cinema_video_metadata_test.dart' show metadataBox, hevcConfig;

const limits = {
  'HEVC': [3840, 2160],
  'AVC': [1920, 1080],
  'rates': {
    'HEVC': {'hdRate': 60, 'uhdRate': 30, 'bitrate': 52428800},
    'AVC': {'hdRate': 60},
  },
  'hdr10': true,
  'hlg': true,
};

void main() {
  final tv = MiniOutputPolicy(limits);
  CinemaVideoMetadata uhd(double rate) =>
      CinemaVideoMetadata(3840, 2160, 'HEVC', frameRate: rate, bitDepth: 10);
  for (final pair in [
    (50.0, '25'),
    (60.0, '30'),
    (60000 / 1001, '30000/1001'),
    (48.0, '24'),
  ]) {
    test(
      'UHD ${pair.$1} is actually rate converted, never just relabelled',
      () {
        final source = uhd(pair.$1);
        final mode = tv.decide('direct', source);
        expect(mode, 'hevc');
        expect(tv.decide('remux', source), 'hevc');
        final plan = tv.encode(mode, source);
        expect(plan.filters(mode), ['-vf', 'fps=${pair.$2}']);
        expect(plan.tenBit, true);
        expect(plan.gop, (pair.$1).round());
        expect(tv.decide('direct', source, motion: true), 'hd');
        expect(
          tv.encode('hd', source).filters('hd').last,
          isNot(contains('fps=')),
        );
      },
    );
  }
  test('old clients and native frame rates remain unchanged', () {
    for (final fps in [24000 / 1001, 24.0, 25.0, 30000 / 1001, 30.0]) {
      expect(tv.decide('direct', uhd(fps)), 'direct');
      expect(tv.encode('hevc', uhd(fps)).filters('hevc'), isEmpty);
    }
    expect(
      MiniOutputPolicy({
        'HEVC': [3840, 2160],
      }).decide('direct', uhd(60)),
      'direct',
    );
    expect(
      MiniOutputPolicy({
        'rates': {
          'HEVC': {'uhdRate': 'bad'},
        },
      }).decide('direct', uhd(60)),
      'direct',
    );
    expect(tv.decide('direct', uhd(24), mbps: 60), 'hevc');
    expect(
      tv.decide(
        'direct',
        const CinemaVideoMetadata(1920, 1080, 'HEVC', frameRate: 60),
      ),
      'direct',
    );
    final different10 = MiniOutputPolicy({
      'rates': {
        'HEVC': {'uhdRate': 60, 'uhd10Rate': 30},
      },
    });
    expect(different10.decide('direct', uhd(60)), 'hevc');
    expect(
      different10.decide(
        'direct',
        const CinemaVideoMetadata(
          3840,
          2160,
          'HEVC',
          frameRate: 60,
          bitDepth: 8,
        ),
      ),
      'direct',
    );
  });
  test(
    'PQ and HLG require sink support and may not be reduced to generic AVC',
    () {
      final legacy = MiniOutputPolicy({'hdr10': false, 'hlg': false});
      for (final transfer in [16, 18]) {
        final hdr = CinemaVideoMetadata(
          3840,
          2160,
          'HEVC',
          frameRate: 60,
          transfer: transfer,
        );
        expect(legacy.acceptsTransfer(hdr), false);
        expect(tv.decide('direct', hdr, motion: true), 'hevc');
        expect(tv.encode('hevc', hdr).tenBit, true);
        expect(() => tv.encode('hd', hdr), throwsFormatException);
        expect(() => legacy.encode('hevc', hdr), throwsFormatException);
      }
      final dv = MiniOutputPolicy({'dolbyVision': true});
      const p5 = CinemaVideoMetadata(3840, 2160, 'HEVC', dvProfile: 5);
      expect(() => dv.encode('remux', p5), throwsFormatException);
      expect(() => dv.encode('hevc', p5), throwsFormatException);
    },
  );
  test('prefer original audio, then explicit language, exclude commentary', () {
    const source = CinemaVideoMetadata(
      3840,
      2160,
      'HEVC',
      audio: [
        (
          index: 0,
          codec: 'A_AC3',
          language: 'eng',
          channels: 6,
          original: false,
          primary: true,
          commentary: true,
        ),
        (
          index: 1,
          codec: 'A_AC3',
          language: 'eng',
          channels: 6,
          original: false,
          primary: false,
          commentary: false,
        ),
        (
          index: 2,
          codec: 'A_AAC',
          language: 'jpn',
          channels: 2,
          original: true,
          primary: false,
          commentary: false,
        ),
      ],
    );
    expect(tv.encode('remux', source).audio, 2);
    expect(tv.encode('remux', source).copyAudio, true);
    for (final channels in [2, 6]) {
      final plan = MiniOutputPolicy({
        'audioLanguage': 'en',
        'channels': channels,
      }).encode('hevc', source);
      expect(plan.audio, 1);
      expect(plan.copyAudio, false);
      expect(plan.channels, channels);
    }
  });
  test(
    'capabilities sent to Mini contain no device or network identity',
    () async {
      final env = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {
          'key': 'private',
          'proxyHost': 'private',
          'audioOutputs': [
            {
              'channelCounts': [2, 6],
            },
            {
              'channelCounts': [2],
            },
          ],
          'decoderCapabilities': [
            {
              'codec': 'HEVC',
              'maxWidth': 3840,
              'maxHeight': 2160,
              'uhdRate': 30,
              'hdRate': 60,
              'serial': 'private',
            },
          ],
          'displayCapabilities': {'known': true, 'hdr10': true, 'hlg': false},
        },
      );
      await env.refresh();
      expect(env.playbackLimits.toString(), isNot(contains('private')));
      expect(env.playbackLimits['channels'], 2);
      expect(
        MiniOutputPolicy(env.playbackLimits).decide('direct', uhd(60)),
        'hevc',
      );
      expect(env.supportsOriginalVideo(uhd(60)), false);
      expect(env.supportsOriginalVideo(uhd(30)), true);
      expect(
        env.supportsPublicVideo({
          'codecs': 'hvc1',
          'width': 3840,
          'height': 2160,
          'frame_rate': '60000/1001',
        }),
        false,
      );
      final variants = cinemaHlsVariants(
        '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=3840x2160,FRAME-RATE=59.940,CODECS="hvc1"\na.m3u8\n',
        Uri.parse('https://example.org/h.m3u8'),
      );
      expect(variants.single.frameRate, 59.94);
      expect(env.supportsVariant(variants.single), false);
    },
  );
  test(
    'native playback wins within availability rank but never hides slow or unverified flag',
    () {
      OriginalOnline option(int rank, bool convert) => OriginalOnline(
        OriginalTransport.cloud,
        Uri.parse('mini-media:v'),
        miniRank: rank,
        miniRequiresConversion: convert,
      );
      for (var i = 0; i < 4; i++) {
        expect(option(i, true).miniRank, i);
        expect(
          option(i, false).miniPlaybackOrder,
          lessThan(option(i, true).miniPlaybackOrder),
        );
        expect(
          option(i, true).miniPlaybackOrder,
          lessThan(option(i + 1, false).miniPlaybackOrder),
        );
      }
    },
  );
  test(
    'MP4 sample duration, Main10 and nclx transfer in same indexed read',
    () async {
      final desc = Uint8List(78);
      ByteData.sublistView(desc)
        ..setUint16(24, 3840)
        ..setUint16(26, 2160);
      final video = metadataBox('hvc1', [
        ...desc,
        ...metadataBox('hvcC', hevcConfig(153)),
        ...metadataBox('colr', [...'nclx'.codeUnits, 0, 9, 0, 16, 0, 9, 0]),
      ]);
      final mdhd = Uint8List(24);
      ByteData.sublistView(mdhd).setUint32(12, 60000);
      final table = metadataBox('stbl', [
        ...metadataBox('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ...video]),
        ...metadataBox('stts', [
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
          0,
          1,
          44,
          0,
          0,
          3,
          233,
        ]),
      ]);
      final moov = metadataBox(
        'moov',
        metadataBox(
          'trak',
          metadataBox('mdia', [
            ...metadataBox('mdhd', mdhd),
            ...metadataBox('hdlr', [
              0,
              0,
              0,
              0,
              0,
              0,
              0,
              0,
              ...'vide'.codeUnits,
            ]),
            ...metadataBox('minf', table),
          ]),
        ),
      );
      final head = metadataBox('ftyp', [...'isom'.codeUnits]);
      final clip = Uint8List.fromList([...head, ...moov]);
      final v = cinemaVideoMetadata(clip)!;
      expect(v.frameRate, closeTo(59.94, 0.001));
      expect(v.bitDepth, 10);
      expect(v.transfer, 16);
      expect(
        (await inspectOriginalMp4(
          clip,
          clip.length,
          (_, _) async => throw StateError('no second request'),
        ))?.frameRate,
        v.frameRate,
      );
      expect(tv.decide('direct', v), 'hevc');
    },
  );
  test('Matroska default duration, HDR metadata and ordered audio', () {
    List<int> field(List<int> tag, List<int> data) => [
      ...tag,
      128 + data.length,
      ...data,
    ];
    final video = field(
      [0xae],
      [
        ...field([0x83], [1]),
        ...field([0x86], 'V_MPEGH/ISO/HEVC'.codeUnits),
        ...field([0x23, 0xe3, 0x83], [1, 49, 45, 0]),
        ...field(
          [0xe0],
          [
            ...field([0xb0], [15, 0]),
            ...field([0xba], [8, 112]),
            ...field(
              [0x55, 0xb0],
              [
                ...field([0x55, 0xba], [18]),
                ...field([0x55, 0xb2], [10]),
              ],
            ),
          ],
        ),
      ],
    );
    final audio = field(
      [0xae],
      [
        ...field([0x83], [2]),
        ...field([0x86], 'A_AAC'.codeUnits),
        ...field([0x22, 0xb5, 0x9c], 'jpn'.codeUnits),
        ...field([0x55, 0xae], [1]),
        ...field([0xe1], field([0x9f], [2])),
      ],
    );
    final clip = Uint8List.fromList([
      0x1a,
      0x45,
      0xdf,
      0xa3,
      0x80,
      0x18,
      0x53,
      0x80,
      0x67,
      255,
      ...field([0x16, 0x54, 0xae, 0x6b], [...video, ...audio]),
    ]);
    final v = cinemaVideoMetadata(clip)!;
    expect(v.frameRate, 50);
    expect(v.transfer, 18);
    expect(v.audio.single.language, 'jpn');
    expect(v.audio.single.original, true);
    expect(tv.encode('hevc', v).copyAudio, true);
  });
}
