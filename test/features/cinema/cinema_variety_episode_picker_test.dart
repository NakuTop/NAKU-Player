import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_show_picker.dart';
import 'package:kazumi/features/cinema/cinema_show_calendar.dart';
import 'package:kazumi/features/cinema/cinema_variety_episode.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_player_page.dart'
    show cinemaResumeSelection;
import 'package:kazumi/features/cinema/cinema_repository.dart';

CinemaSource source(CinemaTitle t) => CinemaSource(
  id: t.sourceId,
  name: t.sourceId,
  kind: CinemaSourceKind.maccms,
  url: 'https://${t.sourceId}.example',
);
CinemaTitle guide(
  String id,
  List<String> labels, {
  bool extra = false,
  String? title,
}) => CinemaTitle(
  id: 'one',
  sourceId: id,
  title: title ?? (extra ? '旅行节目第四季（加更版）' : '旅行节目第四季'),
  category: '大陆综艺',
  year: '2026',
  routes: [
    CinemaRoute(
      name: 'HLS',
      episodes: [
        for (final (i, e) in labels.indexed)
          CinemaEpisode(name: e, url: 'https://$id.example/$i'),
      ],
    ),
  ],
);
final terse = guide('terse', ['第7期上', '第7期上纯享', '第7期上纯享', '第8期上纯享', '第8期上纯享']);
final dated = guide('dated', [
  '20261121上',
  '20261121上纯享·辨方向',
  '20261121上纯享·猜地名',
  '20261121下纯享·辨方向',
]);
final supplement = guide('bonus', [
  '2026-11-21第七期上纯享·猜地名',
  '20261121第7期上·辨方向纯享',
  '20261121上纯享·猜地名',
  '第7期加更',
  '第7期花絮',
], extra: true);
final bridge = guide('bridge', ['20261121第7期上', '20261121第7期下']);
final works = [terse, dated, supplement, bridge];
final rows = CinemaShowGuide().build(works, source);
final catalogue = CinemaPlaybackCatalogue(
  title: terse,
  source: source(terse),
  variants: works,
  sources: works.map(source),
  repository: CinemaRepository(),
);
void main() {
  test(
    'additional bonus, anonymous pure cuts and dated previews retain distinct names',
    () {
      final travel = guide('travel', [
        '260905回顾特辑',
        '第10期下纯享',
        '第10期下纯享',
        '第1期上纯享',
        '加更第1期',
        '第1期还有加更',
        '第1期花絮特辑',
      ], title: '现在就出发第四季');
      final clips = CinemaShowGuide().build([travel], source);
      expect(clips.map((row) => row.displayLabel), [
        '第1期上 · 纯享',
        '第10期下 · 纯享 · 片段 1',
        '第10期下 · 纯享 · 片段 2',
        '第1期 · 加更版',
        '第1期 · 还有加更',
        '第1期 · 花絮特辑',
        '2026-09-05 · 回顾特辑',
      ]);
      expect(cinemaPlayingShowRow(clips, clips[2].candidate), same(clips[2]));
      final bonusOnly = guide('extraOnly', ['第1期加更版'], title: travel.title);
      expect(
        cinemaMatchPlaybackEpisode(
          current: clips[4].candidate,
          target: bonusOnly,
          routeIndex: 0,
        ),
        isNull,
      );
      expect(
        cinemaMatchPlaybackEpisode(
          current: clips[3].candidate,
          target: bonusOnly,
          routeIndex: 0,
        ),
        0,
      );
    },
  );

  test(
    'a later side series restarting at issue one cannot displace numbered main broadcasts',
    () {
      final one = guide('one', ['第 1 集 第1期：重逢', '真心话第1期'], title: '周末朋友');
      final two = guide('two', ['第1期'], title: one.title);
      final three = guide('three', ['20261022第1期'], title: one.title);
      CinemaShowCalendar.register(one, {
        'rows': [
          for (final date in ['20261022', '20261215'])
            {'issue': 1, 'date': date, 'half': '', 'edition': '正片'},
        ],
      });
      final rows = CinemaShowGuide().build([one, two, three], source);
      expect(rows.map((r) => r.displayLabel), ['第1期 · 重逢', '第1期 · 真心话']);
      expect(rows.first.info.section, CinemaShowSection.main);
      expect(rows.last.info.section, CinemaShowSection.special);
      expect(rows.first.day, '20261022');
    },
  );

  test(
    'equivalent main halves match without a calendar but conflicting days do not',
    () {
      final one = guide('mainA', ['第 12 集 第六期（下）：归来'], title: '远方有你');
      final two = guide('mainB', ['第6期上', '第6期下', '第6期加更版'], title: one.title);
      final current = CinemaPlaybackCandidate(
        title: one,
        source: source(one),
        routeIndex: 0,
        episodeIndex: 0,
      );
      expect(
        cinemaMatchPlaybackEpisode(
          current: current,
          target: two,
          routeIndex: 0,
        ),
        1,
      );
      final ambiguous = guide('mainC', ['第6期下', '第6期下'], title: one.title);
      expect(
        cinemaMatchPlaybackEpisode(
          current: current,
          target: ambiguous,
          routeIndex: 0,
        ),
        isNull,
      );
      final dated = guide('mainD', ['20260318第6期下'], title: one.title);
      final next = guide('mainE', ['20260319第6期下'], title: one.title);
      expect(
        cinemaMatchPlaybackEpisode(
          current: CinemaPlaybackCandidate(
            title: dated,
            source: source(dated),
            routeIndex: 0,
            episodeIndex: 0,
          ),
          target: next,
          routeIndex: 0,
        ),
        isNull,
      );
    },
  );

  test('same day and different edition numbers never alias', () {
    const title = '后会友期';
    final a = guide('long', [
      '第 4 集 第3期下：这一刻我等了好久',
      '第 16 集 第九期（下）',
      '第 20 集 20261218加更版',
      '第 21 集 20261218沉浸版上',
      '261218抢鲜版',
      '真心话第1期',
    ], title: title);
    final b = guide('short', [
      '第20261210期下',
      '沉浸版第10期上',
      '加更版第九期',
      '抢鲜版第9期',
    ], title: title);
    CinemaShowCalendar.register(a, {
      'rows': [
        {'issue': 9, 'date': '20261210', 'half': '下', 'edition': '正片'},
        {'issue': 9, 'date': '20261218', 'half': '', 'edition': '加更'},
        {'issue': 10, 'date': '20261218', 'half': '上', 'edition': '沉浸'},
        {'issue': 9, 'date': '20261218', 'half': '', 'edition': '抢鲜'},
      ],
    });
    final items = CinemaShowGuide().build([a, b], source);
    expect(
      items.map((e) => e.displayLabel),
      unorderedEquals([
        '第3期下 · 这一刻我等了好久',
        '第9期下',
        '第9期 · 加更版',
        '第10期上 · 沉浸版',
        '第9期 · 抢鲜版',
        '第1期 · 真心话',
      ]),
    );
    for (final (i, index) in [1, 3, 2, 4].indexed) {
      final current = CinemaPlaybackCandidate(
        title: b,
        source: source(b),
        routeIndex: 0,
        episodeIndex: i,
      );
      expect(
        cinemaPlayingShowRow(items, current)!.candidate.episodeIndex,
        index,
      );
      expect(
        cinemaMatchPlaybackEpisode(current: current, target: a, routeIndex: 0),
        index,
      );
    }
    expect(items.last.info.section, CinemaShowSection.special);
    expect(items[1].search, contains('20261210'));
    expect(items[1].search, contains('第 16 集'));
  });

  test(
    'provider sequence numbers, dates, part names and real subtitles stay distinct',
    () {
      final a = guide('names', [
        'EP04 第三期下：初见',
        '第 26 集 20261112第5期第5期下',
        '第6期（上）：真心话大冒险',
        '第7期正片（下）',
        '第9期加更版：第一次相遇',
        '第九期加更版：第二次见面',
        '第8期上纯享·猜谜',
      ]);
      final items = CinemaShowGuide().build([a], source);
      expect(
        items.map((r) => r.displayLabel),
        unorderedEquals([
          '第3期下 · 初见',
          '第5期下',
          '第6期上 · 真心话大冒险',
          '第7期下',
          '第9期 · 加更版 · 第一次相遇',
          '第9期 · 加更版 · 第二次见面',
          '第8期上 · 纯享 · 猜谜',
        ]),
      );
      expect(
        items.where((r) => r.info.section == CinemaShowSection.main).length,
        4,
      );
      expect(
        cinemaEpisodeDisplayName(
          const CinemaEpisode(name: 'EP03 - 新的一天', url: 'x'),
        ),
        '第3集 · 新的一天',
      );
      expect(
        cinemaEpisodeDisplayName(
          const CinemaEpisode(name: '第 27 集', seasonEpisode: 1, url: 'x'),
        ),
        '第1集',
      );
      expect(
        cinemaEpisodeDisplayName(const CinemaEpisode(name: '4K 国语', url: 'x')),
        '4K 国语',
      );
    },
  );

  test('Android extras navigate by edition after a source or date change', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final a = guide('first', [
      '第1期上',
      '第1期加更版',
      '第1期沉浸版',
      '第2期加更版',
      '第2期抢鲜版',
      '第2期沉浸版',
      '第2期下',
    ], title: '现在就出发 第四季');
    final b = guide('backup', ['加更版第一期'], title: a.title);
    final rows = CinemaShowGuide().build([a, b], source);
    final other = CinemaPlaybackCandidate(
      title: b, source: source(b), routeIndex: 0, episodeIndex: 0,
    );
    final playlist = CinemaShowPlaylist.forPlayback(other, rows);
    expect(playlist.rows.map((r) => r.displayLabel),
        ['第1期 · 加更版', '第2期 · 加更版']);
    expect(playlist.step(1)!.current.episodeIndex, 3);
    expect(playlist.step(1)!.step(1), isNull);
    expect(playlist.selected.contains(other), isTrue);
    final immersive = CinemaShowPlaylist.select(
        rows, rows.firstWhere((r) => r.group == '沉浸'));
    expect(immersive.step(1)!.current.episodeIndex, 5);
  });

  testWidgets(
    'Mac picker locates the exact edition after sorting, search and merge',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const title = '一起去旅行第二季';
      final a = guide('sourceA', [
        for (var i = 1; i <= 26; i++) '第$i期加更版',
        '第12期沉浸版',
      ], title: title);
      final b = guide('sourceB', ['加更版第十二期'], title: title);
      final items = CinemaShowGuide().build([a, b], source);
      final current = CinemaPlaybackCandidate(
        title: b,
        source: source(b),
        routeIndex: 0,
        episodeIndex: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaShowPicker(
              current: current,
              choices: items,
              reverse: true,
              select: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final active = find.widgetWithText(ListTile, '第12期 · 加更版');
      expect(tester.widget<ListTile>(active).selected, isTrue);
      expect(active.hitTestable(), findsOneWidget);
      await tester.enterText(find.byType(TextField), '第十二期 沉浸');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, '第12期 · 沉浸版'), findsOneWidget);
      expect(active, findsNothing);
      await tester.tap(find.byTooltip('定位当前集'));
      await tester.pumpAndSettle();
      expect(active.hitTestable(), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  test(
    'a missing main episode cannot match a bonus route or reuse its URL',
    () {
      final main = guide('numbered', ['第8期上']);
      final selected = CinemaPlaybackCandidate(
        title: main,
        source: source(main),
        routeIndex: 0,
        episodeIndex: 0,
      );
      CinemaRoute route(String name, String label) => CinemaRoute(
        name: name,
        episodes: [CinemaEpisode(name: label, url: selected.episode.url)],
      );
      final mixed = guide('mixed', []).copyWith(
        routes: [
          route('加更版 HLS', '第8期上'),
          route('HLS', '第8期上：会员版预告'),
          route('HLS', '第9期上'),
        ],
      );
      final newMain = guide('new-main', ['第八期上']);
      final catalogue = CinemaPlaybackCatalogue(
        title: main,
        source: source(main),
        variants: [mixed],
        sources: [source(main), source(mixed), source(newMain)],
        repository: CinemaRepository(),
      );
      expect(catalogue.matching(selected).map((c) => c.title.key), [main.key]);
      final shifted = main.copyWith(routes: mixed.routes);
      expect(cinemaRefreshedRoute(selected, shifted), isNull);
      expect(
        cinemaResumeSelection(
          shifted,
          CinemaHistory(
            title: main,
            routeIndex: 0,
            episodeIndex: 0,
            positionSeconds: 15,
            durationSeconds: 90,
            updatedAt: DateTime(2026),
          ),
        ),
        isNull,
      );
      catalogue.addVariants([newMain]);
      expect(
        catalogue.matching(selected).map((c) => c.title.key),
        unorderedEquals([main.key, newMain.key]),
      );
    },
  );

  testWidgets('a bonus-only catalogue holds the main tab empty', (
    tester,
  ) async {
    final extra = guide('extra-only', ['第8期']).copyWith(
      routes: [
        const CinemaRoute(
          name: '加更版 m3u8',
          episodes: [
            CinemaEpisode(name: '第8期', url: 'https://extra.example/8.m3u8'),
          ],
        ),
      ],
    );
    final choices = CinemaShowGuide().build([extra], source);
    expect(choices.single.info.section, CinemaShowSection.extra);
    CinemaShowPlaylist? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CinemaShowPicker(
            choices: choices,
            select: (value) => chosen = value,
          ),
        ),
      ),
    );
    expect(find.text('暂无正片'), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '加更'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile));
    expect(chosen!.section, CinemaShowSection.extra);
  });

  test(
    'same-name cuts are resolved by segment, date and part across editions',
    () {
      final cuts = rows
          .where((r) => r.info.section == CinemaShowSection.pure)
          .toList();
      expect(cuts.where((r) => r.label.contains('猜地名')).length, 1);
      expect(cuts.where((r) => r.label.contains('辨方向')).length, 2);
      expect(cuts.any((r) => r.label == '第7期上纯享'), false);
      expect(
        cuts
            .where((r) => r.label.startsWith('第8期上纯享'))
            .map((r) => r.label)
            .toSet()
            .length,
        2,
      );
      final pick = cuts.singleWhere((r) => r.label.contains('猜地名'));
      expect(pick.label, contains('第7期上'));
      final alternatives = catalogue.matching(pick.candidate);
      expect(
        alternatives.map((r) => r.episode.url),
        unorderedEquals([
          'https://dated.example/2',
          'https://bonus.example/0',
          'https://bonus.example/2',
        ]),
      );
      expect(
        catalogue
            .matching(
              cuts.firstWhere((r) => r.label.contains('片段 2')).candidate,
            )
            .length,
        1,
      );
    },
  );
  test(
    'only an evidenced broadcast date maps a numbered half to a date-only source',
    () {
      final ep = CinemaPlaybackCandidate(
        title: terse,
        source: source(terse),
        routeIndex: 0,
        episodeIndex: 0,
      );
      final matches = catalogue.matching(ep);
      expect(
        matches.where((c) => c.title.key == dated.key).single.episodeIndex,
        0,
      );
      expect(
        matches.any(
          (c) => c.episode.name.contains('下') || c.episode.name.contains('纯享'),
        ),
        false,
      );
    },
  );
  test(
    'provider numbering preserves both broadcast halves and excludes edits',
    () {
      final numbered = guide('numbered', ['第4期上', '第5期下']);
      final numberedDates = guide('numberedDates', [
        '第 16 集 20261105第4期上',
        '第 26 集 20261112第5期第5期下',
        '第 27 集 20261113第5期第6期下',
        '第 29 集 20261113沉浸版第5期下',
        '第 31 集 20261114抢鲜版第5期下',
      ]);
      final dates = guide('dates', [
        '20261105上',
        '20261105下',
        '20261112下',
        '20261113下',
        '20261114下',
      ]);
      final variants = [numbered, numberedDates, dates];
      final choices = CinemaShowGuide().build(variants, source);
      expect(
        choices
            .where((row) => row.info.section == CinemaShowSection.extra)
            .length,
        2,
      );
      final catalog = CinemaPlaybackCatalogue(
        title: numbered,
        source: source(numbered),
        variants: variants,
        sources: variants.map(source),
        repository: CinemaRepository(),
      );
      for (final (index, datedIndex) in [(0, 0), (1, 2)]) {
        expect(
          catalog
              .matching(
                CinemaPlaybackCandidate(
                  title: numbered,
                  source: source(numbered),
                  routeIndex: 0,
                  episodeIndex: index,
                ),
              )
              .map((match) => (match.source.id, match.episodeIndex)),
          unorderedEquals([
            ('numbered', index),
            ('numberedDates', index),
            ('dates', datedIndex),
          ]),
        );
      }
    },
  );
  test('only same-route named cuts can corroborate a date-only broadcast', () {
    final numbered = guide('numbered', ['第3期下', '第5期下']);
    final dated = guide('withCuts', [
      '20261025下',
      '20261025第3期下纯享·游戏',
      '20261108下',
      '20261108第5期下纯享·游戏',
    ]);
    final unrelated = guide('unrelated', ['20261024下', '20261108上']);
    final unsupported = guide('noBroadcastCut', ['20261024第3期下纯享·游戏']);
    final directEvidence = guide('numberedDate', ['20261109第5期下']);
    final variants = [numbered, dated, unrelated, unsupported, directEvidence];
    final catalog = CinemaPlaybackCatalogue(
      title: numbered,
      source: source(numbered),
      variants: variants,
      sources: variants.map(source),
      repository: CinemaRepository(),
    );
    for (final (index, corroborated) in [
      (0, ('withCuts', 0)),
      (1, ('numberedDate', 0)),
    ]) {
      expect(
        catalog
            .matching(
              CinemaPlaybackCandidate(
                title: numbered,
                source: source(numbered),
                routeIndex: 0,
                episodeIndex: index,
              ),
            )
            .map((match) => (match.source.id, match.episodeIndex)),
        unorderedEquals([('numbered', index), corroborated]),
      );
    }
  });
  testWidgets(
    'filters, cross-section search and selections keep original source indexes',
    (tester) async {
      CinemaShowPlaylist? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaShowPicker(choices: rows, select: (v) => selected = v),
          ),
        ),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, '纯享'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('猜地名').last);
      expect(selected!.current.episode.name, contains('猜地名'));
      await tester.enterText(find.byType(TextField), '第七期 辨方向');
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsOneWidget);
      await tester.tap(find.byType(ListTile));
      expect(selected!.current.episode.url, 'https://dated.example/1');
      expect(selected!.section, CinemaShowSection.pure);
      expect(
        selected!.step(1)!.current.episode.name,
        contains('猜地名'),
        reason: 'A search result keeps the full section as its play order.',
      );
      await tester.tap(find.widgetWithText(ChoiceChip, '正片'));
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的期数或片段'), findsOneWidget);
    },
  );
}
