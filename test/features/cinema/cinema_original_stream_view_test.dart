import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';

// Simulates a URL request waiting for a pooled connection even after close.
class _BlockedCueOrigin extends CloudOrigin {
  _BlockedCueOrigin(super.file, this.stallAt);
  final int stallAt;
  bool blocked = false;

  @override
  Future<HttpClientResponse> range(HttpClient client, int start, int end) {
    if (start == stallAt && !blocked) {
      blocked = true;
      return Completer<HttpClientResponse>().future;
    }
    return super.range(client, start, end);
  }
}

// Dart can surface a raw OSError from Socket.startConnect on macOS.
class _ResetSeekOrigin extends CloudOrigin {
  _ResetSeekOrigin(super.file, this.seek);
  final int seek;
  int attempts = 0;

  @override
  Future<HttpClientResponse> range(HttpClient client, int start, int end) {
    if (start == seek && ++attempts == 1) {
      return Future.error(const OSError('Connection reset by peer', 54));
    }
    return super.range(client, start, end);
  }
}

class _Origin {
  _Origin(this.server, this.data, this.pauseAt, this.resume);
  final HttpServer server;
  final Uint8List data;
  final int? pauseAt;
  final Completer<void> resume;
  final firstPacket = Completer<void>();
  final ranges = <({int start, int end})>[];
  int sent = 0;
  int get requested =>
      ranges.fold(0, (total, range) => total + range.end - range.start);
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
      sent += end - start;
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
  // Use the real CloudOrigin and count bytes at the origin, including any
  // speculative ranges which the local forward reader has not consumed.
  Future<CinemaOriginalStreamView> cloudView(
    _Origin origin, {
    int retained = 0,
    int tail = 0,
    bool segmented = false,
    String verifiedSize = '',
  }) async {
    final id = Uri.parse('naku-cloud:high-rate');
    final size = origin.data.length;
    final view = await CinemaOriginalStreamView.open(
      id,
      size,
      null,
      {
        if (retained > 0) 0: Uint8List.sublistView(origin.data, 0, retained),
        if (tail > 0)
          size - tail: Uint8List.sublistView(origin.data, size - tail),
      },
      archive: CloudOrigin(
        CloudMedia(
          id,
          origin.url,
          size,
          (_) async => (url: origin.url, version: 'fixed', length: size),
          segmented: segmented,
          verifiedSize: verifiedSize,
        ),
      ),
    );
    addTearDown(() async {
      await view.close();
      await origin.close();
    });
    return view;
  }

  test('Mini enables paused prefetch after an omitted startup sample', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(29 * mib);
    final view = await cloudView(origin, segmented: true, verifiedSize: '3840×2160');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    view.enableMiniReserve(() async => 10 << 30);
    expect(origin.requested, 0, reason: 'No prefetch before a media request');
    final bytes = await _range(client, view.url, 'bytes=0-${mib - 1}').then(_collect);
    expect(listEquals(bytes, Uint8List.sublistView(origin.data, 0, mib)), isTrue);
    await _idle(view);
    expect(view.miniReadState, 'eof');
    expect(view.miniAheadBytes, 26 * mib);
    expect(origin.requested, 29 * mib);
  });

  // The launch sample is intentionally interrupted. Compare increments
  // only after the first settled position, when no request is in flight.
  for (final jump in [10, 18, 32]) {
    for (final small in [true, false]) {
      test('Mini bridges a $jump MiB rewind during pause (small=$small)', () async {
        const mib = 1 << 20, first = 80, length = 161;
        final origin = await _Origin.start(length * mib);
        final view = await cloudView(origin, segmented: true, verifiedSize: '3840×2160');
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        addTearDown(() => client.close(force: true));
        await view.warmPlayback(
          start: 0, length: 3 * mib, miniPreload: true, earlyHandoff: true,
          timeout: const Duration(seconds: 3), requiredMbps: 14.764,
        );
        final budget = small ? 24 * mib : 1 << 30;
        view.enableMiniReserve(() async => 10 << 30, maxBytes: budget);

        Future<void> read(int from, int count) async {
          final end = (from + count) * mib;
          final bytes = await _range(client, view.url, 'bytes=${from * mib}-${end - 1}').then(_collect);
          expect(listEquals(bytes, Uint8List.sublistView(origin.data, from * mib, end)), isTrue);
        }

        Future<void> pause(int from) async {
          await read(from, 1);
          final settled = small ? 'disk-limit' : 'eof';
          final timer = Stopwatch()..start();
          while (view.miniReadState != settled && timer.elapsed.inSeconds < 6) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect(view.miniReadState, settled);
          expect(view.readActivity.pending, 0);
          expect(view.miniAheadBytes, small ? 60 * mib : (length - from - 3) * mib);
          expect(view.miniDiskBytes, lessThanOrEqualTo(budget));
        }

        await pause(first);
        final position = first - jump;
        final wire = origin.requested, accepted = view.readActivity.bytes;
        final local = view.miniReusedBytes;
        await pause(position);
        final fetched = view.readActivity.bytes - accepted;
        final reused = view.miniReusedBytes - local;
        expect(fetched, origin.requested - wire);
        expect(reused, greaterThanOrEqualTo(3 * mib));
        expect(fetched + reused, view.miniAheadBytes + 3 * mib);
        if (!small) {
          // The old slots are reclaimed, not also counted as parked data.
          expect(view.miniDiskBytes, lessThan((length - position - 24) * mib));
        }
        await read(first - 1, 5);
        await view.close();
        expect(view.miniReadState, 'closed');
        expect(view.miniDiskBytes, 0);
      });
    }
  }

  test('Mini long seek inside a parked slot restores a live horizon', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(103 * mib);
    final view = await cloudView(origin, segmented: true, verifiedSize: '3840×2160');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    await view.warmPlayback(
      start: 0, length: 3 * mib, miniPreload: true, earlyHandoff: true,
      timeout: const Duration(seconds: 3), requiredMbps: 14.764,
    );
    view.enableMiniReserve(() async => 10 << 30);
    Future<void> read(int from, int size) async {
      final end = from + size;
      final bytes = await _range(client, view.url, 'bytes=$from-${end - 1}').then(_collect);
      expect(listEquals(bytes, Uint8List.sublistView(origin.data, from, end)), isTrue);
    }

    await read(0, mib);
    await _idle(view);
    expect(view.miniReadState, 'eof');
    await read(63 * mib, mib);
    final base = view.miniReusedBytes;
    await read(12 * mib + 27, 4 * mib);
    expect(view.miniReadState, isNot('inactive'));
    expect(view.miniReusedBytes - base, greaterThanOrEqualTo(4 * mib));
    await _idle(view);
    expect(view.miniAheadBytes, greaterThanOrEqualTo(30 * mib));
  });

  test('Mini keeps a read horizon when a seek falls below the disk floor', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(144 * mib);
    final view = await cloudView(origin, segmented: true, verifiedSize: '3840×2160');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    await view.warmPlayback(
      start: 0, length: 3 * mib, miniPreload: true, earlyHandoff: true,
      timeout: const Duration(seconds: 3), requiredMbps: 14.764,
    );
    var checks = 0;
    view.enableMiniReserve(() async => ++checks == 1 ? 10 << 30 : 1024);
    await _range(client, view.url, 'bytes=0-${mib - 1}').then(_collect);
    await _idle(view);
    expect(view.miniReadState, 'disk-floor');
    final disk = view.miniDiskBytes;
    expect(disk, greaterThan(0));
    final bytes = await _range(client, view.url, 'bytes=${8 * mib}-${10 * mib - 1}').then(_collect);
    expect(listEquals(bytes, Uint8List.sublistView(origin.data, 8 * mib, 10 * mib)), isTrue);
    await _idle(view);
    expect(view.miniReadState, 'disk-floor');
    expect(view.miniDiskBytes, disk);
    expect(checks, 2);
  });

  test('Mini pause keeps reading beyond RAM, wraps the reserve and never re-fetches a hot seek', () async {
    const mib = 1 << 20, length = 115 * mib;
    final origin = await _Origin.start(length, pauseAt: 45 * mib + 17);
    final view = await cloudView(origin, segmented: true, verifiedSize: '3840x2160');
    await view.warmPlayback(
      start: 0, length: 3 * mib, miniPreload: true, earlyHandoff: true,
      timeout: const Duration(seconds: 3), requiredMbps: 20.495,
    );
    view.enableMiniReserve(() async => 10 << 30, maxBytes: 12 * mib);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final initial = await _range(client, view.url, 'bytes=0-${mib - 1}').then(_collect);
    expect(listEquals(initial, Uint8List.sublistView(origin.data, 0, mib)), isTrue);
    // No further GET while the viewer is paused. The previous server
    // stopped here after 16 x 3 MiB even when space was available.
    Future<void> until(int end) async {
      final timer = Stopwatch()..start();
      while (view.readActivity.bytes < end && timer.elapsed.inSeconds < 4) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(view.readActivity.bytes, end);
      expect(origin.requested, end);
    }
    await origin.firstPacket.future.timeout(const Duration(seconds: 5));
    final deadline = Stopwatch()..start();
    while (view.readActivity.bytes < 45 * mib && deadline.elapsed.inSeconds < 3) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final beforeLastSlot = view.miniDiskBytes;
    origin.resume.complete();
    expect(beforeLastSlot, greaterThanOrEqualTo(6 * mib),
        reason: 'Keep multiple windows open before the last RAM block fills');
    await until(60 * mib);
    expect(view.miniAheadBytes, 57 * mib);
    expect(view.miniDiskBytes, 12 * mib);
    Future<void> verify(int from, int end) async {
      final response = await _range(client, view.url, 'bytes=$from-${end - 1}');
      int pos = from;
      await for (final chunk in response) {
        expect(listEquals(chunk, Uint8List.sublistView(origin.data, pos, pos + chunk.length)), isTrue);
        pos += chunk.length;
      }
      expect(pos, end);
    }
    await verify(mib, 22 * mib);
    await until(81 * mib);
    await verify(45 * mib + 321, 70 * mib);
    await until(length);
    await verify(70 * mib, length);
    expect(view.miniDiskBytes, lessThanOrEqualTo(12 * mib));
    expect(origin.requested, length);
    await view.close();
    expect(view.miniDiskBytes, 0);
    expect(view.miniAheadBytes, 0);
  });

  test('Mini keeps completed seek ranges when direct playback moves and HLS forks', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(113 * mib);
    final view = await cloudView(origin, segmented: true, verifiedSize: '3840x2160');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    await view.warmPlayback(start: 0, length: 3 * mib, miniPreload: true,
        earlyHandoff: true, timeout: const Duration(seconds: 3), requiredMbps: 11.3);
    view.enableMiniReserve(() async => 10 << 30, maxBytes: 12 * mib);
    Future<void> read(CinemaOriginalStreamView reader, int from) async {
      final bytes = await _range(client, reader.url, 'bytes=$from-${from + mib - 1}').then(_collect);
      expect(listEquals(bytes, Uint8List.sublistView(origin.data, from, from + mib)), isTrue);
    }
    await read(view, 0);
    final elapsed = Stopwatch()..start();
    while (view.miniDiskBytes < 12 * mib && elapsed.elapsed.inSeconds < 5) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(view.miniDiskBytes, 12 * mib);
    await read(view, 78 * mib);
    await read(view, 9 * mib + 19);
    expect(view.miniReusedBytes, greaterThanOrEqualTo(mib));
    final next = (await view.forkCloudSeek())!;
    addTearDown(next.close);
    await view.close();
    final accepted = origin.requested;
    await Future.wait([read(next, 9 * mib + 25), read(next, 10 * mib + 100)]);
    expect(next.miniReusedBytes, 2 * mib);
    expect(origin.requested, accepted);
    await next.close();
    expect(next.miniDiskBytes, 0);
  });

  test('Mini re-open from the file header keeps prior and future cached media', () async {
    const mib = 1 << 20, length = 81 * mib;
    final origin = await _Origin.start(length);
    final view = await cloudView(origin, segmented: true, verifiedSize: '3840x2160');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    await view.warmPlayback(
      start: 0, length: 3 * mib, miniPreload: true, earlyHandoff: true,
      timeout: const Duration(seconds: 3), requiredMbps: 11.3,
    );
    view.enableMiniReserve(() async => 10 << 30);
    Future<void> read(int from, int size) async {
      final response = await _range(client, view.url, 'bytes=$from-${from + size - 1}');
      var position = from;
      await for (final bytes in response) {
        expect(listEquals(bytes, Uint8List.sublistView(origin.data, position, position + bytes.length)), isTrue);
        position += bytes.length;
      }
      expect(position, from + size);
    }
    await read(0, mib);
    final watch = Stopwatch()..start();
    while (view.readActivity.bytes < length && watch.elapsed.inSeconds < 5) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(origin.requested, length);
    await read(26 * mib + 1, 8 * mib);
    await read(0, 15 * mib);
    await read(47 * mib, 6 * mib);
    await read(0, 11 * mib);
    await read(16 * mib, 5 * mib);
    expect(origin.requested, length, reason: 'decoder reopened old ranges outside the intro');
    await view.close();
    expect(view.miniDiskBytes, 0);
  });

  test('a verified Mini file hands off a live 64 KiB range and keeps the remainder readable', () async {
    const target = 4 << 20;
    final origin = await _Origin.start(32 << 20, pauseAt: target + (64 << 10));
    origin.data.setAll(target, [0x1f, 0x43, 0xb6, 0x75]);
    final view = await cloudView(origin, retained: 65536, tail: 65536, segmented: true,
        verifiedSize: '3840x1600');
    final sample = await view.warmPlayback(
      start: target,
      length: 3 << 20,
      timeout: const Duration(seconds: 5),
      earlyHandoff: true,
      miniPreload: true,
      validateCluster: true,
    ).timeout(const Duration(seconds: 3));
    expect(sample?.bytes, 64 << 10);
    origin.resume.complete();
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final bytes = await _range(client, view.url, 'bytes=$target-${target + 131071}').then(_collect);
    expect(bytes, origin.data.sublist(target, target + 131072));
  });

  Future<CinemaOriginalStreamView> warmResume(
    _Origin origin,
    int target,
  ) async {
    origin.data.setAll(target, [0x1f, 0x43, 0xb6, 0x75]);
    final view = await cloudView(
      origin,
      retained: 64 << 10,
      tail: 64 << 10,
      segmented: true,
    );
    final sample = await view.warmPlayback(
      start: target,
      length: 3 << 20,
      timeout: const Duration(seconds: 5),
      earlyHandoff: true,
      miniPreload: true,
      validateCluster: true,
    );
    expect(sample!.bytes, greaterThanOrEqualTo(256 << 10));
    return view;
  }

  test('a Quark seek reuses only the immutable header, independently of the playing reader', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(12 * mib);
    final first = await cloudView(origin, retained: 65536, tail: 65536, segmented: true);
    final next = await first.forkCloudSeek();
    expect(next, isNotNull);
    expect(next!.url, isNot(first.url));
    addTearDown(next.close);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final head = await _range(client, next.url, 'bytes=0-65535').then(_collect);
    expect(listEquals(head, Uint8List.sublistView(origin.data, 0, 65536)), isTrue);
    expect(origin.ranges, isEmpty);
    await first.close();
    final data = await _range(client, next.url, 'bytes=8388608-8454143').then(_collect);
    expect(listEquals(data, Uint8List.sublistView(origin.data, 8*mib, 8*mib+65536)), isTrue);
    expect(await first.forkCloudSeek(), isNull);
    final network = await cloudView(await _Origin.start(mib));
    expect(await network.forkCloudSeek(), isNull);
  });

  test('Mini header and Cues probes keep the sampled resume reader', () async {
    const mib = 1 << 20, size = 24 * mib, target = 12 * mib;
    const cue = size - 65536, gap = target + (512 << 10) + 4096;
    final origin = await _Origin.start(size, pauseAt: gap);
    final view = await warmResume(origin, target);
    await origin.firstPacket.future.timeout(const Duration(seconds: 2));
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    // FFmpeg reads past the retained header before seeking to the tail
    // index and then the indexed Cluster. The first GET is open-ended.
    final intro = await _range(client, view.url, 'bytes=0-');
    final prefix = BytesBuilder(copy: false);
    await for (final chunk in intro) {
      prefix.add(chunk);
      if (prefix.length >= 192 << 10) break;
    }
    expect(prefix.length, greaterThanOrEqualTo(192 << 10));
    expect(
      listEquals(
        prefix.toBytes(),
        Uint8List.sublistView(origin.data, 0, prefix.length),
      ),
      isTrue,
    );
    final index = await _range(client, view.url, 'bytes=$cue-').then(_collect);
    expect(listEquals(index, Uint8List.sublistView(origin.data, cue)), isTrue);
    origin.resume.complete();
    final data = await _range(
      client,
      view.url,
      'bytes=$target-${target + mib - 1}',
    ).then(_collect).timeout(const Duration(seconds: 5));
    expect(
      listEquals(
        data,
        Uint8List.sublistView(origin.data, target, target + mib),
      ),
      isTrue,
    );
    expect(
      origin.ranges.where((r) => r.start <= gap && gap < r.end),
      hasLength(1),
    );
  });

  test('Media3 can reopen the intro after Cues without losing a primed resume', () async {
    const mib = 1 << 20, target = 11 * mib, size = 26 * mib;
    const probe = target + 7 * mib + 181;
    final origin = await _Origin.start(size);
    final view = await warmResume(origin, target);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final elapsed = Stopwatch()..start();
    while (!origin.ranges.any((r) => r.start <= probe && probe < r.end)) {
      if (elapsed.elapsed.inSeconds >= 5) fail('resume did not warm');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    Future<void> intro(int start) async {
      final response = await _range(client, view.url, 'bytes=$start-');
      var offset = start;
      await for (final bytes in response) {
        expect(listEquals(bytes, Uint8List.sublistView(origin.data,
            offset, offset + bytes.length)), isTrue);
        offset += bytes.length;
        if (offset >= 110000) break;
      }
    }
    await intro(0);
    await _range(client, view.url, 'bytes=${size - 65536}-').then(_collect);
    await intro(14981);
    final data = await _range(client, view.url,
        'bytes=$target-${target + 8 * mib - 1}').then(_collect);
    expect(listEquals(data, Uint8List.sublistView(origin.data, target, target + 8 * mib)), isTrue);
    expect(origin.ranges.where((r) => r.start <= probe && probe < r.end),
        hasLength(1), reason: 'reuse bytes beyond the two retained intro windows');
  });

  test('Mini can read linearly past the initial resume probe', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(14 * mib);
    final view = await warmResume(origin, 9 * mib);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final bytes = await _range(
      client,
      view.url,
      'bytes=0-',
    ).then(_collect).timeout(const Duration(seconds: 8));
    expect(listEquals(bytes, origin.data), isTrue);
    expect(origin.ranges.any((r) => r.start == 4 * mib), isTrue);
  });

  test('overlapping decoder ranges cannot displace a newer cloud reader', () async {
    // A demuxer opens another range after reading the tail index. The
    // superseded request can remain open under LAN backpressure. Its late
    // reads must never cancel the newer reader or truncate either response.
    const mib = 1 << 20, size = 28 * mib, next = 15 * mib + 37;
    final origin = await _Origin.start(size);
    final view = await cloudView(origin, segmented: true, retained: 65536);
    await view.warmPlayback(
      start: 0,
      length: 3 * mib,
      timeout: const Duration(seconds: 4),
      requiredMbps: 22,
      earlyHandoff: true,
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final old = await _range(client, view.url, 'bytes=99-');
    final fresh = await _range(client, view.url, 'bytes=$next-');
    final results = await Future.wait([
      _collect(fresh),
      _collect(old),
    ]).timeout(const Duration(seconds: 10));
    expect(listEquals(results.first, Uint8List.sublistView(origin.data, next)), isTrue);
    expect(listEquals(results.last, Uint8List.sublistView(origin.data, 99)), isTrue);
  });

  test('cloud seek skips an unfilled opening reservation', () async {
    const mib = 1 << 20;
    // Stop inside the first media range, even with 8 KiB seek slices.
    final origin = await _Origin.start(16 * mib, pauseAt: 4096);
    final view = await cloudView(origin, segmented: true);
    final warm = view.warmPlayback(
      start: 0,
      length: 3 * mib,
      timeout: const Duration(seconds: 6),
      requiredMbps: 26.69,
      earlyHandoff: true,
    );
    await origin.firstPacket.future.timeout(const Duration(seconds: 2));
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    const start = 2 * mib + 147, end = start + 2 * mib;
    final bytes = await _range(client, view.url, 'bytes=$start-${end - 1}')
        .then(_collect)
        .timeout(const Duration(seconds: 2));
    expect(listEquals(bytes, Uint8List.sublistView(origin.data, start, end)), isTrue);
    expect(origin.ranges.any((r) => r.start == start), isTrue);
    origin.resume.complete();
    await warm;
  });

  test('cloud seek retries a connection reset before the first byte', () async {
    const mib = 1 << 20, size = 6 * mib, start = mib + 7, end = start + mib;
    final origin = await _Origin.start(size);
    addTearDown(origin.close);
    final id = Uri.parse('naku-cloud:reset-seek');
    final cloud = _ResetSeekOrigin(
      CloudMedia(
        id, origin.url, size,
        (_) async => (url: origin.url, length: size, version: 'fixed'),
        segmented: true,
      ),
      start,
    );
    final view = await CinemaOriginalStreamView.open(
      id, size, null, const {}, archive: cloud,
    );
    addTearDown(view.close);
    await view.warmPlayback(
      start: 0, length: 65536, timeout: const Duration(seconds: 2),
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final bytes = await _range(client, view.url, 'bytes=$start-${end - 1}')
        .then(_collect)
        .timeout(const Duration(seconds: 2));
    expect(cloud.attempts, 2);
    expect(listEquals(bytes, Uint8List.sublistView(origin.data, start, end)), isTrue);
  });

  test('a track with no duration still gets lookahead after a distant seek', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(24 * mib);
    final view = await cloudView(origin, segmented: true);
    await view.warmPlayback(
      start: 0, length: 3 * mib, timeout: const Duration(seconds: 5),
      earlyHandoff: true,
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    const start = 14 * mib + 5, end = start + mib;
    final data = await _range(client, view.url, 'bytes=$start-${end - 1}')
        .then(_collect).timeout(const Duration(seconds: 5));
    expect(listEquals(data, Uint8List.sublistView(origin.data, start, end)), isTrue);
    for (var i = 0; i < 50 && !origin.ranges.any((v) => v.end > end); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(origin.ranges.any((v) => v.end > end), isTrue);
  });

  test('a queued cue read cannot strand an open-ended decoder seek', () async {
    const size = 5 << 20, start = size - 802129;
    final origin = await _Origin.start(size);
    addTearDown(origin.close);
    final id = Uri.parse('naku-cloud:cues');
    final cloud = _BlockedCueOrigin(
      CloudMedia(
        id, origin.url, size,
        (_) async => (url: origin.url, length: size, version: 'cues'),
        segmented: true,
      ),
      start + (16 << 10),
    );
    final view = await CinemaOriginalStreamView.open(
      id, size, null, const {},
      indexSpans: [(start: start, end: size)],
      prioritizeCloudIndexes: true,
      archive: cloud,
    );
    addTearDown(view.close);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final data = await _range(client, view.url, 'bytes=$start-')
        .then(_collect)
        .timeout(const Duration(seconds: 14));
    expect(cloud.blocked, isTrue);
    expect(listEquals(data, Uint8List.sublistView(origin.data, start)), isTrue);
    expect(origin.ranges.where((r) => r.start == start), hasLength(1));
  });

  test('selected cloud overlaps a bounded tail index with retained media', () async {
    const mib = 1 << 20, size = 5 * mib, start = size - 65536;
    final origin = await _Origin.start(size, pauseAt: start + 9000);
    addTearDown(origin.close);
    final id = Uri.parse('naku-cloud:tail');
    final view = await CinemaOriginalStreamView.open(
      id,
      size,
      null,
      {0: Uint8List.sublistView(origin.data, 0, 16384)},
      indexSpans: [(start: start, end: size)],
      deferIndexes: true,
      prioritizeCloudIndexes: true,
      archive: CloudOrigin(CloudMedia(
        id, origin.url, size,
        (_) async => (url: origin.url, length: size, version: 'index'),
        segmented: true,
      )),
    );
    addTearDown(view.close);
    await origin.firstPacket.future.timeout(const Duration(seconds: 2));
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final prefix = await _range(client, view.url, 'bytes=0-1023').then(_collect)
        .timeout(const Duration(seconds: 2));
    expect(prefix, Uint8List.sublistView(origin.data, 0, 1024));
    origin.resume.complete();
    final data = await _range(client, view.url, 'bytes=$start-').then(_collect)
        .timeout(const Duration(seconds: 2));
    expect(listEquals(data, Uint8List.sublistView(origin.data, start)), isTrue);
    expect(origin.ranges, hasLength(4));
    expect(origin.requested, size - start);
    expect(origin.ranges.every((r) => r.start >= start && r.end <= size), isTrue);
  });


  test('seeking back through cached intro rearms forward playback', () async {
    const mib = 1 << 20, away = 18 * mib;
    final origin = await _Origin.start(30 * mib);
    final view = await cloudView(origin, segmented: true);
    await view.warmPlayback(
      start: 0,
      length: 3 * mib,
      timeout: const Duration(seconds: 6),
      requiredMbps: 26.69,
      earlyHandoff: true,
    );
    await _idle(view);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    await _range(client, view.url, 'bytes=$away-${away + mib - 1}')
        .then(_collect)
        .timeout(const Duration(seconds: 6));
    final earlierRequests = origin.ranges.length;
    const start = 12345, end = 8 * mib;
    final bytes = await _range(client, view.url, 'bytes=$start-${end - 1}')
        .then(_collect)
        .timeout(const Duration(seconds: 6));
    expect(listEquals(bytes, Uint8List.sublistView(origin.data, start, end)), isTrue);
    // The consumed prefix must not be fetched again. The new reader must
    // fill beyond the end of this response, rather than the old seek.
    // The HTTP response can finish before the origin observes the next
    // asynchronous request. Only count requests made after the return seek.
    bool continued() => origin.ranges.skip(earlierRequests).any(
      (r) => r.start >= end && r.start < away,
    );
    for (var i = 0; i < 50 && !continued(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(origin.ranges.where((r) => r.start == 0), hasLength(1));
    expect(continued(), isTrue);
  });


  test('cloud retries from the first missing byte while crossing windows', () async {
    const mib = 1 << 20, retained = 213123, end = 19 * mib + 37;
    final origin = await _Origin.start(24 * mib);
    final view = await cloudView(origin, segmented: true, retained: retained);
    const cut = retained + 39315;
    origin.disconnectAt = cut;
    final warm = await view.warmPlayback(
      start: 0,
      length: 3 * mib,
      timeout: const Duration(seconds: 6),
      requiredMbps: 26.69,
      earlyHandoff: true,
    );
    expect(warm, isNotNull);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final bytes = await _range(client, view.url, 'bytes=0-${end - 1}')
        .then(_collect)
        .timeout(const Duration(seconds: 8));
    expect(listEquals(bytes, Uint8List.sublistView(origin.data, 0, end)), isTrue);
    expect(origin.ranges.where((r) => r.start == cut), hasLength(1));
    expect(origin.ranges.any((r) => r.start < retained), isFalse);
  });


  test('manual cloud opens a partial range and reuses it for playback', () async {
    const mib = 1 << 20;
    final origin = await _Origin.start(16 * mib, pauseAt: 160 << 10);
    final view = await cloudView(origin);
    final warm = view.warmPlayback(
      start: 0,
      length: 3 * mib,
      timeout: const Duration(seconds: 6),
      requiredMbps: 26.69,
      earlyHandoff: true,
    );
    await origin.firstPacket.future.timeout(const Duration(seconds: 2));
    expect((await warm.timeout(const Duration(seconds: 2)))?.bytes, 128 << 10);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final initial = await _range(client, view.url, 'bytes=0-65535').then(_collect);
    expect(listEquals(initial, Uint8List.sublistView(origin.data, 0, 65536)), isTrue);
    origin.resume.complete();
    final rest = await _range(client, view.url, 'bytes=65536-1048575').then(_collect);
    expect(listEquals(rest, Uint8List.sublistView(origin.data, 65536, mib)), isTrue);
    expect(origin.ranges.where((r) => r.start == 0), hasLength(1));
  });

  test(
    'high-rate cloud keeps standby requests within the two windows',
    () async {
      const mib = 1 << 20;
      final origin = await _Origin.start(72 * mib, pauseAt: 64 << 10);
      final view = await cloudView(origin);
      final warm = view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 5),
        requiredMbps: 26.69,
      );
      await origin.firstPacket.future.timeout(const Duration(seconds: 2));
      // Let the other lanes run ahead of the slow first lane.
      final waiting = Stopwatch()..start();
      while (origin.sent == 0 && waiting.elapsedMilliseconds < 1200) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(origin.sent, greaterThan(0));
      expect(
        origin.ranges.where((r) => r.start > 0 && r.end <= 3 * mib),
        isNotEmpty,
      );
      expect(view.readActivity.bytes, lessThanOrEqualTo(64 << 10));
      origin.resume.complete();
      expect((await warm)?.bytes, 3 * mib);
      await _idle(view);
      expect(view.readActivity.bytes, 6 * mib);
      expect(origin.requested, 6 * mib, reason: 'sent ${origin.sent}');
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final data = await _range(
        client,
        view.url,
        'bytes=0-${9 * mib - 1}',
      ).then(_collect);
      expect(
        listEquals(data, Uint8List.sublistView(origin.data, 0, 9 * mib)),
        isTrue,
      );
      await _idle(view);
      expect(origin.requested, inInclusiveRange(12 * mib, 33 * mib));
    },
  );

  test(
    'high-rate cloud streams the first seek packet and reuses a backtrack',
    () async {
      const mib = 1 << 20, seek = 40 * mib, cut = 64 << 10;
      final origin = await _Origin.start(72 * mib, pauseAt: seek + cut);
      final view = await cloudView(origin);
      await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 5),
        requiredMbps: 26.69,
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final firstByte = Completer<void>();
      final bytes = BytesBuilder(copy: false);
      final read = _range(client, view.url, 'bytes=$seek-${seek + 2 * mib - 1}')
          .then((response) async {
            await for (final chunk in response) {
              bytes.add(chunk);
              if (!firstByte.isCompleted) firstByte.complete();
            }
          });
      await origin.firstPacket.future.timeout(const Duration(seconds: 3));
      final wait = Stopwatch()..start();
      await firstByte.future.timeout(const Duration(seconds: 2));
      wait.stop();
      expect(bytes.length, lessThanOrEqualTo(cut));
      origin.resume.complete();
      await read.timeout(const Duration(seconds: 5));
      expect(
        listEquals(
          bytes.takeBytes(),
          Uint8List.sublistView(origin.data, seek, seek + 2 * mib),
        ),
        isTrue,
      );
      await _idle(view);
      final back = await _range(
        client,
        view.url,
        'bytes=${11 * mib}-${12 * mib - 1}',
      ).then(_collect);
      expect(
        listEquals(
          back,
          Uint8List.sublistView(origin.data, 11 * mib, 12 * mib),
        ),
        isTrue,
      );
      await _idle(view);
      final prior = origin.requested;
      final replay = await _range(
        client,
        view.url,
        'bytes=${seek + 512}-${seek + mib + 511}',
      ).then(_collect);
      expect(
        listEquals(
          replay,
          Uint8List.sublistView(origin.data, seek + 512, seek + mib + 512),
        ),
        isTrue,
      );
      expect(
        wait.elapsedMilliseconds,
        lessThan(500),
        reason: 'backtrack bytes ${origin.requested - prior}',
      );
      expect(origin.requested, prior);
    },
  );

  test(
    'high-rate cloud rolls past the prefetch horizon without gaps or re-reading the primed header',
    () async {
      const mib = 1 << 20, prefix = 128 << 10;
      const length = 51 * mib + 153;
      const drop = 2 * mib + 322;
      final origin = await _Origin.start(length);
      origin.disconnectAt = drop;
      final view = await cloudView(origin, retained: prefix);
      final sample = await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 5),
        requiredMbps: 26.69,
      );
      expect(sample?.bytes, 3 * mib - prefix);
      await _idle(view);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final response = await _range(client, view.url, 'bytes=0-');
      var cursor = 0;
      await for (final bytes in response.timeout(const Duration(seconds: 3))) {
        final limit = cursor + bytes.length;
        if (!listEquals(
          bytes,
          Uint8List.sublistView(origin.data, cursor, limit),
        )) {
          fail('wrong bytes at $cursor');
        }
        cursor = limit;
      }
      expect(cursor, length);
      expect(origin.ranges.every((r) => r.start >= prefix), isTrue);
      expect(origin.ranges.where((r) => r.start == drop), hasLength(1));
      expect(view.readActivity.bytes, length - prefix);
    },
  );

  test(
    'cloud split reads preserve byte order, reuse opening media and resume truncated ranges',
    () async {
      const mib = 1 << 20;
      final origin = await _Origin.start(27 * mib);
      origin.disconnectAt = 375000;
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      final id = Uri.parse('naku-cloud:sample');
      final source = CloudOrigin(
        CloudMedia(
          id,
          origin.url,
          origin.data.length,
          (_) async =>
              (url: origin.url, version: 'v1', length: origin.data.length),
        ),
      );
      final view = await CinemaOriginalStreamView.open(
        id,
        origin.data.length,
        null,
        {},
        mp4: true,
        archive: source,
      );
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 8),
        requiredMbps: 12,
      );
      final full = await _range(
        client,
        view.url,
        'bytes=0-${6 * mib - 1}',
      ).then(_collect);
      expect(full.length, 6 * mib);
      for (var i = 0; i < full.length; i += 997) {
        if (full[i] != origin.data[i]) fail('wrong byte at $i');
      }
      expect(origin.ranges.any((r) => r.start == 375000), isTrue);
      final prefix = await _range(
        client,
        view.url,
        'bytes=13-399',
      ).then(_collect);
      expect(prefix, origin.data.sublist(13, 400));
      expect(origin.ranges.where((r) => r.start < 14), hasLength(1));
      final seek = await _range(
        client,
        view.url,
        'bytes=${19 * mib}-${20 * mib - 1}',
      ).then(_collect);
      expect(seek.length, mib);
      expect(seek.first, origin.data[19 * mib]);
      expect(seek.last, origin.data[20 * mib - 1]);
      final tail = await _range(client, view.url, 'bytes=-58').then(_collect);
      expect(tail, origin.data.sublist(origin.data.length - 58));
    },
  );

  test(
    'a playing high-bitrate Mini reader builds a bounded reserve and keeps it after a seek',
    () async {
      const mib = 1 << 20;
      final origin = await _Origin.start(36 * mib);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        origin.data.length,
        null,
        {},
        television: true,
      );
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 2),
        requiredMbps: 20,
      );
      await _idle(view);
      expect(
        view.readActivity.bytes,
        6 * mib,
        reason: 'a standby must remain small',
      );
      final first = await _range(
        client,
        view.url,
        'bytes=0-${mib - 1}',
      ).then(_collect);
      expect(first, Uint8List.sublistView(origin.data, 0, mib));
      await _idle(view);
      final loaded = view.readActivity.bytes;
      expect(loaded, inInclusiveRange(12 * mib, 24 * mib));
      expect(origin.ranges, hasLength(1));
      final seek = await _range(
        client,
        view.url,
        'bytes=${27 * mib}-${28 * mib - 1}',
      ).then(_collect);
      expect(seek, Uint8List.sublistView(origin.data, 27 * mib, 28 * mib));
      await _idle(view);
      expect(view.readActivity.bytes - loaded, 9 * mib);
      expect(origin.ranges, hasLength(2));
      final reuse = await _range(
        client,
        view.url,
        'bytes=${30 * mib}-${30 * mib + 511}',
      ).then(_collect);
      expect(
        reuse,
        Uint8List.sublistView(origin.data, 30 * mib, 30 * mib + 512),
      );
      expect(origin.ranges, hasLength(2));
    },
  );
  test(
    'a fast header followed by empty responses cannot win the race',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        r.response.statusCode = HttpStatus.serviceUnavailable;
        await r.response.close();
      });
      final view = await CinemaOriginalStreamView.open(
        Uri.http('127.0.0.1:${server.port}', '/unavailable'),
        7 << 20,
        null,
        {},
      );
      try {
        await expectLater(
          view.warmPlayback(
            start: 0,
            length: 3 << 20,
            requiredMbps: 16,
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
    },
  );

  for (final tv in [false, true]) {
    test(
      '3 MiB sample rechecks and accepts a recovering peer (TV: $tv)',
      () async {
        for (final recovers in [false, true]) {
          final origin = await _Origin.start(7 << 20, pauseAt: 64 << 10);
          final view = await CinemaOriginalStreamView.open(
            origin.url,
            origin.data.length,
            null,
            {},
            television: tv,
          );
          try {
            final probing = view.warmPlayback(
              start: 0,
              length: 3 << 20,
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
      },
    );

    test(
      'samples 3 MiB, reads ahead once and reuses one range (TV: $tv)',
      () async {
        const mib = 1 << 20;
        const size = 10 * mib;
        final origin = await _Origin.start(size);
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        final view = await CinemaOriginalStreamView.open(
          origin.url,
          size,
          null,
          {},
          television: tv,
        );
        addTearDown(() async {
          client.close(force: true);
          await view.close();
          await origin.close();
        });

        final sample = await view.warmPlayback(
          start: 0,
          length: 3 * mib,
          timeout: const Duration(seconds: 2),
        );
        expect(sample?.bytes, 3 * mib);
        await _idle(view);
        expect(view.readActivity.bytes, 6 * mib);
        expect(origin.ranges, [(start: 0, end: size)]);
        final prefix = await _range(
          client,
          view.url,
          'bytes=0-1023',
        ).then(_collect);
        expect(prefix, origin.data.sublist(0, 1024));
        expect(view.readActivity.bytes, 6 * mib);
        final data = await _range(client, view.url, 'bytes=0-').then(_collect);
        expect(data.length, size);
        expect(data, origin.data);
        expect(view.readActivity.bytes, size);
        expect(origin.ranges, [(start: 0, end: size)]);
        final tail = await _range(
          client,
          view.url,
          'bytes=-1024',
        ).then(_collect);
        expect(tail, origin.data.sublist(size - 1024));
        expect(origin.ranges, hasLength(1));
      },
    );
  }

  test(
    'abandoning a long response cannot block the next decoder seek',
    () async {
      const mib = 1 << 20;
      const size = 16 * mib;
      final origin = await _Origin.start(size);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        size,
        null,
        {},
      );
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 2),
      );
      await _idle(view);
      final old = await _range(client, view.url, 'bytes=0-');
      // Like mpv closing the original range to make a distant keyframe seek.
      expect(await old.first, isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final data = await _range(
        client,
        view.url,
        'bytes=14680064-',
      ).then(_collect).timeout(const Duration(seconds: 2));
      expect(data, origin.data.sublist(14 * mib));
      expect(origin.ranges, [
        (start: 0, end: size),
        (start: 14 * mib, end: size),
      ]);
    },
  );

  test(
    'a stalled forward reader releases the old range during a seek',
    () async {
      const mib = 1 << 20;
      const size = 8 * mib;
      final origin = await _Origin.start(size, pauseAt: 64 << 10);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        size,
        null,
        {},
      );
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      final sample = await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(milliseconds: 250),
      );
      expect(sample?.bytes, 64 << 10);
      expect(view.readActivity.pending, 1);
      final data = await _range(
        client,
        view.url,
        'bytes=6291456-',
      ).then(_collect).timeout(const Duration(seconds: 2));
      await _idle(view);
      expect(data, origin.data.sublist(6 * mib));
      expect(view.readActivity.bytes, (64 << 10) + 2 * mib);
      expect(origin.ranges, [
        (start: 0, end: size),
        (start: 6 * mib, end: size),
      ]);
    },
  );

  test(
    'a far seek retires the paused sample and reads only the new range',
    () async {
      const mib = 1 << 20;
      const size = 10 * mib;
      final origin = await _Origin.start(size);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        size,
        null,
        {},
      );
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 2),
      );
      await _idle(view);
      final data = await _range(
        client,
        view.url,
        'bytes=8388608-',
      ).then(_collect);
      expect(data, origin.data.sublist(8 * mib));
      expect(view.readActivity.bytes, 8 * mib);
      expect(origin.ranges, [
        (start: 0, end: size),
        (start: 8 * mib, end: size),
      ]);
    },
  );

  test(
    'closing a paused forward reader releases it before its idle timeout',
    () async {
      const mib = 1 << 20;
      const size = 9 * mib;
      final origin = await _Origin.start(size);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        size,
        null,
        {},
      );
      addTearDown(origin.close);
      await view.warmPlayback(
        start: 0,
        length: 3 * mib,
        timeout: const Duration(seconds: 2),
      );
      await _idle(view);
      await view.close().timeout(const Duration(seconds: 1));
      expect(view.readActivity.bytes, 6 * mib);
      expect(view.readActivity.pending, 0);
      expect(origin.ranges, [(start: 0, end: size)]);
    },
  );

  test(
    'a linear MKV read crosses relocated attachments without peer reads',
    () async {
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
        final bytes = await _range(
          client,
          view.url,
          'bytes=0-${end + 127}',
        ).then(_collect);
        expect(bytes.length, end + 128);
        expect(bytes.sublist(0, start), header);
        expect(bytes.sublist(start, start + 4), voidHeader);
        expect(
          bytes.indexWhere((b) => b != 0, start + 4),
          greaterThanOrEqualTo(end),
        );
        expect(bytes.sublist(end), firstCluster);
        expect(origin.ranges, isEmpty);
        expect(view.servedLength, origin.data.length + end - start);
        final reply = await _range(client, view.url, 'bytes=-8');
        expect(reply.headers.value('content-range'), endsWith('/${view.servedLength}'));
        final tail = await _collect(reply);
        expect(tail, origin.data.sublist(end - 8, end));
        expect(origin.ranges, [(start: end - 8, end: end)]);
      } finally {
        client.close(force: true);
        await view.close();
        await origin.close();
      }
    },
  );

  test('index serves an overlapping seek before the tail arrives', () async {
    const start = 1 << 20;
    const end = start + (128 << 10);
    const cut = start + (32 << 10);
    final origin = await _Origin.start(2 << 20, pauseAt: cut);
    final view = await CinemaOriginalStreamView.open(
      origin.url,
      origin.data.length,
      null,
      {},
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
      final seek = await _range(
        client,
        view.url,
        'bytes=$start-${start + 7}',
      ).then(_collect).timeout(const Duration(seconds: 1));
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
      origin.url,
      origin.data.length,
      null,
      {},
      indexSpans: [(start: start, end: end)],
      deferIndexes: true,
    );
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final bytes = await _range(
        client,
        view.url,
        'bytes=$start-${end - 1}',
      ).then(_collect).timeout(const Duration(seconds: 3));
      expect(bytes, Uint8List.sublistView(origin.data, start, end));
      final prefix = await _range(
        client,
        view.url,
        'bytes=$start-${cut - 1}',
      ).then(_collect);
      expect(prefix, Uint8List.sublistView(origin.data, start, cut));
      expect(origin.ranges, [(start: start, end: end), (start: cut, end: end)]);
    } finally {
      client.close(force: true);
      await view.close();
      await origin.close();
    }
  });

  test(
    'only a blocked TV decoder index read signals delayed MKV startup',
    () async {
      const start = 1 << 20;
      final origin = await _Origin.start(2 << 20, pauseAt: start + 4);
      final view = await CinemaOriginalStreamView.open(
        origin.url,
        origin.data.length,
        null,
        {},
        television: true,
        indexSpans: [(start: start, end: start + 512)],
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      try {
        await origin.firstPacket.future;
        expect(view.slowDecoderIndex, isFalse);
        final playback = _range(
          client,
          view.url,
          'bytes=$start-${start + 511}',
        ).then(_collect);
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        expect(view.slowDecoderIndex, isTrue);
        origin.resume.complete();
        expect(
          await playback,
          Uint8List.sublistView(origin.data, start, start + 512),
        );
        expect(view.slowDecoderIndex, isFalse);
        expect(origin.ranges, hasLength(1));
      } finally {
        client.close(force: true);
        await view.close();
        await origin.close();
      }
    },
  );

  test(
    'TV probes beyond the first local burst, shares unfinished bytes and keeps sequential reads alive',
    () async {
      const size = 5 << 20, initial = 384 << 10, burst = 1 << 20;
      final origin = await _Origin.start(size, pauseAt: burst);
      final view = await CinemaOriginalStreamView.open(origin.url, size, null, {
        0: Uint8List.sublistView(origin.data, 0, initial),
      }, television: true);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close();
      });
      final sample = await view.warmPlayback(
        start: 0,
        length: 6 << 20,
        timeout: const Duration(milliseconds: 200),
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
        origin.url,
        size,
        null,
        {},
        television: true,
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
