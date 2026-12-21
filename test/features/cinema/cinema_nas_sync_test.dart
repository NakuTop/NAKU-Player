import 'dart:async';
import 'dart:convert';
import 'package:kazumi/pages/settings/sync/sync_settings_page.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/features/cinema/cinema_nas_page.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_nas_sync.dart';
import 'package:kazumi/features/cinema/cinema_nas_sync_model.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/modules/collect/collect_module.dart';
import 'package:kazumi/modules/history/history_module.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const account =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const deviceA = '00000000-0000-4000-8000-000000000001';
const deviceB = '00000000-0000-4000-8000-000000000002';
const movie = CinemaTitle(
  id: '1',
  sourceId: 'a',
  title: '电影',
  year: '2020',
  category: '电影',
);
const other = CinemaTitle(
  id: '2',
  sourceId: 'a',
  title: '剧集',
  year: '2021',
  category: '剧集',
);

class Paths extends PathProviderPlatform {
  Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _CountingStore extends CinemaStore {
  _CountingStore(File file) : super(file: file, defaults: []);

  int captures = 0;
  @override
  Future<Map<String, dynamic>> accountSyncRecords() {
    captures++;
    return super.accountSyncRecords();
  }
}

class Cloud extends CinemaNASClient {
  final Map<String, Map<String, dynamic>> revisions = {};
  bool fail = false, corrupt = false, loseAck = false;
  bool conditional = false;
  int unchangedPulls = 0;
  int pushes = 0;
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    if (method == 'savedLogin') return {};
    if (method == 'login') return {'namespace': account, 'name': 'Test NAS'};
    if (method == 'connectionInfo') return {};
    if (method == 'libraries') return {'media_lib_set_arr': []};
    if (method == 'catalog') return {'video_arr': [], 'is_last_page': true};
    if (fail) throw const SocketException('offline');
    if (method == 'syncPull') {
      final revision = 'rev-${revisions.length}';
      if (conditional && args?['revision'] == revision) {
        unchangedPulls++;
        return {
          'path': '/home/test/NakuPlayer',
          'revision': revision,
          'notModified': true,
        };
      }
      return {
        'path': '/home/test/NakuPlayer',
        if (conditional) 'revision': revision,
        'documents': corrupt
            ? ['bad-json']
            : [for (final v in revisions.values) v['document']],
      };
    }
    if (method == 'syncPush') {
      pushes++;
      final id = '${args!['device']}-${args['sequence']}';
      if (revisions.containsKey(id)) {
        expect(revisions[id]!['document'], args['document']);
      }
      revisions[id] = Map.from(args);
      if (loseAck) {
        loseAck = false;
        throw const SocketException("lost acknowledgment");
      }
      return {};
    }
    throw StateError(method);
  }
}

Future<void> settled(CinemaNASSync sync) async {
  for (var i = 0; i < 2000 && sync.busy; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(sync.busy, isFalse);
}

BangumiItem subject() => BangumiItem(
  id: 101,
  type: 2,
  name: 'Anime',
  nameCn: '动漫',
  summary: '',
  airDate: '2026-01-01',
  airWeekday: 1,
  rank: 1,
  images: {},
  tags: [],
  alias: [],
  ratingScore: 8,
  votes: 1,
  votesCount: [],
  info: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'two writers converge, deletions survive a stale third installation and wrong accounts fail',
    () {
      final a = CinemaNASSyncState(account, deviceA),
          b = CinemaNASSyncState(account, deviceB);
      a.observe({'cf:${movie.key}': movie.toJson()});
      b.observe({'cf:${other.key}': other.toJson()});
      a.merge(a.decode(b.encode()));
      b.merge(b.decode(a.encode()));
      expect(a.visible.length, 2);
      expect(b.visible, a.visible);
      a.baseline = Map.from(a.visible);
      a.observe({'cf:${other.key}': other.toJson()}, now: 100);
      b.merge(b.decode(a.encode()));
      expect(b.visible.containsKey('cf:${movie.key}'), isFalse);
      final stale = CinemaNASSyncState(
        account,
        '00000000-0000-4000-8000-000000000003',
      );
      stale.observe({'cf:${movie.key}': movie.toJson()});
      b.merge(b.decode(stale.encode()));
      expect(b.visible.containsKey('cf:${movie.key}'), isFalse);
      expect(
        () => CinemaNASSyncState('other', deviceB).decode(a.encode()),
        throwsFormatException,
      );
    },
  );
  test(
    'progress takes a complete latest episode snapshot and equal clocks converge',
    () {
      Map<String, dynamic> record(int ep, int pos) => CinemaHistory(
        title: movie,
        routeIndex: 0,
        episodeIndex: ep,
        positionSeconds: pos,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(10),
      ).toJson();
      final a = CinemaNASSyncState(account, deviceA),
          b = CinemaNASSyncState(account, deviceB);
      a.observe({'ch:${movie.key}': record(1, 300)});
      b.observe({'ch:${movie.key}': record(2, 20)});
      a.merge(a.decode(b.encode()));
      b.merge(b.decode(a.encode()));
      expect(a.visible, b.visible);
      expect(a.visible['ch:${movie.key}']['episodeIndex'], 2);
      expect(a.visible['ch:${movie.key}']['positionSeconds'], 20);
    },
  );

  test(
    'delayed old progress cannot replace a newer rewatch or deliberate deletion',
    () {
      final key = 'ch:${movie.key}';
      Map<String, dynamic> record(int watched, int position) => CinemaHistory(
        title: movie,
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: position,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(watched),
      ).toJson();
      final a = CinemaNASSyncState(account, deviceA),
          b = CinemaNASSyncState(account, deviceB);
      for (final state in [a, b]) {
        state.observe({key: record(10, 10)});
      }
      a.observe({key: record(20, 700)}, now: 10000);
      b.observe({key: record(30, 3)}, now: 100);
      // Earlier clients stamped delayed uploads using the upload time.
      a.entries[key]!['clock'] = 10000;
      b.merge(b.decode(a.encode()));
      expect(b.visible[key]['positionSeconds'], 3);
      a.merge(a.decode(b.encode()));
      expect(a.visible[key]['positionSeconds'], 3);
      b.observe({}, now: 11000);
      a.merge(a.decode(b.encode()));
      expect(a.visible.containsKey(key), isFalse);
      a.observe({key: record(25, 800)}, now: 12000);
      expect(a.visible.containsKey(key), isFalse);
      a.observe({key: record(13000, 2)});
      expect(a.visible[key]['positionSeconds'], 2);
    },
  );

  late Directory root;
  late PathProviderPlatform originalPaths;
  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('naku-nas-sync-');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = Paths(root.path);
    Hive.init('${root.path}/hive');
    await GStorage.init();
  });
  tearDownAll(() async {
    await Hive.close();
    PathProviderPlatform.instance = originalPaths;
    await root.delete(recursive: true);
  });
  test(
    'the visible history window never becomes a deletion on another device',
    () async {
      final store = CinemaStore(
        file: File('${root.path}/window.json'),
        defaults: [],
      );
      addTearDown(store.dispose);
      final histories = [
        for (var i = 0; i < 220; i++)
          CinemaHistory(
            title: CinemaTitle(
              id: '$i',
              sourceId: 'test',
              title: 'Film $i',
              category: '电影',
              year: '2020',
            ),
            routeIndex: 0,
            episodeIndex: 0,
            positionSeconds: i,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000 + i),
          ),
      ];
      final all = {
        for (final row in histories) 'ch:${row.title.key}': row.toJson(),
      };
      await store.restoreLibrary({
        'version': 1,
        'sources': [],
        'favorites': [],
        'history': histories.map((e) => e.toJson()).toList(),
      }, merge: false);
      expect(store.history.length, 200);
      Future<Map<String, dynamic>> capture() async => {
        for (final row in (await store.exportLibrary())['history'])
          'ch:${row['title']['sourceId']}::${row['title']['id']}': row,
      };
      final records = await store.accountSyncRecords();
      expect(records, await capture());
      records.values.first['title']['title'] = 'unrelated edit';
      expect(await store.accountSyncRecords(), await capture());
      final state = CinemaNASSyncState(account, deviceA);
      state.observe(all);
      expect(state.observe(await capture()), isFalse);
      expect(state.visible.length, 220);
      await store.removeHistory(histories.first.title);
      state.observe(await capture());
      expect(state.visible.length, 219);
      expect(
        state.entries.values.where((v) => v['deleted'] == true),
        hasLength(1),
      );
    },
  );

  test(
    'account sync uploads cinema and anime, restores another device, propagates removals, retries offline',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final cloud = Cloud();
      final a = CinemaStore(file: File('${root.path}/a.json'), defaults: []);
      await a.load();
      await a.toggleFavorite(movie);
      await a.recordProgress(
        title: movie,
        routeIndex: 0,
        episodeIndex: 2,
        positionSeconds: 123,
      );
      await GStorage.putCollectible(
        CollectedBangumi(
          subject(),
          DateTime.fromMillisecondsSinceEpoch(1234),
          2,
        ),
      );
      final anime = History(
        subject(),
        0,
        'test',
        DateTime.fromMillisecondsSinceEpoch(5678),
        '',
        '第1集',
      );
      await GStorage.histories.put(anime.key, anime);
      final sa = CinemaNASSync(
        a,
        client: cloud,
        file: File('${root.path}/sa.json'),
      );
      await sa.bind(account);
      await settled(sa);
      expect(sa.status, '全部历史和收藏已同步至 NAS');
      final documents = cloud.revisions.values
          .map((r) => r['document'] as String)
          .join();
      expect(documents, contains('af:101'));
      expect(documents, contains('ah:'));
      expect(documents, isNot(contains('password')));
      sa.pause();
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final b = CinemaStore(file: File('${root.path}/b.json'), defaults: []);
      await b.load();
      final sb = CinemaNASSync(
        b,
        client: cloud,
        file: File('${root.path}/sb.json'),
      );
      await sb.bind(account);
      await settled(sb);
      expect(b.favorites.single.key, movie.key);
      expect(b.history.single.positionSeconds, 123);
      expect(GStorage.collectibles.get(101)?.type, 2);
      expect(GStorage.histories.length, 1);
      await b.toggleFavorite(movie);
      await GStorage.deleteCollectible(101);
      cloud.fail = true;
      await sb.sync();
      expect(sb.status, contains('待同步'));
      expect(await File('${root.path}/sb.json').exists(), isTrue);
      cloud.fail = false;
      await sb.sync();
      await sa.bind(account);
      await settled(sa);
      expect(a.favorites, isEmpty);
      expect(GStorage.collectibles.isEmpty, isTrue);
      final before = cloud.pushes;
      await sa.bind(
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );
      await sa.sync();
      expect(cloud.pushes, before);
      expect(sa.status, contains('另一个'));
      sa.dispose();
      sb.dispose();
      await a.flush();
      await b.flush();
      a.dispose();
      b.dispose();
    },
  );
  testWidgets('NAS login exposes account sync status and disable control', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final cloud = Cloud();
    final store = CinemaStore(
      file: File('${root.path}/panel-library.json'),
      defaults: [],
    );
    await tester.runAsync(() => store.load());
    final sync = CinemaNASSync(
      store,
      client: cloud,
      file: File('${root.path}/panel-sync.json'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CinemaNASPage(client: cloud, store: store, sync: sync),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'NAS 账号'), 'viewer');
    await tester.enterText(find.widgetWithText(TextField, 'NAS 密码'), 'fixture');
    await tester.ensureVisible(find.text('连接影视中心'));
    await tester.runAsync(() async {
      await tester.tap(find.text('连接影视中心'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    for (var i = 0; i < 100 && (sync.lastSuccess == null || sync.busy); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('账号与统一同步设置'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    tester.view.physicalSize = const Size(360, 720);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.7)),
          child: child!,
        ),
        home: SyncSettingsPage(sync: sync),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('自动同步历史与收藏'), findsOneWidget);
    expect(find.text('已同步 · 刚刚'), findsOneWidget, reason: sync.status);
    final primary = find.byKey(const ValueKey('nas-sync-now'));
    expect(tester.widget<FilledButton>(primary).enabled, isTrue);
    expect(find.widgetWithText(TextButton, '管理 NAS 账号'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(sync.enabled, isFalse);
    for (final offline in [true, false]) {
      cloud.fail = offline;
      await tester.tap(primary);
      await tester.pump();
      expect(find.text('正在同步…'), findsOneWidget);
      for (var i = 0; i < 100 && sync.busy; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(sync.busy, isFalse);
      await tester.pumpAndSettle();
      expect(find.text(offline ? '同步失败' : '已同步 · 刚刚'), findsOneWidget);
      expect(
        find.descendant(
          of: primary,
          matching: find.text(offline ? '重试' : '立即同步'),
        ),
        findsOneWidget,
      );
      expect(sync.status, offline ? contains('待同步') : '全部历史和收藏已同步至 NAS');
      expect(sync.enabled, isFalse);
    }
    await tester.pumpWidget(const SizedBox());
    sync.dispose();
    await tester.runAsync(() => store.flush());
    store.dispose();
  });
  test(
    'manual retry joins a running pull and works with auto sync off after restart',
    () async {
      final library = CinemaStore(
        file: File('${root.path}/tv-manual-library.json'),
        defaults: [],
      );
      final file = File('${root.path}/tv-manual-sync.json');
      final started = Completer<void>();
      final release = Completer<void>();
      var pulls = 0;
      final cloud = CinemaNASClient(
        invoke: (method, _) async {
          if (method == 'syncPush') return {};
          expect(method, 'syncPull');
          if (++pulls == 2) {
            started.complete();
            await release.future;
            throw const SocketException('temporary disconnect');
          }
          return {'documents': <String>[]};
        },
      );
      var sync = CinemaNASSync(library, client: cloud, file: file);
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        sync.dispose();
        await library.flush();
        library.dispose();
      });
      await sync.bind(account);
      await settled(sync);
      expect(pulls, 1);
      final background = sync.sync();
      await started.future;
      var joinedFinished = false;
      final manual = sync.syncNow().then((_) {
        joinedFinished = true;
      });
      await Future<void>.delayed(Duration.zero);
      final waitedForNAS = !joinedFinished;
      release.complete();
      await Future.wait([background, manual]);
      expect(waitedForNAS, isTrue);
      expect(pulls, 2);
      expect(sync.status, contains('待同步'));
      await sync.setEnabled(false);
      sync.dispose();
      sync = CinemaNASSync(library, client: cloud, file: file);
      await sync.start();
      await sync.refresh();
      expect(pulls, 2);
      expect(sync.enabled, isFalse);
      await sync.syncNow();
      expect(pulls, 3);
      expect(sync.enabled, isFalse);
      expect(sync.account, account);
      expect(sync.status, '全部历史和收藏已同步至 NAS');
      sync.pause();
      await sync.syncNow();
      expect(pulls, 3);
    },
  );

  test(
    'unchanged NAS revisions skip document transfer and still upload local edits',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final cloud = Cloud()..conditional = true;
      final store = CinemaStore(
        file: File('${root.path}/conditional-library.json'),
        defaults: [],
      );
      final sync = CinemaNASSync(
        store,
        client: cloud,
        file: File('${root.path}/conditional-sync.json'),
      );
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind(account);
      await settled(sync);
      final previousPushes = cloud.pushes;
      await store.toggleFavorite(movie);
      await sync.sync();
      expect(cloud.unchangedPulls, 1);
      expect(cloud.pushes, previousPushes + 1);
      expect(
        cloud.revisions.values.last['document'],
        contains('cf:${movie.key}'),
      );
      expect(sync.status, '全部历史和收藏已同步至 NAS');
    },
  );
  test(
    'idle polls still pull but avoid rebuilding the local library',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final cloud = Cloud()..conditional = true;
      final store = _CountingStore(File('${root.path}/idle.json'));
      await store.toggleFavorite(movie);
      await store.setExtra('largeUnrelatedSetting', List.filled(4096, 'text'));
      expect(await store.accountSyncRecords(), {
        'cf:${movie.key}': movie.toJson(),
      });
      final sync = CinemaNASSync(
        store,
        client: cloud,
        file: File('${root.path}/idle-sync.json'),
      );
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind(account);
      await settled(sync);
      await sync.sync(); // Observe the revision produced by our first push.
      final initial = store.captures;
      final pulls = cloud.unchangedPulls;
      for (var poll = 0; poll < 12; poll++) {
        await sync.sync();
      }
      expect(cloud.unchangedPulls, pulls + 12);
      expect(store.captures, initial);
      expect(cloud.pushes, 1);
      await sync.syncNow();
      expect(store.captures, initial + 1);
      cloud.fail = true;
      await sync.sync();
      expect(sync.needsAttention, isTrue);
      cloud.fail = false;
      await sync.sync();
      expect(store.captures, initial + 2);

      await GStorage.putCollectible(
        CollectedBangumi(
          subject(),
          DateTime.fromMillisecondsSinceEpoch(1234),
          2,
        ),
      );
      await sync.sync();
      expect(cloud.pushes, 2);
      expect(cloud.revisions.values.last['document'], contains('af:101'));
      await GStorage.collectibles.clear();
    },
  );

  test('edits during a clean pull survive remote changes', () async {
    await GStorage.histories.clear();
    await GStorage.collectibles.clear();
    final store = _CountingStore(File('${root.path}/during-pull.json'));
    final remote = CinemaNASSyncState(account, deviceB);
    remote.observe({'cf:${other.key}': other.toJson()});
    var pulls = 0;
    final pushes = <String>[];
    final cloud = CinemaNASClient(
      invoke: (method, args) async {
        if (method == 'syncPush') {
          pushes.add(args!['document'] as String);
          return {};
        }
        expect(method, 'syncPull');
        if (++pulls == 1) {
          return {'revision': 'before', 'documents': <String>[]};
        }
        await store.toggleFavorite(movie);
        return {
          'revision': 'after',
          'documents': [remote.encode()],
        };
      },
    );
    final sync = CinemaNASSync(
      store,
      client: cloud,
      file: File('${root.path}/during-pull-sync.json'),
    );
    addTearDown(() async {
      sync.dispose();
      await store.flush();
      store.dispose();
    });
    await sync.bind(account);
    await settled(sync);
    await sync.sync();
    expect(sync.needsAttention, isFalse);
    expect(
      store.favorites.map((item) => item.key),
      unorderedEquals([movie.key, other.key]),
    );
    expect(pushes.single, contains('cf:${movie.key}'));
    expect(pushes.single, contains('cf:${other.key}'));
  });

  test(
    'manual pull transfers only new remote snapshots without uploading them again',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final first = CinemaNASSyncState(account, deviceA)
        ..observe({'cf:${movie.key}': movie.toJson()});
      final second = CinemaNASSyncState(account, deviceB)
        ..observe({'cf:${other.key}': other.toJson()});
      final tokenA = List.filled(32, 'a').join();
      final tokenB = List.filled(32, 'b').join();
      var pulls = 0;
      var pushes = 0;
      final client = CinemaNASClient(
        invoke: (method, args) async {
          if (method == 'syncPush') {
            pushes++;
            return {};
          }
          expect(method, 'syncPull');
          if (++pulls == 1) {
            expect(args?['snapshots'], isEmpty);
            return {
              'revision': 'rev-a',
              'snapshots': [tokenA],
              'documents': [first.encode()],
            };
          }
          if (pulls == 3) {
            expect(args?['revision'], 'rev-b');
            expect(args?['snapshots'], [tokenA, tokenB]);
            return {'revision': 'rev-b', 'notModified': true};
          }
          expect(args?['revision'], 'rev-a');
          expect(args?['snapshots'], [tokenA]);
          return {
            'revision': 'rev-b',
            'snapshots': [tokenA, tokenB],
            'documents': [second.encode()],
          };
        },
      );
      final store = CinemaStore(
        file: File('${root.path}/delta-library.json'),
        defaults: [],
      );
      final file = File('${root.path}/delta-sync.json');
      var sync = CinemaNASSync(store, client: client, file: file);
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind(account);
      await settled(sync);
      expect(store.favorites.map((title) => title.key), [movie.key]);
      await sync.sync();
      expect(
        store.favorites.map((title) => title.key),
        unorderedEquals([movie.key, other.key]),
      );
      expect(pushes, 0);
      expect(sync.status, '全部历史和收藏已同步至 NAS');
      sync.dispose();
      sync = CinemaNASSync(store, client: client, file: file);
      await sync.start();
      await settled(sync);
      expect(pulls, 3);
      expect(pushes, 0);
      expect(sync.status, '全部历史和收藏已同步至 NAS');
    },
  );
  Future<bool> preservesCheckpoint(File file, String bytes) async {
    await for (final entry in file.parent.list()) {
      if (entry is File &&
          entry.path.startsWith('${file.path}.recovery-') &&
          entry.path.endsWith('.bak') &&
          await entry.readAsString() == bytes) {
        return true;
      }
    }
    return false;
  }

  test(
    'damaged checkpoint replays separately validated pending bytes only after NAS pull',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final store = CinemaStore(
        file: File('${root.path}/read-recovery-library.json'),
        defaults: [],
      );
      await store.load();
      await store.toggleFavorite(movie);
      final file = File('${root.path}/read-recovery-state.json');
      final cloud = Cloud()..loseAck = true;
      var sync = CinemaNASSync(store, client: cloud, file: file);
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind(account);
      await settled(sync);
      sync.dispose();
      final original = jsonDecode(await file.readAsString()) as Map;
      final pending = original['pending'] as Map;
      final damaged = jsonEncode({...original, 'document': '{'});
      await file.writeAsString(damaged, flush: true);
      final operations = <String>[];
      final api = CinemaNASClient(
        invoke: (method, args) {
          operations.add(method);
          return cloud.call(method, args);
        },
      );
      sync = CinemaNASSync(store, client: api, file: file);
      await sync.bind('b' * 64);
      await settled(sync);
      expect(operations, isEmpty);
      expect(await file.readAsString(), damaged);
      await sync.bind(account);
      await settled(sync);
      await sync.syncNow();
      expect(sync.status, '全部历史和收藏已同步至 NAS');
      expect(operations.first, 'syncPull');
      expect(cloud.revisions, hasLength(1));
      expect(await preservesCheckpoint(file, damaged), isTrue);
      final recovered = jsonDecode(await file.readAsString()) as Map;
      expect(recovered['device'], original['device']);
      expect(recovered['sequence'], pending['sequence']);
      expect(recovered['pending'], isNull);
      expect(store.favorites.single.key, movie.key);
    },
  );

  test(
    'truncated v1 for this account rebuilds a new writer and merges cloud and local work',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final store = CinemaStore(
        file: File('${root.path}/recover-trunc-library.json'),
        defaults: [],
      );
      await store.load();
      await store.toggleFavorite(movie);
      final file = File('${root.path}/recover-trunc-state.json');
      final cloud = Cloud();
      final remote = CinemaNASSyncState(account, deviceB)
        ..observe({'cf:${other.key}': other.toJson()});
      cloud.revisions['$deviceB-1'] = {
        'device': deviceB,
        'sequence': 1,
        'document': remote.encode(),
      };
      const damaged =
          '{"version":1,"account":"$account","device":"$deviceA","document":"{';
      await file.writeAsString(damaged, flush: true);
      var networkAvailable = false;
      final requests = <String>[];
      final api = CinemaNASClient(
        invoke: (method, args) {
          requests.add(method);
          cloud.fail = !networkAvailable;
          return cloud.call(method, args);
        },
      );
      var sync = CinemaNASSync(store, client: api, file: file);
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind(account);
      await settled(sync);
      expect(requests, everyElement('syncPull'));
      expect(store.favorites.single.key, movie.key);
      expect(cloud.pushes, 0);
      // A power cut or reboot before the NAS is available must not lose
      // the recovery marker or permit an upload before its first full pull.
      sync.dispose();
      sync = CinemaNASSync(store, client: api, file: file);
      await sync.bind(account);
      await settled(sync);
      expect(requests, everyElement('syncPull'));
      expect(cloud.pushes, 0);
      networkAvailable = true;
      await sync.syncNow();
      expect(sync.status, '全部历史和收藏已同步至 NAS');
      expect(
        store.favorites.map((t) => t.key),
        unorderedEquals([movie.key, other.key]),
      );
      expect(await preservesCheckpoint(file, damaged), isTrue);
      final restored = jsonDecode(await file.readAsString()) as Map;
      expect(restored['device'], isNot(deviceA));
      final emitted = jsonDecode(restored['document'] as String) as Map;
      expect(
        (emitted['entries'] as Map).values.every((e) => e['deleted'] == false),
        isTrue,
      );
    },
  );

  test(
    'a broken baseline cannot create deletions or resurrect an existing cloud tombstone',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final store = CinemaStore(
        file: File('${root.path}/repair-baseline-library.json'),
        defaults: [],
      );
      await store.load();
      await store.toggleFavorite(movie);
      final file = File('${root.path}/repair-baseline-state.json');
      final old = CinemaNASSyncState(account, deviceA)
        ..observe({'cf:${movie.key}': movie.toJson()});
      final remote = CinemaNASSyncState(account, deviceB)
        ..observe({'cf:${movie.key}': movie.toJson()})
        ..observe({}, now: 100);
      final cloud = Cloud();
      cloud.revisions['$deviceB-1'] = {'document': remote.encode()};
      final damaged = jsonEncode({
        'version': 1,
        'account': account,
        'device': deviceA,
        'sequence': 1,
        'document': old.encode(),
        'baseline': 42,
        'enabled': false,
        'initialized': true,
        'pullRevision': 'stale-version',
        'pullSnapshots': ['c' * 32],
        'lastSuccess': 1700000000,
      });
      await file.writeAsString(damaged, flush: true);
      final requests = <Map<String, dynamic>>[];
      final api = CinemaNASClient(
        invoke: (method, args) {
          if (method == 'syncPull') requests.add(Map.of(args!));
          return cloud.call(method, args);
        },
      );
      final sync = CinemaNASSync(store, client: api, file: file);
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind(account);
      expect(sync.enabled, isFalse);
      expect(cloud.pushes, 0);
      await sync.syncNow();
      expect(requests.first['revision'], isNull);
      expect(requests.first['snapshots'], isEmpty);
      expect(store.favorites, isEmpty);
      for (final saved in cloud.revisions.values) {
        final text = saved['document'] as String;
        final decoded = old.decode(text);
        expect(decoded['cf:${movie.key}']?['deleted'], isTrue);
      }
      expect(await preservesCheckpoint(file, damaged), isTrue);
    },
  );

  test(
    'unknown-version checkpoint is left untouched even when a temporary v1 has the current account',
    () async {
      final store = CinemaStore(
        file: File('${root.path}/repair-future-library.json'),
        defaults: [],
      );
      final file = File('${root.path}/repair-future-state.json');
      const future = '{"version":2,"account":"$account"}';
      await file.writeAsString(future, flush: true);
      final doc = CinemaNASSyncState(account, deviceA);
      await File('${file.path}.tmp').writeAsString(
        jsonEncode({
          'version': 1,
          'account': account,
          'device': deviceA,
          'sequence': 0,
          'document': doc.encode(),
          'baseline': {},
          'initialized': true,
        }),
      );
      var calls = 0;
      final client = CinemaNASClient(
        invoke: (_, _) async {
          calls++;
          return {};
        },
      );
      final sync = CinemaNASSync(store, client: client, file: file);
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind(account);
      await sync.syncNow();
      expect(calls, 0);
      expect(await file.readAsString(), future);
    },
  );
  test(
    'an intact same-account atomic temp checkpoint can recover an unreadable primary',
    () async {
      await GStorage.histories.clear();
      await GStorage.collectibles.clear();
      final store = CinemaStore(
        file: File('${root.path}/repair-temp-library.json'),
        defaults: [],
      );
      final file = File('${root.path}/repair-temp-state.json');
      const damaged = '{"version":1,"account":';
      await file.writeAsString(damaged, flush: true);
      final doc = CinemaNASSyncState(account, deviceA);
      await File('${file.path}.tmp').writeAsString(
        jsonEncode({
          'version': 1,
          'account': account,
          'device': deviceA,
          'sequence': 7,
          'document': doc.encode(),
          'baseline': {},
          'initialized': true,
          'enabled': false,
        }),
      );
      final cloud = Cloud();
      final sync = CinemaNASSync(store, client: cloud, file: file);
      addTearDown(() async {
        sync.dispose();
        await store.flush();
        store.dispose();
      });
      await sync.bind('b' * 64);
      await sync.syncNow();
      expect(cloud.pushes, 0);
      expect(await file.readAsString(), damaged);
      await sync.bind(account);
      await sync.syncNow();
      expect(sync.status, '全部历史和收藏已同步至 NAS');
      expect(sync.enabled, isFalse);
      final restored = jsonDecode(await file.readAsString()) as Map;
      expect(restored['device'], deviceA);
      expect(restored['sequence'], 7);
      expect(await preservesCheckpoint(file, damaged), isTrue);
    },
  );
  test('restart retries the exact unacknowledged immutable revision', () async {
    final cloud = Cloud()..loseAck = true;
    final store = CinemaStore(
      file: File('${root.path}/restart-library.json'),
      defaults: [],
    );
    await store.load();
    await store.toggleFavorite(movie);
    final file = File('${root.path}/restart-sync.json');
    final first = CinemaNASSync(store, client: cloud, file: file);
    await first.bind(account);
    await settled(first);
    expect(first.status, contains('待同步'));
    final durable = jsonDecode(await file.readAsString()) as Map;
    expect(durable['pending'], isNotNull);
    final before = cloud.revisions.length;
    first.dispose();
    final restarted = CinemaNASSync(store, client: cloud, file: file);
    await restarted.start();
    await settled(restarted);
    expect(restarted.status, '全部历史和收藏已同步至 NAS');
    expect(cloud.revisions.length, before);
    expect((jsonDecode(await file.readAsString()) as Map)['pending'], isNull);
    restarted.dispose();
    await store.flush();
    store.dispose();
  });
  test(
    'corrupt remote does not erase local records; conditional apply preserves a racing edit',
    () async {
      final store = CinemaStore(
        file: File('${root.path}/race.json'),
        defaults: [],
      );
      await store.load();
      await store.toggleFavorite(movie);
      final cloud = Cloud()..corrupt = true;
      final sync = CinemaNASSync(
        store,
        client: cloud,
        file: File('${root.path}/race-sync.json'),
      );
      await sync.bind(account);
      await settled(sync);
      expect(sync.status, contains('校验失败'));
      expect(store.favorites.single.key, movie.key);
      final old = {'cf:${movie.key}': movie.toJson()};
      await store.toggleFavorite(movie);
      await store.toggleFavorite(other);
      final skipped = await store.applyAccountSync(old, {});
      expect(skipped, contains('cf:${movie.key}'));
      expect(store.favorites.single.key, other.key);
      sync.dispose();
      await store.flush();
      store.dispose();
    },
  );
}
