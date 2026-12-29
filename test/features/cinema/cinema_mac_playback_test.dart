import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_read_hints.dart';
import 'package:kazumi/features/cinema/cinema_cloud_prefetch.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_mac_playback.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';
import 'package:kazumi/features/cinema/cinema_rolling_reserve.dart';

const mib = 1 << 20;

void main() {
  test(
    'display clock, HomePod and HDR decisions are independent of source labels',
    () {
      bool smooth(
        int hz,
        double fps, {
        bool external = false,
        bool hot = false,
        double rate = 1,
      }) => MacPlaybackBudget.motion(
        requested: true,
        light: hot,
        externalAudio: external,
        refreshHz: hz,
        sourceFps: fps,
        rate: rate,
      );
      expect(smooth(60, 59.94), isFalse);
      expect(smooth(120, 60), isTrue);
      expect(smooth(60, 30, rate: 2), isFalse);
      expect(smooth(60, 24), isTrue);
      expect(smooth(60, 24, external: true), isFalse);
      expect(smooth(60, 24, hot: true), isFalse);
      expect(MacPlaybackBudget.outputFor('bt.1886'), isEmpty);
      expect(MacPlaybackBudget.outputFor(''), isEmpty);
      expect(MacPlaybackBudget.outputFor('pq')['target-prim'], 'bt.709');
      expect(MacPlaybackBudget.outputFor('hlg')['tone-mapping'], 'bt.2390');
    },
  );

  test(
    'route scheduling uses recent rendered full HD on the current path only',
    () {
      final recent = MacRouteExperience();
      final now = DateTime.now();
      void add(String id, int ms, {bool stall = false, int width = 1920}) =>
          recent.record(
            7,
            id,
            now,
            width: width,
            height: 1080,
            firstFrameMs: ms,
            stalled: stall,
          );
      add('a', 100, width: 1440);
      add('b', 2100, stall: true);
      add('c', 700);
      add('d', 700);
      final ids = ['b', 'a', 'd', 'c'];
      expect(recent.schedule(ids, 7, (x) => x), ['d', 'c', 'a', 'b']);
      expect(recent.schedule(ids, null, (x) => x), ids);
      expect(recent.schedule(ids, 8, (x) => x), ids);
      expect(recent.priority(7, 'a', now), recent.priority(7, 'unknown', now));
      expect(
        recent.priority(7, 'b', now.add(const Duration(minutes: 6))),
        recent.priority(7, 'a', now),
      );
      expect(
        recent.priority(7, 'c', now.add(const Duration(minutes: 46))),
        recent.priority(7, 'a', now),
      );
      expect(
        recent.priority(7, 'c', now.subtract(const Duration(minutes: 1))),
        recent.priority(7, 'a', now),
      );
    },
  );

  test(
    'movie indexes never cross an identity, gap, logout or memory purge',
    () {
      final hints = CloudReadHints();
      addTearDown(hints.clear);
      final head = Uint8List(12);
      ByteData.sublistView(head)
        ..setUint32(0, 20)
        ..setUint32(4, 0x6d6f6f76);
      CloudMovieIndex lookup([String key = 'validated']) =>
          hints.movieIndex(key, 2000, 20, head)!;
      expect(hints.movieIndex(null, 2000, 20, head), isNull);
      expect(hints.movieIndex('A', 2000, 19, head), isNull);
      final huge = Uint8List.fromList(head);
      ByteData.sublistView(huge).setUint32(0, 33 * mib);
      expect(hints.movieIndex('A', 2000, 33 * mib, huge), isNull);
      final wrong = Uint8List.fromList(head)..[5] = 0;
      expect(hints.movieIndex('A', 2000, 20, wrong), isNull);
      final index = lookup();
      expect(hints.bytes, 0);
      index.append(2016, [8, 7, 6, 5]);
      expect(hints.bytes, 0);
      index.append(2012, [1, 2, 3, 4]);
      expect(index.complete, isNull);
      expect(lookup().complete, isNull);
      index.append(2016, [5, 6, 7, 8]);
      index.detach();
      expect(lookup().complete!.last, 8);
      expect(() => lookup().complete![0] = 1, throwsUnsupportedError);
      expect(lookup('other').complete, isNull);
      expect(
        hints
            .movieIndex(
              'validated',
              2000,
              20,
              Uint8List.fromList(head)..[10] = 4,
            )!
            .complete,
        isNull,
      );
      final second = lookup('another');
      hints.clear();
      second.append(2012, Uint8List(8));
      expect(second.complete, isNull);
      expect(hints.bytes, 0);
      final interrupted = lookup();
      interrupted.append(2012, [1]);
      interrupted.detach();
      interrupted.append(2013, Uint8List(7));
      expect(hints.bytes, 0);
    },
  );

  test('disk target observes media, global and power budgets', () {
    int target({
      int used = 0,
      bool metered = false,
      bool hot = false,
      bool battery = false,
      bool economy = true,
      bool paused = false,
      bool private = false,
      bool weak = false,
      double? supply,
      double rate = 1,
    }) => MacPlaybackBudget.reserve(
      quota: 2048 * mib,
      occupied: used,
      enabled: !private,
      mbps: 20,
      metered: metered,
      constrained: hot,
      battery: battery,
      paused: paused,
      hidden: false,
      economy: economy,
      preferredSeconds: 300,
      atRisk: weak,
      supplyRatio: supply,
      rate: rate,
    );
    expect(target(), inInclusiveRange(710 * mib, 716 * mib));
    expect(target(supply: 1.1), greaterThan(target()));
    expect(target(supply: 1.1), lessThan(target(weak: true)));
    expect(target(supply: 1.5), target());
    expect(target(supply: 1.1, paused: true), target());
    expect(target(supply: 1.1, used: 2016 * mib), 30 * mib);
    expect(target(used: 2016 * mib), 30 * mib);
    expect(target(used: 2049 * mib), 0);
    expect(target(metered: true), 0);
    expect(target(hot: true), 0);
    expect(target(private: true), 0);
    expect(target(paused: true, battery: true), 0);
    expect(
      target(paused: true, battery: true, economy: false),
      lessThan(144 * mib),
    );
    expect(target(paused: true, economy: false), greaterThan(target()));
    expect(target(weak: true), greaterThan(target()));
    expect(target(weak: true, rate: 3), 1536 * mib);
  });
  test('warm standbys only protect an active, automatic at-risk original', () {
    bool warm({
      bool pinned = false,
      bool metered = false,
      bool constrained = false,
      bool buffering = false,
      bool playing = true,
      bool risk = true,
      int ahead = 1,
    }) => MacPlaybackBudget.mayPrepare(
      pinned: pinned,
      metered: metered,
      constrained: constrained,
      buffering: buffering,
      playing: playing,
      atRisk: risk,
      localSeconds: ahead,
    );
    expect(warm(), isTrue);
    expect([
      warm(pinned: true),
      warm(metered: true),
      warm(constrained: true),
      warm(buffering: true),
      warm(playing: false),
      warm(risk: false),
      warm(ahead: 4),
    ], everyElement(isFalse));
  });
  test('memory pressure favors decoder, quality restores conservatively', () {
    final normal = MacPlaybackBudget.visuals(
      limited: false,
      original: false,
      playerBytes: 32 * mib,
    );
    final big = MacPlaybackBudget.visuals(
      limited: false,
      original: true,
      playerBytes: 32 * mib,
    );
    final limited = MacPlaybackBudget.visuals(
      limited: true,
      original: true,
      playerBytes: 32 * mib,
    );
    expect(big.images, lessThan(normal.images));
    expect(limited.frames, lessThan(big.frames));
    final controller = MacVideoLoad();
    bool sample(
      int t, {
      bool hot = false,
      bool stable = true,
      bool cpu = false,
      bool lost = false,
    }) => controller.update(
      now: Duration(seconds: t),
      hot: hot,
      stable: stable,
      softwareUhd: cpu,
      overloaded: lost,
    );
    expect(sample(0, hot: true), isTrue);
    expect(sample(1), isFalse);
    expect(sample(12, stable: false), isFalse);
    expect(sample(13), isFalse);
    expect(sample(24), isFalse);
    expect(sample(25), isTrue);
    expect(controller.light, isFalse);
    expect(sample(26, lost: true), isTrue);
    expect(sample(27, cpu: true), isFalse);
    expect(controller.light, isTrue);
  });
  test(
    'metadata reuse requires exact identity and bounds, cleared sessions stay clear',
    () async {
      final cache = CloudReadHints();
      final now = DateTime.utc(2026);
      int calls = 0;
      Future<Uint8List> read(int a, int b) async {
        calls++;
        return Uint8List(b - a)..[0] = 9;
      }

      final d = await cache.readIndex('A', 10, 22, read, now);
      d[0] = 5;
      expect((await cache.readIndex('A', 10, 22, read, now)).first, 9);
      expect(calls, 1);
      await cache.readIndex('A', 11, 22, read, now);
      await cache.readIndex('B', 10, 22, read, now);
      await cache.readIndex('A', 10, 22, read, now.add(Duration(minutes: 11)));
      for (int i = 0; i < 2; i++) {
        await cache.readIndex(null, 10, 22, read, now);
      }
      expect(calls, 6);
      for (int i = 0; i < 6; i++) {
        await cache.readIndex('B$i', 2, 2 + 2 * mib, read, now);
      }
      expect(cache.bytes, lessThanOrEqualTo(8 * mib));
      cache.rememberDirectory('season1', 'sub', 2, now);
      expect(cache.lookupDirectory('season2', now), isNull);
      expect(cache.lookupDirectory('season1', now)?.page, 2);
      expect(
        cache.lookupDirectory('season1', now.add(Duration(minutes: 16))),
        isNull,
      );
      final pending = cache.readIndex('P', 2, 37, read, now);
      cache.clear();
      await pending;
      expect(cache.bytes, 0);
      expect(cache.lookupDirectory('season1', now), isNull);
    },
  );
  test(
    'rolling slots rotate without aliasing and respect the disk floor',
    () async {
      final low = CinemaRollingReserve(() async => 2 << 30, 16, 32);
      expect(await low.store(Object(), Uint8List(16)), isNull);
      await low.close();
      final disk = CinemaRollingReserve(() async => 4 << 30, 16, 32);
      addTearDown(disk.close);
      final a = Object(), b = Object(), c = Object();
      final first = await disk.store(a, Uint8List(16));
      final second = await disk.store(b, Uint8List(16)..[0] = 31);
      expect(disk.full, isTrue);
      disk.release(first!, a);
      final next = await disk.store(c, Uint8List(16)..[0] = 99);
      expect(next, first);
      await expectLater(disk.load(first, a), throwsA(isA<HttpException>()));
      expect((await disk.load(next!, c)).first, 99);
      disk.resize(0);
      expect(disk.enabled, isFalse);
      expect((await disk.load(second!, b)).first, 31);
      await disk.close();
      expect(CinemaRollingReserve.allocatedBytes, 0);
    },
  );
  test(
    'fast cloud transfer grows only after confirming the leading bytes',
    () async {
      final lengths = <int>[];
      const total = 20 * mib;
      final reader = CinemaCloudPrefetch(
        fetch: (a, b) async* {
          lengths.add(b - a);
          yield Uint8List(b - a);
        },
        horizon: () => total,
        cancelled: () => false,
        playing: () => true,
        mediaRead: true,
        targetBytesPerSecond: mib,
        adaptiveLead: true,
      );
      expect(
        await reader.read(0, total).fold<int>(0, (n, b) => n + b.length),
        total,
      );
      expect(lengths.first, 32 << 10);
      expect(lengths.take(32).reduce(max), lessThanOrEqualTo(64 << 10));
      expect(lengths.reduce(max), 256 << 10);
      expect(lengths.length, lessThan(total ~/ (64 << 10)));
    },
  );
  test(
    'paused range spills, preview cannot steal the active stream or refetch it',
    () async {
      const length = 280 * mib;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      final uri = Uri.http('127.0.0.1:${server.port}', '/data');
      final id = Uri.parse('naku-cloud:pause');
      final block = Uint8List.fromList(
        List.generate(mib + 251, (i) => i % 251),
      );
      var hit60 = 0, hit160 = 0, hitPreview = 0;
      server.listen((q) async {
        final m = RegExp(
          r'bytes=(\d+)-(\d+)',
        ).firstMatch(q.headers.value('range')!)!;
        int s = int.parse(m[1]!), stop = int.parse(m[2]!) + 1;
        final resp = q.response
          ..statusCode = 206
          ..contentLength = stop - s;
        resp.headers.set('Content-Range', 'bytes $s-${stop - 1}/$length');
        if (s <= 118 * mib && stop > 118 * mib) hitPreview++;
        if (s <= 60 * mib && stop > 60 * mib) hit60++;
        if (s <= 160 * mib && stop > 160 * mib) hit160++;
        try {
          while (s < stop) {
            final n = min(stop - s, 4096);
            resp.add(Uint8List.sublistView(block, s % 251, s % 251 + n));
            s += n;
          }
          await resp.close();
        } on IOException {
          /* The player cancelled a range. */
        }
      });
      final view = await CinemaOriginalStreamView.open(
        id,
        length,
        null,
        {0: Uint8List.sublistView(block, 0, mib)},
        archive: CloudOrigin(
          CloudMedia(
            id,
            uri,
            length,
            (_) async => (url: uri, version: 'fixed', length: length),
            segmented: true,
            verifiedSize: '3840x2160',
          ),
        ),
      );
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await server.close(force: true);
      });

      final sample = await view.warmPlayback(
        start: mib,
        length: 3 * mib,
        timeout: const Duration(seconds: 5),
        requiredMbps: 20.495,
        earlyHandoff: false,
        adaptiveRead: true,
      );
      expect(sample, isNotNull);
      view.setReserve(() async => 10 << 30, 72 * mib);
      Future<void> fetch(int s, int stop, {bool preview = false}) async {
        final req = await client.getUrl(preview ? view.previewUrl! : view.url);
        req.headers.set('Range', 'bytes=$s-${stop - 1}');
        final rsp = await req.close();
        expect(rsp.statusCode, 206);
        int p = s;
        await for (final data in rsp) {
          for (int j = 0; j < data.length; j++) {
            if (data[j] != (j + p) % 251) throw StateError('corrupt ${p + j}');
          }
          p += data.length;
        }
        expect(p, stop);
      }

      await fetch(0, 8 * mib);
      final clock = Stopwatch()..start();
      while (view.aheadBytes < 62 * mib && clock.elapsed.inSeconds < 8) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(view.diskBytes, inInclusiveRange(3 * mib, 72 * mib));
      expect(view.previewUrl, isNotNull);
      final hits = hit60;
      expect(hits, 1);
      await fetch(60 * mib, 61 * mib, preview: true);
      expect(hit60, hits);
      await fetch(60 * mib, 61 * mib);
      expect(hit60, hits);
      // Advance far enough to rotate the saturated disk window, then replay
      // the previous window without a second download or a stale read.
      await fetch(60 * mib, 67 * mib);
      await fetch(60 * mib, 61 * mib);
      expect(hit60, hits);
      // Leave the entire rolling horizon twice and return. Decoder and
      // thumbnail reads should find verified bytes, across reader generations.
      await fetch(160 * mib, 164 * mib);
      expect(hit160, 1);
      await fetch(60 * mib, 61 * mib);
      expect(hit60, hits, reason: 'old disk slot was downloaded again');
      await fetch(222 * mib, 226 * mib);
      await fetch(160 * mib, 161 * mib);
      expect(hit160, 1, reason: 'seek anchor was downloaded again');
      await fetch(160 * mib, 161 * mib, preview: true);
      final before = view.aheadBytes;
      final baseline = hitPreview;
      view.armPreview(() => true);
      await fetch(118 * mib, 118 * mib + 65536, preview: true);
      expect(hitPreview, baseline + 1);
      await fetch(118 * mib, 118 * mib + 65536, preview: true);
      expect(hitPreview, baseline + 1);
      expect(view.aheadBytes, greaterThanOrEqualTo(before));
      expect(hit160, 1);
      expect(view.diskAllocation, lessThanOrEqualTo(72 * mib));
      await view.close();
      expect(CinemaRollingReserve.allocatedBytes, 0);
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );
}
