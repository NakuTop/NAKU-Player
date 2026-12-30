import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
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
    Duration? fallbackWindow,
    bool exclusive = false,
    String? alternate,
    bool compare = false,
    bool deferStandby = false,
    bool Function(String)? miniWaiting,
  }) => OriginalPlaybackRace(
    first: _selection(available.first),
    alternate: alternate != null ? _selection(alternate) : null,
    firstExclusive: exclusive,
    deferStandby: deferStandby,
    fallbackWindow: fallbackWindow,
    miniWaiting: miniWaiting,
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

const _starved = (
  confirmed4K: true,
  mediaBytes: 128 << 10,
  readTime: Duration(milliseconds: 700),
  readyTime: Duration(milliseconds: 900),
  mediaMbps: 12.0,
);

const _sustained = (
  confirmed4K: true,
  mediaBytes: 768 << 10,
  readTime: Duration(milliseconds: 210),
  readyTime: Duration(milliseconds: 1100),
  mediaMbps: 12.0,
);

const _burst = (
  confirmed4K: true,
  mediaBytes: 64 << 10,
  readTime: Duration(milliseconds: 1),
  readyTime: Duration(milliseconds: 200),
  mediaMbps: 12.0,
);

void main() {
  test('a real cloud stall can have a nonempty decoder buffer', () {
    for (final presented in [true, false]) {
      final monitor = CloudPlaybackWatch();
      bool sample(int s, {int? position, bool waiting = true, int? bytes}) =>
          monitor.stalled(
            now: Duration(seconds: s),
            position: Duration(seconds: position ?? 50),
            waiting: waiting,
            read: (
              bytes: bytes ?? s * 60000,
              idle: Duration.zero,
              requests: 1,
              pending: 1,
            ),
            requiredMbps: 26.69,
            firstFrame: presented,
          );
      final wait = presented ? 8 : 12;
      for (var s = 0; s < wait; s += 2) {
        expect(sample(s), isFalse);
      }
      expect(sample(wait), presented);
      if (!presented) expect(sample(wait + 1), isTrue);
      for (var s = 0; s < wait; s += 2) {
        expect(sample(s), isFalse);
      }
      // A burst just before timeout lets the decoder keep this candidate.
      expect(sample(wait, bytes: 6 << 20), isFalse);
      expect(sample(wait + 2, bytes: 6 << 20), isFalse);
      for (var s = 20; s < 50; s += 2) {
        expect(sample(s, position: s), isFalse);
      }
      for (var s = 50; s < 80; s += 2) {
        expect(sample(s, bytes: s * (4 << 20)), isFalse);
      }
      for (var s = 80; s < 100; s += 2) {
        expect(sample(s, waiting: s % 6 != 0), isFalse);
      }
      expect(sample(150), isFalse);
      expect(sample(160), isFalse);
      expect(sample(162, position: 20), isFalse);
    }
  });

  test(
    'only slow duplicates in the current cloud selection are bypassed',
    () async {
      final client = cloudClient();
      addTearDown(() => client.close(force: true));
      Future<OriginalEdition> file(
        String name,
        String tag, {
        bool fast = false,
      }) async {
        final service = Uri.https('example.org', '/');
        final id = Uri.parse('naku-cloud:$name');
        final grant = (url: service, length: 14000, version: name);
        final media = CloudMedia(
          id,
          service,
          grant.length,
          (_) async => grant,
          head: CloudHead.capture(grant, tag, [1, 2]),
          slowAt: fast ? null : DateTime.now(),
        );
        await CloudOrigin(media).takeHead(client, 2);
        return OriginalEdition.fromOnline(
          name,
          OriginalOnline(OriginalTransport.cloud, id, cloud: media),
          size: grant.length,
        );
      }

      final main = await file('main', '"a"');
      final twin = await file('mirror', '"a"');
      final different = await file('other', '"b"');
      final fast = await file('fast', '"a"', fast: true);
      final candidates = OriginalMatches(
        OriginalWork(names: ['Film'], years: {'2022'}),
        [twin, different, fast],
      );
      final known = CloudPlaybackMirrors();
      expect(known.skipped(candidates), isEmpty);
      known.remember(main);
      expect(known.skipped(candidates), [twin.hash]);
      known.clear();
      expect(known.skipped(candidates), isEmpty);
    },
  );

  testWidgets(
    'cloud fallback time starts after the manual attempt, never during decode',
    (tester) async {
      final fixture = _WarmupFixture(['manual', 'replacement', 'later']);
      final race = fixture.race(
        exclusive: true,
        fallbackWindow: const Duration(seconds: 10),
      );
      final first = race.take();
      await tester.pump(const Duration(seconds: 20));
      expect(race.closed, isFalse);
      fixture.succeed('manual', sample: _starved);
      await tester.pump();
      final selected = (await first)!;
      await tester.pump(const Duration(seconds: 30));
      expect(fixture.closed, isEmpty);
      expect(race.closed, isFalse);
      await selected.stream.close();
      final backup = race.take();
      await tester.pump(const Duration(seconds: 9));
      expect(race.closed, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(race.closed, isTrue);
      expect(await backup, isNull);
      expect(fixture.started['replacement']?.isCancelled, isTrue);
      expect(fixture.started['later']?.isCancelled, isTrue);
      fixture.succeed('later');
      await tester.pump();
      expect(fixture.closed, ['manual', 'later']);
    },
  );

  testWidgets('Mini replacement progress has two bounded milestones', (
    tester,
  ) async {
    final f = _WarmupFixture(['first', 'replacement']);
    final race = f.race(
      deferStandby: true,
      fallbackWindow: const Duration(seconds: 10),
    );
    final waiting = race.take();
    f.fail('first');
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    race.miniProgress('replacement', OriginalStartupPhase.readingVideo);
    await tester.pump(const Duration(seconds: 12));
    expect(race.closed, isFalse);
    race.miniProgress('replacement', OriginalStartupPhase.openingVideo);
    await tester.pump(const Duration(seconds: 25));
    expect(race.closed, isFalse);
    race.miniProgress('replacement', OriginalStartupPhase.openingVideo);
    race.miniProgress('replacement', OriginalStartupPhase.readingVideo);
    await tester.pump(const Duration(seconds: 1));
    expect(await waiting, isNull);
    expect(race.replacementTimedOut, isTrue);
    expect(f.started['replacement']!.isCancelled, isTrue);
    f.succeed('replacement');
    await tester.pump();
    expect(f.closed, ['replacement']);
  });

  testWidgets('stale Mini events and repeated requests do not buy extra time', (
    tester,
  ) async {
    final f = _WarmupFixture(['first', 'replacement']);
    final race = f.race(
      deferStandby: true,
      fallbackWindow: const Duration(seconds: 10),
    );
    final waiting = race.take();
    f.fail('first');
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    race.miniProgress('first', OriginalStartupPhase.openingVideo);
    race.miniProgress('replacement', OriginalStartupPhase.requestingVideo);
    await tester.pump(const Duration(seconds: 1));
    expect(race.replacementTimedOut, isTrue);
    expect(await waiting, isNull);
  });

  testWidgets('a Mini remux that reaches the decoder keeps its lease', (
    tester,
  ) async {
    final f = _WarmupFixture(['first', 'replacement']);
    final race = f.race(
      deferStandby: true,
      fallbackWindow: const Duration(seconds: 10),
    );
    final waiting = race.take();
    f.fail('first');
    await tester.pump();
    race.miniProgress('replacement', OriginalStartupPhase.openingVideo);
    await tester.pump(const Duration(seconds: 23));
    f.succeed('replacement');
    await tester.pump();
    final selected = (await waiting)!;
    await tester.pump(const Duration(minutes: 1));
    expect(race.replacementTimedOut, isFalse);
    expect(race.closed, isFalse);
    race.close();
    expect(f.closed, isEmpty);
    await selected.stream.close();
    expect(f.closed, ['replacement']);
  });

  testWidgets('never throw away a warm file near the fallback boundary', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['manual', 'replacement', 'later']);
    final race = fixture.race(
      exclusive: true,
      compare: true,
      fallbackWindow: const Duration(seconds: 10),
    );
    final first = race.take();
    fixture.fail('manual');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 9900));
    fixture.succeed('replacement', sample: _sustained);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final selected = (await first)!;
    expect(selected.selection.edition.hash, 'replacement');
    await tester.pump(const Duration(seconds: 25));
    expect(race.closed, isFalse);
    race.close();
    await selected.stream.close();
    expect(fixture.closed, ['replacement']);
  });

  test('predictive standby prepares a single lease without taking it', () async {
    final f = _WarmupFixture(['a', 'b', 'c']);
    final race = f.race();
    race.prepareStandby();
    race.prepareStandby();
    expect(f.started.keys,['a']);
    f.succeed('a',sample:_sustained);
    await Future<void>.delayed(Duration.zero);
    expect(race.hasSustainableBackup,isTrue);
    expect(f.started.keys,['a']);
    final selected = await race.take();
    expect(selected?.selection.edition.hash,'a');
    race.close();
    expect(f.closed,isEmpty);
    await selected!.stream.close();
    expect(f.closed,['a']);
  });

  test('a recovered network closes unused prediction without probing every source', () async {
    final f = _WarmupFixture(['a', 'b', 'c']);
    final race = f.race()..prepareStandby();
    f.fail('a');
    await Future<void>.delayed(Duration.zero);
    expect(f.started.keys,['a']);
    race.close();
    expect(await race.take(),isNull);
  });

  test(
    'desktop and TV prefer real 4K headroom to a marginally earlier start',
    () {
      const larger = (
        confirmed4K: true,
        mediaBytes: 2 << 20,
        mediaMbps: 16.0,
        readTime: Duration(milliseconds: 760),
        readyTime: Duration(seconds: 1),
      );
      const compact = (
        confirmed4K: true,
        mediaBytes: 2 << 20,
        mediaMbps: 8.0,
        readTime: Duration(milliseconds: 800),
        readyTime: Duration(milliseconds: 1260),
      );
      expect(preferOriginalStartup(compact, larger), isTrue);
      expect(preferOriginalStartup(larger, compact), isFalse);
      expect(preferOriginalStartup(compact, larger, television: true), isTrue);
      expect(preferOriginalStartup(larger, compact, television: true), isFalse);
    },
  );

  test('a tiny cached burst cannot outrank a sustained 4K sample', () {
    for (final tv in [false, true]) {
      expect(preferOriginalStartup(_sustained, _burst, television: tv), isTrue);
      expect(
        preferOriginalStartup(_burst, _sustained, television: tv),
        isFalse,
      );
    }
  });

  testWidgets(
    'two stalled Mini reads can discover a working third without closing both',
    (tester) async {
      final fixture = _WarmupFixture(['a', 'b', 'c', 'd']);
      final race = fixture.race(compare: true, miniWaiting: (_) => true);
      final take = race.take();
      await tester.pump(const Duration(seconds: 6));
      expect(fixture.started.keys, ['a', 'b']);
      await tester.pump(const Duration(seconds: 1));
      expect(fixture.started.keys, ['a', 'b', 'c']);
      expect(fixture.started.values.any((t) => t.isCancelled), isFalse);
      fixture.succeed('c', sample: _sustained);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 551));
      final selected = (await take)!;
      expect(selected.selection.edition.hash, 'c');
      final cancelled = fixture.started.keys.singleWhere(
        (k) => fixture.started[k]!.isCancelled,
      );
      final retained = cancelled == 'a' ? 'b' : 'a';
      fixture.succeed(cancelled);
      fixture.succeed(retained);
      await tester.pump();
      expect(fixture.closed, [cancelled]);
      expect(fixture.failed, isEmpty);
      expect(race.hasPreparedBackup, isTrue);
      race.close();
      await selected.stream.close();
      await tester.pump();
      expect(fixture.closed, containsAll(['a', 'b', 'c']));
    },
  );

  testWidgets(
    'Mini hedge respects the manual selection, first bytes and disposal',
    (tester) async {
      for (final variant in ['manual', 'progress', 'closed']) {
        final fixture = _WarmupFixture(['first', 'next', 'extra']);
        final race = fixture.race(
          compare: true,
          exclusive: variant == 'manual',
          miniWaiting: (id) => variant != 'progress' || id == 'first',
        );
        final choice = race.take();
        if (variant == 'closed') race.close();
        await tester.pump(const Duration(seconds: 20));
        expect(fixture.started.length, variant == 'manual' ? 1 : 2);
        race.close();
        expect(await choice, isNull);
        for (final key in fixture.started.keys) {
          fixture.fail(key);
        }
        await tester.pump();
      }
    },
  );

  testWidgets('manual failure reopens comparison for both automatic versions', (
    tester,
  ) async {
    final fixture = _WarmupFixture(['manual', 'slow', 'stable']);
    final race = fixture.race(exclusive: true, compare: true);
    final choice = race.take();
    await tester.pump(const Duration(seconds: 4));
    expect(fixture.started.keys, ['manual']);
    fixture.fail('manual');
    await tester.pump();
    expect(fixture.started.keys, ['manual', 'slow', 'stable']);
    fixture.succeed('slow', sample: _starved);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    fixture.succeed('stable', sample: _sustained);
    await tester.pump();
    final selected = (await choice)!;
    expect(selected.selection.edition.hash, 'stable');
    expect(fixture.closed, isEmpty);
    race.close();
    await tester.pump();
    expect(fixture.closed, ['slow']);
    await selected.stream.close();
  });

  testWidgets(
    'manual handoff stays exclusive and a fresh fallback race can compare',
    (tester) async {
      final fixture = _WarmupFixture(['manual', 'burst', 'stable']);
      final race = fixture.race(exclusive: true, compare: true);
      final first = race.take();
      fixture.succeed('manual', sample: _starved);
      await tester.pump();
      final manual = (await first)!;
      expect(manual.selection.edition.hash, 'manual');
      expect(fixture.started.keys, ['manual', 'burst']);
      await manual.stream.close();
      final fallback = race.take();
      expect(fixture.started.keys, ['manual', 'burst', 'stable']);
      fixture.succeed('burst', sample: _burst);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      fixture.succeed('stable', sample: _sustained);
      await tester.pump();
      final selected = (await fallback)!;
      expect(selected.selection.edition.hash, 'stable');
      expect(race.hasPreparedBackup, isTrue);
      expect(race.hasSustainableBackup, isFalse);
      expect(fixture.closed, ['manual']);
      race.close();
      await tester.pump();
      expect(fixture.closed, ['manual', 'burst']);
      await selected.stream.close();
    },
  );

  testWidgets(
    'closing during automatic comparison cancels its pending delivery',
    (tester) async {
      final fixture = _WarmupFixture(['manual', 'ready', 'pending']);
      final race = fixture.race(exclusive: true, compare: true);
      final first = race.take();
      fixture.fail('manual');
      await tester.pump();
      fixture.succeed('ready', sample: _starved);
      await tester.pump();
      race.close();
      expect(await first, isNull);
      expect(fixture.started['pending']!.isCancelled, isTrue);
      fixture.succeed('pending', sample: _sustained);
      await tester.pump(const Duration(seconds: 1));
      expect(fixture.closed, ['ready', 'pending']);
      expect(fixture.backups, 0);
    },
  );

  testWidgets(
    'each new pair has one bounded window without delaying a warm handoff',
    (tester) async {
      final fixture = _WarmupFixture(['first', 'second', 'third', 'fourth']);
      final race = fixture.race(compare: true);
      final first = race.take();
      fixture.succeed('first');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      await (await first)!.stream.close();
      var delivered = false;
      final next = race.take().then((choice) {
        delivered = true;
        return choice!;
      });
      fixture.succeed('second', sample: _starved);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 549));
      expect(delivered, isFalse);
      race.refreshCandidates();
      await tester.pump(const Duration(milliseconds: 1));
      expect(delivered, isTrue);
      expect((await next).selection.edition.hash, 'second');
      fixture.succeed('third', sample: _sustained);
      await tester.pump();
      expect(fixture.closed, ['first']);
      await (await next).stream.close();
      final warm = (await race.take())!;
      expect(warm.selection.edition.hash, 'third');
      expect(fixture.closed, ['first', 'second']);
      expect(fixture.started['fourth']!.isCancelled, isFalse);
      race.close();
      fixture.fail('fourth');
      await warm.stream.close();
    },
  );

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

  testWidgets('same-account playback keeps mirrors cold and fails over on demand', (tester) async {
    final fixture = _WarmupFixture(['first', 'second', 'third']);
    final race = fixture.race(compare: true, deferStandby: true);
    final take = race.take();
    fixture.succeed('first');
    await tester.pump();
    final primary = await take;
    race.refreshCandidates();
    await tester.pump(const Duration(seconds: 5));
    expect(fixture.started.keys, ['first']);
    await primary!.stream.close();
    final next = race.take();
    expect(fixture.started.keys, ['first', 'second']);
    fixture.fail('second');
    await tester.pump();
    fixture.succeed('third');
    await tester.pump();
    final replacement = await next;
    expect(replacement!.selection.edition.hash, 'third');
    await replacement.stream.close();
    race.close();
  });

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
