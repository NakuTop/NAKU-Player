import 'dart:async';
import 'dart:convert';
import 'package:kazumi/features/cinema/mini/mini_output.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'package:kazumi/features/cinema/mini/mini_client.dart' show miniInitialOutput, miniAllowCompanion;

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';
import 'package:kazumi/features/cinema/cinema_variety_episode.dart';
import 'package:kazumi/features/cinema/mini/mini_cloud_directory.dart';
import 'package:kazumi/features/cinema/mini/mini_host.dart';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';

class _Worker extends CinemaPanSearch {
  @override
  bool get available => true;
}

OriginalEdition _movie({
  String identity = 'fixture',
  int size = 16000000000,
  bool verified = true,
  bool disc = false,
  String? resolution,
  int? profile,
  CinemaVideoMetadata? inspected,
  Future<({String name, String text})?> Function()? subtitle,
}) {
  final id = Uri.parse('naku-cloud:$identity');
  final file = CloudMedia(
    id,
    CinemaQuarkDrive.service,
    size,
    (_) async => throw StateError('No network in this test'),
    segmented: true,
    dvProfile: profile,
    inspectedVideo: inspected,
    localChineseSubtitle: subtitle,
    verifiedSize: verified ? resolution ?? (disc ? '1920×1080' : '3840×2160') : '',
    bluRay1080: disc,
  );
  return OriginalEdition.fromOnline(
    disc ? 'Coastal.Lights.2026.1080p.BluRay.mp4' : 'Coastal.Lights.2026.2160p.mp4',
    OriginalOnline(OriginalTransport.cloud, id, source: '夸克', cloud: file),
    size: size,
  );
}

class _Index extends CinemaCloudIndex {
  _Index()
    : super.quark(
        const CinemaCloudConfig(bundled: true, quark: true),
        _Worker(),
      );

  OriginalEdition? overrideMovie;
  List<OriginalEdition> selected = [];
  Completer<void>? afterFirst;
  final paused = <String, Completer<void>>{};
  final active = <String, bool Function()>{};

  @override
  Future<void> search(
    OriginalWork work,
    void Function(OriginalEdition) found, {
    required bool Function() current,
    void Function(CloudShare)? share,
    void Function()? updated,
    void Function(String)? unavailable,
    bool explicit = false,
    bool supplemental = false,
    Iterable<CloudShare> directories = const [],
  }) async {
    final name = work.names.first;
    active[name] = current;
    if (name == 'PrivateReject') {
      final entry = CloudShare(
        'Quark',
        name,
        Uri.https('pan.quark.cn', '/s/secret'),
        'code',
      );
      entry.files.add(
        QuarkFile('hidden.mkv', 1000000000, 3840, 2160)..blocked = 23018,
      );
      share?.call(entry);
      return;
    }
    final gate = paused[name];
    if (gate != null) await gate.future;
    if (selected.isNotEmpty) {
      for (final file in selected) {
        if (current()) found(file);
        if (afterFirst != null && identical(selected.first, file)) {
          await afterFirst!.future;
        }
      }
      return;
    }
    if (current()) found(overrideMovie ?? _movie());
  }
}

MiniMap _request(String name, {int? season, String? date}) => {
  'session': miniId(),
  'cursor': 0,
  'work': miniWork(
    OriginalWork(
      names: [name],
      years: {'2026'},
      season: season,
      show: date == null ? null : CinemaShowEpisode(date),
    ),
  ),
};

void main() {
  test('automatic disc rows need an opt-in and matching verified track', () async {
    final movie = _movie(identity: 'disc', disc: true);
    final index = _Index()
      ..selected = [
        _movie(identity: 'plain', resolution: '1920×1080'),
        _movie(identity: 'low', disc: true, resolution: '1280×720'),
        _movie(identity: 'unverified', disc: true, verified: false),
        _movie(identity: 'bad', disc: true, resolution: '3840×2160'),
        _movie(identity: 'misreported', disc: true,
            inspected: const CinemaVideoMetadata(1280, 720, 'AVC')),
        movie,
      ];
    final directory = MiniCloudDirectory(index);
    await directory.configure();
    final peer = Object();
    Future<List> select({bool optIn = true}) async {
      final page = await directory.query(peer, {
        ..._request('Lights'),
        if (optIn) 'acceptBluRay1080': true,
      });
      if (!optIn) expect(page['directorySize'], '1920×1080');
      return page['files'] as List;
    }

    expect(await select(optIn: false), isEmpty);
    final only = (await select()).single;
    expect(only['bluRay1080'], true);
    expect(only['resolution'], '1920×1080');
    expect(only['otherQualities'], isNull);
    expect(only['verified'], true);
    expect(only['hash'], movie.hash);
    expect(only['name'], isNull);
    expect(directory.resolve(Object(), only['ticket'], only['hash']), isNull);
    final target = directory.resolve(peer, only['ticket'], only['hash'])!;
    expect(target.edition, same(movie));
    expect(miniAcceptsFrame(movie, 1920, 1080), true);
    expect(miniAcceptsFrame(movie, 1920, 804), false);
    expect(miniAcceptsFrame(movie, 1280, 720), false);
    expect(miniAcceptsFrame(_movie(), 1920, 1080), false);
    expect(await select(optIn: false), isEmpty, reason: 'cached handles are gated too');
    final again = (await select()).single;
    expect(again['ticket'], isNot(only['ticket']));
    expect(again['hash'], only['hash']);
  });

  test('the fallback can play while a delayed UHD directory is still open', () async {
    final gate = Completer<void>();
    final index = _Index()
      ..afterFirst = gate
      ..selected = [
        _movie(identity: 'disc', disc: true),
        for (var i = 0; i < 6; i++) _movie(identity: 'late-$i'),
      ];
    final directory = MiniCloudDirectory(index);
    await directory.configure();
    final peer = Object();
    final query = {..._request('Lights'), 'acceptBluRay1080': true};
    try {
      final first = await directory.query(peer, query);
      expect(first['done'], false);
      expect((first['files'] as List).single['bluRay1080'], true);
      expect(index.active['Lights']!(), true);
      expect((await directory.query(peer, query))['files'], first['files']);
    } finally {
      gate.complete();
    }
    final later = await directory.query(peer, {'session': query['session'], 'cursor': 1});
    final uhd = later['files'] as List;
    expect(uhd, hasLength(6));
    expect(uhd.every((r) => r['resolution'] == '3840×2160'), true);
  });

  test('fast or cached Blu-rays do not take any of the six fresh UHD slots', () async {
    final discs = [
      for (var i = 0; i < 7; i++) _movie(identity: 'disc-$i', disc: true),
    ];
    final index = _Index()..selected = discs;
    final directory = MiniCloudDirectory(index);
    await directory.configure();
    final peer = Object();
    MiniMap request() => {..._request('Lights'), 'acceptBluRay1080': true};
    final warm = await directory.query(peer, request());
    expect(warm['files'], hasLength(3));
    index.selected = [
      ...discs,
      for (var i = 0; i < 6; i++) _movie(identity: 'uhd-$i'),
    ];
    final query = request();
    final initial = await directory.query(peer, query);
    final primary = initial['files'] as List;
    expect(primary, hasLength(6));
    expect(primary.every((r) => r['resolution'] == '3840×2160'), true);
    expect(initial['done'], false);
    final more = {'session': query['session'], 'cursor': 6};
    final rest = await directory.query(peer, more);
    final fallback = rest['files'] as List;
    expect(rest['done'], true);
    expect(fallback.map((r) => r['hash']).toSet(), hasLength(3));
    expect(fallback.every((r) => r['bluRay1080'] == true), true);
    expect((await directory.query(peer, more))['files'], equals(fallback));
  });

  test('cached versions cannot crowd out the sixth fresh file or overflow old TVs', () async {
    final index = _Index()
      ..selected = [for (var i = 0; i < 3; i++) _movie(identity: 'old-$i')];
    final directory = MiniCloudDirectory(index);
    await directory.configure();
    final peer = Object();
    expect((await directory.query(peer, _request('Lights')))['files'], hasLength(3));
    final target = _movie(identity: 'late', size: 16138438866, verified: false);
    index.selected = [
      ...index.selected,
      for (var i = 0; i < 5; i++) _movie(identity: 'fresh-$i'),
      target,
    ];
    final request = _request('Lights');
    final first = await directory.query(peer, request);
    expect(first['done'], isFalse);
    expect(first['files'], hasLength(6));
    final tail = {...request, 'cursor': 6};
    final more = await directory.query(peer, tail);
    expect(more['done'], isTrue);
    expect(more['files'], hasLength(3));
    expect((await directory.query(peer, tail))['files'], equals(more['files']));
    final all = [...first['files'] as List, ...more['files'] as List];
    expect(all.map((v) => v['hash']).toSet(), hasLength(9));
    final hit = all.singleWhere((v) => v['hash'] == target.hash);
    expect(directory.resolve(peer, hit['ticket'], hit['hash'])?.edition, same(target));
    expect(directory.resolve(Object(), hit['ticket'], hit['hash']), isNull);
  });

  test('Mini recomputes conversion preference for every TV and retained grant', () async {
    final directory = MiniCloudDirectory(_Index()
      ..overrideMovie = _movie(
        inspected: const CinemaVideoMetadata(3840, 2160, 'HEVC',
            frameRate: 60000 / 1001, bitDepth: 10),
      ));
    await directory.configure();
    final peer = Object();
    for (final limit in [60, 30, null]) {
      final result = await directory.query(peer, {
        ..._request('Lights'),
        if (limit != null)
          'limits': {
            'HEVC': [3840, 2160],
            'rates': {
              'HEVC': {'uhd10Rate': limit},
            },
          },
      });
      final row = (result['files'] as List).first as Map;
      expect(row['verified'], true);
      expect(row['slow'], false);
      expect(row['conversion'] == true, limit == 30);
      expect(row, isNot(contains('audio')));
      expect(row, isNot(contains('name')));
      expect(directory.resolve(peer, row['ticket'], row['hash']), isNotNull);
    }
  });

  test('a measured slow Mini direct file gets a single reader, then a bounded copy retry', () {
    OriginalOnline file(int rank) => OriginalOnline(
        OriginalTransport.cloud, Uri.parse('mini-media:one'),
        miniVerified: true, miniTicket: 'one', miniRank: rank);
    expect(miniAllowCompanion(file(2)), isFalse);
    expect(miniAllowCompanion(file(0)), isTrue);
    expect(miniAllowCompanion(null), isTrue);
    String output(String mode, bool retry) => miniInitialOutput(
      mode: mode, legacy: true, start: const Duration(seconds: 93),
      online: file(2), retryStarvedFile: retry);
    expect(output('direct', false), 'direct');
    expect(output('direct', true), 'remux');
    expect(output('hevc', true), 'hevc');
    expect(output('hd', true), 'hd');
  });

  test('Mini selects the direct indexed file only with verified metadata on legacy resume', () {
    String select(bool verified, {String mode = 'direct', bool legacy = true, int start = 100}) =>
        miniInitialOutput(
            mode: mode,
            legacy: legacy,
            start: Duration(seconds: start),
            online: OriginalOnline(OriginalTransport.cloud, Uri.parse('mini-media:valid'),
                miniTicket: 'test', miniRank: 9, miniVerified: verified));
    expect(select(true), 'direct');
    expect(select(false), 'remux');
    expect(select(false, legacy: false), 'remux');
    expect(select(false, legacy: false, start: 0), 'direct');
    for (final mode in ['hd', 'hevc', 'remux']) {
      expect(select(true, mode: mode), mode);
    }
  });
  test('unknown and incompatible DV are never relabelled for a legacy HDR decoder', () {
    final policy = MiniOutputPolicy(null);
    for (final profile in [0, 4, 5, 10]) {
      expect(policy.acceptsColor(profile), isFalse);
    }
    for (final profile in [null, 7, 8, 9]) {
      expect(policy.acceptsColor(profile), isTrue);
    }
    final dv = MiniOutputPolicy({'dolbyVision': true});
    expect(dv.acceptsColor(5), isTrue);
    expect(dv.acceptsColor(0), isFalse);
  });
  test(
    'profile 5 needs DV on both search and open, profile 8 is not blacklisted',
    () async {
      final directory = MiniCloudDirectory(
        _Index()..overrideMovie = _movie(profile: 5),
      );
      await directory.configure();
      final peer = Object();
      final rejected = await directory.query(peer, _request('Lights'));
      expect(rejected['files'], isEmpty);
      expect(rejected['status'], 'color');
      final supported = await directory.query(peer, {
        ..._request('Lights'),
        'dolbyVision': true,
      });
      expect(supported['files'], hasLength(1));
      final legacy = MiniOutputPolicy(null);
      expect(legacy.acceptsColor(5), isFalse);
      expect(legacy.acceptsColor(8), isTrue);
      expect(MiniOutputPolicy({'dolbyVision': true}).acceptsColor(5), isTrue);
    },
  );
  test(
    'replay lost reply, renew ticket for same peer, never reuse failed editions',
    () async {
      int now = 500000;
      final index = _Index();
      final directory = MiniCloudDirectory(index, clock: () => now);
      await directory.configure();
      final peer = Object(), first = _request('Lights');
      final reply = await directory.query(peer, first);
      final row = (reply['files'] as List).single;
      final lostReply = await directory.query(peer, first);
      expect(lostReply['files'], equals(reply['files']));
      final next = index.paused['Lights'] = Completer<void>();
      try {
        final reopened = await directory.query(peer, _request('Lights'));
        final warm = (reopened['files'] as List).single;
        expect(warm['ticket'], isNot(row['ticket']));
        final selection = directory.resolve(
          peer,
          warm['ticket'],
          warm['hash'],
        )!;
        directory.forgetFailed(peer, selection);
        expect(
          directory.resolve(Object(), warm['ticket'], warm['hash']),
          isNull,
        );
        final pending = directory.query(peer, _request('Lights'));
        index.overrideMovie = _movie(size: 12000000000);
        next.complete();
        expect(((await pending)['files'] as List).single['size'], 12000000000);
      } finally {
        if (!next.isCompleted) next.complete();
      }
    },
  );
  test('verified movie reopens under a sparse alias without sharing or extending a grant',() async {
    int now=1000;
    final index=_Index();
    final directory=MiniCloudDirectory(index,clock:()=>now);
    await directory.configure();
    final peer=Object();
    final initial = _request('Lights');
    initial['work'] = miniWork(OriginalWork(names:['Lights','City Lights'], years:{'2026'}, imdbId:'tt1234567'));
    final first = ((await directory.query(peer,initial))['files'] as List).single;
    now+= 4*60*1000;
    final pending = index.paused['Lights'] = Completer<void>();
    try {
      final warm = ((await directory.query(peer,_request('Lights')))['files'] as List).single;
      expect(warm['ticket'], isNot(first['ticket']));
      expect(directory.resolve(peer,warm['ticket'],warm['hash']),isNotNull);
      expect(directory.resolve(Object(),warm['ticket'],warm['hash']),isNull);
      now += 12*60*1000;
      expect(directory.resolve(peer,warm['ticket'],warm['hash']),isNull);
    } finally {
      pending.complete();
    }
  });

  test(
    'sidecar pages survive multi-byte boundaries and stay bound to one grant',
    () async {
      final text = '中文行标 12345。' * 8100;
      var loads = 0;
      final index = _Index()
        ..overrideMovie = _movie(
          subtitle: () async {
            loads++;
            return (name: 'private/片名.zh.ASS', text: text);
          },
        );
      final directory = MiniCloudDirectory(index);
      await directory.configure();
      final peer = Object();
      final row =
          ((await directory.query(peer, _request('Lights')))['files'] as List)
                  .single
              as MiniMap;
      expect(row['sidecar'], true);
      final req = {'ticket': row['ticket'], 'hash': row['hash'], 'offset': 0};
      await expectLater(
        directory.caption(Object(), req),
        throwsFormatException,
      );
      expect(loads, 0);
      final bytes = <int>[];
      final auth = MiniAuth(miniId(), 'mock', miniId());
      while (true) {
        final page = await directory.caption(peer, {
          ...req,
          'offset': bytes.length,
        });
        expect(page['format'], 'ass');
        expect(auth.seal('/mini/caption/ack', page).length, lessThan(65536));
        bytes.addAll(base64Decode(page['data']));
        if (bytes.length == page['length']) break;
      }
      expect(utf8.decode(bytes), text);
      expect(loads, 1);
      directory.clear();
      await expectLater(directory.caption(peer, req), throwsFormatException);
    },
  );

  test(
    'Mini translates only bounded dialogue for an active paired lease and discards late replies',
    () async {
      var calls = 0;
      final gate = Completer<List<String>>();
      final directory = MiniCloudDirectory(
        _Index(),
        translateBatch: (lines) async {
          calls++;
          return calls == 1 ? ['你好'] : gate.future;
        },
      );
      await directory.configure();
      final peer = Object();
      final row =
          ((await directory.query(peer, _request('Lights')))['files'] as List)
                  .single
              as MiniMap;
      expect(row['translate'], true);
      final req = {
        'ticket': row['ticket'],
        'hash': row['hash'],
        'lines': ['Hello'],
      };
      await expectLater(directory.translate(peer, req), throwsFormatException);
      final active = directory.resolve(peer, row['ticket'], row['hash'])!;
      final release = directory.retain(peer, row['ticket'], active)!;
      await expectLater(
        directory.translate(Object(), req),
        throwsFormatException,
      );
      await expectLater(
        directory.translate(peer, {
          ...req,
          'lines': ['x' * 24577],
        }),
        throwsFormatException,
      );
      await expectLater(
        directory.translate(peer, {...req, 'lines': List.filled(49, 'a')}),
        throwsFormatException,
      );
      expect(calls, 0);
      expect((await directory.translate(peer, req))['lines'], ['你好']);
      final pending = directory.translate(peer, req);
      await expectLater(directory.translate(peer, req), throwsFormatException);
      release();
      directory.clear();
      gate.complete(['你好']);
      expect((await pending)['ok'], false);
      expect(calls, 2);
    },
  );

  test(
    'diagnostics identify Quark rejection without listing private details',
    () async {
      final logs = <String>[];
      final directory = MiniCloudDirectory(_Index(), report: logs.add);
      await directory.configure();
      final request = _request('PrivateReject');
      final reply = await directory.query(Object(), request);
      expect(reply['files'], isEmpty);
      expect(logs.single, contains('result=denied'));
      expect(logs.single, contains('denied=1'));
      for (final value in [
        'PrivateReject',
        'pan.quark.cn',
        'code',
        'hidden.mkv',
        'secret',
        request['session'] as String,
      ]) {
        expect(logs.single, isNot(contains(value)));
      }
    },
  );

  test('quick startup matches desktop for verified ordinary encodes', () {
    expect(
      miniAllowSlowStart(_movie(size: 32000000000), pinned: false),
      isTrue,
    );
    expect(
      miniAllowSlowStart(_movie(size: 32000000001), pinned: false),
      isFalse,
    );
    expect(miniAllowSlowStart(_movie(verified: false), pinned: false), isFalse);
    expect(miniAllowSlowStart(_movie(verified: false), pinned: true), isTrue);
  });

  test(
    'active grants survive long playback and churn until last seek closes',
    () async {
      int now = 0;
      final directory = MiniCloudDirectory(_Index(), clock: () => now);
      await directory.configure();
      final peer = Object();
      final result = await directory.query(peer, _request('Long'));
      final row = (result['files'] as List).single;
      final token = row['ticket'], hash = row['hash'];
      OriginalSelection? selected() => directory.resolve(peer, token, hash);
      final choice = selected()!;
      expect(directory.retain(Object(), token, choice), isNull);
      final first = directory.retain(peer, token, choice)!;
      final second = directory.retain(peer, token, choice)!;
      first();
      first();
      now += const Duration(hours: 2).inMilliseconds;
      for (int i = 0; i < 40; i++) {
        await directory.query(peer, _request('Next $i'));
      }
      expect(selected()?.edition, same(choice.edition));
      expect(directory.resolve(Object(), token, hash), isNull);
      second();
      now += const Duration(minutes: 14).inMilliseconds;
      directory.prune();
      expect(selected()?.edition, same(choice.edition));
      now += const Duration(minutes: 1).inMilliseconds;
      expect(selected(), isNull);
      expect(directory.retain(peer, token, choice), isNull);
    },
  );

  test('revoking an active grant cannot be undone by stream closure', () async {
    final directory = MiniCloudDirectory(_Index());
    await directory.configure();
    final peer = Object();
    final result = await directory.query(peer, _request('Private'));
    final row = (result['files'] as List).single;
    final token = row['ticket'], hash = row['hash'];
    final release = directory.retain(
      peer,
      token,
      directory.resolve(peer, token, hash)!,
    )!;
    await directory.configure();
    expect(directory.resolve(peer, token, hash), isNull);
    release();
    expect(directory.resolve(peer, token, hash), isNull);
  });

  test('new selection supersedes the oldest lookup on the same TV', () async {
    final index = _Index();
    final directory = MiniCloudDirectory(index);
    await directory.configure();
    final peer = Object(), other = Object();
    for (final name in ['Other', 'Old', 'Next']) {
      index.paused[name] = Completer<void>();
    }
    final foreign = directory.query(other, _request('Other'));
    final old = directory.query(peer, _request('Old'));
    final next = directory.query(peer, _request('Next'));
    try {
      await expectLater(
        directory.query(peer, _request('Invalid', season: 1)),
        throwsFormatException,
      );
      expect(index.active['Old']!(), isTrue);
      final latest = await directory.query(peer, _request('Latest'));
      final row = (latest['files'] as List).single;
      expect(
        directory.resolve(peer, row['ticket'], row['hash'])?.matches.work.names,
        ['Latest'],
      );
      expect(index.active['Old']!(), isFalse);
      expect(index.active['Other']!(), isTrue);
      expect(index.active['Next']!(), isTrue);
    } finally {
      for (final gate in index.paused.values) {
        gate.complete();
      }
    }
    expect((await old)['files'], isEmpty);
    expect((await next)['files'], hasLength(1));
    expect((await foreign)['files'], hasLength(1));
  });

  test(
    'date-only broadcast is specific, missing series episode is not',
    () async {
      final directory = MiniCloudDirectory(_Index());
      await directory.configure();
      final peer = Object();
      final result = await directory.query(
        peer,
        _request('Show', season: 1, date: '20261222 正片'),
      );
      final row = (result['files'] as List).single;
      final selected = directory.resolve(peer, row['ticket'], row['hash'])!;
      expect(selected.matches.work.show?.day, '20261222');
      expect(selected.matches.work.episode, isNull);
      await expectLater(
        directory.query(peer, _request('Missing', season: 1)),
        throwsFormatException,
      );
    },
  );
}
