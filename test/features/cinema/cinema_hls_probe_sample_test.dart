import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_hls_probe_sample.dart';

void main() {
  test(
    'only confirmed ad and missing ranges are skipped, advancing underlying byte offsets and IV',
    () {
      final base = Uri.parse('https://example.test/main/');
      final result = cinemaHlsProbeSample("""#EXTM3U
#EXT-X-MEDIA-SEQUENCE:5
#EXT-X-KEY:METHOD=AES-128,URI="key"
#EXT-X-CUE-OUT:3
#EXTINF:3,
#EXT-X-BYTERANGE:70@2
video.bin
#EXT-X-CUE-IN
#EXT-X-GAP
#EXTINF:2,
#EXT-X-BYTERANGE:20
video.bin
#EXT-X-DISCONTINUITY
#EXTINF:2,
#EXT-X-BYTERANGE:90
video.bin
#EXT-X-ENDLIST
""", base);
      expect(result.media.range(100), 'bytes=92-181');
      expect(result.media.encryption?.iv?.last, 7);
      final uncertain = cinemaHlsProbeSample("""#EXTM3U
#EXT-X-CUE-OUT:4
#EXTINF:2,
first.ts
#EXT-X-DISCONTINUITY
#EXTINF:2,
second.ts
#EXT-X-ENDLIST
""", base);
      expect(uncertain.media.uri.pathSegments.last, 'first.ts');
    },
  );

  final base = Uri.parse('https://video.example/folder/list.m3u8');
  test('resume selects the current byte range with its own sequence IV', () {
    const playlist = '''#EXTM3U
#EXT-X-MEDIA-SEQUENCE:41
#EXT-X-KEY:METHOD=AES-128,URI="media.key"
#EXTINF:10,
#EXT-X-BYTERANGE:4096@0
segment.mp4
#EXTINF:8.5,
#EXT-X-BYTERANGE:8192
segment.mp4
#EXT-X-ENDLIST
''';
    final media = cinemaHlsProbeSample(playlist, base, atSeconds: 10).media;
    expect(media.range(512), 'bytes=4096-4607');
    expect(media.durationSeconds, 8.5);
    expect(media.encryption!.iv!.last, 42);
    expect(
      () => cinemaHlsProbeSample(playlist, base, atSeconds: 19),
      throwsFormatException,
    );
  });
  test(
    'init and first segment retain their own range, key and explicit IV',
    () {
      final sample = cinemaHlsProbeSample('''#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="init.key",IV=0x12
#EXT-X-MAP:URI="init.mp4",BYTERANGE="256@512"
#EXT-X-KEY:METHOD=AES-128,URI="media.key"
#EXT-X-MEDIA-SEQUENCE:257
#EXT-X-BYTERANGE:1024@8192
segment.mp4
#EXT-X-KEY:METHOD=NONE
later.mp4
''', base);
      expect(
        sample.initialization!.uri.toString(),
        'https://video.example/folder/init.mp4',
      );
      expect(sample.initialization!.range(65536), 'bytes=512-767');
      expect(sample.initialization!.encryption!.iv!.last, 0x12);
      expect(sample.media.range(256), 'bytes=8192-8447');
      expect(sample.media.encryption!.key!.path, '/folder/media.key');
      expect(sample.media.encryption!.iv!.skip(14), [1, 1]);
    },
  );
  test(
    'missing init IV, unsupported key formats and invalid IV remain unsupported',
    () {
      final missing = cinemaHlsProbeSample(
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\n#EXT-X-MAP:URI="init"\nseg\n',
        base,
      );
      expect(missing.initialization!.encryption!.key, isNull);
      expect(missing.media.encryption!.key, isNotNull);
      for (final options in [',IV=0xinvalid', ',KEYFORMAT="com.example.drm"']) {
        final value = cinemaHlsProbeSample(
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"$options\nseg\n',
          base,
        );
        expect(value.media.encryption!.key, isNull);
      }
    },
  );
  test(
    'METHOD NONE clears encryption; an implicit first byte range is rejected',
    () {
      final value = cinemaHlsProbeSample(
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\n#EXT-X-KEY:METHOD=NONE\nseg\n',
        base,
      );
      expect(value.media.encryption, isNull);
      expect(
        () => cinemaHlsProbeSample('#EXTM3U\n#EXT-X-BYTERANGE:16\nseg\n', base),
        throwsFormatException,
      );
    },
  );
}
