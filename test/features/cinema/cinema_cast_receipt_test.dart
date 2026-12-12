import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_lan_cast.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';

void main() {
  test(
    'a single extra rendered frame and advancing audio never release the phone',
    () {
      final f = CinemaCastRenderedProgress();
      bool seen(int? count, int ms, {bool moving = true}) =>
          f.observe(count, Duration(milliseconds: ms), moving: moving);
      expect(seen(1, 0), false);
      expect(seen(2, 400), false);
      expect(seen(2, 1200), false);
      expect(seen(2, 5600), false);
      expect(seen(3, 6000), false);
      expect(seen(4, 6100), false);
      expect(seen(5, 6800), true);
      expect(seen(0, 7000), false);
      expect(seen(null, 7400), false);
      expect(seen(6, 8000, moving: false), false);
    },
  );
  test('only negotiated playback progress transfers ownership', () async {
    for (final text in [
      'playing\n',
      'accepted\n',
      'accepted\nfirst-frame\n',
      'accepted\nplaying\n',
    ]) {
      var transferred = 0;
      final result = cinemaReadCastReceipt(
        Stream.value(utf8.encode(text)),
        null,
        onPlaying: () => transferred++,
      );
      if (!text.startsWith('accepted')) {
        await expectLater(result, throwsFormatException);
      } else {
        await result;
      }
      expect(transferred, text == 'accepted\nplaying\n' ? 1 : 0);
    }
  });
  test('acknowledges the request before waiting for a real frame', () async {
    final accepted = Completer<void>();
    final stream = StreamController<List<int>>();
    final result = cinemaReadCastReceipt(stream.stream, accepted.complete);
    stream.add(utf8.encode('accepted\n'));
    await accepted.future;
    stream.add(utf8.encode('first-'));
    stream.add(utf8.encode('frame\n'));
    await stream.close();
    expect(await result, isTrue);
  });

  test(
    'legacy receivers and interrupted receipts confirm only delivery',
    () async {
      for (final response in ['accepted', 'accepted\nunconfirmed\n']) {
        var accepted = false;
        final frame = await cinemaReadCastReceipt(
          Stream.value(utf8.encode(response)),
          () => accepted = true,
        );
        expect(accepted, isTrue);
        expect(frame, isFalse);
      }
      await expectLater(
        cinemaReadCastReceipt(Stream.value(utf8.encode('first-frame\n')), null),
        throwsFormatException,
      );
    },
  );

  test(
    'a late frame from an earlier cast cannot confirm the next cast',
    () async {
      final receipts = CinemaCastFrameReceipt();
      final title = CinemaTitle(id: '1', sourceId: 's', title: '测试');
      final otherRequest = title.copyWith();
      final obsolete = receipts.start(title);
      final active = receipts.start(otherRequest);
      receipts.presented(title);
      expect(await obsolete, isFalse);
      receipts.cancel();
      expect(await active, isFalse);
      final confirmed = receipts.start(otherRequest);
      receipts.presented(otherRequest);
      expect(await confirmed, isTrue);
    },
  );
}
