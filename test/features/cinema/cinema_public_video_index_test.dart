import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_public_video_index.dart';

void main() {
  const a = {'keyword': '海岸 1967', 'search_type': 'video'};
  const b = {'search_type': 'video', 'keyword': '海岸 1967'};
  test(
    'coalesces identical in-flight lookups across cards and preserves query options',
    () async {
      final index = CinemaPublicVideoIndex();
      var hits = 0;
      final pending = Completer<void>();
      Future<List<Map<String, dynamic>>> load() async {
        hits++;
        await pending.future;
        return [
          {'title': '海岸'},
        ];
      }

      final f = index.listings(a, load, cancelled: () => false);
      final g = index.listings(b, load, cancelled: () => false);
      pending.complete();
      expect(await f, await g);
      expect(hits, 1);
      expect(await index.listings(b, load, cancelled: () => true), isEmpty);
      await index.listings(
        {...b, 'duration': '4'},
        load,
        cancelled: () => false,
      );
      expect(hits, 2);
    },
  );
  test(
    'queued cards cannot dispatch after throttling and shorter pauses do not override Retry-After',
    () async {
      final index = CinemaPublicVideoIndex();
      var hits = 0;
      Future<List<Map<String, dynamic>>> load() async {
        hits++;
        index.pause(const Duration(minutes: 11));
        index.pause();
        return [];
      }

      await Future.wait([
        index.listings(a, load, cancelled: () => false),
        index.listings({'keyword': 'b'}, load, cancelled: () => false),
      ]);
      expect(hits, 1);
      expect(index.retryIn, greaterThan(const Duration(minutes: 10)));
    },
  );
  test(
    'cancelled lookups do not poison the queue and transport failures do not cache misses',
    () async {
      final index = CinemaPublicVideoIndex();
      await expectLater(
        index.listings(
          a,
          () async => throw TimeoutException('offline'),
          cancelled: () => false,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(
        await index.listings(
          a,
          () async => [
            {'title': '海岸'},
          ],
          cancelled: () => false,
        ),
        isNotEmpty,
      );
    },
  );
}
