import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

const _base = 10; // Empty EBML header + Segment with a one-byte unknown size.
const _index = 0x1c53bb6b;
const _length = 2000000;

List<int> _uint(int value) => [
  for (var i = ((value.bitLength - 1) ~/ 8); i >= 0; i--)
    (value >> (8 * i)) & 255,
];

List<int> _element(int id, List<int> bytes) => [
  ..._uint(id),
  if (bytes.length < 127)
    0x80 | bytes.length
  else if (bytes.length < 16383)
    ..._uint(0x4000 | bytes.length)
  else
    ..._uint(0x200000 | bytes.length),
  ...bytes,
];

List<int> _field(int id, int value) => _element(id, _uint(value));
List<int> _track(int id, int type) =>
    _element(0xae, [..._field(0xd7, id), ..._field(0x83, type)]);
List<int> _seek(int offset) =>
    _element(0x4dbb, [..._field(0x53ab, _index), ..._field(0x53ac, offset)]);

Uint8List _prefix({
  int? scale,
  int indexOffset = 1700,
  List<int> moreSeeks = const [],
  List<int>? tracks,
  List<int> segmentSize = const [0xff],
  List<int> suffix = const [],
}) => Uint8List.fromList([
  ..._element(0x1a45dfa3, []),
  ..._uint(0x18538067),
  ...segmentSize,
  ..._element(0x114d9b74, [..._seek(indexOffset), ...moreSeeks]),
  ..._element(0x1549a966, [if (scale != null) ..._field(0x2ad7b1, scale)]),
  ..._element(0x1654ae6b, tracks ?? [..._track(1, 2), ..._track(3, 1)]),
  ...suffix,
]);

List<int> _position(int track, int relative) => _element(0xb7, [
  ..._field(0xf7, track),
  ..._field(0xf1, relative),
  ..._field(0xf0, 61), // CueRelativePosition must not be added to Cluster.
]);
List<int> _point(int ticks, int offset, {int track = 3}) =>
    _element(0xbb, [..._field(0xb3, ticks), ..._position(track, offset)]);
Uint8List _cues(List<int> bytes) => Uint8List.fromList(_element(_index, bytes));

class _MkvEngine extends CinemaOriginalEngine {
  _MkvEngine(this.origin);
  final Uri origin;
  @override
  Future<OriginalStream> open(
    OriginalMatches matches,
    OriginalEdition edition, {
    required CancelToken cancel,
    Duration budget = const Duration(seconds: 15),
    void Function()? onMetadataRequested,
  }) async => OriginalStream(
    origin,
    const {},
    const OriginalFile(1, 'sample.mkv', _length),
    () async {},
  );
}

void main() {
  for (final mode in [
    'resume',
    'slow TV cues',
    'TV reads target',
    'start',
    'bad index',
    'wrong marker',
    'timeout',
  ]) {
    test(
      'MKV startup view keeps file offsets and reuses warm reads: $mode',
      () async {
        final tv = mode == 'slow TV cues' || mode == 'TV reads target';
        final wasTV = NakuDevice.isTV;
        NakuDevice.isTV = tv;
        addTearDown(() => NakuDevice.isTV = wasTV);
        const cluster = 900000, cue = 1800000;
        final head = _prefix(
          indexOffset: cue - _base,
          tracks: _element(0xae, [
            ..._field(0xd7, 3),
            ..._field(0x83, 1),
            ..._element(0xe0, [..._field(0xb0, 3840), ..._field(0xba, 2160)]),
          ]),
          suffix: [..._uint(0x1f43b675), 0xff],
        );
        final file = Uint8List(_length)..setAll(0, head);
        if (mode != 'bad index') {
          file.setAll(cue, _cues(_point(5000, cluster - _base)));
        }
        if (mode != 'wrong marker') {
          file.setAll(cluster, [..._uint(0x1f43b675), 0xff, 0x98]);
        }
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final gate = Completer<void>();
        final starts = <int>[];
        origin.listen((request) async {
          final range = request.headers.value(HttpHeaders.rangeHeader)!;
          final parts = range.substring(6).split('-').map(int.parse);
          final a = parts.first, b = parts.last;
          starts.add(a);
          if (mode == 'slow TV cues' && a == cue) {
            await Future<void>.delayed(const Duration(milliseconds: 1080));
          }
          if (mode == 'timeout' && a == cluster) await gate.future;
          try {
            request.response
              ..statusCode = HttpStatus.partialContent
              ..headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $a-$b/$_length',
              )
              ..contentLength = b - a + 1
              ..add(Uint8List.sublistView(file, a, b + 1));
            await request.response.close();
          } on IOException {
            // The player may abandon an optional prefetch.
          }
        });
        addTearDown(() async {
          gate.complete();
          await origin.close(force: true);
        });
        final engine = _MkvEngine(
          Uri.parse('http://127.0.0.1:${origin.port}/sample.mkv'),
        );
        final edition = OriginalEdition(
          hash: 'b' * 40,
          name: 'test',
          size: _length,
          seeds: 2,
          pack: false,
          magnet: '',
        );
        final work = OriginalWork(names: ['Test'], years: {'2025'});
        final result = await engine
            .openPlayable(
              (matches: OriginalMatches(work, [edition]), edition: edition),
              resumeAt: mode == 'start'
                  ? Duration.zero
                  : const Duration(seconds: 6),
              measurePayload: true,
              budget: const Duration(seconds: 5),
              cancel: CancelToken(),
            )
            .timeout(const Duration(seconds: 3));
        addTearDown(result.stream.close);
        expect(result.stream.startup!.mediaBytes, greaterThan(0));
        expect(result.stream.startup!.confirmed4K, isTrue);
        if (tv) {
          expect(starts.where((a) => a == cue), hasLength(1));
          expect(starts, contains(cluster), reason: 'measure the resume point');
          expect(starts.where((a) => a > 0 && a < cluster), isEmpty);
          expect(starts, isNot(contains(cluster + (64 << 10))),
              reason: 'the validation bytes must be part of the same read');
          final client = HttpClient()..findProxy = (_) => 'DIRECT';
          addTearDown(() => client.close(force: true));
          final request = await client.getUrl(result.stream.url);
          request.headers.set('Range', 'bytes=$cluster-${cluster+65535}');
          final response = await request.close();
          expect(await response.fold<List<int>>([], (a,b)=>a..addAll(b)),
              file.sublist(cluster,cluster+65536));
          expect(starts.where((a) => a == cluster), hasLength(1));
          return;
        }
        if (mode != 'resume') {
          if (mode == 'bad index' || mode == 'start') {
            expect(starts, isNot(contains(cluster)));
          } else {
            expect(starts, contains(cluster));
          }
          expect(starts.any((a) => a > 0 && a < cluster), isTrue);
          return;
        }
        expect(starts, contains(cluster + (64 << 10)));
        expect(starts.where((a) => a == cue), hasLength(1));
        final cached = List.of(starts);
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        addTearDown(() => client.close(force: true));
        for (final offset in [0, cluster, cue]) {
          final request = await client.getUrl(result.stream.url);
          request.headers.set(
            HttpHeaders.rangeHeader,
            'bytes=$offset-${offset + 7}',
          );
          final response = await request.close();
          expect(
            response.headers.value(HttpHeaders.contentRangeHeader),
            'bytes $offset-${offset + 7}/$_length',
          );
          expect(
            await response.fold<List<int>>([], (a, b) => a..addAll(b)),
            file.sublist(offset, offset + 8),
          );
        }
        expect(starts, cached);
      },
    );
  }

  final prefix = _prefix();
  final table = _cues([
    ..._point(0, 200),
    ..._element(0xbb, [
      ..._position(1, 290),
      ..._position(3, 400),
      ..._field(0xb3, 2000),
    ]),
    ..._point(2050, 450, track: 1),
    ..._point(4000, 800),
  ]);

  test(
    'Cues use Segment-relative offsets and an exclusive 512 KiB read cap',
    () {
      const start = _base + 1700;
      expect(cinemaMkvCuesRange(prefix, _length), (
        start: start,
        end: start + 524288,
      ));
      expect(cinemaMkvCuesRange(prefix, 1800), (start: start, end: 1800));
      final bounded = _prefix(segmentSize: _uint(0x4000 | 1900));
      expect(cinemaMkvCuesRange(bounded, _length), (
        start: start + 1,
        end: _base + 1 + 1900,
      ));
      expect(cinemaMkvCuesRange(bounded, 1850), isNull);
      expect(cinemaMkvCuesRange(prefix, 1714), isNull);
      expect(cinemaMkvCuesRange(_prefix(indexOffset: 15), _length), isNull);
      expect(
        cinemaMkvCuesRange(_prefix(moreSeeks: _seek(1600)), _length),
        isNull,
      );
    },
  );

  test(
    'selects the nearest earlier video cue, not later audio or a block offset',
    () {
      final payload = Uint8List.fromList([...table, 0, 0, 255, ...table]);
      final saved = Uint8List.fromList(payload);
      for (final (ms, offset) in [
        (0, 200),
        (1999, 200),
        (2000, 400),
        (2051, 400),
        (6000, 800),
      ]) {
        expect(
          cinemaMkvResumeOffset(
            prefix,
            payload,
            _length,
            Duration(milliseconds: ms),
          ),
          _base + offset,
        );
      }
      expect(payload, saved);
      expect(
        cinemaMkvResumeOffset(
          prefix,
          _cues(_point(1, 150)),
          _length,
          Duration.zero,
        ),
        isNull,
      );
      expect(
        cinemaMkvResumeOffset(
          prefix,
          table,
          _length,
          const Duration(microseconds: -1),
        ),
        isNull,
      );
    },
  );

  test(
    'handles fractional milliseconds and positions beyond four GiB without rounding',
    () {
      const offset = (1 << 32) + 150;
      final header = _prefix(scale: 250001, indexOffset: offset + 1000);
      final data = _cues([..._point(0, 150), ..._point(4, offset)]);
      expect(
        cinemaMkvResumeOffset(
          header,
          data,
          offset + 2000,
          const Duration(microseconds: 1000),
        ),
        _base + 150,
      );
      expect(
        cinemaMkvResumeOffset(
          header,
          data,
          offset + 2000,
          const Duration(microseconds: 1001),
        ),
        _base + offset,
      );
      expect(
        cinemaMkvResumeOffset(_prefix(scale: 0), table, _length, Duration.zero),
        isNull,
      );
    },
  );

  test('a clipped index is usable only within completed cue coverage', () {
    final clipped = Uint8List.sublistView(table, 0, table.length - 1);
    expect(
      cinemaMkvResumeOffset(
        prefix,
        clipped,
        _length,
        const Duration(seconds: 1),
      ),
      _base + 200,
    );
    expect(
      cinemaMkvResumeOffset(
        prefix,
        clipped,
        _length,
        const Duration(seconds: 2),
      ),
      _base + 400,
    );
    expect(
      cinemaMkvResumeOffset(
        prefix,
        clipped,
        _length,
        const Duration(seconds: 5),
      ),
      isNull,
    );
    for (var cut = 0; cut < table.length; cut++) {
      expect(
        cinemaMkvResumeOffset(
          prefix,
          Uint8List.sublistView(table, 0, cut),
          _length,
          const Duration(seconds: 4),
        ),
        isNull,
      );
    }
    for (var cut = 0; cut < prefix.length; cut++) {
      expect(
        cinemaMkvResumeOffset(
          Uint8List.sublistView(prefix, 0, cut),
          table,
          _length,
          Duration.zero,
        ),
        isNull,
      );
    }
  });

  test('large tables stay bounded and can seek beyond 8192 points', () {
    final large = _cues([
      for (var i = 0; i <= 30000; i++) ..._point(i, 200 + i * 10),
    ]);
    expect(large.length, greaterThan(524288));
    final head = _prefix(indexOffset: 400000);
    expect(
      cinemaMkvResumeOffset(head, large, _length, const Duration(seconds: 9)),
      _base + 90200,
    );
    expect(
      cinemaMkvResumeOffset(head, large, _length, const Duration(seconds: 30)),
      isNull,
    );
  });

  test('a dependent frame is not an independent seek point', () {
    final data = _cues([
      ..._point(0, 200),
      ..._element(0xbb, [
        ..._field(0xb3, 1000),
        ..._element(0xb7, [
          ..._field(0xf7, 3),
          ..._field(0xf1, 400),
          ..._element(0xdb, _field(0x96, 0)),
        ]),
      ]),
    ]);
    expect(
      cinemaMkvResumeOffset(prefix, data, _length, const Duration(seconds: 1)),
      _base + 200,
    );
  });

  test(
    'rejects unknown sizes, conflicting tracks, ambiguous timing and invalid positions',
    () {
      for (final bad in [
        _prefix(tracks: _track(1, 2)),
        _prefix(tracks: [..._track(3, 1), ..._track(4, 1)]),
        _prefix(tracks: [..._track(3, 1), ..._track(3, 2)]),
        _prefix(indexOffset: 0x7fffffffffffffff),
        _prefix(segmentSize: [0]),
      ]) {
        expect(
          cinemaMkvResumeOffset(bad, table, _length, Duration.zero),
          isNull,
        );
      }
      for (final bad in [
        _cues(_point(0, 300, track: 1)),
        _cues(_point(0, 0)),
        _cues(_point(0, 1700)),
        _cues(_point(0, _length - _base - 4)),
        _cues(_point(0, 0x7fffffffffffffff)),
        _cues([..._point(0, 200), ..._point(0, 300)]),
        _cues(
          _element(0xbb, [
            ..._field(0xb3, 0),
            ..._position(3, 400),
            ..._position(3, 401),
          ]),
        ),
        _cues([0xbb, 0xff, ..._point(0, 200)]),
        _cues([..._point(0, 200), 0xbb, 0x81, 0x00]),
        Uint8List.fromList([..._uint(_index), 0xff, ..._point(0, 200)]),
        Uint8List.fromList([0, ...table]),
      ]) {
        expect(
          cinemaMkvResumeOffset(prefix, bad, _length, Duration.zero),
          isNull,
        );
      }
    },
  );

  test('does not accept a forged Cluster when the offset is visible', () {
    final head = Uint8List(300)..setAll(0, prefix);
    head.setAll(prefix.length, [..._uint(0x1f43b675), 0xff]);
    expect(cinemaMkvResumeOffset(head, table, _length, Duration.zero), isNull);
    head.setAll(_base + 200, [..._uint(0x1f43b675), 0xff]);
    expect(
      cinemaMkvResumeOffset(head, table, _length, Duration.zero),
      _base + 200,
    );
  });
}
