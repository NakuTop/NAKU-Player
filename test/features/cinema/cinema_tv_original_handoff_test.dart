import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';
import 'package:kazumi/features/cinema/cinema_variety_episode.dart';

const _movie = CinemaTitle(
  id: '1292434',
  sourceId: 'douban-discovery',
  doubanId: '1292434',
  title: '一一',
  category: '电影',
  year: '2000',
);

class _Drive extends CinemaCloudIndex {
  _Drive() : super.quark();

  final requests = <OriginalWork>[];
  final release = Completer<void>();

  @override
  Future<void> search(
    OriginalWork work,
    void Function(OriginalEdition) found, {
    required bool Function() current,
    void Function(CloudShare)? share,
    void Function()? updated,
    void Function(String)? unavailable,
    bool explicit = false,
    bool supplemental = false,
    Iterable<CloudShare> directories = const [],
  }) async {
    requests.add(work);
    await release.future;
    if (!current() || requests.length > 1) return;
    found(
      OriginalEdition.fromOnline(
        '夸克原画',
        OriginalOnline(
          OriginalTransport.cloud,
          Uri.parse('mini-media:movie'),
          miniTicket: 'first-ticket',
        ),
        size: 9000000000,
      ),
    );
  }
}


class _RecentlyPlayed extends _Drive {
  _RecentlyPlayed(this.status);
  final String status;
  @override
  List<OriginalEdition> recentMatches(OriginalWork work) => [
    OriginalEdition.fromOnline('原画', OriginalOnline(
      OriginalTransport.cloud, Uri.parse('mini-media:movie'),
      miniTicket: 'prior', miniVerified: true,
    ), size: 8000000000),
  ];
  @override
  Future<void> search(
    OriginalWork work,
    void Function(OriginalEdition) found, {
    required bool Function() current,
    void Function(CloudShare)? share,
    void Function()? updated,
    void Function(String)? unavailable,
    bool explicit = false,
    bool supplemental = false,
    Iterable<CloudShare> directories = const [],
  }) async {
    await release.future;
    if (current() && status.isNotEmpty) unavailable?.call(status);
  }
}

void main() {
  testWidgets('regular history shares only its matching Mini lookup', (tester) async {
    final drive = _Drive();
    final service = CinemaOriginalSearch(identity: (_) async => []);
    final network = CinemaMediaNetwork();
    final slot = CinemaTVHistoryLookup(
      search: service, title: _movie, episode: '正片', drive: drive, network: network,
    );
    await tester.pump();
    expect(drive.requests, hasLength(1));
    expect(slot.take(title: _movie, episode: '第2集', drive: drive), isNull);
    expect(slot.take(title: _movie.copyWith(year: '2024'), episode: '正片', drive: drive), isNull);
    expect(slot.take(title: _movie, episode: '正片', drive: _Drive()), isNull);
    final adopted = slot.take(title: _movie, episode: '正片', drive: drive)!;
    expect(slot.take(title: _movie, episode: '正片', drive: drive), isNull);
    slot.cancel();
    adopted.attachTVCloud(drive);
    final ready = adopted.firstTVCloud(skip: Completer<void>().future);
    drive.release.complete();
    await tester.pump();
    expect((await ready)?.edition.online?.miniTicket, 'first-ticket');
    expect(drive.requests, hasLength(1));
    adopted.dispose();
  });

  testWidgets('lost focus before identity completes does not start a late Mini read', (tester) async {
    final drive = _Drive();
    final identity = Completer<List<CinemaDiscoveryTitle>>();
    final service = CinemaOriginalSearch(identity: (_) => identity.future);
    final slot = CinemaTVHistoryLookup(
      search: service, title: _movie, episode: '正片', drive: drive, network: CinemaMediaNetwork(),
    );
    slot.cancel();
    identity.complete([]);
    await tester.pump();
    expect(drive.requests, isEmpty);
    final resumed = service.findForMini(_movie, '正片', drive);
    drive.release.complete();
    await tester.pump();
    expect(resumed.tvCloudSelection, isNotNull);
    expect(drive.requests, hasLength(1));
    resumed.dispose();
  });

  testWidgets('a stale pairing, changed network or abandoned reservation is never transferred', (tester) async {
    var id = 'network-a';
    final network = CinemaMediaNetwork(readAndroidNetwork: () async => id);
    await network.refresh();
    for (final reason in ['network', 'pairing', 'focus']) {
      final drive = _Drive();
      final service = CinemaOriginalSearch(identity: (_) async => []);
      final slot = CinemaTVHistoryLookup(
        search: service, title: _movie, episode: '正片', drive: drive, network: network,
      );
      await tester.pump();
      if (reason == 'network') {
        id = 'network-b';
        await network.refresh(force: true);
      } else if (reason == 'pairing') {
        drive.revision++;
      } else {
        slot.cancel();
      }
      expect(slot.take(title: _movie, episode: '正片', drive: drive), isNull, reason: reason);
      slot.cancel();
      drive.release.complete();
      await tester.pump();
      expect(drive.requests, hasLength(1));
    }
  });


  for (final status in ['Mac mini', '', '夸克登录已失效', '夸克未允许读取', '没有兼容当前屏幕的原画']) {
    testWidgets('verified file during a new TV lookup and result "$status"', (tester) async {
      final drive = _RecentlyPlayed(status);
      final service = CinemaOriginalSearch(identity: (_) async => []);
      final lookup = service.findForMini(_movie, '正片', drive);
      await tester.pump();
      expect(lookup.tvCloudSelection?.edition.online?.miniTicket, 'prior');
      drive.release.complete();
      await tester.pump();
      final transient = status.isEmpty || status == 'Mac mini';
      expect(lookup.tvCloudSelection?.edition.online?.miniTicket, transient ? 'prior' : null);
      lookup.refreshCloud(explicit: true);
      await tester.pump();
      expect(lookup.tvCloudSelection, isNull, reason: 'do not resurrect a rejected ticket');
      lookup.dispose();
    });
  }

  test('TV details carry confirmed movie aliases but no playback grants or remakes', () {
    const film = CinemaTitle(
      id: '100', sourceId: 'catalogue', title: '山间日记', category: '电影',
      year: '2017', doubanId: '12345678',
    );
    final previous = film.copyWith(
      aliases: 'Mountain Diary / Carnet de montagne',
      originalReference: const CinemaOriginalReference(
        imdbId: 'tt1234567', premiere: '2017', hash: '',
      ),
    );
    final work = cinemaMiniMovieIdentity(film, previous);
    expect(work.aliases, contains('Carnet de montagne'));
    expect(work.imdbId, 'tt1234567');
    expect(work.originalReference, isNull);
    expect(work.routes, isEmpty);
    expect(cinemaMiniMovieIdentity(film, previous.copyWith(year: '2002')), same(film));
    expect(cinemaMiniMovieIdentity(film, previous.copyWith(doubanId: '87654321')), same(film));
    final series = film.copyWith(category: '欧美剧');
    expect(cinemaMiniMovieIdentity(series, previous), same(series));
  });

  test('only identified films start with a whole-film TV placeholder', () {
    expect(CinemaOriginalSearch.tvPlaceholderLabel(_movie), '正片');
    for (final title in [
      _movie.copyWith(category: ''),
      _movie.copyWith(category: '电视剧'),
      _movie.copyWith(category: '综艺'),
      const CinemaTitle(
        id: 'series',
        sourceId: 'fixture',
        title: '测试 第二季',
        category: '电影',
      ),
      _movie.copyWith(
        originalReference: const CinemaOriginalReference(season: 1, episode: 2),
      ),
    ]) {
      expect(CinemaOriginalSearch.tvPlaceholderLabel(title), '第1集');
    }
  });

  testWidgets('typed film reaches the paired drive before delayed identity, never a rerelease', (tester) async {
    final drive = _Drive()..release.complete();
    final identity = Completer<List<CinemaDiscoveryTitle>>();
    final search = CinemaOriginalSearch(identity: (_) => identity.future);
    const title = CinemaTitle(id: 'cloud', sourceId: 'douban-discovery',
        title: '银白色的山脊', doubanId: '39281067', category: '剧情片', year: '2016');
    final lookup = search.findForMini(title, '正片', drive);
    final restored = search.findForMini(const CinemaTitle(id: 'restore', sourceId: 'douban-discovery',
        doubanId: '39281067', category: '剧情片', title: '银白色的山脊', year: '2026',
        releaseDateText: '2026 年重映'), '正片', drive);
    await tester.pump();
    expect(drive.requests.single.years, {'2016'});
    expect(lookup.tvCloudSelection, isNotNull);
    expect(restored.tvCloudSelection, isNull);
    identity.complete([]);
    await tester.pump();
    lookup.dispose();
    restored.dispose();
  });

  testWidgets('a late regular HD route can adopt the pending Yi Yi search', (
    tester,
  ) async {
    final drive = _Drive();
    final search = CinemaOriginalSearch(identity: (_) async => []);
    final label = CinemaOriginalSearch.tvPlaceholderLabel(_movie);
    final lookup = search.findForMini(_movie, label, drive);
    void detail() {}
    lookup.addListener(detail);
    await tester.pump();
    final work = drive.requests.single;
    expect(work.episode, isNull);
    expect(work.imdbId, 'tt0244316');
    expect(work.years, {'2000'});
    expect(cloudQueryNames(work), containsAll(['一一', 'Yi Yi', '一一 4K']));
    expect(lookup.samePendingTVMovie(label, 'HD'), isTrue);
    for (final split in [
      '第1集',
      '第2季',
      '第1期',
      '上集',
      '下部',
      'CD1',
      'Disc 2',
      '第2碟',
    ]) {
      expect(lookup.samePendingTVMovie(label, split), isFalse, reason: split);
      expect(lookup.samePendingTVMovie(split, label), isFalse, reason: split);
    }
    lookup.handoffTVCloud();
    lookup.removeListener(detail);
    lookup.stopUnusedCloudWork();
    await tester.pump(const Duration(seconds: 1));
    lookup.attachTVCloud(drive);
    final ready = lookup.firstTVCloud(skip: Completer<void>().future);
    drive.release.complete();
    await tester.pump();
    expect((await ready)?.edition.online?.miniTicket, 'first-ticket');
    expect(drive.requests, hasLength(1));
    expect(lookup.samePendingTVMovie(label, 'HD'), isFalse);
    lookup.dispose();
  });

  testWidgets('translated metadata does not cancel a live TV movie lookup', (tester) async {
    final drive = _Drive();
    final identity = Completer<List<CinemaDiscoveryTitle>>();
    final search = CinemaOriginalSearch(identity: (_) => identity.future);
    final lookup = search.findForMini(_movie, '正片', drive);
    await tester.pump();
    expect(drive.requests, hasLength(1));
    identity.complete(const [
      CinemaDiscoveryTitle(
        id: '1292434', title: '一一', originalTitle: 'Yi Yi',
        aliases: 'A One and a Two (2000)', year: '2000',
        imdbId: 'tt0244316', identityVerified: true,
      ),
    ]);
    await tester.pump();
    expect(lookup.work!.imdbId, 'tt0244316');
    expect(drive.requests, hasLength(1));
    drive.release.complete();
    await tester.pump();
    expect(lookup.tvCloudSelection?.edition.online?.miniTicket, 'first-ticket');
    expect(drive.requests, hasLength(1));
    lookup.dispose();
  });

  testWidgets('adding a verified translation retains the first ticket', (
    tester,
  ) async {
    final drive = _Drive()..release.complete();
    final identity = Completer<List<CinemaDiscoveryTitle>>();
    final search = CinemaOriginalSearch(identity: (_) => identity.future);
    final lookup = search.findForMini(_movie, '正片', drive);
    await tester.pump();
    final before = lookup.tvCloudSelection!;
    identity.complete(const [
      CinemaDiscoveryTitle(
        id: '1292434',
        title: '一一',
        originalTitle: 'Yi Yi',
        aliases: 'A One and a Two (2000)',
        year: '2000',
        imdbId: 'tt0244316',
        identityVerified: true,
      ),
    ]);
    await tester.pump();
    final after = lookup.tvCloudSelection!;
    expect(before.matches.work.key, isNot(after.matches.work.key));
    expect(
      OriginalLookup.sameTVWork(before.matches.work, after.matches.work),
      isTrue,
    );
    expect(after.edition.online?.miniTicket, 'first-ticket');
    lookup.dispose();
  });

  test(
    'same TV work preserves exact undated keys but rejects conflicting IDs',
    () {
      OriginalWork film({
        List<String> names = const ['一一'],
        Set<String> years = const {},
        String imdb = 'tt0244316',
        String douban = '1292434',
      }) => OriginalWork(
        names: names,
        years: years,
        imdbId: imdb,
        doubanId: douban,
      );
      final old = film();
      expect(OriginalLookup.sameTVWork(old, film()), isTrue);
      for (final other in [
        null,
        film(imdb: 'tt0000001'),
        film(douban: '1234567'),
        film(names: ['一一', 'Yi Yi']),
        film(names: ['另一部电影']),
      ]) {
        expect(OriginalLookup.sameTVWork(old, other), isFalse);
      }
      final dated = film(years: {'2000'});
      expect(OriginalLookup.sameTVWork(null, dated), isFalse);
      expect(OriginalLookup.sameTVWork(dated, film(years: {'2001'})), isFalse);
      expect(
        OriginalLookup.sameTVWork(dated, film(years: {'2000', '2001'})),
        isFalse,
      );
    },
  );

  test('series enrichment must preserve season, episode and count bounds', () {
    OriginalWork series({
      int season = 2,
      int episode = 3,
      int count = 8,
      Set<String> years = const {'2024'},
    }) => OriginalWork(
      names: ['Series'],
      years: years,
      season: season,
      episode: episode,
      episodeCount: count,
    );
    final old = series();
    expect(
      OriginalLookup.sameTVWork(old, series(years: {'2023', '2024'})),
      isTrue,
    );
    for (final other in [
      series(season: 1),
      series(episode: 2),
      series(count: 2),
      series(years: {'2023'}),
    ]) {
      expect(OriginalLookup.sameTVWork(old, other), isFalse);
    }
  });

  test('a TV renewal keeps both the broadcast part and edition', () {
    OriginalWork broadcast(String label) => OriginalWork(
      names: ['节目'],
      years: {},
      season: 1,
      episode: 3,
      show: CinemaShowEpisode(label),
    );
    final upper = broadcast('第3期上');
    expect(OriginalLookup.sameTVWork(upper, broadcast('第3期上')), isTrue);
    expect(OriginalLookup.sameTVWork(upper, broadcast('第3期下')), isFalse);
    expect(OriginalLookup.sameTVWork(upper, broadcast('第3期加更版上')), isFalse);
  });
}
