import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_show_picker.dart';
import 'package:kazumi/features/cinema/cinema_variety_episode.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'cinema_variety_episode_picker_test.dart' show guide, source;

void main() {
  test('a mixed 12-issue schedule keeps 24 main halves across 240 uploads', () {
    final sources = <CinemaTitle>[];
    for (var route = 0; route < 4; route++) {
      final names = <String>[];
      for (var issue = 1; issue <= 12; issue++) {
        final n = issue.toString().padLeft(2, '0');
        final day = '202607$n';
        names.addAll(['第$issue期加更', '第$issue期预告', '第$issue期纯享·独唱']);
        for (final half in ['上', '下']) {
          names.add(
            [
              '第$issue期$half',
              '$day 第$n期（$half）',
              '2026/07/$n 正片【$half】',
              'EP$n $n期 $half半场',
            ][route],
          );
        }
      }
      sources.add(
        guide('route$route', route.isEven ? names.reversed.toList() : names),
      );
    }
    final rows = CinemaShowGuide().build(sources, source);
    final playlist = CinemaShowPlaylist.select(rows, rows.first);
    expect(playlist.rows.map((row) => row.displayLabel), [
      for (var i = 1; i <= 12; i++) ...['第$i期上', '第$i期下'],
    ]);
    for (final row in playlist.rows) {
      for (final t in sources) {
        expect(
          t.routes.first.episodes.asMap().keys.where(
            (i) => row.contains(
              CinemaPlaybackCandidate(
                title: t,
                source: source(t),
                routeIndex: 0,
                episodeIndex: i,
              ),
            ),
          ),
          hasLength(1),
        );
      }
    }
  });

  test(
    'long-running shows preserve true Chinese numbers, titles and split order',
    () {
      final short = guide('short', ['十二期（中）', '第103期下', '第13期上']);
      final long = guide('long', ['第〇一二期【中】', '第一百零三期 下半段', '旅行节目第四季 第13期上半场']);
      final items = CinemaShowGuide().build([long, short], source);
      expect(items.map((r) => r.displayLabel), ['第12期中', '第13期上', '第103期下']);
    },
  );
  test(
    'a unique caption joins date and issue labels but a repeated caption does not',
    () {
      final numbered = guide('n', [
        '第七期上：我们在山顶看日出',
        '第8期：去看漠河的初雪',
        '第9期：去看漠河的初雪',
      ]);
      final dated = guide('d', ['20260720上：我们在山顶，看日出！', '20260809：去看漠河的初雪']);
      final rows = CinemaShowGuide().build([numbered, dated], source);
      final seventh = rows.singleWhere((x) => x.issue == '7');
      expect(seventh.day, '20260720');
      expect(rows.where((x) => x.day == '20260809').single.issue, '');
      final catalogue = CinemaPlaybackCatalogue(
        title: numbered,
        source: source(numbered),
        variants: [dated],
        sources: [source(numbered), source(dated)],
        repository: CinemaRepository(),
      );
      expect(
        catalogue.matching(seventh.candidate).map((v) => v.source.id),
        unorderedEquals(['d', 'n']),
      );
      expect(
        catalogue.matching(rows.singleWhere((x) => x.issue == '8').candidate),
        hasLength(1),
      );
      final only = CinemaShowGuide().build([numbered], source);
      expect(only.first.day, '');
    },
  );
  test(
    'confirmed aliases on a single route keep both stream offsets, not identical unlabeled edits',
    () {
      final value = guide('aliases', ['第 03 期 上', '正片 第三期（上）', '第3期下', '第3期下']);
      final rows = CinemaShowGuide().build([value], source);
      final main = rows.singleWhere(
        (r) => r.info.section == CinemaShowSection.main,
      );
      expect(main.displayLabel, '第3期上');
      expect(
        rows.where((r) => r.info.section == CinemaShowSection.other),
        hasLength(2),
      );
      final catalogue = CinemaPlaybackCatalogue(
        title: value,
        source: source(value),
        variants: [],
        sources: [source(value)],
        repository: CinemaRepository(),
      );
      expect(
        catalogue.matching(main.candidate).map((x) => x.episodeIndex),
        unorderedEquals([0, 1]),
      );
    },
  );

  test(
    'padded date, issue and edition aliases share one main playlist and all routes',
    () {
      final feeds = [
        guide('a', ['第18集【正片】第三期【上】｜雨中再会', '第３期〔下〕', '第3期 PLUS版']),
        guide('b', ['2026.7.9 03期 上半场', '2026年7月9日 第03期 下集', '第3期先享版']),
        guide('c', ['20260709期（上）', '20260709 (下)', '20260709未播花絮']),
        guide('d', ['正片 第3期-上完整版', '第3期下', '第3期加更']),
      ];
      final rows = CinemaShowGuide().build(feeds, source);
      final main = rows
          .where((r) => r.info.section == CinemaShowSection.main)
          .toList();
      expect(main.map((r) => r.displayLabel), ['第3期上 · 雨中再会', '第3期下']);
      final catalogue = CinemaPlaybackCatalogue(
        title: feeds.first,
        source: source(feeds.first),
        variants: feeds,
        sources: feeds.map(source),
        repository: CinemaRepository(),
      );
      for (final (i, row) in main.indexed) {
        expect(row.day, '20260709');
        for (final t in feeds) {
          final c = CinemaPlaybackCandidate(
            title: t,
            source: source(t),
            routeIndex: 0,
            episodeIndex: i,
          );
          expect(row.contains(c), isTrue);
          expect(
            catalogue.matching(c).map((it) => (it.source.id, it.episodeIndex)),
            unorderedEquals([for (final f in feeds) (f.sourceId, i)]),
          );
          expect(CinemaShowPlaylist.forPlayback(c, rows).selectedIndex, i);
        }
      }
    },
  );
  test(
    'do not infer a half from the first character of a subtitle or from a different cut',
    () {
      for (final name in ['第十一期：上海见', '第11期 下次再会', '第11期：中场休息']) {
        expect(CinemaShowEpisode(name).part, '');
      }
      final entries = CinemaShowGuide().build([
        guide('e', [
          '第1期预热篇',
          '第1期上纯享：旅行',
          '第1期下加长版',
          '第1期会员加更版',
          '第1期超前营业',
          '第1期下饭版',
        ]),
      ], source);
      expect(
        entries.where((e) => e.info.section == CinemaShowSection.main),
        isEmpty,
      );
    },
  );
}
