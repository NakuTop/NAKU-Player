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
  int? disconnectAt;

  Uri get url => Uri.http('127.0.0.1:${server.port}', '/file');

  static Future<_Origin> start(int size, {int? pauseAt}) async {
    final data = Uint8List(size);
    for (var i = 0; i < size; i++) {
      data[i] = i % 239;
    }
    final source = _Origin(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      data,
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
    final cut = disconnectAt;
    if (cut != null && start < cut && cut < end) {
      disconnectAt = null;
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.write(
        'HTTP/1.1 206 Partial Content\r\n'
        'Content-Length: ${end - start}\r\n'
        'Content-Range: bytes $start-${end - 1}/${data.length}\r\n'
        'Connection: close\r\n\r\n',
      );
      socket.add(Uint8List.sublistView(data, start, cut));
      await socket.flush();
      await socket.close();
      return;
    }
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

Future<void> _idle(CinemaOriginalStreamView view) async {
  final clock = Stopwatch()..start();
  while (view.readActivity.pending > 0) {
    if (clock.elapsed > const Duration(seconds: 3)) fail('reader not paused');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test('a playing high-bitrate Mini reader builds a bounded reserve and keeps it after a seek', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(36 * mib);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    final view = await CinemaOriginalStreamView.open(
      origin.url, origin.data.length, null, {}, television: true,
    );
    addTearDown(() async {
      client.close(force: true);
      await view.close();
      await origin.close();
    });
    await view.warmPlayback(start: 0, length: 3 * mib,
        timeout: const Duration(seconds: 2), requiredMbps: 20);
    await _idle(view);
    expect(view.readActivity.bytes, 6 * mib, reason: 'a standby must remain small');
    final first = await _range(client,view.url,'bytes=0-${mib-1}').then(_collect);
    expect(first, Uint8List.sublistView(origin.data, 0, mib));
    await _idle(view);
    final loaded = view.readActivity.bytes;
    expect(loaded,inInclusiveRange(12 * mib,24 * mib));
    expect(origin.ranges,hasLength(1));
    final seek = await _range(client,view.url,'bytes=${27*mib}-${28*mib-1}').then(_collect);
    expect(seek, Uint8List.sublistView(origin.data,27*mib,28*mib));
    await _idle(view);
    expect(view.readActivity.bytes-loaded, 9 * mib);
    expect(origin.ranges,hasLength(2));
    final reuse = await _range(client,view.url,'bytes=${30*mib}-${30*mib+511}').then(_collect);
    expect(reuse, Uint8List.sublistView(origin.data,30*mib,30*mib+512));
    expect(origin.ranges,hasLength(2));
  });
  test('a fast header followed by empty responses cannot win the race', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      r.response.statusCode = HttpStatus.serviceUnavailable;
      await r.response.close();
    });
    final view = await CinemaOriginalStreamView.open(
      Uri.http('127.0.0.1:${server.port}', '/unavailable'),
      7 << 20, null, {},
    );
    try {
      await expectLater(
        view.warmPlayback(
          start: 0, length: 3 << 20, requiredMbps: 16,
          timeout: const Duration(seconds: 2),
          recheck: const Duration(milliseconds: 200),
        ),
        throwsA(isA<HttpException>()),
      );
      await _idle(view);
    } finally {
      await view.close();
      await server.close(force: true);
    }
  });

  for (final tv in [false, true]) {
    test('3 MiB sample rechecks and accepts a recovering peer (TV: $tv)', () async {
      for (final recovers in [false, true]) {
        final origin = await _Origin.start(7 << 20, pauseAt: 64 << 10);
        final view = await CinemaOriginalStreamView.open(
          origin.url, origin.data.length, null, {}, television: tv,
        );
        try {
          final probing = view.warmPlayback(
            start: 0, length: 3 << 20,
            timeout: const Duration(milliseconds: 160),
            recheck: const Duration(milliseconds: 480),
            requiredMbps: 16,
          );
          if (recovers) {
            await origin.firstPacket.future;
            await Future<void>.delayed(const Duration(milliseconds: 230));
            origin.resume.complete();
            expect((await probing)?.bytes, 3 << 20);
          } else {
            await expectLater(probing, throwsA(isA<OriginalSupplyTooSlow>()));
            await _idle(view);
            expect(view.readActivity.bytes, 64 << 10);
          }
          expect(origin.ranges, [(start: 0, end: 7 << 20)]);
        } finally {
          await view.close();
          await origin.close();
        }
      }
    });

    test('samples 3 MiB, reads ahead once and reuses one range (TV: $tv)', () async {
      const mib = 1 << 20;
      const size = 10 * mib;
      final origin = await _Origin.start(size);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      final view = await CinemaOriginalStreamView.open(
        origin.url, size, null, {}, television: tv,
      );
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });

      final sample = await view.warmPlayback(
        start: 0, length: 3 * mib, timeout: const Duration(seconds: 2),
      );
      expect(sample?.bytes, 3 * mib);
      await _idle(view);
      expect(view.readActivity.bytes, 6 * mib);
      expect(origin.ranges, [(start: 0, end: size)]);
      final prefix = await _range(client, view.url, 'bytes=0-1023').then(_collect);
      expect(prefix, origin.data.sublist(0, 1024));
      expect(view.readActivity.bytes, 6 * mib);
      final data = await _range(client, view.url, 'bytes=0-').then(_collect);
      expect(data.length, size);
      expect(data, origin.data);
      expect(view.readActivity.bytes, size);
      expect(origin.ranges, [(start: 0, end: size)]);
      final tail = await _range(client, view.url, 'bytes=-1024').then(_collect);
      expect(tail, origin.data.sublist(size - 1024));
      expect(origin.ranges, hasLength(1));
    });
  }

  test('abandoning a long response cannot block the next decoder seek', () async {
    const mib = 1 << 20;
    const size = 16 * mib;
    final origin = await _Origin.start(size);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    final view = await CinemaOriginalStreamView.open(origin.url, size, null, {});
    addTearDown(() async {
      client.close(force: true);
      await view.close();
      await origin.close();
    });
    await view.warmPlayback(
      start: 0, length: 3 * mib, timeout: const Duration(seconds: 2),
    );
    await _idle(view);
    final old = await _range(client, view.url, 'bytes=0-');
    // Like mpv closing the original range to make a distant keyframe seek.
    expect(await old.first, isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final data = await _range(client, view.url, 'bytes=14680064-')
        .then(_collect)
        .timeout(const Duration(seconds: 2));
    expect(data, origin.data.sublist(14 * mib));
    expect(origin.ranges, [(start: 0, end: size), (start: 14 * mib, end: size)]);
  });

  test('a stalled forward reader releases the old range during a seek', () async {
    const mib = 1 << 20;
    const size = 8 * mib;
    final origin = await _Origin.start(size, pauseAt: 64 << 10);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    final view = await CinemaOriginalStreamView.open(origin.url, size, null, {});
    addTearDown(() async {
      client.close(force: true);
      await view.close();
      await origin.close();
    });
    final sample = await view.warmPlayback(
      start: 0, length: 3 * mib, timeout: const Duration(milliseconds: 250),
    );
    expect(sample?.bytes, 64 << 10);
    expect(view.readActivity.pending, 1);
    final data = await _range(client, view.url, 'bytes=6291456-')
        .then(_collect)
        .timeout(const Duration(seconds: 2));
    await _idle(view);
    expect(data, origin.data.sublist(6 * mib));
    expect(view.readActivity.bytes, (64 << 10) + 2 * mib);
    expect(origin.ranges, [(start: 0, end: size), (start: 6 * mib, end: size)]);
  });

  test('a far seek retires the paused sample and reads only the new range', () async {
    const mib = 1 << 20;
    const size = 10 * mib;
    final origin = await _Origin.start(size);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    final view = await CinemaOriginalStreamView.open(origin.url, size, null, {});
    addTearDown(() async {
      client.close(force: true);
      await view.close();
      await origin.close();
    });
    await view.warmPlayback(
      start: 0, length: 3 * mib, timeout: const Duration(seconds: 2),
    );
    await _idle(view);
    final data = await _range(client, view.url, 'bytes=8388608-').then(_collect);
    expect(data, origin.data.sublist(8 * mib));
    expect(view.readActivity.bytes, 8 * mib);
    expect(origin.ranges, [(start: 0, end: size), (start: 8 * mib, end: size)]);
  });

  test('closing a paused forward reader releases it before its idle timeout', () async {
    const mib = 1 << 20;
    const size = 9 * mib;
    final origin = await _Origin.start(size);
    final view = await CinemaOriginalStreamView.open(origin.url, size, null, {});
    addTearDown(origin.close);
    await view.warmPlayback(
      start: 0, length: 3 * mib, timeout: const Duration(seconds: 2),
    );
    await _idle(view);
    await view.close().timeout(const Duration(seconds: 1));
    expect(view.readActivity.bytes, 6 * mib);
    expect(view.readActivity.pending, 0);
    expect(origin.ranges, [(start: 0, end: size)]);
  });

  test('a linear MKV read crosses relocated attachments without peer reads', () async {
    const start = 16;
    const end = (384 << 10) + 13;
    final origin = await _Origin.start(512 << 10);
    final header = Uint8List.sublistView(origin.data, 0, start);
    final voidHeader = Uint8List.fromList([0xec, 0x20, 0, 1]);
    final firstCluster = Uint8List.sublistView(origin.data, end, end + 128);
    final view = await CinemaOriginalStreamView.open(
      origin.url,
      origin.data.length,
      (start: start, end: end, header: header, voidHeader: voidHeader),
      {end: firstCluster},
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final bytes = await _range(client, view.url, 'bytes=0-${end + 127}')
          .then(_collect);
      expect(bytes.length, end + 128);
      expect(bytes.sublist(0, start), header);
      expect(bytes.sublist(start, start + 4), voidHeader);
      expect(bytes.indexWhere((b) => b != 0, start + 4), greaterThanOrEqualTo(end));
      expect(bytes.sublist(end), firstCluster);
      expect(origin.ranges, isEmpty);
      final tail = await _range(client, view.url, 'bytes=-8').then(_collect);
      expect(tail, origin.data.sublist(end - 8, end));
      expect(origin.ranges, [(start: end - 8, end: end)]);
    } finally {
      client.close(force: true);
      await view.close();
      await origin.close();
    }
  });

  test('index serves an overlapping seek before the tail arrives', () async {
    const start = 1 << 20;
    const end = start + (128 << 10);
    const cut = start + (32 << 10);
    final origin = await _Origin.start(2 << 20, pauseAt: cut);
    final view = await CinemaOriginalStreamView.open(
      origin.url, origin.data.length, null, {},
      indexSpans: [(start: start, end: end)],
      deferIndexes: true,
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final data = BytesBuilder(copy: false);
      final prefix = Completer<void>();
      final playback = _range(client, view.url, 'bytes=$start-${end - 1}').then(
        (response) => response.forEach((chunk) {
          data.add(chunk);
          if (data.length == cut - start) prefix.complete();
        }),
      );
      await prefix.future.timeout(const Duration(seconds: 2));
      final seek = await _range(client, view.url, 'bytes=$start-${start + 7}')
          .then(_collect)
          .timeout(const Duration(seconds: 1));
      expect(seek, Uint8List.sublistView(origin.data, start, start + 8));
      expect(view.readActivity.requests, 0);
      origin.resume.complete();
      await playback;
      expect(data.takeBytes(), Uint8List.sublistView(origin.data, start, end));
      expect(origin.ranges, [(start: start, end: end)]);
    } finally {
      client.close(force: true);
      await view.close();
      await origin.close();
    }
  });

  test('index resumes a short read at the first missing byte', () async {
    const start = 1 << 20;
    const end = start + (128 << 10);
    const cut = start + (32 << 10);
    final origin = await _Origin.start(2 << 20);
    origin.disconnectAt = cut;
    final view = await CinemaOriginalStreamView.open(
      origin.url, origin.data.length, null, {},
      indexSpans: [(start: start, end: end)],
      deferIndexes: true,
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final bytes = await _range(client, view.url, 'bytes=$start-${end - 1}')
          .then(_collect)
          .timeout(const Duration(seconds: 3));
      expect(bytes, Uint8List.sublistView(origin.data, start, end));
      final prefix = await _range(client, view.url, 'bytes=$start-${cut - 1}')
          .then(_collect);
      expect(prefix, Uint8List.sublistView(origin.data, start, cut));
      expect(origin.ranges, [(start: start, end: end), (start: cut, end: end)]);
    } finally {
      client.close(force: true);
      await view.close();
      await origin.close();
    }
  });

  test('only a blocked TV decoder index read signals delayed MKV startup', () async {
    const start = 1 << 20;
    final origin = await _Origin.start(2 << 20, pauseAt: start + 4);
    final view = await CinemaOriginalStreamView.open(
      origin.url, origin.data.length, null, {},
      television: true, indexSpans: [(start: start, end: start + 512)],
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      await origin.firstPacket.future;
      expect(view.slowDecoderIndex, isFalse);
      final playback = _range(client, view.url, 'bytes=$start-${start + 511}').then(_collect);
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(view.slowDecoderIndex, isTrue);
      origin.resume.complete();
      expect(await playback, Uint8List.sublistView(origin.data, start, start + 512));
      expect(view.slowDecoderIndex, isFalse);
      expect(origin.ranges, hasLength(1));
    } finally {
      client.close(force: true);
      await view.close();
      await origin.close();
    }
  });

  test(
    'TV probes beyond the first local burst, shares unfinished bytes and keeps sequential reads alive',
    () async {
      const size = 5 << 20, initial = 384 << 10, burst = 1 << 20;
      final origin = await _Origin.start(size, pauseAt: burst);
      final view = await CinemaOriginalStreamView.open(
        origin.url, size, null,
        {0: Uint8List.sublistView(origin.data, 0, initial)},
        television: true,
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      final sample = await view.warmPlayback(
        start: 0, length: 6 << 20, timeout: const Duration(milliseconds: 200),
      );
      expect(sample?.bytes, burst - initial);
      expect(origin.ranges, [(start: initial, end: size)]);
      final playback = _range(client, view.url, 'bytes=0-').then(_collect);
      origin.resume.complete();
      expect(await playback, origin.data);
      expect(view.readActivity.bytes, size - initial);
      expect(origin.ranges, [(start: initial, end: size)]);
    },
  );

  test(
    'TV keeps a slow incoming piece instead of dropping the reader at six seconds',
    () async {
      const size = 2 << 20, cut = 512 << 10;
      final origin = await _Origin.start(size, pauseAt: cut);
      final view = await CinemaOriginalStreamView.open(
        origin.url, size, null, {}, television: true,
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      final playback = _range(client, view.url, 'bytes=0-').then(_collect);
      await origin.firstPacket.future;
      await Future<void>.delayed(const Duration(milliseconds: 6500));
      origin.resume.complete();
      expect(await playback, origin.data);
      expect(origin.ranges, [(start: 0, end: size)]);
    },
  );

  test(
    'a silent partial response reconnects at the exact missing byte',
    () async {
      const length = 384 << 10, cut = 96 << 10;
      final origin = await _Origin.start(length, pauseAt: cut);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        length,
        null,
        {},
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await Future.wait([view.close(), view.close()]);
        await origin.close();
      });
      final bytes = await _range(
        client,
        view.url,
        'bytes=0-',
      ).then(_collect).timeout(const Duration(seconds: 12));
      expect(bytes, origin.data);
      expect(origin.ranges, [
        (start: 0, end: length),
        (start: cut, end: length),
      ]);
    },
  );
  for (final size in [384 << 10, 2 << 20]) {
    test(
      'an interrupted $size-byte decoder read resumes at its exact offset',
      () async {
        const cut = 96 << 10;
        final origin = await _Origin.start(size);
        origin.disconnectAt = cut;
        final view = await CinemaOriginalStreamView.open(
          origin.url,
          size,
          null,
          {},
        );
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        addTearDown(() async {
          client.close(force: true);
          await view.close();
          await origin.close();
        });
        final bytes = await _range(
          client,
          view.url,
          'bytes=0-',
        ).then(_collect).timeout(const Duration(seconds: 4));
        expect(bytes, origin.data);
        expect(origin.ranges, [(start: 0, end: size), (start: cut, end: size)]);
      },
    );
  }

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
      expect(view.readActivity.bytes, 384 * kib);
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
