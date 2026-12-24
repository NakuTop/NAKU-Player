import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

void main() {
  late Directory root;
  late File file;
  CloudSeasonLibrary open() => CloudSeasonLibrary(() async => file);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('naku-season-test');
    file = File('${root.path}/seasons.json');
  });
  tearDown(() async => root.delete(recursive: true));
  final now = DateTime(2026, 1, 10);
  OriginalWork work(
    int episode, {
    int season = 1,
    String id = 'tt1234567',
    String year = '2019',
    bool plain = false,
  }) => OriginalWork(
    names: plain ? ['亢奋'] : ['亢奋', 'Euphoria'],
    years: {year},
    season: season,
    episode: episode,
    episodeCount: 8,
    imdbId: id,
  );
  CloudShare directory({
    String id = 'public001',
    String code = '',
    String suffix = '',
    String title = '亢奋 第一季 Euphoria Season 1',
    List<int> episodes = const [1, 2, 3, 4, 5, 6, 7, 8],
  }) {
    final member =
        QuarkFile('secret-media-name.mkv', 12 * 1000000000, 3840, 2160)
          ..video = const CinemaVideoMetadata(3840, 2160, 'h265')
          ..resolve = (_) async => throw StateError('stale url');
    return CloudShare(
        '夸克',
        title,
        Uri.parse('https://pan.quark.cn/s/$id$suffix'),
        code,
      )
      ..seasonEpisodes.addAll(episodes)
      ..files.add(member);
  }

  OriginalWork movie({String year = '2001', String id = 'tt0245429'}) =>
      OriginalWork(names: ['千与千寻', 'Spirited Away'], years: {year}, imdbId: id);
  CloudShare film({
    String title = '千与千寻 Spirited Away 2001 4K',
    String path = 'Spirited.Away.2001.2160p.mkv',
    String suffix = '',
  }) {
    final hit = directory(title: title, episodes: [], suffix: suffix);
    final file = hit.files.removeLast();
    hit.files.add(
      QuarkFile(path, file.size, file.width, file.height)
        ..resolve = file.resolve
        ..video = file.video,
    );
    return hit;
  }

  test('offline PanSou still offers a movie lead only after opt-in', () async {
    await open().remember(movie(), film(), DateTime.now());
    final index = CinemaCloudIndex.quark(
      const CinemaCloudConfig(quark: true),
      CinemaPanSearch(binary: '${root.path}/absent'),
      open(),
    );
    final hits = <CloudShare>[];
    Future<void> search(bool explicit) => index.search(
      movie(),
      (_) => fail('an uninspected lead must not start playback'),
      explicit: explicit,
      // Cancel on directory discovery, before any real Quark request.
      current: () => hits.isEmpty,
      share: hits.add,
    );
    await search(false);
    expect(hits, isEmpty);
    await search(true);
    expect(hits.single.fromSeasonLibrary, isTrue);
    expect(hits.single.files, isEmpty);
    expect(hits.single.inspected, isFalse);
  });

  test(
    'movie cold reopen keeps a public lead and current identity only',
    () async {
      await open().remember(movie(), film(), now);
      final saved = await file.readAsString();
      expect(saved, isNot(contains('mkv')));
      expect(saved, isNot(contains('tt0245429')));
      expect(saved, isNot(contains('https:')));
      final plain = OriginalWork(names: ['千与千寻'], years: {'2001'});
      final hit = (await open().recall(plain, now)).single;
      expect(hit.link, film().link);
      expect(hit.localWork!.names, contains('Spirited Away'));
      expect(hit.localWork!.imdbId, isEmpty);
      expect(hit.files, isEmpty);
      expect(hit.code, isEmpty);
      expect(await open().recall(movie(id: 'tt7654321'), now), isEmpty);
      expect(await open().recall(movie(year: '2021'), now), isEmpty);
      expect(
        await open().recall(
          OriginalWork(
            names: plain.names,
            years: plain.years,
            season: 1,
            episode: 1,
          ),
          now,
        ),
        isEmpty,
      );
      expect(
        await open().recall(movie(), now.add(const Duration(days: 14))),
        isEmpty,
      );
    },
  );

  test(
    'movie leads reject unconfirmed, protected, episodic and split releases',
    () async {
      for (final hit in [
        film(suffix: '?token=secret'),
        film(title: '千与千寻 2021 4K'),
        film(title: '千与千寻 2001 第1季'),
        film(title: '千与千寻 2001 Part II'),
        film(title: '千与千寻 2001 幕后'),
        film(path: 'Spirited.Away.2001.2160p.CD1.mkv'),
        film(path: 'Spirited.Away.2001.2160p.Bonus.mkv'),
        film(path: 'Spirited.Away.2021.2160p.mkv'),
        film()..seasonEpisodes.add(1),
        film()..files.first.resolve = null,
        film()
          ..files.first.video = const CinemaVideoMetadata(1920, 1080, 'h264'),
      ]) {
        await open().remember(movie(), hit, now);
      }
      await open().remember(
        OriginalWork(names: ['千与千寻'], years: {}),
        film(),
        now,
      );
      expect(await file.exists(), isFalse);
    },
  );

  test(
    'cold reopen another episode from a checked pack without media, grants or old coordinate',
    () async {
      await open().remember(work(1), directory(), now);
      final saved = await file.readAsString();
      expect(saved, isNot(contains('secret-media-name')));
      expect(saved, isNot(contains('https:')));
      expect(saved, isNot(contains('tt1234567')));
      final hits = await open().recall(
        work(8, plain: true, id: ''),
        now.add(const Duration(hours: 18)),
      );
      expect(hits.single.localWork!.episode, 8);
      expect(hits.single.localWork!.names, contains('Euphoria'));
      expect(hits.single.files, isEmpty);
      expect(hits.single.seasonEpisodes, isEmpty);
      expect(hits.single.code, isEmpty);
      expect(await open().recall(work(2, season: 2), now), isEmpty);
      expect(await open().recall(work(2, id: 'tt7654321'), now), isEmpty);
      expect(await open().recall(work(2, year: '2002'), now), isEmpty);
      expect(
        await open().recall(work(2), now.add(const Duration(days: 14))),
        isEmpty,
      );
      await open().clear();
      expect(await file.exists(), isFalse);
    },
  );
  test(
    'gaps stay visible, target coverage wins over newest partial directory',
    () async {
      final index = open();
      final partial = directory(id: 'sparse000', episodes: [1, 2, 3, 5, 6]);
      expect(partial.episodeRange(1), '第 1 季 · 目录 1–3、5–6 集');
      await Future.wait([
        index.remember(work(1), directory(), now),
        index.remember(work(1), partial, now),
      ]);
      final hits = await open().recall(work(4), now);
      expect(hits.first.link.pathSegments.last, 'public001');
      expect(hits.length, 2);
      await file.writeAsString('{');
      expect(await open().recall(work(4), now), isEmpty);
      await index.remember(work(1), partial, now);
      expect((await open().recall(work(4), now)).single.link, partial.link);
    },
  );
  test(
    'reject protected shares, unrelated hosts, unmeasured and inaccessible files',
    () async {
      for (final hit in [
        directory(code: 'pin'),
        directory(suffix: '?token=secret'),
        directory(title: '亢奋 第一季 提取码 1234'),
        directory()..files.first.video = null,
        directory()..files.first.resolve = null,
        CloudShare(
          '夸克',
          '亢奋 第一季',
          Uri.https('example.invalid', '/s/share123'),
          '',
        )..files.add(directory().files.first),
      ]) {
        await open().remember(work(1), hit, now);
      }
      expect(await file.exists(), isFalse);
    },
  );
  test(
    'second pass broadens discovery only for seasons, keeps the episode identity',
    () {
      final w = work(8);
      final retry = cloudRetryNames(w, cloudQueryNames(w));
      expect(retry, containsAll(['亢奋 全集', '亢奋 S01', '亢奋 2160p', 'Euphoria']));
      expect(retry.length, lessThanOrEqualTo(6));
      expect(w.episode, 8);
      expect(w.names, ['亢奋', 'Euphoria']);
      final film = OriginalWork(names: ['南方'], years: {'1998'});
      expect(cloudRetryNames(film, cloudQueryNames(film)), contains('南方 UHD'));
    },
  );
}
