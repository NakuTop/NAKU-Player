import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_mac_controls.dart';
import 'package:kazumi/features/cinema/cinema_mac_playback.dart';
import 'package:kazumi/features/cinema/cinema_original_stall_monitor.dart';
import 'package:kazumi/services/player/playback_quality.dart';

void main() {
  test(
    'decoder and gamma retry separately and adapt on a resolution switch',
    () {
      final profile = MacDecoderProfile();
      const start = Duration.zero;
      expect(profile.due(start, 0, 0), isFalse);
      expect(profile.due(start, 3840, 2160), isTrue);
      profile.accept(start, null, 'unknown');
      expect(profile.software, isNull);
      expect(profile.pendingOutput, isEmpty);
      expect(profile.due(start, 3840, 2160), isFalse);
      const later = Duration(seconds: 2);
      expect(profile.due(later, 3840, 2160), isTrue);
      profile.accept(later, 'no', 'PQ');
      expect(profile.software, isTrue);
      expect(profile.pendingOutput['target-trc'], 'srgb');
      profile.applied(profile.pendingOutput);
      expect(profile.pendingOutput, isEmpty);
      expect(profile.due(later, 3840, 2160), isFalse);
      expect(profile.due(later, 1920, 1080), isTrue);
      profile.accept(later, 'videotoolbox', 'bt.1886');
      expect(profile.software, isFalse);
      expect(profile.pendingOutput['target-trc'], 'auto');
      profile.applied(profile.pendingOutput);
      expect(profile.due(const Duration(seconds: 23), 1920, 1080), isTrue);
      profile.accept(const Duration(seconds: 23), null, null);
      expect(profile.software, isFalse);
      expect(profile.pendingOutput, isEmpty);
    },
  );
  test('early deficit protects primary reads, cannot initiate failover', () {
    final f = CinemaSupplyForecast();
    for (int i = 0; i <= 8; i += 2) {
      expect(
        f.sample(
          elapsed: Duration(seconds: i),
          position: Duration(seconds: i),
          ahead: Duration(seconds: 20 - i),
          playing: true,
          buffering: false,
          rate: 1,
        ),
        isFalse,
      );
    }
    expect(f.draining, isTrue);
    expect(f.atRisk, isFalse);
    f.sample(
      elapsed: const Duration(seconds: 10),
      position: const Duration(seconds: 400),
      ahead: Duration.zero,
      playing: true,
      buffering: true,
      rate: 1,
    );
    expect(f.draining, isFalse);
  });
  test('mpv statistics partial results survive a hung decoder field', () async {
    final result = await PlaybackQualitySnapshot.probe((name) async {
      if (name == 'hwdec-current') return Completer<String>().future;
      if (name == 'estimated-vf-fps') throw StateError('unsupported');
      return name == 'video-params/w' ? '1920' : '1080';
    }).timeout(const Duration(seconds: 2));
    expect(result.properties.containsKey('hwdec-current'), isFalse);
    expect(result.properties['video-params/w'], '1920');
  });
  test('user-defined keys take priority over mac quick actions', () {
    final keys = macCinemaBindings({
      'next': ['D', 'O'],
    });
    expect(keys['next'], ['D', 'O']);
    expect(keys['mac-comments'], isNull);
    expect(keys['mac-options'], isNull);
    expect(keys['mac-tracks'], ['T']);
  });
  testWidgets('controls stay centred and accessible at layout boundaries', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1600, 300));
    addTearDown(() => t.binding.setSurfaceSize(null));
    void tap() {}
    for (final width in [
      220,
      284,
      320,
      340,
      360,
      372,
      440,
      489,
      490,
      519,
      520,
      680,
      719,
      720,
      829,
      830,
      840,
      932,
      852,
      920,
      1280,
    ]) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width.toDouble(),
                child: CinemaMacControls(
                  volume: null,
                  initialVolume: 50,
                  onVolume: (_) {},
                  unmuted: 50,
                  transport: const Icon(Icons.pause),
                  options: IconButton(
                    icon: const Icon(Icons.tune),
                    onPressed: tap,
                  ),
                  speed: const Text('1.25×'),
                  fullscreen: false,
                  onFullscreen: tap,
                  onPip: tap,
                  skip: 10,
                  onBack: tap,
                  onForward: tap,
                  onPrevious: tap,
                  onNext: tap,
                  onTracks: tap,
                  onEpisodes: width >= 284 ? tap : null,
                  onSources: width >= 284 ? tap : null,
                  onDanmaku: tap,
                  onQuality: tap,
                  resolution: '3840 × 2160',
                ),
              ),
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull, reason: 'width $width');
      if (width >= 360) {
        expect(find.byTooltip("下一集").hitTestable(), findsOneWidget);
      }
      expect(
        t.getCenter(find.byIcon(Icons.pause)).dx,
        closeTo(width / 2, 0.01),
      );
      expect(find.byTooltip('全屏').hitTestable(), findsOneWidget);
      expect(find.byTooltip('静音').hitTestable(), findsOneWidget);
      if (width >= 320) {
        expect(find.byType(Slider).hitTestable(), findsOneWidget);
      }
      if (width >= 284) {
        final rowY = t.getCenter(find.byIcon(Icons.pause)).dy;
        for (final menu in ['选集', '片源', '静音', '全屏']) {
          final button = find.byTooltip(menu).hitTestable();
          expect(button, findsOneWidget);
          expect(t.getCenter(button).dy, closeTo(rowY, 0.1));
        }
      }
      expect(find.byType(SingleChildScrollView), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    }
  });
}
