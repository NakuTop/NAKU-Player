import 'dart:io';
import 'cinema_live_proxy.dart';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_external_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_online_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_season_subtitle_controller.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_catalogs.dart';
import 'package:media_kit/media_kit.dart';

// Only the remote catalogue is simulated. Exercise the real media_kit reader,
// mpv dispositions, subtitle file attachment and the controller's default apply.
class _Catalogue extends CinemaOnlineSubtitles {
  _Catalogue() : super(dio: Dio(), useFallbackCatalog: false);
  final queries = <String>[];
  final fetched = <String>[];
  static const filename = 'AHS.S10E03.AMZN.FLUX.srt';
  static const url = 'https://captions.invalid/$filename';

  @override
  Future<CinemaSubtitleCatalogResult> aggregate(
    String query,
    String type, {
    String imdbId = '',
    String year = '',
    int season = 1,
    int episode = 1,
    String language = 'zh-eng',
    String mediaRelease = '',
    void Function(List<Map<String, dynamic>> rows)? onVerified,
  }) async {
    queries.add('$type:$season:$episode:$language');
    return CinemaSubtitleCatalogResult([
      {
        'url': url,
        'subtitleFileName': filename,
        'lang': 'zh',
        'provider': 'fixture',
        'verified': true,
      },
    ], const {});
  }

  @override
  Future<String> download(String url, {String? archiveEntry}) async {
    fetched.add(url);
    return '1\n00:00:00,010 --> 00:00:19,900\n已匹配的第三集中文对白\n';
  }
}

Future<File> _movie(String ffmpeg, Directory root, bool embedded) async {
  final path = root.path;
  final movie = File('$path/AHS.S10E03.AMZN.FLUX.mkv');
  final text = [
    'English only',
    if (embedded) ...['强制标识', '完整中文对白'],
  ];
  for (var i = 0; i < text.length; i++) {
    await File(
      '$path/$i.srt',
    ).writeAsString('1\n00:00:00,010 --> 00:00:19,900\n${text[i]}\n');
  }
  final result = await Process.run(ffmpeg, [
    '-nostdin',
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=black:s=3840x2160:r=5:d=20',
    for (var i = 0; i < text.length; i++) ...['-i', '$path/$i.srt'],
    '-map',
    '0:v',
    for (var i = 0; i < text.length; i++) ...['-map', '${i + 1}:s'],
    '-an',
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-threads',
    '2',
    '-crf',
    '30',
    '-c:s',
    'srt',
    '-metadata:s:s:0',
    'language=eng',
    '-disposition:s:0',
    'default',
    if (embedded) ...[
      '-metadata:s:s:1',
      'language=chi',
      '-metadata:s:s:2',
      'language=chi',
      '-disposition:s:1',
      'forced',
      '-disposition:s:2',
      '0',
    ],
    movie.path,
  ]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  for (var i = 0; i < text.length; i++) {
    await File('$path/$i.srt').delete();
  }
  return movie;
}

// Opt in with NAKU_TEST_MPV (a loadable libmpv) and NAKU_TEST_FFMPEG.
// Generated silent fixtures run without any real account, network or display.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lib = Platform.environment['NAKU_TEST_MPV'] ?? '';
  final ffmpeg = Platform.environment['NAKU_TEST_FFMPEG'] ?? '';
  for (final embedded in [true, false]) {
    test(
      embedded
          ? 'original selects Chinese dialogue over a forced chi stream in real mpv'
          : 'English-only original activates the downloaded Chinese SRT in real mpv',
      () async {
        MediaKit.ensureInitialized(libmpv: lib);
        final root = await Directory.systemTemp.createTemp('naku-captions-');
        addTearDown(() => root.delete(recursive: true));
        final movie = await _movie(ffmpeg, root, embedded);
        final store = CinemaStore(
          file: File('${root.path}/library.json'),
          defaults: const [],
        );
        await store.load();
        addTearDown(() async {
          await store.flush();
          store.dispose();
        });
        final player = Player(
          configuration: const PlayerConfiguration(vo: 'null', libass: true),
        );
        addTearDown(() async {
          await closeCinemaExternalSubtitles(player);
          await player.dispose();
        });
        final native = player.platform as NativePlayer;
        for (final p in {
          'ao': 'null',
          'vid': 'auto',
          'sub-auto': 'no',
          'sid': 'no',
        }.entries) {
          await native.setProperty(p.key, p.value);
        }
        await player.open(Media(movie.path));
        final target = embedded ? '3' : '1';
        for (var i = 0; i < 200; i++) {
          if (player.state.tracks.subtitle.any((s) => s.id == target) &&
              player.state.position > Duration.zero) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        expect(await native.getProperty('video-params/w'), '3840');
        expect(await native.getProperty('video-params/h'), '2160');
        expect(await native.getProperty('sid'), 'no');
        if (embedded) {
          expect(await native.getProperty('track-list/2/forced'), 'yes');
          expect(await native.getProperty('track-list/3/forced'), 'no');
        }
        final client = _Catalogue();
        final controller = CinemaSeasonSubtitleController(
          player: player,
          store: store,
          originalPlayback: true,
          seriesIdentity: 'captions-fixture',
          mediaIdentity: 'captions-fixture-03',
          query: CinemaSubtitleQuery('美国恐怖故事', 'series', 10, 3),
          imdbId: 'tt1844624',
          mediaRelease: 'AHS.S10E03.AMZN.FLUX.mkv',
          client: client,
        );
        addTearDown(controller.close);
        await controller.load();
        final state = cinemaExternalSubtitleState(player);
        final sid = await native.getProperty('sid');
        final external = await native.getProperty(
          'current-tracks/sub/external',
        );
        stdout.writeln(
          'embedded=$embedded sid=$sid external=$external active=${state.active.value} queries=${client.queries} status=${controller.status.value}',
        );
        expect(sid, embedded ? '3' : '2');
        expect(external, embedded ? 'no' : 'yes');
        expect(state.active.value, !embedded);
        expect(client.queries, embedded ? isEmpty : ['series:10:3:zh']);
        expect(client.fetched, embedded ? isEmpty : [_Catalogue.url]);
        if (!embedded) {
          expect(state.normalizedSubtitle, contains('已匹配的第三集中文对白'));
        }
        expect(
          await native.getProperty('sub-visibility'),
          embedded ? 'yes' : 'no',
        );
        if (!embedded) {
          controller.beginManualSelection();
          await player.setSubtitleTrack(
            player.state.tracks.subtitle.firstWhere((t) => t.id == '1'),
          );
          for (var i = 0; i < 40 && state.active.value; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect(state.active.value, isFalse);
          expect(await native.getProperty('sub-visibility'), 'yes');
          expect(await native.getProperty('sid'), '1');
        }
        expect(player.state.playing, isTrue);
      },
      skip: !Platform.isMacOS || lib.isEmpty || ffmpeg.isEmpty,
      timeout: const Timeout(Duration(seconds: 50)),
    );
  }
  // Live catalogue + generated video: proves metadata-to-mpv handoff without
  // downloading the actual feature or assuming its timing matches the fixture.
  for (final fjord in [true, false]) {
    test(
      'movie lookup attaches verified Chinese dialogue to native playback ${fjord ? "峡湾" : "以他人之名"}',
      () async {
        await useLiveSystemProxy();
        await HttpOverrides.runWithHttpOverrides(() async {
          MediaKit.ensureInitialized(libmpv: lib);
          final root = await Directory.systemTemp.createTemp(
            'naku-live-captions-',
          );
          addTearDown(() => root.delete(recursive: true));
          final movie = await _movie(ffmpeg, root, false);
          final store = CinemaStore(
            file: File('${root.path}/library.json'),
            defaults: const [],
          );
          await store.load();
          addTearDown(() async {
            await store.flush();
            store.dispose();
          });
          final player = Player(
            configuration: const PlayerConfiguration(vo: 'null', libass: true),
          );
          addTearDown(() async {
            await closeCinemaExternalSubtitles(player);
            await player.dispose();
          });
          final mpv = player.platform as NativePlayer;
          await mpv.setProperty('ao', 'null');
          await mpv.setProperty('vid', 'auto');
          await mpv.setProperty('sub-auto', 'no');
          await player.open(Media(movie.path));
          for (
            var i = 0;
            i < 160 && player.state.position == Duration.zero;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
          expect(await mpv.getProperty('video-params/w'), '3840');
          expect(await mpv.getProperty('video-params/h'), '2160');
          expect(await mpv.getProperty('idle-active'), 'no');
          await player.pause();
          final session = cinemaExternalSubtitleState(player);
          final controller = CinemaSeasonSubtitleController(
            player: player,
            store: store,
            seriesIdentity: 'live-movie',
            mediaIdentity: 'synthetic-english-only',
            originalPlayback: true,
            query: CinemaSubtitleQuery.parse(
              fjord ? '峡湾' : '以他人之名',
              category: '电影',
            ),
            year: '2026',
            imdbId: fjord ? 'tt35410859' : 'tt38973703',
            mediaRelease: fjord ? 'Fjord.2026.2160p.WEB-DL.SDR' : '',
            originalNames: fjord
                ? const ['Fjord']
                : const ['Proxies', 'En nombre de otro'],
          );
          addTearDown(controller.close);
          await controller.load();
          expect(session.active.value, isTrue, reason: controller.status.value);
          expect(await mpv.getProperty('current-tracks/sub/external'), 'yes');
          expect(session.cues.length, greaterThan(100));
          expect(
            cinemaVerifiedChineseDialogue(session.normalizedSubtitle),
            isTrue,
          );
          expect(await mpv.getProperty('sub-visibility'), 'no');
          expect(player.state.playing, isFalse);
          stdout.writeln(
            'online external track ${await mpv.getProperty("sid")}, ${session.cues.length} cues, ${controller.status.value}',
          );
        }, _Production());
      },
      skip:
          !Platform.isMacOS ||
          lib.isEmpty ||
          ffmpeg.isEmpty ||
          !const bool.fromEnvironment('NAKU_MAC_SUBTITLE_LIVE'),
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}

class _Production extends HttpOverrides {}
