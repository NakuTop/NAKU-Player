import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'cinema_video_metadata_test.dart' show metadataBox, metadataMp4;
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

OriginalEdition _edition(String hash, int seeds, {bool chinese = false}) =>
    OriginalEdition(
      hash: hash,
      name: 'Open Film 2025 2160p ${chinese ? "CHS" : "WEB"}',
      seeds: seeds,
      pack: false,
      size: 50 << 20,
      magnet: '',
      subtitleHint: chinese,
    );

class _RangeEngine extends CinemaOriginalEngine {
  _RangeEngine(this.origin, {this.discovery = Duration.zero});
  final Uri origin;
  final Duration discovery;
  final opened = <String>[], closed = <String>[];
  @override
  Future<OriginalStream> open(
    OriginalMatches matches,
    OriginalEdition edition, {
    required CancelToken cancel,
    Duration budget = const Duration(seconds: 15),
    void Function()? onMetadataRequested,
  }) async {
    onMetadataRequested?.call();
    opened.add(edition.hash);
    if (discovery > Duration.zero) await Future<void>.delayed(discovery);
    return OriginalStream(
      origin.resolve(edition.hash),
      const {},
      const OriginalFile(1, 'S01E01.mkv', 65536),
      () async {
        closed.add(edition.hash);
      },
    );
  }
}

void main() {
  test('starvation stays on this episode, and never blocks a manual choice', () {
    final a = _edition('a', 158);
    final b = _edition('b', 8);
    OriginalMatches episode(int number) => OriginalMatches(
      OriginalWork(names: ['Series'], years: {'2025'}, season: 1, episode: number),
      [a, b],
    );
    final engine = CinemaOriginalEngine();
    final first = episode(1);
    expect(engine.preferred(first)?.edition, same(a));
    engine.noteStarvation((matches: first, edition: a));
    expect(engine.preferred(first)?.edition, same(b));
    expect(engine.preferred(first, preferredHash: a.hash)?.edition, same(a));
    expect(engine.preferred(first, excluding: {b.hash})?.edition, same(a));
    expect(engine.preferred(episode(2))?.edition, same(a));
  });

  test('smaller movie joins even against an inflated seed count until it starves', () {
    OriginalEdition version(String hash, int gb, int seeds) => OriginalEdition(
      hash: hash, name: 'Film UHD', size: gb << 30, seeds: seeds, pack: false, magnet: '',
    );
    final primary = version('primary', 18, 600);
    final large = version('large', 16, 380);
    final small = version('small', 7, 30);
    final matches = OriginalMatches(OriginalWork(names: ['Film'], years: {'2026'}), [
      primary, large, small,
    ]);
    final selection = (matches: matches, edition: primary);
    final engine = CinemaOriginalEngine();
    expect(engine.alternate(selection)?.edition, same(small));
    engine.noteStarvation((matches: matches, edition: small));
    expect(engine.alternate(selection)?.edition, same(large));
  });

  test('tiny bursts, cached headers and below-bitrate samples do not earn preference', () {
    bool safe(int bytes, int ms, double? required) => originalSustainedSupply((
      confirmed4K: true,
      mediaBytes: bytes,
      readTime: Duration(milliseconds: ms),
      readyTime: const Duration(seconds: 2),
      mediaMbps: required,
    ));
    expect(safe(163840, 804, 15.57), isFalse);
    expect(safe(3 << 20, 8, 15.57), isFalse);
    expect(safe(1 << 20, 1000, 15.57), isFalse);
    expect(safe(3 << 20, 1000, null), isFalse);
    expect(safe(3 << 20, 1000, 15.57), isTrue);
  });

  test('only a slow manual high-bitrate Quark file gets the longer reserve', () {
    int reserve({
      int bytes = 1 << 20,
      int ms = 6000,
      double? rate = 26.69,
      bool segmented = true,
      bool manual = true,
      bool verified = true,
      bool limited = false,
      int budget = 128 << 20,
    }) => originalCloudReserveSeconds(
      (
        confirmed4K: verified,
        mediaBytes: bytes,
        readTime: Duration(milliseconds: ms),
        readyTime: Duration(milliseconds: ms),
        mediaMbps: rate,
      ),
      manual: manual,
      segmented: segmented,
      bufferBytes: budget,
      limited: limited,
    );

    expect(reserve(), 12);
    expect(reserve(limited: true, rate: 12), 4);
    expect(reserve(limited: true, rate: 22), 7);
    expect(reserve(limited: true, rate: 42), 12);
    expect(reserve(limited: true, rate: 26, bytes: 256 << 10, ms: 760), 12);
    expect(reserve(limited: false, rate: 26, bytes: 256 << 10, ms: 760), 0);
    expect(reserve(limited: true, rate: 26, bytes: 256 << 10, ms: 85), 0);
    expect(reserve(limited: true, rate: 26, manual: false), 0);
    expect(reserve(limited: true, rate: 26, segmented: false), 0);
    expect(reserve(limited: true, rate: 26, verified: false), 0);
    expect(reserve(bytes: 8 << 20, ms: 1200), 0);
    expect(reserve(ms: 120), 0);
    expect(reserve(verified: false), 0);
    expect(reserve(manual: false), 0);
    expect(reserve(segmented: false), 0);
    expect(reserve(budget: 2 << 20), 0);
    expect(reserve(rate: 120), 0);
    expect(reserve(rate: 12), 0);
    expect(reserve(rate: null), 0);
    expect(reserve(bytes: 123), 0);
  });

  test('seek runway is restored only after motion at the destination', () async {
    final writes = <int>[];
    final seeks = <Duration>[];
    final policy = OriginalCloudSeekBuffer(12, (v) async => writes.add(v));
    const at = Duration(minutes: 45);
    await policy.seek(at, (target) async => seeks.add(target));
    policy.progressed(const Duration(minutes: 58));
    policy.progressed(at);
    policy.progressed(at + const Duration(milliseconds: 300));
    expect(writes, [2]);
    policy.progressed(at + const Duration(milliseconds: 400));
    policy.progressed(at + const Duration(seconds: 1));
    await Future<void>.delayed(Duration.zero);
    expect(writes, [2, 12]);
    expect(seeks, [at]);
  });

  test('cold open, resume and short seeks use bounded media runways', () async {
    for (final reserve in [4, 7, 12]) {
      final writes = <int>[];
      final policy = OriginalCloudSeekBuffer(reserve, (v) async => writes.add(v));
      const at = Duration(minutes: 7);
      final short = reserve >= 7 ? 2 : 1;
      await policy.prime(at);
      policy.progressed(Duration.zero);
      policy.progressed(at);
      expect(writes, [short]);
      policy.progressed(at + const Duration(milliseconds: 360));
      await Future<void>.delayed(Duration.zero);
      expect(writes, [short, reserve]);
      await policy.seek(Duration.zero, (_) async {});
      policy.progressed(const Duration(milliseconds: 400));
      await Future<void>.delayed(Duration.zero);
      expect(writes, [short, reserve, short, reserve]);
      policy.close();
    }
  });

  test('rapid scrubbing and disposal retire older seek intents', () async {
    final gate = Completer<void>();
    final seeks = <Duration>[];
    final policy = OriginalCloudSeekBuffer(7, (_) => gate.future);
    Future<void> jump(Duration target) async => seeks.add(target);
    final a = policy.seek(const Duration(minutes: 3), jump);
    final b = policy.seek(const Duration(minutes: 32), jump);
    gate.complete();
    await Future.wait([a, b]);
    expect(seeks, [const Duration(minutes: 32)]);
    final c = policy.seek(const Duration(minutes: 8), jump);
    policy.close();
    await c;
    expect(seeks, hasLength(1));
  });

  test('unsupported buffer setting does not discard the requested seek', () async {
    final policy = OriginalCloudSeekBuffer(7, (_) async => throw UnsupportedError("mpv"));
    Duration? sought;
    const at = Duration(minutes: 23);
    await policy.seek(at, (position) async { sought = position; });
    expect(sought, at);
    policy.close();
  });


  test('selected Quark uses the inspected header and reads only the suffix', () async {
    const prefixLength = 8192;
    final data = (BytesBuilder(copy: false)
      ..add(metadataBox('ftyp', 'isom0000'.codeUnits))
      ..add(metadataMp4(width: 3840, height: 1600))
      ..add(metadataBox('mdat', Uint8List(6 << 20)))).takeBytes();
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => origin.close(force: true));
    final starts = <int>[];
    origin.listen((r) async {
      final range = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(r.headers.value('range')!)!;
      final a = int.parse(range[1]!), b = int.parse(range[2]!);
      starts.add(a);
      try {
        r.response
          ..statusCode = 206
          ..contentLength = b + 1 - a
          ..headers.set('content-range', 'bytes $a-$b/${data.length}')
          ..headers.set('etag', '"same"')
          ..add(Uint8List.sublistView(data, a, b + 1));
        await r.response.close();
      } on IOException {
        // The loopback player cancels its remaining lookahead at teardown.
      }
    });
    final id = Uri.parse('naku-cloud:retained');
    final uri = Uri.parse('http://127.0.0.1:${origin.port}/header');
    final grant = (url: uri, length: data.length, version: 'current');
    final media = CloudMedia(
      id, uri, data.length, (_) async => grant,
      head: CloudHead.capture(grant, '"same"', Uint8List.sublistView(data, 0, prefixLength)),
      slowAt: DateTime.now(), verifiedSize: '3840×1600', segmented: true,
    );
    final file = OriginalEdition.fromOnline(
      'Film (2020) 2160p.mp4',
      OriginalOnline(OriginalTransport.cloud, id, cloud: media),
      size: data.length,
    );
    final selection = (edition: file, matches: OriginalMatches(
      OriginalWork(names: ['Film'], years: {'2020'}), [file],
    ));
    final ready = await CinemaOriginalEngine().openPlayable(
      selection, cancel: CancelToken(), measurePayload: true, allowSlow: true,
    );
    addTearDown(ready.stream.close);
    expect(ready.stream.startup?.confirmed4K, isTrue);
    expect(starts, isNotEmpty);
    expect(starts.every((v) => v >= prefixLength), isTrue);
    expect(starts.where((v) => v == prefixLength), hasLength(1));
  });


  test('TV reserves time to read a late file, but caps a silent peer', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final engine = _RangeEngine(
      Uri.parse('http://127.0.0.1:${server.port}'),
      discovery: const Duration(milliseconds: 180),
    );
    final work = OriginalWork(names: ['River'], years: {'2020'});
    final releaseStall = Completer<void>();
    server.listen((r) async {
      try {
        if (r.uri.path == '/silent') {
          await releaseStall.future;
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 210));
        }
        r.response
          ..statusCode = 206
          ..headers.set('Content-Range', 'bytes 0-65535/65536')
          ..add(Uint8List(65536));
        await r.response.close();
      } on IOException {}
    });
    try {
      for (final hash in ['late', 'silent']) {
        final edition = _edition(hash, 8);
        final opening = engine.openPlayable(
          (matches: OriginalMatches(work, [edition]), edition: edition),
          budget: const Duration(milliseconds: 320),
          minimumReadBudget: const Duration(milliseconds: 480),
          progressGrace: const Duration(milliseconds: 200),
          cancel: CancelToken(),
        );
        if (hash == 'silent') {
          await expectLater(
            opening.timeout(const Duration(seconds: 2)),
            throwsFormatException,
          );
        } else {
          await (await opening).stream.close();
        }
      }
    } finally {
      releaseStall.complete();
      await server.close(force: true);
    }
  });

  test(
    'a selected 4K stream opens before the rest of its head arrives',
    () async {
      final file = Uint8List.fromList([
        ...metadataBox('ftyp', 'isom0000'.codeUnits),
        ...metadataMp4(width: 3840, height: 2160),
        ...metadataBox('mdat', Uint8List(512 << 10)),
      ]);
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      const available = 96 << 10;
      final continueRead = Completer<void>();
      final stream = OriginalStream(
        Uri.parse('http://127.0.0.1:${origin.port}/original.mp4'),
        const {},
        OriginalFile(1, 'Open Film 2160p.mp4', file.length),
        () async {},
      );
      origin.listen((request) async {
        final header = request.headers.value('range')!;
        final bounds = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(header)!;
        final start = int.parse(bounds[1]!);
        final end = int.parse(bounds[2]!) + 1;
        try {
          request.response
            ..statusCode = HttpStatus.partialContent
            ..contentLength = end - start
            ..headers.set(
              'Content-Range',
              'bytes $start-${end - 1}/${file.length}',
            );
          if (start == 0 && end > available) {
            request.response.add(Uint8List.sublistView(file, 0, available));
            await request.response.flush();
            await continueRead.future;
            request.response.add(Uint8List.sublistView(file, available, end));
          } else {
            request.response.add(Uint8List.sublistView(file, start, end));
          }
          await request.response.close();
        } on IOException {
          // The head reader may cancel its range once enough media arrives.
        }
      });
      try {
        final video = await CinemaOriginalEngine().readOriginalHead(
          stream,
          CancelToken(),
          const Duration(seconds: 2),
        );
        expect((video?.width, video?.height), (3840, 2160));
        expect(stream.hasPrimedMedia, isTrue);
        expect(stream.url, isNot(stream.originalUrl));
      } finally {
        continueRead.complete();
        await stream.close();
        await origin.close(force: true);
      }
    },
  );
  test(
    'hedged startup reports real file/byte events and retires a failed reader',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final engine = _RangeEngine(Uri.parse('http://127.0.0.1:${server.port}'));
      final first = _edition('primary', 10), other = _edition('backup', 8);
      final matches = OriginalMatches(
        OriginalWork(names: ['Film'], years: {'2020'}),
        [first, other],
      );
      final stages = <OriginalStartupPhase>[];
      final backupWaiting = Completer<void>(), receiving = Completer<void>();
      final primaryFinish = Completer<void>(), backupFinish = Completer<void>();
      final readingBackup = Completer<void>();
      server.listen((r) async {
        try {
          r.response
            ..statusCode = 206
            ..headers.set('Content-Range', 'bytes 0-65535/65536');
          if (r.uri.path == '/primary') {
            r.response.add(Uint8List(16384));
            await r.response.flush();
            await primaryFinish
                .future; // Truncated range, only the other file remains.
          } else {
            backupWaiting.complete();
            await backupFinish.future;
            r.response.add(Uint8List(65536));
          }
          await r.response.close();
        } on IOException {
          // Losing HTTP ranges are cancelled when a version wins.
        }
      });
      try {
        final opening = engine.openPlayable(
          (matches: matches, edition: first),
          alternate: (matches: matches, edition: other),
          hedge: const Duration(milliseconds: 10),
          cancel: CancelToken(),
          onStage: (s) {
            stages.add(s);
            if (s == OriginalStartupPhase.readingVideo &&
                !receiving.isCompleted) {
              receiving.complete();
            }
            if (s == OriginalStartupPhase.requestingVideo &&
                receiving.isCompleted &&
                !readingBackup.isCompleted) {
              readingBackup.complete();
            }
          },
        );
        await Future.wait([backupWaiting.future, receiving.future]);
        expect(stages, [
          OriginalStartupPhase.startingEngine,
          OriginalStartupPhase.findingNodes,
          OriginalStartupPhase.requestingVideo,
          OriginalStartupPhase.readingVideo,
        ]);
        primaryFinish.complete();
        await readingBackup.future.timeout(const Duration(seconds: 5));
        expect(stages.last, OriginalStartupPhase.requestingVideo);
        backupFinish.complete();
        final winner = await opening;
        expect(winner.selection.edition.hash, other.hash);
        expect(stages.sublist(stages.length - 2), [
          OriginalStartupPhase.readingVideo,
          OriginalStartupPhase.openingVideo,
        ]);
        await winner.stream.close();
      } finally {
        if (!primaryFinish.isCompleted) primaryFinish.complete();
        if (!backupFinish.isCompleted) backupFinish.complete();
        await server.close(force: true);
      }
    },
  );
  test(
    'a verified Matroska stream opens while its shared tail index is still pending',
    () async {
      final fileSize = 3 << 20;
      final indexStart = 2 << 20;
      final header = <int>[
        0x1a,
        0x45,
        0xdf,
        0xa3,
        0x80,
        0x18,
        0x53,
        0x80,
        0x67,
        0xff,
      ];
      List<int> seek(List<int> id, int at) => [
        0x4d,
        0xbb,
        0x8d,
        0x53,
        0xab,
        0x84,
        ...id,
        0x53,
        0xac,
        0x83,
        (at >> 16) & 255,
        (at >> 8) & 255,
        at & 255,
      ];
      final head = Uint8List(384 * 1024)
        ..setAll(0, [
          ...header,
          0x11,
          0x4d,
          0x9b,
          0x74,
          0xa0,
          ...seek([0x1c, 0x53, 0xbb, 0x6b], indexStart - header.length),
          ...seek([0x12, 0x54, 0xc3, 0x67], indexStart + 2048 - header.length),
          // A 3840 x 2160 video TrackEntry makes this a playable MKV prefix.
          0x16, 0x54, 0xae, 0x6b, 0x8f, 0xae, 0x8d, 0x83, 0x81, 1,
          0xe0, 0x88, 0xb0, 0x82, 0x0f, 0x00, 0xba, 0x82, 0x08, 0x70,
        ]);
      final indexRead = Completer<void>(), deliverIndex = Completer<void>();
      final indexSent = Completer<void>(), ranges = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final range = r.headers.value('Range')!;
        ranges.add(range);
        final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final a = int.parse(match[1]!), b = int.parse(match[2]!);
        r.response
          ..statusCode = 206
          ..headers.set('Content-Range', 'bytes $a-$b/$fileSize');
        if (a == 0) {
          r.response.add(head);
        } else {
          indexRead.complete();
          await deliverIndex.future;
          r.response.add(Uint8List(b - a + 1));
        }
        await r.response.close();
        if (a != 0) indexSent.complete();
      });
      try {
        final url = Uri.parse('http://127.0.0.1:${server.port}/episode.mkv');
        final lease = OriginalStream(
          url,
          const {},
          OriginalFile(1, 'S01E01.mkv', fileSize),
          () async {},
        );
        final metadata = await CinemaOriginalEngine().readOriginalHead(
          lease,
          CancelToken(),
          const Duration(seconds: 5),
        );
        expect(metadata?.width, 3840);
        expect(lease.hasPrimedMedia, isTrue);
        await indexRead.future.timeout(const Duration(seconds: 2));
        deliverIndex.complete();
        await indexSent.future;
        await lease.close();
        expect(ranges, [
          'bytes=0-393215',
          'bytes=$indexStart-${indexStart + 2048 + 128 * 1024 - 1}',
        ]);
      } finally {
        if (!deliverIndex.isCompleted) deliverIndex.complete();
        await server.close(force: true);
      }
    },
  );

  test(
    'a widely seeded compact encode with an encoder setting matches only its own episode',
    () {
      final work = OriginalWork(
        names: ['North Road'],
        years: {'2019'},
        season: 1,
        episode: 2,
      );
      const name = 'North Road S01E02 North (2160p x265 10bit S95 Team).mkv';
      final compact = parseOriginalStream(work, {
        'infoHash': 'a' * 40,
        'title': 'North Road Season 1\n👤 54 💾 2.13 GB',
        'behaviorHints': {'filename': name},
      })!;
      expect(
        originalMainFile(work, compact, [
          const OriginalFile(
            1,
            'North Road Season 1 (2160p BD x265 10bit S86 Team)/$name',
            6000,
          ),
          const OriginalFile(
            2,
            'North Road S01E03 (2160p x265 10bit S95 Team).mkv',
            6000,
          ),
        ])?.id,
        1,
      );
      expect(
        originalMainFile(work, compact, [
          const OriginalFile(
            1,
            'North Road Season 2 (2160p BD x265 10bit S86 Team)/$name',
            6000,
          ),
        ]),
        isNull,
      );
      expect(
        originalMainFile(work, compact, [
          const OriginalFile(
            1,
            'North Road Season 1 (2160p x265 10bit S95 E12)/$name',
            6000,
          ),
        ]),
        isNull,
      );
      expect(
        work.matchRelease('North Road S01E02 (2160p x265 S02E03)'),
        isNull,
      );
      expect(
        work.matchRelease('North Road S01E02 S02 (2160p x265 10bit S95 Team)'),
        isNull,
      );
      OriginalEdition edition(
        String hash,
        int seeds,
        int size, {
        bool pack = false,
      }) => OriginalEdition(
        hash: hash,
        name: 'North Road S01E02 2160p CHS',
        seeds: seeds,
        size: size,
        pack: pack,
        magnet: '',
      );
      final primary = edition('large', 55, 10 << 30),
          heavy = edition('otherLarge', 54, 9 << 30),
          season = edition('pack', 55, 1 << 30, pack: true);
      final matches = OriginalMatches(work, [primary, heavy, season, compact]);
      expect(
        CinemaOriginalEngine().alternate((
          matches: matches,
          edition: primary,
        ))?.edition,
        same(compact),
      );
    },
  );
  test('a late but readable node still gets a bounded first frame window', () {
    const remaining = Duration(milliseconds: 1600),
        limit = Duration(seconds: 22);
    expect(originalStartupTimeout(remaining, limit), remaining);
    expect(
      originalStartupTimeout(remaining, limit, decoding: true),
      const Duration(milliseconds: 11600),
    );
    expect(
      originalStartupTimeout(
        const Duration(seconds: -11),
        limit,
        decoding: true,
      ),
      Duration.zero,
    );
  });
  test(
    'unresponsive indexes release the waiting player at its remaining deadline',
    () async {
      final lookup = OriginalLookup();
      var calls = 0;
      expect(
        await lookup.nextAvailable<Object>((matches) {
          calls++;
          return null;
        }, budget: const Duration(milliseconds: 15)),
        isNull,
      );
      expect(calls, 1);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      lookup.notifyListeners();
      expect(calls, 1);
      lookup.dispose();
    },
  );
  test(
    'a slow indexed seed loses to a readable episode range and releases its lease',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final slow = Completer<void>();
      server.listen((r) async {
        if (r.uri.path == '/slow') await slow.future;
        try {
          expect(r.headers.value('range'), 'bytes=0-65535');
          r.response
            ..statusCode = 206
            ..headers.set('Content-Range', 'bytes 0-65535/65536')
            ..add(List.filled(65536, 7));
          await r.response.close();
        } on IOException {
          /* lost race */
        }
      });
      final engine = _RangeEngine(Uri.parse('http://127.0.0.1:${server.port}'));
      final work = OriginalWork(
        names: ['Show'],
        years: {'2016'},
        season: 1,
        episode: 1,
      );
      final a = _edition('slow', 88), b = _edition('fast', 3);
      final matches = OriginalMatches(work, [a, b]);
      try {
        final winner = await engine.openPlayable(
          (matches: matches, edition: a),
          alternate: (matches: matches, edition: b),
          cancel: CancelToken(),
          hedge: const Duration(milliseconds: 30),
          budget: const Duration(seconds: 2),
        );
        expect(winner.selection.edition, same(b));
        await winner.stream.close();
        slow.complete();
        for (var i = 0; i < 30 && engine.closed.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(engine.closed, unorderedEquals(['slow', 'fast']));
      } finally {
        if (!slow.isCompleted) slow.complete();
        await server.close(force: true);
      }
    },
  );
  test(
    'only an edition delivering playback bytes can finish its index inside the grace period',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final engine = _RangeEngine(Uri.parse('http://127.0.0.1:${server.port}'));
      final work = OriginalWork(names: ['River'], years: {'2020'});
      final gates = <String, Completer<void>>{};
      server.listen((r) async {
        try {
          final key = r.uri.path.substring(1);
          r.response
            ..statusCode = 206
            ..headers.set('Content-Range', 'bytes 0-65535/65536');
          if (key == 'moving') {
            r.response.add(Uint8List(32768));
            await r.response.flush();
          }
          await gates[key]!.future;
          r.response.add(Uint8List(key == 'moving' ? 32768 : 65536));
          await r.response.close();
        } on IOException {}
      });
      try {
        for (final hash in ['moving', 'stalled']) {
          final e = _edition(hash, 8);
          gates[hash] = Completer<void>();
          final opens = engine.openPlayable(
            (matches: OriginalMatches(work, [e]), edition: e),
            budget: const Duration(milliseconds: 180),
            progressGrace: const Duration(milliseconds: 550),
            cancel: CancelToken(),
          );
          final check = hash == 'moving'
              ? opens.then((r) => r.stream.close())
              : expectLater(opens, throwsA(isA<OriginalReadDeadline>()));
          await Future<void>.delayed(const Duration(milliseconds: 310));
          gates[hash]!.complete();
          await check;
        }
      } finally {
        for (final g in gates.values) {
          if (!g.isCompleted) g.complete();
        }
        await server.close(force: true);
      }
    },
  );

  test(
    'an incompatible original does not wait for a stalled video body',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final finish = Completer<void>();
      server.listen((r) async {
        r.response
          ..statusCode = 206
          ..headers.set('Content-Range', 'bytes 0-65535/65536')
          ..add(
            Uint8List(
              24576,
            )..setAll(0, metadataMp4(width: 3840, height: 2160, codec: 'hvc1')),
          );
        await r.response.flush();
        await finish.future;
        await r.response.close();
      });
      final engine = _RangeEngine(Uri.parse('http://127.0.0.1:${server.port}'));
      final a = _edition('unlabelled', 82), b = _edition('other', 1);
      final matches = OriginalMatches(
        OriginalWork(names: ['Film'], years: {'2020'}),
        [a, b],
      );
      bool supported(CinemaVideoMetadata v) => v.codec != 'HEVC';
      try {
        await expectLater(
          engine.openPlayable(
            (matches: matches, edition: a),
            cancel: CancelToken(),
            measurePayload: true,
            budget: const Duration(seconds: 2),
            acceptsVideo: supported,
          ),
          throwsA(
            isA<OriginalVideoRejected>().having(
              (e) => e.diagnostic,
              'safe reason',
              'reason=unsupported-format codec=HEVC size=3840x2160',
            ),
          ),
        );
        expect(
          engine.preferred(matches, acceptsMeasured: supported)?.edition,
          same(b),
        );
        expect(
          engine.alternate((
            matches: matches,
            edition: b,
          ), acceptsMeasured: supported),
          isNull,
        );
        expect(
          engine.preferred(matches, acceptsMeasured: (_) => true)?.edition,
          same(a),
        );
        // The engine releases the rejected lease in its asynchronous finally.
        await Future<void>.delayed(Duration.zero);
        expect(engine.closed, [a.hash]);
      } finally {
        finish.complete();
        await server.close(force: true);
      }
    },
  );

  test('format diagnostics never record untrusted codec strings', () {
    const reject = OriginalVideoRejected(
      CinemaVideoMetadata(1920, 1080, 'private-sample'),
    );
    expect(reject.diagnostic, 'reason=below-uhd codec=unknown size=1920x1080');
  });

  test(
    'the measured codec rejects an unlabelled HEVC edition before opening the decoder',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final data = Uint8List(65536)
          ..setAll(
            0,
            metadataMp4(
              width: 3840,
              height: 2160,
              codec: r.uri.path == '/opaque' ? 'hvc1' : 'avc1',
            ),
          );
        r.response
          ..statusCode = 206
          ..headers.set('Content-Range', 'bytes 0-65535/65536')
          ..add(data);
        await r.response.close();
      });
      final engine = _RangeEngine(Uri.parse('http://127.0.0.1:${server.port}'));
      final tv = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {
          'decoderCapabilities': [
            {'codec': 'AVC', 'maxWidth': 3840, 'maxHeight': 2160},
          ],
        },
      );
      await tv.refresh();
      final a = _edition('opaque', 85), b = _edition('fallback', 4);
      final matches = OriginalMatches(
        OriginalWork(names: ['Film'], years: {'2020'}),
        [a, b],
      );
      final rejected = <String>[];
      try {
        final winner = await engine.openPlayable(
          (matches: matches, edition: a),
          alternate: (matches: matches, edition: b),
          cancel: CancelToken(),
          acceptsVideo: tv.supportsOriginalVideo,
          onFailure: (s) => rejected.add(s.edition.hash),
        );
        expect(rejected, [a.hash]);
        expect(engine.measured(matches, a)?.codec, 'HEVC');
        expect(engine.measured(matches, b)?.codec, 'H.264');
        expect(winner.selection.edition, same(b));
        await winner.stream.close();
      } finally {
        await server.close(force: true);
      }
    },
  );
  test(
    'old television hardware skips AV1 and DV-only but accepts a HEVC HDR10 hybrid',
    () async {
      final tv = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {
          'decoderCapabilities': [
            {'codec': 'HEVC', 'maxWidth': 3840, 'maxHeight': 2160},
          ],
          'displayCapabilities': {
            'known': true,
            'dolbyVision': false,
            'hdr10': true,
          },
        },
      );
      await tv.refresh();
      OriginalEdition format(String text) => OriginalEdition(
        hash: text,
        name: 'Season S01 2160p $text',
        size: 1,
        seeds: 12,
        pack: true,
        magnet: '',
      );
      final av1 = format('AV1 CHS'),
          dv = format('HEVC Dolby Vision Profile 5'),
          hevc = format('HEVC DV HDR10');
      final work = OriginalMatches(
        OriginalWork(names: ['Show'], years: {'2016'}, season: 1, episode: 1),
        [dv, av1, hevc],
      );
      expect(
        CinemaOriginalEngine()
            .preferred(work, compatibility: tv.originalCompatibility)
            ?.edition,
        same(hevc),
      );
      expect(tv.originalCompatibility(av1), -1);
      expect(
        CinemaOriginalEngine()
            .preferred(
              work,
              preferredHash: dv.hash,
              compatibility: tv.originalCompatibility,
            )
            ?.edition,
        same(dv),
      );
    },
  );
  test(
    '4K selection uses subtitle evidence then seed count and respects an explicit choice',
    () {
      final engine = CinemaOriginalEngine();
      final low = _edition('few', 4, chinese: true);
      final high = _edition('many', 90, chinese: true);
      final unknown = _edition('unlabelled', 600);
      final matches = OriginalMatches(
        OriginalWork(names: ['Open Film'], years: {'2025'}),
        [unknown, low, high],
      );
      expect(engine.preferred(matches)?.edition, same(high));
      expect(
        engine.preferred(matches, excluding: {'many'})?.edition,
        same(low),
      );
      expect(
        engine.preferred(matches, preferredHash: 'unlabelled')?.edition,
        same(unknown),
      );
      expect(
        engine.preferred(matches, excluding: {'many', 'few'})?.edition,
        same(unknown),
      );
    },
  );

  test(
    'an edition confirmed below 4K is excluded on reopening the same episode',
    () {
      final engine = CinemaOriginalEngine();
      final wrong = _edition('not-4k', 1000, chinese: true);
      final next = _edition('real-4k', 12, chinese: true);
      final matches = OriginalMatches(
        OriginalWork(
          names: ['Open Series'],
          years: {'2025'},
          season: 1,
          episode: 2,
        ),
        [wrong, next],
      );
      engine.record(
        matches,
        wrong,
        const CinemaVideoMetadata(1920, 1080, 'h264'),
      );
      expect(
        engine.preferred(matches, preferredHash: wrong.hash)?.edition,
        same(next),
      );
      expect(engine.preferred(matches, excluding: {next.hash}), isNull);
    },
  );
}
