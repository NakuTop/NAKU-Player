import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_classic_sources.dart';
import 'package:kazumi/features/cinema/cinema_media_source.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/services/player/native_playback_setup.dart';
import 'package:media_kit/media_kit.dart';

import 'cinema_live_proxy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lib = Platform.environment['NAKU_TEST_MPV'] ?? '';
  for (final (name, year, category, aliases, expected, index) in [
    ('二人世界', '1970', '电视剧', '', 26, 0),
    ('二人世界', '1970', '电视剧', '', 26, 1),
    ('三口之家', '1968', '电视剧', '', 4, 0),
    ('小城之春', '1948', '电影', '', 1, 0),
    ('神女', '1934', '电影', '', 1, 0),
    (
      '月球旅行记',
      '1902',
      '电影',
      'A Trip to the Moon / Le Voyage dans la Lune',
      0,
      0,
    ),
  ]) {
    test(
      'native public playback $name selection $index',
      () async {
        final prior = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prior);
        await useLiveSystemProxy();
        MediaKit.ensureInitialized(libmpv: lib);
        final lookup = CinemaClassicSources();
        addTearDown(lookup.close);
        final choices = await lookup.search(
          CinemaTitle(
            id: '1',
            sourceId: 'douban-discovery',
            title: name,
            year: year,
            category: category,
            aliases: aliases,
          ),
        );
        expect(choices, isNotEmpty, reason: 'no usable candidate');
        final choice = choices.firstWhere(
          (item) => item.source.name == (expected == 0 ? '公开片库' : 'B站'),
        );
        lookup.close();
        // Round-trip as if the app was reopened. Only stable references persist.
        final reopened = CinemaTitle.fromJson(choice.title.toJson());
        final route = reopened.routes.first;
        if (expected != 0) expect(route.episodes.length, expected);
        final episode = route.episodes[index];
        final resolved = await resolveCinemaMedia(
          source: cinemaDirectSource,
          route: route,
          episode: episode,
          resolve: (_, _) => throw StateError('must not open web resolver'),
        );
        final player = Player(
          configuration: const PlayerConfiguration(vo: 'null'),
        );
        addTearDown(player.dispose);
        final native = player.platform as NativePlayer;
        await configureNativePlayback(
          native,
          Uri.parse(resolved.url),
          isCurrent: () => true,
          automaticRoute: true,
          diskCache: false,
          mediaHeaders: resolved.headers,
        );
        for (final entry in {
          'ao': 'null',
          'aid': 'no',
          'vid': 'auto',
          'cache': 'no',
          'sid': 'no',
          'sub-auto': 'no',
        }.entries) {
          await native.setProperty(entry.key, entry.value);
        }
        final watch = Stopwatch()..start();
        await player.open(Media(resolved.url, httpHeaders: resolved.headers));
        Future<void> until(bool Function() started) async {
          for (var i = 0; i < 350 && !started(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          expect(started(), isTrue, reason: 'no advancing video clock');
        }

        await until(
          () =>
              player.state.position.inMilliseconds > 200 &&
              player.state.duration.inSeconds > 40,
        );
        final start = watch.elapsedMilliseconds;
        final width = await native.getProperty('video-params/w');
        final height = await native.getProperty('video-params/h');
        expect(int.tryParse(width), greaterThan(0));
        final middle = player.state.duration.inSeconds ~/ 2;
        watch.reset();
        await player.seek(Duration(seconds: middle));
        await until(
          () => player.state.position.inMilliseconds > middle * 1000 + 300,
        );
        final a = player.state.position;
        await until(
          () => player.state.position - a > const Duration(milliseconds: 350),
        );
        stdout.writeln(
          'Native $name ${episode.name}, ${width}x$height, clock >200ms in ${start}ms, midpoint $middle s +700ms in ${watch.elapsedMilliseconds}ms',
        );
      },
      skip:
          !Platform.isMacOS ||
          lib.isEmpty ||
          Platform.environment['NAKU_PUBLIC_PLAYBACK_LIVE'] != '1',
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
