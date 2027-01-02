import 'dart:io';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';

class _Queries extends CinemaPanSearch {
  _Queries({
    this.otherOnly = false,
    this.deny = false,
    this.dead = false,
    this.edge = false,
  });
  final bool otherOnly, deny, dead, edge;
  final calls = <List<String>>[], edgeCalls = <List<String>>[];
  @override
  bool get available => true;
  @override
  Future<void> search(
    List<String> names,
    void Function(Map) send,
    bool Function() live,
  ) async {
    calls.add(names);
    if (dead) send({'channels_unreachable': true});
    if (edge || deny) send({'catalogue_retry_allowed': !deny});
    send({
      'merged_by_type': {
        'quark': [
          if (otherOnly)
            {
              'url': 'https://pan.quark.cn/s/invalid56',
              'note': '另一部电影 (1987) 4K',
              'source': 'local',
            },
        ],
      },
    });
  }

  @override
  Future<void> retryCatalogue(
    List<String> names,
    void Function(Map) send,
    bool Function() live,
  ) async {
    edgeCalls.add(names);
  }
}

class _WaveSearch extends CinemaPanSearch {
  @override
  bool get available => true;

  @override
  Future<void> search(
    List<String> names,
    void Function(Map) send,
    bool Function() live,
  ) async {
    send({
      'merged_by_type': {
        'quark': [
          for (var i = 0; i < 128; i++)
            {'url': 'https://pan.quark.cn/s/first$i', 'note': '山河物语'},
        ],
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 40));
    send({
      'merged_by_type': {
        'quark': [
          {'url': 'https://pan.quark.cn/s/laterA', 'note': '山河物语'},
          {'url': 'https://pan.quark.cn/s/laterA', 'note': '山河物语 (1987) 4K'},
          {'url': 'https://pan.quark.cn/s/laterB', 'note': '山河物语 (1987) 2160P'},
          {
            'url': 'https://pan.quark.cn/s/laterC',
            'note': '山河物语 2 (1987) 2160P',
          },
        ],
      },
    });
  }
}

class _NoNetwork implements HttpClient {
  final visits = <String>[];
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    visits.add(url.path);
    throw const FormatException('simulated invalid directory response');
  }

  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  final film = OriginalWork(
    names: ['山河物语', 'River Story', '山河紀事', '逝水往事'],
    years: {'1987'},
  );
  Future<void> run(
    _Queries worker, {
    bool enabled = true,
    bool connected = true,
  }) async {
    final index = CinemaCloudIndex.quark(
      CinemaCloudConfig(bundled: enabled, quark: connected),
      worker,
    );
    await index.search(
      film,
      (_) => fail('empty catalogue must not create editions'),
      current: () => true,
    );
  }

  test(
    'an empty or irrelevant local page gets one broader alias query',
    () async {
      for (final other in [false, true]) {
        final worker = _Queries(otherOnly: other);
        await run(worker);
        expect(worker.calls, hasLength(2));
        expect(worker.calls.last.first, '逝水往事');
        expect(worker.calls.last, contains('山河物语 UHD'));
        expect(worker.calls.last.length, lessThanOrEqualTo(6));
      }
    },
  );
  test(
    'healthy local lookup can broaden after both directories returned no match',
    () async {
      final worker = _Queries(edge: true);
      await run(worker);
      expect(worker.calls, hasLength(2));
      expect(worker.edgeCalls, isEmpty);
    },
  );
  test(
    'one failed channel host does not silence working independent indexes',
    () async {
      final worker = _Queries(dead: true, edge: true, otherOnly: true);
      await run(worker);
      expect(worker.calls, hasLength(2));
      expect(worker.calls.last.first, '逝水往事');
      expect(worker.edgeCalls, isEmpty);
      final declined = _Queries(dead: true, deny: true, otherOnly: true);
      await run(declined);
      expect(declined.calls, hasLength(1));
    },
  );
  test(
    'respect opt-out, expired permission, dead local host and catalogue cooldown',
    () async {
      final disabled = _Queries(),
          offline = _Queries(),
          failed = _Queries(dead: true, edge: true),
          cooldown = _Queries(deny: true);
      await run(disabled, enabled: false);
      await run(offline, connected: false);
      await run(failed);
      await run(cooldown);
      expect(disabled.calls, isEmpty);
      expect(offline.calls, hasLength(1));
      expect(failed.calls, hasLength(1));
      expect(failed.edgeCalls, hasLength(1));
      expect(cooldown.calls, hasLength(1));
      expect(cooldown.edgeCalls, isEmpty);
    },
  );
  test(
    'a regional title outside the first query budget gets a primary slot',
    () {
      final work = OriginalWork(
        names: [
          '深水',
          'Deep Water',
          'Deep Waters',
          '沉水',
          '千里河畔',
          '川の物語',
          '最後一夜',
        ],
        years: {'2002'},
      );
      final primary = cloudQueryNames(work);
      final extra = cloudRetryNames(work, primary);
      expect(primary, hasLength(6));
      expect(primary, isNot(contains(extra.first)));
      expect(extra.first, '千里河畔');
      expect(publicCatalogueNames(extra), contains(extra.first));
      expect(extra, contains('最後一夜'));
      expect(work.keys, isNot(contains('深水4k')));
    },
  );
  test(
    'season backup searches unqueried regional title, season pack and exact episode',
    () {
      final w = OriginalWork(
        names: ['蓝色道路', 'Blue Road', '藍色旅程', '向北行'],
        years: {'2011'},
        season: 2,
        episode: 7,
      );
      final primary = cloudQueryNames(w), retry = cloudRetryNames(w, primary);
      expect(retry.first, '向北行');
      expect(retry, containsAll(['蓝色道路 全集', '蓝色道路 S02E07', '蓝色道路 2160p']));
      expect(publicCatalogueNames(retry), contains('蓝色道路 S02E07'));
      expect(retry.length, lessThanOrEqualTo(6));
      expect(w.episode, 7);
      expect(w.season, 2);
    },
  );
  test(
    'no unsafe or synthetic technical alias can displace a real spelling',
    () {
      final w = OriginalWork(
        names: [
          '秋海',
          'Sea',
          'https://host/a',
          '1234 提取码',
          'Cookie: test',
          '口令 secret',
          'A\nB',
          '另一片海',
        ],
        years: {'2002'},
      );
      for (final term in [
        ...cloudQueryNames(w),
        ...cloudRetryNames(w, cloudQueryNames(w)),
      ]) {
        expect(term, isNot(matches(RegExp(r'://|提取码|Cookie|口令|A B'))));
      }
    },
  );
  test(
    'movie card survives unavailable identity service for cloud only',
    () async {
      for (final id in ['', 'tt7777777']) {
        final worker = _Queries();
        final index = CinemaCloudIndex.quark(
          const CinemaCloudConfig(bundled: true),
          worker,
        );
        final engine = CinemaOriginalSearch(
          cloudIndex: index,
          quarkPlaybackOnly: true,
          identity: (_) async => [],
          get: (_) async => null,
        );
        final item = engine.findForPlayback(
          CinemaTitle(
            id: 'm',
            sourceId: 'regular',
            title: '风中航线',
            year: '1987',
            category: '电影',
            doubanId: '7777777',
            imdbId: id,
          ),
          '正片',
          includeArchive: true,
        );
        await item.finished;
        await item.nextAvailable<Object>((_) => null, playback: true);
        expect(item.work?.years, {'1987'});
        expect(worker.calls.single.first, '风中航线');
      }
    },
  );
  test(
    'a rerelease cannot supply a missing premiere or names for a different episode',
    () async {
      final worker = _Queries();
      final engine = CinemaOriginalSearch(
        cloudIndex: CinemaCloudIndex.quark(
          const CinemaCloudConfig(bundled: true),
          worker,
        ),
        quarkPlaybackOnly: true,
        identity: (_) async => [],
        get: (_) async => null,
      );
      const t = CinemaTitle(
        id: 'm',
        sourceId: 'regular',
        title: '风中航线',
        year: '2024',
        releaseDateText: '2024-01-02 复映',
        category: '电影',
        doubanId: '7777777',
      );
      final item = engine.findForPlayback(t, '正片', includeArchive: true);
      await item.finished;
      expect(item.work, isNull);
      expect(worker.calls, isEmpty);
    },
  );
  test(
    'a verified title plus technical release tags opens a directory only',
    () {
      final work = OriginalWork(
        names: ['深海2049', 'Seaside 2049'],
        years: {'1998'},
      );
      CloudFilmHint? parse(String text) =>
          cloudFilmHint(work, {'note': text}, quark: true);
      for (final name in [
        '深海2049 4K 修复',
        '[深海2049][1998][中文字幕][4K DV高码 杜比视界][26.9G][2025-06-25]',
        '深海2049 4K高码 内嵌中英双字',
        '深海2049 HD超清4K&杜比视界',
        '深海2049 4K REMUX (蓝光 原盘)',
        '45872_深海2049 2160p remux',
        'D-[深海2049][1998][国英双语][4K蓝光 UHD高码][32G]',
        '深海2049（1998）【4K+1080p】',
        '深海2049（1998）【1080P / 4K】',
        '深海2049.4K.内封简繁英.Seaside.2049.1998.UHD.BluRay.x265',
      ]) {
        expect(parse(name), isNotNull, reason: name);
      }
      for (final name in [
        '深海2049.1080p',
        '深海2049 4K 修复预告',
        '深海2049 4K修复(2014)',
        '深海2049 4K UHD BluRay 1080p',
        '深海2049 (1998) 4K 第三部',
        '深海2049 4K 解说',
        '深海2049 4K 外传',
        '深海2049 4K 第二季',
        '深海 4K',
        '深海2049.2 4K 修复',
        '深海2049 1998 4K 修复 2024',
      ]) {
        expect(parse(name), isNull, reason: name);
      }
      expect(
        CinemaCloudIndex.matches(
          work,
          '/深海2049 4K 修复/其他电影.1998.2160p.mkv',
          tagged4K: true,
        ),
        isFalse,
      );
    },
  );
  test(
    'release indexes and season-pack extras can lead to the right season only',
    () {
      final work = OriginalWork(
        names: ['远航', 'The Crossing'],
        years: {'2018'},
        season: 2,
        episode: 3,
        episodeCount: 10,
      );
      CloudFilmHint? parse(String text) =>
          cloudFilmHint(work, {'note': text}, quark: true);
      for (final name in [
        '[远航][全1-3季+特别篇][英语中字][4K HDR]',
        '远航 S03 4K【附1-2季】',
        '239584_远航.S02.UHD.2160p',
        '远航：第1-3季 4K',
        '远航 The Crossing S01-S02附特别篇 (2018)',
      ]) {
        expect(parse(name), isNotNull, reason: name);
      }
      for (final name in [
        '远航 S03 4K',
        '远航 S03 4K【附1季】',
        '远航[全3-5季+特别篇] 4K',
        '远航2外传 全1-3季+特别篇 4K',
        '远航 S02E04 4K',
        '远航 第2季 特别篇 4K',
      ]) {
        expect(parse(name), isNull, reason: name);
      }
      expect(
        CinemaCloudIndex.matches(work, '/远航/S02E04.2160p.mkv', tagged4K: true),
        isFalse,
      );
    },
  );
  test(
    'the TV sends real alternate scripts even when the Mini wire limit is full',
    () {
      final w = OriginalWork(
        names: [
          ...List.generate(18, (i) => 'Country Title $i'),
          '雾中旅人',
          '霧の旅人',
          '안개 속 여행자',
        ],
        years: {'2021'},
      );
      final sent = miniWork(w)['names'] as List;
      expect(sent, hasLength(16));
      expect(sent.first, w.names.first);
      expect(sent, containsAll(['雾中旅人', '霧の旅人', '안개 속 여행자']));
      expect(w.names, containsAll(sent));
    },
  );
  test(
    'late exact UHD directories survive a full page of weak hits without extra requests',
    () async {
      final directory = _NoNetwork();
      final index = CinemaCloudIndex.quark(
        const CinemaCloudConfig(bundled: true),
        _WaveSearch(),
      );
      final received = <CloudShare>[];
      await HttpOverrides.runZoned(
        () => index.search(
          film,
          (_) => fail('no grants'),
          current: () => true,
          share: received.add,
        ),
        createHttpClient: (_) => directory,
      );
      expect(received, hasLength(lessThanOrEqualTo(128)));
      final late = received.where((h) => h.link.path.contains('later'));
      expect(
        late.map((h) => h.link.path),
        unorderedEquals(['/s/laterA', '/s/laterB']),
      );
      expect(late.every((h) => h.level == 3 && h.inspected), isTrue);
      expect(directory.visits, hasLength(12));
    },
  );
  test(
    'numbered film families can lead to packs but never to sibling movies',
    () {
      final film = OriginalWork(
        names: ['北方之路2', 'North Road II'],
        years: {'2022'},
      );
      expect(cloudQueryNames(film), contains('北方之路'));
      expect(film.keys, isNot(contains('北方之路')));
      CloudFilmHint? hint(String s) =>
          cloudFilmHint(film, {'note': s}, quark: true);
      for (final s in [
        '北方之路(1-3部全) 4K HDR',
        '北方之路系列1-2两部 4K',
        '北方之路 第1至3部 4K',
      ]) {
        expect(hint(s)?.level, 0, reason: s);
      }
      for (final s in [
        '北方之路 (2022) 4K',
        '北方之路3 (2022) 4K',
        '北方之路系列3-5部全',
        '北方之路幕后1-3部全',
        '北方之路1-3部全 预告',
        '北方之路1-3部全 1080p',
      ]) {
        expect(hint(s), isNull, reason: s);
      }
      expect(
        CinemaCloudIndex.matches(
          film,
          '/北方之路1-3部全/北方之路 (2017) 4K.mkv',
          tagged4K: true,
        ),
        isFalse,
      );
      expect(
        CinemaCloudIndex.matches(
          film,
          '/北方之路1-3部全/北方之路2 (2022) 4K.mkv',
          tagged4K: true,
        ),
        isTrue,
      );
      expect(
        cloudQueryNames(OriginalWork(names: ['北方之路2049'], years: {'2017'})),
        isNot(contains('北方之路')),
      );
    },
  );
  test(
    'rank likely in-limit files early without rejecting oversized season folders',
    () {
      final w = OriginalWork(names: ['北方之路'], years: {'1994'});
      int score(String size, {int cap = 40, OriginalWork? target}) =>
          CloudShare(
            '夸克',
            '北方之路 (1994) 4K $size',
            Uri.parse('https://pan.quark.cn/s/index559'),
            '',
            rank: 30,
          ).inspectionPriority(target ?? w, cap);
      expect(score('[35G]'), greaterThan(score('')));
      expect(score('[53.2 GB]'), lessThan(score('')));
      expect(score('[53.2 GB]', cap: 80), greaterThan(score('')));
      expect(score('35G/55G'), score(''));
      final series = OriginalWork(
        names: ['北方之路'],
        years: {'1994'},
        season: 1,
        episode: 2,
      );
      expect(score('90GB', target: series), score('', target: series));
    },
  );
}
