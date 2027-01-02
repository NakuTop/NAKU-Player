import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_timeline_preview.dart';

class _Decoder implements CinemaPreviewDecoder {
  final calls = <Duration>[];
  int closes = 0;
  Future<Uint8List?> Function(bool Function())? intercept;
  @override
  Future<void> dispose() async {
    ++closes;
  }

  @override
  Future<Uint8List?> render(
    CinemaPreviewMedia source,
    bool Function() wanted,
  ) async {
    expect(closes, 0);
    calls.add(source.offset);
    if (intercept case final run?) return run(wanted);
    return Uint8List.fromList([source.offset.inSeconds]);
  }
}

CinemaPreviewMedia _local(Duration at) =>
    (url: Uri.file('/tmp/demo.mkv'), offset: at, hlsSegment: false);
const _localCache =
    'http://127.0.0.1:8123/abcdefghijklmnopqrstuvwx/preview.mkv';
bool _yes() => true;
Duration _at(int seconds) => Duration(seconds: seconds);
Future<Uint8List?> _frame(CinemaTimelineFrames frames, int second) =>
    frames.frame(_at(second), stillInterested: _yes);

void main() {
  test(
    'hiding the window retires the decoder but reuses a cached hover',
    () async {
      final decoder = _Decoder();
      final frames = CinemaTimelineFrames(
        (at) async => _local(at),
        createDecoder: (_) => decoder,
      );
      addTearDown(frames.close);
      expect(await _frame(frames, 12), [12]);
      frames.suspend();
      expect(decoder.closes, 1);
      expect(await _frame(frames, 13), [12]);
      expect(decoder.calls, [_at(12)]);
      frames.trim();
      expect(frames.cached(_at(13)), isNull);
    },
  );

  testWidgets(
    'hover burst shares a decoder, then idle eviction keeps just JPEGs',
    (tester) async {
      final sessions = <_Decoder>[];
      final frames = CinemaTimelineFrames(
        (at) async => _local(at),
        createDecoder: (_) {
          final decoder = _Decoder();
          sessions.add(decoder);
          return decoder;
        },
      );
      addTearDown(frames.close);
      await Future.wait([
        _frame(frames, 4),
        _frame(frames, 5),
        _frame(frames, 8),
      ]);
      expect(sessions.single.calls, [_at(4), _at(8)]);
      await tester.pump(const Duration(milliseconds: 2900));
      await _frame(frames, 12);
      expect(sessions.single.closes, 0);
      await tester.pump(_at(3));
      expect(sessions.single.closes, 1);
      expect(await _frame(frames, 13), [12]);
      expect(sessions, hasLength(1));
      await _frame(frames, 16);
      expect(sessions, hasLength(2));
      frames.limit(1);
      expect(frames.cached(_at(12)), isNull);
      frames.close();
      expect(sessions.last.closes, 1);
      expect(await _frame(frames, 16), isNull);
    },
  );

  test(
    'a cancelled hover cannot publish a thumbnail or suppress a retry',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var interested = true;
      final first = _Decoder()
        ..intercept = (wanted) async {
          started.complete();
          await release.future;
          expect(wanted(), isFalse);
          return Uint8List.fromList([99]);
        };
      final second = _Decoder();
      final queue = [first, second];
      final frames = CinemaTimelineFrames(
        (at) async => _local(at),
        createDecoder: (_) => queue.removeAt(0),
      );
      addTearDown(frames.close);
      final stale = frames.frame(_at(4), stillInterested: () => interested);
      await started.future;
      interested = false;
      final current = _frame(frames, 4);
      release.complete();
      expect(await stale, isNull);
      expect(await current, [4]);
      expect(first.closes, 1);
      expect(frames.cached(_at(4)), [4]);
    },
  );

  test(
    'memory pressure releases an active decoder, invalidates queue and revokes fill',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      bool Function()? permission;
      final decoder = _Decoder()
        ..intercept = (wanted) async {
          started.complete();
          await release.future;
          return Uint8List.fromList([1]);
        };
      final frames = CinemaTimelineFrames(
        (at) async =>
            (url: Uri.parse(_localCache), offset: at, hlsSegment: false),
        createDecoder: (_) => decoder,
        permit: (value) => permission = value,
      );
      final active = _frame(frames, 5);
      final queued = _frame(frames, 7);
      await started.future;
      expect(permission!(), isTrue);
      frames.trim();
      expect(permission!(), isFalse);
      expect(decoder.closes, 1);
      release.complete();
      expect(await active, isNull);
      expect(await queued, isNull);
      expect(permission, isNull);
      expect(frames.cached(_at(5)), isNull);
      frames.close();
      expect(decoder.closes, 1);
    },
  );

  test(
    'transport modes remain isolated and upstream URLs never reach decoder',
    () async {
      final sessions = <_Decoder>[];
      final urls = [
        'file:///a.ts',
        'file:///b.ts',
        'file:///other.mkv',
        _localCache,
        _localCache.replaceAll('mkv', 'mp4'),
        'https://example.org/movie.mp4',
        '$_localCache?bad=1',
        _localCache.replaceAll('127.0.0.1', 'localhost'),
        _localCache,
      ];
      final frames = CinemaTimelineFrames(
        (at) async {
          final i = at.inSeconds ~/ 2;
          return (
            url: Uri.parse(urls[i]),
            offset: at,
            hlsSegment: i < 2 || i == 8,
          );
        },
        createDecoder: (_) {
          if (sessions.isNotEmpty) expect(sessions.last.closes, 1);
          final decoder = _Decoder();
          sessions.add(decoder);
          return decoder;
        },
      );
      addTearDown(frames.close);
      for (var i = 0; i < urls.length; i++) {
        expect(await _frame(frames, 2 * i), i < 5 ? [2 * i] : isNull);
      }
      expect(sessions, hasLength(4));
      expect(sessions.first.calls, [_at(0), _at(2)]);
      frames.close();
      expect(sessions.map((d) => d.closes), everyElement(1));
    },
  );

  testWidgets(
    'time text follows the pointer immediately while fast movement coalesces',
    (tester) async {
      final resolved = <Duration>[];
      final frames = CinemaTimelineFrames((at) async {
        resolved.add(at);
        return null;
      });
      addTearDown(frames.close);
      Widget preview(int seconds) => Directionality(
        textDirection: TextDirection.ltr,
        child: CinemaTimelinePreview(
          time: _at(seconds),
          label: '00:0$seconds',
          frames: frames,
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pumpWidget(preview(i));
        expect(find.text('00:0$i'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(resolved, isEmpty);
      await tester.pump(const Duration(milliseconds: 110));
      expect(resolved, [_at(4)]);
      await tester.pumpWidget(preview(8));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(_at(1));
      expect(resolved, [_at(4)]);
    },
  );
}
