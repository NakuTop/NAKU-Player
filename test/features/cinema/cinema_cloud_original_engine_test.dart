import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_read_hints.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';

import 'cinema_video_metadata_test.dart' show metadataBox, metadataMp4;

const _segment = 10;
const _cue = 7 << 20;
const _target = (3 << 20) + 1234;
const _marker = [0x1f, 0x43, 0xb6, 0x75, 0xff];

List<int> _uint(int n) => [
  for (var bit = (n.bitLength - 1) ~/ 8; bit >= 0; bit--) n >> (bit * 8) & 255,
];

List<int> _tag(int id, List<int> value) => [
  ..._uint(id),
  0x80 | value.length,
  ...value,
];

Uint8List _movie({bool wrongMarker = false}) {
  List<int> field(int id, int n) => _tag(id, _uint(n));
  List<int> point(int tick, int cluster) => _tag(0xbb, [
    ...field(0xb3, tick),
    ..._tag(0xb7, [...field(0xf7, 3), ...field(0xf1, cluster - _segment)]),
  ]);
  final file = Uint8List(8 << 20);
  file.setAll(0, [
    ..._tag(0x1a45dfa3, []),
    ..._uint(0x18538067),
    0xff,
    ..._tag(
      0x114d9b74,
      _tag(0x4dbb, [
        ...field(0x53ab, 0x1c53bb6b),
        ...field(0x53ac, _cue - _segment),
      ]),
    ),
    ..._tag(
      0x1549a966,
      _tag(0x4489, (ByteData(4)..setFloat32(0, 120000)).buffer.asUint8List()),
    ),
    ..._tag(
      0x1654ae6b,
      _tag(0xae, [
        ...field(0xd7, 3),
        ...field(0x83, 1),
        ..._tag(0xe0, [...field(0xb0, 3840), ...field(0xba, 2072)]),
      ]),
    ),
    ..._marker,
  ]);
  if (!wrongMarker) file.setAll(_target, [..._marker, 0x92, 0x5a]);
  file.setAll(
    _cue,
    _tag(0x1c53bb6b, [
      ...point(25000, 1 << 20),
      ...point(40000, _target),
      ...point(53000, 6 << 20),
    ]),
  );
  return file;
}

typedef _Serve = Future<void> Function(HttpRequest r, int start, int end);

class _Cloud {
  _Cloud(this.bytes);
  final Uint8List bytes;
  final starts = <int>[];
  final ends = <int>[];
  late Uri base;
  int? cutAt;
  int grants = 0;
  int firstBytes = 0;

  Future<void> serve([_Serve? handle]) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.http('127.0.0.1:${server.port}', '/fixture');
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      final parts = r.headers.value('range')!.substring(6).split('-');
      final start = int.parse(parts.first), end = int.parse(parts.last) + 1;
      starts.add(start);
      ends.add(end);
      try {
        final cut = cutAt;
        if (cut != null && start < cut && cut < end) {
          cutAt = null;
          final socket = await r.response.detachSocket(writeHeaders: false);
          socket.write(
            'HTTP/1.1 206 Partial Content\r\n'
            'Content-Length: ${end - start}\r\n'
            'Content-Range: bytes $start-${end - 1}/${bytes.length}\r\n'
            'ETag: "movie1"\r\nConnection: close\r\n\r\n',
          );
          socket.add(Uint8List.sublistView(bytes, start, cut));
          await socket.flush();
          await socket.close();
          return;
        }
        r.response
          ..statusCode = 206
          ..headers.set('etag', '"movie1"')
          ..headers.set(
            'content-range',
            'bytes $start-${end - 1}/${bytes.length}',
          );
        if (handle != null) {
          await handle(r, start, end);
        } else {
          send(r, start, end);
        }
        await r.response.close();
      } on IOException {
        // The engine can finish inspection before consuming the prefix.
      }
    });
  }

  void send(HttpRequest r, int start, int end) {
    r.response.add(Uint8List.sublistView(bytes, start, end));
  }

  Future<void> short(HttpRequest r, int start, int count) async {
    r.response.headers.chunkedTransferEncoding = true;
    send(r, start, start + count);
    await r.response.flush();
  }

  Future<OriginalStream> open({
    CloudHead? head,
    bool segmented = false,
    Duration resumeAt = Duration.zero,
    Duration budget = const Duration(seconds: 7),
    CancelToken? token,
  }) async {
    final id = Uri.parse('naku-cloud:controlled-object');
    final media = CloudMedia(
      id,
      base,
      bytes.length,
      (_) async {
        grants++;
        return (url: base, length: bytes.length, version: 'movie1');
      },
      head: head,
      segmented: segmented,
    );
    final edition = OriginalEdition.fromOnline(
      'Fixture.2026.2160p.mkv',
      OriginalOnline(OriginalTransport.cloud, id, cloud: media),
      size: bytes.length,
    );
    final work = OriginalWork(names: ['Fixture'], years: {'2026'});
    final ready = await CinemaOriginalEngine().openPlayable(
      (matches: OriginalMatches(work, [edition]), edition: edition),
      cancel: token ?? CancelToken(),
      measurePayload: true,
      allowSlow: true,
      budget: budget,
      resumeAt: resumeAt,
      onFirstBytes: () => firstBytes++,
    );
    addTearDown(ready.stream.close);
    return ready.stream;
  }

  Future<void> verify(OriginalStream stream, int offset) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final req = await client.getUrl(stream.url);
      req.headers.set('Range', 'bytes=$offset-${offset + 95}');
      final response = await req.close();
      expect(response.statusCode, 206);
      final result = await response.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(result, bytes.sublist(offset, offset + 96));
    } finally {
      client.close(force: true);
    }
  }
}

Uint8List _largeTable(int length) {
  final table = Uint8List(length);
  final header = metadataMp4(width: 3840, height: 1600);
  table.setAll(0, header);
  ByteData.sublistView(table)
    ..setUint32(0, table.length)
    ..setUint32(header.length, table.length - header.length)
    ..setUint32(header.length + 4, 0x66726565);
  return table;
}

(_Cloud, int) largeMovie() {
  final data = BytesBuilder(copy: false)
    ..add(metadataBox('ftyp', 'qt  0000'.codeUnits))
    ..add(metadataBox('mdat', Uint8List(5 << 20)));
  final offset = data.length;
  final table = _largeTable(9 << 20);
  data.add(table);
  return (_Cloud(data.takeBytes()), offset);
}

void main() {
  test('a prefetched cluster requires matching identity, bytes and age', () {
    final hints = CloudReadHints();
    addTearDown(hints.clear);
    final now = DateTime(2027);
    final sample = Uint8List.fromList([1,2,3]);
    hints.primeCluster('id', 90, sample, now);
    sample[0] = 9;
    expect(hints.takeCluster('id2', 90, 93, now), isNull);
    expect(hints.takeCluster('id', 90, 92, now), isNull);
    expect(hints.takeCluster('id', 90, 93, now), [1,2,3]);
    expect(hints.takeCluster('id', 90, 93, now), isNull);
    hints.primeCluster('id', 90, sample, now);
    expect(hints.takeCluster('id', 90, 93, now.add(const Duration(minutes: 1))), isNull);
    expect(hints.bytes, 0);
    hints.primeCluster('id', 90, sample, now);
    hints.clear();
    expect(hints.takeCluster('id', 90, 93, now), isNull);
  });

  test(
    'a dry share demotes slow mirrors but never overrides an explicit pick',
    () async {
      final provider = Uri.https('example.org', '/');
      final client = cloudClient();
      addTearDown(() => client.close(force: true));
      Future<OriginalEdition> create(
        String key,
        String tag, {
        bool slow = true,
      }) async {
        final id = Uri.parse('naku-cloud:$key');
        final grant = (url: provider, version: key, length: 9000000);
        final media = CloudMedia(
          id,
          provider,
          grant.length,
          (_) async => grant,
          head: CloudHead.capture(grant, tag, [1, 2, 3]),
          slowAt: slow ? DateTime.now() : null,
        );
        await CloudOrigin(media).takeHead(client, 3);
        return OriginalEdition.fromOnline(
          key,
          OriginalOnline(OriginalTransport.cloud, id, cloud: media),
          size: grant.length,
        );
      }

      final first = await create('first', '"same"');
      final mirror = await create('mirror', '"same"');
      final other = await create('other', '"different"');
      final fast = await create('quick', '"same"', slow: false);
      final work = OriginalWork(names: ['Example'], years: {'2025'});
      final choices = OriginalMatches(work, [first, mirror, other]);
      final engine = CinemaOriginalEngine();
      engine.noteStarvation((matches: choices, edition: first));
      final omitted = {first.hash};
      expect(engine.preferred(choices, excluding: omitted)?.edition, other);
      expect(
        engine
            .preferred(choices, excluding: omitted, preferredHash: mirror.hash)
            ?.edition,
        mirror,
      );
      expect(
        engine.preferred(choices, excluding: {first.hash, other.hash})?.edition,
        mirror,
      );
      expect(
        engine
            .preferred(
              OriginalMatches(work, [first, other, fast]),
              excluding: omitted,
            )
            ?.edition,
        fast,
      );
    },
  );

  test(
    'probed prefix hands off once with a matching strong validator',
    () async {
      final cloud = _Cloud(_movie());
      await cloud.serve((r, a, b) async {
        if (a == 13) expect(r.headers.value('if-range'), '"movie1"');
        cloud.send(r, a, b);
      });
      final grant = (
        url: cloud.base,
        length: cloud.bytes.length,
        version: 'movie1',
      );
      final sample = cloud.bytes.sublist(0, 13);
      final head = CloudHead.capture(grant, '"movie1"', sample)!;
      sample.fillRange(0, sample.length, 0);
      final stream = await cloud.open(head: head);
      expect(cloud.starts.first, 13);
      expect(cloud.starts, isNot(contains(0)));
      expect(cloud.grants, 1);
      expect(stream.startup?.confirmed4K, isTrue);
      await cloud.verify(stream, 0);
      await stream.close();
      await cloud.open(head: head);
      expect(cloud.starts, contains(0));
    },
  );

  test(
    'ignore a probe from an old object before reading the first range',
    () async {
      final cloud = _Cloud(_movie());
      await cloud.serve();
      final grant = (
        url: cloud.base,
        length: cloud.bytes.length,
        version: 'old',
      );
      final stream = await cloud.open(
        head: CloudHead.capture(grant, '"old"', List.filled(100, 0)),
      );
      expect(cloud.starts.first, 0);
      expect(stream.startup?.confirmed4K, isTrue);
      expect(cloud.grants, 1);
    },
  );

  test('reject stale ETags during a partial handoff', () async {
    final cloud = _Cloud(_movie());
    await cloud.serve();
    final grant = (
      url: cloud.base,
      length: cloud.bytes.length,
      version: 'movie1',
    );
    final head = CloudHead.capture(
      grant,
      '"other"',
      cloud.bytes.sublist(0, 13),
    );
    await expectLater(cloud.open(head: head), throwsA(isA<Exception>()));
    expect(cloud.starts, [13]);
  });

  test('only strong ETags and bounded prefixes are eligible', () {
    final grant = (
      url: Uri.https('example.org', '/sample'),
      length: 900000,
      version: 'movie1',
    );
    for (final tag in [null, 'W/"weak"', 'missingquotes', '""', '"a"\n"b"']) {
      expect(CloudHead.capture(grant, tag, [1, 2]), isNull);
    }
    expect(CloudHead.capture(grant, '"v"', []), isNull);
    expect(
      CloudHead.capture(grant, '"v"', Uint8List(CloudHead.limit + 1)),
      isNull,
    );
  });

  test('continues a short cloud header from the first missing byte', () async {
    final cloud = _Cloud(_movie());
    await cloud.serve((r, a, b) async {
      if (a == 0) return cloud.short(r, a, 13);
      if (a == 13) expect(r.headers.value('if-range'), '"movie1"');
      cloud.send(r, a, b);
    });
    final stream = await cloud.open();
    expect(stream.startup?.confirmed4K, isTrue);
    expect(cloud.starts.take(2), [0, 13]);
    expect(cloud.firstBytes, 1);
    expect(cloud.grants, 1);
    await cloud.verify(stream, 0);
    expect(cloud.starts.where((n) => n == 0), hasLength(1));
  });

  test(
    'recovers a closed socket after valid headers and a partial body',
    () async {
      final cloud = _Cloud(_movie())..cutAt = 8192;
      await cloud.serve();
      final stream = await cloud.open();
      expect(cloud.starts.take(2), [0, 8192]);
      expect(cloud.firstBytes, 1);
      await cloud.verify(stream, 8160);
    },
  );

  test('an aborted cloud probe never reopens a stalled body', () async {
    final cloud = _Cloud(_movie());
    final token = CancelToken();
    final gate = Completer<void>();
    await cloud.serve((r, a, b) async {
      await cloud.short(r, a, 64);
      token.cancel();
      await gate.future;
    });
    try {
      await expectLater(cloud.open(token: token), throwsFormatException);
    } finally {
      gate.complete();
    }
    expect(cloud.starts, [0]);
  });

  for (final size in [4, 9]) {
    test(
      'opens a ${size}MiB fast-start MP4 with complete media after the table',
      () async {
        final hints = CloudReadHints.instance..clear();
        addTearDown(hints.clear);
        final bytes = BytesBuilder(copy: false)
          ..add(metadataBox('ftyp', 'qt  0000'.codeUnits))
          ..add(_largeTable(size << 20));
        final media = bytes.length;
        bytes.add(metadataBox('mdat', Uint8List(5 << 20)));
        final cloud = _Cloud(bytes.takeBytes());
        await cloud.serve();
        final stream = await cloud.open(segmented: true);
        expect(stream.startup?.confirmed4K, isTrue);
        expect(stream.startup?.mediaBytes, greaterThanOrEqualTo(64 << 10));
        await cloud.verify(stream, media - 48);
        await stream.close();
        if (size <= 8) {
          cloud.starts.clear();
          final second = await cloud.open(segmented: true);
          expect(cloud.starts, contains(0));
          expect(
            cloud.starts.where((v) => v >= (384 << 10) && v < media),
            isEmpty,
          );
          expect(cloud.starts.any((v) => v >= media), isTrue);
          await cloud.verify(second, media - 48);
        }
      },
      skip: !Platform.isMacOS,
    );
  }

  test(
    'large trailing moov is probed without fetching the full table',
    () async {
      final (cloud, offset) = largeMovie();
      await cloud.serve();
      final stream = await cloud.open();
      expect(stream.startup?.confirmed4K, isTrue);
      expect(stream.startup?.mediaBytes, greaterThanOrEqualTo(64 << 10));
      expect(
        cloud.starts.where(
          (i) => i >= offset + (96 << 10) && i < offset + (8 << 20),
        ),
        isEmpty,
      );
      await cloud.verify(stream, offset + 16);
      await cloud.verify(stream, offset + (5 << 20));
      expect(cloud.starts.where((i) => i == offset), hasLength(1));
    },
  );

  test(
    'reopening a validated movie serves the same table without a second transfer',
    () async {
      if (!Platform.isMacOS) return;
      final hints = CloudReadHints.instance..clear();
      addTearDown(hints.clear);
      final (cloud, offset) = largeMovie();
      await cloud.serve();
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      Future<void> readMovieIndex() async {
        final stream = await cloud.open(segmented: true);
        final req = await client.getUrl(stream.url);
        req.headers.set('Range', 'bytes=$offset-');
        final response = await req.close();
        expect(response.statusCode, HttpStatus.partialContent);
        final bytes = BytesBuilder(copy: false);
        await response.forEach(bytes.add);
        expect(bytes.length, cloud.bytes.length - offset);
        final received = bytes.takeBytes();
        for (var i = 0; i < received.length; i++) {
          if (received[i] != cloud.bytes[offset + i]) fail('wrong table at $i');
        }
        await stream.close();
      }

      await readMovieIndex();
      expect(hints.bytes, greaterThanOrEqualTo(9 << 20));
      expect(cloud.starts.any((v) => v >= offset + (96 << 10)), isTrue);
      cloud.starts.clear();
      cloud.ends.clear();
      final grants = cloud.grants;
      await readMovieIndex();
      expect(cloud.grants, greaterThan(grants));
      // Revalidate the grant and ETag at the head, then reuse both the
      // header hint and the decoder table for this exact version.
      expect(cloud.starts, contains(0));
      expect(cloud.ends, everyElement(lessThanOrEqualTo(offset)));
    },
  );

  test(
    'retries a truncated trailing MP4 index without repeating its prefix',
    () async {
      final bytes = BytesBuilder(copy: false)
        ..add(metadataBox('ftyp', 'qt  0000'.codeUnits))
        ..add(metadataBox('mdat', Uint8List(5 << 20)));
      final moov = bytes.length;
      bytes.add(
        metadataBox('moov', [
          ...metadataBox('free', Uint8List(32 << 10)),
          ...metadataMp4(width: 3840, height: 2072).sublist(8),
        ]),
      );
      final cloud = _Cloud(bytes.takeBytes());
      await cloud.serve((r, a, b) async {
        if (a == moov) return cloud.short(r, a, 128);
        cloud.send(r, a, b);
      });
      final stream = await cloud.open();
      expect(stream.startup?.confirmed4K, isTrue);
      expect(cloud.starts, contains(moov + 128));
      await cloud.verify(stream, moov + 110);
      expect(cloud.starts.where((a) => a == moov), hasLength(1));
    },
  );

  test(
    'manual Mac directory hit reads header concurrently and verifies the video track',
    () async {
      final cloud = _Cloud(_movie());
      final concurrent = Completer<void>();
      var overlap = false;
      await cloud.serve((r, a, b) async {
        if (a > 0 && a < 384 << 10 && !concurrent.isCompleted) {
          concurrent.complete();
        }
        if (a == 0) {
          await concurrent.future.timeout(
            const Duration(milliseconds: 500),
            onTimeout: () {},
          );
          overlap = concurrent.isCompleted;
        }
        cloud.send(r, a, b);
      });
      final stream = await cloud.open(segmented: true);
      expect(overlap, isTrue);
      expect(stream.startup?.confirmed4K, isTrue);
      expect(stream.startup?.mediaBytes, greaterThanOrEqualTo(64 << 10));
      await cloud.verify(stream, 0);
    },
    skip: !Platform.isMacOS,
  );

  for (final changed in [false, true]) {
    test(
      'manual segmented header renews stalled grant once, ETag changed=$changed',
      () async {
        final cloud = _Cloud(_movie());
        await cloud.serve((r, a, b) async {
          if (a == 0 || a == 12) return cloud.short(r, a, 12);
          if (a == 24) {
            expect(r.headers.value('if-range'), '"movie1"');
            if (changed) r.response.headers.set('etag', '"movie2"');
          }
          cloud.send(r, a, b);
        });
        final opening = cloud.open(segmented: true);
        if (changed) {
          await expectLater(opening, throwsFormatException);
        } else {
          final stream = await opening;
          expect(stream.startup?.confirmed4K, isTrue);
          await cloud.verify(stream, 0);
        }
        expect(cloud.grants, 2);
        expect(cloud.starts.where((p) => p < 25), [0, 12, 24]);
      },
      skip: !Platform.isMacOS,
    );
  }

  test('limits consecutive header truncations to one resume', () async {
    final cloud = _Cloud(_movie());
    await cloud.serve((r, a, b) => cloud.short(r, a, 10));
    await expectLater(cloud.open(), throwsA(isA<HttpException>()));
    expect(cloud.starts, [0, 10]);
  });

  test('short read cannot join bytes with a different ETag', () async {
    final cloud = _Cloud(_movie());
    await cloud.serve((r, a, b) async {
      if (a == 0) return cloud.short(r, a, 10);
      r.response.headers.set('etag', '"movie2"');
      cloud.send(r, a, b);
    });
    await expectLater(cloud.open(), throwsFormatException);
    expect(cloud.starts, [0, 10]);
  });

  test('does not extend the startup budget for a short reply', () async {
    final cloud = _Cloud(_movie());
    await cloud.serve((r, a, b) => cloud.short(r, a, 10));
    await expectLater(
      cloud.open(budget: const Duration(seconds: 1)),
      throwsA(isA<HttpException>()),
    );
    expect(cloud.starts, [0]);
  });

  test(
    'reads bounded Cues during the header, then reuses the indexed Cluster',
    () async {
      final cloud = _Cloud(_movie());
      final indexStarted = Completer<void>();
      var concurrent = false;
      await cloud.serve((r, a, b) async {
        if (a == 0) {
          await cloud.short(r, a, 16384);
          await indexStarted.future.timeout(
            const Duration(seconds: 1),
            onTimeout: () {},
          );
          concurrent = indexStarted.isCompleted;
          a += 16384;
        }
        if (a == _cue) {
          expect(b - a, 512 << 10);
          if (!indexStarted.isCompleted) indexStarted.complete();
          return cloud.short(r, a, 19);
        }
        cloud.send(r, a, b);
      });
      final stream = await cloud.open(resumeAt: const Duration(seconds: 45));
      expect(concurrent, isTrue);
      expect(stream.startup?.confirmed4K, isTrue);
      expect(cloud.starts, contains(_cue + 19));
      expect(cloud.starts, isNot(contains(_target + (64 << 10))));
      expect(cloud.starts.where((n) => n > 0 && n < _target), isEmpty);
      for (final offset in [_target, _cue]) {
        await cloud.verify(stream, offset);
        expect(cloud.starts.where((n) => n == offset), hasLength(1));
      }
    },
  );

  test('invalid resume Cluster falls back to the real opening media', () async {
    final cloud = _Cloud(_movie(wrongMarker: true));
    await cloud.serve();
    final stream = await cloud.open(resumeAt: const Duration(seconds: 45));
    expect(stream.startup?.confirmed4K, isTrue);
    expect(stream.startup!.mediaBytes, greaterThan(64 << 10));
    expect(cloud.starts, contains(_target));
    expect(cloud.starts.any((n) => n > 0 && n < _target), isTrue);
    await cloud.verify(stream, 0);
  });
}
