import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:kazumi/features/cinema/cinema_mobile_gestures.dart';
import 'package:kazumi/features/cinema/cinema_mobile_video_controls.dart';
import 'package:kazumi/features/cinema/cinema_mobile_playback_bar.dart';

class _Backend extends PlatformPlayer {
  _Backend() : super(configuration: const PlayerConfiguration()) {
    state = state.copyWith(
      playing: true,
      duration: const Duration(minutes: 30),
      position: const Duration(minutes: 2),
    );
  }

  void reportPlaying(bool playing) {
    state = state.copyWith(playing: playing);
    playingController.add(playing);
  }
}

class _Player implements Player {
  _Player(this.backend);
  final _Backend backend;
  @override
  PlayerState get state => backend.state;
  @override
  PlayerStream get stream => backend.stream;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  for (final width in [288.0, 358.0, 740.0]) {
    testWidgets(
      'touch controls hide, reopen and seek with source/danmaku actions at $width',
      (tester) async {
        final backend = _Backend(), toggle = ValueNotifier(0);
        final calls = <String>[];
        Duration? sought;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: width * 9 / 16,
                  child: CinemaMobileVideoControls(
                    player: _Player(backend),
                    toggle: toggle,
                    onSeek: (value) => sought = value,
                    topBar: [
                      IconButton(
                        tooltip: '返回',
                        onPressed: () {},
                        icon: const Icon(Icons.arrow_back),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '线路与选集',
                        onPressed: () => calls.add('sources'),
                        icon: const Icon(Icons.list),
                      ),
                      IconButton(
                        tooltip: '弹幕',
                        onPressed: () => calls.add('danmaku'),
                        icon: const Icon(Icons.comment),
                      ),
                    ],
                    bottomBar: [
                      Expanded(
                        child: CinemaMobilePlaybackBar(
                          playing: true,
                          fullscreen: true,
                          position: '02:00',
                          duration: '30:00',
                          resolution: '1920 × 1080',
                          onPlay: () => calls.add('pause'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('线路与选集'));
        await tester.tap(find.byTooltip('弹幕'));
        await tester.tap(find.byTooltip('暂停'));
        expect(calls, ['sources', 'danmaku', 'pause']);
        expect(find.text('1920 × 1080'), findsOneWidget);
        final seek = find.byKey(const ValueKey('mobile-video-seek'));
        final seekRect = tester.getRect(seek);
        expect(seekRect.height, CinemaMobileVideoControls.seekTouchHeight);
        final drag = await tester.startGesture(
          Offset(seekRect.center.dx, seekRect.top + 4),
        );
        await drag.moveBy(const Offset(80, 0));
        await tester.pump();
        final preview = find.byKey(const ValueKey('mobile-video-seek-preview'));
        expect(preview, findsOneWidget);
        expect(tester.getCenter(preview).dy, lessThan(seekRect.center.dy));
        expect(sought, isNull);
        await drag.up();
        await tester.pump();
        expect(preview, findsNothing);
        expect(sought, isNotNull);
        expect(sought!, greaterThan(const Duration(minutes: 2)));
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester
              .widget<IgnorePointer>(find.byType(IgnorePointer).last)
              .ignoring,
          true,
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('mobile-video-seek')), findsNothing);
        backend.reportPlaying(false);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 6));
        expect(find.byKey(const ValueKey('mobile-video-seek')), findsOneWidget);
        toggle.value++;
        await tester.pumpAndSettle();
        toggle.value++;
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('弹幕'));
        expect(calls.last, 'danmaku');
        await tester.pumpWidget(const SizedBox());
        toggle.dispose();
        await backend.dispose();
      },
    );
  }

  testWidgets('large text keeps essential controls visible on a narrow phone', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 236,
                child: CinemaMobilePlaybackBar(
                  playing: false,
                  fullscreen: false,
                  position: '15:58',
                  duration: '1:30:22',
                  resolution: '3840 × 2160',
                  onPlay: () => calls.add('play'),
                  onQuality: () => calls.add('quality'),
                  onTracks: () => calls.add('tracks'),
                  onFullscreen: () => calls.add('fullscreen'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2160p'), findsOneWidget);
    await tester.tap(find.byTooltip('播放'));
    await tester.tap(find.byTooltip('全屏'));
    await tester.tap(find.byTooltip('更多播放操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕与音轨'));
    await tester.pumpAndSettle();
    expect(calls, ['play', 'fullscreen', 'tracks']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'hidden controls give the short video surface its gestures back',
    (tester) async {
      final backend = _Backend();
      final player = _Player(backend);
      final toggle = ValueNotifier(0);
      final controls = GlobalKey<CinemaMobileVideoControlsState>();
      var toggles = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 288,
                height: 162,
                child: CinemaMobileGestures(
                  isOverControl: (point) =>
                      controls.currentState?.containsControl(point) ?? false,
                  onTap: () {},
                  onTogglePlayback: () => toggles++,
                  onSeek: (_) {},
                  onHoldStart: () => false,
                  onHoldEnd: () {},
                  child: CinemaMobileVideoControls(
                    key: controls,
                    player: player,
                    toggle: toggle,
                    onSeek: (_) {},
                    topBar: const [SizedBox(width: 44)],
                    bottomBar: const [SizedBox(height: 60)],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final seek = find.byKey(const ValueKey('mobile-video-seek'));
      final controlPoint = tester.getCenter(seek);
      expect(controls.currentState!.containsControl(controlPoint), isTrue);
      await tester.tapAt(controlPoint);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(controlPoint);
      expect(toggles, 0);

      toggle.value++;
      await tester.pumpAndSettle();
      expect(controls.currentState!.containsControl(controlPoint), isFalse);
      await tester.tapAt(controlPoint);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(controlPoint);
      expect(toggles, 1);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
      toggle.dispose();
      await backend.dispose();
    },
  );
}
