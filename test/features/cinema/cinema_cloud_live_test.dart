import 'package:kazumi/features/cinema/cinema_original_playback_race.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/services/player/native_playback_setup.dart'
    show configureLocalOriginalPlayback, configureNativePlayback;
import 'package:media_kit/media_kit.dart';

/// Opt-in. The token stays in the host process environment, never in Dart defines.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final env = Platform.environment;
  final url = env['NAKU_TEST_OPENLIST'];
  final lib = env['NAKU_TEST_MPV'];
  final dav = env['NAKU_TEST_WEBDAV'];
  test(
    'macOS cloud movie discovery, real decode, remote seeks and uninterrupted play',
    () async {
      final proxy = Uri.tryParse(env["NAKU_TEST_HTTPS_PROXY"] ?? "");
      if (proxy != null && proxy.hasPort) {
        MacOSSystemProxy.setConfiguration({
          "HTTPSEnable": 1,
          "HTTPSProxy": proxy.host,
          "HTTPSPort": proxy.port,
        });
      }
      final index = CinemaCloudIndex(
        CinemaCloudConfig(
          openList: CinemaCloudConfig.endpoint(url ?? ''),
          dav: CinemaCloudConfig.endpoint(dav ?? ''),
          root: env['NAKU_TEST_ROOT'] ?? '/',
          openToken: env['NAKU_TEST_TOKEN'] ?? '',
          pan: CinemaCloudConfig.endpoint(env['NAKU_TEST_PANSOU'] ?? ''),
        ),
      );
      final search = CinemaOriginalSearch(
        cloudIndex: index,
        identity: (_) async => [],
        get: (_) async => null,
      );
      final engine = CinemaOriginalEngine();
      final clock = Stopwatch()..start();
      final lookup = search.findForPlayback(
        CinemaTitle(
          id: 'qa',
          sourceId: 'qa',
          title: env['NAKU_TEST_MOVIE'] ?? 'Big Buck Bunny',
          year: env['NAKU_TEST_YEAR'] ?? '2008',
          category: '电影',
        ),
        '正片',
        includeArchive: true,
      );
      final choice = await lookup
          .nextAvailable((m) => engine.preferred(m), playback: true)
          .timeout(const Duration(seconds: 18));
      expect(
        choice,
        isNotNull,
        reason: 'work=${lookup.work?.names}, errors=${lookup.cloudErrors}',
      );
      stdout.writeln(
        'FOUND ms=${clock.elapsedMilliseconds} bytes=${choice!.edition.size} source=${choice.edition.online?.source}',
      );
      final token = CancelToken();
      final ready = await engine.openPlayable(
        choice,
        cancel: token,
        measurePayload: true,
        allowSlow: env['NAKU_TEST_PINNED'] == '1',
        budget: const Duration(seconds: 24),
      );
      var media = ready.stream;
      stdout.writeln(
        'PRIMED ms=${clock.elapsedMilliseconds} sample=${media.startup}',
      );
      expect(media.url.host, '127.0.0.1');
      expect(media.headers, isEmpty);
      MediaKit.ensureInitialized(libmpv: lib);
      final buffer =
          (int.tryParse(env['NAKU_TEST_BUFFER_MIB'] ?? '') ?? 128) << 20;
      final player = Player(
        configuration: PlayerConfiguration(bufferSize: buffer),
      );
      try {
        final native = player.platform as NativePlayer;
        await configureNativePlayback(
          native,
          media.url,
          isCurrent: () => true,
          diskCache: false,
          bufferBytes: buffer,
        );
        await configureLocalOriginalPlayback(native);
        for (final pair in {
          'vo': 'null',
          'ao': 'null',
          'vid': 'auto',
        }.entries) {
          await native.setProperty(pair.key, pair.value);
        }
        // A completed seek command or a moved clock can still mean a frozen frame.
        // Require active video output and a further 400 ms of presentation.
        Future<int> decoded(Duration at) async {
          int? firstMs;
          Duration? firstPosition;
          final watch = Stopwatch()..start();
          while (watch.elapsed.inSeconds < 30) {
            final t = player.state.position;
            if (t > at &&
                t < at + const Duration(seconds: 4) &&
                !player.state.buffering &&
                await native.getProperty('seeking') == 'no' &&
                await native.getProperty('paused-for-cache') == 'no' &&
                await native.getProperty('vo-configured') == 'yes' &&
                (await native.getProperty(
                  'video-frame-info/picture-type',
                )).isNotEmpty) {
              firstMs ??= clock.elapsedMilliseconds;
              firstPosition ??= t;
              if (t - firstPosition >= const Duration(milliseconds: 400)) {
                return firstMs;
              }
            } else {
              firstMs = null;
              firstPosition = null;
            }
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          fail(
            'no decoded frame at $at, pos=${player.state.position}, read=${media.readActivity}',
          );
        }

        await player.open(Media(media.url.toString()));
        final firstMs = await decoded(Duration.zero);
        final w = await native.getProperty('video-params/w'),
            h = await native.getProperty('video-params/h');
        final audio = await native.getProperty('audio-codec-name');
        final duration = player.state.duration;
        stdout.writeln(
          'DECODED ms=$firstMs verified=${clock.elapsedMilliseconds} ${w}x$h audio=$audio duration=$duration pos=${player.state.position} read=${media.readActivity}',
        );
        expect(int.parse(w), greaterThanOrEqualTo(3840));
        expect(audio, isNotEmpty);
        expect(duration.inSeconds, greaterThan(90));
        for (final fraction in [.72, .19]) {
          final to = Duration(seconds: (duration.inSeconds * fraction).floor());
          final watch = Stopwatch()..start();
          final seekStart = clock.elapsedMilliseconds;
          await player.seek(to).timeout(const Duration(seconds: 6));
          final firstFrame = await decoded(to);
          stdout.writeln(
            'SEEK to=$to ms=${firstFrame - seekStart} verified=${watch.elapsedMilliseconds} pos=${player.state.position} read=${media.readActivity}',
          );
        }
        final alternate = env['NAKU_TEST_BACKUP_ROOT'];
        if (alternate != null && url != null) {
          final other =
              CinemaOriginalSearch(
                cloudIndex: CinemaCloudIndex(
                  CinemaCloudConfig(
                    openList: CinemaCloudConfig.endpoint(url),
                    root: alternate,
                    openToken: env['NAKU_TEST_TOKEN'] ?? '',
                  ),
                ),
                identity: (_) async => [],
                get: (_) async => null,
              ).findForPlayback(
                CinemaTitle(
                  id: 'qa',
                  sourceId: 'qa',
                  title: env['NAKU_TEST_MOVIE'] ?? 'Big Buck Bunny',
                  year: env['NAKU_TEST_YEAR'] ?? '2008',
                  category: '电影',
                ),
                '正片',
                includeArchive: true,
              );
          final replacement = await other
              .nextAvailable((m) => engine.preferred(m), playback: true)
              .timeout(const Duration(seconds: 12));
          expect(replacement!.edition.hash, isNot(choice.edition.hash));
          expect(replacement.matches.work.key, choice.matches.work.key);
          final race = OriginalPlaybackRace(
            first: replacement,
            nextCandidate: (_) => null,
            prepare: (selection, cancel) async => (await engine.openPlayable(
              selection,
              resumeAt: player.state.position,
              cancel: cancel,
              measurePayload: true,
            )).stream,
          )..prepareStandby();
          try {
            final wait = Stopwatch()..start();
            while (!race.hasPreparedBackup && wait.elapsed.inSeconds < 16) {
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            expect(race.hasSustainableBackup, isTrue);
            final at = player.state.position;
            final switchTime = Stopwatch()..start();
            // Force loss of the active response, then hand the decoder
            // the warm alternate at the recorded presentation timestamp.
            await media.close();
            media = (await race.take())!.stream;
            await player.open(Media(media.url.toString(), start: at));
            await decoded(at);
            final resumed = player.state.position;
            expect(await native.getProperty('video-params/w'), w);
            stdout.writeln(
              'RECOVER at=$at to=$resumed ms=${switchTime.elapsedMilliseconds} preparedMs=${wait.elapsedMilliseconds - switchTime.elapsedMilliseconds}',
            );
          } finally {
            race.close();
          }
        }
        final start = player.state.position;
        final watch = Stopwatch()..start();
        final seconds = int.tryParse(env['NAKU_TEST_SECONDS'] ?? '') ?? 120;
        var maxGap = 0, events = 0, lastTick = 0;
        var logged = -1;
        var pos = start, buffering = false;
        while (watch.elapsed.inSeconds < seconds) {
          if (watch.elapsed.inSeconds ~/ 10 > logged ||
              buffering != player.state.buffering) {
            logged = watch.elapsed.inSeconds ~/ 10;
            stdout.writeln(
              "TRACE ${watch.elapsed.inSeconds} ahead=${(player.state.buffer - player.state.position).inMilliseconds} pending=${player.state.buffering} read=${media.readActivity}",
            );
          }
          if (player.state.buffering && !buffering) events++;
          buffering = player.state.buffering;
          if (player.state.position > pos) {
            final gap = watch.elapsedMilliseconds - lastTick;
            if (gap > maxGap) maxGap = gap;
            pos = player.state.position;
            lastTick = watch.elapsedMilliseconds;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final tail = watch.elapsedMilliseconds - lastTick;
        if (tail > maxGap) maxGap = tail;
        final elapsed = pos - start;
        stdout.writeln(
          'PLAY wall=${watch.elapsedMilliseconds} advanced=${elapsed.inMilliseconds} maxGap=$maxGap rebuffers=$events read=${media.readActivity}',
        );
        expect(elapsed.inMilliseconds, greaterThan(seconds * 1000 - 1100));
        expect(maxGap, lessThan(1250));
        expect(events, 0);
      } finally {
        token.cancel();
        await player.dispose();
        await media.close();
      }
    },
    skip: (url == null && dav == null) || lib == null || !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
