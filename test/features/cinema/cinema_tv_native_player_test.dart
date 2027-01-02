import 'dart:async';
import 'dart:io';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_season_subtitle_controller.dart';
import 'package:kazumi/features/cinema/cinema_online_subtitles.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:kazumi/features/cinema/cinema_tv_native_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/tv-native-player');
  late StreamController<dynamic> events;
  late List<MethodCall> calls;
  late CinemaTVNativePlayer player;
  setUp(() {
    events = StreamController<dynamic>.broadcast();
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'screenshot') return Uint8List.fromList([1, 2, 3]);
          return null;
        });
    player = CinemaTVNativePlayer(channel: channel, events: events.stream);
  });
  tearDown(() async {
    await player.dispose();
    await events.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<CinemaSeasonSubtitleController> captions() async {
    final dir = await Directory.systemTemp.createTemp('naku-embedded-');
    final store = CinemaStore(file: File('${dir.path}/library.json'), defaults: const []);
    await store.load();
    final controller = CinemaSeasonSubtitleController(
      player: player,
      store: store,
      seriesIdentity: 'same movie',
      mediaIdentity: 'same edition',
      query: const CinemaSubtitleQuery('Fixture', 'movie', 1, 1),
      originalPlayback: true,
    );
    addTearDown(() async {
      controller.close();
      await store.flush();
      await dir.delete(recursive: true);
    });
    return controller;
  }

  Future<void> tracks({bool selected = false, String id = '2:0', bool clear = false}) async {
    events.add({
      'id': player.id,
      'tracks': [
        if (!clear) ...[
          {'type': 'subtitle', 'id': '1:0', 'language': 'zh', 'label': '标识', 'role': 'forced'},
          {'type': 'subtitle', 'id': id, 'language': 'zh', 'label': '简体中文',
            'codec': 'application/x-subrip', 'selected': selected},
        ],
      ],
    });
    await Future<void>.delayed(Duration.zero);
  }

  test('TV caption menu drops stale track and restores after group loss', () async {
    final auto = await captions();
    await tracks(selected: true);
    await auto.load();
    calls.clear();
    await tracks(clear: true);
    expect(player.state.track.subtitle.id, 'auto');
    await auto.onEmbeddedTracksChanged();
    await tracks();
    await auto.onEmbeddedTracksChanged();
    expect(calls.where((c) => c.method == 'track').single.arguments['track'], '2:0');
    await tracks(selected: true);
    await auto.onEmbeddedTracksChanged();
    expect(calls.where((c) => c.method == 'track').length, 1);
    expect(player.state.track.subtitle.codec, 'application/x-subrip');
  });

  test('TV caption automatic selection re-enables Chinese even after off', () async {
    final auto = await captions();
    await tracks();
    await auto.setAutomaticEnabled(false);
    await player.setSubtitleTrack(SubtitleTrack.auto());
    await auto.rememberNativeSelection(SubtitleTrack.auto());
    expect(auto.automaticEnabled, isTrue);
    expect(player.state.track.subtitle.id, '2:0');
    await auto.setAutomaticEnabled(false);
    await tracks(clear: true);
    await tracks(id: '4:0');
    await auto.onEmbeddedTracksChanged();
    expect(player.state.track.subtitle.id, 'no');
  });

  test('TV caption manual language survives re-index, never replaces external selection', () async {
    final auto = await captions();
    await tracks(selected: true);
    await auto.rememberNativeSelection(player.state.track.subtitle);
    await tracks(id: '4:0');
    await auto.onEmbeddedTracksChanged();
    expect(player.state.track.subtitle.id, '4:0');
    auto.beginManualSelection();
    await player.setSubtitleTrack(SubtitleTrack.data('local'));
    await tracks(id: '3:0', selected: true);
    await auto.onEmbeddedTracksChanged();
    expect(player.state.track.subtitle.data, isTrue);
  });

  test('only a known positive Mini media rate requests look-behind at creation', () async {
    await Future<void>.delayed(Duration.zero);
    expect(calls.first.arguments.containsKey('miniDirectMbps'), isFalse);
    for (final rate in [16.5, 0.0, -1.0, double.nan, double.infinity]) {
      final next = CinemaTVNativePlayer(channel: channel, events: events.stream, miniDirectMbps: rate);
      await Future<void>.delayed(Duration.zero);
      final args = calls.lastWhere((c) => c.method == 'create').arguments;
      expect(args['miniDirectMbps'], rate == 16.5 ? 16.5 : null);
      await next.dispose();
    }
  });

  test('only direct files confirmed seekable in this media epoch can jump beyond the buffer', () async {
    player.originalPlayback = true;
    player.miniDirect = true;
    player.measuredSlowMini = true;
    const target = Duration(minutes: 5);
    const url = 'http://127.0.0.1:9834/sample.mkv';
    await player.open(Media(url));
    expect(calls.last.arguments['indexedMini'], true);
    expect(calls.last.arguments['measuredSlowMini'], true);
    Future<void> snapshot(int epoch, {bool first = true, bool indexed = true}) async {
      events.add({'id': player.id, 'mediaEpoch': epoch, 'indexedOriginal': indexed,
        'durationMs': 600000, 'bufferMs': 3000, 'firstFrame': first});
      await Future<void>.delayed(Duration.zero);
    }
    await snapshot(1, first: false);
    expect(player.canSeekMiniLocally(target), isFalse);
    await snapshot(1);
    expect(player.canSeekMiniLocally(target), isTrue);
    expect(player.canSeekMiniLocally(const Duration(minutes: 12)), isFalse);
    await player.open(Media(url));
    await snapshot(1);
    expect(player.canSeekMiniLocally(target), isFalse);
    await snapshot(2, indexed: false);
    expect(player.canSeekMiniLocally(target), isFalse);
    player.miniOffset = Duration.zero;
    player.miniDuration = const Duration(minutes: 20);
    await player.open(Media('http://127.0.0.1:9834/index.m3u8'));
    expect(calls.last.arguments['indexedMini'], isNull);
    expect(calls.last.arguments['measuredSlowMini'], isNull);
    await snapshot(3);
    expect(player.canSeekMiniLocally(target), isFalse);
  });

  test(
    'mini HLS translates Media3 positions, seek, buffer and duration',
    () async {
      final lengths = <Duration>[];
      final sub = player.stream.duration.listen(lengths.add);
      const url = 'http://192.168.1.5/index.m3u8';
      player.miniOffset = const Duration(minutes: 18);
      player.miniDuration = const Duration(minutes: 90);
      await player.open(Media(url, start: const Duration(seconds: 1083)));
      expect(calls.last.arguments['positionMs'], 3000);
      expect(player.state.position, const Duration(seconds: 1083));
      expect(player.state.duration, const Duration(minutes: 90));
      events.add({
        'id': player.id,
        'positionMs': 5000,
        'durationMs': 18000,
        'bufferMs': 12000,
      });
      events.add({'id': player.id, 'playing': true});
      await Future<void>.delayed(Duration.zero);
      expect(player.state.position, const Duration(seconds: 1085));
      expect(player.state.buffer, const Duration(seconds: 1092));
      expect(lengths, [const Duration(minutes: 90)]);
      await player.seek(const Duration(seconds: 1090));
      expect(calls.last.arguments['positionMs'], 10000);
      await player.seek(const Duration(seconds: 1050));
      expect(calls.last.arguments['positionMs'], 0);
      await sub.cancel();
    },
  );

  test('a provisional seek ack cannot erase the original resume clock', () async {
    player.originalPlayback = true;
    const target = Duration(minutes: 37, seconds: 17);
    await player.open(
      Media('http://127.0.0.1:5862/t/video.mkv', start: target),
    );
    events.add({'id': player.id, 'positionMs': target.inMilliseconds});
    events.add({'id': player.id, 'firstFrame': true, 'positionMs': 0});
    events.add({'id': player.id, 'positionMs': 1600});
    await Future<void>.delayed(Duration.zero);
    expect(player.state.position, target);
    await player.seek(Duration.zero);
    events.add({'id': player.id, 'positionMs': 0});
    await Future<void>.delayed(Duration.zero);
    expect(player.state.position, Duration.zero);
  });

  test('a Mini keyframe offset and the full seek bar use different clocks', () async {
    player.originalPlayback = true;
    player.miniOffset = const Duration(milliseconds: 6299148);
    player.miniDuration = const Duration(hours: 3);
    const target = Duration(minutes: 105);
    await player.open(Media('http://127.0.0.1:5862/t/index.m3u8', start: target));
    expect(calls.last.arguments['positionMs'], 852);
    events.add({'id': player.id, 'positionMs': 852, 'firstFrame': true,
        'durationMs': 18000, 'bufferMs': 12000});
    await Future<void>.delayed(Duration.zero);
    expect(player.state.position, target);
    expect(player.state.duration, const Duration(hours: 3));
    expect(player.canSeekMiniLocally(target + const Duration(seconds: 10)), isTrue);
    expect(player.canSeekMiniLocally(target + const Duration(seconds: 15)), isFalse);
    expect(player.canSeekMiniLocally(const Duration(minutes: 15)), isFalse);
    expect(player.canSeekMiniLocally(const Duration(minutes: 140)), isFalse);
    events.add({'id': player.id, 'positionMs': 10852, 'miniBehindMs': 6000});
    await Future<void>.delayed(Duration.zero);
    expect(player.canSeekMiniLocally(target + const Duration(seconds: 5)), isTrue);
    expect(player.canSeekMiniLocally(target + const Duration(seconds: 3)), isFalse);
    events.add({'id': player.id, 'positionMs': 10852, 'miniBehindMs': 0});
    await Future<void>.delayed(Duration.zero);
    expect(player.canSeekMiniLocally(target + const Duration(seconds: 5)), isFalse);
  });

  test(
    'growing Mini HLS must not count the transcoded prefix as film length',
    () async {
      player.miniOffset = const Duration(seconds: 30);
      await player.open(Media('http://192.168.1.5/index.m3u8'));
      expect(calls.last.arguments['positionMs'], 0);
      expect(player.state.position, const Duration(seconds: 30));
      events.add({'id': player.id, 'durationMs': 20000, 'positionMs': 1000});
      await Future<void>.delayed(Duration.zero);
      expect(player.state.duration, Duration.zero);
      events.add({'id': player.id, 'durationMs': 48000, 'bufferMs': 12500});
      await Future<void>.delayed(Duration.zero);
      expect(player.state.duration, Duration.zero);
      expect(player.state.buffer, const Duration(milliseconds: 42500));
      events.add({'id': player.id, 'finalWindowMs': 7200000});
      await Future<void>.delayed(Duration.zero);
      expect(player.state.duration, const Duration(seconds: 7230));
      player.miniOffset = null;
      await player.open(
        Media(
          'https://fixture.invalid/file.mp4',
          start: const Duration(seconds: 31),
        ),
      );
      expect(calls.last.arguments['positionMs'], 31000);
      events.add({
        'id': player.id,
        'mediaEpoch': 2,
        'positionMs': 32000,
        'durationMs': 80000,
        'bufferMs': 36000,
      });
      events.add({'id': player.id, 'mediaEpoch': 1, 'positionMs': 2000});
      await Future<void>.delayed(Duration.zero);
      expect(player.state.position, const Duration(seconds: 32));
      expect(player.state.duration, const Duration(seconds: 80));
      expect(player.state.buffer, const Duration(seconds: 36));
    },
  );

  test('zero or stale film length never obscures non-Mini playback', () async {
    player.miniOffset = Duration.zero;
    player.miniDuration = Duration.zero;
    await player.open(Media('http://127.0.0.1:60000/x/index.m3u8'));
    events.add({
      'id': player.id,
      'positionMs': 258000,
      'durationMs': 286000,
      'bufferMs': 272000,
    });
    await Future<void>.delayed(Duration.zero);
    expect(player.state.duration, Duration.zero);
    expect(player.state.buffer, const Duration(seconds: 272));
    player.miniOffset = null;
    player.miniDuration = const Duration(minutes: 102);
    await player.open(Media('https://fixture.invalid/file.mp4'));
    events.add({'id': player.id, 'durationMs': 5400000});
    await Future<void>.delayed(Duration.zero);
    expect(player.state.duration, const Duration(minutes: 90));
  });

  test('implements Player without allocating the mpv NativePlayer', () async {
    final Player api = player;
    expect(api.platform, same(player));
    expect(api.platform, isNot(isA<NativePlayer>()));
    expect(await api.handle, player.id);
  });
  test('exports a frame from the active native surface', () async {
    expect(await player.screenshot(format: 'image/png'), [1, 2, 3]);
    final capture = calls.lastWhere((c) => c.method == 'screenshot');
    expect(capture.arguments, {'id': player.id, 'format': 'image/png'});
  });

  test(
    'the original buffer profile is sent only for local peer playback',
    () async {
      player.originalPlayback = true;
      await player.open(Media('http://127.0.0.1:30123/temporary/video.mkv'));
      expect(calls.last.arguments['originalPlayback'], true);
      await player.open(Media('https://fixture.invalid/video.mkv'));
      expect(calls.last.arguments['originalPlayback'], false);
      player.originalPlayback = false;
      await player.open(Media('http://127.0.0.1:30123/fallback/video.mp4'));
      expect(calls.last.arguments['originalPlayback'], false);
    },
  );

  test('TV rejects retired size, frame and error packets on retry', () async {
    final failures = <String>[];
    final sub = player.stream.error.listen(failures.add);
    final first = player.waitUntilFirstFrameRendered;
    await player.open(Media('https://fixture.invalid/first.mp4'));
    events.add({
      'id': player.id,
      'mediaEpoch': 1,
      'width': 3840,
      'height': 2160,
      'firstFrame': true,
    });
    await first;
    await player.open(Media('https://fixture.invalid/next.mp4'));
    final epoch = calls.last.arguments['mediaEpoch'];
    expect(epoch, 2);
    var ready = false;
    unawaited(player.waitUntilFirstFrameRendered.then((_) => ready = true));
    events.add({
      'id': player.id,
      'mediaEpoch': 1,
      'width': 3840,
      'height': 2160,
      'firstFrame': true,
      'error': 'old error',
    });
    await Future<void>.delayed(Duration.zero);
    expect(player.state.width, 0);
    expect(ready, false);
    expect(failures, isEmpty);
    events.add({
      'id': player.id,
      'mediaEpoch': epoch,
      'width': 1920,
      'height': 800,
      'firstFrame': true,
    });
    await player.waitUntilFirstFrameRendered;
    expect(player.state.height, 800);
    expect(ready, true);
    await player.stop();
    events.add({'id': player.id, 'mediaEpoch': epoch, 'error': 'retired'});
    await Future<void>.delayed(Duration.zero);
    expect(failures, isEmpty);
    await sub.cancel();
  });

  test(
    'open preserves signed request headers, seek position and paused intent',
    () async {
      final positions = <Duration>[];
      final subscription = player.stream.position.listen(positions.add);
      player.mediaMimeType = 'application/x-mpegURL';
      await player.open(
        Media(
          'http://192.168.1.3/movie.mkv',
          start: const Duration(seconds: 47),
          httpHeaders: {'Authorization': 'fixture'},
        ),
        play: false,
      );
      final open = calls.singleWhere((c) => c.method == 'open');
      expect(open.arguments, containsPair('positionMs', 47000));
      expect(open.arguments, containsPair('mimeType', 'application/x-mpegURL'));
      expect(open.arguments, containsPair('play', false));
      expect(open.arguments['headers'], {'Authorization': 'fixture'});
      expect(player.state.playing, false);
      expect(player.state.buffering, true);
      await Future<void>.delayed(Duration.zero);
      expect(positions, contains(const Duration(seconds: 47)));
      await subscription.cancel();
    },
  );
  test(
    'native caption panel clearance changes and resets without reopen',
    () async {
      await player.open(Media('https://fixture.invalid/movie.mkv'));
      calls.clear();
      await player.setSubtitleBottomFraction(.08, rightInsetFraction: .4);
      await player.setSubtitleBottomFraction(.08, rightInsetFraction: .4);
      await player.setSubtitleBottomFraction(.08);
      expect(calls.map((c) => c.method), ['captionInset', 'captionInset']);
      expect(calls.map((c) => c.arguments['rightInsetFraction']), [.4, 0]);
      expect(player.state.playing, true);
    },
  );

  test(
    'offline downloads reach Media3 as file URIs with literal reserved characters',
    () async {
      final uri = Uri.file('/data/user/0/naku/离线/第 1 集 #100%.mp4');
      await player.open(Media(uri.toString()));
      expect(calls.last.method, 'open');
      expect(calls.last.arguments['url'], uri.toString());
      expect(calls.last.arguments['proxy'], isNull);
    },
  );
  test(
    'caption clearance is bounded, coalesced and preserves video intent',
    () async {
      await player.open(Media('https://fixture.invalid/movie.mkv'));
      calls.clear();
      await player.setSubtitleBottomFraction(168 / 720);
      await player.setSubtitleBottomFraction(168 / 720);
      await player.setSubtitleBottomFraction(3);
      await player.setSubtitleBottomFraction(double.nan);
      expect(calls.map((c) => c.method), [
        'captionInset',
        'captionInset',
        'captionInset',
      ]);
      expect(calls.map((c) => c.arguments['fraction']), [168 / 720, .45, .08]);
      expect(player.state.playing, true);
    },
  );
  test('route metrics belong to the active media epoch only', () async {
    final updates = <CinemaTVRouteMetrics>[];
    player.onRouteMetrics = updates.add;
    await player.open(Media('https://fixture.invalid/one.m3u8'));
    Map<String, dynamic> packet(int epoch) => {
      'id': player.id,
      'mediaEpoch': epoch,
      'tvDiagnostics': {
        'phase': 'playing',
        'time': 1234,
        'segment': epoch,
        'route': {
          'playedMs': 8765,
          'rebufferMs': 400,
          'rebufferCount': 1,
          'mediaBitrateBps': 3000000,
          'networkMbps': 7.5,
          'networkBytes': 600000,
          'mediaBytes': 1200000,
          'mediaReadMs': 800,
        },
      },
    };
    events.add(packet(1));
    await Future<void>.delayed(Duration.zero);
    expect(updates.single.playedMs, 8765);
    expect(player.routeMetrics.networkMbps, 7.5);
    expect(player.routeMetrics.mediaBytes, 1200000);
    expect(player.routeMetrics.networkBytes, 600000);
    expect(player.routeMetrics.rebufferMs, 400);
    await player.open(Media('https://fixture.invalid/two.m3u8'));
    events.add(packet(1));
    events.add({...packet(2), 'id': player.id + 1});
    await Future<void>.delayed(Duration.zero);
    expect(player.routeMetrics.playedMs, 0);
    expect(player.routeMetrics.networkMbps, 0);
    events.add({...packet(2), 'error': 'connection lost'});
    events.add(packet(2));
    await Future<void>.delayed(Duration.zero);
    expect(updates, hasLength(1));
    await player.open(Media('https://fixture.invalid/three.m3u8'));
    await player.stop();
    events.add(packet(3));
    await Future<void>.delayed(Duration.zero);
    expect(updates, hasLength(1));
  });

  test(
    'diagnostic-only packets reach the HUD without updating the media clock',
    () async {
      final positions = <Duration>[];
      final sub = player.stream.position.listen(positions.add);
      var updates = 0;
      player.diagnostics.addListener(() => updates++);
      final sample = {
        'segment': 1,
        'time': 2000,
        'phase': 'paused',
        'ahead': 1500,
        'hz': 60.0,
      };
      events.add({'id': player.id + 1, 'tvDiagnostics': sample});
      events.add({'id': player.id, 'tvDiagnostics': sample});
      await Future<void>.delayed(Duration.zero);
      expect(updates, 1);
      expect(player.diagnostics.status, '已暂停');
      expect(positions, isEmpty);
      await sub.cancel();
    },
  );

  test(
    'track roles and decoder support travel with the current Media3 track list',
    () async {
      events.add({
        'id': player.id,
        'tracks': [
          {
            'id': '1:0',
            'type': 'audio',
            'language': 'eng',
            'role': 'commentary',
            'supported': true,
          },
          {'id': '1:1', 'type': 'audio', 'language': 'eng', 'supported': false},
          {
            'id': '2:0',
            'type': 'subtitle',
            'language': 'eng',
            'role': 'forced',
            'supported': true,
          },
          {
            'id': '2:1',
            'type': 'subtitle',
            'language': 'eng',
            'role': 'sdh',
            'supported': false,
          },
        ],
      });
      await Future<void>.delayed(Duration.zero);
      expect(player.trackRole('audio', '1:0'), 'commentary');
      expect(player.trackRole('subtitle', '2:0'), 'forced');
      expect(
        player.supportsSubtitleTrack(player.state.tracks.subtitle.last),
        isFalse,
      );
      expect(
        player.supportsAudioTrack(player.state.tracks.audio.last),
        isFalse,
      );
      events.add({
        'id': player.id,
        'tracks': [
          {'id': '1:0', 'type': 'audio', 'language': 'fra', 'supported': true},
        ],
      });
      await Future<void>.delayed(Duration.zero);
      expect(player.trackRole('audio', '1:0'), isNull);
      expect(player.state.tracks.subtitle.where((t) => t.id == '2:1'), isEmpty);
    },
  );

  test('dimensions cannot complete the first-frame gate', () async {
    var rendered = false;
    unawaited(player.waitUntilFirstFrameRendered.then((_) => rendered = true));
    events.add({'id': player.id, 'width': 3840, 'height': 2160});
    await Future<void>.delayed(Duration.zero);
    expect(rendered, false);
    events.add({'id': player.id + 1, 'firstFrame': true});
    await Future<void>.delayed(Duration.zero);
    expect(rendered, false);
    events.add({'id': player.id, 'firstFrame': true});
    await player.waitUntilFirstFrameRendered;
    expect(rendered, true);
  });
  test(
    'buffering retains play intent and updates real playback state streams',
    () async {
      events.add({
        'id': player.id,
        'positionMs': 12000,
        'durationMs': 90000,
        'bufferMs': 22000,
        'playing': true,
        'buffering': true,
        'completed': false,
      });
      await Future<void>.delayed(Duration.zero);
      expect(player.state.position, const Duration(seconds: 12));
      expect(player.state.buffer, const Duration(seconds: 22));
      expect(player.state.playing, true);
      expect(player.state.buffering, true);
      await player.playOrPause();
      expect(calls.last.method, 'pause');
    },
  );
  test(
    'native tracks map to embedded subtitle and preserve external data selection',
    () async {
      events.add({
        'id': player.id,
        'tracks': [
          {
            'id': '2:0',
            'type': 'subtitle',
            'label': '中文',
            'language': 'zh',
            'selected': true,
          },
        ],
      });
      await Future<void>.delayed(Duration.zero);
      expect(player.state.tracks.subtitle.last.id, '2:0');
      await player.setSubtitleTrack(SubtitleTrack.data('fixture'));
      expect(calls.last.arguments['track'], 'no');
      expect(player.state.track.subtitle.data, true);
    },
  );
  test(
    'seek clamps negatives, dispose is idempotent and late events ignored',
    () async {
      await player.seek(const Duration(seconds: -5));
      expect(calls.last.arguments['positionMs'], 0);
      await player.dispose();
      events.add({'id': player.id, 'positionMs': 45000});
      await Future<void>.delayed(Duration.zero);
      await player.dispose();
      expect(calls.where((c) => c.method == 'dispose'), hasLength(1));
      expect(player.state.position, Duration.zero);
    },
  );
  test(
    'public online streams serialize an explicitly selected proxy',
    () async {
      player.httpProxy = Uri.parse('socks5://127.0.0.1:1080');
      await player.open(Media('https://media.example/movie.mp4'));
      final args = calls.singleWhere((c) => c.method == 'open').arguments;
      expect(args['proxy'], {
        'scheme': 'socks5',
        'host': '127.0.0.1',
        'port': 1080,
      });
    },
  );
  test(
    'NAS loopback and private redirect targets always bypass selected proxy',
    () {
      for (final host in [
        '127.0.0.1',
        '192.168.1.9',
        '10.1.2.3',
        '172.31.2.4',
        '169.254.8.3',
        '100.64.1.2',
        'nas.local',
        'NAS',
        '[::1]',
        '[fd01::23]',
        '[fe80::11]',
      ]) {
        expect(
          cinemaTVNativeProxyArguments(
            Uri.parse('http://$host/movie.mkv'),
            Uri.parse('http://proxy.example:8080'),
          ),
          isNull,
          reason: host,
        );
      }
      expect(
        cinemaTVNativeBypassesProxy(Uri.parse('https://fccdn.example/movie')),
        false,
      );
      expect(
        cinemaTVNativeBypassesProxy(Uri.parse('https://172.32.0.1/movie')),
        false,
      );
    },
  );
  test(
    'unsupported proxy never silently opens public media directly',
    () async {
      player.httpProxy = Uri.parse('https://proxy.example:8443');
      await expectLater(
        player.open(Media('https://media.example/movie.mp4')),
        throwsFormatException,
      );
      expect(calls.where((c) => c.method == 'open'), isEmpty);
    },
  );
  test('TV embedded cue bridge strips style tags before notifying Flutter', () async {
    final history = <List<String>>[];
    final watch = player.stream.subtitle.listen(history.add);
    for (final cue in [r'{\an8}第一句\NLine {1}', r'{\fs24}第一句\NLine {1}']) {
      events.add({'id': player.id, 'cues': [cue]});
    }
    await Future<void>.delayed(Duration.zero);
    expect(history, [['第一句\nLine {1}']]);
    expect(player.state.subtitle, ['第一句\nLine {1}']);
    events.add({'id': player.id, 'cues': [r'{\an8}']});
    await Future<void>.delayed(Duration.zero);
    expect(player.state.subtitle, isEmpty);
    await watch.cancel();
  });

  test(
    'duplicate metadata snapshots keep PlayerState identity and queue no unchanged streams',
    () async {
      final counts = <String, int>{};
      final subscriptions = <StreamSubscription<dynamic>>[];
      void observe(String name, Stream<dynamic> stream) {
        subscriptions.add(
          stream.listen(
            (_) => counts.update(name, (n) => n + 1, ifAbsent: () => 1),
          ),
        );
      }

      observe('position', player.stream.position);
      observe('duration', player.stream.duration);
      observe('width', player.stream.width);
      observe('height', player.stream.height);
      observe('subtitle', player.stream.subtitle);
      observe('tracks', player.stream.tracks);
      Map<String, dynamic> snapshot() => {
        'id': player.id,
        'positionMs': 5000,
        'durationMs': 120000,
        'bufferMs': 20000,
        'playing': true,
        'buffering': false,
        'completed': false,
        'width': 3840,
        'height': 2160,
        'cues': ['same caption'],
        'tracks': [
          {'id': '2:0', 'type': 'subtitle', 'label': '中文', 'selected': true},
        ],
      };
      events.add(snapshot());
      await Future<void>.delayed(Duration.zero);
      final stable = player.state;
      final before = Map<String, int>.of(counts);
      for (var i = 0; i < 120; i++) {
        events.add(snapshot());
      }
      await Future<void>.delayed(Duration.zero);
      expect(player.state, same(stable));
      expect(counts, before);
      expect(counts.values.every((value) => value == 1), true);
      for (final sub in subscriptions) {
        await sub.cancel();
      }
    },
  );
  test(
    'delta packets preserve independent dimensions and the exact 250ms subtitle clock',
    () async {
      final positions = <int>[];
      final sub = player.stream.position.listen(
        (value) => positions.add(value.inMilliseconds),
      );
      events.add({'id': player.id, 'width': 3840, 'height': 2160});
      events.add({'id': player.id, 'width': 4096});
      for (var ms = 250; ms <= 1000; ms += 250) {
        events.add({'id': player.id, 'positionMs': ms});
      }
      events.add({'id': player.id, 'positionMs': 5000, 'playing': false});
      await Future<void>.delayed(Duration.zero);
      expect(player.state.width, 4096);
      expect(player.state.height, 2160);
      expect(positions, [250, 500, 750, 1000, 5000]);
      expect(player.state.playing, false);
      await sub.cancel();
    },
  );
  test(
    'all changed fields commit together before stream listeners run',
    () async {
      PlayerState? observed;
      final sub = player.stream.position.listen((_) => observed = player.state);
      events.add({
        'id': player.id,
        'positionMs': 90000,
        'durationMs': 90000,
        'bufferMs': 90000,
        'playing': false,
        'buffering': false,
        'completed': true,
        'width': 1920,
        'height': 1080,
        'cues': [],
      });
      await Future<void>.delayed(Duration.zero);
      expect(observed, same(player.state));
      expect(observed!.position, const Duration(seconds: 90));
      expect(observed!.duration, const Duration(seconds: 90));
      expect(observed!.completed, true);
      expect(observed!.width, 1920);
      await sub.cancel();
    },
  );
  test(
    'track replay preserves external data and changed native labels still update',
    () async {
      Map<String, dynamic> tracks(String label) => {
        'id': player.id,
        'tracks': [
          {'id': '2:0', 'type': 'subtitle', 'label': label, 'selected': true},
        ],
      };
      events.add(tracks('Original'));
      await Future<void>.delayed(Duration.zero);
      await player.setSubtitleTrack(SubtitleTrack.data('fixture'));
      events.add(tracks('Original'));
      await Future<void>.delayed(Duration.zero);
      expect(player.state.track.subtitle.data, true);
      events.add(tracks('Updated'));
      await Future<void>.delayed(Duration.zero);
      expect(player.state.tracks.subtitle.last.title, 'Updated');
      expect(player.state.track.subtitle.data, true);
    },
  );
  test(
    'first-frame and repeated terminal error deltas do not allocate playback state',
    () async {
      final initial = player.state;
      final errors = <String>[];
      final sub = player.stream.error.listen(errors.add);
      events.add({'id': player.id, 'firstFrame': true});
      events.add({'id': player.id, 'error': 'Android TV 播放错误（4005）'});
      events.add({'id': player.id, 'error': 'Android TV 播放错误（4005）'});
      await player.waitUntilFirstFrameRendered;
      await Future<void>.delayed(Duration.zero);
      expect(player.state, same(initial));
      expect(errors, hasLength(2));
      await sub.cancel();
    },
  );
}
