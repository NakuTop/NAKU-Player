import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/src/video_controller/android_video_controller/output_size.dart';

void main() {
  test(
    'sizes a wide original to the actual panel while preserving its aspect',
    () {
      expect(androidOutputSize(3840, 1600, (1280, 720)), (1280, 534));
      expect(androidOutputSize(3840, 1600, (1920, 1080)), (1920, 800));
      expect(androidOutputSize(3840, 1600, (3840, 2160)), (3840, 1600));
    },
  );
  test('adapts to rotation and portrait movies without stretching', () {
    expect(androidOutputSize(3840, 2160, (1080, 1920)), (1080, 608));
    expect(androidOutputSize(3840, 2160, (1920, 1080)), (1920, 1080));
    expect(androidOutputSize(2160, 3840, (1920, 1080)), (608, 1080));
  });
  test('retains source pixels for smaller video and unresolved displays', () {
    expect(androidOutputSize(720, 480, (3840, 2160)), (720, 480));
    expect(androidOutputSize(3840, 1600, null), (3840, 1600));
    expect(androidOutputSize(3840, 1600, (1, 1)), (3840, 1600));
  });
}
