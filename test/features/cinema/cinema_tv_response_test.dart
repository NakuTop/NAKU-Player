import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_response.dart';

void main() {
  testWidgets(
    'TV seek queue keeps the local leading edge and only the last remote target',
    (tester) async {
      final gate = CinemaTVSeekGate();
      final sent = <int>[];
      void send(Duration d) => sent.add(d.inSeconds);
      void jump(int n, bool cold) => gate.issue(
        Duration(seconds: n),
        cold: cold,
        send: send,
      );
      jump(12, false);
      expect(sent, [12]);
      jump(25, false);
      jump(121, true);
      await tester.pump(const Duration(milliseconds: 140));
      jump(501, true);
      expect(gate.pending?.inSeconds, 501);
      await tester.pump(const Duration(milliseconds: 160));
      expect(sent, [12, 501]);
      expect(gate.pending, isNull);
      jump(901, true);
      gate.close();
      await tester.pump(const Duration(seconds: 1));
      expect(sent, [12, 501]);
    },
  );
  test(
    'TV records only full HD on the current network and forgets stale delays',
    () {
      final experience = CinemaTVRouteExperience();
      final now = DateTime.now();
      const ids = ['low', 'default', 'fast'];
      void record(String key, int w, bool stall) => experience.record(
        7,
        key,
        now,
        width: w,
        height: 1080,
        firstFrameMs: 300,
        stalled: stall,
      );
      record('low', 1440, false);
      record('fast', 1920, false);
      expect(experience.schedule(ids, 7, (id) => id), [
        'fast',
        'low',
        'default',
      ]);
      expect(experience.schedule(ids, 8, (id) => id), ids);
      expect(
        experience.priority(7, 'fast', now.add(const Duration(minutes: 46))),
        2400,
      );
      record('fast', 1920, true);
      expect(experience.priority(7, 'fast', now), 12000);
      expect(
        experience.priority(7, 'fast', now.add(const Duration(minutes: 6))),
        2400,
      );
    },
  );
}
