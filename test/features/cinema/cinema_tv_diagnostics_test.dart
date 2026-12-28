import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_diagnostics.dart';

Map<String, Object?> point(
  int time, {
  String phase = 'playing',
  int segment = 1,
  int? count = 0,
  int? decoder = 1,
  int? frames,
  int buffer = 9000,
  double fps = 24,
  double hz = 60,
  double rate = 1,
}) => {
  'time': time,
  'phase': phase,
  'segment': segment,
  'decoder': decoder,
  'dropped': count,
  'rendered': frames ?? time * 24 ~/ 1000,
  'ahead': buffer,
  'fps': fps,
  'hz': hz,
  'rate': rate,
};

void main() {
  test('waiting for native recovery is scoped to the current rebuffer', () {
    final data = CinemaTVDiagnostics();
    addTearDown(data.dispose);
    data.sample({'segment': 2, 'time': 100, 'phase': 'buffering', 'refillMs': 1650});
    expect(data.waitingForNativeRefill, isTrue);
    data.sample({'segment': 2, 'time': 105, 'phase': 'playing'});
    expect(data.waitingForNativeRefill, isFalse);
    data.sample({'segment': 3, 'time': 200, 'phase': 'buffering'});
    expect(data.waitingForNativeRefill, isFalse);
  });

  test(
    'two short empty-buffer interruptions are visible after playback resumes',
    () {
      final d = CinemaTVDiagnostics();
      d.sample(point(0));
      d.sample(point(1000, phase: 'buffering', buffer: 30));
      d.sample(point(1450));
      expect(d.recent, isEmpty);
      d.sample(point(4000, phase: 'buffering', buffer: 400));
      d.sample(point(4450));
      expect(d.status, '正在播放');
      expect(d.recent, '片源数据供应不足');
      d.sample(point(4700, segment: 2, phase: 'seeking', buffer: 0));
      d.sample(point(5100, segment: 2));
      expect(d.recent, isEmpty);
    },
  );
  test('ongoing starvation needs empty buffer and a sustained rebuffer', () {
    final d = CinemaTVDiagnostics();
    d.sample(point(0));
    d.sample(point(1000, phase: 'buffering', buffer: 0));
    expect(d.status, '正在缓冲');
    d.sample(point(2000, phase: 'buffering', buffer: 1800));
    expect(d.status, '正在缓冲');
    d.sample(point(3000, phase: 'buffering', buffer: 500));
    expect(d.status, '片源数据供应不足');
    d.sample(point(4000));
    expect(d.recent, '片源数据供应不足');
    for (var t = 5000; t <= 25000; t += 1000) {
      d.sample(point(t));
    }
    expect(d.recent, isEmpty);
  });
  test(
    'count changes within one decoder session show output drops and renderer rate',
    () {
      final d = CinemaTVDiagnostics();
      d.sample(point(0, count: 50));
      d.sample(point(1000, count: 50));
      d.sample(point(2000, count: 54, frames: 44));
      expect(d.status, '视频输出掉帧');
      expect(d.drops, 4);
      expect(d.outputFps, 20);
      d.sample(point(3000, count: 54));
      expect(d.recent, '视频输出掉帧');
      d.sample(point(4000, count: 80, decoder: 2));
      expect(d.drops, isNull);
      d.sample(point(5000, count: 0, decoder: 2));
      expect(d.drops, isNull);
      d.sample(point(10000, count: 150));
      expect(d.recent, isEmpty);
      expect(d.drops, isNull);
    },
  );
  test(
    'pause, seek, opening, unknown counters and stale packets cannot report drops',
    () {
      final d = CinemaTVDiagnostics();
      for (final phase in [
        'paused',
        'seeking',
        'starting',
        'ended',
        'waiting',
      ]) {
        d.sample(point(1000, phase: phase, buffer: 0, count: 90));
        expect(d.drops, isNull);
        expect(d.status, isNot('片源数据供应不足'));
      }
      d.sample(point(2000, segment: 2));
      d.sample(point(3000, segment: 2, count: null, decoder: null));
      expect(d.drops, isNull);
      d.sample(point(100, phase: 'ended'));
      expect(d.status, '正在播放');
      d.sample(point(4000, segment: 3));
      expect(d.recent, isEmpty);
    },
  );
  test('cadence is independent of dropped frames and uses playback speed', () {
    final d = CinemaTVDiagnostics();
    d.sample(point(0));
    expect(d.cadence, isNotNull);
    expect(d.status, '正在播放');
    d.sample(point(1000, hz: 119.88, fps: 23.976));
    expect(d.cadence, isNull);
    d.sample(point(2000, hz: 60, fps: 24, rate: 1.25));
    expect(d.cadence, isNull);
    d.sample(point(3000, hz: 0));
    expect(d.hz, isNull);
    expect(d.cadence, isNull);
  });
  testWidgets(
    'info updates in place and offers a relevant original-media action',
    (t) async {
      final d = CinemaTVDiagnostics();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaTVPlaybackInfo(diagnostics: d, original: true),
          ),
        ),
      );
      d.sample(point(0, phase: 'buffering', buffer: 0));
      d.sample(point(1200, phase: 'buffering', buffer: 0));
      await t.pump();
      expect(find.text('片源数据供应不足'), findsOneWidget);
      expect(find.text('可尝试同集其他原画版本'), findsOneWidget);
      expect(find.text('屏幕刷新率  60 Hz'), findsOneWidget);
      expect(find.textContaining('渲染输出'), findsNothing);
    },
  );
}
