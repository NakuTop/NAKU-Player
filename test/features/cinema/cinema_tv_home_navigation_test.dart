// Use the image cache package's existing SQLite backend in this platform fixture.
// ignore: depend_on_referenced_packages
import 'package:sqflite/sqflite.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:kazumi/features/cinema/cinema_show_picker.dart';
import 'package:kazumi/features/cinema/cinema_card_ratings.dart';
import 'package:kazumi/features/cinema/cinema_tv_nas_card.dart';
import 'dart:io';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_detail_artwork.dart';
import 'package:kazumi/features/cinema/cinema_featured_wall.dart';
import 'package:kazumi/features/cinema/cinema_home_page.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_player_page.dart';
import 'package:kazumi/features/cinema/cinema_nas_page.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';
import 'package:kazumi/features/cinema/cinema_navigation_preferences.dart';
import 'package:kazumi/features/cinema/cinema_neon_decode.dart';
import 'package:kazumi/features/cinema/cinema_pane_transition.dart';
import 'package:kazumi/features/cinema/cinema_filters.dart';
import 'package:kazumi/features/cinema/cinema_resource_badge.dart';
import 'package:kazumi/features/cinema/cinema_ratings.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_theme.dart';
import 'package:kazumi/features/cinema/cinema_tv_application.dart';
import 'package:kazumi/features/cinema/douban/douban_models.dart';
import 'package:kazumi/features/cinema/douban/douban_page.dart';
import 'package:kazumi/features/cinema/douban/douban_repository.dart';
import 'package:kazumi/features/cinema/douban/douban_themes.dart';
import 'package:kazumi/services/platform/naku_device.dart';

const _source = CinemaSource(
  id: 'tv-fixture',
  name: '电视测试目录',
  kind: CinemaSourceKind.maccms,
  url: 'https://tv-fixture.invalid/api',
);
const _movie = CinemaTitle(
  id: 'movie',
  sourceId: 'tv-fixture',
  title: '电影测试作品',
  category: '剧情片',
  year: '2026',
  routes: [
    CinemaRoute(
      name: '测试片源',
      episodes: [
        CinemaEpisode(name: '正片', url: 'https://media.invalid/movie.mp4'),
      ],
    ),
  ],
);
const _variety = CinemaTitle(
  id: 'variety',
  sourceId: 'tv-fixture',
  title: '综艺测试节目',
  category: '大陆综艺',
  routes: [
    CinemaRoute(
      name: '测试片源',
      episodes: [
        CinemaEpisode(
          name: '20261120 上',
          url: 'https://media.invalid/show-1.mp4',
        ),
        CinemaEpisode(
          name: '20261120 下',
          url: 'https://media.invalid/show-2.mp4',
        ),
        CinemaEpisode(
          name: '20261120 加更版',
          url: 'https://media.invalid/bonus.mp4',
        ),
      ],
    ),
  ],
);
const _series = CinemaTitle(
  id: 'series',
  sourceId: 'tv-fixture',
  title: '剧集测试作品',
  category: '欧美剧',
  year: '2026',
  routes: [
    CinemaRoute(
      name: '测试片源',
      episodes: [
        CinemaEpisode(
          name: '第 1 集',
          url: 'https://media.invalid/episode-1.mp4',
        ),
        CinemaEpisode(
          name: '第 2 集',
          url: 'https://media.invalid/episode-2.mp4',
        ),
      ],
    ),
  ],
);

class _TVOriginalEngine extends CinemaOriginalEngine {
  @override
  bool get available => true;
}

class _RetryProbe extends CinemaMediaProbe {
  _RetryProbe({this.failFirst = true})
    : super(transport: CinemaMediaTransport(dio: Dio()));
  final bool failFirst;
  Completer<void>? confirmHD;
  int retries = 0;
  final reads = <String>[];

  @override
  void invalidate() {
    super.invalidate();
    retries++;
  }

  @override
  Future<CinemaMediaProbeResult> measureAt(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
    int positionSeconds = 0,
  }) async {
    reads.add(url);
    if (confirmHD != null) {
      if (reads.length == 1) {
        return CinemaMediaProbeResult(
          ok: true, elapsedMs: 18, width: 1152, height: 650, mbps: 20,
          hlsVariants: [Uri.parse('https://media.invalid/low.m3u8')],
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
      }
      await confirmHD!.future;
    }
    if (failFirst && retries == 0) {
      return const CinemaMediaProbeResult(ok: false, elapsedMs: 30);
    }
    return const CinemaMediaProbeResult(
      ok: true,
      elapsedMs: 15,
      width: 1920,
      height: 1080,
      mbps: 20,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    );
  }
}

class _Repository extends CinemaRepository {
  final searches = <String>[];
  @override
  Future<List<CinemaCategory>> categories(CinemaSource source) async => const [
    CinemaCategory(id: 'movie', name: '剧情片'),
    CinemaCategory(id: 'series', name: '欧美剧'),
    CinemaCategory(id: 'variety', name: '大陆综艺'),
  ];
  @override
  Future<CinemaPage> browse(
    CinemaSource source, {
    String? categoryId,
    int page = 1,
  }) async => CinemaPage(
    items: [
      switch (categoryId) {
        'series' => _series,
        'variety' => _variety,
        _ => _movie,
      },
    ],
  );
  @override
  Future<CinemaPage> browseFiltered(
    CinemaSource source, {
    String? categoryId,
    String year = '',
    int page = 1,
  }) => browse(source, categoryId: categoryId, page: page);
  @override
  Future<CinemaPage> search(
    CinemaSource source,
    String keyword, {
    int page = 1,
  }) async {
    searches.add(keyword);
    if (keyword == '赛博朋克：边缘行者') {
      return CinemaPage(
        items: const [
          CinemaTitle(
            id: 'edgerunners',
            sourceId: 'maccms-feifan',
            title: '赛博朋克：边缘跑手',
            category: '日本动漫',
            year: '2022',
          ),
        ],
      );
    }
    if (keyword == _variety.title) return CinemaPage(items: [_variety]);
    return CinemaPage(items: [keyword.contains('剧') ? _series : _movie]);
  }

  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async =>
      title.id == _variety.id
      ? _variety
      : title.category.contains('剧')
      ? _series
      : _movie;
}

class _ArchivedSourceRepository extends _Repository {
  final late = Completer<CinemaPage>();
  final searchedSources = <String>[];
  final resumed = CinemaTitle.fromJson({
    ..._series.toJson(),
    'title': '${_series.title} 第二季',
    'doubanId': '100018',
    'routes': [
      CinemaRoute(
        name: '新线路',
        episodes: [
          _series.routes.single.episodes.last,
          _series.routes.single.episodes.first,
        ],
      ).toJson(),
    ],
  });

  @override
  Future<CinemaPage> search(
    CinemaSource source,
    String keyword, {
    int page = 1,
  }) {
    searchedSources.add(source.id);
    searches.add(keyword);
    return late.future;
  }

  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async =>
      title.key == resumed.key ? resumed : super.detail(source, title);
}

class _LatePosterRepository extends _Repository {
  static const prioritySource = CinemaSource(
    id: 'priority',
    name: '首选测试源',
    kind: CinemaSourceKind.maccms,
    url: 'https://priority.invalid/api',
  );
  static const early = CinemaTitle(
    id: 'night',
    sourceId: 'tv-fixture',
    title: '灯塔之夜',
    category: '剧情片',
    year: '2024',
    imdbId: 'tt0001241',
  );
  final preferred = early.copyWith(
    id: 'preferred-night',
    sourceId: prioritySource.id,
  );
  static const exact = CinemaTitle(
    id: 'tower',
    sourceId: 'priority',
    title: '灯塔',
    category: '剧情片',
    year: '2018',
    imdbId: 'tt0001242',
  );
  final latePage = Completer<CinemaPage>();
  final opened = <String>[];

  @override
  Future<CinemaPage> search(
    CinemaSource source,
    String keyword, {
    int page = 1,
  }) {
    if (keyword != '灯塔') return super.search(source, keyword, page: page);
    return source.id == prioritySource.id
        ? latePage.future
        : Future.value(CinemaPage(items: [early]));
  }

  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async {
    opened.add(title.key);
    return title.copyWith(routes: _movie.routes);
  }
}

const _chartMovie = DoubanTitle(
  id: '100007',
  title: '榜单测试影片',
  kind: DoubanKind.movie,
  year: '2026',
  score: 8.6,
);

class _StartingStore extends CinemaStore {
  _StartingStore() : super(defaults: const [_source]);

  final startup = Completer<void>();

  @override
  Future<void> load() => startup.future;
}

class _Discovery extends DoubanRepository {
  _Discovery({this.includeTop250 = false});
  final bool includeTop250;
  final kinds = <DoubanKind>[];
  bool offline = false;

  @override
  Future<DoubanCharts> charts({required CancelToken cancelToken}) async =>
      DoubanCharts(
        [
          const DoubanChartSection('豆瓣新片榜', [_chartMovie]),
          const DoubanChartSection('一周口碑榜', [
            DoubanTitle(id: '100008', title: '口碑榜影片', kind: DoubanKind.movie),
          ]),
          if (includeTop250)
            const DoubanChartSection('豆瓣电影TOP250', [
              DoubanTitle(
                id: '100010',
                title: '随机预览影片',
                kind: DoubanKind.movie,
              ),
            ], collection: DoubanRanking.top250),
        ],
        const {'动作': '5', '剧情': '11'},
      );

  @override
  Future<List<DoubanTitle>> rankedMovies(
    DoubanRanking ranking, {
    required int start,
    required CancelToken cancelToken,
  }) async => [
    if (ranking == DoubanRanking.top250 && start == 0)
      const DoubanTitle(id: '100011', title: '榜首影片', kind: DoubanKind.movie),
    if (ranking == DoubanRanking.top250 && start == 50)
      const DoubanTitle(id: '100061', title: '下一页影片', kind: DoubanKind.movie),
  ];

  @override
  Future<List<DoubanTitle>> genreChart(
    String type, {
    required CancelToken cancelToken,
    int start = 0,
  }) async => [
    if (type == '11')
      const DoubanTitle(id: '100009', title: '剧情榜影片', kind: DoubanKind.movie),
  ];

  @override
  Future<DoubanTitle> chartMovie(DoubanTitle row, CancelToken token) async =>
      row;

  @override
  Future<List<DoubanTagGroup>> tagGroups({
    required DoubanKind kind,
    DoubanFilters filters = const DoubanFilters(),
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<DoubanResultPage> browse({
    required DoubanKind kind,
    String? sort,
    List<String> tags = const [],
    DoubanFilters filters = const DoubanFilters(),
    int start = 0,
    int count = 20,
    CancelToken? cancelToken,
  }) async {
    kinds.add(kind);
    if (offline) throw const SocketException('no network');
    return DoubanResultPage(
      items: [
        DoubanTitle(
          id: kind == DoubanKind.movie
              ? '100001'
              : filters.format == '综艺'
              ? '100004'
              : '100002',
          title: kind == DoubanKind.movie
              ? _movie.title
              : filters.format == '综艺'
              ? _variety.title
              : _series.title,
          kind: kind,
          year: '2026',
        ),
      ],
      start: 0,
      nextStart: 1,
      hasMore: false,
    );
  }
}

const _threeScores = CinemaRatings(
  identity: RatingIdentity(doubanId: '100003'),
  message: '',
  ratings: [
    CinemaRating(provider: '豆瓣', value: 9.4, note: '官网', verified: true),
    CinemaRating(provider: 'IMDb', value: 8.7, note: '官网', verified: true),
    CinemaRating(
      provider: '烂番茄',
      value: 73,
      scale: 100,
      note: '官网',
      verified: true,
    ),
  ],
);

class _IdentityDiscovery extends CinemaSearchDiscoveryRepository {
  final queries = <String>[];
  @override
  Future<CinemaSearchDiscovery> search(
    String keyword, {
    CancelToken? cancelToken,
  }) async {
    queries.add(keyword);
    return const CinemaSearchDiscovery(
      titles: [
        CinemaDiscoveryTitle(
          id: '100003',
          title: 'NAS 测试影片',
          year: '2026',
          kind: 'movie',
          identityVerified: true,
        ),
      ],
    );
  }
}

class _Ratings extends CinemaRatingsRepository {
  final notifier = ChangeNotifier();
  final requests = <CinemaTitle>[];
  final effective = <CinemaTitle>[];
  bool hydrate = false;
  CinemaRatings? cached;
  Completer<CinemaRatings>? pending;
  @override
  Listenable get changes => notifier;
  @override
  CinemaRatings peek(CinemaTitle title) =>
      cached ??
      const CinemaRatings(
        identity: RatingIdentity(),
        ratings: [],
        message: '测试评分',
      );
  @override
  Future<void> restore() async {}
  @override
  Future<CinemaRatings> load(CinemaTitle title, {bool force = false}) async =>
      peek(title);
  @override
  Future<CinemaRatings> loadQuickRatings(CinemaTitle title) async =>
      peek(title);
  @override
  Future<CinemaRatings> loadForCard(
    CinemaTitle title, {
    bool Function()? isCurrent,
    Future<CinemaTitle> Function(CinemaTitle)? resolveTitle,
  }) async {
    requests.add(title);
    effective.add(
      hydrate && resolveTitle != null ? await resolveTitle(title) : title,
    );
    final gate = pending;
    if (gate == null) return peek(title);
    final result = await gate.future;
    if (isCurrent?.call() != false) {
      cached = result;
      notifier.notifyListeners();
    }
    return result;
  }

  @override
  Future<CinemaRatings> loadForProvider(
    CinemaTitle title,
    String provider, {
    bool Function()? isCurrent,
    Future<CinemaTitle> Function(CinemaTitle)? resolveTitle,
  }) async => peek(title);
  @override
  Future<DoubanSubjectDetails> loadDoubanDetails(
    CinemaTitle title, {
    RatingIdentity? identity,
    bool force = false,
  }) async => const DoubanSubjectDetails(doubanId: '', note: '测试资料');
}

class _Artwork extends CinemaDetailArtworkRepository {
  @override
  Future<CinemaDetailArtwork> resolve(
    CinemaTitle title, {
    RatingIdentity identity = const RatingIdentity(),
    CancelToken? cancelToken,
    bool Function()? isCurrent,
    bool force = false,
  }) async => const CinemaDetailArtwork(url: '');
  @override
  Future<CinemaDetailArtwork> resolveLandscape(
    CinemaTitle title, {
    RatingIdentity identity = const RatingIdentity(),
    CancelToken? cancelToken,
    bool Function()? isCurrent,
    bool force = false,
  }) async => const CinemaDetailArtwork(url: '');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory posterSupport;
  setUpAll(() async {
    databaseFactory = databaseFactorySqflitePlugin;
    posterSupport = await Directory.systemTemp.createTemp(
      'naku-tv-poster-store-',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => posterSupport.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.tekartik.sqflite'),
      (call) async {
        return switch (call.method) {
          'getDatabasesPath' => posterSupport.path,
          'openDatabase' => {'id': 1},
          'query' => <Map<String, Object?>>[],
          'batch' => <Object?>[],
          'insert' || 'update' => 1,
          _ => null,
        };
      },
    );
  });
  tearDownAll(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.tekartik.sqflite'),
      null,
    );
    await posterSupport.delete(recursive: true);
  });
  setUpAll(() async {
    final capture =
        Platform.environment['NAKU_TV_UI_OUTPUT'] ??
        const String.fromEnvironment('NAKU_TV_UI_OUTPUT');
    if (capture.isEmpty) return;
    final font = await rootBundle.load('assets/fonts/MiSans-Regular.ttf');
    for (final family in [
      'Roboto',
      '.AppleSystemUIFont',
      'MI_Sans_Regular',
      'Ahem',
    ]) {
      await (FontLoader(family)..addFont(Future.value(font))).load();
    }
    final icons = await rootBundle.load('fonts/MaterialIcons-Regular.otf');
    await (FontLoader('MaterialIcons')..addFont(Future.value(icons))).load();
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late CinemaStore store;
  late _Repository repository;
  late _Discovery discovery;
  late _Ratings ratings;
  late CinemaNavigationPreferences navigation;
  setUp(() async {
    NakuDevice.isTV = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          CinemaNASClient.channel,
          (_) async => <String, dynamic>{},
        );
    directory = await Directory.systemTemp.createTemp('naku-tv-home-test-');
    store = CinemaStore(
      file: File('${directory.path}/library.json'),
      defaults: const [_source],
    );
    await store.load();
    await store.toggleFavorite(_movie);
    repository = _Repository();
    discovery = _Discovery();
    ratings = _Ratings();
    navigation = CinemaNavigationPreferences(
      readValue: () => true,
      writeValue: (_) async {},
    );
  });
  tearDown(() async {
    NakuDevice.isTV = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(CinemaNASClient.channel, null);
    await store.flush();
    store.dispose();
    navigation.dispose();
    ratings.notifier.dispose();
    await directory.delete(recursive: true);
  });
  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1280, 720),
    double scale = 1,
    double keyboard = 0,
    CinemaStore? startupStore,
    CinemaMediaProbe? probe,
    bool enableSearchDiscovery = false,
    CinemaSearchDiscoveryRepository? searchDiscovery,
    Stream<void>? tvNetworkAvailable,
    CinemaOriginalSearch? originalSearch,
    Widget Function(CinemaPlayerPage)? playerPageBuilder,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: CinemaTheme.data,
        home: RepaintBoundary(
          key: const ValueKey('home-tv-capture'),
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
              viewInsets: EdgeInsets.only(bottom: keyboard),
              disableAnimations: true,
            ),
            child: CinemaTVApplication(
              now: () => Duration.zero,
              screensaverBuilder: (_) => const Scaffold(body: Text('屏保测试页')),
              home: CinemaHomePage(
                store: startupStore ?? store,
                repository: repository,
                tvNetworkAvailable: tvNetworkAvailable,
                detailMediaProbe: probe,
                catalogDiscovery: discovery,
                doubanThemeCatalog: DoubanThemeCatalog(),
                ratingsRepository: ratings,
                artworkRepository: _Artwork(),
                navigationPreferences: navigation,
                originalSearch: originalSearch,
                originalEngine: originalSearch == null
                    ? null
                    : _TVOriginalEngine(),
                playerPageBuilder: playerPageBuilder,
                enableWatchTogether: false,
                enableSearchDiscovery: enableSearchDiscovery,
                searchDiscovery: searchDiscovery,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> clean(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    // The real image cache schedules its database maintenance after 10s.
    await tester.pump(const Duration(seconds: 11));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }

  const header = [
    'search',
    'home',
    'movies',
    'series',
    'variety',
    'douban',
    'nas',
    'webcast',
    'mine',
    'screensaver',
  ];

  Future<void> moveFromHomeTo(WidgetTester tester, String destination) async {
    for (final key in header.skip(header.indexOf('home') + 1)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(
        Focus.of(tester.element(find.byKey(ValueKey('tv-nav-$key')))).hasFocus,
        isTrue,
        reason: 'Expected remote focus on $key',
      );
      if (key == destination) return;
    }
    fail('Missing TV destination $destination');
  }

  testWidgets('TV cold start waits for the library before offering retry', (
    tester,
  ) async {
    final cold = _StartingStore();
    addTearDown(cold.dispose);
    await mount(tester, startupStore: cold);
    await tester.pump(const Duration(seconds: 2));
    expect(discovery.kinds, isEmpty);
    expect(find.text('片库暂时未能加载'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(find.bySemanticsLabel('正在加载推荐'), findsOneWidget);
    cold.startup.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tv-spotlight-title')), findsOneWidget);
    expect(find.bySemanticsLabel('正在加载推荐'), findsNothing);
    await clean(tester);
  });

  testWidgets('TV still offers manual retry if library startup fails', (
    tester,
  ) async {
    final cold = _StartingStore();
    addTearDown(cold.dispose);
    await mount(tester, startupStore: cold);
    cold.startup.completeError(const FileSystemException('library unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('片库暂时未能加载'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text(_movie.title), findsWidgets);
    expect(find.text('片库暂时未能加载'), findsNothing);
    await clean(tester);
  });

  testWidgets('TV recovers an empty catalogue once when connectivity returns',
      (tester) async {
    final network = StreamController<void>.broadcast();
    addTearDown(network.close);
    discovery.offline = true;
    await mount(tester, tvNetworkAvailable: network.stream);
    expect(find.text('片库暂时未能加载'), findsOneWidget);
    final before = discovery.kinds.length;
    discovery.offline = false;
    network..add(null)..add(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    // The fixture lacks artwork, so the placeholder also contains its title.
    expect(find.text(_movie.title), findsWidgets);
    expect(find.text('片库暂时未能加载'), findsNothing);
    final recovered = discovery.kinds.length;
    expect(recovered, before + 1);
    network.add(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(discovery.kinds.length, recovered);
    await clean(tester);
    expect(network.hasListener, isFalse);
  });

  testWidgets(
    'TV header keeps Mine then Screensaver and removes unrelated destinations',
    (tester) async {
      await mount(tester);
      for (final key in header) {
        expect(find.byKey(ValueKey('tv-nav-$key')), findsOneWidget);
      }
      final mine = tester.getRect(find.byKey(const ValueKey('tv-nav-mine'))),
          saver = tester.getRect(
            find.byKey(const ValueKey('tv-nav-screensaver')),
          );
      expect(saver.left, greaterThanOrEqualTo(mine.right));
      expect(saver.center.dy, mine.center.dy);
      expect(find.text('动漫'), findsNothing);
      expect(find.text('设置'), findsNothing);
      expect(find.text('下载'), findsNothing);
      expect(find.text('一起看'), findsNothing);
      expect(find.byType(CinemaFeaturedWall), findsNothing);
      expect(find.byType(CinemaGlass), findsNothing);
      expect(find.byType(CinemaPaneTransition), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      await moveFromHomeTo(tester, 'screensaver');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('屏保测试页'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('屏保测试页'), findsNothing);
      expect(find.byKey(const ValueKey('tv-nav-screensaver')), findsOneWidget);
      await clean(tester);
    },
  );

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  void expectFocus(WidgetTester tester, String key) {
    final bounds = tester.getRect(find.byKey(ValueKey(key)));
    expect(
      bounds.contains(FocusManager.instance.primaryFocus!.rect.center),
      isTrue,
      reason: 'Expected remote focus on $key',
    );
  }

  Future<void> openDouban(WidgetTester tester) async {
    await moveFromHomeTo(tester, 'douban');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(DoubanPage), findsOneWidget);
    expectFocus(tester, 'tv-douban-chart');
    expect(find.text('排行榜'), findsOneWidget);
    expect(find.text('豆瓣新片榜'), findsOneWidget);
    expect(find.text(_chartMovie.title), findsOneWidget);
  }

  testWidgets('TV Douban switches movie, series and chart tabs by D-pad', (
    tester,
  ) async {
    await mount(tester, size: const Size(960, 540));
    await openDouban(tester);
    for (final (direction, tab, title) in [
      (LogicalKeyboardKey.arrowLeft, 'tv', _series.title),
      (LogicalKeyboardKey.arrowLeft, 'movie', _movie.title),
      (LogicalKeyboardKey.arrowRight, 'tv', _series.title),
      (LogicalKeyboardKey.arrowRight, 'chart', _chartMovie.title),
    ]) {
      await press(tester, direction);
      expectFocus(tester, 'tv-douban-$tab');
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text(title), findsOneWidget);
    }
    await clean(tester);
  });

  testWidgets('TV Douban D-pad switches genre and weekly charts', (
    tester,
  ) async {
    await mount(tester, size: const Size(960, 540));
    await openDouban(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expectFocus(tester, 'tv-douban-menu-分类榜');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(Dialog), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('剧情榜影片'), findsOneWidget);
    expectFocus(tester, 'tv-douban-menu-分类榜');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expectFocus(tester, 'tv-douban-section-一周口碑榜');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('剧情榜影片'), findsNothing);
    expect(find.text('口碑榜影片'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expectFocus(tester, 'tv-douban-title-100008');
    await clean(tester);
  });

  testWidgets(
    'TV Douban TOP250 uses ranked pages and retains rank 51 after details',
    (tester) async {
      discovery = _Discovery(includeTop250: true);
      await mount(tester);
      await openDouban(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expectFocus(tester, 'tv-douban-section-豆瓣电影TOP250');
      await press(tester, LogicalKeyboardKey.select);

      void expectRank(String id, String title, int rank) {
        final poster = find.byKey(ValueKey('tv-douban-title-$id'));
        expect(
          find.descendant(of: poster, matching: find.text(title)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: poster, matching: find.text('$rank')),
          findsOneWidget,
        );
        expect(find.text('随机预览影片'), findsNothing);
      }

      expectRank('100011', '榜首影片', 1);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expectFocus(tester, 'tv-douban-menu-排名');
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('51–100'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('榜首影片'), findsNothing);
      expectRank('100061', '下一页影片', 51);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expectFocus(tester, 'tv-douban-title-100061');
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byKey(const ValueKey('tv-static-detail')), findsOneWidget);
      expect(find.text('下一页影片'), findsOneWidget);
      await back(tester);
      expectRank('100061', '下一页影片', 51);
      expect(find.textContaining('51–100'), findsOneWidget);
      expectFocus(tester, 'tv-douban-title-100061');
      await clean(tester);
    },
  );

  testWidgets(
    'TV Douban chart resolves enabled playback and restores poster and home focus',
    (tester) async {
      final fixtures = _ArchivedSourceRepository();
      final probe = _RetryProbe(failFirst: false);
      repository = fixtures;
      await tester.runAsync(
        () => store.saveSource(
          _LatePosterRepository.prioritySource.copyWith(enabled: false),
        ),
      );
      CinemaPlayerPage? opened;
      await mount(
        tester,
        probe: probe,
        playerPageBuilder: (page) {
          opened = page;
          return const Scaffold(body: Text('榜单播放测试'));
        },
      );
      await openDouban(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      final poster = 'tv-douban-title-${_chartMovie.id}';
      expectFocus(tester, poster);
      await press(tester, LogicalKeyboardKey.select);
      final detail = find.byKey(const ValueKey('tv-static-detail'));
      final play = find.byKey(const ValueKey('cinema-detail-primary-play'));
      expect(detail, findsOneWidget);
      expect(find.text(_chartMovie.title), findsOneWidget);
      expect(tester.widget<FilledButton>(play).onPressed, isNull);
      expect(fixtures.searches, contains(_chartMovie.title));
      expect(fixtures.searchedSources, everyElement(_source.id));

      final provider = CinemaTitle(
        id: 'chart-movie',
        sourceId: _source.id,
        title: _chartMovie.title,
        doubanId: _chartMovie.id,
        category: '电影',
        year: _chartMovie.year,
        routes: _movie.routes,
      );
      fixtures.late.complete(CinemaPage(items: [provider]));
      await tester.pumpAndSettle();
      expect(probe.reads, contains(provider.routes.single.episodes.single.url));
      expect(tester.widget<FilledButton>(play).onPressed, isNotNull);
      await back(tester);
      expect(detail, findsNothing);
      expectFocus(tester, poster);
      await press(tester, LogicalKeyboardKey.select);
      expectFocus(tester, 'cinema-detail-primary-play');
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('榜单播放测试'), findsOneWidget);
      final player = opened!;
      expect(player.source.id, _source.id);
      expect(player.title.key, provider.key);
      expect(player.title.title, _chartMovie.title);
      expect(player.title.doubanId, _chartMovie.id);
      final route = player.title.routes[player.routeIndex];
      expect(
        route.episodes[player.episodeIndex].url,
        provider.routes.single.episodes.single.url,
      );
      await back(tester);
      expectFocus(tester, poster);
      await back(tester);
      expect(find.byType(DoubanPage), findsNothing);
      expect(find.text('为你推荐'), findsOneWidget);
      expectFocus(tester, 'tv-nav-douban');
      await clean(tester);
    },
  );

  for (final (index, identified) in [
    (1, false),
    (2, false),
    (1, true),
    (2, true),
  ]) {
    testWidgets(
      'TV primary play keeps only main history, saved item $index, linked card $identified',
      (tester) async {
        await tester.runAsync(
          () => store.recordProgress(
            title: identified
                ? _variety.copyWith(year: '2026', doubanId: '100004')
                : _variety,
            routeIndex: 0,
            episodeIndex: index,
            positionSeconds: 83,
            durationSeconds: 4000,
          ),
        );
        final probe = _RetryProbe(failFirst: false);
        addTearDown(() => probe.transport.dio.close(force: true));
        CinemaPlayerPage? opened;
        await mount(
          tester,
          probe: probe,
          playerPageBuilder: (page) {
            opened = page;
            return const SizedBox();
          },
        );
        await tester.tap(find.byKey(const ValueKey('tv-nav-variety')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(_variety.title).first);
        await tester.pumpAndSettle();
        final play = find.byKey(const ValueKey('cinema-detail-primary-play'));
        expect(
          find.descendant(
            of: play,
            matching: find.text(index == 1 ? '继续观看' : '开始观看'),
          ),
          findsOneWidget,
        );
        await tester.ensureVisible(play);
        if (identified) {
          tester.widget<FilledButton>(play).focusNode!.requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(play);
        }
        await tester.pumpAndSettle();
        expect(opened?.episodeIndex, index == 1 ? 1 : 0);
        expect(opened?.initialPositionSeconds, index == 1 ? 83 : isNull);
        expect(opened?.showPlaylist?.rows.map((row) => row.part), ['上', '下']);
        expect(probe.reads.any((url) => url.endsWith('bonus.mp4')), isFalse);
        await clean(tester);
      },
    );
  }

  testWidgets('TV directional navigation enters movie and series catalogues', (
    tester,
  ) async {
    await mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(
      Focus.of(
        tester.element(find.byKey(const ValueKey('tv-nav-movies'))),
      ).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('电影测试作品'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(
      Focus.of(
        tester.element(find.byKey(const ValueKey('tv-nav-series'))),
      ).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(discovery.kinds, contains(DoubanKind.tv));
    expect(find.textContaining('剧集测试作品'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(
      Focus.of(
        tester.element(find.byKey(const ValueKey('tv-nav-variety'))),
      ).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('剧集测试作品'), findsNothing);
    await tester.tap(find.text(_variety.title).first);
    await tester.pumpAndSettle();
    final episodes = find.byKey(const ValueKey('tv-detail-episodes'));
    await tester.ensureVisible(episodes);
    await tester.tap(episodes);
    await tester.pumpAndSettle();
    for (final (index, half) in ['上', '下'].indexed) {
      final label = '2026-11-20$half';
      expect(find.widgetWithText(ListTile, label), findsOneWidget);
      final row = tester.widget<CinemaShowPicker>(find.byType(CinemaShowPicker))
          .choices.singleWhere((item) => item.displayLabel == label);
      expect(row.candidate.episode, same(_variety.routes.first.episodes[index]));
    }
    await clean(tester);
  });
  testWidgets(
    'TV focus follows the same work when a late preferred source moves its poster',
    (tester) async {
      final repo = _LatePosterRepository();
      repository = repo;
      await tester.runAsync(() async {
        await store.saveSource(_LatePosterRepository.prioritySource);
        await store.reorderMovieSources([
          _LatePosterRepository.prioritySource.id,
          _source.id,
        ]);
      });
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('tv-nav-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tv-search-field')),
        '灯塔',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      Finder card(CinemaTitle t) => find.byKey(ValueKey('title-card:${t.key}'));
      final early = card(_LatePosterRepository.early);
      expect(early, findsOneWidget);
      for (var i = 0; i < 6 && !Focus.of(tester.element(early)).hasFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(Focus.of(tester.element(early)).hasFocus, isTrue);
      final focused = FocusManager.instance.primaryFocus;
      final position = tester.getCenter(early);
      repo.latePage.complete(
        CinemaPage(items: [_LatePosterRepository.exact, repo.preferred]),
      );
      await tester.pumpAndSettle();
      final merged = card(repo.preferred),
          other = card(_LatePosterRepository.exact);
      expect(merged, findsOneWidget);
      expect(other, findsOneWidget);
      expect(early, findsNothing);
      expect(tester.getCenter(other).dx, lessThan(tester.getCenter(merged).dx));
      expect(tester.getCenter(merged).dx, greaterThan(position.dx));
      expect(FocusManager.instance.primaryFocus, same(focused));
      expect(Focus.of(tester.element(merged)).hasFocus, isTrue);
      expect(Focus.of(tester.element(other)).hasFocus, isFalse);
      repo.opened.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(repo.opened, contains(repo.preferred.key));
      expect(repo.opened, isNot(contains(_LatePosterRepository.exact.key)));
      expect(find.byKey(const ValueKey('tv-detail-poster')), findsOneWidget);
      expect(find.text('灯塔之夜'), findsWidgets);
      await clean(tester);
    },
  );

  for (final (screen, scale, keyboard) in [
    (const Size(720, 405), 1.25, 0.0),
    (const Size(960, 540), 1.2, 295.0),
  ]) {
    testWidgets('TV remote input fits $screen with large text', (tester) async {
      await mount(tester, size: screen, scale: scale, keyboard: keyboard);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.enter);
      expectFocus(tester, 'tv-search-voice');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(find.byKey(const ValueKey('tv-search-field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('tv-search-field')),
        '电影测试',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await clean(tester);
    });
  }

  testWidgets(
    'TV remote enters voice first without starting a recorder or keyboard',
    (tester) async {
      const channel = MethodChannel('naku/tv_voice');
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'listen' ? '我 想 看 流浪 地球' : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await mount(tester, size: const Size(960, 540));
      expect(
        tester.getRect(find.byKey(const ValueKey('tv-nav-screensaver'))).right,
        lessThanOrEqualTo(960 - 30),
      );
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.enter);
      expectFocus(tester, 'tv-search-voice');
      expect(calls, isEmpty);
      expect(tester.testTextInput.isVisible, isFalse);
      await press(tester, LogicalKeyboardKey.enter);
      expect(calls.where((c) => c == 'listen').length, 1);
      expect(repository.searches, contains('流浪地球'));
      final before = repository.searches.length;
      await tester.tap(find.widgetWithText(TextButton, '电影').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '剧集').last);
      await tester.pumpAndSettle();
      expect(repository.searches.length, before);
      await back(tester);
      expectFocus(tester, 'tv-nav-home');
      await clean(tester);
    },
  );

  testWidgets('TV search fits a complete first row and contains focus inside the viewport', (tester) async {
    await mount(tester, size: const Size(960, 540));
    await tester.tap(find.byKey(const ValueKey('tv-nav-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('tv-search-field')), '电影测试');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final card = find.byKey(ValueKey('title-card:${_movie.key}'));
    final ink = find.ancestor(of: card, matching: find.byType(InkWell)).first;
    final bounds = tester.getRect(card);
    expect(bounds.bottom, lessThanOrEqualTo(540));
    expect(bounds.top, greaterThan(tester.getRect(find.text('全部')).bottom));
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(tester.widget<InkWell>(ink).focusNode!.hasPrimaryFocus, isTrue);
    expect(tester.widget<InkWell>(ink).overlayColor?.resolve({WidgetState.focused}),
        Colors.transparent);
    expect(tester.getRect(card).top, closeTo(bounds.top, 1));
    await clean(tester);
  });

  testWidgets('TV speech offers a homophone without replacing the original', (
    tester,
  ) async {
    await tester.runAsync(() => store.toggleFavorite(const CinemaTitle(
      id: 'fjord', sourceId: 'tv-fixture', title: '峡湾', category: '剧情片',
    )));
    const channel = MethodChannel('naku/tv_voice');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'listen') return '下 完';
      if (call.method == 'similarTitle') {
        expect(call.arguments['choices'], contains('峡湾'));
        return '峡湾';
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await mount(tester, size: const Size(960, 540));
    await press(tester, LogicalKeyboardKey.browserSearch);
    expect(repository.searches, contains('下完'));
    expect(repository.searches, isNot(contains('峡湾')));
    final hint = find.byKey(const ValueKey('tv-sound-match'));
    await tester.tap(hint);
    await tester.pumpAndSettle();
    expect(repository.searches, contains('峡湾'));
    expect(hint, findsNothing);
    await clean(tester);
  });

  testWidgets('TV D-pad can leave an empty edit field horizontally', (
    tester,
  ) async {
    await mount(tester, size: const Size(960, 540));
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.enter);
    expectFocus(tester, 'tv-search-voice');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expectFocus(tester, 'tv-search-submit');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expectFocus(tester, 'tv-search-phone');
    await clean(tester);
  });

  testWidgets(
    'TV search shortcut runs once and cancellation keeps the typed query',
    (tester) async {
      const channel = MethodChannel('naku/tv_voice');
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'listen' && calls.length == 1 ? '千与千寻' : '';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await mount(tester, size: const Size(825, 464));
      await press(tester, LogicalKeyboardKey.browserSearch);
      expect(repository.searches, contains('千与千寻'));
      final before = repository.searches.length;
      await tester.tap(find.byKey(const ValueKey('tv-search-voice')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('tv-search-field')))
            .controller!
            .text,
        '千与千寻',
      );
      expect(repository.searches.length, before);
      expect(tester.takeException(), isNull);
      await clean(tester);
    },
  );

  testWidgets('TV search shows animation without opening an anime category', (
    tester,
  ) async {
    await mount(tester);
    expect(find.text('赛博朋克：边缘跑手'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tv-nav-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('tv-search-field')),
      '赛博朋克：边缘行者',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('赛博朋克：边缘跑手'), findsWidgets);
    await clean(tester);
  });
  testWidgets(
    'TV search carries the query into NAS scope without querying online sources',
    (tester) async {
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('tv-nav-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tv-search-field')),
        '电影测试',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(repository.searches, contains('电影测试'));
      await tester.tap(find.widgetWithText(TextButton, 'NAS').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<CinemaNASPage>(find.byType(CinemaNASPage)).initialKeyword,
        '电影测试',
      );
      final onlineCalls = repository.searches.length;
      await tester.enterText(
        find.byKey(const ValueKey('tv-search-field')),
        '我的NAS片名',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(repository.searches.length, onlineCalls);
      expect(
        tester.widget<CinemaNASPage>(find.byType(CinemaNASPage)).initialKeyword,
        '我的NAS片名',
      );
      await clean(tester);
    },
  );
  testWidgets(
    'TV search returns home in one click and does not restore the old query',
    (tester) async {
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('tv-nav-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tv-search-field')),
        '电影测试',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byTooltip('返回主页'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tv-exit-search')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey('tv-home-content')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cinema-destination-anime')),
        findsNothing,
      );
      final previous = repository.searches.length;
      await tester.tap(find.byKey(const ValueKey('tv-nav-search')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('tv-search-field')))
            .controller!
            .text,
        isEmpty,
      );
      expect(repository.searches.length, previous);
      await clean(tester);
    },
  );
  testWidgets(
    'TV original action waits for a match and opens it alongside an ordinary source',
    (tester) async {
      final index = Completer<Object?>();
      CinemaPlayerPage? player;
      await mount(
        tester,
        originalSearch: CinemaOriginalSearch(
          identity: (_) async => [],
          get: (_) => index.future,
        ),
        playerPageBuilder: (page) {
          player = page;
          return const SizedBox();
        },
      );
      await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('title-card:${_movie.key}')).first);
      await tester.pumpAndSettle();
      final chip = find.byKey(const ValueKey('tv-detail-original'));
      expect(tester.widget<ActionChip>(chip).onPressed, isNull);
      expect(find.text('正在匹配原画'), findsOneWidget);
      index.complete({
        'hits': [],
        'torrents': [
          {
            'name': '${_movie.title}.2026.2160p.WEB',
            'infohash': 'a' * 40,
            'size_bytes': 900000000,
            'seeders': 5,
          },
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('查找原画'), findsOneWidget);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(player?.initialOriginal?.edition.hash, 'a' * 40);
      expect(player?.qualityMode?.name, 'ultraHD');
      await clean(tester);
    },
  );

  for (final finished in [false, true]) {
    testWidgets(
      'TV card maps the same feature across providers and ignores credits: $finished',
      (tester) async {
        final previous = _movie.copyWith(
          id: 'previous-movie',
          sourceId: 'other-source',
          routes: const [
            CinemaRoute(
              name: '另一个源',
              episodes: [
                CinemaEpisode(
                  name: 'HD中字',
                  url: 'https://old.invalid/full.mp4',
                ),
              ],
            ),
          ],
        );
        await tester.runAsync(
          () => store.recordProgress(
            title: previous,
            routeIndex: 0,
            episodeIndex: 0,
            positionSeconds: finished ? 7196 : 139,
            durationSeconds: 7200,
          ),
        );
        CinemaPlayerPage? opened;
        await mount(
          tester,
          playerPageBuilder: (page) {
            opened = page;
            return const SizedBox();
          },
        );
        await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('title-card:${_movie.key}')).first,
        );
        await tester.pumpAndSettle();
        final primary = find.byKey(
          const ValueKey('cinema-detail-primary-play'),
        );
        expect(
          find.descendant(
            of: primary,
            matching: find.text(finished ? '开始观看' : '继续观看'),
          ),
          findsOneWidget,
        );
        await tester.ensureVisible(primary);
        await tester.tap(primary);
        await tester.pumpAndSettle();
        expect(opened?.source.id, _source.id);
        expect(opened?.initialPositionSeconds, finished ? isNull : 139);
        await clean(tester);
      },
    );
  }

  for (final original in [true, false, null]) {
    testWidgets(
      'TV continue honours the last rendered mode after a restart, original=$original',
      (tester) async {
        final watched = _movie.copyWith(
          originalReference: CinemaOriginalReference(
            premiere: '2026',
            hash: original == true ? '' : 'a' * 40,
          ),
        );
        final alternate = watched.copyWith(
          id: 'bili-BV1234567890',
          sourceId: cinemaDirectSource.id,
          routes: const [
            CinemaRoute(name: 'B站', episodes: [
              CinemaEpisode(
                name: '正片',
                url: 'https://www.bilibili.com/video/BV1234567890?cid=1',
              ),
            ]),
          ],
        );
        await tester.runAsync(() async {
          await store.recordProgress(
            title: alternate,
            routeIndex: 0,
            episodeIndex: 0,
            positionSeconds: 10,
            durationSeconds: 13380,
          );
          await store.recordProgress(
            title: watched,
            routeIndex: 0,
            episodeIndex: 0,
            positionSeconds: 510,
            durationSeconds: 6299,
            playedOriginal: original,
          );
          final reopened = CinemaStore(
            file: File('${directory.path}/library.json'),
            defaults: const [_source],
          );
          await reopened.load();
          store = reopened;
        });
        CinemaPlayerPage? opened;
        await mount(
          tester,
          playerPageBuilder: (page) {
            opened = page;
            return const SizedBox();
          },
        );
        expect(
          find.byKey(ValueKey('title-card:${alternate.key}')),
          findsNothing,
        );
        expect(store.historyFor(alternate)?.positionSeconds, 10);
        await tester.tap(
          find.byKey(ValueKey('title-card:${watched.key}')).first,
        );
        await tester.pumpAndSettle();
        expect(opened?.initialPositionSeconds, 510);
        expect(
          opened?.qualityMode,
          original == false
              ? CinemaPlaybackQuality.fullHD
              : CinemaPlaybackQuality.ultraHD,
        );
        await clean(tester);
      },
    );
  }

  testWidgets(
    'TV recovers an archived second-season episode without forcing 4K or losing progress',
    (tester) async {
      final fixtures = _ArchivedSourceRepository();
      repository = fixtures;
      const disabled = CinemaSource(
        id: 'disabled',
        name: '关闭的源',
        kind: CinemaSourceKind.maccms,
        url: 'https://disabled.invalid/api',
        enabled: false,
      );
      final retired = CinemaTitle.fromJson({
        ..._series.toJson(),
        'title': '${_series.title} 第2季',
        'id': 'old-series',
        'sourceId': 'retired-test-source',
        'doubanId': '100018',
        'originalReference': const CinemaOriginalReference(
          season: 2,
          episode: 2,
          hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ).toJson(),
      });
      await tester.runAsync(() async {
        await store.saveSource(disabled);
        await store.recordProgress(
          title: retired,
          routeIndex: 0,
          episodeIndex: 1,
          positionSeconds: 47,
          durationSeconds: 2400,
          variants: [fixtures.resumed.copyWith(sourceId: disabled.id)],
        );
      });
      CinemaPlayerPage? opened;
      await mount(
        tester,
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      await tester.tap(find.byKey(ValueKey('title-card:${retired.key}')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opened, isNull);
      expect(find.byKey(const ValueKey('tv-static-detail')), findsOneWidget);
      expect(find.text('已移除片源'), findsNothing);
      fixtures.late.complete(
        CinemaPage(
          items: [
            CinemaTitle.fromJson({
              ...fixtures.resumed.toJson(),
              'id': 'wrong-season',
              'title': '${_series.title} 第一季',
              'doubanId': '100017',
            }),
            fixtures.resumed,
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(fixtures.searchedSources, isNotEmpty);
      expect(fixtures.searchedSources, everyElement(_source.id));
      final preferred = find.byKey(
        const ValueKey('cinema-detail-primary-play'),
      );
      await tester.ensureVisible(preferred);
      await tester.tap(preferred);
      await tester.pumpAndSettle();
      expect(opened?.source.id, _source.id);
      expect(opened?.title.doubanId, '100018');
      expect(opened?.episodeIndex, 0);
      expect(opened?.initialPositionSeconds, 47);
      expect(opened?.initialOriginal, isNull);
      await clean(tester);
    },
  );

  for (final regularFound in [true, false]) {
    testWidgets(
      'TV archived favorite never auto-promotes Original, regular route found: $regularFound',
      (tester) async {
        final fixtures = _ArchivedSourceRepository();
        repository = fixtures;
        final retired = _movie.copyWith(
          sourceId: 'retired-movie-source',
          id: 'old-movie',
          doubanId: '100041',
        );
        await tester.runAsync(() async {
          await store.toggleFavorite(_movie);
          await store.toggleFavorite(retired);
        });
        CinemaPlayerPage? opened;
        await mount(
          tester,
          originalSearch: CinemaOriginalSearch(
            identity: (_) async => [
              CinemaDiscoveryTitle(
                id: '100041',
                title: _movie.title,
                year: _movie.year,
                identityVerified: true,
              ),
            ],
            get: (_) async => {
              'hits': [],
              'torrents': [
                {
                  'name': '${_movie.title}.2026.2160p.WEB',
                  'infohash': 'b' * 40,
                  'size_bytes': 900000000,
                  'seeders': 5,
                },
              ],
            },
          ),
          playerPageBuilder: (page) {
            opened = page;
            return const SizedBox();
          },
        );
        await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('title-card:${retired.key}')));
        await tester.pumpAndSettle();
        expect(find.text('正在查找常规线路…'), findsOneWidget);
        expect(find.text('查找原画'), findsOneWidget);
        expect(find.text('已移除片源'), findsNothing);
        expect(opened, isNull);
        fixtures.late.complete(CinemaPage(items: [if (regularFound) _movie]));
        await tester.pumpAndSettle();
        expect(find.text('查找原画'), findsOneWidget);
        if (!regularFound) {
          expect(find.text('重试常规线路'), findsOneWidget);
          expect(opened, isNull);
          await tester.tap(find.byKey(const ValueKey('tv-detail-original')));
          await tester.pumpAndSettle();
          expect(opened?.qualityMode, CinemaPlaybackQuality.ultraHD);
          expect(opened?.initialOriginal, isNotNull);
          await clean(tester);
          return;
        }
        expect(
          find.byKey(ValueKey('source-variant:${_movie.key}')),
          findsOneWidget,
        );
        final regular = find.byKey(
          const ValueKey('cinema-detail-primary-play'),
        );
        await tester.ensureVisible(regular);
        await tester.tap(regular);
        await tester.pumpAndSettle();
        expect(opened?.source.id, _source.id);
        expect(opened?.initialOriginal, isNull);
        await clean(tester);
      },
    );
  }

  for (final (tab, id, providerTitle) in [
    ('home', '100001', _movie),
    ('series', '100002', _series),
    ('variety', '100004', _variety),
  ]) {
    testWidgets('TV recent popular $tab rechecks its real playback source', (
      tester,
    ) async {
      final fixtures = _ArchivedSourceRepository();
      repository = fixtures;
      CinemaPlayerPage? opened;
      await mount(
        tester,
        originalSearch: CinemaOriginalSearch(
          identity: (_) async => tab == 'home'
              ? [
                  CinemaDiscoveryTitle(
                    id: id,
                    title: providerTitle.title,
                    year: providerTitle.year,
                    identityVerified: true,
                  ),
                ]
              : [],
          get: (_) async => {
            'hits': <Object>[],
            'torrents': [
              if (tab == 'home')
                {
                  'name': '${_movie.title}.2026.2160p.WEB',
                  'infohash': 'd' * 40,
                  'size_bytes': 900000000,
                  'seeders': 5,
                },
            ],
          },
        ),
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      if (tab != 'home') {
        await tester.tap(find.byKey(ValueKey('tv-nav-$tab')));
        await tester.pumpAndSettle();
      }
      final card = find.byKey(ValueKey('title-card:douban-discovery::$id'));
      await tester.ensureVisible(card);
      final posterFocus = tester.widget<InkWell>(card).focusNode!;
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.text('已移除片源'), findsNothing);
      expect(find.byKey(const ValueKey('tv-static-detail')), findsOneWidget);
      expect(find.text('正在查找常规线路…'), findsOneWidget);
      final primary = find.byKey(const ValueKey('cinema-detail-primary-play'));
      final beforeSources = tester.getTopLeft(primary);
      expect(tester.widget<FilledButton>(primary).onPressed, isNull);
      final waitingFocus = FocusManager.instance.primaryFocus!;
      expect(
        tester.getRect(primary).contains(waitingFocus.rect.center),
        isTrue,
      );
      if (tab == 'home') {
        final original = find.byKey(const ValueKey('tv-detail-original'));
        expect(original, findsOneWidget);
        expect(
          (tester.widget<ActionChip>(original).label as Text).data,
          '查找原画',
        );
      }
      fixtures.late.complete(CinemaPage(items: [providerTitle]));
      await tester.pumpAndSettle();

      expect(fixtures.searchedSources, isNotEmpty);
      expect(fixtures.searchedSources, everyElement(_source.id));
      expect(find.text(_source.name), findsOneWidget);
      expect(find.text('已移除片源'), findsNothing);
      expect(tester.getTopLeft(primary), beforeSources);
      expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
      expect(FocusManager.instance.primaryFocus, same(waitingFocus));
      if (tab == 'home') {
        final original = find.byKey(const ValueKey('tv-detail-original'));
        expect(original, findsOneWidget);
        expect(
          (tester.widget<ActionChip>(original).label as Text).data,
          '查找原画',
        );
      }
      if (tab == 'home') {
        final details = tester.element(
          find.byKey(const ValueKey('tv-static-detail')),
        );
        Navigator.of(details).pop();
        await tester.pumpAndSettle();
        expect(posterFocus.hasPrimaryFocus, isTrue);
        expect(
          tester.widget<Text>(find.byKey(const ValueKey('tv-spotlight-title'))).data,
          providerTitle.title,
        );
        await tester.tap(card);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(primary);
      await tester.tap(primary);
      await tester.pumpAndSettle();
      expect(opened?.source.id, _source.id);
      expect(opened?.title.id, providerTitle.id);
      expect(opened?.initialOriginal, isNull);
      await clean(tester);
    });
  }

  testWidgets(
    'TV spotlight follows D-pad history and clears stale progress on recommendations',
    (tester) async {
      const synopsis = '一封迟到的信改变了他们的选择。';
      final recent = CinemaTitle.fromJson({
        ..._series.toJson(),
        'description': synopsis,
      });
      await tester.runAsync(() async {
        for (final title in [_variety, recent]) {
          await store.recordProgress(
            title: title,
            routeIndex: 0,
            episodeIndex: 1,
            positionSeconds: title == recent ? 600 : 900,
            durationSeconds: 2400,
          );
        }
      });
      CinemaPlayerPage? opened;
      await mount(
        tester,
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      final title = find.byKey(const ValueKey('tv-spotlight-title'));
      final summary = find.byKey(const ValueKey('tv-spotlight-description'));
      final progress = find.byKey(const ValueKey('tv-spotlight-progress'));
      expectFocus(tester, 'tv-nav-home');
      expect(tester.widget<Text>(title).data, recent.title);
      expect(tester.widget<Text>(summary).data, contains(synopsis));
      expect(tester.widget<LinearProgressIndicator>(progress).value, .25);

      Future<void> focusPoster(LogicalKeyboardKey key, String id) async {
        await press(tester, key);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expectFocus(tester, 'title-card:$id');
        expect(opened, isNull);
        expect(find.byKey(const ValueKey('tv-static-detail')), findsNothing);
      }

      // A shortcut row, if reached first, may consume the first Down.
      await press(tester, LogicalKeyboardKey.arrowDown);
      final card = find.byKey(ValueKey('title-card:${recent.key}'));
      if (!tester.widget<InkWell>(card).focusNode!.hasPrimaryFocus) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expectFocus(tester, 'title-card:${recent.key}');
      await focusPoster(LogicalKeyboardKey.arrowRight, _variety.key);
      expect(tester.widget<Text>(title).data, _variety.title);
      if (summary.evaluate().isNotEmpty) {
        expect(tester.widget<Text>(summary).data, isNot(contains(synopsis)));
      }
      expect(tester.widget<LinearProgressIndicator>(progress).value, .375);
      await focusPoster(LogicalKeyboardKey.arrowLeft, recent.key);
      expect(tester.widget<Text>(title).data, recent.title);
      expect(tester.widget<Text>(summary).data, contains(synopsis));
      expect(tester.widget<LinearProgressIndicator>(progress).value, .25);
      const recommended = 'douban-discovery::100001';
      await focusPoster(LogicalKeyboardKey.arrowDown, recommended);
      expect(tester.widget<Text>(title).data, _movie.title);
      expect(progress, findsNothing);

      // Opening a different shelf must not restore the default history item.
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byKey(const ValueKey('tv-static-detail')), findsOneWidget);
      await back(tester);
      expectFocus(tester, 'title-card:$recommended');
      expect(tester.widget<Text>(title).data, _movie.title);
      expect(progress, findsNothing);
      expect(opened, isNull);
      expect(tester.takeException(), isNull);
      await clean(tester);
    },
  );

  testWidgets('TV spotlight fits long titles on a small screen with large text',
      (tester) async {
    final longTitle = CinemaTitle.fromJson({
      ..._movie.toJson(),
      'title': '穿越时光的旅客与远方那座无人知晓的城市' * 3,
      'description': '远方来信。' * 40,
    });
    await tester.runAsync(
      () => store.recordProgress(
        title: longTitle,
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: 120,
        durationSeconds: 7200,
      ),
    );
    const size = Size(960, 540);
    await mount(tester, size: size, scale: 1.25);
    final title = find.byKey(const ValueKey('tv-spotlight-title'));
    final card = find.byKey(ValueKey('title-card:${longTitle.key}'));
    expect(tester.getRect(title).bottom, lessThan(tester.getRect(card).top));
    expect(tester.getRect(card).bottom, lessThanOrEqualTo(size.height));
    expect(find.byKey(const ValueKey('tv-spotlight-progress')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await clean(tester);
  });

  testWidgets('TV starts with poster rails and keeps the quiet detail layout', (
    tester,
  ) async {
    await mount(tester);
    expect(find.byType(CinemaFeaturedWall), findsNothing);
    expect(find.byKey(const ValueKey('tv-remote-focus-ring')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('title-card:${_movie.key}')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tv-static-detail')), findsOneWidget);
    expect(find.byType(CinemaNeonDecode), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const ValueKey('cinema-detail-tab-0')), findsNothing);
    expect(
      find.byKey(const ValueKey('cinema-detail-primary-play')),
      findsOneWidget,
    );
    expect(find.byTooltip('关闭'), findsNothing);
    expect(tester.takeException(), isNull);
    await clean(tester);
  });
  for (final size in const [Size(960, 540), Size(1280, 720)]) {
    testWidgets(
      'TV poster rails and quiet catalogue at ${size.width} x ${size.height}',
      (tester) async {
        await mount(tester, size: size);
        expect(find.byType(CinemaFeaturedWall), findsNothing);
        expect(find.text('为你推荐'), findsOneWidget);
        final recommendation = tester.getRect(find.text('为你推荐'));
        expect(recommendation.top, greaterThan(size.height * .33));
        expectFocus(tester, 'tv-nav-home');
        final spotlight = find.byKey(const ValueKey('tv-spotlight-title'));
        expect(tester.widget<Text>(spotlight).data, _movie.title);
        expect(
          tester.getRect(spotlight).bottom,
          lessThanOrEqualTo(recommendation.top),
        );
        expect(find.byKey(const ValueKey('tv-spotlight-progress')), findsNothing);
        final firstPoster = find.byWidgetPredicate(
          (w) => w is InkWell && w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('title-card:'),
        ).first;
        final capture =
            Platform.environment['NAKU_TV_UI_OUTPUT'] ??
            const String.fromEnvironment('NAKU_TV_UI_OUTPUT');
        if (capture.isNotEmpty) {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('home-tv-capture')),
            );
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File(
              '$capture/tv-home-fixture-${size.width.toInt()}x${size.height.toInt()}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        expect(
          tester.getRect(firstPoster).bottom,
          lessThan(size.height),
          reason: 'Initial home rail includes title and ratings before scrolling',
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(ShaderMask), findsNothing);
        expect(find.text('浏览剧集'), findsNothing);
        expect(find.text('观看后会在这里接着上次的进度。'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('tv-nav-movies')));
        await tester.pumpAndSettle();
        expect(find.byType(CinemaFilterBar), findsNothing);
        expect(find.byType(CinemaResourceBadge), findsNothing);
        expect(find.byTooltip('片源状态'), findsNothing);
        expect(find.byTooltip('刷新'), findsNothing);
        final cards = find.byWidgetPredicate(
          (widget) =>
              widget is InkWell &&
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith('title-card:'),
        );
        expect(cards, findsWidgets);
        expect(tester.getRect(cards.first).width, greaterThan(260));
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('账号与连接'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('tv-software-update')),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
        await clean(tester);
      },
    );
  }
  for (final playNow in [false, true]) {
    testWidgets('TV does not pin early 650p while checking the master, playNow=$playNow', (tester) async {
      final probe = _RetryProbe(failFirst: false)..confirmHD = Completer<void>();
      addTearDown(() => probe.transport.dio.close(force: true));
      CinemaPlayerPage? opened;
      await mount(tester, size: const Size(960, 540), probe: probe,
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('title-card:${_movie.key}')).first);
      await tester.pumpAndSettle();
      final status = find.byKey(const ValueKey('cinema-detail-play-status'));
      expect(tester.widget<Text>(status).data, isNot(contains('650p')));
      expect(probe.reads, hasLength(2));
      if (playNow) {
        final primary = find.byKey(const ValueKey('cinema-detail-primary-play'));
        await tester.ensureVisible(primary);
        await tester.tap(primary);
        await tester.pumpAndSettle();
        expect(opened?.manualRouteSelection, isFalse);
        expect(opened?.measuredQuality, isNull);
        expect(opened?.probeHandoff, isNotNull);
      }
      probe.confirmHD!.complete();
      await tester.pumpAndSettle();
      opened?.probeHandoff?.cancel();
      if (!playNow) {
        expect(tester.widget<Text>(status).data, contains('1080p'));
      }
      await clean(tester);
    });
  }

  testWidgets('TV retries failed HD reads in place without leaving the title', (tester) async {
    final probe = _RetryProbe();
    await tester.runAsync(() => store.toggleFavorite(_series));
    await mount(tester, size: const Size(960, 540), probe: probe);
    await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('title-card:${_series.key}')).first);
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('tv-recheck-sources'));
    final detail = find.byKey(const ValueKey('tv-static-detail'));
    final original = tester.element(detail);
    expect(probe.reads, isNotEmpty);
    final first = probe.reads.first;
    final count = probe.reads.length;
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(probe.retries, 1);
    expect(probe.reads.skip(count), contains(first));
    expect(tester.element(detail), same(original));
    expect(find.textContaining('1080p'), findsWidgets);
    expect(tester.takeException(), isNull);
    await clean(tester);
  });
  testWidgets('TV episode actions stay in a focused on-demand list', (
    tester,
  ) async {
    await tester.runAsync(() => store.toggleFavorite(_series));
    await mount(tester, size: const Size(960, 540));
    await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('title-card:${_series.key}')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tv-static-detail')), findsOneWidget);
    expect(find.text('第 1 集'), findsNothing);
    expect(find.text('第 2 集'), findsNothing);
    expect(find.text('自动优选可播放版本'), findsNothing);
    final episodes = find.byKey(const ValueKey('tv-detail-episodes'));
    await tester.ensureVisible(episodes);
    await tester.tap(episodes);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('第 1 集'), findsOneWidget);
    expect(find.text('第 2 集'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
    await clean(tester);
  });
  testWidgets(
    'TV movie detail actively restores three ratings without review controls',
    (tester) async {
      ratings.pending = Completer<CinemaRatings>();
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cinema-card-ratings')), findsWidgets);
      for (final provider in ['豆瓣', 'IMDb', '烂番茄']) {
        expect(find.byKey(ValueKey('card-rating-$provider')), findsWidgets);
      }
      final before = ratings.requests.length;
      await tester.tap(find.byKey(ValueKey('title-card:${_movie.key}')).first);
      await tester.pumpAndSettle();
      expect(ratings.requests.length, greaterThan(before));
      expect(
        find.byKey(const ValueKey('tv-three-provider-ratings')),
        findsOneWidget,
      );
      ratings.pending!.complete(_threeScores);
      await tester.pumpAndSettle();
      for (final (provider, value) in [
        ('豆瓣', '9.4'),
        ('IMDb', '8.7'),
        ('烂番茄', '73'),
      ]) {
        expect(
          tester
              .widget<Text>(find.byKey(ValueKey('tv-rating-value-$provider')))
              .data,
          value,
        );
      }
      expect(find.byKey(const ValueKey('cinema-detail-tab-0')), findsNothing);
      expect(find.byKey(const ValueKey('cinema-detail-tab-3')), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
      await clean(tester);
    },
  );

  testWidgets(
    'NAS continue-watching restores local poster and three-score identity before opening details',
    (tester) async {
      final ns = 'b' * 64;
      final nas = createCinemaNASTitle(
        namespace: ns,
        row: {
          'ug_video_info_id': 42,
          'media_lib_set_id': 2,
          'name': 'NAS 旧历史',
          'type': 1,
        },
        files: [(label: '原片', path: '/volume1/movie.mkv')],
      );
      await tester.runAsync(
        () => store.recordProgress(
          title: nas,
          routeIndex: 0,
          episodeIndex: 0,
          positionSeconds: 123,
          durationSeconds: 7200,
        ),
      );
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CinemaNASClient.channel, (call) async {
            calls.add(call.method);
            if (call.method == 'details') {
              return {
                'video_info': {
                  'ug_video_info_id': 42,
                  'poster_path': '/poster/42.jpg',
                  'year': 2026,
                  'douban_id': '100003',
                  'imdb_id': 'tt12345678',
                },
              };
            }
            if (call.method == 'asset') {
              expect(call.arguments['poster'], true);
              return 'https://nas-fixture.invalid/poster.jpg?token=fixture';
            }
            return <String, dynamic>{};
          });
      ratings.hydrate = true;
      ratings.pending = Completer<CinemaRatings>()..complete(_threeScores);
      await mount(tester);
      for (var i = 0; i < 25 && !calls.contains('asset'); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey('tv-nas-card:${nas.key}'));
      expect(card, findsOneWidget);
      final artwork = find.descendant(
        of: card,
        matching: find.byType(CachedNetworkImage),
      );
      expect(artwork, findsOneWidget);
      expect(
        tester.widget<CachedNetworkImage>(artwork).cacheKey,
        cinemaTVNASPosterKey(nas),
      );
      final scores = tester.widget<CinemaCardRatings>(
        find.descendant(of: card, matching: find.byType(CinemaCardRatings)),
      );
      expect(scores.title.doubanId, '100003');
      expect(scores.title.imdbId, 'tt12345678');
      expect(scores.title.routes, same(nas.routes));
      expect(
        find.descendant(of: card, matching: find.textContaining('9.4')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('8.7')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('73%')),
        findsOneWidget,
      );
      expect(calls.where((m) => m == 'details'), hasLength(1));
      expect(calls, isNot(contains('startPlayback')));
      await clean(tester);
    },
  );

  for (final label in [
    'The.Avengers.2012.2160p.HEVC.mkv',
    '4K',
    '蓝光原盘',
    'UHD',
    '1080p',
  ]) {
    testWidgets(
      'TV NAS plays the actual file regardless of its quality label $label',
      (tester) async {
        final title = createCinemaNASTitle(
          namespace: 'b' * 64,
          row: {
            'ug_video_info_id': 42,
            'media_lib_set_id': 2,
            'name': 'NAS 测试影片',
            'year': 2012,
            'type': 1,
          },
          files: [(label: label, path: '/volume1/$label')],
        );
        await tester.runAsync(() => store.toggleFavorite(title));
        CinemaPlayerPage? opened;
        await mount(
          tester,
          size: const Size(960, 540),
          playerPageBuilder: (page) {
            opened = page;
            return const Scaffold(body: Text('NAS 播放测试'));
          },
        );
        await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('NAS 测试影片').first);
        await tester.pumpAndSettle();
        final primary = find.byKey(
          const ValueKey('cinema-detail-primary-play'),
        );
        expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
        expect(find.byKey(const ValueKey('tv-detail-original')), findsNothing);
        await tester.tap(primary);
        await tester.pumpAndSettle();
        expect(opened?.source.id, cinemaNASSource.id);
        expect(opened?.initialOriginal, isNull);
        expect(
          opened?.title.routes.single.episodes.single.url,
          title.routes.single.episodes.single.url,
        );
        await clean(tester);
      },
    );
  }
  testWidgets(
    'fresh NAS TV details enrich exact identity before loading all three scores',
    (tester) async {
      final nas = createCinemaNASTitle(
        namespace: List.filled(64, 'b').join(),
        row: {
          'ug_video_info_id': 42,
          'media_lib_set_id': 2,
          'name': 'NAS 测试影片',
          'year': 2026,
          'type': 1,
        },
        files: [(label: '原画', path: '/volume1/movie.mkv')],
      );
      await tester.runAsync(() => store.toggleFavorite(nas));
      final identities = _IdentityDiscovery();
      ratings.hydrate = true;
      ratings.pending = Completer<CinemaRatings>();
      await mount(
        tester,
        enableSearchDiscovery: true,
        searchDiscovery: identities,
      );
      await tester.tap(find.byKey(const ValueKey('tv-nav-mine')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NAS 测试影片').first);
      await tester.pumpAndSettle();
      expect(identities.queries, contains('NAS 测试影片'));
      final enriched = ratings.effective
          .where((title) => title.key == nas.key)
          .toList();
      expect(enriched, isNotEmpty);
      expect(enriched.every((title) => title.doubanId == '100003'), isTrue);
      expect(
        enriched.every(
          (title) =>
              title.routes.single.episodes.single.url ==
              nas.routes.single.episodes.single.url,
        ),
        isTrue,
      );
      ratings.pending!.complete(_threeScores);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('tv-rating-value-豆瓣')))
            .data,
        '9.4',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('tv-rating-value-IMDb')))
            .data,
        '8.7',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('tv-rating-value-烂番茄')))
            .data,
        '73',
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
      await clean(tester);
    },
  );
}
