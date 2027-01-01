import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';

const length = 16100000000;
const first = length - 4096;
const end = length - 1;
const range = 'bytes=$first-$end';

/// Two real HTTP hops, including nonzero decoder reads above 32-bit limits.
class _Relay {
  final requests = <String>[], repairs = <String>[];
  final bytes = List<int>.generate(4096, (i) => i % 251);
  late final HttpServer source, host;
  final client = miniHttp(), player = miniHttp();
  var revoked = false;
  Future<void> start(List<String> script) async {
    host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      player.close(force: true);
      client.close(force: true);
      await host.close(force: true);
      await source.close(force: true);
    });
    final url = Uri.http('127.0.0.1:${source.port}', '/one');
    host.listen(
      (r) => miniServe(r, () async {
        await miniPipe(
          r,
          await client.getUrl(url),
          expectedLength: length,
          reopen: () {
            if (revoked) throw const FormatException('revoked');
            return client.getUrl(url);
          },
          onRetry: (attempt, reason) => repairs.add('$attempt:$reason'),
        );
      }),
    );
    source.listen((r) async {
      final requestRange = r.headers.value('range')!;
      final index = requests.length;
      requests.add(requestRange);
      final action = script[index];
      final from = int.parse(requestRange.substring(6).split('-').first);
      final out = r.response..bufferOutput = false;
      if (action == 'reset') {
        (await out.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      if (action == 'revoke') revoked = true;
      if (action.startsWith('backoff')) out.headers.set('retry-after', '8');
      final code =
          int.tryParse(action) ??
          switch (action) {
            'backoff' => 503,
            'backoff502' => 502,
            'revoke' => 502,
            _ => 206,
          };
      out.statusCode = code;
      if (code != 206) {
        out.contentLength = 0;
        await out.close();
        return;
      }
      out.contentLength = length - from;
      out.headers.set(
        'content-range',
        'bytes $from-$end/${action == 'wrong' ? length + 1 : length}',
      );
      out.headers.set('etag', action == 'replace' ? '"other"' : '"object"');
      if (action == 'empty' || action == 'cut') {
        final socket = await out.detachSocket();
        if (action == 'cut') {
          socket.add(bytes.sublist(from - first, from - first + 1024));
        }
        await socket.flush();
        await socket.close();
        return;
      }
      out.add(bytes.sublist(from - first));
      await out.close();
    });
  }

  Future<HttpClientResponse> request() async {
    final req = await player.getUrl(
      Uri.http('127.0.0.1:${host.port}', '/source'),
    );
    req.headers.set('range', range);
    return req.close();
  }
}

void main() {
  for (final action in ['reset', '502', '504', 'empty']) {
    test('Mini retries one verified $action before byte zero', () async {
      final s = _Relay();
      await s.start([action, 'ok']);
      final reply = await s.request();
      expect(reply.statusCode, 206);
      expect(reply.headers.value('content-range'), 'bytes $first-$end/$length');
      expect(reply.headers.value('X-Naku-Recovery'), isNull);
      expect(await reply.expand((x) => x).toList(), s.bytes);
      expect(s.requests, [range, range]);
      expect(s.repairs, hasLength(1));
    });
  }
  for (final action in ['reset', '502', 'empty']) {
    test(
      'Mini keeps the precise cursor after a short read then $action',
      () async {
        final s = _Relay();
        await s.start(['cut', action, 'ok']);
        final reply = await s.request();
        expect(reply.statusCode, 206);
        expect(await reply.expand((x) => x).toList(), s.bytes);
        const tail = 'bytes=${first + 1024}-$end';
        expect(s.requests, [range, tail, tail]);
        expect(s.repairs, hasLength(2));
      },
    );
  }
  for (final action in [
    '403',
    '429',
    '416',
    'backoff',
    'backoff502',
    'wrong',
    'revoke',
  ]) {
    test('Mini never silently replaces a rejected $action', () async {
      final s = _Relay();
      await s.start([action]);
      final reply = await s.request();
      expect(reply.statusCode, switch (action) {
        'wrong' => 502,
        'revoke' => 403,
        'backoff' => 503,
        'backoff502' => 502,
        _ => int.parse(action),
      });
      if (action.startsWith('backoff')) {
        expect(reply.headers.value('retry-after'), '8');
      }
      expect(await reply.expand((x) => x).toList(), isEmpty);
      expect(s.requests, [range]);
    });
  }
  for (final action in ['empty', 'replace', '502', 'reset', 'wrong']) {
    test('Mini limits same-gap recovery and rejects changed $action', () async {
      final s = _Relay();
      await s.start(['empty', action]);
      final reply = await s.request();
      expect(reply.statusCode, 502);
      expect(reply.headers.value('X-Naku-Recovery'), 'exhausted');
      expect(await reply.expand((x) => x).toList(), isEmpty);
      expect(s.requests, [range, range]);
    });
  }
}
