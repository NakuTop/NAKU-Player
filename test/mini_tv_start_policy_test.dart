import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/mini/mini_client.dart';

void main() {
  String select({
    String? version = '6.0.0',
    String mode = 'direct',
    bool convert = false,
    bool retry = false,
  }) => miniInitialOutput(
    mode: mode,
    legacy: true,
    start: const Duration(seconds: 73),
    serverVersion: version,
    retryStarvedFile: retry,
    online: OriginalOnline(
      OriginalTransport.cloud,
      Uri.parse('mini-media:test'),
      miniTicket: 'test',
      miniRequiresConversion: convert,
    ),
  );
  test(
    'an incomplete directory probe can still go directly through the measured open',
    () {
      expect(select(), 'direct');
      expect(select(version: '5.0.0'), 'direct');
      for (final version in [null, '1.1.9', 'unknown']) {
        expect(select(version: version), 'remux');
      }
      expect(select(convert: true), 'remux');
      expect(select(retry: true), 'remux');
      for (final mode in ['remux', 'hevc', 'hd']) {
        expect(select(mode: mode), mode);
      }
    },
  );
  test(
    '94s preparation does not seek into a future segment of a 2s EVENT window',
    () {
      expect(
        miniHandoffPosition(windowed: true, requested: 73, current: 167),
        73,
      );
      expect(
        miniHandoffPosition(windowed: false, requested: 73, current: 167),
        167,
      );
      expect(
        miniHandoffPosition(windowed: false, requested: 73, current: 0),
        73,
      );
    },
  );
  test('do not report refreshed playlists and init files as payload', () {
    expect(miniMediaPayload('GET', 'index.m3u8'), isFalse);
    expect(miniMediaPayload('GET', 'init.mp4'), isFalse);
    expect(miniMediaPayload('HEAD', 'seg-000001.m4s'), isFalse);
    expect(miniMediaPayload('GET', 'seg-000001.m4s'), isTrue);
    expect(miniMediaPayload('GET', 'source'), isTrue);
  });
  test('native range validation uses the actual served length', () {
    const gb = 16100000000;
    expect(miniNativeLength(mkv: true, raw: gb, served: null), isNull);
    expect(miniNativeLength(mkv: false, raw: gb, served: null), gb);
    expect(miniNativeLength(mkv: true, raw: gb, served: gb + 1024), gb + 1024);
    expect(miniNativeLength(mkv: true, raw: gb, served: -1), isNull);
  });
}
