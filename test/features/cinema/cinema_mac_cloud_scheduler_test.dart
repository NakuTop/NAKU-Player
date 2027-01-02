import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_prefetch.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';
import 'package:kazumi/features/cinema/cinema_rolling_reserve.dart';

const mib = 1 << 20;
const _length = 96 * mib;

class _Ranges {
  final _requests = <(int, int)>[];
  final _data = Uint8List.fromList(List.generate(mib + 251, (i) => i % 251));
  final _client = HttpClient()..findProxy = (_) => 'DIRECT';
  late final HttpServer _server;
  late final CinemaOriginalStreamView view;
  int? stall;
  int grants = 0;
  int? truncate;
  bool? fresh;
  final ports = <int>{};
  final reached = Completer<void>(), release = Completer<void>();

  int count(int offset) =>
      _requests.where((r) => r.$1 <= offset && offset < r.$2).length;

  Future<void> open() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = Uri.http('127.0.0.1:${_server.port}', '/film');
    final id = Uri.parse('naku-cloud:scheduler');
    _server.listen((req) async {
      final parts = req.headers.value('Range')!.substring(6).split('-');
      final from = int.parse(parts.first), to = int.parse(parts.last) + 1;
      _requests.add((from, to));
      ports.add(req.connectionInfo!.remotePort);
      final response = req.response
        ..statusCode = 206
        ..headers.set('ETag', '"sample"')
        ..contentLength = to - from
        ..headers.set('Content-Range', 'bytes $from-${to - 1}/$_length');
      try {
        if (truncate != null && from == truncate! && grants < 2) {
          truncate = from + 11;
          response.contentLength = -1;
          response.add(Uint8List.sublistView(_data, from % 251, from % 251 + 11));
          await response.close();
          return;
        }
        if (truncate == from && grants == 2) {
          fresh = req.headers.value('If-Range') == '"sample"';
        }
        if (stall != null && from <= stall! && to > stall!) {
          stall = null;
          if (!reached.isCompleted) reached.complete();
          await release.future;
        }
        for (var pos = from; pos < to; pos += mib) {
          final offset = pos % 251;
          response.add(
            Uint8List.sublistView(_data, offset, offset + min(mib, to - pos)),
          );
        }
        await response.close();
      } on IOException {
        // Seeks retire the previous HTTP pool.
      }
    });
    view = await CinemaOriginalStreamView.open(
      id,
      _length,
      null,
      {},
      archive: CloudOrigin(
        CloudMedia(
          id,
          url,
          _length,
          (_) async {
            grants++;
            return (url: url, version: 'one', length: _length);
          },
          segmented: true,
          verifiedSize: '3840x2160',
        ),
      ),
    );
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      _client.close(force: true);
      await view.close();
      await _server.close(force: true);
    });
    await view.warmPlayback(
      start: 0,
      length: 3 * mib,
      timeout: const Duration(seconds: 3),
      requiredMbps: 20,
      adaptiveRead: true,
      earlyHandoff: true,
    );
  }

  Future<void> idle() async {
    final clock = Stopwatch()..start();
    while (view.readActivity.pending != 0) {
      if (clock.elapsed.inSeconds > 5) fail('producer never paused');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> read(int start, int end) async {
    final req = await _client.getUrl(view.url);
    req.headers.set('Range', 'bytes=$start-${end - 1}');
    final rsp = await req.close();
    expect(rsp.statusCode, 206);
    var pos = start;
    await for (final bytes in rsp) {
      for (final b in bytes) {
        if (b != pos % 251) fail('incorrect byte at $pos');
        pos++;
      }
    }
    expect(pos, end);
  }
}

void main() {
  test(
    'short reads stay inside a slot while the next disk check is blocked',
    () async {
      var checks = 0;
      final checking = Completer<void>(), release = Completer<void>();
      final reserve = CinemaRollingReserve(
        () async {
          if (++checks == 2) {
            checking.complete();
            await release.future;
          }
          return 8 << 30;
        },
        mib,
        68 * mib,
      );
      addTearDown(reserve.close);
      final owner = Object();
      final data = Uint8List(mib)..[mib - 1] = 17;
      final slot = (await reserve.store(owner, data))!;
      for (var i = 1; i < 64; i++) {
        expect(await reserve.store(Object(), data), isNotNull);
      }
      final writing = reserve.store(Object(), data);
      await checking.future.timeout(const Duration(seconds: 2));
      final another = reserve.store(Object(), data);
      try {
        expect(
          await reserve
              .load(slot, owner, offset: mib - 2, length: 2)
              .timeout(const Duration(milliseconds: 800)),
          [0, 17],
        );
        await expectLater(
          reserve.load(slot, owner, offset: mib - 1, length: 2),
          throwsA(isA<HttpException>()),
        );
        expect(checks, 2);
      } finally {
        release.complete();
      }
      expect(await writing, isNotNull);
      expect(await another, isNotNull);
    },
  );
  test(
    'rewind preserves active reserve, distant seeks reuse nearby RAM',
    () async {
      final source = _Ranges();
      await source.open();
      await source.read(0, 10 * mib);
      await source.idle();
      final requests = source._requests.length;
      // Cross the RAM window boundary in reverse while the next 20 MiB
      // are waiting for the decoder. No read or producer replacement.
      await source.read(7 * mib, 10 * mib);
      expect(source._requests, hasLength(requests));
      await source.read(12 * mib, 13 * mib);
      expect(source.count(7 * mib), 1);
      expect(source.count(12 * mib), 1);
      await source.idle();
      await source.read(50 * mib, 51 * mib);
      await source.idle();
      final beforeReturn = source._requests.length;
      await source.read(15 * mib, 16 * mib);
      expect(source.count(15 * mib), 1);
      expect(source._requests, hasLength(beforeReturn));
      await source.read(15 * mib, 19 * mib);
      expect(source.count(18 * mib), 2);
      expect(source.count(17 * mib), 1);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'cancelled seek preserves only the verified prefix of its last window',
    () async {
      final source = _Ranges();
      await source.open();
      const start = 48 * mib, gap = start + mib;
      source.stall = gap;
      await source.read(start, gap);
      await source.reached.future.timeout(const Duration(seconds: 3));
      await source.read(20 * mib, 21 * mib);
      source.release.complete();
      await source.read(start, start + 2 * mib);
      expect(source.count(start), 1);
      expect(source.count(gap), 2);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'Mac seeks reuse several skipped windows after an in-cache jump',
    () async {
      final source = _Ranges();
      await source.open();
      await source.idle();
      await source.read(19 * mib, 20 * mib);
      await source.idle();
      final count = source._requests.length;
      await source.read(10 * mib, 11 * mib);
      expect(source._requests.length, count);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'memory pressure contains the next seek then releases the reader',
    () async {
      final source = _Ranges();
      await source.open();
      await source.idle();
      source.view.setReadPressure(true);
      await source.read(48 * mib, 49 * mib);
      await source.idle();
      expect(source.count(58 * mib), 0);
      source.view.setReadPressure(false);
      await source.read(49 * mib, 50 * mib);
      await source.idle();
      expect(source.count(58 * mib), 1);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'network transition preserves cached data and rotates only the socket pool',
    () async {
      final source = _Ranges();
      await source.open();
      await source.read(0, 2 * mib);
      await source.idle();
      final ports = Set.of(source.ports);
      source.ports.clear();
      source.view.networkChanged();
      await source.read(1 * mib, 2 * mib);
      expect(source.ports, isEmpty);
      await source.read(47 * mib, 48 * mib);
      expect(source.ports, isNotEmpty);
      expect(source.ports.intersection(ports), isEmpty);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'repeated short bodies on an active Mac reader renew the exact missing suffix',
    () async {
      final source = _Ranges();
      await source.open();
      await source.idle();
      source.truncate = 48 * mib;
      await source.read(48 * mib, 49 * mib);
      expect(source.grants, 2);
      expect(source.fresh, isTrue);
      expect(source.count(48 * mib), 1);
    },
    skip: !Platform.isMacOS,
  );

  test('a full decoder horizon is not counted as a network stall', () async {
    const horizon = 256 << 10;
    var until = horizon;
    final supply = <int>[];
    final read = CinemaCloudPrefetch(
      fetch: (a, b) async* {
        yield Uint8List(b - a);
      },
      horizon: () => until,
      cancelled: () => false,
      playing: () => true,
      adaptiveLead: true,
      measuredRamp: true,
      mediaRead: true,
      onSupply: (speed, _) => supply.add(speed),
    );
    var consumed = 0;
    await for (final block in read.read(0, 2 * horizon)) {
      consumed += block.length;
      if (consumed == horizon) {
        await Future<void>.delayed(const Duration(milliseconds: 1650));
        until = 2 * horizon;
      }
    }
    expect(consumed, 2 * horizon);
    expect(supply, isEmpty);
  });

  test(
    'a stalled startup gets a validated suffix before the ordinary deadline',
    () async {
      final gate = Completer<void>();
      final ranges = <(int, int)>[];
      const end = 512 << 10;
      final read = CinemaCloudPrefetch(
        fetch: (a, b) async* {
          ranges.add((a, b));
          if (a == 0) {
            yield Uint8List(100);
            await gate.future;
            a = 100;
          }
          yield Uint8List(b - a)..fillRange(0, b - a, 1);
        },
        horizon: () => end,
        cancelled: () => false,
        playing: () => true,
        adaptiveLead: true,
        measuredRamp: true,
        mediaRead: true,
        gapTimeout: const Duration(seconds: 5),
        canRepairGap: () => true,
      );
      final data = BytesBuilder(copy: false);
      try {
        await read
            .read(0, end)
            .forEach(data.add)
            .timeout(const Duration(seconds: 2));
        expect(ranges.where((r) => r.$1 == 100), [(100, 32 << 10)]);
        expect(data.length, end);
        final bytes = data.takeBytes();
        expect(bytes[99], 0);
        expect(bytes[100], 1);
      } finally {
        gate.complete();
      }
    },
  );
}
