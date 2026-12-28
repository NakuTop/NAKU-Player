import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/mini/mini_hls.dart';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';

Uri _uri(HttpServer server, String path) =>
    Uri.http('127.0.0.1:${server.port}', path);

Future<HttpServer> _local() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  return server;
}

HttpClient _client() {
  final client = miniHttp();
  addTearDown(() => client.close(force: true));
  return client;
}

void main() {
  test(
    'transport failure before headers is 502 but a bad proof stays 403',
    () async {
      final relay = await _local(), origin = await _local();
      final player = _client(), client = _client();
      origin.listen((request) async {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
      });
      relay.listen(
        (request) => miniServe(request, () async {
          if (request.uri.path == '/proof') throw const FormatException();
          await miniPipe(request, await client.getUrl(_uri(origin, '/gone')));
        }),
      );
      for (final path in ['/proof', '/read']) {
        final reply = await (await player.getUrl(_uri(relay, path))).close();
        expect(reply.statusCode, path == '/proof' ? 403 : 502);
        await reply.drain<void>();
      }
    },
  );

  for (final scenario in [
    'partial',
    'full',
    'wrong-total',
    'wrong-offset',
    'different-tag',
    'denied',
    'truncated',
    'empty',
  ]) {
    test(
      'local recovery $scenario preserves the exact requested interval',
      () async {
        final origin = await _local(), relay = await _local();
        final client = _client(), player = _client();
        final requests = <String>[];
        final uri = _uri(origin, '/lease');
        final full = scenario == 'full';
        final start = full ? 0 : 2, end = full ? 12 : 10;
        final all = List<int>.generate(12, (i) => i);
        var observed = 0;
        origin.listen((request) async {
          final range = request.headers.value('Range') ?? '';
          requests.add(range);
          final first = requests.length == 1;
          final offset = range.isEmpty
              ? 0
              : int.parse(range.substring(6).split('-').first);
          final output = request.response..bufferOutput = false;
          if (scenario == 'denied') {
            output.statusCode = 403;
            output.contentLength = 0;
            await output.close();
            return;
          }
          final objectLength = !first && scenario == 'wrong-total' ? 13 : 12;
          final claimed = !first && scenario == 'wrong-offset'
              ? offset - 1
              : offset;
          output.contentLength = end - offset;
          output.headers.set(
            'ETag',
            !first && scenario == 'different-tag' ? '"B"' : '"A"',
          );
          if (range.isNotEmpty) {
            output.statusCode = 206;
            output.headers.set(
              'Content-Range',
              'bytes $claimed-${end - 1}/$objectLength',
            );
          }
          if (first ||
              scenario == 'truncated' ||
              (scenario == 'partial' && requests.length == 2)) {
            final socket = await output.detachSocket();
            if (scenario != 'empty') {
              socket.add(all.sublist(offset, offset + 2));
            }
            await socket.flush();
            await socket.close();
          } else {
            output.add(all.sublist(offset, end));
            await output.close();
          }
        });
        relay.listen(
          (request) => miniServe(request, () async {
            await miniPipe(
              request,
              await client.getUrl(uri),
              reopen: () => client.getUrl(uri),
              onBytes: (n) => observed += n,
            );
          }),
        );
        final request = await player.getUrl(_uri(relay, '/source'));
        if (!full) request.headers.set('Range', 'bytes=2-9');
        final reply = await request.close();
        final received = <int>[];
        var broken = false;
        try {
          await for (final data in reply) {
            received.addAll(data);
          }
        } on IOException {
          broken = true;
        }
        if (scenario == 'empty' || scenario == 'denied') {
          expect(reply.statusCode, scenario == 'empty' ? 502 : 403);
          expect(requests, hasLength(1));
          expect(received, isEmpty);
        } else if (full || scenario == 'partial') {
          expect(reply.statusCode, full ? 200 : 206);
          expect(received, all.sublist(start, end));
          expect(
            requests,
            full ? ['', 'bytes=2-11'] : ['bytes=2-9', 'bytes=4-9', 'bytes=6-9'],
          );
          expect(broken, false);
        } else {
          expect(
            requests,
            hasLength(
              scenario == 'empty'
                  ? 1
                  : scenario == 'truncated'
                  ? 3
                  : 2,
            ),
          );
          expect(
            observed,
            scenario == 'empty'
                ? 0
                : scenario == 'truncated'
                ? 6
                : 2,
          );
          expect(received, all.sublist(start, start + received.length));
          expect(received.length, lessThanOrEqualTo(observed));
        }
      },
      timeout: const Timeout(Duration(seconds: 8)),
    );
  }
  test(
    'two media relays reuse the idle watchdog while forwarding original bytes',
    () async {
      final origin = await _local();
      final mini = await _local();
      final tv = await _local();
      final player = _client();
      final data = Uint8List.fromList(List.generate(8192, (n) => n & 255));
      const length = 8 << 20;
      const range = 'bytes=1024-${1024 + length - 1}';
      const reply = 'bytes 1024-${1024 + length - 1}/${length + 2048}';
      final forwarded = <String>[];
      // Bound loopback coalescing so the test also exercises packet-by-packet
      // timers on machines with very large TCP buffers.
      const window = 256 << 10;
      final ack = List.generate(length ~/ window, (_) => Completer<void>());
      var accepted = 0;
      origin.listen((req) async {
        forwarded.add(req.headers.value('Range')!);
        final out = req.response
          ..statusCode = HttpStatus.partialContent
          ..contentLength = length
          ..bufferOutput = false;
        out.headers.set('Content-Range', reply);
        out.headers.set('Set-Cookie', 'private=value');
        out.headers.set('X-Signed-URL', 'local-only');
        for (var i = 0; i < length ~/ data.length; i++) {
          out.add(data);
          final sent = data.length * (i + 1);
          if (sent % window == 0) {
            await out.flush();
            await ack[sent ~/ window - 1].future;
          }
        }
        await out.close();
      });

      var timers = 0, packets = 0, observed = 0;
      void relay(HttpServer local, HttpServer peer) {
        final remote = _client();
        local.listen(
          (req) => miniServe(req, () async {
            final request = await remote.getUrl(_uri(peer, '/media'));
            await runZoned(
              () => miniPipe(
                req,
                request,
                onBytes: (bytes) {
                  packets++;
                  observed += bytes;
                  if (local == tv) {
                    accepted += bytes;
                    if (accepted % window == 0) {
                      ack[accepted ~/ window - 1].complete();
                    }
                  }
                },
              ),
              zoneSpecification: ZoneSpecification(
                createTimer: (self, parent, zone, timeout, run) {
                  if (timeout == const Duration(seconds: 24)) timers++;
                  return parent.createTimer(zone, timeout, run);
                },
              ),
            );
          }),
        );
      }

      relay(mini, origin);
      relay(tv, mini);
      final request = await player.getUrl(_uri(tv, '/stream'));
      request.headers.set('Range', range);
      final response = await request.close();
      expect(response.statusCode, 206);
      expect(response.headers.value('Content-Range'), reply);
      expect(response.headers.value('X-Signed-URL'), isNull);
      expect(response.headers.value('Set-Cookie'), isNull);
      var size = 0;
      await for (final packet in response) {
        if (size == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        for (final byte in packet) {
          if (byte != (size & 255)) fail('corruption at $size');
          size++;
        }
      }
      expect(forwarded, [range]);
      expect(size, length);
      expect(observed, length * 2);
      expect(packets, greaterThanOrEqualTo(2 * ack.length));
      expect(
        timers,
        equals(4),
        reason:
            '$packets packets through two proxies created $timers 24s timers',
      );
    },
  );

  test('stopping a stalled body does not affect the next range', () async {
    final origin = await _local();
    final relay = await _local();
    final player = _client();
    final upstream = _client();
    final released = Completer<Object>();
    origin.listen((req) async {
      final out = req.response
        ..contentLength = 2
        ..bufferOutput = false;
      if (req.uri.path == '/stalled') {
        out.add([1]);
        await out.flush();
        return;
      }
      out.add([2, 3]);
      await out.close();
    });
    relay.listen(
      (req) => miniServe(req, () async {
        final source = await upstream.getUrl(_uri(origin, req.uri.path));
        try {
          await miniPipe(req, source, idle: const Duration(milliseconds: 300));
        } catch (error) {
          if (req.uri.path == '/stalled') released.complete(error);
          rethrow;
        }
      }),
    );
    Future<HttpClientResponse> fetch(String path) async =>
        (await player.getUrl(_uri(relay, path))).close();
    final old = await fetch('/stalled');
    final first = expectLater(old.drain<void>(), throwsA(isA<IOException>()));
    final next = await fetch('/seek');
    expect(await next.expand((packet) => packet).toList(), [2, 3]);
    expect(
      await released.future.timeout(const Duration(seconds: 2)),
      isA<TimeoutException>(),
    );
    await first.timeout(const Duration(seconds: 2));
  });

  test(
    'cloud Retry-After survives both hops without provider credentials',
    () async {
      final origin = await _local();
      final mini = await _local();
      final tv = await _local();
      final player = _client();
      origin.listen((req) {
        final out = req.response..statusCode = 503;
        out.headers.set('Retry-After', '45');
        out.headers.set('Set-Cookie', 'private=value');
        out.headers.set('Location', 'https://example.invalid/?signed');
        out.close();
      });
      for (final (server, next) in [(mini, origin), (tv, mini)]) {
        final client = _client();
        server.listen(
          (r) => miniServe(r, () async {
            await miniPipe(r, await client.getUrl(_uri(next, '/stream')));
          }),
        );
      }
      final response = await (await player.getUrl(_uri(tv, '/stream'))).close();
      await response.drain<void>();
      expect(response.statusCode, 503);
      expect(response.headers.value('Retry-After'), '45');
      expect(response.headers.value('Location'), isNull);
      expect(response.headers.value('Set-Cookie'), isNull);
    },
  );

  test(
    'Mini pauses maintenance when ahead and invalidates the event playlist after eviction',
    () async {
      final root = await Directory.systemTemp.createTemp('mini-clock-');
      addTearDown(() => root.delete(recursive: true));
      final script = File.fromUri(root.uri.resolve('helper'));
      await script.writeAsString(r'''
#!/bin/sh
set -eu
printf 'init' > init.mp4
printf '#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n' > index.m3u8
for i in 0 1 2 3 4 5 6 7 8 ; do
  f="seg-00000$i.m4s"
  printf '1234567890' > "$f"
  printf '#EXTINF:2,\n%s\n' "$f" >> index.m3u8
done
exec /bin/sleep 10
''');
      await Process.run('/bin/chmod', ['700', script.path]);
      var polls = 0;
      final session = await runZoned(
        () => MiniHlsSession.start(
          origin: Uri.parse('http://127.0.0.1:23456/4k.mp4'),
          directory: root,
          mode: 'remux',
          cacheBytes: 20,
          executable: script.path,
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, timeout, run) {
            if (timeout == const Duration(milliseconds: 250)) polls++;
            return parent.createTimer(zone, timeout, run);
          },
        ),
      );
      addTearDown(session.close);
      final relay = await _local();
      relay.listen((req) => session.serve(req, req.uri.pathSegments.last));
      final player = _client();
      Future<String> get(String name) async {
        final res = await (await player.getUrl(_uri(relay, '/$name'))).close();
        expect(res.statusCode, 200);
        return utf8.decoder.bind(res).join();
      }

      final before = await get('index.m3u8');
      expect(before, isNot(contains('EXT-X-GAP')));
      await Future<void>.delayed(const Duration(milliseconds: 850));
      final paused = polls;
      expect(await get('index.m3u8'), before);
      expect(await get('seg-000008.m4s'), '1234567890');
      var after = before;
      for (var i = 0; i < 25 && !after.contains('EXT-X-GAP'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        after = await get('index.m3u8');
      }
      expect(after, contains('#EXT-X-GAP\nseg-000000.m4s'));
      expect(after, isNot(contains('#EXT-X-GAP\nseg-000008.m4s')));
      expect(paused, 1, reason: 'maintenance must sleep with a paused encoder');
    },
    skip: Platform.isWindows,
  );

  test(
    'speculative remux pauses after three segments until a real GET',
    () async {
      final root = await Directory.systemTemp.createTemp('mini-standby-');
      addTearDown(() => root.delete(recursive: true));
      final script = File.fromUri(root.uri.resolve('helper'));
      await script.writeAsString(r'''
#!/bin/sh
set -eu
printf 'init' > init.mp4
printf '#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n' > index.m3u8
for i in 0 1 2 3 ; do
  if [ "$i" = 3 ] ; then
    while [ ! -e ../go ] ; do /bin/sleep 0.05 ; done
  fi
  f="seg-00000$i.m4s"
  printf '1234567890' > "$f"
  printf '#EXTINF:2,\n%s\n' "$f" >> index.m3u8
done
''');
      await Process.run('/bin/chmod', ['700', script.path]);
      final session = await MiniHlsSession.start(
        origin: Uri.parse('http://127.0.0.1:23456/4k.mp4'),
        directory: root,
        mode: 'remux',
        standby: true,
        executable: script.path,
      );
      addTearDown(session.close);
      final relay = await _local();
      relay.listen((req) => session.serve(req, req.uri.pathSegments.last));
      final player = _client();
      Future<String> get(String name, {String method = 'GET'}) async {
        final res = await (await player.openUrl(
          method,
          _uri(relay, '/$name'),
        )).close();
        expect(res.statusCode, 200);
        return utf8.decoder.bind(res).join();
      }

      await Future<void>.delayed(const Duration(milliseconds: 600));
      await File.fromUri(root.uri.resolve('go')).create();
      final before = await get('index.m3u8');
      expect(before, contains('seg-000002.m4s'));
      expect(before, isNot(contains('seg-000003.m4s')));
      await get('seg-000000.m4s', method: 'HEAD');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await get('index.m3u8'), before);
      expect(await get('seg-000000.m4s'), '1234567890');
      var promoted = before;
      for (var i = 0; i < 30 && promoted == before; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        promoted = await get('index.m3u8');
      }
      expect(promoted, contains('seg-000003.m4s'));
    },
    skip: Platform.isWindows,
  );
}
