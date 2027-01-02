import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// flutter_cache_manager owns this plugin; register its native bridge in tests.
// ignore: depend_on_referenced_packages
import 'package:sqflite/sqflite.dart'
    show databaseFactory, databaseFactorySqflitePlugin;
import 'package:kazumi/features/cinema/cinema_home_page.dart';
import 'package:kazumi/features/cinema/cinema_classic_sources.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_player_page.dart';
import 'package:kazumi/features/cinema/cinema_source_glow.dart';
import 'package:kazumi/features/cinema/cinema_appearance.dart';
import 'package:kazumi/features/cinema/cinema_detail_artwork.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_neon_decode.dart';
import 'package:kazumi/features/cinema/cinema_poster_atmosphere.dart';
import 'package:kazumi/features/cinema/cinema_ratings.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_theme.dart';
import 'package:kazumi/features/cinema/douban/douban_models.dart';
import 'package:kazumi/features/cinema/douban/douban_repository.dart';
import 'package:kazumi/services/network/proxy_aware_image_cache_manager.dart';
import 'empty_public_library.dart';

const _sources = [
  CinemaSource(
    id: 'ready-a',
    name: '片源甲',
    kind: CinemaSourceKind.maccms,
    url: 'https://a.invalid/api',
  ),
  CinemaSource(
    id: 'ready-b',
    name: '片源乙',
    kind: CinemaSourceKind.maccms,
    url: 'https://b.invalid/api',
  ),
];

class _Poster extends ImageStreamCompleter {
  final listeners = <ImageStreamListener>{};
  @override
  void addListener(ImageStreamListener listener) {
    listeners.add(listener);
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    listeners.remove(listener);
    super.removeListener(listener);
  }

  void complete(ui.Image frame) => setImage(ImageInfo(image: frame.clone()));
  void fail() =>
      reportError(exception: StateError('poster fixture failed'), silent: true);
}

class _PublicFixture extends CinemaClassicSources {
  @override
  Future<List<CinemaPublicVideo>> titleVideos(CinemaTitle work) async => [
    for (var i=1; i<=10; i++) CinemaPublicVideo(
      bv:'BV00000000${i.toString().padLeft(2,'0')}', title:'搜索视频 $i', rank:i),
  ];

  @override
  Future<CinemaTitle> selectedVideo(CinemaPublicVideo hit) async => CinemaTitle(
    title:hit.title, id:'bili-upload-${hit.bv}', sourceId: cinemaDirectSource.id,
    routes:[CinemaRoute(name:'B站',episodes:[
      for (var i=1;i<=5;i++) CinemaEpisode(name:'P$i · 片段',url:'https://www.bilibili.com/video/${hit.bv}?cid=$i'),
    ])],
  );

  @override
  Future<CinemaPlaybackCandidate> preparePart(CinemaTitle title, int part) async =>
      CinemaPlaybackCandidate(title:title, source:cinemaDirectSource.copyWith(name:'B站'),
        routeIndex:0,episodeIndex:part);

  @override
  Future<List<CinemaPlaybackCandidate>> search(CinemaTitle work) async {
    final title = work.copyWith(
      id: 'bili-fixture',
      sourceId: cinemaDirectSource.id,
      routes: [
        for (final name in ['B站','B站 · 原版 MP4'])
          CinemaRoute(name: name, episodes: [
            for (var n = 1; n <= 4; n++)
              CinemaEpisode(name: '第$n集',
                  url: 'https://www.bilibili.com/video/BV1234567890?cid=$n'),
          ]),
      ],
    );
    return [
      for (final (i, r) in title.routes.indexed)
        CinemaPlaybackCandidate(title: title,
          source: cinemaDirectSource.copyWith(name: r.name),
          routeIndex: i, episodeIndex: 0),
    ];
  }
}

class _Repository extends CinemaRepository {
  bool posters = true;
  bool alternateRoad = false,
      episodic = false,
      editions = false,
      emptyRoutes = false;
  CinemaTitle title(CinemaSource source) => CinemaTitle(
    id: 'film',
    sourceId: source.id,
    title: '就绪影片',
    category: episodic ? '国产剧' : '电影',
    year: '2026',
    doubanId: emptyRoutes ? '1234567' : '',
  );
  @override
  Future<List<CinemaCategory>> categories(CinemaSource source) async => const [
    CinemaCategory(id: '1', name: '电影'),
  ];
  @override
  Future<CinemaPage> browse(
    CinemaSource source, {
    String? categoryId,
    int page = 1,
  }) async => const CinemaPage(items: []);
  @override
  Future<CinemaPage> browseFiltered(
    CinemaSource source, {
    String? categoryId,
    String year = '',
    int page = 1,
  }) => browse(source);
  @override
  Future<CinemaPage> search(
    CinemaSource source,
    String keyword, {
    int page = 1,
  }) async => CinemaPage(items: [title(source)]);
  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async =>
      CinemaTitle(
        id: title.id,
        sourceId: source.id,
        title: title.title,
        category: title.category,
        year: title.year,
        doubanId: title.doubanId,
        poster: posters ? 'https://posters.invalid/${source.id}.png' : '',
        routes: emptyRoutes
            ? []
            : [
                if (alternateRoad)
                  CinemaRoute(
                    name: '备用线路',
                    episodes: [
                      CinemaEpisode(
                        name: '正片',
                        url: 'https://${source.id}.invalid/alternate.mp4',
                      ),
                    ],
                  ),
                CinemaRoute(
                  name: '正片线路',
                  episodes: [
                    if (episodic)
                      for (
                        var n = 1;
                        n <= (source.id == 'ready-a' ? 3 : 1);
                        n++
                      )
                        CinemaEpisode(
                          name: '第${source.id == 'ready-a' ? n : '0$n'}集',
                          url: 'https://${source.id}.invalid/$n.mp4',
                        )
                    else if (editions)
                      for (final edition in ['TC', 'HD', '4K'])
                        CinemaEpisode(
                          name: edition,
                          url: 'https://${source.id}.invalid/$edition.mp4',
                        )
                    else
                      CinemaEpisode(
                        name: '正片',
                        url: 'https://${source.id}.invalid/video.mp4',
                      ),
                  ],
                ),
              ],
      );
}

class _OriginalEngine extends CinemaOriginalEngine {
  @override
  bool get available => true;
  @override
  Future<OriginalStream> open(
    OriginalMatches matches,
    OriginalEdition edition, {
    required CancelToken cancel,
    Duration budget = const Duration(seconds: 15),
    void Function()? onMetadataRequested,
  }) => throw StateError('Opening the detail page must not start any torrent');
}

class _DetailProbe extends CinemaMediaProbe {
  int height = 1080;
  final bool fasterSecond, fasterFirst, verified, failed;
  final measuredUrls = <String>[];
  Completer<void>? gate;
  Completer<void>? firstSourceGate;
  _DetailProbe({
    this.fasterSecond = false,
    this.fasterFirst = false,
    this.verified = true,
    this.failed = false,
  }) : super(transport: CinemaMediaTransport(dio: Dio()));
  @override
  Future<CinemaMediaProbeResult> measure(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
  }) async {
    measuredUrls.add(url);
    if (gate != null) await gate!.future;
    if (url.contains('ready-a') && firstSourceGate != null) {
      await firstSourceGate!.future;
    }
    return CinemaMediaProbeResult(
      ok: !failed,
      elapsedMs: 180,
      firstByteMs: 80,
      mbps:
          (fasterSecond && url.contains('ready-b') ||
              fasterFirst && url.contains('ready-a'))
          ? 56
          : 28,
      width: 1920,
      height: height,
      qualityEvidence: verified
          ? CinemaQualityEvidence.videoHeader
          : CinemaQualityEvidence.manifest,
    );
  }
}

class _Ratings extends CinemaRatingsRepository {
  final changeNotifier = ChangeNotifier();
  @override
  ChangeNotifier get changes => changeNotifier;
  final cached = <String, CinemaRatings>{};
  @override
  CinemaRatings? peek(CinemaTitle title) => cached[title.sourceId];
  final full = <String, Completer<CinemaRatings>>{};
  final metadata = <String, Completer<DoubanSubjectDetails>>{};
  final fetches = <String, int>{};
  CinemaRatings empty(CinemaTitle title) =>
      const CinemaRatings(identity: RatingIdentity(), ratings: [], message: '');
  @override
  Future<CinemaRatings> loadForCard(
    CinemaTitle title, {
    bool Function()? isCurrent,
    Future<CinemaTitle> Function(CinemaTitle)? resolveTitle,
  }) async => empty(title);
  @override
  Future<CinemaRatings> loadQuickRatings(CinemaTitle title) async =>
      empty(title);
  @override
  Future<CinemaRatings> load(CinemaTitle title, {bool force = false}) =>
      full.putIfAbsent(title.sourceId, () {
        fetches.update(title.sourceId, (value) => value + 1, ifAbsent: () => 1);
        return Completer<CinemaRatings>();
      }).future;
  @override
  Future<DoubanSubjectDetails> loadDoubanDetails(
    CinemaTitle title, {
    RatingIdentity? identity,
    bool force = false,
  }) => metadata
      .putIfAbsent(title.sourceId, Completer<DoubanSubjectDetails>.new)
      .future;
  void complete(String source) {
    full[source]!.complete(
      const CinemaRatings(
        identity: RatingIdentity(),
        ratings: [],
        message: '暂无可用评分',
      ),
    );
    metadata[source]!.complete(
      const DoubanSubjectDetails(doubanId: '', note: '暂无官网资料'),
    );
  }
}

class _Artwork extends CinemaDetailArtworkRepository {
  Completer<CinemaDetailArtwork>? upgrade;
  bool landscapeUnavailable = false, landscapeFails = false;
  String? landscapeUrl;
  @override
  Future<CinemaDetailArtwork> resolveLandscape(
    CinemaTitle title, {
    RatingIdentity identity = const RatingIdentity(),
    CancelToken? cancelToken,
    bool Function()? isCurrent,
    bool force = false,
  }) async {
    if (landscapeFails) throw StateError('Landscape provider unavailable');
    if (landscapeUnavailable) return const CinemaDetailArtwork(url: '');
    if (identity.imdbId.isNotEmpty && upgrade != null) return upgrade!.future;
    return CinemaDetailArtwork(
      url: landscapeUrl ?? title.poster,
      width: 1600,
      height: 900,
      highResolution: title.poster.isNotEmpty,
    );
  }
}

class _Catalogue extends DoubanRepository {
  @override
  Future<DoubanResultPage> browse({
    required DoubanKind kind,
    String? sort,
    List<String> tags = const [],
    DoubanFilters filters = const DoubanFilters(),
    int start = 0,
    int count = 20,
    CancelToken? cancelToken,
  }) async =>
      const DoubanResultPage(items: [], start: 0, nextStart: 0, hasMore: false);
}

class _Appearance extends CinemaAppearance {
  _Appearance(this.reduced) : super(observeNativeAccessibility: false);
  final bool reduced;
  @override
  bool get reduceTransparency => reduced;
  @override
  double get effectiveBackgroundOpacity => reduced ? 1 : .47;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> flush() async {}
}

class _DirectoryOnly extends CinemaCloudIndex {
  _DirectoryOnly()
      : super.quark(const CinemaCloudConfig(quark: true, bundled: true));

  final listed = CloudShare('夸克', '就绪影片', Uri.https('pan.quark.cn', '/s/sample'), '')
    ..lower = QuarkFile('video.mp4', 3000000000, 1920, 1080);
  int requests = 0;
  final finish = Completer<void>();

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
    if (!supplemental) {
      share?.call(listed);
      return;
    }
    if (!explicit || !directories.contains(listed)) return;
    requests++;
    final id = Uri.parse('naku-cloud:manual');
    found(OriginalEdition.fromOnline(
      '匹配版本.mp4',
      OriginalOnline(
        OriginalTransport.cloud,
        id,
        source: '夸克',
        cloud: CloudMedia(
          id, CinemaQuarkDrive.service, 3000000000,
          (_) async => throw StateError('only the player may reopen this file'),
          verifiedSize: '1920×1080', segmented: true, supplemental: true,
        ),
      ),
      size: 3000000000,
    ));
    await finish.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory cacheDirectory;
  late Directory directory;
  late CinemaStore store;
  late _Repository repository;
  late _Ratings ratings;
  late _Artwork artwork;
  late Map<String, _Poster> posters;
  late ui.Image frame;

  setUpAll(() async {
    cacheDirectory = await Directory.systemTemp.createTemp('detail-cache-');
    databaseFactory = databaseFactorySqflitePlugin;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => cacheDirectory.path,
    );
    // The image bytes are supplied by controlled streams. Only the cache's
    // startup/cleanup metadata bridge is needed while raster work is awaited.
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.tekartik.sqflite'),
      (call) async => switch (call.method) {
        'getDatabasesPath' => cacheDirectory.path,
        'openDatabase' => {'id': 1},
        'query' =>
          (call.arguments['sql'] as String).contains('user_version')
              ? [
                  {'user_version': 3},
                ]
              : <Map<String, Object>>[],
        'update' => 0,
        'execute' || 'closeDatabase' || 'options' => null,
        _ => throw UnimplementedError('Unexpected cache call: ${call.method}'),
      },
    );
    await ProxyAwareImageCacheManager.cinemaInstance.getFileFromCache(
      'detail-test-bootstrap',
    );
  });

  tearDownAll(() async {
    await ProxyAwareImageCacheManager.cinemaInstance.dispose();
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
    await cacheDirectory.delete(recursive: true);
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('naku-detail-ready-');
    store = CinemaStore(
      file: File('${directory.path}/library.json'),
      defaults: _sources,
    );
    await store.load();
    repository = _Repository();
    ratings = _Ratings();
    artwork = _Artwork();
    posters = {};
  });

  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    frame.dispose();
    await store.flush();
    store.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> frames(WidgetTester tester, [int count = 4]) async {
    for (var index = 0; index < count; index++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> mount(
    WidgetTester tester, {
    ValueNotifier<Color>? windowColor,
    Size size = const Size(1440, 1100),
    CinemaAppearance? appearance,
    bool animateAtmosphere = false,
    Widget Function(CinemaPlayerPage)? playerPageBuilder,
    CinemaMediaProbe? detailProbe,
    CinemaClassicSources Function()? classics,
    CinemaOriginalSearch? originalSearch,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    frame = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 1600, 900),
        Paint()..color = Colors.blueGrey,
      );
      final picture = recorder.endRecording();
      final result = await picture.toImage(1600, 900);
      picture.dispose();
      return result;
    }))!;
    for (final source in _sources) {
      final provider = ResizeImage(
        CachedNetworkImageProvider(
          'https://posters.invalid/${source.id}.png',
          cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
        ),
        width: 3200,
        height: 2400,
        policy: ResizeImagePolicy.fit,
      );
      final key = await provider.obtainKey(ImageConfiguration.empty);
      final completer = posters[source.id] = _Poster();
      PaintingBinding.instance.imageCache.putIfAbsent(key, () => completer);
      final ambientKey = await ResizeImage.resizeIfNeeded(
        384,
        null,
        provider,
      ).obtainKey(ImageConfiguration.empty);
      PaintingBinding.instance.imageCache.putIfAbsent(
        ambientKey,
        () => completer,
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        // Business/readiness and frost contrast are checked in a still frame;
        // the atmosphere's continuous motion has separate pixel/ticker tests.
        builder: (context, child) {
          Widget content = child!;
          if (appearance != null) {
            content = CinemaAppearanceScope(
              appearance: appearance,
              child: content,
            );
          }
          if (windowColor != null) {
            content = RepaintBoundary(
              key: const ValueKey('detail-window-raster'),
              child: ValueListenableBuilder<Color>(
                valueListenable: windowColor,
                child: content,
                builder: (context, color, child) =>
                    ColoredBox(color: color, child: child),
              ),
            );
          }
          return MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: !animateAtmosphere),
            child: content,
          );
        },
        home: CinemaHomePage(
          playerPageBuilder: playerPageBuilder,
          detailMediaProbe: detailProbe,
          classicSources: classics ?? EmptyPublicLibrary.new,
          originalEngine: originalSearch == null ? null : _OriginalEngine(),
          originalSearch: originalSearch,
          store: store,
          repository: repository,
          ratingsRepository: ratings,
          artworkRepository: artwork,
          catalogDiscovery: _Catalogue(),
          enableSearchDiscovery: false,
          enableWatchTogether: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '就绪影片');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('title-card:ready-a::film'));
    await Scrollable.ensureVisible(tester.element(card), alignment: .35);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await frames(tester);
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  bool loading(WidgetTester tester) => tester
      .widget<CinemaNeonDecode>(
        find.byKey(const ValueKey('cinema-detail-page-reveal')),
      )
      .loading;

  final regularChip = find.byKey(const ValueKey('detail-quality-regular'));
  final originalChip = find.byKey(const ValueKey('source-original'));
  final primary = find.byKey(const ValueKey('cinema-detail-primary-play'));
  final qualities = find.byKey(const ValueKey('cinema-detail-qualities'));
  bool highlighted(WidgetTester tester, Finder finder) =>
      tester.widget<CinemaSourceGlow>(finder).active;
  final originalResponse = {
    'hits': [],
    'torrents': [
      {
        'name': '就绪影片.2026.2160p.WEB',
        'infohash': 'a' * 40,
        'size_bytes': 100000,
        'seeders': 1,
      },
    ],
  };

  testWidgets(
    'Mac Quark primary opens the player without waiting for a torrent result',
    (tester) async {
      final probe = _DetailProbe(fasterSecond: true);
      addTearDown(() => probe.transport.dio.close(force: true));
      CinemaPlayerPage? opened;
      var torrentRequests = 0;
      await mount(
        tester,
        detailProbe: probe,
        originalSearch: CinemaOriginalSearch(
          identity: (_) async => [],
          get: (_) async { torrentRequests++; return null; },
          cloudIndex: CinemaCloudIndex.quark(const CinemaCloudConfig(quark: true)),
          quarkPlaybackOnly: true,
        ),
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await frames(tester);
      final chip = find.descendant(of: originalChip, matching: find.text('4K 原画'));
      expect(chip, findsOneWidget);
      expect(find.byKey(const ValueKey('detail-cloud-files')), findsOneWidget);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(torrentRequests, 0);
      expect(opened?.qualityMode, CinemaPlaybackQuality.ultraHD);
      expect(opened?.manualRouteSelection, isFalse);
      expect(opened?.initialOriginalLookup, isNotNull);
      expect(opened?.initialOriginal, isNull);
    },
    skip: !Platform.isMacOS,
  );

  testWidgets(
    'Mac directory-only detail opens a verified lower edition while search continues',
    (tester) async {
      final drive = _DirectoryOnly();
      final probe = _DetailProbe(fasterSecond: true);
      addTearDown(() => probe.transport.dio.close(force: true));
      CinemaPlayerPage? opened;
      await mount(
        tester,
        detailProbe: probe,
        originalSearch: CinemaOriginalSearch(
          identity: (_) async => [],
          cloudIndex: drive,
          quarkPlaybackOnly: true,
        ),
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await frames(tester);
      final chip = find.descendant(of: originalChip, matching: find.text('原画列表'));
      expect(chip, findsOneWidget);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(opened, isNull);
      expect(drive.requests, 0);
      await tester.tap(find.text('查看其他清晰度'));
      await tester.pump();
      expect(drive.requests, 1);
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      await tester.tap(find.text('匹配版本.mp4'));
      await tester.pumpAndSettle();
      expect(opened?.initialOriginal?.edition.name, '匹配版本.mp4');
      expect(opened?.manualRouteSelection, isTrue);
      expect(opened?.qualityMode, CinemaPlaybackQuality.fullHD);
      expect(opened?.initialOriginalLookup?.playbackMatches, isNull);
      drive.finish.complete();
      await tester.pumpAndSettle();
    },
    skip: !Platform.isMacOS,
  );

  testWidgets('Mac detail does not recommend 650p while 1080p is still reading',
      (tester) async {
    final probe = _DetailProbe()
      ..height = 650
      ..firstSourceGate = Completer<void>();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(tester, detailProbe: probe,
        originalSearch: CinemaOriginalSearch(
          identity: (_) async => [],
          get: (_) async => {'hits': [], 'torrents': []},
        ));
    ratings.complete('ready-a');
    posters['ready-a']!.complete(frame);
    await frames(tester);
    expect(highlighted(tester, regularChip), isFalse);
    expect(find.descendant(of: regularChip, matching: find.text('检测中')), findsOneWidget);
    expect(find.textContaining('650p'), findsNothing);
    probe.height = 1080;
    probe.firstSourceGate!.complete();
    await tester.pumpAndSettle();
    expect(find.descendant(of: regularChip, matching: find.text('1080p')), findsOneWidget);
    expect(highlighted(tester, regularChip), isTrue);
  }, skip: !Platform.isMacOS);

  testWidgets('Mac detail passes the ongoing race instead of pinning early 650p on play',
      (tester) async {
    final probe = _DetailProbe()
      ..height = 650
      ..firstSourceGate = Completer<void>();
    addTearDown(() => probe.transport.dio.close(force: true));
    CinemaPlayerPage? opened;
    await mount(
      tester,
      detailProbe: probe,
      originalSearch: CinemaOriginalSearch(
        identity: (_) async => [],
        get: (_) async => {'hits': [], 'torrents': []},
      ),
      playerPageBuilder: (page) {
        opened = page;
        return const SizedBox();
      },
    );
    ratings.complete('ready-a');
    posters['ready-a']!.complete(frame);
    await frames(tester);
    await tester.ensureVisible(primary);
    await tester.tap(primary);
    await tester.pumpAndSettle();
    expect(opened?.autoSelectBestRoute, isTrue);
    expect(opened?.manualRouteSelection, isFalse);
    expect(opened?.measuredQuality, isNull);
    expect(opened?.probeHandoff, isNotNull);
    probe.height = 1080;
    probe.firstSourceGate!.complete();
    await tester.pumpAndSettle();
    opened?.probeHandoff?.cancel();
  }, skip: !Platform.isMacOS);

  for (final mode in ['开始观看', '常规画质', '原画']) {
    testWidgets(
      'detail uses the first sustainable full HD and opens the displayed choice ($mode)',
      (tester) async {
        final index = Completer<Object?>();
        final probe = _DetailProbe(fasterSecond: true)
          ..firstSourceGate = Completer<void>();
        addTearDown(() => probe.transport.dio.close(force: true));
        CinemaPlayerPage? opened;
        await mount(
          tester,
          detailProbe: probe,
          originalSearch: CinemaOriginalSearch(
            identity: (_) async => [],
            get: (_) => index.future,
          ),
          playerPageBuilder: (page) {
            opened = page;
            return const SizedBox();
          },
        );
        ratings.complete('ready-a');
        posters['ready-a']!.complete(frame);
        await frames(tester);
        expect(
          probe.measuredUrls.map((url) => Uri.parse(url).host).toSet(),
          containsAll(['ready-a.invalid', 'ready-b.invalid']),
        );
        expect(
          find.descendant(of: regularChip, matching: find.text('1080p')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: originalChip, matching: find.text('4K')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.descendant(
                  of: originalChip,
                  matching: find.byType(TextButton),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(highlighted(tester, regularChip), isTrue);
        final before = tester.getRect(regularChip);
        index.complete(originalResponse);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: originalChip, matching: find.text('4K')),
          findsOneWidget,
        );
        expect(highlighted(tester, regularChip), isTrue);
        expect(highlighted(tester, originalChip), isFalse);
        expect(tester.getRect(regularChip), before);
        for (final text in ['版本', 'Mbps', '线路', '片源甲', '片源乙', '匹配中']) {
          expect(
            find.descendant(of: qualities, matching: find.textContaining(text)),
            findsNothing,
          );
        }
        expect(opened, isNull);
        final button = switch (mode) {
          '原画' => originalChip,
          '常规画质' => regularChip,
          _ => primary,
        };
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(opened!.autoSelectBestRoute, isTrue);
        expect(
          opened!.qualityMode,
          mode == '原画'
              ? CinemaPlaybackQuality.ultraHD
              : CinemaPlaybackQuality.fullHD,
        );
        expect(opened!.manualRouteSelection, isFalse);
        expect(opened!.source.id, 'ready-b');
        probe.firstSourceGate!.complete();
        expect(
          opened!.initialOriginal?.edition.hash,
          mode == '原画' ? 'a' * 40 : null,
        );
        expect(
          opened!.measuredQuality?.confirmedQualityTier,
          mode == '原画' ? null : 1080,
        );
        expect(tester.takeException(), isNull);
      },
      skip: !Platform.isMacOS,
    );
  }

  for (final failed in [false, true]) {
    testWidgets('Mac supplemental playback after modern provider probes fail=$failed', (tester) async {
      final probe = _DetailProbe(failed: failed);
      addTearDown(() => probe.transport.dio.close(force: true));
      var calls = 0;
      await mount(tester, detailProbe: probe, classics: () {
        calls++;
        return _PublicFixture();
      });
      posters['ready-a']!.complete(frame);
      ratings.complete('ready-a');
      await tester.pumpAndSettle();
      expect(probe.measuredUrls, isNotEmpty);
      await tester.pump(const Duration(milliseconds:600));
      await tester.pumpAndSettle();
      expect(calls, failed ? 2 : 1);
      expect(find.text('搜索视频 10'), findsOneWidget);
      expect(find.byKey(const ValueKey('detail-public-bili-fixture')),
          failed ? findsOneWidget : findsNothing);
    }, skip: !Platform.isMacOS);
  }

  for (final pick in ['primary', 'source', 'episode', 'results', 'originalMP4']) {
    testWidgets('Mac public stream opens in the same player via $pick',
        (tester) async {
      repository.emptyRoutes = true;
      repository.episodic = true;
      CinemaPlayerPage? opened;
      await mount(tester, classics: _PublicFixture.new,
          playerPageBuilder: (page) {
        opened = page;
        return const SizedBox();
      });
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      expect(find.text('去 B 站搜索'), findsNothing);
      final chip = find.byKey(const ValueKey('detail-public-bili-fixture'));
      expect(highlighted(tester, chip), isTrue);
      if (pick == 'results') {
        await tester.pump(const Duration(milliseconds:600));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('detail-bili-link')),findsNothing);
        for (final k in ['bili-result-10','bili-part-2']) {
          final target=find.byKey(ValueKey(k));
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }
      } else if (pick == 'episode') {
          await tester.tap(find.byKey(const ValueKey('detail-quality-episodes')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('第3集'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('第3集'));
      } else {
        final original = find.byKey(const ValueKey('detail-public-bili-fixture-1'));
        expect(highlighted(tester, original), isFalse);
        final target = pick == 'originalMP4' ? original : pick == 'primary' ? primary : chip;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
      }
      await tester.pumpAndSettle();
      expect(opened?.title.id, pick == 'results' ? 'bili-upload-BV0000000010' : 'bili-fixture');
      expect(opened?.source.name, pick == 'originalMP4' ? 'B站 · 原版 MP4' : 'B站');
      expect(opened?.routeIndex,pick == 'originalMP4' ? 1 : 0);
      expect(opened?.manualRouteSelection, isTrue);
      expect(opened?.episodeIndex, pick == 'episode' || pick == 'results' ? 2 : 0);
      expect(opened?.initialOriginal, isNull);
    }, skip: !Platform.isMacOS);
  }

  testWidgets(
    'original alone is highlighted and supplies the main play action',
    (tester) async {
      repository.emptyRoutes = true;
      CinemaPlayerPage? opened;
      await mount(
        tester,
        originalSearch: CinemaOriginalSearch(
          identity: (_) async => [
            const CinemaDiscoveryTitle(
              id: '1234567',
              title: '就绪影片',
              year: '2026',
              identityVerified: true,
            ),
          ],
          get: (_) async => originalResponse,
        ),
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: regularChip,
                matching: find.byType(TextButton),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(find.widgetWithText(FilledButton, '播放 4K'), findsOneWidget);
      expect(highlighted(tester, originalChip), isTrue);
      await tester.ensureVisible(primary);
      await tester.tap(primary);
      await tester.pumpAndSettle();
      expect(opened!.initialOriginal?.edition.hash, 'a' * 40);
      expect(opened!.manualRouteSelection, isFalse);
      expect(opened!.autoSelectBestRoute, isTrue);
    },
    skip: !Platform.isMacOS,
  );

  for (final solid in [false, true]) {
    testWidgets(
      'decoded poster colors flow inside the feathered detail frost (solid=$solid)',
      (tester) async {
        final window = ValueNotifier(const Color(0xFF151519));
        final appearance = _Appearance(solid);
        addTearDown(window.dispose);
        addTearDown(appearance.dispose);
        await mount(
          tester,
          windowColor: window,
          appearance: appearance,
          animateAtmosphere: true,
        );
        const realArtwork = String.fromEnvironment('NAKU_DETAIL_REAL_ART');
        if (realArtwork.isNotEmpty) {
          final replacement = await tester.runAsync(() async {
            final codec = await ui.instantiateImageCodec(
              await File(realArtwork).readAsBytes(),
            );
            try {
              return (await codec.getNextFrame()).image;
            } finally {
              codec.dispose();
            }
          });
          frame.dispose();
          frame = replacement!;
        }
        ratings.complete('ready-a');
        posters['ready-a']!.complete(frame);
        // Palette sampling is an actual tiny GPU readback, independent of fake time.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        // Finish the loading reveal before comparing motion: a changing reveal
        // must not count as proof that the underlying frost actually flows.
        await frames(tester, 160);
        expect(loading(tester), isFalse);
        final atmosphere = find.byType(CinemaPosterAtmosphere);
        expect(atmosphere, findsOneWidget);
        expect(
          tester.widget<CinemaPosterAtmosphere>(atmosphere).palette,
          hasLength(3),
        );
        final state = tester.state<CinemaPosterAtmosphereState>(atmosphere);
        expect(state.debugSnapshot.running, isTrue);
        final viewport = tester.getRect(
          find.byKey(const ValueKey('cinema-title-detail-layout')),
        );
        final information = tester.getRect(
          find.byKey(const ValueKey('cinema-detail-left')),
        );
        Future<List<int>> sample(String name) async {
          final image = (await tester.runAsync(
            () => tester
                .renderObject<RenderRepaintBoundary>(
                  find.byKey(const ValueKey('detail-window-raster')),
                )
                .toImage(pixelRatio: 1),
          ))!;
          try {
            final data = (await tester.runAsync(
              () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
            ))!;
            const output = String.fromEnvironment('NAKU_DETAIL_RASTER');
            if (output.isNotEmpty) {
              final png = (await tester.runAsync(
                () => image.toByteData(format: ui.ImageByteFormat.png),
              ))!;
              await tester.runAsync(
                () => File(
                  '$output/$name.png',
                ).writeAsBytes(png.buffer.asUint8List()),
              );
            }
            return [
              for (var y = 32; y < 80; y += 4)
                for (var c = 0; c < 3; c++)
                  data.getUint8(
                    (((information.top + y).floor() * image.width) +
                                (viewport.left + 12).floor()) *
                            4 +
                        c,
                  ),
            ];
          } finally {
            image.dispose();
          }
        }

        final before = await sample('detail-flow-0');
        await tester.pump(const Duration(seconds: 8));
        final after = await sample('detail-flow-8');
        expect(
          [for (var i = 0; i < before.length; i++) (before[i] - after[i]).abs()]
              .reduce((a, b) => a + b),
          greaterThan(2),
        );
        expect(after.every((channel) => channel < 100), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final reduced in [false, true]) {
    testWidgets('detail frost preserves artwork and covers text (solid=$reduced)', (
      tester,
    ) async {
      final color = ValueNotifier(const Color(0xFFEA5030));
      final appearance = _Appearance(reduced);
      addTearDown(color.dispose);
      addTearDown(appearance.dispose);
      await mount(tester, windowColor: color, appearance: appearance);
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      // GPU palette readback finishes outside the fake clock. Compare the same
      // decoded poster state against both window colors, not neutral vs sampled.
      final atmosphere = find.byType(CinemaPosterAtmosphere);
      for (var attempt = 0; attempt < 20; attempt++) {
        if (tester.widget<CinemaPosterAtmosphere>(atmosphere).palette?.length ==
            3) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<CinemaPosterAtmosphere>(atmosphere).palette,
        hasLength(3),
      );
      expect(loading(tester), isFalse);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('cinema-detail-frost')),
      );
      final information = tester.getRect(
        find.byKey(const ValueKey('cinema-detail-left')),
      );
      final veil = tester.getRect(
        find.byKey(const ValueKey('cinema-detail-information-frost')),
      );
      final points = [
        Offset(bounds.right - 24, bounds.bottom - 24),
        // The text starts over artwork; its supporting veil must already be dark,
        // rather than relying on the unrelated charcoal floor below the artwork.
        Offset(bounds.left + 12, information.top + 18),
        // At the upper lip there is still original artwork behind the feather.
        // An unisolated dstIn would erase it instead of painting over it.
        Offset(bounds.center.dx, veil.top + 1),
      ];
      Future<List<int>> sample(String name) async {
        final image = (await tester.runAsync(
          () => tester
              .renderObject<RenderRepaintBoundary>(
                find.byKey(const ValueKey('detail-window-raster')),
              )
              .toImage(pixelRatio: 1),
        ))!;
        final pixels = (await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
        final rgb = [
          for (final point in points)
            for (var c = 0; c < 3; c++)
              pixels.getUint8(
                (point.dy.floor() * image.width + point.dx.floor()) * 4 + c,
              ),
        ];
        const output = String.fromEnvironment('NAKU_DETAIL_RASTER');
        if (output.isNotEmpty) {
          await tester.runAsync(() async {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '$output/$name.png',
            ).writeAsBytes(png!.buffer.asUint8List());
          });
        }
        image.dispose();
        return rgb;
      }

      final warm = await sample('detail-warm');
      color.value = const Color(0xFF3060EA);
      await tester.pumpAndSettle();
      final cool = await sample('detail-cool');
      for (var channel = 0; channel < 6; channel++) {
        expect((warm[channel] - cool[channel]).abs(), lessThanOrEqualTo(10));
      }
      // The deliberate poster glow is present in both accessibility modes.
      // Check legibility of the actual secondary text, not a neutral gray value.
      for (final pixels in [warm, cool]) {
        for (var offset = 0; offset < 6; offset += 3) {
          final background = Color.fromARGB(
            255,
            pixels[offset],
            pixels[offset + 1],
            pixels[offset + 2],
          );
          final contrast =
              (CinemaTheme.muted.computeLuminance() + .05) /
              (background.computeLuminance() + .05);
          expect(contrast, greaterThanOrEqualTo(4.5));
        }
      }
      expect(warm.skip(6).any((channel) => channel > 70), isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'detail preserves a quiet poster area above supported information',
    (tester) async {
      await mount(tester);
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const ValueKey('cinema-title-detail-layout')),
      );
      final left = tester.getRect(
        find.byKey(const ValueKey('cinema-detail-left')),
      );
      final right = tester.getRect(
        find.byKey(const ValueKey('cinema-detail-information')),
      );
      final veil = tester.getRect(
        find.byKey(const ValueKey('cinema-detail-information-frost')),
      );
      expect(left.top - viewport.top, greaterThan(viewport.height * .44));
      expect(left.top - viewport.top, lessThan(viewport.height * .52));
      expect(right.left, greaterThan(left.right));
      expect((right.top - left.top).abs(), lessThanOrEqualTo(2));
      expect(veil.left, viewport.left);
      expect(veil.right, viewport.right);
      expect(left.top - veil.top, inInclusiveRange(48, 88));
      final play = find.byKey(const ValueKey('cinema-detail-primary-play'));
      expect(tester.widget<FilledButton>(play).onPressed, isNotNull);
      expect(tester.getRect(play).bottom, lessThan(viewport.bottom));
      await tester.tap(find.byKey(const ValueKey('cinema-detail-tab-1')));
      await tester.pumpAndSettle();
      expect(
        tester
            .state<CinemaNeonRegionState>(
              find.byKey(const ValueKey('cinema-detail-information-region')),
            )
            .debugSnapshot
            .filtered,
        isFalse,
      );
      expect(ratings.fetches['ready-a'], 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(1200, 560), const Size(700, 600)]) {
    testWidgets('short detail $size keeps playback within a small scroll', (
      tester,
    ) async {
      await mount(tester, size: size);
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const ValueKey('cinema-title-detail-layout')),
      );
      final play = find.byKey(const ValueKey('cinema-detail-primary-play'));
      final bounds = tester.getRect(play);
      expect(bounds.top, greaterThan(viewport.top + 120));
      expect(bounds.bottom, lessThan(viewport.bottom + 48));
      await Scrollable.ensureVisible(tester.element(play), alignment: .65);
      await tester.pumpAndSettle();
      expect(play.hitTestable(), findsOneWidget);
      expect(tester.widget<FilledButton>(play).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });
  }

  for (final failed in [false, true]) {
    testWidgets(
      'missing or failed landscape retains the existing poster (failed=$failed)',
      (tester) async {
        artwork.landscapeUnavailable = !failed;
        artwork.landscapeFails = failed;
        await mount(tester);
        ratings.complete('ready-a');
        expect(loading(tester), isTrue);
        posters['ready-a']!.complete(frame);
        await tester.pumpAndSettle();
        expect(loading(tester), isFalse);
        expect(
          find.byKey(const ValueKey('cinema-detail-poster-region')),
          findsOneWidget,
        );
        expect(find.text('高清海报暂不可用'), findsOneWidget);
        expect(find.text('海报暂未加载'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('failed HD image waits for and displays the existing poster', (
    tester,
  ) async {
    const url = 'https://posters.invalid/unavailable-hd.png';
    artwork.landscapeUrl = url;
    final hd = _Poster();
    final provider = ResizeImage(
      CachedNetworkImageProvider(
        url,
        cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
      ),
      width: 3200,
      height: 2400,
      policy: ResizeImagePolicy.fit,
    );
    final key = await provider.obtainKey(ImageConfiguration.empty);
    PaintingBinding.instance.imageCache.putIfAbsent(key, () => hd);
    await mount(tester);
    ratings.complete('ready-a');
    hd.fail();
    await frames(tester);
    expect(loading(tester), isTrue);
    posters['ready-a']!.complete(frame);
    await tester.pumpAndSettle();
    expect(loading(tester), isFalse);
    expect(
      find.byKey(const ValueKey('cinema-detail-poster-region')),
      findsOneWidget,
    );
    expect(find.text('高清海报暂不可用'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'missing artwork keeps compact information instead of a blank hero',
    (tester) async {
      repository.posters = false;
      await mount(tester);
      ratings.complete('ready-a');
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const ValueKey('cinema-title-detail-layout')),
      );
      final information = tester.getRect(
        find.byKey(const ValueKey('cinema-detail-left')),
      );
      expect(information.top - viewport.top, 60);
      expect(
        find.byKey(const ValueKey('cinema-detail-primary-play')).hitTestable(),
        findsOneWidget,
      );
      expect(loading(tester), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'detail waits for full ratings, metadata and the actual HD poster frame',
    (tester) async {
      await mount(tester);
      expect(loading(tester), isTrue);
      expect(posters['ready-a']!.listeners.length, greaterThanOrEqualTo(2));
      ratings.full['ready-a']!.complete(
        const CinemaRatings(
          identity: RatingIdentity(),
          ratings: [],
          message: '暂无评分',
        ),
      );
      await frames(tester);
      expect(loading(tester), isTrue);
      ratings.metadata['ready-a']!.complete(
        const DoubanSubjectDetails(doubanId: ''),
      );
      await frames(tester);
      expect(loading(tester), isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(loading(tester), isTrue);
      posters['ready-a']!.complete(frame);
      await frames(tester);
      expect(loading(tester), isFalse);
      expect(frame.width, 1600);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cinema-detail-tab-1')));
      await tester.pumpAndSettle();
      expect(loading(tester), isFalse);
      expect(ratings.fetches['ready-a'], 1);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('title-card:ready-a::film')));
      await frames(tester);
      expect(loading(tester), isFalse);
      expect(ratings.fetches['ready-a'], 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late confirmed identity restarts the gate until the new HD frame is decoded',
    (tester) async {
      await mount(tester);
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      expect(loading(tester), isFalse);
      artwork.upgrade = Completer<CinemaDetailArtwork>();
      ratings.cached['ready-a'] = const CinemaRatings(
        identity: RatingIdentity(imdbId: 'tt0120338'),
        ratings: [],
        message: '',
      );
      ratings.changes.notifyListeners();
      await frames(tester);
      expect(loading(tester), isTrue);
      const url = 'https://posters.invalid/upgraded-hd.png';
      final provider = ResizeImage(
        CachedNetworkImageProvider(
          url,
          cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
        ),
        width: 3200,
        height: 2400,
        policy: ResizeImagePolicy.fit,
      );
      final hdStream = _Poster();
      PaintingBinding.instance.imageCache.putIfAbsent(
        await provider.obtainKey(ImageConfiguration.empty),
        () => hdStream,
      );
      PaintingBinding.instance.imageCache.putIfAbsent(
        await ResizeImage.resizeIfNeeded(
          384,
          null,
          provider,
        ).obtainKey(ImageConfiguration.empty),
        () => hdStream,
      );
      artwork.upgrade!.complete(
        const CinemaDetailArtwork(
          url: url,
          width: 1920,
          height: 1080,
          highResolution: true,
        ),
      );
      await frames(tester);
      expect(
        loading(tester),
        isTrue,
        reason: 'A verified URL is not a decoded image frame.',
      );
      hdStream.complete(frame);
      await frames(tester);
      expect(loading(tester), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mac detail reports cropped video dimensions without promising full 1080p',
    (tester) async {
      final probe = _DetailProbe()..height = 800;
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(tester, detailProbe: probe);
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: regularChip, matching: find.text('1920×800')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: regularChip, matching: find.text('1080p')),
        findsNothing,
      );
    },
    skip: !Platform.isMacOS,
  );

  for (final verified in [true, false]) {
    testWidgets(
      'Full HD and on-demand 4K stay on glass while editions remain in the background ($verified)',
      (tester) async {
        repository.editions = true;
        repository.alternateRoad = true;
        final probe = _DetailProbe(verified: verified);
        addTearDown(() => probe.transport.dio.close(force: true));
        CinemaPlayerPage? player;
        await mount(
          tester,
          detailProbe: probe,
          // Exercise the native catalogue UHD path explicitly. The Mac
          // Quark-only entry and its handoff have their own test above.
          originalSearch: CinemaOriginalSearch(
            identity: (_) async => [],
            get: (_) async => null,
          ),
          playerPageBuilder: (page) {
            player = page;
            return const SizedBox();
          },
        );
        ratings.complete('ready-a');
        posters['ready-a']!.complete(frame);
        await tester.pumpAndSettle();
        if (!verified) {
          expect(
            find.descendant(of: regularChip, matching: find.text('1080p')),
            findsNothing,
          );
        }
        for (final pair in [
          (regularChip, verified ? '1080p' : '常规'),
          (originalChip, '4K'),
        ]) {
          expect(
            find.descendant(of: pair.$1, matching: find.text(pair.$2)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: pair.$1, matching: find.byType(CinemaGlass)),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(of: qualities, matching: find.text('待检测')),
          findsNothing,
        );
        expect(find.text('选集'), findsNothing);
        expect(probe.measuredUrls.where((u) => u.contains('/4K.')), isEmpty);
        expect(probe.measuredUrls.length, lessThanOrEqualTo(4));
        await tester.ensureVisible(originalChip);
        await tester.tap(originalChip);
        await tester.pumpAndSettle();
        expect(player!.qualityMode, CinemaPlaybackQuality.ultraHD);
        expect(
          player!
              .title
              .routes[player!.routeIndex]
              .episodes[player!.episodeIndex]
              .name,
          '4K',
        );
        expect(tester.takeException(), isNull);
      },
      skip: !Platform.isMacOS,
    );
  }

  testWidgets(
    'both tiers share one animated region and the HD control is usable while 4K is pending',
    (tester) async {
      final search = Completer<Object?>();
      final probe = _DetailProbe()..gate = Completer<void>();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        detailProbe: probe,
        animateAtmosphere: true,
        originalSearch: CinemaOriginalSearch(
          identity: (_) async => [],
          get: (_) => search.future,
        ),
      );
      final hd = find.byKey(const ValueKey('cinema-detail-sources-region'));
      expect(find.descendant(of: hd, matching: regularChip), findsOneWidget);
      expect(find.descendant(of: hd, matching: originalChip), findsOneWidget);
      expect(tester.widget<CinemaNeonDecode>(hd).regional, isTrue);

      void checkGlass({required bool loading}) {
        for (final chip in [regularChip, originalChip]) {
          final glass = find.descendant(
            of: chip,
            matching: find.byType(CinemaGlass),
          );
          final pill = find.descendant(
            of: glass,
            matching: find.byType(ClipRRect),
          );
          expect(
            tester.widget<ClipRRect>(pill).borderRadius,
            BorderRadius.circular(22),
          );
          expect(
            find.ancestor(
              of: glass,
              matching: find.byWidgetPredicate(
                (widget) => widget is ImageFiltered && widget.enabled,
              ),
            ),
            findsNothing,
            reason: 'Sampling the whole pill would flatten the rounded edge.',
          );
          final label = find.descendant(
            of: pill,
            matching: find.byType(CinemaNeonRegion),
          );
          final pixels = tester
              .state<CinemaNeonRegionState>(label)
              .debugSnapshot;
          expect(pixels.filtered, loading);
          if (loading) {
            expect(pixels.pixelSize, inExclusiveRange(1, 10));
            expect(pixels.blurSigma, lessThan(2));
          }
        }
      }

      bool filtered() =>
          tester.state<CinemaNeonDecodeState>(hd).debugSnapshot.filtersEnabled;
      expect(filtered(), true);
      checkGlass(loading: true);
      probe.gate!.complete();
      await frames(tester, 25);
      expect(filtered(), true);
      checkGlass(loading: true);
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: regularChip,
                matching: find.byType(TextButton),
              ),
            )
            .onPressed,
        isNotNull,
      );
      search.complete(originalResponse);
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await frames(tester, 55);
      expect(filtered(), false);
      checkGlass(loading: false);
      expect(
        find.descendant(of: originalChip, matching: find.text('4K')),
        findsOneWidget,
      );
    },
    skip: !Platform.isMacOS,
  );

  testWidgets(
    'episode picker includes entries missing from the fastest provider',
    (tester) async {
      repository.episodic = true;
      final probe = _DetailProbe(fasterSecond: true);
      addTearDown(() => probe.transport.dio.close(force: true));
      CinemaPlayerPage? opened;
      await mount(
        tester,
        size: const Size(700, 600),
        detailProbe: probe,
        playerPageBuilder: (page) {
          opened = page;
          return const SizedBox();
        },
      );
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await tester.pumpAndSettle();
      final picker = find.byKey(const ValueKey('detail-quality-episodes'));
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('第3集'), findsOneWidget);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.text('第3集'), findsNothing);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('第3集'));
      await tester.tap(find.text('第3集'));
      await tester.pumpAndSettle();
      final page = opened!;
      expect(
        page.title.routes[page.routeIndex].episodes[page.episodeIndex].name,
        '第3集',
      );
      expect(page.source.id, 'ready-a');
      expect(page.manualRouteSelection, isFalse);
      expect(page.autoSelectBestRoute, isTrue);
      expect(page.measuredQuality, isNull);
      expect(tester.takeException(), isNull);
    },
    skip: !Platform.isMacOS,
  );

  testWidgets('retry can recover previously empty provider catalogues', (
    tester,
  ) async {
    repository.emptyRoutes = true;
    final probe = _DetailProbe(fasterFirst: true);
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester,
      detailProbe: probe,
      originalSearch: CinemaOriginalSearch(
        identity: (_) async => [],
        get: (_) async => {'hits': [], 'torrents': []},
      ),
    );
    ratings.complete('ready-a');
    posters['ready-a']!.complete(frame);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(
            find.descendant(of: regularChip, matching: find.byType(TextButton)),
          )
          .onPressed,
      isNull,
    );
    repository.emptyRoutes = false;
    final retry = find.byKey(const ValueKey('cinema-detail-retry-sources'));
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: regularChip, matching: find.text('1080p')),
      findsOneWidget,
    );
    expect(
      probe.measuredUrls.map((value) => Uri.parse(value).host),
      containsAll(['ready-a.invalid', 'ready-b.invalid']),
    );
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isMacOS);

  testWidgets('a quality can start playback before artwork finishes', (
    tester,
  ) async {
    CinemaPlayerPage? opened;
    final probe = _DetailProbe(fasterFirst: true);
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester,
      detailProbe: probe,
      playerPageBuilder: (page) {
        opened = page;
        return const Text('playback fixture');
      },
    );
    await tester.ensureVisible(regularChip);
    await tester.tap(regularChip);
    await tester.pumpAndSettle();
    expect(opened!.source.id, 'ready-a');
    expect(opened!.manualRouteSelection, isFalse);
    ratings.complete('ready-a');
    posters['ready-a']!.complete(frame);
    await frames(tester);
    expect(find.text('playback fixture'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isMacOS);

  testWidgets(
    'rating and poster failures are terminal and retain visible failure information',
    (tester) async {
      await mount(tester);
      ratings.full['ready-a']!.completeError(
        StateError('fixture ratings failed'),
      );
      ratings.metadata['ready-a']!.completeError(
        StateError('fixture metadata failed'),
      );
      await frames(tester);
      expect(loading(tester), isTrue);
      posters['ready-a']!.fail();
      await frames(tester);
      expect(loading(tester), isFalse);
      expect(find.text('海报暂未加载'), findsOneWidget);
      expect(find.byKey(const ValueKey('ratings-error')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'closing cancels owned image listeners while shared pending work can finish safely',
    (tester) async {
      await mount(tester);
      final before = posters['ready-a']!.listeners.length;
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(CinemaNeonDecode), findsNothing);
      expect(posters['ready-a']!.listeners.length, lessThan(before));
      ratings.complete('ready-a');
      posters['ready-a']!.complete(frame);
      await frames(tester);
      expect(find.byType(CinemaNeonDecode), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
