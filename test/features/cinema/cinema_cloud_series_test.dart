import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';

void main() {
  const folder = 'K.F HBO高分剧集 全3季 4K.HDR&杜比视界 内封精修简英双语特效字幕';
  const first =
      '/$folder/第一季 4K.HDR&杜比视界 内封精修简英双语特效字幕/S01E01.2019.2160p.MAX.WEB-DL.x265.DV.HDR.DDP5.1-年糕.mkv';
  const listing = '亢奋 第一季 Euphoria Season 1';
  final series = OriginalWork(
    names: ['亢奋', 'Euphoria'],
    years: {'2019'},
    season: 1,
    episode: 1,
    episodeCount: 8,
  );
  const anonymous = [
    'S01E03.2019.2160p.MAX.WEB-DL.x265.DV.mkv',
    'S01E05.2019.2160p.MAX.WEB-DL.x265.DV.mkv',
  ];
  bool matches(
    String path, {
    String title = listing,
    List<String> siblings = anonymous,
  }) => cloudListedEpisode(series, path, listing: title, siblings: siblings);
  test(
    'a season pack can identify the requested bare release after more than one title check',
    () {
      expect(matches(first), isTrue);
      expect(matches(first, siblings: []), isFalse);
      expect(
        matches(first, siblings: [...anonymous, 'Other S01E04.2160p.mkv']),
        isFalse,
      );
      expect(
        matches(
          first.replaceFirst(folder, 'Wrong Show'),
          siblings: ['Euphoria S01E03.2160p.mkv', 'Euphoria S01E04.2160p.mkv'],
        ),
        isFalse,
      );
      expect(matches(first, title: '亢奋 第一季'), isFalse);
      expect(
        matches(first, title: '亢奋 第一季 Different Series Season 1'),
        isFalse,
      );
      expect(matches(first, title: '亢奋 第一季 Euphoria Season 2'), isFalse);
      const third =
          '/$folder/第三季 4K.HDR&杜比视界/S03E01.2160p.HMAX.WEB-DL.DV.HDR.DDP5.1.Atmos.H.265-组.mkv';
      final target = OriginalWork(
        names: series.names,
        years: {'2026'},
        season: 3,
        episode: 1,
      );
      expect(
        cloudListedEpisode(
          target,
          third,
          listing: '亢奋 第三季 Euphoria Season 3',
          siblings: const ['S03E02.2160p.MAX.mkv', 'S03E04.2160p.MAX.mkv'],
        ),
        isTrue,
      );
      for (final path in [
        first.replaceFirst('第一季', '第二季'),
        first.replaceFirst('第一季', '特别篇'),
        first.replaceFirst('S01E01', 'S01E01E02'),
        first.replaceFirst('S01E01', 'S01E01-E02'),
        first.replaceFirst('S01E01', 'S01E01 - 第 2 集'),
        first.replaceFirst('S01E01', 'S02E01'),
        first.replaceFirst('S01E01', 'S01E02'),
        first.replaceFirst('S01E01', 'Special.S01E01'),
        first.replaceFirst('.2019.', '.2020.'),
        first.replaceFirst('2160p', '1080p'),
        first.replaceFirst('2160p', '2160p.trailer'),
        first.replaceFirst('K.F', 'Different Show'),
        first.replaceFirst('$folder/', ''),
        first.replaceFirst('S01E01', ''),
      ]) {
        expect(matches(path), isFalse, reason: path);
      }
    },
  );
  test(
    'a season and a named sibling verify a stripped release while a range alone cannot',
    () {
      const path =
          '/KANGFENG/第 1 季 - 2160p WEB-DL HDR H265 DDP 5.1/S01E01 - 第 1 集 - 2160p WEB-DL HDR H265 DDP 5.1 Atmos.mkv';
      const title = '亢奋(三季合集)【4K.DV.HDR】【高码率】';
      expect(cloudFilmHint(series, {'note': title}, quark: true), isNotNull);
      expect(
        cloudFilmHint(series, {'note': '其他剧(三季合集) 4K'}, quark: true),
        isNull,
      );
      expect(
        cloudFilmHint(
          OriginalWork(names: series.names, years: {}, season: 4, episode: 1),
          {'note': title},
          quark: true,
        ),
        isNull,
      );
      expect(matches(path, title: title), isFalse);
      expect(
        matches(
          path,
          title: title,
          siblings: [
            'Euphoria S01E04.2160p.mkv',
            'Euphoria S01E07 - 第 7 集 - 2160p WEB-DL HDR H265 DDP 5.1 Atmos.mkv',
          ],
        ),
        isTrue,
      );
      const good = ['Euphoria S01E04.2160p.mkv', 'Euphoria S01E06.2160p.mkv'];
      expect(
        matches(
          path,
          title: title,
          siblings: [...good, 'Wrong S01E07.2160p.mkv'],
        ),
        isFalse,
      );
      expect(matches(path, title: '其他剧(三季合集) 4K', siblings: good), isFalse);
      for (final other in [
        'Another S01E07 2160p.mkv',
        'Euphoria S02E07 2160p.mkv',
        'Euphoria S01E09 2160p.mkv',
        'Euphoria S01E07 1080p.mkv',
        'Euphoria S01E07 2160p.srt',
      ]) {
        expect(
          matches(path, title: title, siblings: [other]),
          isFalse,
          reason: other,
        );
      }
      final different = OriginalWork(
        names: ['流人', 'Slow Horses'],
        years: {'2022'},
        season: 2,
        episode: 3,
      );
      expect(
        cloudListedEpisode(
          different,
          '/LIUREN/第二季 4K/S02E03.2022.2160p.MAX.mkv',
          listing: '流人 第一至四季',
          siblings: [
            'Slow.Horses.S02E04.2160p.WEB-DL.mkv',
            'Slow.Horses.S02E02.2160p.WEB-DL.mkv',
          ],
        ),
        isTrue,
      );
    },
  );
  test(
    'a dated catalogue can complete missing local metadata for this share only',
    () {
      final local = OriginalWork(
        names: ['亢奋'],
        years: {'2019'},
        season: 1,
        episode: 1,
        episodeCount: 8,
      );
      CloudShare? share({
        String year = '2019',
        String source = 'aipan',
        String alias = '迷醉 / 狂喜 / 高校十八禁(台) / 毒瘾女孩(港) / 第一季 Euphoria Season 1',
      }) => CloudShare.parse(local, {
        'url': 'https://pan.quark.cn/s/example',
        'source': source,
        'note': listing,
        'year': year,
        'aka': alias,
      });
      final hit = share();
      expect(hit?.localWork?.names, ['亢奋', 'Euphoria']);
      expect(hit?.localWork?.season, 1);
      expect(hit?.localWork?.episodeCount, 8);
      expect(
        cloudListedEpisode(
          hit!.localWork!,
          first,
          listing: hit.title,
          siblings: anonymous,
        ),
        isTrue,
      );
      expect(local.names, ['亢奋']);
      expect(share(year: '2020'), isNull);
      expect(share(source: 'public'), isNull);
      expect(share(alias: '第一季 Euphoria Season 2'), isNull);
    },
  );

  test(
    'season directory hints never share an episode, credential or grant',
    () {
      final hints = CloudDirectoryHints();
      final now = DateTime.now();
      OriginalWork episode(
        int index, {
        int season = 1,
        String id = '123',
        String year = '2019',
      }) => OriginalWork(
        names: ['亢奋'],
        years: {year},
        doubanId: id,
        season: season,
        episode: index,
        episodeCount: 8,
      );
      final hit = CloudShare.parse(episode(1), {
        'url': 'https://pan.quark.cn/s/example',
        'source': 'aipan',
        'note': listing,
        'year': '2019',
        'aka': '高校十八禁(台) / 第一季 Euphoria Season 1',
      })!;
      final video = QuarkFile(first, 8575214663, 3840, 2160)
        ..resolve = (_) async => throw StateError('stale grant');
      hit.files.add(video);
      hints.remember(episode(1), hit, now);
      final copy = hints.recall(episode(2), now).single;
      expect(copy.link, hit.link);
      expect(copy.files, isEmpty);
      expect(copy.code, isEmpty);
      expect(copy.inspected, isFalse);
      expect(copy.localWork!.names, ['亢奋', 'Euphoria']);
      expect(copy.localWork!.episode, 2);
      expect(hit.localWork!.episode, 1);
      expect(matches(first), isTrue);
      expect(
        cloudListedEpisode(
          copy.localWork!,
          first,
          listing: copy.title,
          siblings: anonymous,
        ),
        isFalse,
      );
      expect(hints.recall(episode(2, season: 2), now), isEmpty);
      expect(hints.recall(episode(2, id: '456'), now), isEmpty);
      expect(hints.recall(episode(2, year: '2026'), now), isEmpty);
      expect(
        hints.recall(episode(2), now.add(const Duration(minutes: 11))),
        isEmpty,
      );
      final single = CloudShare('夸克', '亢奋 S01E01 4K', hit.link, '')
        ..files.add(video);
      hints.remember(episode(1), single, now);
      expect(hints.recall(episode(1), now), hasLength(1));
      expect(hints.recall(episode(2), now), isEmpty);
      final signed = CloudShare(
        '夸克',
        listing,
        hit.link.replace(query: 'test=1'),
        '',
      )..files.add(video);
      hints.remember(episode(1), signed, now);
      expect(hints.recall(episode(2), now), isEmpty);
    },
  );
}
