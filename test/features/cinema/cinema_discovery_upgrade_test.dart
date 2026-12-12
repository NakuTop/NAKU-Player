import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_catalog_view.dart';
import 'package:kazumi/features/cinema/cinema_filters.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_home_cache.dart';
import 'package:kazumi/features/cinema/cinema_grouping.dart';
import 'package:kazumi/features/cinema/cinema_history_search.dart';

void main() {
  test(
    'history intent matches user-visible clues only and respects resume boundaries',
    () {
      CinemaHistory row(
        CinemaTitle title,
        int position,
        int duration,
        int order,
      ) => CinemaHistory(
        title: title,
        positionSeconds: position,
        durationSeconds: duration,
        routeIndex: 0,
        episodeIndex: 0,
        updatedAt: DateTime.utc(2026, 1, order),
      );
      final piano = row(
        const CinemaTitle(
          id: 'a',
          sourceId: 'cms',
          title: '海上钢琴师',
          category: '剧情片',
          aliases: 'The Legend of 1900',
          description: '在船上弹奏的钢琴家',
        ),
        20,
        200,
        11,
      );
      final newer = row(
        const CinemaTitle(
          id: 'b',
          sourceId: 'cms',
          title: '流星',
          category: '剧情片',
          description: '一名宇航员的回忆',
          director: '吴风',
        ),
        92,
        100,
        22,
      );
      final show = row(
        const CinemaTitle(
          id: 'c',
          sourceId: 'cms',
          title: '归来',
          category: '电视剧',
          routes: [
            CinemaRoute(
              name: 'source',
              episodes: [
                CinemaEpisode(name: '第二集 花开', url: 'https://private.example'),
              ],
            ),
          ],
        ),
        18,
        0,
        15,
      );
      List<CinemaHistory> search(String text) =>
          CinemaHistoryQuery.parse(text)!.matches([piano, newer, show]);
      expect(search('上次那部讲钢琴的船上的电影'), [piano]);
      expect(search('没看完的那集'), [show, piano]);
      expect(search('上次看的宇航员'), [newer]);
      expect(search('上次看的花开'), [show]);
      expect(search('上次 吴风'), [newer]);
      expect(search('上次 private'), isEmpty);
      expect(search('上次 Legend'), [piano]);
      for (final query in ['后会友期', '最近的远方', '上帝也疯狂', '西部世界第一季']) {
        expect(CinemaHistoryQuery.parse(query), isNull);
      }
    },
  );

  test(
    'undated programmes need distinct matching broadcast dates or credits',
    () {
      CinemaTitle show(String source, String year, List<String> days) =>
          CinemaTitle(
            id: '77',
            sourceId: source,
            title: '访友记',
            category: '综艺',
            year: year,
            routes: [
              CinemaRoute(
                name: 'road',
                episodes: [
                  for (final day in days)
                    CinemaEpisode(
                      name: day,
                      url: 'https://example.invalid/video',
                    ),
                ],
              ),
            ],
          );
      final sparse = show('a', '', ['第1集 2026-10-02上', '2026年10月3日']);
      final repeated = show('a', '', ['20261002上', '20261002下']);
      final current = show('b', '2026', ['20261002-01', '20261003-01']);
      final previous = show('c', '2025', ['20251002-01', '20251003-01']);
      expect(
        groupCinemaTitles([
          sparse,
          previous,
          current,
        ]).first.variants.map((v) => v.sourceId),
        ['a', 'b'],
      );
      expect(groupCinemaTitles([repeated, current]), hasLength(2));
      expect(groupCinemaTitles([sparse, previous]), hasLength(2));
      expect(
        groupCinemaTitles([
          sparse.copyWith(doubanId: '1234567'),
          current.copyWith(doubanId: '7654321'),
        ]),
        hasLength(2),
      );
    },
  );

  const rich = CinemaTitle(
    id: '67',
    sourceId: 'maccms-example',
    title: '望海',
    year: '2020',
    category: '剧情片',
    aliases: 'Ocean View',
    actors: '沈星',
    director: '李海',
    imdbId: 'tt1234567',
    routes: [CinemaRoute(name: 'old', episodes: [])],
  );
  const fresh = CinemaTitle(
    id: '67',
    sourceId: 'maccms-example',
    title: '望海',
    year: '2020',
    category: '剧情片',
    routes: [CinemaRoute(name: 'new', episodes: [])],
  );
  test(
    'rolling search preserves sparse same-provider metadata and replaces all routes',
    () {
      final first = mergeCinemaSearchPage([rich], [fresh]);
      final finalPage = mergeCinemaSearchPage(first, first);
      expect(identical(first, finalPage), isTrue);
      expect(first.single.actors, '沈星');
      expect(first.single.director, '李海');
      expect(first.single.routes.single.name, 'new');
      expect(first.single.imdbId, rich.imdbId);
      expect(CinemaLocalQuery('Ocean.View').accepts(first.single), isTrue);
      expect(CinemaLocalQuery('李海').accepts(first.single), isTrue);
      for (final item in [
        fresh.copyWith(year: '2026'),
        fresh.copyWith(year: ''),
        fresh.copyWith(category: '电视剧'),
        fresh.copyWith(imdbId: 'tt7654321'),
        fresh.copyWith(sourceId: 'other'),
        const CinemaTitle(
          id: '67',
          sourceId: 'maccms-example',
          title: '另一部电影',
          year: '2020',
        ),
      ]) {
        expect(item.withKnownIdentity(rich).actors, isEmpty);
      }
    },
  );

  test(
    'offline work index retains searchable credits and drops media URLs across reload',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'naku-catalogue-local',
      );
      addTearDown(() => root.delete(recursive: true));
      const source = CinemaSource(
        id: 'maccms-example',
        name: 'Example',
        kind: CinemaSourceKind.maccms,
        url: 'https://example.invalid/',
      );
      final first = CinemaHomeCache(directory: root);
      await first.indexWorks(source, [rich]);
      await first.indexWorks(source, [fresh]);
      final restored = CinemaHomeCache(directory: root);
      await restored.load();
      for (final query in ['沈星', 'Ocean View', '李海']) {
        expect(restored.searchWorks([source], query).single.routes, isEmpty);
      }
      expect(restored.searchWorks([source], 'Ocean View 第2季'), isEmpty);
    },
  );
}
