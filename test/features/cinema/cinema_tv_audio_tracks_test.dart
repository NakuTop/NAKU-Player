import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_tv_audio_tracks.dart';
import 'package:kazumi/features/cinema/cinema_tv_native_player.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'known original English is a fallback for explicit preferred language',
    () {
      String? pick(
        String workLanguage, {
        bool original = true,
        Object? prefs,
      }) => cinemaTVPreferredAudioLanguage(
        trackPreferences: prefs,
        originalPlayback: original,
        workLanguage: workLanguage,
      );

      for (final language in ['英语', '英語原聲', 'English', 'eng', 'EN-US']) {
        expect(pick(language), 'en');
      }
      for (final language in ['', '英语/法语', '国语', '日语', '多语言']) {
        expect(pick(language), isNull);
      }
      expect(pick('英语', original: false), isNull);
      expect(pick('英语', prefs: {'audioLanguage': 'ja'}), 'ja');
      expect(pick('英语', prefs: {'audioLanguage': 'auto'}), 'en');
      expect(pick('', original: false, prefs: {'audioLanguage': 'en'}), 'en');
    },
  );

  testWidgets(
    'TV audio panel switches the supported track with the remote in place',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const channel = MethodChannel('test/tv-audio-tracks');
      final calls = <MethodCall>[];
      final explicitTracks = <Map<String, dynamic>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final stream = StreamController<dynamic>.broadcast();
      final player = CinemaTVNativePlayer(
        channel: channel,
        events: stream.stream,
      );
      final store = CinemaStore(defaults: []);
      addTearDown(() {
        store.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      final play = FocusNode(), audioControl = FocusNode();
      final subtitle = FocusNode(), timeline = FocusNode();
      player.preferredAudioLanguage = 'en';
      unawaited(
        player.open(
          Media(
            'https://test.invalid/original.mkv',
            start: const Duration(seconds: 47),
          ),
        ),
      );
      await tester.pump();
      expect(calls.last.arguments['audioLanguage'], 'en');

      Map<String, dynamic> mediaPacket(String active) => {
        'id': player.id,
        'positionMs': 47000,
        'playing': true,
        'tracks': [
          {
            'id': '1:0',
            'type': 'audio',
            'language': 'fra',
            'label': 'French AAC',
            'codec': 'audio/mp4a-latm',
            'channels': 2,
            'supported': true,
            'selected': active == '1:0',
          },
          {
            'id': '2:0',
            'type': 'audio',
            'language': 'eng',
            'label': 'Director',
            'role': 'commentary',
            'codec': 'audio/mp4a-latm',
            'channels': 2,
            'supported': true,
            'selected': active == '2:0',
          },
          {
            'id': '3:0',
            'type': 'audio',
            'language': 'eng',
            'codec': 'audio/true-hd',
            'channels': 6,
            'supported': false,
            'selected': false,
          },
        ],
      };
      stream.add(mediaPacket('1:0'));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: CinemaTVControlSurface(
                  child: CinemaTVControlNavigation(
                    timeline: timeline,
                    actions: [play, audioControl, subtitle],
                    onActivity: () {},
                    child: Row(
                      children: [
                        FilledButton(
                          focusNode: play,
                          autofocus: true,
                          onPressed: () {},
                          child: const Text('播放'),
                        ),
                        OutlinedButton(
                          focusNode: audioControl,
                          onPressed: () async {
                            await showCinemaTVAudioTracks(
                              context,
                              player: player,
                              store: store,
                              originalPlayback: true,
                              workLanguage: '英语',
                              onSelected: (track) =>
                                  explicitTracks.add(track.toJson()),
                            );
                            audioControl.requestFocus();
                          },
                          child: const Text('音轨'),
                        ),
                        OutlinedButton(
                          focusNode: subtitle,
                          onPressed: () {},
                          child: const Text('字幕'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(play.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(audioControl.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('法语'), findsOneWidget);
      expect(find.text('英语'), findsNWidgets(2));
      expect(find.text('Dolby TrueHD · 6 声道 · 当前设备不支持'), findsOneWidget);
      final unsupported = find.descendant(
        of: find.byKey(const ValueKey('tv-audio-3:0')),
        matching: find.byType(TextButton),
      );
      expect(tester.widget<TextButton>(unsupported).onPressed, isNull);

      calls.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls.map((call) => call.method), ['track']);
      expect(calls.single.arguments, containsPair('type', 'audio'));
      expect(explicitTracks.single, containsPair('language', 'en'));
      expect(explicitTracks.single, containsPair('role', 'commentary'));
      expect(calls.single.arguments, containsPair('track', '2:0'));
      stream.add(mediaPacket('2:0'));
      await tester.pumpAndSettle();
      expect(player.state.track.audio.id, '2:0');
      expect(player.state.position, const Duration(seconds: 47));
      expect(player.state.playing, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(audioControl.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
      for (final node in [play, audioControl, subtitle, timeline]) {
        node.dispose();
      }
      await tester.runAsync(() async {
        await player.dispose();
        await stream.close();
      });
    },
  );
}
