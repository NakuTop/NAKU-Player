import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_poster.dart';

void main() {
  test('poster buckets cover focused pixels without exceeding the TV cap', () {
    expect(cinemaTVPosterDecodeWidth(144, 1), 256);
    expect(cinemaTVPosterDecodeWidth(276.4, 1), 320);
    expect(cinemaTVPosterDecodeWidth(277, 1), 320);
    expect(cinemaTVPosterDecodeWidth(430, 1), 512);
    expect(cinemaTVPosterDecodeWidth(276.4, 2), 640);
    expect(cinemaTVPosterDecodeWidth(600, 2), 640);
    expect(cinemaTVPosterDecodeWidth(double.infinity, 1), 640);
    for (var width = 160; width < 581; width++) {
      expect(
        cinemaTVPosterDecodeWidth(width.toDouble(), 1),
        greaterThanOrEqualTo(width * 1.035),
      );
    }
  });

  testWidgets('poster sizing follows local constraints and pixel density', (
    tester,
  ) async {
    Widget poster(double width, double dpr) => MediaQuery(
      data: MediaQueryData(size: const Size(1920, 1080), devicePixelRatio: dpr),
      child: Center(
        child: SizedBox(
          width: width,
          height: 420,
          child: cinemaTVSizedPoster(
            (pixels) => SizedBox(key: ValueKey(pixels)),
          ),
        ),
      ),
    );
    await tester.pumpWidget(poster(276, 1));
    expect(find.byKey(const ValueKey(320)), findsOneWidget);
    await tester.pumpWidget(poster(276, 2));
    expect(find.byKey(const ValueKey(640)), findsOneWidget);
    await tester.pumpWidget(poster(200, 2));
    expect(find.byKey(const ValueKey(448)), findsOneWidget);
  });

  test('TV cache bounds never raise a smaller existing limit', () {
    final cache = ImageCache();
    limitCinemaTVImageCache(cache);
    expect(cache.maximumSize, 128);
    expect(cache.maximumSizeBytes, 48 << 20);
    cache.maximumSize = 60;
    cache.maximumSizeBytes = 16 << 20;
    limitCinemaTVImageCache(cache);
    expect(cache.maximumSize, 60);
    expect(cache.maximumSizeBytes, 16 << 20);
  });
}
