import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_tv_diagnostics.dart';
import 'package:kazumi/features/cinema/cinema_tv_original_startup.dart';

void main() {
  testWidgets('TV distinguishes a Mini attempt from the local retry', (tester) async {
    Future<void> show(OriginalStartupPhase phase, bool mini) => tester.pumpWidget(
      MaterialApp(home: CinemaTVOriginalStartupLabel(phase: phase, mini: mini)),
    );
    for (final stage in OriginalStartupPhase.values) {
      await show(stage, true);
      expect(find.textContaining('Mac mini · '), findsOneWidget);
      expect(find.textContaining('本机'), findsNothing);
    }
    await show(OriginalStartupPhase.findingNodes, true);
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining('等待文件清单  ·  3 秒'), findsOneWidget);
    await show(OriginalStartupPhase.startingEngine, false);
    expect(find.text('正在启动本机原画引擎'), findsOneWidget);
    expect(find.textContaining('Mac mini'), findsNothing);
    await show(OriginalStartupPhase.findingNodes, false);
    expect(find.text('正在连接节点 · 等待文件清单'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a stage ages independently, decoding waits for a real codec input',
    (tester) async {
      final diagnostics = CinemaTVDiagnostics();
      addTearDown(diagnostics.dispose);
      Future<void> show(OriginalStartupPhase phase) => tester.pumpWidget(
        MaterialApp(
          home: CinemaTVOriginalStartupLabel(
            phase: phase,
            diagnostics: diagnostics,
          ),
        ),
      );
      await show(OriginalStartupPhase.findingNodes);
      await tester.pump(const Duration(seconds: 3));
      expect(find.textContaining('等待文件清单  ·  3 秒'), findsOneWidget);
      await show(OriginalStartupPhase.requestingVideo);
      expect(find.text('已找到本片文件 · 等待视频数据'), findsOneWidget);
      await show(OriginalStartupPhase.openingVideo);
      expect(find.text('首段已读 · 正在打开视频轨道'), findsOneWidget);
      void sample(int t, int queued, bool active) => diagnostics.sample({
        'time': t,
        'segment': 1,
        'phase': 'starting',
        'decoderActive': active,
        'queuedVideoInputs': queued,
      });
      sample(1000, 0, true);
      await tester.pump();
      expect(find.text('解码器已就绪 · 等待视频输入'), findsOneWidget);
      sample(2000, 1, true);
      await tester.pump();
      expect(find.text('视频已送入解码器 · 等待首帧'), findsOneWidget);
      await show(OriginalStartupPhase.findingNodes);
      sample(3000, 3, true);
      await tester.pump();
      expect(find.textContaining('正在连接节点'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    },
  );
}
