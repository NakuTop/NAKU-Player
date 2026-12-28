import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_tv_diagnostics.dart';
import 'package:kazumi/features/cinema/cinema_tv_original_startup.dart';

void main() {
  Finder current() => find.byKey(const ValueKey('tv-current-milestone'));
  String step(WidgetTester t) => t.widget<Text>(current()).data!;

  testWidgets('TV cloud matching reports elapsed wait and no decoder work', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CinemaTVOriginalStartupLabel.regular(
          status: 'Mac mini · 正在匹配夸克原画',
          matching: true,
          opening: false,
          awaitingFrame: false,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(step(tester), '匹配');
    expect(find.textContaining('Mac mini · 正在匹配夸克原画  ·  3 秒'), findsOneWidget);
    expect(find.textContaining('节点'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Quark and HTTP do not report BT nodes, stale decoder input or percentages',
    (tester) async {
      final diagnostics = CinemaTVDiagnostics();
      addTearDown(diagnostics.dispose);
      diagnostics.sample({
        'time': 1,
        'segment': 1,
        'phase': 'starting',
        'decoderActive': true,
        'queuedVideoInputs': 1,
      });
      for (final transport in OriginalTransport.values.where(
        (k) => k != OriginalTransport.torrent,
      )) {
        for (final phase in OriginalStartupPhase.values) {
          await tester.pumpWidget(
            MaterialApp(
              home: CinemaTVOriginalStartupLabel(
                phase: phase,
                transport: transport,
                diagnostics: diagnostics,
                mini: transport == OriginalTransport.cloud,
              ),
            ),
          );
          expect(find.textContaining('节点'), findsNothing);
          expect(find.textContaining('%'), findsNothing);
          if (phase == OriginalStartupPhase.findingNodes) {
            expect(step(tester), '连接');
            if (transport == OriginalTransport.cloud) {
              expect(find.text('Mac mini · 正在获取原文件地址'), findsOneWidget);
            }
          }
          if (phase == OriginalStartupPhase.readingVideo) {
            expect(step(tester), '读取');
            expect(find.textContaining('解码器'), findsNothing);
          }
          if (phase == OriginalStartupPhase.openingVideo) {
            expect(step(tester), '解码');
            expect(find.textContaining('等待首帧'), findsOneWidget);
          }
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('regular route remains in reading until the codec has an input', (
    tester,
  ) async {
    final diagnostics = CinemaTVDiagnostics();
    addTearDown(diagnostics.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: CinemaTVOriginalStartupLabel.regular(
          status: '正在加载视频',
          opening: true,
          awaitingFrame: true,
          diagnostics: diagnostics,
        ),
      ),
    );
    expect(step(tester), '读取');
    for (final count in [0, 1]) {
      diagnostics.sample({
        'time': 1 + count,
        'segment': 2,
        'phase': 'starting',
        'decoderActive': true,
        'queuedVideoInputs': count,
      });
      await tester.pump();
      expect(step(tester), count > 0 ? '解码' : '读取');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (size, scale) in [
    (const Size(960, 540), 1.0),
    (const Size(640, 360), 1.3),
    (const Size(1280, 720), 1.6),
  ]) {
    testWidgets(
      'TV loading remains usable at $size / $scale and timer does not rebuild actions',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var builds = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(scale),
                ),
                child: CinemaTVLoadView(
                  title: '测试片名 · 第二季 第四集 特别篇',
                  route: '夸克原画',
                  poster: '',
                  status: const CinemaTVOriginalStartupLabel(
                    mini: true,
                    transport: OriginalTransport.cloud,
                    phase: OriginalStartupPhase.readingVideo,
                  ),
                  actions: Builder(
                    builder: (context) {
                      builds++;
                      return Wrap(
                        children: [
                          FilledButton(
                            autofocus: true,
                            onPressed: () {},
                            child: const Text('优先 1080p'),
                          ),
                          TextButton(onPressed: () {}, child: const Text('返回')),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final before = builds;
        await tester.pump(const Duration(seconds: 4));
        expect(
          Focus.of(tester.element(find.text('优先 1080p'))).hasFocus,
          isTrue,
        );
        expect(tester.takeException(), isNull);
        expect(find.textContaining('4 秒'), findsOneWidget);
        expect(builds, before);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'brief dips stay invisible, long buffering shows measured ahead, stale data retires',
    (tester) async {
      final diagnostics = CinemaTVDiagnostics();
      final other = CinemaTVDiagnostics();
      addTearDown(diagnostics.dispose);
      addTearDown(other.dispose);
      Future<void> mount(CinemaTVDiagnostics d) => tester.pumpWidget(
        MaterialApp(home: CinemaTVRebufferNotice(diagnostics: d)),
      );
      var clock = 1;
      void report(String phase, [int ahead = 0]) => diagnostics.sample({
        'time': clock++,
        'segment': 42,
        'phase': phase,
        'ahead': ahead,
      });
      await mount(diagnostics);
      report('buffering');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('缓冲'), findsNothing);
      report('playing');
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('缓冲'), findsNothing);
      report('buffering', 2350);
      await tester.pump(const Duration(milliseconds: 830));
      expect(find.text('正在缓冲 · 已预读 2.4 秒'), findsOneWidget);
      diagnostics.sample({
        'time': clock++, 'segment': 42, 'phase': 'buffering',
        'ahead': 6053, 'refillMs': 23000, 'refillTargetMs': 22000,
      });
      await tester.pump();
      expect(find.text('原画预读 · 6.1 / 22.0 秒'), findsOneWidget);
      report('paused');
      await tester.pump();
      expect(find.textContaining('原画预读'), findsNothing);
      expect(find.textContaining('缓冲'), findsNothing);
      report('seeking');
      await tester.pump(const Duration(milliseconds: 850));
      expect(find.text('正在定位画面'), findsOneWidget);
      await mount(other);
      expect(find.text('正在定位画面'), findsNothing);
      report('buffering');
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('缓冲'), findsNothing);
      other.sample({'time': 1, 'segment': 55, 'phase': 'buffering'});
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    },
  );
}
