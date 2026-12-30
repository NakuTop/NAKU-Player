import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_cache.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';

void main() {
  const size = (width: 1920, height: 1080);
  late HttpServer server;
  late CinemaMediaCache cache;
  late Directory dir;
  final docs = <String, String>{};
  final hits = <String, int>{};
  final broken = <String>{};
  final headers = <String, String>{'X-Route': 'next'};
  String url(String path) => 'http://127.0.0.1:${server.port}/$path';
  Future<bool> warm([String path = 'master.m3u8']) =>
      cache.tryWarmNext(url(path), headers, playingSize: size);
  late Completer<void> held, resume;
  String? delay;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('naku-next-reader-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    cache = CinemaMediaCache(
      directory: dir,
      transport: CinemaMediaTransport(dio: Dio()),
    );
    hits.clear();
    broken.clear();
    held = Completer<void>();
    resume = Completer<void>();
    delay = null;
    docs
      ..clear()
      ..['next.m3u8'] =
          '#EXTM3U\n#EXTINF:6,\na.ts\n#EXTINF:6,\nb.ts\n#EXTINF:6,\nc.ts\n#EXT-X-ENDLIST\n';
    server.listen((r) async {
      final path = r.uri.pathSegments.last;
      hits.update(path, (n) => n + 1, ifAbsent: () => 1);
      try {
        if (path == delay) {
          if (!held.isCompleted) held.complete();
          await resume.future;
        }
        if (r.headers.value('x-route') != 'next' || broken.contains(path)) {
          r.response.statusCode = 403;
        } else if (docs.containsKey(path)) {
          r.response.write(docs[path]!);
        } else {
          r.response.add(Uint8List(16 << 10));
        }
        await r.response.close();
      } on IOException {
        // A foreground read can retire a speculative socket.
      }
    });
  });
  tearDown(() async {
    if (!resume.isCompleted) resume.complete();
    await cache.shutdown();
    cache.dispose();
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('HTTP 200 challenge cannot poison the next accepted warmup', () async {
    docs['a.ts'] = '<!DOCTYPE html><html>retry later</html>';
    expect(await warm('next.m3u8'), isFalse);
    expect(cache.bytesUsed, 0);
    docs.remove('a.ts');
    expect(await warm('next.m3u8'), isTrue);
    expect(hits['a.ts'], 2);
  });

  test(
    'duplicate video URIs and matching encodes resolve once in player order',
    () async {
      docs['master.m3u8'] =
          '#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1920x1080,CODECS="avc1"\nslow.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=3000,RESOLUTION=1920x1080,CODECS="avc1",AUDIO="a"\nnext.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=3000,RESOLUTION=1920x1080,CODECS="avc1",AUDIO="b"\nnext.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=5000,RESOLUTION=3840x2160\nlarge.m3u8\n';
      expect(await warm(), isTrue);
      expect(hits, {'master.m3u8': 1, 'next.m3u8': 1, 'a.ts': 1, 'b.ts': 1});
      expect(await warm(), isTrue);
      expect(hits['a.ts'], 1);
      expect(hits['b.ts'], 1);
    },
  );

  test(
    'ambiguous encodes, loops and live playlists cannot masquerade as ready',
    () async {
      docs['master.m3u8'] =
          '#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1920x1080,CODECS="avc1"\nfirst.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=2000,RESOLUTION=1920x1080,CODECS="hvc1",VIDEO-RANGE=PQ\nnext.m3u8\n';
      docs['loop.m3u8'] =
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=9,RESOLUTION=1920x1080\nloop.m3u8\n';
      docs['live.m3u8'] = '#EXTM3U\n#EXTINF:6,\nstream.ts\n';
      expect(await warm(), isFalse);
      expect(await warm('loop.m3u8'), isFalse);
      expect(await warm('live.m3u8'), isFalse);
      expect(hits, {'master.m3u8': 1, 'loop.m3u8': 1, 'live.m3u8': 1});
    },
  );

  test(
    'unreadable first segment remains retryable, second failure retains head',
    () async {
      broken.add('a.ts');
      expect(await warm('next.m3u8'), isFalse);
      expect(hits.containsKey('b.ts'), isFalse);
      broken
        ..clear()
        ..add('b.ts');
      expect(await warm('next.m3u8'), isTrue);
      expect(hits['a.ts'], 2);
      expect(hits['b.ts'], 1);
    },
  );

  test('foreground preemption leaves the next idle warmup eligible', () async {
    docs['current.m3u8'] = '#EXTM3U\n#EXTINF:6,\ncurrent.ts\n';
    delay = 'next.m3u8';
    final playing = (await cache.open(url('current.m3u8'), headers))!;
    final pending = warm('next.m3u8');
    await held.future.timeout(const Duration(seconds: 2));
    expect(await warm('next.m3u8'), isFalse);
    expect(hits['next.m3u8'], 1);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final req = await client.getUrl(Uri.parse(playing.url));
      await (await req.close()).drain<void>();
      expect(await pending.timeout(const Duration(seconds: 2)), isFalse);
      resume.complete();
      expect(await warm('next.m3u8'), isTrue);
      expect(hits['a.ts'], 1);
    } finally {
      client.close(force: true);
      await playing.session.close();
    }
  });

  test('cancelled or history-disabled writes do not contact origin', () async {
    final token = CancelToken()..cancel();
    expect(
      await cache.tryWarmNext(url('next.m3u8'), headers, cancel: token),
      isFalse,
    );
    await cache.retainHistory({'other'});
    expect(await warm('next.m3u8'), isFalse);
    expect(hits, isEmpty);
  });
}
