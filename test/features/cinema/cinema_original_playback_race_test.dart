import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_playback_race.dart';

class _WarmupFixture {
  _WarmupFixture(this.available);

  final List<String> available;
  final started = <String, CancelToken>{};
  final pending = <String, Completer<OriginalStream>>{};
  final closed = <String>[];
  final failed = <String>[];
  int backups = 0;

  OriginalSelection _selection(String hash) {
    final edition = OriginalEdition(
      hash: hash,
      name: 'Film 2020 2160p',
      size: 50 << 20,
      seeds: 20,
      pack: false,
      magnet: '',
    );
    return (
      matches: OriginalMatches(OriginalWork(names: ['Film'], years: {'2020'}), [
        edition,
      ]),
      edition: edition,
    );
  }

  OriginalPlaybackRace race({
    bool exclusive = false,
    String? alternate,
    bool compare = false,
  }) => OriginalPlaybackRace(
    first: _selection(available.first),
    alternate: alternate != null ? _selection(alternate) : null,
    firstExclusive: exclusive,
    hedgeDelay: compare ? Duration.zero : const Duration(seconds: 2),
    comparisonWindow: compare
        ? const Duration(milliseconds: 550)
        : Duration.zero,
    nextCandidate: (attempted) {
      final next = available
          .where((hash) => !attempted.contains(hash))
          .firstOrNull;
      return next == null ? null : _selection(next);
    },
    prepare: (selection, token) {
      final hash = selection.edition.hash;
      if (started.containsKey(hash)) {
        throw StateError('Started the same version twice: $hash');
      }
      started[hash] = token;
      return (pending[hash] = Completer<OriginalStream>()).future;
    },
    onBackupReady: () => backups++,
    onFailure: (selection, _) => failed.add(selection.edition.hash),
  );

  void succeed(String hash, {OriginalStartupEvidence? sample}) {
    pending
        .remove(hash)!
        .complete(
          OriginalStream(
            Uri.parse('http://127.0.0.1/$hash'),
            const {},
            const OriginalFile(1, 'Film.mkv', 65536),
            () async => closed.add(hash),
            startup: sample,
          ),
        );
  }

  void fail(String hash) {
    pending.remove(hash)!.completeError(FormatException('Unavailable $hash'));
  }
}

void main() {
  testWidgets(
    'a stalled primary can yield its decoder and recover the identical byte lease once',
    (tester) async {
      final fixture = _WarmupFixture(['primary', 'standby']);
      final race = fixture.race(compare: true);
      final first = race.take();
      fixture.succeed('primary');
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump(const Duration(milliseconds: 550));
      final primary = (await first)!;
      fixture.succeed(
        'standby',
        sample: (
          confirmed4K: true,
          mediaBytes: 1 << 20,
          readTime: const Duration(milliseconds: 200),
          readyTime: const Duration(seconds: 1),
          mediaMbps: 12,
        ),
      );
      await tester.pump();
      expect(race.hasSustainableBackup, isTrue);
      expect(race.keepForRetry(primary), isTrue);
      final standby = (await race.take())!;
      expect(standby.selection.edition.hash, 'standby');
      expect(fixture.closed, isEmpty);
      await standby.stream.close();
      final recovered = (await race.take())!;
      expect(identical(recovered.stream, primary.stream), isTrue);
      expect(race.keepForRetry(recovered), isFalse);
      await recovered.stream.close();
      expect(await race.take(), isNull);
      race.close();
      expect(fixture.closed, ['standby', 'primary']);
    },
  );

  testWidgets(
    'slightly later 4K with sustained headroom beats the early dribble',
    (tester) async {
      final fixture = _WarmupFixture(['header-first', 'media-fast']);
      final race = fixture.race(compare: true);
      final result = race.take();
      expect(fixture.started.keys, ['header-first', 'media-fast']);
      fixture.succeed(
        'header-first',
        sample: (
          confirmed4K: true,
          mediaBytes: 128 << 10,
          readTime: const Duration(milliseconds: 700),
          readyTime: const Duration(milliseconds: 900),
          mediaMbps: 12,
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      fixture.succeed(
        'media-fast',
        sample: (
          confirmed4K: true,
          mediaBytes: 768 << 10,
          readTime: const Duration(milliseconds: 210),
          readyTime: const Duration(milliseconds: 1100),
          mediaMbps: 12,
        ),
      );
      await tester.pump();
      final best = (await result)!;
      expect(best.selection.edition.hash, 'media-fast');
      expect(race.hasPreparedBackup, isTrue);
      race.close();
      await best.stream.close();
    },
  );

  testWidgets(
    'slow standby never holds the first original past comparison window',
    (tester) async {
      final fixture = _WarmupFixture(['ready', 'stalled']);
      final race = fixture.race(compare: true);
      var done = false;
      final choice = race.take().then((selection) {
        done = true;
        return selection;
      });
      fixture.succeed('ready');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 549));
      expect(done, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      final selected = (await choice)!;
      expect(selected.selection.edition.hash, 'ready');
      expect(fixture.started['stalled']!.isCancelled, isFalse);
      race.close();
      fixture.fail('stalled');
      await selected.stream.close();
    },
  );

  testWidgets('keeps a ready backup until the caller confirms first frame', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['primary', 'backup', 'later']);
    final race = fixture.race();
    final result = race.take();

    fixture.succeed('primary');
    await tester.pump();
    final selected = (await result)!;
    expect(selected.selection.edition.hash, 'primary');
    expect(fixture.started.keys, ['primary']);

    await tester.pump(const Duration(seconds: 2));
    expect(fixture.started.keys, ['primary', 'backup']);
    fixture.succeed('backup');
    await tester.pump();

    expect(fixture.closed, isEmpty);
    expect(race.hasPreparedBackup, isTrue);
    expect(fixture.backups, 1);
    expect(fixture.started.keys, ['primary', 'backup']);

    race.close();
    race.close();
    await tester.pump();
    expect(fixture.closed, ['backup']);
    expect(race.hasPreparedBackup, isFalse);

    await selected.stream.close();
    expect(fixture.closed, ['backup', 'primary']);
  });

  testWidgets('transfers the warmed backup after the current decoder stalls', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['primary', 'later', 'backup']);
    final race = fixture.race(alternate: 'backup');
    final first = race.take();
    await tester.pump(const Duration(seconds: 2));
    expect(fixture.started.keys, ['primary', 'backup']);

    fixture.succeed('primary');
    fixture.succeed('backup');
    await tester.pump();
    final selected = (await first)!;
    expect(selected.selection.edition.hash, 'primary');
    expect(race.hasPreparedBackup, isTrue);
    await selected.stream.close();

    final next = (await race.take())!;
    expect(next.selection.edition.hash, 'backup');
    expect(fixture.started.keys, ['primary', 'backup', 'later']);
    expect(fixture.closed, ['primary']);
    expect(fixture.started['backup']!.isCancelled, isFalse);

    race.close();
    expect(fixture.started['later']!.isCancelled, isTrue);
    await next.stream.close();
    expect(fixture.closed, ['primary', 'backup']);
  });

  testWidgets('a fast backup can play while the slower first candidate warms', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['primary', 'backup']);
    final race = fixture.race();
    final first = race.take();
    await tester.pump(const Duration(seconds: 2));
    fixture.succeed('backup');
    await tester.pump();

    final selected = (await first)!;
    expect(selected.selection.edition.hash, 'backup');
    expect(fixture.started['primary']!.isCancelled, isFalse);
    await selected.stream.close();
    final second = race.take();
    fixture.succeed('primary');
    await tester.pump();
    final next = (await second)!;
    expect(next.selection.edition.hash, 'primary');
    expect(fixture.started.keys, ['primary', 'backup']);
    race.close();
    await next.stream.close();
  });

  testWidgets('manual first choice is exclusive until handed to the decoder', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['manual', 'backup', 'later']);
    final race = fixture.race(exclusive: true);
    final first = race.take();
    await tester.pump(const Duration(seconds: 3));
    expect(fixture.started.keys, ['manual']);

    fixture.succeed('manual');
    await tester.pump();
    final selected = (await first)!;
    expect(selected.selection.edition.hash, 'manual');
    expect(fixture.started.keys, ['manual', 'backup']);
    fixture.succeed('backup');
    await tester.pump();
    expect(race.hasPreparedBackup, isTrue);
    expect(fixture.closed, isEmpty);

    race.close();
    await selected.stream.close();
    expect(fixture.closed, ['backup', 'manual']);
  });

  testWidgets('manual first preparation failure starts standbys', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['manual', 'backup', 'later']);
    final race = fixture.race(exclusive: true);
    final first = race.take();
    await tester.pump(const Duration(seconds: 3));
    expect(fixture.started.keys, ['manual']);

    fixture.fail('manual');
    await tester.pump();
    expect(fixture.failed, ['manual']);
    expect(fixture.started.keys, ['manual', 'backup', 'later']);
    fixture.succeed('backup');
    await tester.pump();

    final selected = (await first)!;
    expect(selected.selection.edition.hash, 'backup');
    race.close();
    await selected.stream.close();
  });

  testWidgets('can use a late matching result after earlier versions fail', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['primary']);
    final race = fixture.race();
    final initial = race.take();
    fixture.fail('primary');
    await tester.pump();
    expect(await initial, isNull);
    expect(race.lastFailure, isA<FormatException>());
    expect(race.attempted, {'primary'});

    fixture.available.add('late');
    race.refreshCandidates();
    expect(fixture.started.keys, ['primary']);
    final late = race.take();
    fixture.succeed('late');
    await tester.pump();

    final selection = (await late)!;
    expect(selection.selection.edition.hash, 'late');
    expect(race.attempted, {'primary', 'late'});
    race.close();
    await selection.stream.close();
  });

  testWidgets('later versions keep their own time after initial timeouts', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['primary', 'backup', 'third']);
    final race = fixture.race();
    final result = race.take();
    await tester.pump(const Duration(seconds: 25));
    fixture.fail('primary');
    await tester.pump();
    expect(fixture.started.keys, ['primary', 'backup', 'third']);
    await tester.pump(const Duration(seconds: 2));
    fixture.fail('backup');
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(fixture.started['third']!.isCancelled, isFalse);
    fixture.succeed('third');
    await tester.pump();

    final selection = (await result)!;
    expect(selection.selection.edition.hash, 'third');
    expect(fixture.failed, ['primary', 'backup']);
    race.close();
    await selection.stream.close();
  });

  testWidgets('closing a race releases a stream that arrives after cancel', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['primary', 'backup']);
    final race = fixture.race();
    final result = race.take();
    await tester.pump(const Duration(seconds: 2));
    final tokens = fixture.started.values.toList();

    race.close();
    expect(await result, isNull);
    expect(tokens.every((token) => token.isCancelled), isTrue);
    fixture.succeed('primary');
    fixture.fail('backup');
    await tester.pump();
    expect(fixture.closed, ['primary']);
    expect(fixture.failed, isEmpty);
    expect(await race.take(), isNull);
  });
}
