import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_grouping.dart';
import 'package:kazumi/features/cinema/cinema_library_identity.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/services/platform/naku_device.dart';

const _main = CinemaTitle(
  id: '459',
  sourceId: 'movie-channel',
  title: '克里夫·布斯的惊魂再冒险',
  category: '剧情片',
  year: '2026',
  doubanId: '300001',
  routes: [
    CinemaRoute(
      name: '蓝光',
      episodes: [
        CinemaEpisode(name: 'HD', url: 'https://example.org/feature.m3u8'),
      ],
    ),
  ],
);
CinemaTitle _supplement(CinemaTitle title, {String bv = 'BV1234567890'}) =>
    title.copyWith(
      id: 'bili-$bv',
      sourceId: cinemaDirectSource.id,
      routes: [
        CinemaRoute(
          name: 'B站',
          episodes: [
            CinemaEpisode(
              name: '正片',
              url: 'https://www.bilibili.com/video/$bv?cid=1',
            ),
          ],
        ),
      ],
    );

CinemaHistory _watch(CinemaTitle title, int day, int at) => CinemaHistory(
  title: title,
  routeIndex: 0,
  episodeIndex: 0,
  durationSeconds: title.isDirectMedia ? 13380 : 8760,
  positionSeconds: at,
  updatedAt: DateTime.utc(2026, 10, day),
  playedOriginal: !title.isDirectMedia,
);

void main() {
  test(
    'Mac public release and original show once after sync and restart, with both snapshots intact',
    () async {
      if (!Platform.isMacOS) return;
      final initialTV = NakuDevice.isTV;
      NakuDevice.isTV = false;
      addTearDown(() => NakuDevice.isTV = initialTV);
      final directory = await Directory.systemTemp.createTemp('mac-history-');
      addTearDown(() => directory.delete(recursive: true));
      CinemaStore create() {
        final store = CinemaStore(
          file: File('${directory.path}/library.json'),
          defaults: const [],
        );
        addTearDown(store.dispose);
        return store;
      }

      final linked = _supplement(_main.copyWith(category: '电影'));
      final store = create();
      await store.recordProgress(
        title: _main,
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: 495,
        durationSeconds: 8760,
        playedOriginal: true,
      );
      final before = await store.accountSyncRecords();
      final account = {
        ...before,
        'ch:${linked.key}': _watch(linked, 1, 18).toJson(),
      };
      expect(await store.applyAccountSync(before, account), isEmpty);
      expect(store.history.single.title.key, _main.key);
      final cold = create();
      await cold.load();
      expect(cold.history.single.title.key, _main.key);
      expect(cold.history.single.playedOriginal, isTrue);
      expect(cold.historyFor(linked)!.positionSeconds, 18);
      expect(cold.historyFor(_main)!.positionSeconds, 495);
      expect(await cold.accountSyncRecords(), account);
      expect((await cold.exportLibrary())['history'], hasLength(2));
      expect(cold.historyCacheKeys, containsAll([_main.key, linked.key]));
      expect(cold.history, same(cold.history));
      await cold.recordProgress(
        title: linked,
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: 30,
        durationSeconds: 13380,
      );
      expect(cold.history.single.title.key, _main.key);
      await cold.recordProgress(
        title: linked,
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: 970,
        durationSeconds: 13380,
      );
      expect(cold.history.single.title.key, linked.key);
      expect(cold.history.single.durationSeconds, 13380);
      expect(cold.history.single.positionSeconds, 970);
      expect(cold.historyFor(_main)!.playedOriginal, isTrue);
      await cold.recordProgress(
        title: _main,
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: 0,
        durationSeconds: 8760,
      );
      expect(cold.history.single.positionSeconds, 0);
      expect(cold.historyFor(linked)!.positionSeconds, 970);
      NakuDevice.isTV = true;
      expect(cold.history, hasLength(2));
    },
  );

  test(
    'padded Bili runtimes, other matched uploads and Archive do not create extra cards',
    () {
      final b = _supplement(_main);
      final c = _supplement(_main, bv: 'BV2234567890');
      final archive = _main.copyWith(
        sourceId: cinemaDirectSource.id,
        id: 'archive-id',
        routes: const [
          CinemaRoute(
            name: '公开片库',
            episodes: [
              CinemaEpisode(
                name: '正片',
                url: 'https://archive.org/download/item/item.mp4',
              ),
            ],
          ),
        ],
      );
      final rows = [
        _watch(_main, 4, 17),
        _watch(b, 3, 20),
        _watch(archive, 2, 40),
        _watch(c, 1, 80),
      ];
      expect(cinemaDisplayHistory(rows).single, same(rows.first));
      expect(cinemaDisplayHistory(rows.skip(1).toList()).single, same(rows[1]));
      expect(groupCinemaTitles(rows.map((row) => row.title)), hasLength(4));
    },
  );

  test(
    'seasons join across typography but the next season and a different episode keep their progress',
    () {
      CinemaTitle series(String id, String name) => CinemaTitle(
        id: id,
        sourceId: 'shows',
        title: name,
        category: '欧美剧',
        year: '2025',
      );
      final a = series('one', '流人 第一季');
      final b = _supplement(series('one', '流人-第1季'));
      final two = series('two', '流人第二季');
      final episode = _watch(b, 3, 19);
      final next = _watch(two, 1, 45);
      expect(cinemaDisplayHistory([episode, _watch(a, 2, 480), next]), [
        episode,
        next,
      ]);
    },
  );

  test(
    'same titles keep separate identities for remakes, conflicting IDs, TV adaptations, NAS, uploads and pasted links',
    () {
      final titles = [
        _main,
        _supplement(_main),
        _main.copyWith(id: 'old', year: '1970', doubanId: '21001'),
        _main.copyWith(id: 'other', doubanId: '21002'),
        _main.copyWith(id: 'tv', category: '欧美剧', doubanId: ''),
        _main.copyWith(id: 'file', sourceId: cinemaNASSource.id),
        _main.copyWith(
          id: 'bili-upload-BV1234567890',
          sourceId: cinemaDirectSource.id,
        ),
        _main.copyWith(id: 'private', sourceId: cinemaDirectSource.id),
      ];
      final result = cinemaDisplayHistory([
        for (final t in titles) _watch(t, 3, 96),
      ]);
      expect(result.map((row) => row.title.key), [
        titles.first.key,
        ...titles.skip(2).map((t) => t.key),
      ]);
    },
  );
  test(
    'ambiguous linked result cannot bridge two conflicting film identifiers',
    () {
      final unknown = _supplement(_main.copyWith(doubanId: ''));
      final other = _main.copyWith(id: 'other', doubanId: '500003');
      final rows = [
        _watch(unknown, 3, 31),
        _watch(other, 2, 125),
        _watch(_main, 1, 165),
      ];
      expect(cinemaDisplayHistory(rows), rows);
    },
  );
}
