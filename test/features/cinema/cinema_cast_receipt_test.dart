import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_lan_cast.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';

void main() {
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
