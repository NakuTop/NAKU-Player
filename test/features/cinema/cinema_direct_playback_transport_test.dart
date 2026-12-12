import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_cache.dart';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';

import 'cinema_video_metadata_test.dart' show metadataTs;

const _master =
    '#EXTM3U\n'
    '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="stereo",NAME="原声",URI="audio.m3u8"\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1920x1080,AUDIO="stereo"\n'
    'video.m3u8\n';
const _video =
    '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
    '#EXTINF:5,\nvideo.ts\n#EXT-X-ENDLIST\n';
const _audio = '#EXTM3U\n#EXTINF:5,\naudio.ts\n#EXT-X-ENDLIST\n';
const _policy = CinemaMediaRoutingPolicy.directOnly;

String mediaUri(String text) =>
    text.split('\n').firstWhere((line) => line.startsWith('http'));

String attributeUri(String text) =>
    RegExp(r'URI="([^"]+)"').firstMatch(text)![1]!;

class _ConfiguredOrigin implements HttpClientAdapter {
  final requests = <String>[];
  final reading = Completer<void>();
  late final body = StreamController<Uint8List>(onListen: reading.complete);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    requests.add(path);
    if (path == '/video.ts') return ResponseBody(body.stream, 200);
    return ResponseBody.fromString(
      path == '/master.m3u8' ? _master : _video,
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'direct cache streams never adopt an active configured transfer',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'direct-hls-cache-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final actualRequests = <String>[];
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((request) async {
        final path = request.uri.path;
        actualRequests.add(path);
        request.response.write(switch (path) {
          '/master.m3u8' => _master,
          '/video.m3u8' => _video,
          '/audio.m3u8' => _audio,
          '/key.bin' => 'key',
          '/audio.ts' => 'audio',
          '/video.ts' => 'direct segment',
          _ => throw StateError('Unexpected fixture request: $path'),
        });
        await request.response.close();
      });
      final configured = _ConfiguredOrigin();
      final dio = Dio()..httpClientAdapter = configured;
      addTearDown(() => dio.close(force: true));
      final cache = CinemaMediaCache(
        directory: directory,
        transport: CinemaMediaTransport(dio: dio),
      );
      addTearDown(cache.shutdown);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      Future<String> read(String url) async {
        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        expect(response.statusCode, HttpStatus.ok);
        return response.transform(utf8.decoder).join();
      }

      final url = 'http://127.0.0.1:${upstream.port}/master.m3u8';
      final legacy = (await cache.open(
        url,
        {},
        backgroundPrefetchAllowed: false,
      ))!;
      final direct = (await cache.open(
        url,
        {},
        routingPolicy: _policy,
        backgroundPrefetchAllowed: false,
      ))!;
      final legacyVideo = mediaUri(
        await read(mediaUri(await read(legacy.url))),
      );
      final master = await read(direct.url);
      final video = await read(mediaUri(master));
      final audio = await read(attributeUri(master));
      final pending = read(legacyVideo);
      await configured.reading.future;
      try {
        expect(
          await read(mediaUri(video)).timeout(const Duration(seconds: 2)),
          'direct segment',
        );
        expect(await read(attributeUri(video)), 'key');
        expect(await read(mediaUri(audio)), 'audio');
        expect(direct.session.networkRoute, '直连');
        expect(configured.requests, [
          '/master.m3u8',
          '/video.m3u8',
          '/video.ts',
        ]);
        expect(actualRequests, [
          '/master.m3u8',
          '/video.m3u8',
          '/audio.m3u8',
          '/video.ts',
          '/key.bin',
          '/audio.ts',
        ]);
      } finally {
        configured.body.add(
          Uint8List.fromList(utf8.encode('configured segment')),
        );
        await configured.body.close();
        expect(await pending, 'configured segment');
      }
    },
  );

  for (final policy in CinemaMediaRoutingPolicy.values) {
    test(
      'ordinary ${policy.name} media is measured again after a new network ID',
      () async {
        var identity = 'wifi-one';
        final network = CinemaMediaNetwork(
          readAndroidNetwork: () async => identity,
        );
        var requests = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          requests++;
          if (request.uri.path.endsWith('.m3u8')) {
            request.response.write('#EXTM3U\n#EXTINF:5,\nsample.ts\n');
          } else {
            request.response.add([...metadataTs(), ...Uint8List(2048)]);
          }
          await request.response.close();
        });
        final url = 'http://127.0.0.1:${server.port}/master.m3u8';
        final probe = CinemaMediaProbe(routingPolicy: policy, network: network);
        addTearDown(() => probe.transport.dio.close(force: true));

        final first = await probe.measure(url, {}, hls: true);
        expect(first.ok, isTrue);
        if (policy == CinemaMediaRoutingPolicy.directOnly)
          expect(first.viaProxy, isFalse);
        expect(first.networkRevision, network.revision);
        expect(first.confirmedQualityTier, 720);
        expect(requests, 2);
        expect(await probe.measure(url, {}, hls: true), same(first));
        expect(requests, 2);

        identity = 'wifi-two';
        await network.refresh(force: true);
        final second = await probe.measure(url, {}, hls: true);
        expect(second.ok, isTrue);
        expect(second.networkRevision, isNot(first.networkRevision));
        expect(requests, 4);
      },
    );
  }
}
