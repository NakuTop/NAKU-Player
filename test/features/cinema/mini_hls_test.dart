import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/mini/mini_hls.dart';

const _helper = String.fromEnvironment('NAKU_MINI_FFMPEG');
const _fixture = String.fromEnvironment('NAKU_MINI_FIXTURE');
const _decoder = String.fromEnvironment('NAKU_MINI_VERIFY');

void main() {
  late Directory root;
  late HttpServer server;
  late HttpClient http;
  late MiniHlsSession session;
  final local = Uri.parse('http://127.0.0.1:23456/movie.mkv?ticket=dummy');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mini-hls-test-');
    http = HttpClient()..findProxy = (_) => 'DIRECT';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      unawaited(session.serve(request, request.uri.pathSegments.single));
    });
  });

  tearDown(() async {
    http.close(force: true);
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  Uri url(String name) => Uri.http('127.0.0.1:${server.port}', '/$name');

  Future<({int status, List<int> data})> get(
    String name, {
    String? range,
    String method = 'GET',
  }) async {
    final request = await http.openUrl(method, url(name));
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    final response = await request.close();
    final data = await response.fold<List<int>>(
      [],
      (all, item) => all..addAll(item),
    );
    return (status: response.statusCode, data: data);
  }

  Future<String> script(String body) async {
    final file = File.fromUri(root.uri.resolve('helper'));
    await file.writeAsString('#!/bin/sh\nset -eu\n$body\n');
    await Process.run('/bin/chmod', ['700', file.path]);
    return file.path;
  }

  test(
    'external origins, credentials and invalid parameters are rejected before launch',
    () async {
      for (final url in [
        'file:///private/etc/hosts',
        'https://127.0.0.1:123/api',
        'http://127.0.0.1/',
        'http://127.0.0.1:0/',
        'http://user:pass@127.0.0.1:123/api',
        'http://127.0.0.1.example.org:123/api',
        'http://192.168.1.100:123/api',
        'http://127.0.0.1:123/api#fragment',
      ]) {
        await expectLater(
          MiniHlsSession.start(
            origin: Uri.parse(url),
            directory: root,
            mode: 'hd',
          ),
          throwsArgumentError,
        );
      }
      await expectLater(
        MiniHlsSession.start(origin: local, directory: root, mode: 'custom'),
        throwsArgumentError,
      );
      await expectLater(
        MiniHlsSession.start(
          origin: local,
          directory: root,
          mode: 'hd',
          position: const Duration(seconds: -1),
        ),
        throwsArgumentError,
      );
      expect(await root.list().toList(), isEmpty);
    },
  );

  test(
    'helper failures and startup timeout reclaim session files and do not expose origin',
    () async {
      for (final executable in [
        '${root.path}/missing',
        await script('exit 1'),
      ]) {
        await expectLater(
          MiniHlsSession.start(
            origin: local,
            directory: root,
            mode: 'remux',
            executable: executable,
          ),
          throwsA(predicate((e) => !e.toString().contains('dummy'))),
        );
      }
      await expectLater(
        MiniHlsSession.start(
          origin: local,
          directory: root,
          mode: 'hd',
          executable: await script('exec /bin/sleep 5'),
          startupTimeout: const Duration(milliseconds: 100),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(await root.list().where((f) => f is Directory).toList(), isEmpty);
    },
    skip: Platform.isWindows,
  );

  test(
    'only progressing nonzero seeks may finish after the initial segment deadline',
    () async {
      final helper = await script('''
/bin/sleep 0.38
printf data > init.mp4
printf data > seg-000000.m4s
printf 'seg-000000.m4s' > index.m3u8
''');
      var checked = 0;
      session = await MiniHlsSession.start(
        origin: local,
        directory: root,
        mode: 'hevc',
        executable: helper,
        position: const Duration(minutes: 84),
        startupTimeout: const Duration(milliseconds: 100),
        seekProgressing: () {
          checked++;
          return true;
        },
      );
      expect(checked, greaterThan(0));
      await session.close();
      for (final scenario in ['idle', 'standby', 'beginning']) {
        await expectLater(
          MiniHlsSession.start(
            origin: local,
            directory: root,
            mode: 'hevc',
            executable: helper,
            standby: scenario == 'standby',
            position: scenario == 'beginning'
                ? Duration.zero
                : const Duration(minutes: 84),
            startupTimeout: const Duration(milliseconds: 100),
            seekProgressing: () => scenario != 'idle',
          ),
          throwsA(isA<TimeoutException>()),
        );
      }
      expect(await root.list().where((f) => f is Directory).toList(), isEmpty);
    },
    skip: Platform.isWindows,
  );

  test(
    'a stalled seek retries the same origin once and buffers through the target',
    () async {
      final executable = await script(r'''
case " $* " in
  *" -ss 5067.000 "*) exec /bin/sleep 5 ;;
  *" -ss 5057.000 "*) ;;
  *) exit 1 ;;
esac
printf a >init.mp4
printf a >seg-000000.m4s
printf '#EXTM3U\n#EXTINF:10,\nseg-000000.m4s\n' >index.m3u8
/bin/sleep 0.3
printf b >seg-000001.m4s
printf '#EXTINF:2,\nseg-000001.m4s\n#EXT-X-ENDLIST\n' >>index.m3u8
''');
      session = await MiniHlsSession.start(
        origin: local,
        directory: root,
        mode: 'hevc',
        executable: executable,
        position: const Duration(seconds: 5067),
        startupTimeout: const Duration(milliseconds: 160),
        seekBudget: const Duration(seconds: 12),
      );
      addTearDown(session.close);
      expect(session.windowStart, const Duration(seconds: 5057));
      expect(
        utf8.decode((await get('index.m3u8')).data),
        contains('seg-000001.m4s'),
      );
      expect(await root.list().where((f) => f is Directory).length, 1);
    },
    skip: Platform.isWindows,
  );

  test(
    'remux reports the first copied video PTS and waits for the target segment',
    () async {
      final executable = await script(r'''
printf '%s\n' "$@" | grep -qx -- '-debug_ts'
echo 'Input #0, matroska,webm, from local source:' >&2
echo '  Duration: 02:58:32.00, start: -0.005000, bitrate: 6789 kb/s' >&2
echo 'Output #0, hls, to index.m3u8:' >&2
echo '[aost#0:1/aac @ 0xa1] muxer <- pts:-1024 pts_time:-0.0213333 dts:-1024' >&2
echo '[vost#0:0/copy @ 0xb2] muxer <- pts:-43920 pts_time:-2.745 dts:-46000' >&2
echo '[vost#0:0/copy @ 0xb2] muxer <- pts:-43200 pts_time:-2.700 dts:-45000' >&2
test "$(/bin/cat)" = '-'
printf 'init' >init.mp4
printf 'first' >seg-000000.m4s
echo '#EXTM3U
#EXTINF:2.000000,
seg-000000.m4s' >index.m3u8
/bin/sleep 0.25
printf 'second' >seg-000001.m4s
echo '#EXTINF:2.000000,
seg-000001.m4s' >>index.m3u8
''');
      session = await MiniHlsSession.start(
        origin: local,
        directory: root,
        mode: 'remux',
        position: const Duration(minutes: 90, seconds: 3),
        executable: executable,
      );
      addTearDown(session.close);
      expect(
        session.windowStart,
        const Duration(minutes: 90, milliseconds: 255),
      );
      expect(
        session.inputDuration,
        const Duration(hours: 2, minutes: 58, seconds: 32),
      );
      expect((await get('seg-000001.m4s')).status, 200);
    },
    skip: Platform.isWindows,
  );

  test(
    'remux accepts subframe skew but rejects invalid or uncovered starts',
    () async {
      const cases = <String, int?>{
        '0.005': 2005,
        '-2.005': 0,
        '': null,
        'N/A': null,
        'NaN': null,
        '-15': null,
        '0.042': null,
        '-2.042': null,
        '-2': null, // This playlist ends exactly at the target.
      };
      for (final MapEntry(key: time, value: expected) in cases.entries) {
        final executable = await script('''
echo 'Output #0, hls, to index.m3u8:' >&2
echo '[vost#0:0/copy @ 0xb2] muxer <- pts:0 pts_time:$time dts:0 duration_time:0.041' >&2
echo '[vost#0:0/copy @ 0xb2] muxer <- pts:0 pts_time:0 dts:0' >&2
printf 'init' >init.mp4
printf 'first' >seg-000000.m4s
echo '#EXTM3U
#EXTINF:${time == '-2' ? 2 : 3},
seg-000000.m4s
#EXT-X-ENDLIST' >index.m3u8
''');
        final pending = MiniHlsSession.start(
          origin: local,
          directory: root,
          mode: 'remux',
          position: const Duration(seconds: 2),
          executable: executable,
        );
        if (expected == null) {
          await expectLater(pending, throwsFormatException);
        } else {
          final measured = await pending;
          expect(measured.windowStart.inMilliseconds, expected);
          await measured.close();
        }
      }
      expect(await root.list().where((f) => f is Directory).toList(), isEmpty);
    },
    skip: Platform.isWindows,
  );

  test(
    'serves only owned fragments, supports ranges, and preserves the event timeline on eviction',
    () async {
      final executable = await script(r'''
printf 'init' > init.mp4
ln -s ../helper seg-999999.m4s
echo '#EXTM3U
#EXT-X-MAP:URI="init.mp4"' > index.m3u8
for i in 0 1 2 3 ; do
  f="seg-00000$i.m4s"
  printf '0123456789' > "$f"
  echo "#EXTINF:2,
$f" >> index.m3u8
done
echo '#EXT-X-ENDLIST' >> index.m3u8
''');
      session = await MiniHlsSession.start(
        origin: local,
        directory: root,
        mode: 'hevc',
        executable: executable,
        cacheBytes: 20,
      );
      addTearDown(session.close);
      for (final name in [
        '..%2Fhelper',
        'seg-999999.m4s',
        'init.mp4.tmp',
        'helper',
        'seg-0.m4s',
        'seg-000000.m4s%0A',
      ]) {
        expect((await get(name)).status, 404, reason: name);
      }
      expect((await get('init.mp4', method: 'POST')).status, 405);
      expect((await get('init.mp4', method: 'HEAD')).data, isEmpty);
      expect((await get('init.mp4', range: 'bytes=4-')).status, 416);
      expect((await get('init.mp4', range: 'bytes=-')).status, 416);
      expect((await get('init.mp4', range: 'bytes=0-2,3-')).status, 416);
      final range = await get('seg-000000.m4s', range: 'bytes=3-6');
      expect(range.status, 206);
      expect(utf8.decode(range.data), '3456');
      expect(
        utf8.decode((await get('seg-000003.m4s', range: 'bytes=-3')).data),
        '789',
      );
      for (
        var i = 0;
        i < 30 && (await get('seg-000000.m4s')).status != 410;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect((await get('seg-000000.m4s')).status, 410);
      final playlist = utf8.decode((await get('index.m3u8')).data);
      expect(playlist, contains('#EXT-X-START:TIME-OFFSET=0.0'));
      expect(playlist, contains('#EXT-X-GAP\nseg-000000.m4s'));
      expect(playlist, contains('#EXTINF:2,\nseg-000003.m4s'));
      await Future.wait([session.close(), session.close()]);
      expect((await get('index.m3u8')).status, 410);
      expect(await File(executable).exists(), isTrue);
      expect(await root.list().where((f) => f is Directory).toList(), isEmpty);
    },
    skip: Platform.isWindows,
  );

  test(
    'paused TV stops generating beyond the lookahead and resumes on demand',
    () async {
      final executable = await script(r'''
printf 'init' > init.mp4
echo '#EXTM3U
#EXT-X-MAP:URI="init.mp4"' > index.m3u8
i=0
while [ "$i" -lt 80 ] ; do
  f=$(printf 'seg-%06d.m4s' "$i")
  printf '0123456789' > "$f"
  echo "#EXTINF:2,
$f" >> index.m3u8
  i=$((i+1))
  /bin/sleep 0.06
done
''');
      session = await MiniHlsSession.start(
        origin: local,
        directory: root,
        mode: 'hevc',
        executable: executable,
      );
      addTearDown(session.close);
      Future<List<String>> list() async => const LineSplitter()
          .convert(utf8.decode((await get('index.m3u8')).data))
          .where((e) => e.startsWith('seg-'))
          .toList();
      for (var i = 0; i < 70 && (await list()).length < 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final paused = await list();
      expect(paused.length, inInclusiveRange(8, 24));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await list(), paused);
      expect((await get(paused.last)).status, 200);
      for (
        var i = 0;
        i < 60 && (await list()).length < paused.length + 14;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      // Let the 250 ms producer poll observe the completed last fragment.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final fed = await list();
      expect(fed.length - paused.length, inInclusiveRange(14, 22));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(await list(), fed);
      await session.close();
      expect(await root.list().where((f) => f is Directory).toList(), isEmpty);
    },
    skip: Platform.isWindows,
  );

  test(
    'cancelling a pending start terminates the helper and releases temporary storage',
    () async {
      var cancelled = false;
      final executable = await script('exec /bin/sleep 5');
      final timer = Timer(
        const Duration(milliseconds: 150),
        () => cancelled = true,
      );
      addTearDown(timer.cancel);
      await expectLater(
        MiniHlsSession.start(
          origin: local,
          directory: root,
          mode: 'hd',
          executable: executable,
          isCancelled: () => cancelled,
        ),
        throwsStateError,
      );
      expect(await root.list().where((f) => f is Directory).toList(), isEmpty);
    },
    skip: Platform.isWindows,
  );

  // Opt-in integration test. Supply a 9s 3840x2160 HEVC + E-AC-3 Matroska
  // fixture (24 fps, GOP=48) and a full FFmpeg verifier via --dart-define.
  for (final mode in ['remux', 'hevc', 'hd']) {
    test(
      'Apple Silicon $mode plays a real HEVC + E-AC-3 fixture after a seek',
      () async {
        final input = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => input.close(force: true));
        final file = File(_fixture);
        final length = await file.length();
        input.listen((request) async {
          final response = request.response;
          try {
            final range = request.headers.value(HttpHeaders.rangeHeader);
            var start = 0;
            if (range != null) {
              start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)![1]!);
              response.statusCode = 206;
              response.headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $start-${length - 1}/$length',
              );
            }
            response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
            response.contentLength = length - start;
            await response.addStream(file.openRead(start));
            await response.close();
          } on IOException {
            // FFmpeg cancels the first range when seeking to a cue.
          }
        });
        final watch = Stopwatch()..start();
        session = await MiniHlsSession.start(
          origin: Uri.http('127.0.0.1:${input.port}', '/movie.mkv'),
          directory: root,
          mode: mode,
          executable: _helper,
          position: const Duration(seconds: 2),
        );
        addTearDown(session.close);
        final firstMs = watch.elapsedMilliseconds;
        var playlist = '';
        do {
          final result = await get('index.m3u8');
          expect(result.status, 200);
          playlist = utf8.decode(result.data);
          if (playlist.contains('#EXT-X-ENDLIST')) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        } while (watch.elapsed < const Duration(seconds: 15));
        expect(playlist, contains('#EXT-X-ENDLIST'));
        expect(playlist, contains('#EXT-X-PLAYLIST-TYPE:EVENT'));
        expect(playlist, isNot(contains('http:')));
        expect(playlist, isNot(contains(root.path)));
        expect(playlist, contains('seg-000003.m4s'));
        // The TV subtracts the actual window origin from movie time. With
        // E-AC-3 priming, a 2.000s seek can precede the 2.005s keyframe.
        final skip = session.position - session.windowStart;
        if (mode != 'remux') expect(skip, Duration.zero);
        final decoded = await Process.run(_decoder, [
          '-nostdin',
          '-hide_banner',
          '-xerror',
          '-i',
          url('index.m3u8').toString(),
          if (skip > Duration.zero) ...[
            '-ss',
            (skip.inMilliseconds / 1000).toStringAsFixed(3),
          ],
          '-map',
          '0:v:0',
          '-map',
          '0:a:0',
          '-f',
          'null',
          '-',
        ]);
        expect(decoded.exitCode, 0, reason: '${decoded.stderr}');
        final info = decoded.stderr.toString();
        expect(info, contains(mode == 'hd' ? '1920x1080' : '3840x2160'));
        expect(info, contains(mode == 'hd' ? 'Video: h264' : 'Video: hevc'));
        expect(info, contains('Audio: aac'));
        expect(info, matches(RegExp(r'frame=\s*16[78]')));
        // ignore: avoid_print
        print(
          '$mode first fragment ${firstMs}ms, decoded 7s at ${mode == "hd" ? "1080p" : "2160p"}',
        );
      },
      skip:
          !Platform.isMacOS ||
          _fixture.isEmpty ||
          _helper.isEmpty ||
          _decoder.isEmpty,
    );
  }
}
