import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';

class _Origin {
  _Origin(this.server, this.data, this.pauseAt, this.resume);
  final HttpServer server;
  final Uint8List data;
  final int? pauseAt;
  final Completer<void> resume;
  final firstPacket = Completer<void>();
  final ranges = <({int start, int end})>[];

  Uri get url => Uri.http('127.0.0.1:${server.port}', '/file');

  static Future<_Origin> start(int size, {int? pauseAt}) async {
    final source = _Origin(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      Uint8List.fromList([for (var i = 0; i < size; i++) i % 239]),
      pauseAt,
      Completer<void>(),
    );
    source.server.listen(source._send);
    return source;
  }

  Future<void> _send(HttpRequest request) async {
    final range = RegExp(
      r'^bytes=(\d+)-(\d+)$',
    ).firstMatch(request.headers.value('range')!)!;
    final start = int.parse(range[1]!);
    final end = int.parse(range[2]!) + 1;
    ranges.add((start: start, end: end));
    final res = request.response
      ..bufferOutput = false
      ..statusCode = 206
      ..contentLength = end - start
      ..headers.set('Content-Range', 'bytes $start-${end - 1}/${data.length}');
    try {
      final split = pauseAt;
      if (split != null && start < split && split < end) {
        res.add(Uint8List.sublistView(data, start, split));
        await res.flush();
        if (!firstPacket.isCompleted) firstPacket.complete();
        await resume.future;
        res.add(Uint8List.sublistView(data, split, end));
      } else {
        res.add(Uint8List.sublistView(data, start, end));
      }
      await res.close();
    } on Exception {
      // The test also closes all readers while a temporary range is active.
    }
  }

  Future<void> close() async {
    if (!resume.isCompleted) resume.complete();
    await server.close(force: true);
  }
}

Future<HttpClientResponse> _range(
  HttpClient client,
  Uri url,
  String value,
) async {
  final request = await client.getUrl(url);
  request.headers.set('Range', value);
  final response = await request.close();
  expect(response.statusCode, HttpStatus.partialContent);
  return response;
}

Future<Uint8List> _collect(HttpClientResponse response) async {
  final data = BytesBuilder(copy: false);
  await for (final chunk in response) {
    data.add(chunk);
  }
  return data.takeBytes();
}

void main() {
  test(
    'retiring a losing original closes an in-flight read and its waiters',
    () async {
      const size = 768 * 1024;
      final origin = await _Origin.start(size, pauseAt: 65536);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        size,
        null,
        {},
      );
      addTearDown(origin.close);
      final pending = view.warmPlayback(
        start: 0,
        length: size,
        timeout: const Duration(seconds: 10),
      );
      await origin.firstPacket.future.timeout(const Duration(seconds: 3));
      await view.close().timeout(const Duration(seconds: 3));
      await pending.timeout(const Duration(seconds: 3));
    },
  );

  test(
    'a slow but steadily delivered range survives ten seconds of total reading',
    () async {
      const chunkSize = 64 * 1024, size = 3 * chunkSize;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final res = request.response
          ..bufferOutput = false
          ..statusCode = 206
          ..contentLength = size
          ..headers.set('Content-Range', 'bytes 0-${size - 1}/$size');
        try {
          for (var i = 0; i < 3; i++) {
            if (i > 0)
              await Future<void>.delayed(const Duration(milliseconds: 5300));
            res.add(Uint8List(chunkSize)..[0] = i);
            await res.flush();
          }
          await res.close();
        } on Exception {
          // A failing assertion can tear down the client before all three writes.
        }
      });
      final view = await CinemaOriginalStreamView.open(
        Uri.http('127.0.0.1:${server.port}', '/film'),
        size,
        null,
        {},
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await server.close(force: true);
      });
      final bytes = await _collect(
        await _range(client, view.url, 'bytes=0-${size - 1}'),
      );
      expect(bytes.length, size);
      expect([bytes[0], bytes[chunkSize], bytes[2 * chunkSize]], [0, 1, 2]);
      expect(view.readActivity.bytes, size);
    },
  );

  test(
    'measures fresh MP4 bytes and hands the same unfinished range to the decoder',
    () async {
      const kib = 1024;
      final origin = await _Origin.start(640 * kib, pauseAt: 192 * kib);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        origin.data.length,
        null,
        {0: Uint8List.sublistView(origin.data, 0, 128 * kib)},
        mp4: true,
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });

      final sample = view.warmPlayback(
        start: 0,
        length: 512 * kib,
        timeout: const Duration(milliseconds: 250),
      );
      await origin.firstPacket.future;
      final observed = await sample;
      expect(observed?.bytes, 64 * kib);
      expect(
        view.readActivity.bytes,
        0,
        reason: 'a speculative peer sample has no decoder',
      );
      expect(view.readActivity.pending, 0);
      expect(origin.ranges, [(start: 128 * kib, end: 512 * kib)]);
      expect(view.url.path, endsWith('/video.mp4'));

      final res = await _range(client, view.url, 'bytes=0-${512 * kib - 1}');
      expect(res.headers.contentType?.mimeType, 'video/mp4');
      final received = BytesBuilder(copy: false);
      final prefixReached = Completer<void>();
      final drained = res.forEach((chunk) {
        received.add(chunk);
        if (received.length >= 192 * kib && !prefixReached.isCompleted) {
          prefixReached.complete();
        }
      });
      await prefixReached.future.timeout(const Duration(seconds: 1));
      expect(origin.ranges, hasLength(1));
      origin.resume.complete();
      await drained;
      expect(
        received.takeBytes(),
        Uint8List.sublistView(origin.data, 0, 512 * kib),
      );
      expect(view.readActivity.requests, 1);
      expect(
        view.readActivity.bytes,
        512 * kib,
        reason: 'the decoder also received the already cached 128 KiB',
      );
      expect(
        await view.warmPlayback(
          start: 0,
          length: 512 * kib,
          timeout: const Duration(milliseconds: 50),
        ),
        isNull,
        reason: 'cached bytes do not count as newly delivered throughput',
      );
    },
  );

  test(
    'a playback sample sends its first range ahead of distant indexes',
    () async {
      final origin = await _Origin.start(1 << 20);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        origin.data.length,
        null,
        {},
        indexSpans: [(start: 896 << 10, end: 900 << 10)],
        deferIndexes: true,
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });

      final sample = await view.warmPlayback(
        start: 128 << 10,
        length: 256 << 10,
        timeout: const Duration(seconds: 1),
      );
      expect(sample?.bytes, 256 << 10);
      final index = await _range(
        client,
        view.url,
        'bytes=${896 << 10}-${(900 << 10) - 1}',
      ).then(_collect);
      expect(index, Uint8List.sublistView(origin.data, 896 << 10, 900 << 10));
      expect(origin.ranges, [
        (start: 128 << 10, end: 384 << 10),
        (start: 896 << 10, end: 900 << 10),
      ]);
    },
  );

  test(
    'coalesces an overlapping seek while the original range is still streaming',
    () async {
      const kib = 1024;
      final origin = await _Origin.start(384 * kib, pauseAt: 128 * kib);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        origin.data.length,
        null,
        {},
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });

      final larger = _range(
        client,
        view.url,
        'bytes=${64 * kib}-${256 * kib - 1}',
      ).then(_collect);
      await origin.firstPacket.future;
      final seek = await _range(
        client,
        view.url,
        'bytes=${96 * kib}-${112 * kib - 1}',
      ).then(_collect).timeout(const Duration(seconds: 1));
      expect(seek, Uint8List.sublistView(origin.data, 96 * kib, 112 * kib));
      expect(origin.ranges, [(start: 64 * kib, end: 256 * kib)]);
      origin.resume.complete();
      expect(
        await larger,
        Uint8List.sublistView(origin.data, 64 * kib, 256 * kib),
      );
    },
  );

  test(
    'long playback is streamed and only recent bytes survive for a seek',
    () async {
      const kib = 1024;
      const size = 5 << 20;
      final origin = await _Origin.start(size);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        origin.data.length,
        null,
        {},
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });

      final contents = await _range(
        client,
        view.url,
        'bytes=0-',
      ).then(_collect);
      expect(contents, origin.data);
      expect(origin.ranges, [(start: 0, end: size)]);
      final nearTail = await _range(
        client,
        view.url,
        'bytes=-${64 * kib}',
      ).then(_collect);
      expect(nearTail, Uint8List.sublistView(origin.data, size - 64 * kib));
      expect(origin.ranges, hasLength(1));
      final discarded = await _range(
        client,
        view.url,
        'bytes=0-1023',
      ).then(_collect);
      expect(discarded, Uint8List.sublistView(origin.data, 0, 1024));
      expect(origin.ranges, [(start: 0, end: size), (start: 0, end: 1024)]);
    },
  );
}
