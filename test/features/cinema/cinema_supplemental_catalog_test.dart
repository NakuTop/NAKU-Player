import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:kazumi/features/cinema/cinema_media_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_grouping.dart';
import 'package:kazumi/features/cinema/cinema_media_source.dart';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/services/player/native_playback_setup.dart';
import 'package:media_kit/media_kit.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_supplemental_catalog.dart';

import 'cinema_live_proxy.dart';

const _a = CinemaSource(
  id: 'first',
  name: 'A',
  kind: CinemaSourceKind.maccms,
  url: 'https://hhzyapi.com/api.php/provide/vod/',
);
const _work = CinemaTitle(
  id: 'fixture',
  title: '溪畔晚风',
  year: '1987',
  director: '原导演',
  actors: '演员甲 / 演员乙',
  doubanId: '2236129',
  sourceId: 'douban-discovery',
  category: '电影',
  aliases: '黄昏的溪谷(港) / Dusk Stream',
);
const _candidate = CinemaTitle(
  id: '90',
  title: '黄昏的溪谷',
  year: '1987',
  sourceId: 'first',
  director: '原导演',
  doubanId: '2236129',
  category: '剧情片',
  routes: [
    CinemaRoute(
      name: 'main',
      episodes: [
        CinemaEpisode(name: '正片', url: 'https://media.example/watch/film.m3u8'),
      ],
    ),
  ],
);

class _Repository extends CinemaRepository {
  final List<CinemaSource> calls = [];
  final List<CancelToken> tokens = [];
  Future<List<CinemaTitle>> Function(CinemaSource source)? respond;

  @override
  Future<CinemaPage> probeCatalogue(
    CinemaSource source,
    CancelToken cancel,
  ) async {
    calls.add(source);
    tokens.add(cancel);
    return CinemaPage(items: await respond!(source));
  }

  @override
  Future<CinemaPage> search(
    CinemaSource source,
    String keyword, {
    int page = 1,
  }) {
    throw StateError('No recursive fan-out');
  }
}

CinemaTitle _named(CinemaTitle item, String name) =>
    CinemaTitle.fromJson({...item.toJson(), 'title': name});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'returns verified matches immediately; preserves source, key and lines',
    () async {
      final repo = _Repository()
        ..respond = (s) async => [
          _candidate.copyWith(sourceId: s.id),
          _candidate.copyWith(sourceId: s.id),
        ];
      final catalog = CinemaSupplementalCatalog(
        sources: [_a, cinemaLiangziSource],
        repository: repo,
      );
      final batches = <List<CinemaTitle>>[];
      final result = await catalog.search(_work, onBatch: batches.add);
      expect(
        result.map((t) => t.sourceId),
        unorderedEquals([_a.id, cinemaLiangziSource.id]),
      );
      expect(batches.map((b) => b.length), [1, 1]);
      expect(
        result.first.routes.single.episodes.single.url,
        _candidate.routes.single.episodes.single.url,
      );
      final params = repo.calls.map((s) => Uri.parse(s.url).queryParameters);
      expect(
        params,
        unorderedEquals([
          {'wd': '溪畔', 'year': '1987'},
          {'wd': '原导演', 'year': '1987'},
        ]),
      );
    },
  );

  test(
    'only confirmed year + title/credit matches survive across incompatible seasons, IDs and preview clips',
    () async {
      final items = [
        _candidate.copyWith(id: '01', year: '1988'),
        _named(_candidate, '溪畔晚风预告片').copyWith(id: '02'),
        _candidate.copyWith(id: '03', category: '国产剧'),
        _candidate.copyWith(id: '04', doubanId: '1249000'),
        _candidate.copyWith(id: '05', category: '电影解说'),
        _candidate.copyWith(id: '06', routes: const []),
        _candidate.copyWith(id: '07', sourceId: 'another'),
        _named(
          _candidate,
          '溪畔晚风',
        ).copyWith(id: '08', doubanId: '', director: '不同导演'),
        _named(_candidate, '溪畔另一部').copyWith(id: '09', doubanId: ''),
        _named(_candidate, '溪畔晚风').copyWith(
          id: '10',
          routes: const [
            CinemaRoute(
              name: '网页',
              episodes: [
                CinemaEpisode(name: '正片', url: 'https://example.com/watch'),
              ],
            ),
          ],
        ),
        _named(_candidate, '溪畔晚风').copyWith(id: '11', imdbId: 'tt1234568'),
        _candidate,
      ];
      final repo = _Repository()..respond = (s) async => items;
      final catalog = CinemaSupplementalCatalog(
        sources: [_a],
        repository: repo,
      );
      final result = await catalog.search(_work.copyWith(imdbId: 'tt1234567'));
      expect(result.map((m) => m.id), ['90']);
      expect(
        await catalog.search(
          _work.copyWith(imdbId: 'tt1234567'),
          known: [_candidate],
        ),
        isEmpty,
      );
    },
  );

  test('conflicting seasons rejected even with a shared subject ID', () async {
    final work = _named(_work, '海岸 第二季').copyWith(category: '剧集', aliases: '');
    final same = _named(_candidate, '海岸第2季').copyWith(
      category: '日本剧',
      routes: const [
        CinemaRoute(
          name: 'main',
          episodes: [
            CinemaEpisode(name: '第1集', url: 'https://example.com/1.m3u8'),
            CinemaEpisode(name: '第2集', url: 'https://example.com/2.m3u8'),
          ],
        ),
      ],
    );
    final repo = _Repository()
      ..respond = (s) async => [
        _named(same, '海岸 第1季').copyWith(id: '1'),
        _named(same, '海岸').copyWith(id: '2'),
        same,
      ];
    final catalog = CinemaSupplementalCatalog(sources: [_a], repository: repo);
    final accepted = await catalog.search(work);
    expect(accepted.single.routes.single.episodes.length, 2);
    expect(accepted.single.title, '海岸第2季');
  });

  test('a distinct alternate keyword is used only after no matches', () async {
    final repo = _Repository()
      ..respond = (s) async =>
          Uri.parse(s.url).queryParameters['wd'] == '黄昏的溪谷' ? [_candidate] : [];
    final catalog = CinemaSupplementalCatalog(sources: [_a], repository: repo);
    expect(await catalog.search(_work), hasLength(1));
    expect(repo.calls.length, 2);
  });

  test('no private files, secrets, disabled or unverified hosts', () async {
    final repo = _Repository()..respond = (s) async => [];
    final catalog = CinemaSupplementalCatalog(sources: [_a], repository: repo);
    for (final item in [
      _named(_work, 'file:///Movie.mkv'),
      _named(_work, 'https://ex.org?t=token'),
      _work.copyWith(sourceId: 'private'),
      _work.copyWith(sourceId: cinemaDirectSource.id),
      _work.copyWith(category: '综艺'),
      _work.copyWith(year: ''),
    ]) {
      expect(await catalog.search(item), isEmpty);
    }
    final blocked = CinemaSupplementalCatalog(
      sources: [
        _a.copyWith(enabled: false),
        _a.copyWith(url: 'https://hhzyapi.com.evil.com/api.php/provide/vod/'),
        _a.copyWith(url: 'https://hhzyapi.com/api.php/provide/vod/?wd=user'),
        _a.copyWith(url: 'https://private@hhzyapi.com/api.php/provide/vod/'),
        _a.copyWith(url: 'http://hhzyapi.com/api.php/provide/vod/'),
        _a.copyWith(kind: CinemaSourceKind.direct),
      ],
      repository: repo,
    );
    expect(await blocked.search(_work), isEmpty);
    expect(repo.calls, isEmpty);
  });

  test(
    'bounded retries, global cap, no concurrent requests to a provider',
    () async {
      final active = <String>{};
      var peak = 0;
      final repo = _Repository()
        ..respond = (s) async {
          final host = Uri.parse(s.url).host;
          expect(active.add(host), isTrue);
          if (active.length > peak) peak = active.length;
          await Future<void>.delayed(const Duration(milliseconds: 1));
          active.remove(host);
          return [];
        };
      final catalog = CinemaSupplementalCatalog(
        sources: [...bundledCinemaSources, ...bundledCinemaSources],
        repository: repo,
      );
      expect(await catalog.search(_work), isEmpty);
      expect(peak, 3);
      expect(repo.calls.length, 10);
      expect(repo.calls.map((s) => s.url).toSet(), hasLength(10));
    },
  );

  test(
    'closing while waiting cancels transport and rejects late results',
    () async {
      final release = Completer<List<CinemaTitle>>();
      final repo = _Repository()..respond = (s) => release.future;
      final catalog = CinemaSupplementalCatalog(
        sources: [_a],
        repository: repo,
      );
      final pending = catalog.search(
        _work,
        onBatch: (_) => fail('stale result'),
      );
      expect(repo.calls, hasLength(1));
      catalog.close();
      expect(repo.tokens.single.isCancelled, isTrue);
      release.complete([_candidate]);
      expect(await pending, isEmpty);
    },
  );

  test(
    'timeout aborts the single actual request, no retry past deadline',
    () async {
      final release = Completer<List<CinemaTitle>>();
      final repo = _Repository()..respond = (s) => release.future;
      final catalog = CinemaSupplementalCatalog(
        sources: [_a],
        repository: repo,
        timeout: const Duration(milliseconds: 35),
      );
      expect(await catalog.search(_work), isEmpty);
      expect(repo.calls, hasLength(1));
      expect(repo.tokens.single.isCancelled, isTrue);
      release.complete([]);
    },
  );

  for (final sourceId in ['maccms-juliang', 'maccms-ikun']) {
    test(
      'documentary live $sourceId',
      () async {
        final prior = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prior);
        await useLiveSystemProxy();
        const anchor = CinemaTitle(
          id: '1778459',
          sourceId: 'douban-discovery',
          title: '人生七年6',
          year: '1998',
          doubanId: '1778459',
          category: '电影',
          genres: '纪录片 / 传记',
          aliases: '42 Up / 人生七载之当我四十二 / 42岁起 / 人生七年第六季 / Forty Two Up',
        );
        final source = bundledCinemaSources.singleWhere(
          (s) => s.id == sourceId,
        );
        final catalog = CinemaSupplementalCatalog(
          sources: [source],
          repository: CinemaRepository(),
        );
        addTearDown(catalog.close);
        final matches = await catalog.search(anchor);
        expect(matches, isNotEmpty);
        final group = groupCinemaTitles([anchor, ...matches]).single;
        final hit = group.variants.firstWhere((t) => t.sourceId == sourceId);
        final route = hit.routes.firstWhere(
          (r) => r.episodes.any((ep) => ep.isDirect),
        );
        final ep = route.episodes.firstWhere((e) => e.isDirect);
        stdout.writeln(
          'DOC $sourceId ${hit.title} ${hit.year} ${hit.category} ${hit.doubanId} ${route.name} ${ep.name}',
        );
        if (Platform.environment['NAKU_DOCUMENTARY_SILENT'] != '1') return;
        MediaKit.ensureInitialized(
          libmpv: Platform.environment['NAKU_TEST_MPV']!,
        );
        final media = await resolveCinemaMedia(
          source: source,
          route: route,
          episode: ep,
          resolve: (_, _) => throw StateError('no web resolver'),
        );
        // Use the app's HLS transport, headers, segment cache and playlist
        // handling. Opening a provider playlist directly skips that path.
        final dir = await Directory.systemTemp.createTemp('naku-catalogue-');
        addTearDown(() => dir.delete(recursive: true));
        final cache = CinemaMediaCache(directory: dir);
        addTearDown(cache.shutdown);
        final stream = await cache.open(
          media.url,
          media.headers,
          hls: true,
          detectAds: true,
          backgroundPrefetchAllowed: false,
        );
        expect(stream, isNotNull);
        addTearDown(stream!.session.close);
        final player = Player(
          configuration: const PlayerConfiguration(vo: 'null'),
        );
        addTearDown(player.dispose);
        final native = player.platform as NativePlayer;
        await configureNativePlayback(
          native,
          Uri.parse(stream.url),
          isCurrent: () => true,
          automaticRoute: true,
          diskCache: false,
        );
        for (final entry in {
          'ao': 'null',
          'aid': 'no',
          'vid': 'auto',
          'cache': 'yes',
          'sid': 'no',
          'sub-auto': 'no',
        }.entries) {
          await native.setProperty(entry.key, entry.value);
        }
        final clock = Stopwatch()..start();
        await player.open(Media(stream.url));
        Future<void> waitFor(bool Function() ready) async {
          for (var i = 0; i < 300 && !ready(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          expect(ready(), isTrue);
        }

        await waitFor(
          () =>
              player.state.duration.inMinutes > 90 &&
              player.state.position.inMilliseconds > 200,
        );
        final elapsed = clock.elapsedMilliseconds;
        final width = await native.getProperty('video-params/w');
        final height = await native.getProperty('video-params/h');
        expect(int.tryParse(width), greaterThan(0));
        final middle = player.state.duration.inSeconds ~/ 2;
        clock.reset();
        await player.seek(Duration(seconds: middle));
        await waitFor(
          () => player.state.position.inMilliseconds > middle * 1000 + 300,
        );
        final start = player.state.position;
        await waitFor(
          () =>
              player.state.position - start > const Duration(milliseconds: 350),
        );
        stdout.writeln(
          'VIDEO $sourceId ${width}x$height ${player.state.duration.inSeconds}s started=${elapsed}ms resumed=${clock.elapsedMilliseconds}ms',
        );
      },
      skip: Platform.environment['NAKU_DOCUMENTARY_LIVE'] != '1',
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }

  test(
    'live alternate name recovery from the year-filtered catalogues',
    () async {
      final prior = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prior);
      await useLiveSystemProxy();
      for (final (title, year, id, director, kind) in [
        ('东京故事', '1953', '1291568', '小津安二郎', '电影'),
        ('东京物语', '1953', '1291568', '小津安二郎', '电影'),
        ('晚春', '1949', '', '小津安二郎', '电影'),
        ('东京爱情故事', '1991', '', '', '剧集'),
        ('大明王朝1566', '2007', '', '', '剧集'),
      ]) {
        final catalog = CinemaSupplementalCatalog(
          sources: bundledCinemaSources,
          repository: CinemaRepository(),
        );
        final watch = Stopwatch()..start();
        final items = await catalog.search(
          _named(_work, title).copyWith(
            year: year,
            director: director,
            category: kind,
            actors: '',
            aliases: '',
            doubanId: id,
          ),
        );
        stdout.writeln(
          'SUPPLEMENT $title ${watch.elapsedMilliseconds}ms: ${items.map((i) => "${i.title}/${i.year}/${i.sourceId}").join(" ")}',
        );
        expect(items, isNotEmpty);
        expect(
          items.every((i) => i.year == year && i.routes.isNotEmpty),
          isTrue,
        );
        if (kind == '剧集') {
          expect(
            items.any((i) => i.routes.any((r) => r.episodes.length > 1)),
            isTrue,
          );
        }
        if (Platform.environment['NAKU_SUPPLEMENTAL_MEDIA_LIVE'] == '1') {
          final probe = CinemaMediaProbe(
            routingPolicy: CinemaMediaRoutingPolicy.directOnly,
          );
          try {
            final results = await Future.wait(
              items.map((item) async {
                final ep = item.routes
                    .expand((r) => r.episodes)
                    .firstWhere((e) => e.isDirect);
                final m = await probe.measure(
                  ep.url,
                  const {},
                  hls: Uri.parse(ep.url).path.endsWith('.m3u8'),
                );
                stdout.writeln(
                  'MEDIA $title ${item.sourceId} ${m.ok} ${m.width}x${m.height}',
                );
                return m.ok;
              }),
            );
            expect(results, contains(true));
          } finally {
            probe.transport.dio.close(force: true);
          }
        }
        catalog.close();
      }
    },
    skip: Platform.environment['NAKU_SUPPLEMENTAL_LIVE'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
