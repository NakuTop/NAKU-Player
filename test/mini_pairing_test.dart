import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'package:kazumi/features/cinema/mini/mini_client.dart';
import 'package:kazumi/features/cinema/mini/mini_host.dart';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';

// The method handler requires a Flutter binding, but all 4 servers are real
// loopback sockets (discovery target, host, video origin and TV player).
class _LoopbackBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

// Optional --dart-define inputs match mini_hls_test.dart. A full decoder
// validates the 9 s / 24 fps HEVC + E-AC-3 synthetic clip on the TV side.
const _helper = String.fromEnvironment('NAKU_MINI_FFMPEG');
const _fixture = String.fromEnvironment('NAKU_MINI_FIXTURE');
const _decoder = String.fromEnvironment('NAKU_MINI_VERIFY');
const _namespace =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _other =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

OriginalSelection _selection() {
  final work = OriginalWork(names: ['Coastal Lights'], years: {'2024'});
  const edition = OriginalEdition(
    hash: '0123456789abcdef0123456789abcdef01234567',
    name: 'Coastal.Lights.2024.2160p.HEVC',
    size: 9000000000,
    seeds: 3,
    pack: false,
    magnet: 'not-sent-over-wire',
  );
  return (matches: OriginalMatches(work, [edition]), edition: edition);
}

Future<void> _until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) fail('Loopback timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _Pair {
  _Pair(this.bytes, {this.hasDuration = true});
  final bool hasDuration;
  final Uint8List bytes;
  final id = miniId(), secret = miniId();
  final tv = CinemaMiniClient(loopback: true);
  final player = miniHttp();
  late final HttpServer discovery, origin;
  late final MiniHostController host;
  final nasCalls = <String>[];
  final origins = <String>[];
  final attachments = <int>[];
  String ticketAccount = _namespace;
  bool loggedIn = true;
  bool expired = false;
  int released = 0;
  int opens = 0;
  Object? openError;
  bool slowIndex = false;
  Completer<void>? holdOrigin;
  OriginalSelection? opened;
  CancelToken? lease;
  final phases = <OriginalStartupPhase>[];

  Future<void> start({String? helper, String tvAccount = _namespace}) async {
    origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => origin.close(force: true));
    origin.listen((r) => unawaited(_originRequest(r)));
    tv.bind(id, tvAccount, secret);
    discovery = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => discovery.close(force: true));
    discovery.listen((r) async {
      await miniServe(r, () => tv.attach(r, () async => loggedIn));
      attachments.add(r.response.statusCode);
    });
    host = MiniHostController(
      nas: CinemaNASClient(
        invoke: (method, args) async {
          nasCalls.add(method);
          if (method != 'castSecret' ||
              args?['namespace'] != _namespace ||
              args?['id'] != id) {
            throw StateError('Unexpected pairing call');
          }
          return {
            'namespace': ticketAccount,
            'expires': miniNow + (expired ? -1 : 60000),
            'secret': secret,
          };
        },
      ),
      ffmpeg: helper,
      loopback: true,
      openMedia: (selection, cancel, stage) async {
        opens++;
        opened = selection;
        lease = cancel;
        stage(OriginalStartupPhase.readingVideo);
        if (openError case final Object error) throw error;
        return OriginalStream(
          Uri.http('127.0.0.1:${origin.port}', '/fixture.mkv'),
          const {},
          OriginalFile(7, 'fixture.mkv', bytes.length),
          () async {
            released++;
          },
          miniSlowIndex: () => slowIndex,
          containerDuration: hasDuration ? const Duration(seconds: 9) : null,
          startup: (
            confirmed4K: true,
            mediaBytes: bytes.length,
            readTime: const Duration(milliseconds: 15),
            readyTime: const Duration(milliseconds: 50),
            mediaMbps: 120.5,
          ),
        );
      },
    );
    addTearDown(() async {
      player.close(force: true);
      tv.dispose();
      await host.stop();
      host.dispose();
    });
    await host.start(_namespace);
  }

  void discover() =>
      host.discover({'host': '127.0.0.1', 'port': discovery.port, 'id': id});

  Future<OriginalStream> open({String mode = 'direct'}) async {
    discover();
    await _until(() => host.televisionCount == 1 && tv.connected);
    final stream = await tv.open(
      _selection(),
      CancelToken(),
      phases.add,
      mode: mode,
    );
    expect(stream, isNotNull);
    expect(host.streamCount, 1);
    expect(stream!.url.host, '127.0.0.1');
    expect(stream.url.port, isNot(origin.port));
    expect(stream.url.query, isEmpty);
    expect(stream.miniMode, mode);
    return stream;
  }

  Future<void> _originRequest(HttpRequest request) async {
    final response = request.response;
    try {
      final range = request.headers.value('range');
      origins.add('${request.method} ${range ?? ""}');
      await holdOrigin?.future;
      final match = range == null
          ? null
          : RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
      final start = match == null ? 0 : int.parse(match[1]!);
      final end = match == null
          ? bytes.length - 1
          : int.tryParse(match[2]!) ?? bytes.length - 1;
      response.headers.set('accept-ranges', 'bytes');
      response.headers.set('content-type', 'video/x-matroska');
      if (match != null) {
        response.statusCode = 206;
        response.headers.set(
          'content-range',
          'bytes $start-$end/${bytes.length}',
        );
      }
      response.contentLength = end - start + 1;
      if (request.method != 'HEAD') {
        response.add(Uint8List.sublistView(bytes, start, end + 1));
      }
      await response.close();
    } on IOException {
      // A seek can abort the old GET before its bytes have been consumed.
    }
  }

  Future<({int status, List<int> data, HttpHeaders headers})> read(
    Uri url, {
    String method = 'GET',
    String? range,
  }) async {
    final req = await player.openUrl(method, url);
    if (range != null) req.headers.set('range', range);
    final res = await req.close();
    final data = await res.fold<List<int>>(
      [],
      (all, chunk) => all..addAll(chunk),
    );
    return (status: res.statusCode, data: data, headers: res.headers);
  }
}

void main() {
  _LoopbackBinding();
  _Pair sample() => _Pair(Uint8List.fromList(List.generate(256, (n) => n)));

  test('closing one pending Mini response leaves another seek intact', () async {
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final relay = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final player = miniHttp();
    final upstream = miniHttp();
    addTearDown(() async {
      player.close(force: true);
      upstream.close(force: true);
      await relay.close(force: true);
      await origin.close(force: true);
    });
    final stuck = Completer<void>();
    final released = Completer<void>();
    final resume = Completer<void>();
    final target = Completer<HttpResponse>();
    origin.listen((request) async {
      if (request.uri.path == '/old') {
        stuck.complete();
        return; // Upstream headers have not arrived when the seek is replaced.
      }
      final out = request.response
        ..contentLength = 2
        ..bufferOutput = false
        ..add([1]);
      await out.flush();
      await resume.future;
      out.add([2]);
      await out.close();
    });
    relay.listen((request) async {
      final old = request.uri.path == '/old';
      if (old) target.complete(request.response);
      await miniServe(request, () async {
        final url = Uri.http('127.0.0.1:${origin.port}', request.uri.path);
        await miniPipe(request, await upstream.getUrl(url));
      });
      if (old) released.complete();
    });
    Future<HttpClientResponse> get(String path) async {
      final url = Uri.http('127.0.0.1:${relay.port}', path);
      return (await player.getUrl(url)).close();
    }

    final old = get('/old').then((response) => response.drain<void>());
    await stuck.future;
    final next = StreamIterator(await get('/new'));
    expect(await next.moveNext().timeout(const Duration(seconds: 2)), isTrue);
    expect(next.current, [1]);
    await (await target.future).close();
    await old;
    await released.future.timeout(const Duration(seconds: 2));
    resume.complete();
    expect(await next.moveNext(), isTrue);
    expect(next.current, [2]);
    expect(await next.moveNext(), isFalse);
  });

  test(
    'same NAS account pairs once and forwards HEAD, Range and close through TV and host',
    () async {
      final pair = sample();
      await pair.start();
      final stream = await pair.open();
      pair.discover();
      expect(pair.attachments, [200]);
      expect(pair.nasCalls, ['castSecret']);
      expect(pair.phases, contains(OriginalStartupPhase.readingVideo));
      expect(pair.opened!.edition.hash, _selection().edition.hash);
      expect(pair.opened!.edition.magnet, isNot(_selection().edition.magnet));
      expect(stream.startup!.confirmed4K, isTrue);
      expect(stream.startup!.mediaMbps, 120.5);
      final head = await pair.read(stream.url, method: 'HEAD');
      expect(head.status, 200);
      expect(head.headers.contentLength, 256);
      expect(head.data, isEmpty);
      final result = await pair.read(stream.url, range: 'bytes=31-84');
      expect(result.status, 206);
      expect(stream.readActivity!.bytes, 54);
      expect(stream.containerDuration, const Duration(seconds: 9));
      expect(stream.miniOffset, isNull);
      expect(result.data, pair.bytes.sublist(31, 85));
      expect(result.headers.value('content-range'), 'bytes 31-84/256');
      expect(result.headers.value('cache-control'), 'no-store');
      expect(
        (await pair.read(stream.url.replace(path: '/wrong/video.mkv'))).status,
        403,
      );
      expect((await pair.read(stream.url, range: 'bytes=1-3,5-8')).status, 403);
      expect(pair.origins, ['HEAD ', 'GET bytes=31-84']);
      await Future.wait([stream.close(), stream.close()]);
      await _until(() => pair.released == 1);
      expect(pair.lease!.isCancelled, isTrue);
      expect(pair.host.streamCount, 0);
      expect(pair.tv.connected, isTrue);
    },
  );

  test(
    'Mini reports actual supply and format errors without losing the pair',
    () async {
      final pair = sample();
      await pair.start();
      pair.discover();
      await _until(() => pair.host.televisionCount == 1 && pair.tv.connected);
      Future<OriginalStream?> open([String mode = 'direct']) => pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
        mode: mode,
      );

      pair.openError = const OriginalSupplyTooSlow(
        0,
        Duration(milliseconds: 4400),
        22.5,
      );
      for (final mode in ['direct', 'hevc']) {
        await expectLater(
          open(mode),
          throwsA(
            isA<OriginalSupplyTooSlow>()
                .having((e) => e.bytes, 'bytes', 0)
                .having((e) => e.elapsed.inMilliseconds, 'elapsed', 4400)
                .having((e) => e.requiredMbps, 'rate', 22.5),
          ),
        );
        expect(pair.phases.last, OriginalStartupPhase.readingVideo);
        expect(pair.tv.connected, isTrue);
      }
      pair.openError = const OriginalVideoRejected(
        CinemaVideoMetadata(1920, 1080, 'AVC'),
      );
      await expectLater(
        open(),
        throwsA(
          isA<OriginalVideoRejected>().having(
            (e) => e.diagnostic,
            'diagnostic',
            'reason=below-uhd codec=AVC size=1920x1080',
          ),
        ),
      );
      pair.openError = TimeoutException('private playback URL');
      await expectLater(
        open(),
        throwsA(
          isA<TimeoutException>().having(
            (e) => e.message,
            'message',
            isNot(contains('private')),
          ),
        ),
      );
      pair.openError = const SocketException('private endpoint');
      await expectLater(open(), throwsA(isA<SocketException>()));
      pair.openError = const HttpException('private playback URL');
      await expectLater(open(), throwsA(isA<HttpException>()));
      pair.openError = null;
      final stream = await pair.open();
      await stream.close();
      await _until(() => pair.released == 1);
    },
  );

  test(
    'a missing transcoder still allows local playback without unpairing',
    () async {
      final pair = sample();
      await pair.start(helper: '/missing/naku-test-encoder');
      pair.discover();
      await _until(() => pair.host.televisionCount == 1 && pair.tv.connected);
      final stream = await pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
        mode: 'hevc',
      );
      expect(stream, isNull);
      expect(pair.released, 1);
      expect(pair.tv.connected, isTrue);
    },
  );

  test(
    'Mini reports a blocked decoder index before the ordinary heartbeat and clears it after the read',
    () async {
      final pair = sample();
      await pair.start();
      final stream = await pair.open();
      final unblock = pair.holdOrigin = Completer<void>();
      addTearDown(() {
        if (!unblock.isCompleted) unblock.complete();
      });
      pair.slowIndex = true;
      expect(stream.slowDecoderIndex, isFalse);
      final pending = pair.read(stream.url, range: 'bytes=90-97');
      await _until(() => pair.origins.isNotEmpty);
      await _until(() => stream.slowDecoderIndex);
      unblock.complete();
      expect((await pending).data, pair.bytes.sublist(90, 98));
      await _until(() => stream.readActivity!.pending == 0);
      expect(stream.slowDecoderIndex, isFalse);
      await stream.close();
    },
  );

  test(
    'paired control binds endpoint, ticket, request id and rejects replay',
    () {
      final secret = miniId(), id = miniId();
      final auth = MiniAuth(id, _namespace, secret);
      final receiver = MiniAuth(id, _namespace, secret);
      final sealed = auth.seal('/mini/check', {'session': miniId()});
      expect(() => receiver.read('/mini/open', sealed), throwsA(anything));
      expect(
        () => MiniAuth(id, _other, secret).read('/mini/check', sealed),
        throwsA(anything),
      );
      expect(
        () =>
            MiniAuth(miniId(), _namespace, secret).read('/mini/check', sealed),
        throwsA(anything),
      );
      expect(receiver.read('/mini/check', sealed)['session'], hasLength(32));
      expect(() => receiver.read('/mini/check', sealed), throwsFormatException);
    },
  );

  test(
    'TV defaults to original bytes, optional modes stay scoped, downgrade terminates',
    () async {
      final pair = sample();
      await pair.start();
      expect(pair.tv.enabled(null), isFalse);
      expect(pair.tv.rank(-1, null), -1);
      final stream = await pair.open();
      expect(pair.tv.enabled(null), isTrue);
      expect(pair.tv.enabled('local'), isFalse);
      expect(pair.tv.outputMode(0, null), 'direct');
      expect(pair.tv.outputMode(-1, 'auto'), 'hevc');
      expect(pair.tv.outputMode(0, 'hd'), 'hd');
      expect(miniRetryMode('direct', decoder: false), 'remux');
      expect(miniRetryMode('direct', decoder: true), 'hevc');
      expect(miniRetryMode('remux', decoder: true), 'hevc');
      expect(miniRetryMode('hevc', decoder: true), 'hd');
      expect(miniRetryMode('hd', decoder: true), isNull);
      await stream.close();
    },
  );

  test(
    'a season selection keeps its exact episode and refuses another episode',
    () {
      final item = miniSelection(_selection())
        ..addAll({
          'season': 1,
          'episode': 3,
          'name': 'Coastal.Lights.S01E03.2160p.mkv',
        });
      expect(miniReadSelection(item).matches.work.episode, 3);
      item['name'] = 'Coastal.Lights.S01E04.2160p.mkv';
      expect(() => miniReadSelection(item), throwsFormatException);
      item['name'] = 'Coastal.Lights.S01E03.720p.mkv';
      expect(() => miniReadSelection(item), throwsFormatException);
    },
  );

  test(
    'a Mini remux fallback reuses its exact original input even after the TV closes direct',
    () async {
      final pair = _Pair(await File(_fixture).readAsBytes());
      await pair.start(helper: _helper);
      pair.discover();
      await _until(() => pair.host.televisionCount == 1 && pair.tv.connected);
      Future<OriginalStream> open(String mode) async => (await pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
        mode: mode,
        sharedOnly: mode == 'remux',
        position: const Duration(seconds: 2),
      ))!;
      final direct = await open('direct');
      expect(direct.miniSharedInput, isTrue);
      final backup = await open('remux');
      expect(backup.miniSharedInput, isFalse);
      expect(pair.opens, 1);
      expect(backup.miniMode, 'remux');
      expect(backup.miniOffset, const Duration(seconds: 2));
      await direct.close();
      expect(pair.released, 0);
      expect((await pair.read(backup.url)).status, 200);
      final bytes = await pair.read(backup.url.resolve('seg-000000.m4s'));
      expect(bytes.status, 200);
      expect(bytes.data.length, greaterThan(2048));
      await backup.close();
      await _until(() => pair.released == 1);
    },
    skip: _fixture.isEmpty || _helper.isEmpty,
  );

  test(
    'Mini does not share a running reader across different seek targets',
    () async {
      final pair = _Pair(await File(_fixture).readAsBytes());
      await pair.start(helper: _helper);
      pair.discover();
      await _until(() => pair.host.televisionCount == 1 && pair.tv.connected);
      final direct = await pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
      );
      final stale = await pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
        mode: 'remux',
        sharedOnly: true,
        position: const Duration(seconds: 2),
      );
      expect(stale, isNull);
      expect(pair.opens, 1);
      final other = await pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
        mode: 'remux',
        position: const Duration(seconds: 2),
      );
      expect(pair.opens, 2);
      await other!.close();
      await _until(() => pair.released == 1);
      expect((await pair.read(direct!.url)).status, 200);
      await direct.close();
      await _until(() => pair.released == 2);
    },
    skip: _fixture.isEmpty || _helper.isEmpty,
  );

  test(
    'verified byte ranges can resume a different offset only for recovery',
    () async {
      final pair = _Pair(await File(_fixture).readAsBytes());
      await pair.start(helper: _helper);
      pair.discover();
      await _until(() => pair.host.televisionCount == 1 && pair.tv.connected);
      final direct = await pair.open();
      final bytes = await pair.read(direct.url, range: 'bytes=128-8191');
      expect(bytes.status, 206);
      expect(bytes.data.length, 8192 - 128);
      Future<OriginalStream?> open(bool speculative) => pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
        mode: 'remux',
        sharedOnly: speculative,
        position: const Duration(seconds: 2),
      );
      expect(await open(true), isNull);
      expect(pair.opens, 1);
      final recovery = (await open(false))!;
      expect(pair.opens, 1);
      expect(recovery.miniOffset, const Duration(seconds: 2));
      await direct.close();
      expect(pair.released, 0);
      expect(
        (await pair.read(recovery.url.resolve('seg-000000.m4s'))).status,
        200,
      );
      await recovery.close();
      await _until(() => pair.released == 1);
    },
    skip: _fixture.isEmpty || _helper.isEmpty,
  );

  test(
    'paired TV re-opens a real HLS window at 2s and reaches the end of 9s film',
    () async {
      final pair = _Pair(
        await File(_fixture).readAsBytes(),
        hasDuration: false,
      );
      await pair.start(helper: _helper);
      pair.discover();
      await _until(() => pair.host.televisionCount == 1 && pair.tv.connected);
      final stream = (await pair.tv.open(
        _selection(),
        CancelToken(),
        pair.phases.add,
        mode: 'hevc',
        position: const Duration(seconds: 2),
      ))!;
      expect(stream.miniOffset, const Duration(seconds: 2));
      // The head probe missed the duration. A 2s seek must not turn the
      // original 9s input into the 7s runtime of the generated HLS tail.
      expect(stream.containerDuration?.inMilliseconds, closeTo(9000, 80));
      final watch = Stopwatch()..start();
      while (!utf8
          .decode((await pair.read(stream.url)).data)
          .contains('#EXT-X-ENDLIST')) {
        if (watch.elapsed > const Duration(seconds: 15)) {
          fail('HLS session timed out');
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      final decoded = await Process.run(_decoder, [
        '-nostdin',
        '-hide_banner',
        '-xerror',
        '-i',
        stream.url.toString(),
        '-map',
        '0:v:0',
        '-map',
        '0:a:0',
        '-f',
        'null',
        '-',
      ]);
      expect(decoded.exitCode, 0);
      expect(decoded.stderr, contains('3840x2160'));
      expect(decoded.stderr, matches(RegExp(r'frame=\s*168')));
      await stream.close();
    },
    skip: _fixture.isEmpty || _helper.isEmpty || _decoder.isEmpty,
  );

  for (final scenario in [
    'foreign account',
    'expired ticket',
    'mismatched ticket',
    'logged out TV',
  ]) {
    test('pairing refuses $scenario', () async {
      final pair = sample()
        ..expired = scenario == 'expired ticket'
        ..ticketAccount = scenario == 'mismatched ticket' ? _other : _namespace
        ..loggedIn = scenario != 'logged out TV';
      await pair.start(
        tvAccount: scenario == 'foreign account' ? _other : _namespace,
      );
      pair.discover();
      await _until(() => pair.nasCalls.isNotEmpty);
      if (pair.expired || pair.ticketAccount != _namespace) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(pair.attachments, isEmpty);
      } else {
        await _until(() => pair.attachments.isNotEmpty);
        expect(pair.attachments, [403]);
      }
      expect(pair.host.televisionCount, 0);
      expect(pair.tv.connected, isFalse);
      expect(
        await pair.tv.open(_selection(), CancelToken(), pair.phases.add),
        isNull,
      );
      expect(pair.opened, isNull);
    });
  }

  test(
    'TV logout revokes local access and closes its open stream on the host',
    () async {
      final pair = sample();
      await pair.start();
      final stream = await pair.open();
      pair.tv.reset();
      await _until(() => pair.released == 1);
      expect(pair.host.streamCount, 0);
      expect(pair.tv.connected, isFalse);
      await expectLater(pair.read(stream.url), throwsA(isA<IOException>()));
      await stream.close();
      expect(pair.released, 1);
    },
  );

  test(
    'server logout cancels active leases and the TV can fall back locally',
    () async {
      final pair = sample();
      await pair.start();
      final stream = await pair.open();
      await pair.host.stop();
      expect(pair.host.televisionCount, 0);
      expect(pair.released, 1);
      expect(pair.lease!.isCancelled, isTrue);
      expect(
        await pair.tv.open(_selection(), CancelToken(), pair.phases.add),
        isNull,
      );
      expect(pair.tv.connected, isFalse);
      await stream.close();
    },
  );

  for (final real in [false, true]) {
    test(
      real
          ? 'real FFmpeg serves 4K HLS from host through paired TV'
          : 'paired TV fetches HLS init, two segments and a byte range',
      () async {
        late final _Pair pair;
        late final String executable;
        if (real) {
          pair = _Pair(await File(_fixture).readAsBytes());
          executable = _helper;
        } else {
          pair = sample();
          final scripts = await Directory.systemTemp.createTemp(
            'naku-test-tv-',
          );
          addTearDown(() => scripts.delete(recursive: true));
          final fake = File('${scripts.path}/fixture-helper');
          await fake.writeAsString(r'''#!/bin/sh
set -eu
printf 'init' >init.mp4
printf 'first' >seg-000000.m4s
printf 'second' >seg-000001.m4s
echo '#EXTM3U
#EXT-X-MAP:URI="init.mp4"
#EXTINF:2,
seg-000000.m4s
#EXTINF:2,
seg-000001.m4s
#EXT-X-ENDLIST' >index.m3u8
''');
          final chmod = await Process.run('chmod', ['700', fake.path]);
          expect(chmod.exitCode, 0);
          executable = fake.path;
        }
        await pair.start(helper: executable);
        final stream = await pair.open(mode: 'remux');
        expect(stream.url.pathSegments.last, 'index.m3u8');
        final url = stream.url;
        var playlist = '';
        final watch = Stopwatch()..start();
        do {
          final response = await pair.read(url);
          expect(response.status, 200);
          playlist = utf8.decode(response.data);
          if (playlist.contains('#EXT-X-ENDLIST')) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        } while (watch.elapsed < const Duration(seconds: 12));
        expect(playlist, contains('#EXT-X-ENDLIST'));
        expect(playlist, contains('#EXT-X-MAP:URI="init.mp4"'));
        expect(playlist, isNot(contains('http:')));
        expect(playlist, isNot(contains(pair.secret)));
        final parts = const LineSplitter()
            .convert(playlist)
            .where((s) => s.endsWith('.m4s'))
            .toList();
        expect(parts.length, greaterThanOrEqualTo(2));
        final init = await pair.read(url.resolve('init.mp4'));
        final first = await pair.read(url.resolve(parts[0]));
        final second = await pair.read(url.resolve(parts[1]));
        for (final response in [init, first, second]) {
          expect(response.status, 200);
          expect(response.data, isNotEmpty);
          expect(response.headers.contentType?.mimeType, 'video/mp4');
        }
        final range = await pair.read(
          url.resolve(parts[1]),
          range: 'bytes=1-3',
        );
        expect(range.status, 206);
        expect(range.data, second.data.sublist(1, 4));
        expect(
          range.headers.value('content-range'),
          'bytes 1-3/${second.data.length}',
        );
        if (real) {
          expect(pair.origins, isNotEmpty);
          expect(ascii.decode(init.data.sublist(4, 8)), 'ftyp');
          for (final body in [first.data, second.data]) {
            expect(body.length, greaterThan(10000));
            expect(latin1.decode(body.take(2048).toList()), contains('moof'));
          }
          if (_decoder.isNotEmpty) {
            final decoded = await Process.run(_decoder, [
              '-nostdin',
              '-hide_banner',
              '-xerror',
              '-i',
              url.toString(),
              '-map',
              '0:v:0',
              '-map',
              '0:a:0',
              '-f',
              'null',
              '-',
            ]).timeout(const Duration(seconds: 20));
            expect(decoded.exitCode, 0);
            expect(decoded.stderr, contains('3840x2160'));
            expect(decoded.stderr, contains('Audio: aac'));
            expect(decoded.stderr, matches(RegExp(r'frame=\s*216')));
          }
        } else {
          expect(ascii.decode(first.data), 'first');
          expect(ascii.decode(second.data), 'second');
        }
        await stream.close();
        await _until(() => pair.released == 1);
        expect(pair.host.streamCount, 0);
        expect(pair.lease!.isCancelled, isTrue);
      },
      skip: real ? _fixture.isEmpty || _helper.isEmpty : Platform.isWindows,
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
}
