import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/download/hls_storage_timeline.dart';

void main() {
  test('uneven audio and video segments resume only through the first gap', () {
    final plan = HlsStorageTimeline([6.1, 6.1], [3, 3, 3, 3]);
    expect(plan.order, [0, 2, 3, 4, 1, 5]);
    for (final index in [0, 3, 5]) {
      expect(plan.markStored(index), 0);
    }
    expect(plan.markStored(2), 6);
    expect(plan.markStored(1), 6);
    expect(plan.markStored(4), 12);
  });
  test('untimed media never reports fabricated coverage', () {
    expect(HlsStorageTimeline([double.nan], []).markStored(0), 0);
    expect(HlsStorageTimeline([6], []).markStored(0), 6);
  });
}
