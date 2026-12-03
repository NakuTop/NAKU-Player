import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/services/platform/naku_device.dart';

const customSource = CinemaSource(
  id: 'my-source',
  name: '我的来源',
  kind: CinemaSourceKind.maccms,
  url: 'https://personal.example/api.php/provide/vod/',
  enabled: false,
  requestHeaders: {'Referer': 'https://personal.example/'},
);

const favorite = CinemaTitle(
  id: 'film-8',
  sourceId: 'my-source',
  title: '保留的影片',
  year: '2014',
  routes: [
    CinemaRoute(
      name: '原始线路',
      episodes: [
        CinemaEpisode(name: '正片', url: 'https://media.example/movie.m3u8'),
      ],
    ),
  ],
);

Map<String, dynamic> legacyLibrary(List<CinemaSource> sources) => {
  'version': 1,
  'sources': sources.map((source) => source.toJson()).toList(),
  'favorites': [favorite.toJson()],
  'history': [
    CinemaHistory(
      title: favorite,
      routeIndex: 0,
      episodeIndex: 0,
      positionSeconds: 123,
      durationSeconds: 10144,
      updatedAt: DateTime.utc(2026, 10, 7, 8, 9),
    ).toJson(),
  ],
  'userLibraryNote': {'keep': true},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late File file;
  late File backup;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('cinema-source-upgrade-');
    file = File('${directory.path}/library-v1.json');
    backup = File('${file.path}.pre-0.3.0.bak');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  Future<String> writeLegacy(Map<String, dynamic> raw) async {
    final encoded = const JsonEncoder.withIndent('    ').convert(raw);
    await file.writeAsString(encoded);
    return encoded;
  }

  const oldFeifan = CinemaSource(
    id: 'maccms-feifan',
    name: '非凡影视',
    kind: CinemaSourceKind.maccms,
    url: 'http://ffzy5.tv/api.php/provide/vod/',
    enabled: false,
    requestHeaders: {'Referer': 'https://example.net/'},
  );

  test(
    'upgrades the built-in Feifan address without rewriting other settings',
    () async {
      final raw = legacyLibrary([customSource, oldFeifan]);
      (raw['sources'] as List)[1]['customNote'] = 'keep';
      final original = await writeLegacy(raw);
      final store = CinemaStore(
        file: file,
        sourcePacks: [cinemaFeifanHttpsPack],
      );
      addTearDown(store.dispose);
      await store.load();

      expect(store.sources.map((s) => s.id), ['my-source', oldFeifan.id]);
      final migrated = store.sources.last;
      expect(migrated.url, 'https://ffzy5.tv/api.php/provide/vod');
      expect(migrated.enabled, isFalse);
      expect(migrated.requestHeaders, oldFeifan.requestHeaders);
      expect(store.history.single.positionSeconds, 123);
      expect(store.favorites.single.key, favorite.key);
      expect(
        await File('${file.path}.pre-3.2.57.bak').readAsString(),
        original,
      );

      final saved = jsonDecode(await file.readAsString()) as Map;
      expect((saved['sources'] as List)[1]['customNote'], 'keep');
      expect(
        bundledCinemaSources.firstWhere((s) => s.id == oldFeifan.id).url,
        migrated.url,
      );
    },
  );

  test(
    'Feifan migration respects a custom address and a deleted preset',
    () async {
      final modified = oldFeifan.copyWith(url: 'http://ffzy5.tv/custom/');
      final similar = oldFeifan.copyWith(id: 'other-feifan');
      for (final sources in [
        [modified, similar],
        [similar],
      ]) {
        await writeLegacy(legacyLibrary(sources));
        final store = CinemaStore(
          file: file,
          sourcePacks: [cinemaFeifanHttpsPack],
        );
        try {
          await store.load();
          expect(
            store.sources.map((s) => s.toJson()),
            sources.map((s) => s.toJson()),
          );
        } finally {
          store.dispose();
        }
      }
    },
  );

  test(
    'withdraws 3.2.14 preset once and preserves source order and library',
    () async {
      const retired = CinemaSource(
        id: 'maccms-4kav',
        name: '4K-AV',
        kind: CinemaSourceKind.maccms,
        url: 'https://4k-av.com/',
      );
      final after = customSource.copyWith(
        id: 'after',
        url: 'https://second.example/api',
      );
      final raw = legacyLibrary([customSource, retired, after]);
      raw['appliedSourcePacks'] = ['cinema-sources-4kav-2026-11-20'];
      final original = await writeLegacy(raw);
      final store = CinemaStore(
        file: file,
        sourcePacks: [cinemaWithdrawFourkAVSourcePack],
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.lastError, isNull);
      expect(store.sources.map((s) => s.id), ['my-source', 'after']);
      expect(store.sources.first.enabled, false);
      expect(store.favorites.single.toJson(), favorite.toJson());
      expect(store.history.single.positionSeconds, 123);
      expect(
        await File('${file.path}.pre-3.2.15.bak').readAsString(),
        original,
      );
      final saved = jsonDecode(await file.readAsString()) as Map;
      expect(saved['userLibraryNote'], {'keep': true});
      expect(
        saved['appliedSourcePacks'],
        contains(cinemaWithdrawFourkAVSourcePack.id),
      );
      final reopened = CinemaStore(
        file: file,
        sourcePacks: [cinemaWithdrawFourkAVSourcePack],
      );
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.sources.map((s) => s.id), ['my-source', 'after']);
      expect(
        await file.readAsString(),
        const JsonEncoder.withIndent('  ').convert(saved),
      );
    },
  );

  test(
    'fresh defaults and direct 3.2.13 upgrades never add the withdrawn source',
    () async {
      expect(bundledCinemaSources.any((s) => s.id == 'maccms-4kav'), false);
      expect(
        bundledCinemaSourcePacks
            .expand((p) => p.sources)
            .any((s) => s.id == 'maccms-4kav'),
        false,
      );
      await writeLegacy(legacyLibrary([customSource]));
      final store = CinemaStore(
        file: file,
        sourcePacks: [cinemaWithdrawFourkAVSourcePack],
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.sources.single.id, customSource.id);
      expect(store.history.single.positionSeconds, 123);
    },
  );

  for (final hasCustomRuyi in [false, true]) {
    test(
      'Ruyi upgrade preserves the old playlist, disabled duplicates and later removal (custom: $hasCustomRuyi)',
      () async {
        final current = hasCustomRuyi
            ? customSource.copyWith(url: '${cinemaRuyiSource.url}/')
            : customSource;
        await writeLegacy({
          ...legacyLibrary([current]),
          'appliedSourcePacks': [cinema030SourcePack.id],
        });
        final store = CinemaStore(
          file: file,
          sourcePacks: [cinemaMacRuyiSourcePack],
        );
        addTearDown(store.dispose);
        await store.load();
        expect(store.history.single.positionSeconds, 123);
        expect(store.favorites.single.key, favorite.key);
        expect(store.sources.first.toJson(), current.toJson());
        expect(store.sources.map((s) => s.id), [
          current.id,
          if (!hasCustomRuyi) cinemaRuyiSource.id,
        ]);
        if (!hasCustomRuyi) {
          expect(store.sources.last.enabled, isTrue);
          await store.removeSource(cinemaRuyiSource.id);
        }
        await store.flush();
        final reopened = CinemaStore(
          file: file,
          sourcePacks: [cinemaMacRuyiSourcePack],
        );
        addTearDown(reopened.dispose);
        await reopened.load();
        expect(reopened.sources.single.toJson(), current.toJson());
      },
    );
  }

  test(
    'Zuid migration deduplicates custom URLs and preserves user settings',
    () async {
      final custom = customSource.copyWith(
        url: 'https://api.zuidapi.com/api.php/provide/vod',
      );
      await writeLegacy(legacyLibrary([custom]));
      final store = CinemaStore(
        file: file,
        sourcePacks: [cinemaZuidSourcePack],
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.sources.single.id, custom.id);
      expect(store.sources.single.enabled, false);
      expect(store.history.single.positionSeconds, 123);
    },
  );

  test(
    'Zuid is added once to existing libraries and stays removed after deletion',
    () async {
      await writeLegacy(legacyLibrary([customSource]));
      final store = CinemaStore(
        file: file,
        sourcePacks: [cinemaZuidSourcePack],
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.sources.last.id, 'maccms-zuid');
      expect(store.sources.last.enabled, true);
      await store.removeSource('maccms-zuid');
      final reopened = CinemaStore(
        file: file,
        sourcePacks: [cinemaZuidSourcePack],
      );
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.sources.single.id, customSource.id);
    },
  );

  test('bundled sources retain ordering and include Liangzi HLS', () {
    final sources = bundledCinemaSources;
    final filmLibrary =
        Platform.isMacOS || Platform.isAndroid || Platform.isWindows;
    final handset =
        defaultTargetPlatform == TargetPlatform.android && !NakuDevice.isTV;
    final expected = [
      'maccms-feifan',
      'maccms-juliang',
      'maccms-guangsu',
      'maccms-haohua',
      'maccms-wujin',
      'maccms-jisu',
      'maccms-ruyi',
      'maccms-zuid',
      if (filmLibrary) cinemaFilmLibrarySource.id,
      cinemaLiangziSource.id,
      if (handset) cinemaIKunSource.id,
    ];
    expect(sources.take(expected.length).map((source) => source.id), expected);
    expect(
      sources
          .skip(expected.length)
          .every((s) => s.kind == CinemaSourceKind.kazumi),
      true,
    );
    expect(cinema030SourcePack.sources.map((source) => source.url), [
      'https://jszyapi.com/api.php/provide/vod/',
      'https://cj.rycjapi.com/api.php/provide/vod',
      'https://360zy.com/api.php/provide/vod',
    ]);
    expect(cinema030SourcePack.sources.every((source) => source.enabled), true);
    expect(
      sources.firstWhere((source) => source.id == 'maccms-wujin').url,
      'https://api.wujinapi.me/api.php/provide/vod/',
    );
    for (final source in sources) {
      source.validate();
    }
  });

  void useAndroidDevice({bool television = false}) {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    final previousTV = NakuDevice.isTV;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    NakuDevice.isTV = television;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = previousPlatform;
      NakuDevice.isTV = previousTV;
    });
  }

  test('iKun is available on fresh Android handset libraries only', () async {
    useAndroidDevice(television: true);
    final television = CinemaStore(file: File('${directory.path}/tv.json'));
    addTearDown(television.dispose);
    await television.load();
    final expected = television.sources.map((source) => source.id).toList();
    expect(expected, isNot(contains(cinemaIKunSource.id)));
    expect(bundledCinemaSourcePacks, isNot(contains(cinemaIKunSourcePack)));

    NakuDevice.isTV = false;
    final phone = CinemaStore(file: file);
    addTearDown(phone.dispose);
    await phone.load();
    final lastFilmSource = television.sources.lastIndexWhere(
      (source) => source.kind == CinemaSourceKind.maccms,
    );
    expected.insert(lastFilmSource + 1, cinemaIKunSource.id);
    expect(phone.sources.map((source) => source.id), expected);
    expect(phone.sourceById(cinemaIKunSource.id)?.enabled, true);
    expect(
      phone.sourceById(cinemaIKunSource.id)?.url,
      'https://ikunzyapi.com/api.php/provide/vod/from/ikm3u8/at/json',
    );
    expect(bundledCinemaSourcePacks, contains(cinemaIKunSourcePack));
  });

  test('handset iKun migration preserves old order and user removal', () async {
    useAndroidDevice();
    final anime = bundledCinemaSources.firstWhere(
      (source) => source.kind == CinemaSourceKind.kazumi,
    );
    final original = [customSource, cinemaRuyiSource, anime];
    await writeLegacy({
      ...legacyLibrary(original),
      'appliedSourcePacks': [
        for (final pack in bundledCinemaSourcePacks)
          if (pack != cinemaIKunSourcePack) pack.id,
      ],
    });
    final phone = CinemaStore(file: file);
    addTearDown(phone.dispose);
    await phone.load();
    expect(phone.sources.map((source) => source.toJson()), [
      customSource.toJson(),
      cinemaRuyiSource.toJson(),
      cinemaIKunSource.toJson(),
      anime.toJson(),
    ]);
    expect(phone.favorites.single.key, favorite.key);
    expect(phone.history.single.positionSeconds, 123);

    await phone.removeSource(cinemaIKunSource.id);
    final reopened = CinemaStore(file: file);
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.sources.map((source) => source.toJson()), [
      for (final source in original) source.toJson(),
    ]);
  });

  for (final url in [
    'https://IKUNZYAPI.COM:443/api.php/provide/vod/#saved',
    'https://ikunzyapi.com/api.php/provide/vod/at/json',
    'https://ikunzyapi.com/api.php/provide/vod/from/ikm3u8/',
    'https://ikunzyapi.com/api.php/provide/vod/from/ikm3u8/at/json',
  ]) {
    test('handset iKun migration preserves a custom source at $url', () async {
      useAndroidDevice();
      final customIKun = customSource.copyWith(id: 'custom-ikun', url: url);
      final original = [customSource, customIKun, cinemaRuyiSource];
      await writeLegacy({
        ...legacyLibrary(original),
        'appliedSourcePacks': [
          for (final pack in bundledCinemaSourcePacks)
            if (pack != cinemaIKunSourcePack) pack.id,
        ],
      });
      final phone = CinemaStore(file: file);
      addTearDown(phone.dispose);
      await phone.load();
      expect(phone.sources.map((source) => source.toJson()), [
        for (final source in original) source.toJson(),
      ]);
      expect(phone.sourceById(cinemaIKunSource.id), isNull);
    });
  }

  test('handset iKun migration leaves unrelated endpoints distinct', () async {
    useAndroidDevice();
    const differentEndpoints = [
      'https://ikunzyapi.com/api.php/provide/vod?custom=1',
      'https://ikunzyapi.com:8443/api.php/provide/vod',
      'https://other.ikunzyapi.com/api.php/provide/vod',
      'https://ikunzyapi.com/api.php/provide/vod/from/custom',
      'http://ikunzyapi.com/api.php/provide/vod',
    ];
    final original = [
      for (final (index, url) in differentEndpoints.indexed)
        customSource.copyWith(id: 'custom-ikun-$index', url: url),
    ];
    await writeLegacy({
      ...legacyLibrary(original),
      'appliedSourcePacks': [
        for (final pack in bundledCinemaSourcePacks)
          if (pack != cinemaIKunSourcePack) pack.id,
      ],
    });
    final phone = CinemaStore(file: file);
    addTearDown(phone.dispose);
    await phone.load();
    expect(phone.sources.map((source) => source.toJson()), [
      for (final source in original) source.toJson(),
      cinemaIKunSource.toJson(),
    ]);
  });

  test(
    'Liangzi HLS migration appends the source once and preserves removal',
    () async {
      await writeLegacy(legacyLibrary([customSource]));
      final store = CinemaStore(
        file: file,
        sourcePacks: [cinemaLiangziSourcePack],
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.lastError, isNull);
      expect(store.sources.map((source) => source.toJson()), [
        customSource.toJson(),
        cinemaLiangziSource.toJson(),
      ]);
      expect(store.favorites.single.key, favorite.key);
      expect(store.history.single.positionSeconds, 123);
      await store.removeSource(cinemaLiangziSource.id);
      await store.flush();
      final reopened = CinemaStore(
        file: file,
        sourcePacks: [cinemaLiangziSourcePack],
      );
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.sources.single.toJson(), customSource.toJson());
    },
  );

  test(
    'current upgrade preserves library, persists removal and source order',
    () async {
      final old = [
        customSource.copyWith(id: 'maccms-modu'),
        customSource,
        cinema030SourcePack.sources.last,
      ];
      final raw = legacyLibrary(old);
      raw['appliedSourcePacks'] = [cinema030SourcePack.id];
      (raw['favorites'] as List).first['sourceId'] = 'maccms-modu';
      (raw['history'] as List).first['title']['sourceId'] = 'maccms-modu';
      (raw['sources'] as List)[1]['customNote'] = 'keep';
      final before = await writeLegacy(raw);
      final store = CinemaStore(
        file: file,
        sourcePacks: [cinema030SourcePack, cinema110SourcePack],
      );
      addTearDown(store.dispose);
      await store.load();
      expect(await File('${file.path}.pre-1.10.0.bak').readAsString(), before);
      expect(store.sources.map((s) => s.id), [
        'my-source',
        'maccms-feifan',
        'maccms-juliang',
      ]);
      expect(store.enabledSources.map((s) => s.id), [
        'maccms-feifan',
        'maccms-juliang',
      ]);
      await store.reorderMovieSources([
        'maccms-juliang',
        'my-source',
        'maccms-feifan',
      ]);
      await expectLater(
        store.reorderMovieSources(['maccms-juliang']),
        throwsFormatException,
      );
      final saved = jsonDecode(await file.readAsString()) as Map;
      expect(saved['favorites'], raw['favorites']);
      expect(saved['history'], raw['history']);
      expect((saved['sources'] as List)[1]['customNote'], 'keep');
      final restart = CinemaStore(
        file: file,
        sourcePacks: [cinema030SourcePack, cinema110SourcePack],
      );
      addTearDown(restart.dispose);
      await restart.load();
      expect(restart.sources.map((s) => s.id), [
        'maccms-juliang',
        'my-source',
        'maccms-feifan',
      ]);
      await restart.removeSource('maccms-feifan');
      final third = CinemaStore(
        file: file,
        sourcePacks: [cinema030SourcePack, cinema110SourcePack],
      );
      addTearDown(third.dispose);
      await third.load();
      expect(third.sources.map((s) => s.id), ['maccms-juliang', 'my-source']);
      expect(third.favorites.single.sourceId, 'maccms-modu');
      expect(third.history.single.positionSeconds, 123);
    },
  );

  test(
    'legacy upgrade backs up exact bytes and preserves all old data',
    () async {
      final oldSources = [
        for (final id in ['maccms-guangsu', 'maccms-haohua', 'maccms-wujin'])
          bundledCinemaSources.firstWhere((s) => s.id == id),
        customSource,
        ...bundledCinemaSources.where((s) => s.kind == CinemaSourceKind.kazumi),
      ];
      oldSources[0] = oldSources[0].copyWith(
        name: '我改过的光速',
        url: 'https://custom.example/my-api',
        enabled: false,
        requestHeaders: {'Referer': 'https://custom.example/'},
      );
      final raw = legacyLibrary(oldSources);
      (raw['sources'] as List).first['userNote'] = '原样保留';
      final before = await writeLegacy(raw);
      final store = CinemaStore(file: file, sourcePacks: [cinema030SourcePack]);
      addTearDown(store.dispose);

      await Future.wait([store.load(), store.load()]);

      expect(await backup.readAsString(), before);
      expect(
        store.sources.take(4).map((source) => source.toJson()),
        oldSources.take(4).map((source) => source.toJson()),
      );
      expect(
        store.sources.skip(4).take(3).map((source) => source.id),
        cinema030SourcePack.sources.map((source) => source.id),
      );
      expect(
        store.sources.skip(7).map((source) => source.id),
        oldSources.skip(4).map((source) => source.id),
      );
      expect(store.favorites.single.toJson(), favorite.toJson());
      expect(store.history.single.positionSeconds, 123);
      expect(store.history.single.durationSeconds, 10144);
      final after = jsonDecode(await file.readAsString()) as Map;
      expect(after['favorites'], raw['favorites']);
      expect(after['history'], raw['history']);
      expect(after['userLibraryNote'], raw['userLibraryNote']);
      final oldIds = oldSources.map((source) => source.id).toSet();
      expect(
        (after['sources'] as List).where(
          (source) => oldIds.contains(source['id']),
        ),
        raw['sources'],
      );
      expect(after['appliedSourcePacks'], [cinema030SourcePack.id]);
    },
  );

  test(
    'same ID and canonical URL preserve disabled or edited user sources',
    () async {
      final sameId = cinema030SourcePack.sources[0].copyWith(
        name: '我禁用并改址的极速',
        url: 'https://different.example/custom',
        enabled: false,
        requestHeaders: {'User-Agent': 'my-browser'},
      );
      final sameUrl = customSource.copyWith(
        id: 'my-360',
        url: 'https://360ZY.COM:443/api.php/provide/vod/#bookmark',
      );
      final raw = legacyLibrary([sameId, sameUrl]);
      await writeLegacy(raw);
      final store = CinemaStore(file: file, sourcePacks: [cinema030SourcePack]);
      addTearDown(store.dispose);
      await store.load();

      expect(store.sources.map((source) => source.id), [
        sameId.id,
        sameUrl.id,
        'maccms-ruyi',
      ]);
      expect(store.sources[0].toJson(), sameId.toJson());
      expect(store.sources[1].toJson(), sameUrl.toJson());
      expect(store.sourceById('maccms-360'), isNull);
      await store.removeSource(sameId.id);
      await store.removeSource(sameUrl.id);
      final restarted = CinemaStore(
        file: file,
        sourcePacks: [cinema030SourcePack],
      );
      addTearDown(restarted.dispose);
      await restarted.load();
      expect(restarted.sources.map((source) => source.id), ['maccms-ruyi']);
    },
  );

  test(
    'canonical query order is deduplicated without merging different hosts',
    () async {
      const existing = CinemaSource(
        id: 'mine',
        name: 'existing',
        kind: CinemaSourceKind.maccms,
        url: 'https://API.EXAMPLE:443/vod/?b=2&a=1#view',
      );
      const pack = CinemaSourcePack(
        id: 'test-query-pack',
        sources: [
          CinemaSource(
            id: 'duplicate',
            name: 'duplicate',
            kind: CinemaSourceKind.maccms,
            url: 'https://api.example/vod?a=1&b=2',
          ),
          CinemaSource(
            id: 'other-host',
            name: 'different host',
            kind: CinemaSourceKind.maccms,
            url: 'https://api.example.net/vod?a=1&b=2',
          ),
        ],
      );
      await writeLegacy(legacyLibrary([existing]));
      final store = CinemaStore(
        file: file,
        defaults: const [],
        sourcePacks: [pack],
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.sources.map((source) => source.id), ['mine', 'other-host']);
    },
  );

  test(
    'repeated loads do not rewrite or replace the original backup',
    () async {
      final original = await writeLegacy(legacyLibrary([customSource]));
      final first = CinemaStore(file: file, sourcePacks: [cinema030SourcePack]);
      addTearDown(first.dispose);
      await first.load();
      final migrated = await file.readAsString();
      final fileModified = await file.lastModified();
      final backupModified = await backup.lastModified();

      final second = CinemaStore(
        file: file,
        sourcePacks: [cinema030SourcePack],
      );
      addTearDown(second.dispose);
      await second.load();
      await second.load();
      expect(await file.readAsString(), migrated);
      expect(await file.lastModified(), fileModified);
      expect(await backup.readAsString(), original);
      expect(await backup.lastModified(), backupModified);
      expect(second.sources, hasLength(4));
    },
  );

  test(
    'removed new sources never return and the pack marker survives edits',
    () async {
      final before = await writeLegacy(legacyLibrary([customSource]));
      final store = CinemaStore(file: file, sourcePacks: [cinema030SourcePack]);
      addTearDown(store.dispose);
      await store.load();
      for (final source in cinema030SourcePack.sources) {
        await store.removeSource(source.id);
      }
      await store.saveSource(customSource.copyWith(name: '再次编辑'));
      await store.toggleFavorite(favorite);
      await store.flush();
      final restarted = CinemaStore(
        file: file,
        sourcePacks: [cinema030SourcePack],
      );
      addTearDown(restarted.dispose);
      await restarted.load();
      expect(restarted.sources.single.name, '再次编辑');
      expect(restarted.favorites, isEmpty);
      expect(restarted.history.single.positionSeconds, 123);
      expect(await backup.readAsString(), before);
      expect(
        (jsonDecode(await file.readAsString()) as Map)['appliedSourcePacks'],
        [cinema030SourcePack.id],
      );
    },
  );

  test(
    'custom defaults stay isolated, including a later normal reopening',
    () async {
      final store = CinemaStore(file: file, defaults: [customSource]);
      addTearDown(store.dispose);
      await store.load();
      expect(store.sources.single.id, customSource.id);
      await store.toggleFavorite(favorite);
      final restarted = CinemaStore(
        file: file,
        sourcePacks: [cinema030SourcePack],
      );
      addTearDown(restarted.dispose);
      await restarted.load();
      expect(restarted.sources.single.id, customSource.id);
      expect(await backup.exists(), isFalse);
    },
  );

  test(
    'custom defaults do not migrate a legacy file without explicit packs',
    () async {
      final before = await writeLegacy(legacyLibrary([customSource]));
      final store = CinemaStore(file: file, defaults: [customSource]);
      addTearDown(store.dispose);
      await store.load();
      expect(store.sources.single.id, customSource.id);
      expect(await file.readAsString(), before);
      expect(await backup.exists(), isFalse);
    },
  );

  test(
    'an existing backup is never replaced when a pack is first recorded',
    () async {
      await writeLegacy(legacyLibrary([customSource]));
      await backup.writeAsString('first upgrade backup');
      final store = CinemaStore(file: file, sourcePacks: [cinema030SourcePack]);
      addTearDown(store.dispose);
      await store.load();
      expect(await backup.readAsString(), 'first upgrade backup');
      expect(store.sources, hasLength(4));
    },
  );

  test(
    'failed atomic upgrade leaves old file and state intact, and can retry',
    () async {
      final before = await writeLegacy(legacyLibrary([customSource]));
      final blockedTemporary = Directory('${file.path}.tmp');
      await blockedTemporary.create();
      final store = CinemaStore(file: file, sourcePacks: [cinema030SourcePack]);
      addTearDown(store.dispose);
      await expectLater(store.load(), throwsA(isA<FileSystemException>()));
      expect(store.loaded, isFalse);
      expect(store.sources, isEmpty);
      expect(await file.readAsString(), before);
      expect(await backup.readAsString(), before);
      await blockedTemporary.delete();
      await store.load();
      expect(store.loaded, isTrue);
      expect(store.sources, hasLength(4));
      expect(await backup.readAsString(), before);
    },
  );

  test(
    'corrupt syntax and nested data remain byte-identical with no backup',
    () async {
      final invalidDocuments = <Object>[
        '{broken',
        {
          ...legacyLibrary([customSource]),
          'sources': [null],
        },
        {
          ...legacyLibrary([customSource]),
          'sources': [customSource.toJson(), customSource.toJson()],
        },
        {
          ...legacyLibrary([customSource]),
          'favorites': ['not a title'],
        },
        {
          ...legacyLibrary([customSource]),
          'favorites': [
            {...favorite.toJson(), 'id': ''},
          ],
        },
        {
          ...legacyLibrary([customSource]),
          'favorites': [
            {...favorite.toJson(), 'routes': null},
          ],
        },
        {
          ...legacyLibrary([customSource]),
          'favorites': [
            {
              ...favorite.toJson(),
              'routes': [
                {
                  'name': 'bad',
                  'episodes': [null],
                },
              ],
            },
          ],
        },
        {
          ...legacyLibrary([customSource]),
          'history': [
            {
              ...(legacyLibrary([customSource])['history'] as List).single,
              'positionSeconds': -1,
            },
          ],
        },
        {
          ...legacyLibrary([customSource]),
          'history': [
            {
              ...(legacyLibrary([customSource])['history'] as List).single,
              'updatedAt': 'not a date',
            },
          ],
        },
        {
          ...legacyLibrary([customSource]),
          'sources': [
            {...customSource.toJson(), 'enabled': 'false'},
          ],
        },
        {
          ...legacyLibrary([customSource]),
          'appliedSourcePacks': 'wrong type',
        },
        {
          ...legacyLibrary([customSource]),
          'appliedSourcePacks': ['', cinema030SourcePack.id],
        },
      ];
      for (final raw in invalidDocuments) {
        final before = raw is String ? raw : jsonEncode(raw);
        await file.writeAsString(before);
        final store = CinemaStore(
          file: file,
          sourcePacks: [cinema030SourcePack],
        );
        await expectLater(store.load(), throwsFormatException);
        await expectLater(
          store.saveSource(customSource),
          throwsFormatException,
        );
        expect(store.loaded, isFalse);
        expect(store.sources, isEmpty);
        expect(await file.readAsString(), before);
        expect(await backup.exists(), isFalse);
        expect(await File('${file.path}.tmp').exists(), isFalse);
        store.dispose();
      }
    },
  );
}
