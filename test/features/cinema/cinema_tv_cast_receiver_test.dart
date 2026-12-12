import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:kazumi/features/cinema/cinema_lan_cast.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_tv_cast_receiver.dart';
import 'package:kazumi/features/cinema/cinema_playback_preferences.dart';

final _accountA = 'a' * 64, _accountB = 'b' * 64;
const _source = CinemaSource(
  id: 'fixture-online',
  name: 'Fixture',
  kind: CinemaSourceKind.direct,
  url: 'https://media.example/',
);
CinemaTitle _title({CinemaSource source = _source, String? url}) => CinemaTitle(
  id: 'fixture-film',
  sourceId: source.id,
  title: '测试影片',
  routes: [
    CinemaRoute(
      name: '正片',
      episodes: [
        CinemaEpisode(
          name: '第 1 集',
          url: url ?? 'https://media.example/episode.mp4',
        ),
      ],
    ),
  ],
);

class _NAS extends CinemaNASClient {
  String? account = _accountA;
  int reads = 0;
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    expect(method, 'currentSession');
    ++reads;
    return {if (account != null) 'namespace': account};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'sender seals portable preferences with the existing cast session',
    () async {
      const secure = MethodChannel('naku/secure');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final envelopes = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(CinemaNASClient.channel, (call) async {
        return {
          'namespace': _accountA,
          if (call.method == 'castSecret') ...{
            'secret': 'b' * 32,
            'expires': DateTime.now()
                .add(const Duration(minutes: 2))
                .millisecondsSinceEpoch,
          },
        };
      });
      messenger.setMockMethodCallHandler(secure, (call) async {
        expect(call.method, 'seal');
        envelopes.add(
          Map<String, dynamic>.from(jsonDecode(call.arguments['text']) as Map),
        );
        return 'synthetic-sealed-payload';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(CinemaNASClient.channel, null);
        messenger.setMockMethodCallHandler(secure, null);
      });
      final cast = CinemaLanCast();
      // This non-LAN test destination is rejected immediately after sealing.
      final target = {'id': 'c' * 32, 'host': 'not-a-lan-host'};
      for (final prefs in [
        const CinemaPlaybackPreferences(
          audio: CinemaTrackPreference(mode: 'auto'),
          subtitle: CinemaTrackPreference(mode: 'off'),
          danmakuSources: [],
        ),
        null,
      ]) {
        await expectLater(
          cast.send(target, _title(), _source, 0, 0, 23, preferences: prefs),
          throwsFormatException,
        );
      }
      expect(envelopes[0]['playbackPreferences'], {
        'audio': {'mode': 'auto'},
        'subtitle': {'mode': 'off'},
        'danmakuSources': [],
      });
      expect(envelopes[0]['position'], 23);
      expect(envelopes[1].containsKey('playbackPreferences'), isFalse);
    },
  );

  test(
    'accepted cast carries only portable track and danmaku choices with a legacy fallback',
    () async {
      final title = _title();
      final received = <CinemaPlaybackPreferences?>[];
      final receiver = CinemaTVCastReceiver(
        client: _NAS(),
        play: (title, source, road, episode, position, prefs) {
          received.add(prefs);
        },
      );
      final prefs = CinemaPlaybackPreferences.parse({
        'audio': {
          'mode': 'track',
          'language': 'eng',
          'role': 'commentary',
          'id': '1:2',
        },
        'subtitle': {'mode': 'off'},
        'danmakuSources': ['aiyifan', 'renren'],
      });
      await receiver.receive(
        title,
        _source,
        0,
        0,
        17,
        CinemaPlaybackPreferences.parse(prefs!.toJson()),
      );
      await receiver.receive(title, _source, 0, 0, 0);
      expect(received.first?.audio?.language, 'en');
      expect(received.first?.audio?.role, 'commentary');
      expect(received.first?.subtitle?.mode, 'off');
      expect(received.first?.danmakuSources, ['aiyifan', 'renren']);
      expect(received.first!.toJson().toString(), isNot(contains('1:2')));
      expect(received.last, isNull);
    },
  );
  test(
    'original cast preserves the exact movie or episode across the wire',
    () async {
      final data = _title(url: 'http://127.0.0.1:25816/play/private/1');
      final ordinary = originalCastTarget(data, _source, 0, 0, null);
      expect(ordinary.title, same(data));
      for (final series in [false, true]) {
        for (final subject in ['', '3141592']) {
          final edition = OriginalEdition(
            name: 'Fixture.2160p.CHS',
            hash: 'e' * 40,
            size: 9000,
            seeds: 8,
            pack: series,
            magnet: '',
          );
          final work = OriginalWork(
            names: ['Fixture'],
            years: {'2022'},
            doubanId: subject,
            imdbId: 'tt1234567',
            season: series ? 2 : null,
            episode: series ? 3 : null,
          );
          final matches = OriginalMatches(work, [edition]);
          final target = originalCastTarget(data, _source, 0, 0, (
            matches: matches,
            edition: edition,
          ));
          final wire = target.title.toJson();
          expect(wire.toString(), isNot(contains('127.0.0.1')));
          expect(wire.toString(), isNot(contains('/play/private')));
          final received = CinemaTitle.fromJson(wire);
          var played = false;
          final receiver = CinemaTVCastReceiver(
            client: _NAS(),
            play: (title, source, route, episode, position, _) {
              expect(source.id, originalCatalogSource.id);
              expect(title.originalReference?.hash, edition.hash);
              expect(title.originalReference?.imdbId, work.imdbId);
              expect(
                title.routes[route].episodes[episode].name,
                series ? '第3集' : '正片',
              );
              expect(position, 72);
              played = true;
            },
          );
          await receiver.receive(
            received,
            target.source,
            target.road,
            target.episode,
            72,
          );
          expect(played, isTrue);
        }
      }
    },
  );
  test(
    'authenticated direct dispatch wakes and starts without a remote confirmation',
    () async {
      final client = _NAS();
      final events = <String>[];
      final receiver = CinemaTVCastReceiver(
        client: client,
        wakeScreensaver: () async {
          events.add('wake');
        },
        play: (_, _, _, _, position, _) {
          events.add('play:$position');
        },
      );
      await receiver.receive(_title(), _source, 0, 0, 42);
      expect(events, ['wake', 'play:42']);
      expect(client.reads, 2);
      client.account = null;
      await receiver.receive(_title(), _source, 0, 0, 42);
      expect(events.length, 2);
    },
  );

  test(
    'valid acceptance wakes then confirms and rechecks account before play',
    () async {
      final client = _NAS(), order = <String>[];
      final receiver = CinemaTVCastReceiver(
        client: client,
        wakeScreensaver: () async {
          order.add('wake');
        },
        confirm: (title, source, route, episode, position) async {
          order.add('confirm');
          expect(position, 42);
          return true;
        },
        play: (title, source, route, episode, position, _) {
          order.add('play');
          expect(position, 42);
        },
      );
      await receiver.receive(_title(), _source, 0, 0, 42);
      expect(order, ['wake', 'confirm', 'play']);
      expect(client.reads, 2);
    },
  );

  test(
    'decline preserves current playback and does not read a second session',
    () async {
      final client = _NAS();
      var plays = 0;
      final receiver = CinemaTVCastReceiver(
        client: client,
        confirm: (_, _, _, _, _) async => false,
        play: (_, _, _, _, _, _) {
          plays++;
        },
      );
      await receiver.receive(_title(), _source, 0, 0, 42);
      expect(plays, 0);
      expect(client.reads, 1);
    },
  );

  test(
    'account change while the confirmation is open rejects acceptance',
    () async {
      final client = _NAS(), decision = Completer<bool>();
      var prompts = 0, plays = 0;
      final receiver = CinemaTVCastReceiver(
        client: client,
        confirm: (_, _, _, _, _) {
          prompts++;
          return decision.future;
        },
        play: (_, _, _, _, _, _) {
          plays++;
        },
      );
      final request = receiver.receive(_title(), _source, 0, 0, 42);
      await Future<void>.delayed(Duration.zero);
      expect(prompts, 1);
      client.account = _accountB;
      decision.complete(true);
      await request;
      expect(plays, 0);
      expect(client.reads, 2);
    },
  );

  test('no account cannot wake, prompt or play', () async {
    final client = _NAS()..account = null;
    var wakes = 0, prompts = 0, plays = 0;
    final receiver = CinemaTVCastReceiver(
      client: client,
      wakeScreensaver: () async {
        wakes++;
      },
      confirm: (_, _, _, _, _) async {
        prompts++;
        return true;
      },
      play: (_, _, _, _, _, _) {
        plays++;
      },
    );
    await receiver.receive(_title(), _source, 0, 0, 42);
    expect([wakes, prompts, plays], [0, 0, 0]);
  });

  test(
    'a second pending request does not create another confirmation',
    () async {
      final client = _NAS(), decision = Completer<bool>();
      var prompts = 0;
      final receiver = CinemaTVCastReceiver(
        client: client,
        confirm: (_, _, _, _, _) {
          prompts++;
          return decision.future;
        },
        play: (_, _, _, _, _, _) {},
      );
      expect(receiver.canReceive, isTrue);
      final first = receiver.receive(_title(), _source, 0, 0, 42);
      expect(receiver.canReceive, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(receiver.canReceive, isFalse);
      await receiver.receive(_title(), _source, 0, 0, 43);
      expect(prompts, 1);
      expect(client.reads, 1);
      decision.complete(false);
      await first;
      expect(receiver.canReceive, isTrue);
    },
  );

  test(
    'confirmation exception releases the gate for the next request',
    () async {
      var prompts = 0, plays = 0;
      final receiver = CinemaTVCastReceiver(
        client: _NAS(),
        confirm: (_, _, _, _, _) async {
          if (++prompts == 1) throw StateError('fixture');
          return true;
        },
        play: (_, _, _, _, _, _) {
          plays++;
        },
      );
      await receiver.receive(_title(), _source, 0, 0, 42);
      await receiver.receive(_title(), _source, 0, 0, 43);
      expect(prompts, 2);
      expect(plays, 1);
    },
  );

  test('NAS references must all belong to the current namespace', () async {
    var prompts = 0, plays = 0;
    final receiver = CinemaTVCastReceiver(
      client: _NAS(),
      confirm: (_, _, _, _, _) async {
        prompts++;
        return true;
      },
      play: (_, _, _, _, _, _) {
        plays++;
      },
    );
    String ref(String account) => nasMediaReference(
      namespace: account,
      id: 1,
      library: 2,
      path: '/movies/one.mkv',
    );
    await receiver.receive(
      _title(source: cinemaNASSource, url: ref(_accountB)),
      cinemaNASSource,
      0,
      0,
      0,
    );
    expect([prompts, plays], [0, 0]);
    await receiver.receive(
      _title(source: cinemaNASSource, url: ref(_accountA)),
      cinemaNASSource,
      0,
      0,
      0,
    );
    expect([prompts, plays], [1, 1]);
    await receiver.receive(_title(url: ref(_accountA)), _source, 0, 0, 0);
    expect(
      [prompts, plays],
      [1, 1],
      reason: 'A NAS reference cannot masquerade as an online source.',
    );
  });

  test(
    'invalid route, episode, source and position are rejected before prompting',
    () async {
      var prompts = 0;
      final receiver = CinemaTVCastReceiver(
        client: _NAS(),
        confirm: (_, _, _, _, _) async {
          prompts++;
          return true;
        },
        play: (_, _, _, _, _, _) => fail('must not play'),
      );
      for (final indices in [
        [-1, 0, 0],
        [1, 0, 0],
        [0, -1, 0],
        [0, 1, 0],
        [0, 0, -1],
        [0, 0, 604801],
      ]) {
        await receiver.receive(
          _title(),
          _source,
          indices[0],
          indices[1],
          indices[2],
        );
      }
      await receiver.receive(
        _title(),
        _source.copyWith(id: 'other-source'),
        0,
        0,
        0,
      );
      expect(prompts, 0);
    },
  );

  test('becoming inactive after accepting does not start playback', () async {
    var active = true, plays = 0;
    final receiver = CinemaTVCastReceiver(
      client: _NAS(),
      isActive: () => active,
      confirm: (_, _, _, _, _) async {
        active = false;
        return true;
      },
      play: (_, _, _, _, _, _) {
        plays++;
      },
    );
    await receiver.receive(_title(), _source, 0, 0, 0);
    expect(plays, 0);
  });

  test(
    'a player-route lifetime cannot keep the confirmation gate busy',
    () async {
      final lifetime = Completer<void>();
      var prompts = 0;
      final receiver = CinemaTVCastReceiver(
        client: _NAS(),
        confirm: (_, _, _, _, _) async {
          prompts++;
          return prompts == 1;
        },
        play: (_, _, _, _, _, _) => lifetime.future,
      );
      final first = receiver.receive(_title(), _source, 0, 0, 0);
      await Future<void>.delayed(Duration.zero);
      await receiver.receive(_title(), _source, 0, 0, 0);
      expect(prompts, 2);
      lifetime.complete();
      await first;
    },
  );
}
