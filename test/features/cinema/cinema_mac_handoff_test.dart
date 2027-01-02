import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_buffer_status.dart';
import 'package:kazumi/features/cinema/cinema_mac_playback.dart';

void main() {
  test('only measured playable seconds appear on the timeline', () {
    expect(const CinemaBufferSnapshot().playableLabel(1), isEmpty);
    expect(const CinemaBufferSnapshot(idle: true).playableLabel(1), isEmpty);
    const active = CinemaBufferSnapshot(mediaSeconds: 7.8);
    expect(active.playableLabel(2), '可播 3 秒');
    expect(active.playableLabel(0), '可播 7 秒');
  });

  late MacNetworkHandoff handoff;
  Duration at(int sec) => Duration(seconds: sec);
  bool retry(int now, int position, {bool stuck = true, bool play = true}) =>
      handoff.needsReopen(
        at(now),
        at(position),
        buffering: stuck,
        playIntent: play,
      );
  setUp(() => handoff = MacNetworkHandoff());
  test(
    'a changed path is harmless until the same episode stops progressing',
    () {
      expect(retry(1, 5), isFalse);
      handoff.changed(at(1), at(5));
      expect(retry(3, 7, stuck: false), isFalse);
      expect(retry(6, 7), isFalse);
      expect(retry(9, 8), isFalse);
      expect(retry(11, 8), isFalse);
      handoff.changed(at(12), at(8));
      expect(retry(13, 8), isTrue);
      handoff.changed(at(15), at(8));
      expect(retry(18, 8), isFalse);
      expect(handoff.pending, isFalse);
    },
  );
  test(
    'paused, hidden, seeking and expired transitions never restart playback',
    () {
      handoff.changed(at(1), at(0));
      expect(retry(3, 0), isFalse);
      expect(retry(5, 0, play: false), isFalse);
      expect(handoff.pending, isFalse);
      handoff.changed(at(8), at(0));
      expect(retry(10, 0), isFalse);
      handoff.cancel();
      expect(retry(13, 0), isFalse);
      handoff.changed(at(20), at(0));
      expect(retry(49, 0), isFalse);
      expect(retry(52, 0), isFalse);
      expect(handoff.pending, isFalse);
    },
  );
  test('route history is isolated per route on a provider', () {
    final scores = MacRouteExperience();
    final a = MacRouteExperience.routeId('one', '  CDN-A ');
    final b = MacRouteExperience.routeId('one', 'cdn-b');
    expect(a, MacRouteExperience.routeId('one', 'cdn-a'));
    scores.record(
      1,
      a,
      DateTime.now(),
      width: 1920,
      height: 1080,
      firstFrameMs: 1500,
      stalled: true,
    );
    expect(scores.schedule([a, b], 1, (s) => s), [b, a]);
    expect(scores.schedule([a, b], 2, (s) => s), [a, b]);
  });
  test(
    'only speculative network reads yield to weak playback and power limits',
    () {
      bool allow({
        bool hidden = false,
        bool paused = false,
        int sec = 20,
        bool drain = false,
        bool limited = false,
      }) => MacPlaybackBudget.previewMayFetch(
        hidden: hidden,
        paused: paused,
        ahead: at(sec),
        draining: drain,
        restricted: limited,
      );
      expect(allow(), isTrue);
      expect(allow(paused: true, sec: 0), isTrue);
      expect(allow(hidden: true), isFalse);
      expect(allow(sec: 4), isFalse);
      expect(allow(drain: true), isFalse);
      expect(allow(paused: true, limited: true), isFalse);
    },
  );
  testWidgets(
    'desktop refill indicator suppresses short flashes and disposes cleanly',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: CinemaMacBuffering()));
      await tester.pump(const Duration(milliseconds: 380));
      expect(find.text('正在缓冲'), findsNothing);
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('正在缓冲'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(const MaterialApp(home: CinemaMacBuffering()));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );
}
