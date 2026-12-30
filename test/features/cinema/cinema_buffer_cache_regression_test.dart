import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_cache.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/request/core/network_config.dart';

// Hold only cancellation delivery after real Dio/HTTP cancellation. This
// makes a foreground request deterministically encounter the old pending slot.
class _DelayedCancellationTransport extends CinemaMediaTransport {
  _DelayedCancellationTransport() : super(dio: Dio());
  final cancelled = Completer<void>();
  final release = Completer<void>();
  @override
  Future<Uint8List> bytes(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    int limit = 2 * 1024 * 1024,
    bool partial = false,
    String? range,
    bool metadata = false,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    try {
      return await super.bytes(
        uri,
        headers,
        cancel: cancel,
        limit: limit,
        partial: partial,
        range: range,
        metadata: metadata,
        timeout: timeout,
      );
    } catch (_) {
      if (cancel?.isCancelled == true) {
        if (!cancelled.isCompleted) cancelled.complete();
        await release.future;
      }
      rethrow;
    }
  }
}

class _ObservedTransport extends CinemaMediaTransport {
  _ObservedTransport() : super(dio: Dio());
  CancelToken? prefetchCancel;
  @override
  Future<Uint8List> bytes(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    int limit = 2 * 1024 * 1024,
    bool partial = false,
    String? range,
    bool metadata = false,
    Duration timeout = const Duration(seconds: 20),
  }) {
    prefetchCancel ??= cancel;
    return super.bytes(
      uri,
      headers,
      cancel: cancel,
      limit: limit,
      partial: partial,
      range: range,
      metadata: metadata,
      timeout: timeout,
    );
  }
}

// Test the ownership transition, not whether a busy runner can serve the
// second request within 250 ms. Only the first reader has a short deadline.
class _StaggeredReadersCache extends CinemaMediaCache {
  _StaggeredReadersCache({required super.directory, required super.transport});
  final firstJoined = Completer<void>();
  final secondJoined = Completer<void>();

  @override
  Duration get prefetchAdoptionTimeout {
    if (!firstJoined.isCompleted) {
      firstJoined.complete();
      return const Duration(milliseconds: 500);
    }
    if (!secondJoined.isCompleted) secondJoined.complete();
    return const Duration(seconds: 3);
  }
}

class _ReopenedSegmentTransport extends CinemaMediaTransport {
  _ReopenedSegmentTransport(this.data) : super(dio: Dio());
  final Uint8List data;
  final readingFirst = Completer<void>();
  final finishFirst = Completer<void>();
  int requests = 0;

  @override
  Future<Response<ResponseBody>> playbackStream(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    String? range,
    bool metadata = false,
  }) async {
    final first = ++requests == 1;
    Stream<Uint8List> body() async* {
      if (first) {
        readingFirst.complete();
        yield Uint8List.sublistView(data, 0, 4096);
        await finishFirst.future;
        yield Uint8List.sublistView(data, 4096);
      } else {
        yield data;
      }
    }

    return Response(
      requestOptions: RequestOptions(path: uri.toString()),
      statusCode: 206,
      headers: Headers.fromMap({
        'content-length': ['${data.length}'],
        'content-range': ['bytes 0-${data.length - 1}/${data.length}'],
      }),
      data: ResponseBody(body(), 206),
    );
  }
}

void main() {
  late HttpServer origin;
  late Directory directory;
  late CinemaMediaCache cache;
  final data = Uint8List.fromList(List.generate(65536, (i) => i % 256));
  final hits = <String, int>{};
  bool online = true;
  Completer<void>? gate;
  Completer<void>? started;
  Completer<void>? relayStarted;
  setUp(() async {
    online = true;
    gate = null;
    started = null;
    relayStarted = null;
    hits.clear();
    directory = await Directory.systemTemp.createTemp('naku-buffer-cache-');
    origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin.listen((request) async {
      try {
        hits.update(request.uri.path, (n) => n + 1, ifAbsent: () => 1);
        if (!online) {
          request.response.statusCode = 503;
          return;
        }
        if (request.uri.path.endsWith('.m3u8')) {
          request.response.write(
            '#EXTM3U\n#EXTINF:10,\nseg.ts\n${request.uri.path.contains('live') ? '' : '#EXT-X-ENDLIST\n'}',
          );
          return;
        }
        if (started != null && !started!.isCompleted) started!.complete();
        if ((hits[request.uri.path] ?? 0) > 1 &&
            relayStarted != null &&
            !relayStarted!.isCompleted) {
          relayStarted!.complete();
        }
        await gate?.future;
        final range = RegExp(
          r'^bytes=(\d+)-(\d*)$',
        ).firstMatch(request.headers.value('range') ?? '');
        final start = range == null ? 0 : int.parse(range[1]!);
        final end = range == null || range[2]!.isEmpty
            ? data.length - 1
            : int.parse(range[2]!);
        if (range != null) {
          request.response.statusCode = 206;
          request.response.headers.set(
            'Content-Range',
            'bytes $start-$end/${data.length}',
          );
        }
        request.response.contentLength = end - start + 1;
        request.response.add(data.sublist(start, end + 1));
      } catch (_) {
        /* Cancelled warmup may close its HTTP request. */
      } finally {
        try {
          await request.response.close();
        } catch (_) {}
      }
    });
    cache = CinemaMediaCache(
      directory: directory,
      transport: CinemaMediaTransport(dio: Dio()),
    );
  });
  tearDown(() async {
    await cache.shutdown();
    cache.dispose();
    cache.transport.dio.close(force: true);
    await origin.close(force: true);
    await directory.delete(recursive: true);
  });
  String url(String p) => 'http://127.0.0.1:${origin.port}/$p';
  Future<Uint8List> read(String url, {String? range}) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      if (range != null) req.headers.set('Range', range);
      final response = await req.close();
      expect(response.statusCode, inInclusiveRange(200, 206));
      final out = BytesBuilder();
      await for (final part in response) {
        out.add(part);
      }
      return out.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  test(
    'a decoder reopening the same HLS segment can finish before the first reader',
    () async {
      await cache.shutdown();
      cache.dispose();
      cache.transport.dio.close(force: true);
      final transport = _ReopenedSegmentTransport(data);
      cache = CinemaMediaCache(directory: directory, transport: transport);
      final opened = (await cache.open(
        url('vod.m3u8'),
        const {},
        backgroundPrefetchAllowed: false,
      ))!;
      final segment = opened.session
          .register(Uri.parse(url('reopened.ts')))
          .toString();
      final first = read(segment, range: 'bytes=0-');
      try {
        await transport.readingFirst.future.timeout(const Duration(seconds: 2));
        expect(
          await read(
            segment,
            range: 'bytes=0-',
          ).timeout(const Duration(seconds: 2)),
          data,
        );
        expect(transport.requests, 2);
      } finally {
        transport.finishFirst.complete();
        expect(await first, data);
      }
      expect(await read(segment, range: 'bytes=16-31'), data.sublist(16, 32));
      expect(transport.requests, 2);
      await opened.session.close();
    },
  );

  test(
    'timeline preview shares cached segment bytes and respects buffering',
    () async {
      final opened = (await cache.open(
        url('vod.m3u8'),
        const {},
        backgroundPrefetchAllowed: false,
      ))!;
      await read(opened.url);
      final at = const Duration(milliseconds: 3400);
      expect(
        await opened.session.previewSegment(at, allowFetch: false),
        isNull,
      );
      expect(hits['/seg.ts'], isNull);
      opened.session.update(Duration.zero, buffering: true);
      expect(await opened.session.previewSegment(at, allowFetch: true), isNull);
      expect(hits['/seg.ts'], isNull);

      opened.session.update(Duration.zero, buffering: false);
      opened.session.backgroundPrefetchAllowed = true;
      final segment = await opened.session.previewSegment(at, allowFetch: true);
      expect(segment?.offset, at);
      expect(segment?.url.scheme, 'file');
      expect(await File.fromUri(segment!.url).readAsBytes(), data);
      expect(hits['/seg.ts'], 1);

      final cached = await opened.session.previewSegment(
        const Duration(seconds: 7),
        allowFetch: false,
      );
      expect(cached?.url, segment.url);
      expect(cached?.offset, const Duration(seconds: 7));
      expect(hits['/seg.ts'], 1);
      await opened.session.close();
    },
  );

  test('simultaneous timeline previews share the first segment transfer', () async {
    final opened = (await cache.open(
      url('vod.m3u8'),
      const {},
      backgroundPrefetchAllowed: false,
    ))!;
    await read(opened.url);
    gate = Completer<void>();
    started = Completer<void>();
    opened.session.backgroundPrefetchAllowed = true;
    final previews = Future.wait([
      for (final second in [1, 3, 8])
        opened.session.previewSegment(Duration(seconds: second), allowFetch: true),
    ]);
    try {
      await started!.future.timeout(const Duration(seconds: 2));
    } finally {
      gate!.complete();
    }
    final values = await previews;
    expect(values.map((v) => v?.offset.inSeconds), [1, 3, 8]);
    expect(values.map((v) => v?.url).toSet(), hasLength(1));
    expect(hits['/seg.ts'], 1);
    await opened.session.close();
  });

  test(
    'TV initial prefetch suspension leaves manifest and requested segments available',
    () async {
      final opened = (await cache.open(
        url('vod.m3u8'),
        {},
        backgroundPrefetchAllowed: false,
      ))!;
      final playlist = String.fromCharCodes(await read(opened.url));
      final media = playlist
          .split('\n')
          .firstWhere((line) => line.startsWith('http'));
      opened.session.update(Duration.zero, buffering: false);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(hits['/vod.m3u8'], 1);
      expect(
        hits['/seg.ts'],
        isNull,
        reason:
            'No speculative segment request before the current video has reserve.',
      );
      expect(
        opened.session.buffering,
        false,
        reason: 'A bandwidth policy is not a network stall.',
      );
      expect(
        await read(media),
        data,
        reason: 'Foreground playback bypasses optional-prefetch gating.',
      );
      expect(hits['/seg.ts'], 1);
      await opened.session.close();
    },
  );

  test('withdrawing spare bandwidth aborts an active optional HTTP read', () async {
    gate = Completer<void>();
    started = Completer<void>();
    final opened = (await cache.open(
      url('vod.m3u8'),
      {},
      backgroundPrefetchAllowed: false,
    ))!;
    final playlist = String.fromCharCodes(await read(opened.url));
    final media = playlist
        .split('\n')
        .firstWhere((line) => line.startsWith('http'));
    opened.session.backgroundPrefetchAllowed = true;
    await started!.future.timeout(const Duration(seconds: 2));
    expect(opened.session.prefetching, true);
    opened.session.backgroundPrefetchAllowed = false;
    for (
      var attempt = 0;
      attempt < 100 && opened.session.prefetching;
      attempt++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      opened.session.prefetching,
      false,
      reason:
          'The real HTTP read must end through cancellation even though its server response is still blocked.',
    );
    expect(hits['/seg.ts'], 1);
    gate!.complete();
    expect(await read(media), data);
    expect(
      hits['/seg.ts'],
      2,
      reason:
          'The cancelled speculative response was not passed off as cached playback data.',
    );
    await opened.session.close();
  });

  test(
    'cancel-first pending cleanup cannot poison a subsequent foreground HTTP read',
    () async {
      await cache.shutdown();
      cache.dispose();
      cache.transport.dio.close(force: true);
      final transport = _DelayedCancellationTransport();
      cache = CinemaMediaCache(directory: directory, transport: transport);
      gate = Completer<void>();
      started = Completer<void>();
      try {
        final opened = (await cache.open(
          url('vod.m3u8'),
          {},
          backgroundPrefetchAllowed: false,
        ))!;
        final playlist = String.fromCharCodes(await read(opened.url));
        final media = playlist
            .split('\n')
            .firstWhere((line) => line.startsWith('http'));
        opened.session.backgroundPrefetchAllowed = true;
        await started!.future.timeout(const Duration(seconds: 2));
        opened.session.backgroundPrefetchAllowed = false;
        await transport.cancelled.future.timeout(const Duration(seconds: 2));
        expect(
          opened.session.prefetching,
          true,
          reason:
              'The realHTTPrequestis cancelled, but its pending entry is deliberately not cleaned up yet.',
        );
        final foreground = read(media);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          hits['/seg.ts'],
          1,
          reason: 'Foreground has encountered and awaits the old pending slot.',
        );
        gate!.complete();
        transport.release.complete();
        expect(await foreground.timeout(const Duration(seconds: 2)), data);
        expect(
          hits['/seg.ts'],
          2,
          reason:
              'Cancelled pending data must retry through fresh foreground HTTP, without502.',
        );
        await opened.session.close();
      } finally {
        if (!transport.release.isCompleted) transport.release.complete();
        if (!gate!.isCompleted) gate!.complete();
      }
    },
  );

  test(
    'prefetch suspension preserves a segment already promoted to foreground playback',
    () async {
      gate = Completer<void>();
      started = Completer<void>();
      final opened = (await cache.open(
        url('vod.m3u8'),
        {},
        backgroundPrefetchAllowed: false,
      ))!;
      final playlist = String.fromCharCodes(await read(opened.url));
      final media = playlist
          .split('\n')
          .firstWhere((line) => line.startsWith('http'));
      opened.session.backgroundPrefetchAllowed = true;
      await started!.future.timeout(const Duration(seconds: 2));
      final foreground = read(media);
      final wait = Stopwatch()..start();
      while (!opened.session.prefetchHasForegroundWaiter &&
          wait.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(opened.session.prefetchHasForegroundWaiter, isTrue);
      opened.session.backgroundPrefetchAllowed = false;
      expect(
        opened.session.prefetching,
        true,
        reason: 'Promoted current-media bytes remain protected.',
      );
      gate!.complete();
      expect(await foreground, data);
      expect(hits['/seg.ts'], 1);
      await opened.session.close();
    },
  );

  test(
    'one timed-out adopter cannot release another foreground waiter',
    () async {
      await cache.shutdown();
      cache.dispose();
      cache.transport.dio.close(force: true);
      final transport = _ObservedTransport();
      final readers = _StaggeredReadersCache(
        directory: directory,
        transport: transport,
      );
      cache = readers;
      gate = Completer<void>();
      started = Completer<void>();
      relayStarted = Completer<void>();
      try {
        final opened = (await cache.open(
          url('vod.m3u8'),
          {},
          backgroundPrefetchAllowed: false,
        ))!;
        final playlist = String.fromCharCodes(await read(opened.url));
        final media = playlist
            .split('\n')
            .firstWhere((l) => l.startsWith('http'));
        opened.session.backgroundPrefetchAllowed = true;
        await started!.future.timeout(const Duration(seconds: 2));
        final first = read(media);
        await readers.firstJoined.future.timeout(const Duration(seconds: 2));
        final second = read(media);
        await readers.secondJoined.future.timeout(const Duration(seconds: 2));
        expect(relayStarted!.isCompleted, isFalse,
            reason: 'Both readers must adopt the same request before timeout');
        // The first adopter times out and starts a direct relay while the second
        // still owns the original prefetch. The origin holds both responses.
        await relayStarted!.future.timeout(const Duration(seconds: 2));
        opened.session.backgroundPrefetchAllowed = false;
        await cache.clear();
        expect(
          transport.prefetchCancel?.isCancelled,
          false,
          reason: 'The second foreground waiter still owns this request',
        );
        gate!.complete();
        expect(await first.timeout(const Duration(seconds: 2)), data);
        expect(await second.timeout(const Duration(seconds: 2)), data);
        expect(
          hits['/seg.ts'],
          2,
          reason: 'Only the original prefetch and first timed-out relay run',
        );
        await opened.session.close();
      } finally {
        if (!gate!.isCompleted) gate!.complete();
      }
    },
  );

  test(
    'foreground adopts an already downloading exact segment instead of cancelling and restarting it',
    () async {
      final opened = (await cache.open(url('vod.m3u8'), {}))!;
      final playlist = String.fromCharCodes(await read(opened.url));
      final media = playlist
          .split('\n')
          .firstWhere((l) => l.startsWith('http'));
      gate = Completer<void>();
      started = Completer<void>();
      final warming = cache.warmNext(url('vod.m3u8'), {});
      await started!.future.timeout(const Duration(seconds: 2));
      final foreground = read(media);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      gate!.complete();
      expect(await foreground, data);
      await warming;
      expect(hits['/seg.ts'], 1);
      await opened.session.close();
    },
  );
  test(
    'first open-ended full response is cached and later closed ranges need no network',
    () async {
      final opened = (await cache.open(url('live.m3u8'), {}))!;
      final playlist = String.fromCharCodes(await read(opened.url));
      final media = playlist
          .split('\n')
          .firstWhere((l) => l.startsWith('http'));
      expect(await read(media, range: 'bytes=0-'), data);
      online = false;
      expect(await read(media, range: 'bytes=128-255'), data.sublist(128, 256));
      expect(hits['/seg.ts'], 1);
      await opened.session.close();
    },
  );

  test(
    'automatic HLS routing stays active when disk caching is disabled',
    () async {
      await cache.shutdown();
      cache.dispose();
      cache.transport.dio.close(force: true);
      final router = CinemaMediaRouter(
        enabled: () => true,
        configuration: () => const NetworkConfig(followSystemProxy: false),
      );
      addTearDown(router.close);
      cache = CinemaMediaCache(
        directory: directory,
        preferences: const CinemaCachePreferences(enabled: false),
        transport: CinemaMediaTransport(router: router),
      );
      final opened = (await cache.open(url('live.m3u8'), {}))!;
      final manifest = String.fromCharCodes(await read(opened.url));
      final media = manifest
          .split('\n')
          .firstWhere((line) => line.startsWith('http'));
      expect(await read(media), data);
      expect(await read(media), data);
      expect(
        hits['/seg.ts'],
        2,
        reason: 'disabled disk cache must not silently persist video',
      );
      expect(cache.bytesUsed, 0);
      expect(opened.session.networkRoute, '直连');
      expect(
        await directory
            .list()
            .where((entry) => entry.path.endsWith('.bin'))
            .isEmpty,
        true,
      );
      await opened.session.close();
    },
  );
}
