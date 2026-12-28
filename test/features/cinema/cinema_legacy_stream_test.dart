import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_legacy_stream.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  const extent = Duration(seconds: 108);
  const path = '/Nq-jw7dcPfrr_4MtwE-7DhwQ/video.rmvb';
  final source = Uri.http('127.0.0.1:49211', path);
  final ffmpeg = Platform.environment['NAKU_TEST_FFMPEG'];
  final libmpv = Platform.environment['NAKU_TEST_MPV'];
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
  });

  test(
    'the legacy encoder accepts only scoped local video URLs and known durations',
    () async {
      for (final bad in [
        source.replace(scheme: 'https'),
        source.replace(host: 'example.org'),
        source.replace(userInfo: 'a:b'),
        source.replace(query: 'url=example.org'),
        source.replace(fragment: 's'),
        source.replace(port: 0),
        source.replace(path: '/test/video.avi'),
        source.resolve('video.mp4'),
        source.resolve('other.rmvb'),
        Uri.parse('file:///video.rmvb'),
      ]) {
        await expectLater(
          CinemaLegacyStream.open(bad, extent),
          throwsFormatException,
        );
      }
      for (final bad in [Duration.zero, const Duration(hours: 25)]) {
        await expectLater(
          CinemaLegacyStream.open(source, bad),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'playlist has a precise tail, isolated token and idempotent shutdown',
    () async {
      final bridge = await CinemaLegacyStream.open(
        source.resolve('video.avi'),
        const Duration(milliseconds: 12175),
        executable: Platform.resolvedExecutable,
      );
      addTearDown(bridge.close);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      expect(bridge.url.host, '127.0.0.1');
      expect(bridge.url.pathSegments.first, isNot(source.pathSegments.first));
      for (final invalid in [
        '/index.m3u8',
        '3.ts',
        '-1.ts',
        'index.m3u8?foo',
        'internal.m3u8',
      ]) {
        final response = await (await client.getUrl(
          bridge.url.resolve(invalid),
        )).close();
        await response.drain<void>();
        expect(response.statusCode, 404, reason: invalid);
      }
      final playlist = await (await client.getUrl(bridge.url)).close();
      final data = await utf8.decodeStream(playlist);
      expect(data, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
      expect(data, endsWith('#EXTINF:0.175000,\n2.ts\n#EXT-X-ENDLIST\n'));
      expect(data, isNot(contains(source.pathSegments.first)));
      await Future.wait([bridge.close(), bridge.close()]);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'bundled decoder seeks both ways in a silent 108-second RealMedia stream',
    () async {
      final tmp = await Directory.systemTemp.createTemp('naku-test-legacy-');
      addTearDown(() => tmp.delete(recursive: true));
      final file = File('${tmp.path}/fixture.rmvb');
      final generated = await Process.run(ffmpeg!, [
        '-hide_banner',
        '-loglevel',
        'error',
        '-f',
        'lavfi',
        '-i',
        'testsrc2=size=512x384:rate=20',
        '-t',
        '108',
        '-an',
        '-c:v',
        'rv20',
        '-f',
        'rm',
        '-b:v',
        '660k',
        file.path,
      ]);
      expect(generated.exitCode, 0, reason: generated.stderr.toString());
      final input = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => input.close(force: true));
      final length = await file.length();
      final requested = <int>[];
      input.listen((request) async {
        final r = request.response;
        try {
          final range = request.headers.value('range');
          final p = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range ?? '');
          final start = int.tryParse(p?[1] ?? '') ?? 0;
          final end = int.tryParse(p?[2] ?? '') ?? length - 1;
          requested.add(start);
          r.headers.set('content-type', 'application/vnd.rn-realmedia');
          r.headers.set('accept-ranges', 'bytes');
          if (p != null) {
            r.statusCode = 206;
            r.headers.set('content-range', 'bytes $start-$end/$length');
          }
          r.contentLength = end - start + 1;
          await r.addStream(file.openRead(start, end + 1));
        } on IOException {
          // The old encoder disconnects immediately when seeking.
        } finally {
          try {
            await r.close();
          } on IOException {
            // The request was cancelled when the seek replaced its input.
          }
        }
      });
      final stream = await CinemaLegacyStream.open(
        source.replace(port: input.port),
        extent,
        executable: ffmpeg,
      );
      addTearDown(stream.close);
      MediaKit.ensureInitialized(libmpv: libmpv);
      final player = Player(
        configuration: const PlayerConfiguration(bufferSize: 2 << 20),
      );
      addTearDown(player.dispose);
      final mpv = player.platform as NativePlayer;
      for (final e in {
        'vo': 'null',
        'ao': 'null',
        'vid': 'auto',
        'demuxer-readahead-secs': '1',
        'cache-secs': '2',
        'cache-pause-initial': 'no',
      }.entries) {
        await mpv.setProperty(e.key, e.value);
      }
      for (final seconds in [0, 77, 19, 96, 4]) {
        final to = Duration(seconds: seconds);
        final timer = Stopwatch()..start();
        if (seconds == 0) {
          await player.open(Media(stream.url.toString()));
        } else {
          await player.seek(to);
        }
        Duration? first;
        var ms = 0;
        var advanced = false;
        while (timer.elapsed < const Duration(seconds: 12)) {
          final pos = player.state.position;
          if (pos >= to &&
              pos - to < const Duration(seconds: 4) &&
              !player.state.buffering &&
              await mpv.getProperty('seeking') == 'no' &&
              await mpv.getProperty('paused-for-cache') == 'no' &&
              await mpv.getProperty('vo-configured') == 'yes' &&
              (await mpv.getProperty(
                'video-frame-info/picture-type',
              )).isNotEmpty) {
            if (first == null) {
              first = pos;
              ms = timer.elapsedMilliseconds;
            }
            if (pos - first >= const Duration(milliseconds: 400)) {
              advanced = true;
              break;
            }
          } else {
            first = null;
          }
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        stdout.writeln(
          'target=$to decodedMs=$ms advancedTo=${player.state.position}',
        );
        expect(advanced, isTrue, reason: 'No decoded frames advancing at $to');
        expect(player.state.duration, extent);
        expect(player.state.width, 512);
        expect(player.state.height, 384);
      }
      expect(requested.any((o) => o > length ~/ 2), isTrue);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(stream.url.resolve('0.ts'));
      req.headers.set('Range', 'bytes=0-187');
      final part = await req.close();
      expect(part.statusCode, 206);
      expect(part.headers.value('Content-Range'), startsWith('bytes 0-187/'));
      final packet = await part.expand((chunk) => chunk).toList();
      expect(packet.length, 188);
      expect(packet.first, 0x47);
    },
    skip: !Platform.isMacOS || ffmpeg == null || libmpv == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
