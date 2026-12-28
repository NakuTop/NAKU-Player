import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_lan_cast.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_remote_session.dart';
import 'package:kazumi/features/cinema/cinema_playback_pressure.dart';
import 'package:kazumi/features/cinema/cinema_season_skip.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_tv_comfort.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'package:kazumi/features/cinema/mini/mini_output.dart';

void main() {
  test('Mini retains the measured HEVC level when choosing an output', () {
    final engine = CinemaOriginalEngine();
    const edition = OriginalEdition(
      hash: 'example',
      name: 'Example',
      size: 30500000000,
      seeds: 0,
      pack: false,
      magnet: '',
    );
    final matches = OriginalMatches(
      OriginalWork(names: ['Example'], years: {'2025'}),
      [edition],
    );
    const video = CinemaVideoMetadata(3840, 2160, 'HEVC', hevcLevelIdc: 183);
    engine.record(matches, edition, video);
    final measured = engine.measured(matches, edition);
    expect(measured?.hevcLevelIdc, 183);
    final policy = MiniOutputPolicy({
      'HEVC': [3840, 2160],
    });
    expect(policy.decide('remux', measured), 'hevc');
  });

  test('Level 6 UHD video is transcoded for 4K-only HEVC decoders', () {
    final tv = MiniOutputPolicy({
      'HEVC': [3840, 2160],
    });
    final modern = MiniOutputPolicy({
      'HEVC': [7680, 4320],
    });
    final hd = MiniOutputPolicy({
      'HEVC': [1920, 1080],
    });
    for (final mode in ['direct', 'remux']) {
      for (final level in [180, 183, 186]) {
        final video = CinemaVideoMetadata(
          3840,
          1608,
          'H.265',
          hevcLevelIdc: level,
        );
        expect(tv.decide(mode, video), 'hevc');
        expect(tv.decide('hd', video), 'hd');
        expect(modern.decide(mode, video), mode);
        expect(hd.decide(mode, video), 'hd');
        expect(MiniOutputPolicy(null).decide(mode, video), mode);
      }
      for (final level in [null, 153, 156, 182, 255]) {
        final video = CinemaVideoMetadata(
          3840,
          2160,
          'HEVC',
          hevcLevelIdc: level,
        );
        expect(tv.decide(mode, video), mode);
      }
      expect(
        tv.decide(
          mode,
          const CinemaVideoMetadata(1920, 1080, 'HEVC', hevcLevelIdc: 183),
        ),
        mode,
      );
      expect(
        tv.decide(
          mode,
          const CinemaVideoMetadata(3840, 2160, 'H.264', hevcLevelIdc: 183),
        ),
        mode,
      );
    }
  });

  test(
    'TV output uses measured stream and device limits, including modern TV and legacy HEGE',
    () {
      final legacy = MiniOutputPolicy({
        'HEVC': [3840, 2160],
        'AVC': [1920, 1080],
      });
      const av1 = CinemaVideoMetadata(3840, 1608, 'av1');
      const avc = CinemaVideoMetadata(3840, 2160, 'H.264');
      const hevc = CinemaVideoMetadata(3840, 2160, 'HEVC');
      expect(legacy.decide('direct', hevc), 'direct');
      expect(legacy.decide('remux', hevc), 'remux');
      expect(legacy.decide('direct', av1), 'hevc');
      expect(legacy.decide('direct', avc), 'hevc');
      expect(
        MiniOutputPolicy({
          'HEVC': [1920, 1080],
        }).decide('direct', hevc),
        'hd',
      );
      expect(
        MiniOutputPolicy({
          'AV1': [4096, 2160],
        }).decide('direct', av1),
        'direct',
      );
      expect(legacy.decide('hd', av1), 'hd');
      expect(
        MiniOutputPolicy({
          'HEVC': ['wrong'],
        }).decide('direct', null),
        'direct',
      );
    },
  );
  test(
    'learning limited to successful rendition, expiry, and manual setting',
    () {
      final learn = CinemaMiniExperience(), now = DateTime(2026);
      expect(learn.attempt('a', 'hevc'), true);
      expect(learn.attempt('a', 'hevc'), false);
      expect(learn.choose('a', 'direct', 'auto', now), 'direct');
      learn.success('a', 'remux', now);
      expect(learn.choose('a', 'direct', 'auto', now), 'remux');
      expect(learn.choose('a', 'hevc', 'auto', now), 'hevc');
      expect(learn.choose('b', 'direct', 'auto', now), 'direct');
      expect(learn.choose('a', 'hd', 'hd', now), 'hd');
      expect(
        learn.choose('a', 'direct', null, now.add(const Duration(hours: 4))),
        'direct',
      );
    },
  );
  test(
    'starvation stops prefetch, sustained drops thin overlay and isolated drops cannot switch',
    () {
      final p = CinemaPlaybackPressure();
      void at(
        int s,
        int lost,
        int rendered, {
        bool buffering = false,
        int ahead = 15,
        double rate = 1,
      }) {
        p.sample(
          now: Duration(seconds: s),
          position: Duration(seconds: s),
          ahead: Duration(seconds: ahead),
          playing: true,
          buffering: buffering,
          rate: rate,
          lost: lost,
          shown: rendered,
          fps: 24,
        );
      }

      at(0, 0, 0);
      at(2, 30, 18, buffering: true, ahead: 0);
      expect(p.holdPrefetch, true);
      at(4, 30, 66);
      expect(p.holdPrefetch, false);
      for (int s = 6; s <= 10; s += 2) {
        at(s, 30 + 12 * (s - 4), 66 + 12 * (s - 4));
      }
      expect(p.reduceOverlay, true);
      expect(p.overloaded, false);
      for (int s = 12; s <= 18; s += 2) {
        at(s, 30 + 12 * (s - 4), 66 + 12 * (s - 4));
      }
      expect(p.overloaded, true);
      for (int s = 20; s <= 52; s += 2) {
        at(s, 198, 234 + (s - 18) * 24);
      }
      expect(p.overloaded, false);
      expect(p.reduceOverlay, false);
      expect(p.stable, true);
      p.reset();
      for (int s = 0; s < 30; s += 3) {
        at(s, s * 14, s * 10, rate: 2);
      }
      expect(p.reduceOverlay, false);
      p.reset();
      for (int s = 0; s < 30; s += 2) {
        at(s, s * 10, s * 24);
      }
      expect(
        p.overloaded,
        false,
        reason: 'decoder still producing source cadence',
      );
    },
  );
  test('mpv dropped frames measurable without surface counters', () {
    final p = CinemaPlaybackPressure();
    for (int sec = 0; sec <= 15; sec += 3) {
      p.sample(
        now: Duration(seconds: sec),
        position: Duration(seconds: sec),
        ahead: const Duration(seconds: 8),
        playing: true,
        buffering: false,
        rate: 1,
        lost: sec * 8,
        shown: null,
        fps: 24,
      );
    }
    expect(p.overloaded, true);
    p.reset();
    expect(p.overloaded, false);
  });
  test(
    'skip marks are scoped and do not jump on user seek, undo, new cut or another season',
    () {
      String key(String owner, int season, [String? part]) => cinemaSeasonKey(
        account: owner,
        work: 'work',
        season: season,
        edition: 'original',
        isolated: part,
      );
      expect({
        key('a', 1),
        key('a', 2),
        key('b', 1),
        key('a', 1, 'bonus'),
      }, hasLength(4));
      final m = const CinemaSeasonMarks()
          .marked(CinemaSkipPart.intro, 60000, 1200000)!
          .marked(CinemaSkipPart.outro, 1140000, 1200000)!;
      expect(m.marked(CinemaSkipPart.intro, 900000, 1200000), isNull);
      final r = CinemaSkipRun(m);
      expect(r.offer(500, 1200000), CinemaSkipPart.intro);
      r.userSeek(700, 1200000);
      expect(r.offer(800, 1200000), isNull);
      r.offer(1149500, 1210000);
      expect(r.offer(1150500, 1210000), CinemaSkipPart.outro);
      expect(CinemaSkipRun(m).offer(600, 1700000), isNull);
      expect(CinemaSkipRun(m).offer(8000, 1200000), isNull);
      expect(
        (CinemaSkipRun(m)..userSeek(1150000, 1200000)).offer(1151000, 1200000),
        isNull,
      );
      expect(
        CinemaSkipRun(m.withMode(CinemaSkipMode.off)).offer(600, 1200000),
        isNull,
      );
    },
  );
  test('marks persist and erase independently of bookmarks', () async {
    final temp = await Directory.systemTemp.createTemp('naku-skip');
    addTearDown(() => temp.delete(recursive: true));
    Future<CinemaStore> load() async {
      final s = CinemaStore(file: File('${temp.path}/lib.json'), defaults: []);
      addTearDown(s.dispose);
      await s.load();
      return s;
    }

    final s = await load();
    final m = const CinemaSeasonMarks().marked(
      CinemaSkipPart.intro,
      30000,
      600000,
    )!;
    await m.withMode(CinemaSkipMode.auto).save(s, 'season');
    final next = await load();
    expect(CinemaSeasonMarks.read(next, 'season').mode, CinemaSkipMode.auto);
    expect(CinemaSeasonMarks.read(next, 'other').empty, true);
    await const CinemaSeasonMarks().save(next, 'season');
    expect(CinemaSeasonMarks.read(await load(), 'season').empty, true);
  });
  test('hidden controls preview ignores range overflow', () {
    final c = CinemaTVComfort({});
    expect(c.confirmToggles, false);
    expect(c.hide, 5);
    expect(c.restoreFocus, true);
    expect(
      c.preview(
        const Duration(seconds: 20),
        const Duration(seconds: 44),
        forward: true,
        repeat: true,
      ),
      const Duration(seconds: 44),
    );
    expect(
      c.preview(
        const Duration(seconds: 1),
        const Duration(seconds: 44),
        forward: false,
        repeat: false,
      ),
      Duration.zero,
    );
    expect(
      CinemaTVComfort({
        CinemaTVComfort.storage: {'step': -99},
      }).step,
      10,
    );
  });
  test(
    'remote rejects replay, stale seeks, cross-account, unknown command and expired player',
    () async {
      final session = CinemaRemoteSession('a' * 32, 'owner');
      int seeks = 0;
      Future<RemoteMap> act(String cmd, int? arg) async {
        if (cmd == 'seek') seeks++;
        return {'ready': true};
      }

      session.attach(4, act);
      RemoteMap req(int i, {String action = 'status', String? media}) => {
        'type': 'remote-v1',
        'namespace': 'owner',
        'seq': i,
        'action': action,
        'media': media,
        'arg': 20,
      };
      final key = (await session.dispatch(req(1)))['media'];
      await session.dispatch(req(2, action: 'seek', media: key));
      expect(seeks, 1);
      await expectLater(
        session.dispatch(req(2, action: 'seek', media: key)),
        throwsFormatException,
      );
      await expectLater(
        session.dispatch({...req(3), 'namespace': 'b'}),
        throwsFormatException,
      );
      await expectLater(
        session.dispatch(req(3, action: 'open')),
        throwsFormatException,
      );
      session.attach(5, act);
      expect(
        (await session.dispatch(req(4, action: 'seek', media: key)))['stale'],
        true,
      );
      expect(seeks, 1);
      session.end();
      await expectLater(session.dispatch(req(5)), throwsFormatException);
    },
  );
  test(
    'cast response negotiated only after stable frames and tolerates legacy TV',
    () async {
      var events = <String>[];
      Future<bool> parse(String text) => cinemaReadCastReceipt(
        Stream.value(utf8.encode(text)),
        () => events.add('accepted'),
        onRemote: () => events.add('remote'),
        onPlaying: () => events.add('stable'),
      );
      expect(await parse('accepted\nremote-v1\nplaying\n'), true);
      expect(events, ['accepted', 'remote', 'stable']);
      events.clear();
      expect(await parse('accepted\nfirst-frame\n'), true);
      expect(events, ['accepted']);
    },
  );
  testWidgets(
    'scene tools allow setting and clearing an intro from the remote',
    (tester) async {
      final run = CinemaSkipRun(const CinemaSeasonMarks());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaSkipEditor(
              run: run,
              single: false,
              position: () => const Duration(seconds: 22),
              duration: () => const Duration(minutes: 44),
              active: () => true,
              save: (m) async {
                run.marks = m;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('此处为片头结束'));
      await tester.pumpAndSettle();
      expect(find.text('0:22'), findsOneWidget);
      await tester.tap(find.text('同季跳过'));
      await tester.pumpAndSettle();
      expect(run.marks.mode, CinemaSkipMode.auto);
      await tester.tap(find.text('清除片头片尾标记'));
      await tester.pumpAndSettle();
      expect(run.marks.empty, true);
    },
  );
}
