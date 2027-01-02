import 'mini/mini_client.dart';
import 'mini/mini_quality_picker.dart';
import 'cinema_seasons.dart' show cinemaVarietyEdition;
import 'cinema_variety_episode.dart' show CinemaShowEpisode, CinemaShowSection;
import 'cinema_source_glow.dart';
import 'cinema_poster_lift.dart';
import 'cinema_original_engine.dart';
import 'cinema_original_match.dart';
import 'cinema_original_search.dart';
import 'cinema_archive_media.dart';
import 'cinema_classic_sources.dart';
import 'cinema_public_results.dart';
import 'cinema_bili_login.dart';
import 'cinema_bili_account.dart';
import 'cinema_public_video_index.dart';
import 'cinema_quark_supplement.dart';
import 'cinema_supplemental_catalog.dart';
import 'cinema_public_work.dart' show cinemaEnrichPublicWork, cinemaCanListPublicVideos;
import 'cinema_cloud_panel.dart';
import 'cinema_detail_comparison.dart';
import 'cinema_media_transport.dart';
import 'cinema_route_probe.dart' show CinemaProbeHandoff, CinemaRouteProbeBatch, cinemaSustainableStartup;
import 'cinema_source_connections.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_series_episodes.dart';
import 'cinema_mobile_scaffold.dart';
import 'cinema_movie_versions.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'cinema_tv_nas_card.dart';
import 'cinema_tv_poster.dart';
import 'cinema_moyu_host.dart';
import 'cinema_swipe_navigation.dart';
import 'cinema_neon_decode.dart';
import 'cinema_detail_artwork.dart';
import 'cinema_poster_atmosphere.dart';
import 'cinema_poster_palette.dart';
import 'cinema_featured_wall.dart';
import 'cinema_navigation_island.dart';
import 'cinema_navigation_preferences.dart';
import 'cinema_tv_focus.dart';
import 'cinema_tv_shelf.dart';
import 'cinema_tv_spotlight.dart';
import 'cinema_tv_comfort.dart';
import 'cinema_tv_media_policy.dart';
import 'cinema_tv_startup.dart';
import 'cinema_tv_web_cast.dart';
import 'cinema_tv_voice.dart';
import 'cinema_tv_phone_input.dart';
import 'cinema_lan_cast.dart';
import 'cinema_media_routing.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/services/platform/desktop_window_controls.dart';
import 'cinema_download_sheet.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'cinema_downloads.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/download/download_page.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:dio/dio.dart';
import 'cinema_appearance_settings.dart';
import 'cinema_pane_transition.dart';
import 'cinema_programme.dart';
import 'cinema_show_calendar.dart';
import 'cinema_scroll_activity.dart';
import 'cinema_catalog_view.dart';
import 'cinema_settings_page.dart';
import 'cinema_settings_host_binding.dart';
import 'cinema_startup_preferences.dart';
import 'anime/cinema_anime_page.dart';
import 'anime/cinema_anime_library.dart';
import 'anime/cinema_anime_invitation.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'cinema_unified_library.dart';
import 'package:kazumi/modules/history/history_module.dart';
import 'package:kazumi/services/player/history_playback_service.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart'
    show RuleCancelToken;
import 'cinema_filters.dart';
import 'cinema_history_search.dart';
import 'cinema_media_identity.dart';
import 'cinema_aggregate_catalog.dart';
import 'cinema_home_cache.dart';
import 'cinema_discovery_resolver.dart';
import 'cinema_search_discovery.dart';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:window_manager/window_manager.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'package:kazumi/services/network/proxy_aware_image_cache_manager.dart';

import 'cinema_catalog_categories.dart';
import 'cinema_show_picker.dart';
import 'cinema_models.dart';
import 'cinema_catalog_work.dart';
import 'cinema_follow_resolver.dart';
import 'cinema_sync_session.dart';
import 'cinema_sync_sheet.dart';
import 'cinema_watch_together.dart';
import 'cinema_work_sources.dart';
import 'cinema_resource_availability.dart';
import 'cinema_resource_badge.dart';
import 'douban/douban_page.dart';
import 'douban/douban_themes.dart';
import 'douban/douban_repository.dart';
import 'naku_update_page.dart';
import 'naku_update_service.dart';
import 'cinema_grouping.dart';
import 'cinema_card_ratings.dart';
import 'cinema_tv_ratings.dart';
import 'cinema_nas_page.dart';
import 'cinema_nas_sync.dart';
import 'cinema_nas_media.dart';
import 'cinema_nas_peer.dart';
import 'cinema_repository.dart';
import 'cinema_ratings_panel.dart';
import 'cinema_ratings.dart';
import 'cinema_rating_title_resolver.dart';
import 'cinema_rating_identity_search.dart';
import 'cinema_store.dart';
import 'cinema_source_health.dart';
import 'cinema_source_subscriptions.dart';
import 'cinema_media_cache.dart';
import 'cinema_tools_settings.dart';
import 'cinema_player_page.dart';
import 'cinema_player_preferences.dart';
import 'cinema_theme.dart';
import 'cinema_header_frost.dart';
import 'cinema_artwork_backdrop.dart';
import 'cinema_route_motion.dart';
import 'cinema_websites_page.dart';
import 'cinema_home_display_page.dart';
import 'cinema_tv_application.dart';
import 'cinema_tv_cast_receiver.dart';
import 'cinema_tv_update_page.dart';

enum _Section {
  movies(CinemaAggregateKind.movies),
  series(CinemaAggregateKind.series),
  variety(CinemaAggregateKind.variety),
  anime,
  favorites,
  history,
  settings;

  const _Section([this.kind]);
  final CinemaAggregateKind? kind;
}

enum _TVDestination { home, movies, series, variety, nas, mine, search }

/// Each sidebar destination owns its catalogue, search and scroll state.
/// Requests may finish offscreen, but can only update the state they started in.
class _CatalogState {
  final search = TextEditingController();
  List<CinemaTitle> items = [];
  final viewCache = CinemaCatalogViewCache();
  CinemaSearchDiscovery? _metadataFor;
  List<CinemaTitle> _metadata = const [];
  List<CinemaTitle> get metadata {
    if (!identical(discovery, _metadataFor)) {
      _metadataFor = discovery;
      _metadata = discovery.titles
          .map((t) => t.metadata)
          .toList(growable: false);
    }
    return _metadata;
  }

  List<CinemaCategory> categories = [];
  final sourceStatus = <String, String>{};
  final searchPages = <String, int>{};
  final searchMore = <String>{};
  String activeKeyword = '';
  CinemaHistoryQuery? historyQuery;
  bool get recalling => searching && historyQuery != null;
  CinemaFilters filters = const CinemaFilters();
  bool yearWasChosen = false;
  CinemaSearchDiscovery discovery = const CinemaSearchDiscovery();
  CancelToken? discoveryCancel;
  String discoveryMessage = '';
  bool discoveryLoading = false;
  String? itemsContext;
  CinemaSource? source;
  String? categoryId, error;
  bool loading = false, searching = false, initialized = false;
  int page = 1, pageCount = 1, generation = 0;
  DateTime? fetchedAt;
  _BrowseSnapshot? browseSnapshot;
}

class _BrowseSnapshot {
  _BrowseSnapshot(_CatalogState s)
    : items = s.items,
      filters = s.filters,
      yearWasChosen = s.yearWasChosen,
      itemsContext = s.itemsContext,
      error = s.error,
      initialized = s.initialized,
      page = s.page,
      pageCount = s.pageCount;
  final List<CinemaTitle> items;
  final CinemaFilters filters;
  final bool yearWasChosen, initialized;
  final String? itemsContext, error;
  final int page, pageCount;
  void restore(_CatalogState s) {
    s.items = items;
    s.filters = filters;
    s.yearWasChosen = yearWasChosen;
    s.itemsContext = itemsContext;
    s.error = error;
    s.initialized = initialized;
    s.page = page;
    s.pageCount = pageCount;
  }
}

// Provider categories advertise an edition, not a measured video size.
String _tvDisplayCategory(String raw) => raw.replaceFirst(
  RegExp(r'^(?:4K|8K|UHD|2160P)\s*[-·]?\s*(?=电影|電影|剧集|电视剧|影视|动漫|动画|综艺)', caseSensitive: false),
  '',
);

class CinemaHomePage extends StatefulWidget {
  const CinemaHomePage({
    super.key,
    this.store,
    this.repository,
    this.ratingsRepository,
    this.artworkRepository,
    this.homeCache,
    this.tvNetworkAvailable,
    this.watchTogether,
    this.enableWatchTogether = true,
    this.enableSearchDiscovery = true,
    this.searchDiscovery,
    this.catalogDiscovery,
    this.doubanThemeCatalog,
    this.animePageBuilder,
    this.navigationPreferences,
    this.windowControls,
    this.playerPageBuilder,
    this.detailMediaProbe,
    this.classicSources,
    this.originalSearch,
    this.originalEngine,
    this.mobileLayout,
    this.initialStartup = const CinemaStartupTarget(),
  });
  final CinemaStartupTarget initialStartup;
  final bool? mobileLayout;

  /// Allows embedding the player or inspecting navigation without an engine.
  final Widget Function(CinemaPlayerPage)? playerPageBuilder;
  final CinemaMediaProbe? detailMediaProbe;
  final CinemaClassicSources Function()? classicSources;
  final CinemaOriginalSearch? originalSearch;
  final CinemaOriginalEngine? originalEngine;
  final CinemaStore? store;
  final CinemaRepository? repository;
  final CinemaRatingsRepository? ratingsRepository;
  final CinemaDetailArtworkRepository? artworkRepository;
  final CinemaHomeCache? homeCache;
  final Stream<void>? tvNetworkAvailable;
  final CinemaWatchTogether? watchTogether;
  final bool enableWatchTogether;
  final bool enableSearchDiscovery;
  final CinemaSearchDiscoveryRepository? searchDiscovery;
  final DoubanRepository? catalogDiscovery;
  final DoubanThemeCatalog? doubanThemeCatalog;
  final Widget Function(BuildContext context, bool active)? animePageBuilder;
  final CinemaNavigationPreferences? navigationPreferences;
  final DesktopWindowControls? windowControls;

  @override
  State<CinemaHomePage> createState() => _CinemaHomePageState();
}

class _CinemaHomePageState extends State<CinemaHomePage>
    with KazumiDialogOwner, WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    CinemaOriginalSearch.instance.releaseIdleLookups();
  }

  bool get _usesMobileLayout =>
      !NakuDevice.isTV && (widget.mobileLayout ?? Platform.isAndroid);
  CinemaAnimeLibrary? _animeLibrary;
  final _moyuSession = CinemaMoyuSession();
  final _health = CinemaSourceHealth.instance;
  List<CinemaSource> get _activeSources =>
      _health.available(_store.enabledSources);
  late final CinemaStore _store = widget.store ?? CinemaStore();
  late final _navigationPreferences =
      widget.navigationPreferences ?? CinemaNavigationPreferences.instance;
  CinemaNASSync? _nasSync;
  final _nasPageCache = CinemaNASPageCache();
  CinemaTVNASMetadataRepository? _tvNASCards;
  late final CinemaRepository _repository =
      widget.repository ?? CinemaRepository(health: _health);
  late final _homeCache =
      widget.homeCache ??
      (widget.store == null ? CinemaHomeCache.instance : null);
  late final _resources = CinemaResourceAvailabilityService(
    _repository,
    cache: _homeCache,
  );
  late final _discoveryRepository =
      widget.searchDiscovery ?? CinemaSearchDiscoveryRepository();
  late final _ratings =
      widget.ratingsRepository ?? CinemaRatingsRepository.instance;
  late final _ratingIdentity = CinemaRatingIdentitySearch(
    search: (keyword) => _discoveryRepository.search(keyword),
  );
  late final _ratingTitles = CinemaRatingTitleResolver(
    repository: _repository,
    sourceFor: _findSource,
    discoverTitle: widget.enableSearchDiscovery
        ? _ratingIdentity.resolve
        : null,
  );
  final _scoreProviders = <_Section, String>{};
  final _ratingPreloads = <_Section>{};
  final _ratingLoadedContexts = <(_Section, String), String>{};
  Timer? _ratingRefresh;
  int _ratingRevision = 0;
  String? _displayedRatingFingerprint;
  final _scrollActivity = CinemaScrollActivity(catalog: Platform.isMacOS ? CinemaCatalogWork.instance : null);
  bool _ratingsChangedWhileScrolling = false;
  late final _together = widget.watchTogether ?? CinemaWatchTogether.instance;
  StreamSubscription<String>? _togetherNotices;
  _Section _section = _Section.movies;
  _TVDestination _tvDestination = _TVDestination.home;
  bool _tvHistory = false, _tvAccount = false, _tvNASOpened = false;
  CinemaTVCastReceiver? _tvCastReceiver;
  String _tvSearchFilter = 'all', _tvSubmittedQuery = '';
  final _tvQuery = TextEditingController();
  final _tvVoiceFocus = FocusNode(debugLabel: 'tv-voice');
  final _tvSearchTab = FocusNode(debugLabel: 'tv-search-tab');
  final _tvSubmitFocus = FocusNode(debugLabel: 'tv-search-submit');
  bool _tvSessionChecking = false;
  final _tvRecent = <String>[];
  bool _tvInputOpen = false;
  int _tvVoiceTicket = 0;
  String? _tvSoundMatch;
  late final _tvSearchFocus = FocusNode(
    debugLabel: 'tv-search-input',
    onKeyEvent: (_, event) {
      if (event is KeyUpEvent) return KeyEventResult.ignored;
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp) {
        final next = key == LogicalKeyboardKey.arrowDown
            ? (_tvSearchResultsNav.context == null
                  ? _tvSubmitFocus
                  : _tvSearchResultsNav)
            : _tvSearchTab;
        next.requestFocus();
        return KeyEventResult.handled;
      }
      final selection = _tvQuery.selection;
      if (!selection.isCollapsed || !_tvQuery.value.composing.isCollapsed) {
        return KeyEventResult.ignored;
      }
      if (key == LogicalKeyboardKey.arrowRight &&
          (_tvQuery.text.isEmpty ||
              selection.extentOffset == _tvQuery.text.length)) {
        _tvSubmitFocus.requestFocus();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft &&
          (_tvQuery.text.isEmpty || selection.extentOffset == 0)) {
        _tvVoiceFocus.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
  );

  final _tvSearchResultsNav = FocusNode(debugLabel: 'tv-search-results-nav');
  final _tvSpotlight = ValueNotifier<TVSpotlightSelection?>(null);
  final _tvSpotlightDetail = ValueNotifier<CinemaTitle?>(null);
  final _tvHomeFocus = FocusNode(debugLabel: 'tv-home-nav');
  final _tvFavoritesFocus = FocusNode(debugLabel: 'tv-favorites-tab');
  final _tvHistoryFocus = FocusNode(debugLabel: 'tv-history-tab');
  Map<String, dynamic> _tvSession = {};
  Timer? _tvSessionTimer;
  StreamSubscription<void>? _tvNetworkEvents;
  Timer? _tvReconnect;
  _CatalogState? _tvInterruptedBrowse;
  final _sectionSwipe = ValueNotifier<double>(0);
  int _sectionRevision = 0, _desktopSearchRevision = 0;
  bool _showSourceManager = false;
  bool _animeOpened = false;
  String _animeSearchQuery = '';
  int _animeSearchRevision = 0;
  String _applicationVersion = '正在读取版本';
  final _catalogs = {
    for (final section in _Section.values) section: _CatalogState(),
  };
  late final _doubanSession = DoubanBrowseSession()..charts = NakuDevice.isTV;
  final _knownCategories = <String, List<CinemaCategory>>{};
  final _aggregateControllers = <_Section, CinemaAggregateCatalogController>{};
  List<CinemaSource> _sourceSnapshot = const [];
  String _sourceConfiguration = '';
  final Map<_Section, CinemaCatalogSort> _catalogSort = {
    _Section.movies: CinemaCatalogSort.popular,
    _Section.series: CinemaCatalogSort.popular,
    _Section.variety: CinemaCatalogSort.popular,
  };
  _CatalogState get _catalog => _catalogs[_section]!;
  TextEditingController get _search => _catalog.search;
  List<CinemaTitle> get _items => _catalog.items;
  List<CinemaCategory> get _categories => _catalog.categories;
  set _categories(List<CinemaCategory> value) => _catalog.categories = value;
  Map<String, String> get _sourceStatus => _catalog.sourceStatus;
  Set<String> get _searchMore => _catalog.searchMore;
  CinemaSource? get _source => _catalog.source;
  set _source(CinemaSource? value) => _catalog.source = value;
  String? get _categoryId => _catalog.categoryId;
  set _categoryId(String? value) => _catalog.categoryId = value;
  String? get _error => _catalog.error;
  bool get _loading => _catalog.loading || _catalog.viewCache.isPreparing;
  bool get _searching => _catalog.searching;
  Timer? _tvFocusDelay;
  CinemaTVStartup? _tvStartup;
  String? _tvFocusTitle;

  OriginalLookup? _focusDrive;
  Timer? _focusMiniDelay;
  CinemaTVHistoryLookup? _regularDrive;

  String? _focusEpisode;
  Timer? _focusSettle;
  VoidCallback? _focusAttach;
  void _driveCandidate({bool settled = false}) {
    final lookup = _focusDrive;
    final selected = lookup?.tvCloudSelection;
    if (lookup == null || selected == null ||
        !CinemaMiniClient.canPrepareResume(selected.edition) ||
        !mounted || _tvFocusTitle == null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) return;
    final at = _focusOffset;
    if (at == null || CinemaPlayerPreferences.read().privateMode) return;
    // A Blu-ray resume must not end discovery before a new UHD ticket.
    if (selected.edition.bluRay1080 && lookup.cloudBusy) return;
    // Match the short race used by firstTVCloud. A historical slow flag
    // is a ranking hint, not a reason to discard the only verified file.
    if (!settled && lookup.cloudBusy && selected.edition.online!.miniPlaybackOrder > 0) {
      _focusSettle ??= Timer(const Duration(milliseconds: 480), () {
        if (identical(_focusDrive, lookup)) _driveCandidate(settled: true);
      });
      return;
    }
    _focusSettle?.cancel();
    lookup.removeListener(_driveCandidate);
    CinemaMiniClient.instance.prepareResume(selected, Duration(seconds: at));
  }
  int? _focusOffset;

  void _clearTVFocus() {
    _focusMiniDelay?.cancel();
    _focusMiniDelay = null;
    _regularDrive?.cancel();
    _regularDrive = null;
    _focusSettle?.cancel();
    _focusSettle = null;
    final attach = _focusAttach;
    if (attach != null) CinemaMiniClient.instance.removeListener(attach);
    _focusAttach = null;
    final pending = _focusDrive;
    if (pending != null) {
      pending.removeListener(_driveCandidate);
      pending.stopUnusedCloudWork();
      CinemaMiniClient.instance.cancelPreview();
    }
    _focusOffset = null;
    _focusDrive = null;
    _focusEpisode = null;
    _tvFocusDelay?.cancel();
    _tvStartup?.cancel();
    _tvStartup = null;
    _tvFocusTitle = null;
  }

  void _focusTVHistory(CinemaTitle title, bool active) {
    if (!(Platform.isAndroid || Platform.isMacOS) || widget.store != null) return;
    if (!active) {
      if (_tvFocusTitle == title.key) _clearTVFocus();
      return;
    }
    _clearTVFocus();
    _tvFocusTitle = title.key;
    _tvFocusDelay = Timer(Duration(milliseconds: _touchPreview ? 35 : 240), () async {
      if (!await _canPreview()) return;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true ||
          _tvFocusTitle != title.key ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final saved = _store.historyFor(title);
      final source = _findSource(title.sourceId);
      if (saved == null || saved.title.key != title.key || source == null ||
          !source.enabled || source.kind != CinemaSourceKind.maccms ||
          source.id == originalCatalogSource.id) {
        return;
      }
      final scoped = cinemaScopedPlaybackTitle(title);
      final selection = cinemaResumeSelection(scoped, saved);
      if (selection == null) return;
      final road = selection.routeIndex, episode = selection.episodeIndex;
      final position = cinemaResumePosition(scoped, saved, road, episode);
      if (position <= 0) return;
      final prefs = CinemaPlayerPreferences.read();
      if (prefs.privateMode || !prefs.resume) return;
      if (cinemaResumesOriginal(scoped, saved, road, episode)) {
        if (!NakuDevice.isTV) return;
        final preference = _store.extras['miniPlaybackMode'];
        if (preference != null && preference != 'auto') return;
        final client = CinemaMiniClient.instance;
        final drive = client.cloud(preference);
        if (drive == null) {
          // A cold start can focus the card before the authenticated attach.
          // Re-read history and preferences instead of trusting the old slot.
          void attached() {
            if (client.cloud(preference) == null || !mounted ||
                _tvFocusTitle != title.key || _focusAttach != attached) return;
            _focusTVHistory(title, true);
          }
          _focusAttach = attached;
          client.addListener(attached);
          return;
        }
        final item = scoped.routes.elementAtOrNull(road)?.episodes.elementAtOrNull(episode);
        if (item == null) return;
        final label = cinemaEpisodeLookupLabel(item, title: scoped);
        _focusEpisode = label;
        _focusOffset = position;
        final search = widget.originalSearch ?? CinemaOriginalSearch.instance;
        _focusDrive = search.findForMini(scoped, label, drive)..addListener(_driveCandidate);
        _driveCandidate();
        return;
      }
      final anchor = CinemaPlaybackCandidate(title: scoped, source: source,
          routeIndex: road, episodeIndex: episode);
      if (!CinemaTVStartup.eligible(anchor)) return;
      final startup = _tvStartup = CinemaTVStartup(
        anchor: anchor, offset: position, sources: _store.sources,
        variants: saved.variants, repository: _repository,
      );
      debugPrint('NAKU-TV startup focus=begin');
      unawaited(startup.start());
      if (!NakuDevice.isTV || _store.extras['miniPlaybackMode'] == 'local') return;
      // History previously waited for the first Mini round trip *after*
      // OK. Resolve only the exact episode on a settled tile. Do not open
      // an original stream or start a file preview for a regular resume.
      _focusMiniDelay = Timer(const Duration(milliseconds: 320), () async {
        final network = CinemaMediaNetwork.instance;
        await network.refresh();
        if (!mounted || !identical(_tvStartup, startup) ||
            ModalRoute.of(context)?.isCurrent != true ||
            WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
            CinemaPlayerPreferences.read().privateMode ||
            network.tracksAndroid && network.revision <= 0) {
          return;
        }
        final mini = CinemaMiniClient.instance;
        void pairingChanged() {
          if (!mounted || !identical(_tvStartup, startup)) return;
          final drive = mini.cloud(_store.extras['miniPlaybackMode']);
          final existing = _regularDrive;
          if (existing != null) {
            if (existing.current(drive)) return;
            _regularDrive = null;
            existing.cancel();
            mini.removeListener(pairingChanged);
            _focusAttach = null;
            return;
          }
          // An authenticated attach may follow the first focused tile.
          if (drive == null || ModalRoute.of(context)?.isCurrent != true ||
              CinemaPlayerPreferences.read().privateMode) {
            return;
          }
          _regularDrive = CinemaTVHistoryLookup(
            search: widget.originalSearch ?? CinemaOriginalSearch.instance,
            title: scoped,
            episode: cinemaEpisodeLookupLabel(anchor.episode, title: scoped),
            drive: drive,
            network: network,
          );
        }
        _focusAttach = pairingChanged;
        mini.addListener(pairingChanged);
        pairingChanged();
      });
    });
  }

  bool get _touchPreview => Platform.isAndroid && !NakuDevice.isTV;
  Future<bool> _canPreview() async {
    if (CinemaPlayerPreferences.read().privateMode) return false;
    if (!_touchPreview) return true;
    try {
      return await const MethodChannel('naku/device')
          .invokeMethod<bool>('canPreloadMedia')
          .timeout(const Duration(milliseconds: 150)) == true;
    } catch (_) {
      return false;
    }
  }

  Timer? _previewProbeDelay;
  CancelToken? _posterRead;
  String? _previewWork;
  bool _previewCommitted = false;
  bool _loadingPosterDetail = false;
  void _warmSelection(CinemaTitle title, bool selected, {bool open = false}) {
    if (widget.store != null ||
        !_isCatalog ||
        !(Platform.isMacOS || Platform.isAndroid)) {
      return;
    }
    if (!selected) {
      if (_previewWork == title.key) {
        _previewProbeDelay?.cancel();
        if (!_previewCommitted) {
          _previewWork = null;
          _posterRead?.cancel('离开海报');
        }
      }
      return;
    }
    if (_previewWork == title.key && open) _previewCommitted = true;
    if (_previewWork == title.key &&
        _posterRead != null &&
        !_posterRead!.isCancelled) {
      return;
    }
    _previewProbeDelay?.cancel();
    _posterRead?.cancel('已选择另一张海报');
    _posterRead = null;
    _previewWork = title.key;
    _previewCommitted = open;
    final source = _findSource(title.sourceId);
    if (source == null ||
        !source.enabled ||
        source.kind != CinemaSourceKind.maccms ||
        !source.searchable ||
        _health.cooling(source)) {
      return;
    }
    if (title.routes.isEmpty) {
      if (NakuDevice.isTV && !open) {
        _previewProbeDelay = Timer(const Duration(milliseconds: 380), () async {
          if (!mounted || _loadingPosterDetail || _previewWork != title.key ||
              _previewCommitted || CinemaPlayerPreferences.read().privateMode ||
              ModalRoute.of(context)?.isCurrent != true) return;
          _loadingPosterDetail = true;
          try {
            await _repository.warmDetail(source, title);
            if (mounted && _tvDestination == _TVDestination.home &&
                _tvSpotlight.value?.work == title.key && !_previewCommitted) {
              _tvSpotlightDetail.value = _repository.previewDetail(source, title);
            }
          } catch (_) {
            // A focus preview must not fail the foreground selection.
          } finally {
            _loadingPosterDetail = false;
          }
        });
      }
      return;
    }
    final resume = _store.historyFor(title);
    final valid = resume?.title.key == title.key;
    final route = valid ? resume!.routeIndex : 0;
    if (route < 0 || route >= title.routes.length) return;
    final index = valid
        ? resume!.episodeIndex
        : cinemaPreferredEpisode(title, route);
    final item = title.routes[route].episodes.elementAtOrNull(index);
    if (item == null ||
        (valid &&
            resume!.title.routes
                    .elementAtOrNull(route)
                    ?.episodes
                    .elementAtOrNull(index)
                    ?.url !=
                item.url) ||
        cinemaSavedAddressExpired(item.url, DateTime.now())) {
      return;
    }
    final c = CinemaPlaybackCandidate(
      title: title,
      source: source,
      routeIndex: route,
      episodeIndex: index,
    );
    final target = CinemaRouteProbeBatch.plan([c]).firstOrNull;
    if (target == null || cinemaCandidateQuality(c) >= 4) return;
    Future<void> inspect() async {
      if (!open && !await _canPreview()) return;
      if (!mounted || CinemaPlayerPreferences.read().privateMode ||
          _previewWork != title.key ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final token = _posterRead = CancelToken();
      final probe = CinemaMediaProbe.detail(
        tvStartup: true,
        preferFullHD: true,
        allowHlsVariantFallback: true,
        supportsVariant: NakuDevice.isTV
            ? CinemaTVMediaEnvironment.instance.supportsVariant
            : null,
        routingPolicy: NakuDevice.isTV
            ? CinemaMediaRoutingPolicy.configured
            : CinemaMediaRoutingPolicy.directOnly,
      );
      try {
        await probe.measureAt(
          target.url,
          target.headers,
          cancel: token,
          hls: target.hls,
          positionSeconds: valid && CinemaPlayerPreferences.read().resume
              ? cinemaResumePosition(title, resume, route, index) : 0,
          timeout: const Duration(milliseconds: 3200),
        );
      } catch (_) {
        // Opening the card remains independent of speculative work.
      } finally {
        probe.closeWhenIdle(graceful: true);
        if (identical(token, _posterRead)) _posterRead = null;
      }
    }

    if (open) {
      unawaited(inspect());
    } else {
      _previewProbeDelay = Timer(Duration(milliseconds: _touchPreview ? 35 : NakuDevice.isTV ? 420 : 280), inspect);
    }
  }

  bool get _desktopSearchActive =>
      _searching ||
      (_section == _Section.anime && _animeSearchQuery.isNotEmpty);
  int get _page => _catalog.page;
  int get _pageCount => _catalog.pageCount;

  String get _catalogViewportKey => _aggregates(_section) && !_searching
      ? 'catalog-${_section.name}-unified-${_catalog.filters.year}-${_catalog.filters.region}-${_catalog.filters.genre}'
      : 'catalog-${_section.name}-${_source?.id}-${_searching ? _catalog.activeKeyword : _categoryId}-$_page';

  String _sourceKey(CinemaSource source) => jsonEncode(source.toJson());

  bool _aggregates(_Section section) => section.kind != null;

  CinemaAggregateCatalogController _aggregateFor(_Section section) =>
      _aggregateControllers.putIfAbsent(section, () {
        final controller = CinemaAggregateCatalogController(
          repository: _repository,
          discoveryRepository: widget.catalogDiscovery,
          cache: _homeCache,
        );
        controller.addListener(() {
          final state = _catalogs[section]!;
          if (!mounted || state.searching) return;
          final snapshot = controller.snapshot;
          _changed(state, () {
            state.items = snapshot.items;
            state.loading = snapshot.loading;
            state.initialized = snapshot.initialized;
            state.error = snapshot.error;
            state.fetchedAt = snapshot.fetchedAt;
          });
          if (!snapshot.loading) {
            if (identical(state, _tvInterruptedBrowse)) {
              _tvInterruptedBrowse = null;
              if (identical(state, _catalog)) _recoverTVCatalogue();
            }
            unawaited(_preloadRatings(section));
          }
        });
        return controller;
      });

  void _changed(_CatalogState state, VoidCallback change) {
    if (!mounted) return;
    if (identical(state, _catalog)) {
      final previousViewport = _catalogViewportKey;
      setState(change);
      if (previousViewport != _catalogViewportKey) {
        // Disposing a moving ScrollPosition need not send ScrollEnd. Reset at
        // the data change that replaces its key, including async page results,
        // so enrichment cannot remain waiting on a viewport that no longer exists.
        _scrollActivity.reset();
      }
    } else {
      change();
    }
  }

  // Only repair the visible failed grid. Network churn must never reset a
  // search, interrupt the player or displace a usable cached page.
  void _recoverTVCatalogue() {
    bool visible() => mounted &&
        NakuDevice.isTV && _isCatalog && !_searching &&
        _tvDestination != _TVDestination.search &&
        _tvDestination != _TVDestination.nas &&
        _tvDestination != _TVDestination.mine &&
        _items.isEmpty && ModalRoute.of(context)?.isCurrent == true &&
        (WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
    if (!visible()) return;
    final state = _catalog;
    if (state.loading) {
      _tvInterruptedBrowse = state;
      return;
    }
    if (state.error == null || !state.initialized) return;
    final generation = state.generation;
    bool current() => visible() && identical(_catalog, state) &&
        state.generation == generation && !state.loading && state.error != null;
    _tvReconnect?.cancel();
    _tvReconnect = Timer(const Duration(milliseconds: 650), () async {
      if (!current()) return;
      final network = CinemaMediaNetwork.instance;
      if (network.tracksAndroid) {
        await network.refresh(force: true);
        if (!current()) return;
        _health.networkChanged(network.revision);
      }
      await _browse(refresh: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (NakuDevice.isTV && state == AppLifecycleState.resumed) {
      _recoverTVCatalogue();
    } else if (NakuDevice.isTV) {
      _clearTVFocus();
    }
  }

  Object? _tvTrackPreferences() => _store.extras['trackPreferences'];

  @override
  void initState() {
    super.initState();
    if (NakuDevice.isTV) CinemaMiniClient.instance.trackPreferences = _tvTrackPreferences;
    if (Platform.isMacOS || NakuDevice.isTV) WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) {
      final cast = CinemaLanCast.instance;
      if (NakuDevice.isTV) {
        _tvCastReceiver = CinemaTVCastReceiver(
          client: _nasPageCache.client,
          isActive: () =>
              mounted &&
              (WidgetsBinding.instance.lifecycleState == null ||
                  WidgetsBinding.instance.lifecycleState ==
                      AppLifecycleState.resumed),
          wakeScreensaver: () async =>
              CinemaTVApplication.maybeOf(context)?.dismissScreensaver(),
          play: (title, source, road, episode, position, preferences) {
            if (!mounted) return;
            final homeRoute = ModalRoute.of(context);
            if (homeRoute != null) {
              Navigator.of(
                context,
              ).popUntil((route) => identical(route, homeRoute));
            }
            unawaited(
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  settings: const RouteSettings(
                    name: CinemaPageTransitionsBuilder.playerRouteName,
                  ),
                  builder: (_) => Theme(
                    data: CinemaTheme.of(context),
                    child: _buildPlayerPage(
                      CinemaPlayerPage(
                        title: title,
                        source: source,
                        store: _store,
                        routeIndex: road,
                        episodeIndex: episode,
                        initialPositionSeconds: position,
                        castHandoff: true,
                        initialPlaybackPreferences: preferences,
                        // The phone has already selected this route. Open it
                        // immediately; probing first would delay LAN handoff.
                        autoSelectBestRoute: false,
                        manualRouteSelection: true,
                        qualityMode: source.id == originalCatalogSource.id
                            ? CinemaPlaybackQuality.ultraHD
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
        cast.canReceive = () => _tvCastReceiver?.canReceive == true;
        cast.onPlay = _tvCastReceiver!.receive;
      } else {
        cast.onPlay = (title, source, road, episode, position, [preferences]) async {
          if (!mounted) return;
          final homeRoute = ModalRoute.of(context);
          final accepted = homeRoute?.isCurrent == true
              ? true
              : await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text('手机发送了「${title.title}」'),
                    content: const Text('在电视上开始播放？'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        autofocus: true,
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('播放'),
                      ),
                    ],
                  ),
                );
          if (!mounted || accepted != true) return;
          if (homeRoute != null) {
            Navigator.of(
              context,
            ).popUntil((route) => identical(route, homeRoute));
          }
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: CinemaPageTransitionsBuilder.playerRouteName,
              ),
              builder: (_) => Theme(
                data: CinemaTheme.of(context),
                child: CinemaPlayerPage(
                  title: title,
                  source: source,
                  store: _store,
                  routeIndex: road,
                  episodeIndex: episode,
                  initialPositionSeconds: position,
                  castHandoff: true,
                  initialPlaybackPreferences: preferences,
                  autoSelectBestRoute: false,
                  manualRouteSelection: true,
                ),
              ),
            ),
          );
        };
      }
      cast.start();
    }

    if (NakuDevice.hasNAS && widget.store == null) {
      _nasSync = CinemaNASSync(_store);
    }
    try {
      if (!Platform.isAndroid) _animeLibrary = CinemaAnimeLibrary();
    } catch (_) {
      // A standalone widget test may have no anime storage initialized.
    }
    _section = switch (widget.initialStartup.section) {
      CinemaStartupSection.series => _Section.series,
      CinemaStartupSection.anime => _Section.anime,
      CinemaStartupSection.favorites => _Section.favorites,
      CinemaStartupSection.history => _Section.history,
      CinemaStartupSection.settings => _Section.settings,
      _ => _Section.movies,
    };
    if (_section == _Section.anime &&
        widget.initialStartup.animeTab == CinemaAnimeStartupTab.collect) {
      _section = _Section.favorites;
    }
    if ((NakuDevice.isTV || Platform.isAndroid || _usesMobileLayout) &&
        _section == _Section.anime) {
      _section = _Section.movies;
    }
    _animeOpened = _section == _Section.anime;
    if (widget.initialStartup.section == CinemaStartupSection.douban) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openDouban();
      });
    }
    CinemaSettingsHostBinding.instance.bind(
      this,
      onSources: _openSourceSettings,
      onFavorites: () => _openLibrary(false),
      onHistory: () => _openLibrary(true),
      onNASAccount: _openNAS,
      onLibraryBackup: () => _openTools(2),
      accountSync: () => _nasSync,
      onOfflinePlayback: _playOffline,
      enabledSourceCount: () => _store.enabledSources
          .where((source) => source.kind == CinemaSourceKind.maccms)
          .length,
      sourceCount: () => _store.sources
          .where((source) => source.kind == CinemaSourceKind.maccms)
          .length,
    );
    _store.addListener(_onStoreChanged);
    _navigationPreferences.addListener(_onNavigationChanged);
    _health.addListener(_onHealthChanged);

    _ratings.changes.addListener(_onRatingsChanged);
    _scrollActivity.addListener(_onScrollActivityChanged);
    if (widget.enableWatchTogether) {
      _together.onFollowRequested = _followPeer;
      _togetherNotices = _together.notices.listen((message) {
        if (mounted) _toast(message);
      });
      unawaited(_initializeTogether());
    }
    unawaited(_readApplicationVersion());
    unawaited(_initialize());
    if (NakuDevice.isTV) {
      final available = widget.tvNetworkAvailable ?? (Platform.isAndroid
          ? Connectivity().onConnectivityChanged
              .where((events) => events.any((v) => v != ConnectivityResult.none))
              .map<void>((_) {})
          : null);
      _tvNetworkEvents = available?.listen(
        (_) => _recoverTVCatalogue(),
        onError: (Object _) {}, // Resume and the remote retry remain available.
      );
      unawaited(_restoreTVSession());
      _tvSessionTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) {
          if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
              ModalRoute.of(context)?.isCurrent == true) {
            unawaited(_refreshTVSession());
          }
        },
      );
    }
  }

  Future<CinemaTitle> _enrichBoardCard(CinemaTitle anchor, {String releaseYear = ''}) async {
    DoubanSubjectDetails? metadata;
    try {
      metadata = await _ratings.loadDoubanDetails(anchor)
          .timeout(Duration(milliseconds: Platform.isMacOS ? 1500 : 5000));
    } on Exception {
      // Ratings, reviews and recommendations can lag the subject response.
      metadata = _ratings.cachedSubjectForPlayback(anchor.doubanId);
    }
    return cinemaEnrichPublicWork(anchor, metadata, releaseYear: releaseYear);
  }

  Future<void> _openDouban() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: DoubanPage.routeName),
        builder: (_) => DoubanPage(
          repository: widget.catalogDiscovery,
          session: _doubanSession,
          themeCatalog: widget.doubanThemeCatalog,
          onSelect: (title) async {
            var anchor = CinemaDiscoveryTitle(
              id: title.id,
              title: title.title,
              originalTitle: title.originalTitle,
              year: title.year,
              aliases: title.aliases,
              poster: title.poster,
              kind: title.kind.apiType,
              actors: title.actors.join(' / '),
              genres: title.genres.join(' / '),
              area: title.regions.join(' / '),
              score: title.score,
              identityVerified: true,
            ).metadata;
            if (NakuDevice.isTV) {
              // TV resolves live sources and artwork inside its detail route.
              // Keep the official card as the identity for cloud lookups.
              await _openTitle(
                anchor,
                keepBrowseRoute: true,
                resourceCard: anchor,
              );
              return;
            }
            anchor = await _enrichBoardCard(anchor, releaseYear: title.releaseYear);
            if (mounted) await _openTitle(anchor, keepBrowseRoute: true);
          },
        ),
      ),
    );
    if (mounted && _isCatalog && !_catalog.initialized && !_catalog.loading) {
      await _browse();
    }
  }

  void _openLibrary(bool history) {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null) {
      Navigator.of(context).popUntil((candidate) => candidate == route);
    }
    unawaited(_selectSection(history ? _Section.history : _Section.favorites));
  }

  void _openSourceSettings() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null) {
      Navigator.of(context).popUntil((candidate) => candidate == route);
    }
    setState(() {
      _section = _Section.settings;
      _showSourceManager = true;
    });
  }

  Future<void> _readApplicationVersion() async {
    var display = '版本信息暂不可用';
    try {
      final package = await PackageInfo.fromPlatform();
      final version = package.version.trim();
      final build = package.buildNumber.trim();
      if (version.isNotEmpty) {
        display = build.isEmpty ? version : '$version+$build';
      }
    } catch (_) {
      // Display an unavailable state rather than a stale hard-coded release.
    }
    if (mounted) setState(() => _applicationVersion = display);
  }

  String get _scoreProvider => _scoreProviders[_section] ?? '豆瓣';

  String _ratingSortFingerprint() {
    final view = _catalogView;
    return jsonEncode([
      _section.name,
      _scoreProvider,
      _catalogViewportKey,
      _catalog.filters.year,
      _catalog.filters.region,
      _catalog.filters.genre,
      // Use the filtered, grouped representatives that the wall actually sorts.
      // Keep all scores, including changes that preserve the current order.
      for (final title in view.representatives)
        [title.key, _ratings.scoreFor(title, _scoreProvider)],
      if (_searching && !NakuDevice.unifiedCinema)
        [
          for (final title in _visibleDiscoveryTitles(_catalog, _section))
            [
              title.metadata.key,
              _ratings.scoreFor(title.metadata, _scoreProvider),
            ],
        ],
    ]);
  }

  void _onRatingsChanged() {
    if (_scrollActivity.value) {
      _ratingsChangedWhileScrolling = true;
      return;
    }
    if (!mounted ||
        !_showsCatalogSort ||
        _currentCatalogSort != CinemaCatalogSort.rating) {
      _ratingRevision++;
      return;
    }
    _ratingRefresh ??= Timer(const Duration(milliseconds: 350), () {
      _ratingRefresh = null;
      if (mounted &&
          _showsCatalogSort &&
          _currentCatalogSort == CinemaCatalogSort.rating) {
        final fingerprint = _ratingSortFingerprint();
        if (fingerprint == _displayedRatingFingerprint) return;
        _displayedRatingFingerprint = fingerprint;
        setState(() => _ratingRevision++);
      } else {
        // Another destination/provider can reuse its view later. Preserve cache
        // invalidation without rebuilding the inactive rating catalogue.
        _ratingRevision++;
      }
    });
  }

  void _onScrollActivityChanged() {
    if (_scrollActivity.value) {
      if (_ratingRefresh != null) {
        _ratingsChangedWhileScrolling = true;
        _ratingRefresh?.cancel();
        _ratingRefresh = null;
      }
    } else if (_ratingsChangedWhileScrolling) {
      _ratingsChangedWhileScrolling = false;
      _onRatingsChanged();
    }
  }

  Future<void> _preloadRatings(_Section section) async {
    final state = _catalogs[section]!;
    if (state.recalling) return;
    if (!mounted ||
        state.loading ||
        _catalogSort[section] != CinemaCatalogSort.rating ||
        _ratingPreloads.contains(section)) {
      return;
    }
    final provider = _scoreProviders[section] ?? '豆瓣';
    final works = state.searching && NakuDevice.unifiedCinema
        ? _viewFor(section).representatives
        : [
            ...groupCinemaTitles(
              state.items.where(state.filters.matches).toList(),
            ).map((group) => group.catalogTitle),
            if (state.searching)
              ..._visibleDiscoveryTitles(
                state,
                section,
              ).map((title) => title.metadata),
          ];
    int priority(CinemaTitle title) {
      final directId = switch (provider) {
        'IMDb' => title.imdbId,
        '烂番茄' => title.rottenTomatoesId,
        _ => title.doubanId,
      };
      if (directId.isNotEmpty) return 0;
      return title.doubanId.isNotEmpty ? 1 : 2;
    }

    // Start exact IDs first; a slow name lookup must not occupy both sort
    // workers while straightforward provider requests remain undispatched.
    final titles = [
      for (var tier = 0; tier <= 2; tier++)
        ...works.where((title) => priority(title) == tier),
    ];
    final generation = state.generation;
    final fingerprint = jsonEncode([
      generation,
      provider,
      for (final title in titles)
        [
          title.key,
          title.title,
          title.year,
          title.doubanId,
          title.imdbId,
          title.rottenTomatoesId,
          title.sourceDoubanScore,
        ],
    ]);
    if (_ratingLoadedContexts[(section, provider)] == fingerprint) return;
    _ratingPreloads.add(section);
    if (_section == section) setState(() {});
    bool current() =>
        mounted &&
        state.generation == generation &&
        _catalogSort[section] == CinemaCatalogSort.rating &&
        (_scoreProviders[section] ?? '豆瓣') == provider;
    var next = 0;
    Future<void> worker() async {
      while (current() && next < titles.length) {
        await _scrollActivity.whenIdle;
        // Another worker can claim the final item while both await idle.
        if (!current() || next >= titles.length) return;
        final title = titles[next++];
        try {
          await _ratings.loadForProvider(
            title,
            provider,
            isCurrent: current,
            resolveTitle: _ratingTitles.resolve,
          );
        } catch (_) {
          // A failed provider remains unscored; other works can still resolve.
        }
      }
    }

    try {
      await Future.wait([worker(), worker()]);
      if (current() && next >= titles.length) {
        _ratingLoadedContexts[(section, provider)] = fingerprint;
      }
    } finally {
      _ratingPreloads.remove(section);
      if (mounted) {
        if (_section == section) setState(() {});
        // A catalogue refresh or load-more may have arrived during this batch.
        unawaited(_preloadRatings(section));
      }
    }
  }

  Future<void> _initializeTogether() async {
    try {
      await _together.initialize();
    } catch (_) {
      if (mounted) _toast('NAS 配对设置暂时无法读取，请稍后重试。');
    }
  }

  Future<bool> _followPeer(CinemaPeerActivity peer) async {
    final media = peer.media;
    if (media == null) return false;
    final room = _together.roomName;
    final endpoint = _together.endpoint;
    bool current() =>
        mounted &&
        _together.isPaired &&
        _together.isCurrentFollow(peer) &&
        _together.roomName == room &&
        _together.endpoint == endpoint &&
        _together.peers.any(
          (p) =>
              p.username == peer.username &&
              p.media?.identity == media.identity,
        );
    await _store.load();
    if (media.animeId != null) {
      final args = await resolveCinemaAnimeInvitation(
        media: media,
        plugins: inject<PluginsController>().pluginList,
        isCurrent: current,
      );
      if (!mounted || !current()) return false;
      if (args == null) {
        _toast('动漫规则未找到对应作品和集数，请在动漫中检查规则');
        return false;
      }
      context.pushNamed('/video/', arguments: args);
      return true;
    }
    final nasCandidate = _together.isNASPaired
        ? await resolveCinemaNASPeerPlayback(
            media: media,
            namespace: _together.nasNamespace,
            isCurrent: current,
          )
        : null;
    if (!current()) return false;
    final candidate =
        nasCandidate ??
        await resolveCinemaPeerPlayback(
          media: media,
          sources: _activeSources,
          repository: _repository,
          isCurrent: current,
        );
    if (!current()) return false;
    if (candidate == null) {
      _toast('当前启用的片源未找到对方正在看的同一作品和集数，可启用其他片源后重试。');
      return false;
    }
    _playTitle(
      candidate.title,
      candidate.source,
      candidate.routeIndex,
      candidate.episodeIndex,
      [candidate.title],
    );
    return true;
  }

  void _playOffline(DownloadRecord record, DownloadEpisode episode) {
    try {
      final downloads = inject<DownloadController>();
      final playback = CinemaOfflinePlayback.fromRecord(
        record,
        episode,
        (entry) => downloads.getLocalVideoPath(
          record.bangumiId,
          record.pluginName,
          entry.episodeNumber,
        ),
      );
      if (playback == null) {
        _toast('本地文件不存在，请重新下载');
        return;
      }
      _playTitle(
        playback.title,
        playback.source,
        0,
        playback.episodeIndex,
        [],
        offlinePaths: playback.paths,
      );
    } catch (_) {
      _toast('下载记录暂时无法打开，请重新下载');
    }
  }

  void _playTitle(
    CinemaTitle detail,
    CinemaSource source,
    int road,
    int episode,
    List<CinemaTitle> variants, {
    bool keepBrowseRoute = false,
    bool manualRouteSelection = false,
    bool? autoSelectBestRoute,
    CinemaPlaybackQuality? qualityMode,
    Map<String, String>? offlinePaths,
    int? initialPositionSeconds,
    CinemaHistory? resumeHistory,
    CinemaMediaProbeResult? measuredQuality,
    CinemaProbeHandoff? probeHandoff,
    OriginalSelection? initialOriginal,
    OriginalLookup? initialOriginalLookup,
    CinemaShowPlaylist? showPlaylist,
  }) {
    final defaultQuality = (NakuDevice.isTV ||
                (widget.originalSearch ?? CinemaOriginalSearch.instance).quarkPlaybackOnly) &&
            offlinePaths == null &&
            (initialPositionSeconds ?? 0) > 0 &&
            cinemaResumesOriginal(detail, resumeHistory, road, episode)
        ? CinemaPlaybackQuality.ultraHD
        : CinemaPlaybackQuality.fullHD;
    CinemaTVStartup? startup;
    var tvHistoryDrive = false;
    if ((Platform.isAndroid || Platform.isMacOS) && widget.store == null &&
        resumeHistory != null && (initialPositionSeconds ?? 0) > 0 &&
        (qualityMode ?? defaultQuality) == CinemaPlaybackQuality.fullHD &&
        offlinePaths == null && !manualRouteSelection &&
        autoSelectBestRoute != false && initialOriginal == null &&
        source.id != originalCatalogSource.id && source.kind == CinemaSourceKind.maccms) {
      final prefs = CinemaPlayerPreferences.read();
      final anchor = CinemaPlaybackCandidate(title: detail, source: source,
          routeIndex: road, episodeIndex: episode);
      if (!prefs.privateMode && prefs.resume && CinemaTVStartup.eligible(anchor)) {
        final focused = _tvStartup;
        final position = initialPositionSeconds!;
        if (focused != null && focused.matches(anchor, position, _store.sources)) {
          startup = focused;
          _tvStartup = null;
        } else {
          // A quick OK beats the focus debounce. Start I/O before route layout.
          startup = CinemaTVStartup(
            anchor: anchor, offset: position, sources: _store.sources,
            variants: resumeHistory.variants, repository: _repository,
          );
          unawaited(startup.start());
        }
        // The short segment cache may have expired while a paired Mini
        // query is still running. Transfer the latter independently.
        final drive = _regularDrive;
        if (NakuDevice.isTV && drive != null && initialOriginalLookup == null &&
            focused != null && focused.anchor.key == anchor.key &&
            identical(focused.anchor.source, source) && focused.offset == position) {
          initialOriginalLookup = drive.take(
            title: detail,
            episode: cinemaEpisodeLookupLabel(anchor.episode, title: detail),
            drive: CinemaMiniClient.instance.cloud(_store.extras['miniPlaybackMode']),
          );
          tvHistoryDrive = initialOriginalLookup != null;
          if (tvHistoryDrive) _regularDrive = null;
          debugPrint('NAKU-TV startup historyMini=$tvHistoryDrive');
        }
        debugPrint('NAKU-TV startup press focused=${identical(startup, focused)}');
      }
    }
    if (NakuDevice.isTV && offlinePaths == null && !manualRouteSelection &&
        autoSelectBestRoute != false && initialOriginal == null && initialOriginalLookup == null &&
        (qualityMode ?? defaultQuality) == CinemaPlaybackQuality.ultraHD &&
        (initialPositionSeconds ?? 0) > 0 && resumeHistory != null &&
        _focusDrive != null && _tvFocusTitle == detail.key &&
        _focusOffset == initialPositionSeconds && !CinemaPlayerPreferences.read().privateMode) {
      final item = detail.routes.elementAtOrNull(road)?.episodes.elementAtOrNull(episode);
      if (item != null && _focusEpisode == cinemaEpisodeLookupLabel(item, title: detail)) {
        initialOriginalLookup = _focusDrive;
        _focusDrive?.removeListener(_driveCandidate);
        _focusDrive?.handoffTVCloud();
        _focusDrive = null;
      }
    }
    _clearTVFocus();
    if (NakuDevice.isTV && offlinePaths == null && initialOriginal != null &&
        initialOriginalLookup?.tvCloudSelection?.edition.online?.miniTicket ==
            initialOriginal.edition.online?.miniTicket &&
        initialOriginal.edition.online?.miniTicket != null &&
        CinemaMiniClient.instance.enabled(_store.extras['miniPlaybackMode']) &&
        CinemaMiniClient.instance.outputMode(0, _store.extras['miniPlaybackMode']) == 'direct') {
      CinemaMiniClient.instance.preparePlayback(
        initialOriginal, Duration(seconds: initialPositionSeconds ?? 0),
      );
    }
    unawaited(
      Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: CinemaPageTransitionsBuilder.playerRouteName,
              ),
              builder: (context) => Theme(
                data: CinemaTheme.of(context),
                child: _buildPlayerPage(
                  CinemaPlayerPage(
                    title: detail,
                    source: source,
                    offlinePaths: offlinePaths,
                    manualRouteSelection: manualRouteSelection,
                    autoSelectBestRoute: autoSelectBestRoute,
                    qualityMode:
                        qualityMode ??
                        (!manualRouteSelection &&
                                source.kind == CinemaSourceKind.maccms &&
                                initialOriginal == null
                            ? defaultQuality
                            : null),
                    measuredQuality: measuredQuality,
                    probeHandoff: probeHandoff,
                    tvStartup: startup,
                    tvHistoryDrive: tvHistoryDrive,
                    initialOriginal: initialOriginal,
                    initialOriginalLookup: initialOriginalLookup,
                    showPlaylist: showPlaylist,
                    originalEngine: widget.originalEngine,
                    originalSearch: widget.originalSearch,
                    initialPositionSeconds: initialPositionSeconds,
                    resumeHistory: resumeHistory,
                    watchTogether: widget.enableWatchTogether
                        ? _together
                        : null,
                    store: _store,
                    variants: [
                      ...variants,
                      ...?resumeHistory?.variants,
                      if (resumeHistory != null && offlinePaths == null)
                        ...?_resources
                            .peek(resumeHistory.title, _activeSources)
                            ?.variants,
                    ],
                    repository: _repository,
                    ratingsRepository: _ratings,
                    onRecommendationSelected: (recommendation) async {
                      if (!mounted) return;
                      if (keepBrowseRoute) {
                        await _openDoubanRecommendation(recommendation);
                        return;
                      }
                      await _selectSection(
                        _sectionForCategory(detail.category),
                      );
                      if (!mounted) return;
                      _search.text = recommendation.title;
                      unawaited(_runSearch());
                    },
                    routeIndex: road,
                    episodeIndex: episode,
                  ),
                ),
              ),
            ),
          )
          .then((_) {
            if (mounted) setState(() {});
          }),
    );
  }

  Widget _buildPlayerPage(CinemaPlayerPage page) =>
      widget.playerPageBuilder?.call(page) ?? page;

  void _onHealthChanged() {
    if (mounted && _section == _Section.settings && _showSourceManager) {
      setState(() {});
    }
  }

  Future<void> _openNAS() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Theme(
          data: CinemaTheme.of(context),
          child: CinemaNASPage(
            cache: _nasPageCache,
            store: _store,
            sync: _nasSync,
            onSyncSettings: () => context.pushNamed('/settings/sync'),
            onRecommendationSelected: (recommendation) =>
                unawaited(_openDoubanRecommendation(recommendation)),
          ),
        ),
      ),
    );
  }

  void _openHomeDisplay() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CinemaHomeDisplayPage(
          client: _nasPageCache.client,
          onOpenNAS: _openNAS,
        ),
      ),
    );
  }

  void _openMoyu() => _moyuSession.show();

  static const _sharedSources = MethodChannel('naku/shared-sources');
  bool _openingSources = false;
  Future<void> _takeSources() async {
    if (!mounted || _openingSources) return;
    _openingSources = true;
    try {
      final raw = await _sharedSources.invokeMethod<String>('take');
      if (raw == null || !mounted) return;
      final uri = Uri.tryParse(raw);
      final url = uri != null && ['http', 'https'].contains(uri.scheme);
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('预览分享的片源？'),
          content: Text(url ? uri.host : '读取清单与其中的订阅网址'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('预览'),
            ),
          ],
        ),
      );
      if (accepted == true && mounted) _openTools(0, raw);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    } finally {
      _openingSources = false;
    }
  }

  void _openTools([int tab = 0, String? received]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Theme(
          data: CinemaTheme.of(context),
          child: CinemaToolsSettingsPage(
            store: _store,
            initialTab: tab,
            received: received,
          ),
        ),
      ),
    );
  }

  void _onStoreChanged() {
    if (!mounted) return;
    // A progress save does not change source objects. Avoid serialising
    // every request rule and header on the UI thread for each notification.
    final sources = _store.sources;
    final configuration = listEquals(sources, _sourceSnapshot)
        ? _sourceConfiguration
        : jsonEncode(sources.map((s) => s.toJson()).toList());
    _sourceSnapshot = sources;
    final sourcesChanged = configuration != _sourceConfiguration;
    if (sourcesChanged) {
      _sourceConfiguration = configuration;
      for (final controller in _aggregateControllers.values) {
        controller.dispose();
      }
      _aggregateControllers.clear();
      _knownCategories.clear();
      _repository.invalidateBrowseCache();
      for (final state in _catalogs.values) {
        state.generation++;
        state.initialized = false;
        state.loading = false;
        state.items = [];
        state.categories = [];
        state.categoryId = null;
      }
    }
    var refreshedRecall = false;
    for (final state in _catalogs.values) {
      if (!state.recalling) continue;
      final refreshed = _recalledTitles(state.historyQuery!);
      if (!listEquals(refreshed, state.items)) {
        state.items = refreshed;
        refreshedRecall = true;
      }
    }
    // Progress saves every few seconds should not rebuild an offscreen poster grid.
    if (sourcesChanged || !_isCatalog || refreshedRecall) setState(() {});
    if (sourcesChanged && _isCatalog && !_searching) unawaited(_browse());
  }

  void _onNavigationChanged() {
    if (mounted) setState(() {});
  }

  // Explicit anime startup/deep links keep a selected destination while that
  // page is open, without changing the device's saved navigation preference.
  bool get _showVariety =>
      NakuDevice.isTV ||
      _usesMobileLayout ||
      Platform.isAndroid ||
      Platform.isMacOS;

  Iterable<_Section> get _visibleSections => _Section.values.where(
    (s) =>
        (s != _Section.variety || _showVariety) &&
        (s != _Section.anime || _showAnimeDestination),
  );

  _Section _sectionForCategory(String name) =>
      _showVariety && cinemaVarietyCategory(name)
      ? _Section.variety
      : _matchesCategory(name, _Section.series)
      ? _Section.series
      : _Section.movies;

  bool get _showAnimeDestination =>
      !NakuDevice.isTV &&
      !Platform.isAndroid &&
      !_usesMobileLayout &&
      (_navigationPreferences.showAnime || _section == _Section.anime);

  Future<void> _initialize() async {
    try {
      await _store.load();
      await Future.wait([
        if (_homeCache != null) _homeCache.load(),
        if (_homeCache != null) _ratings.restore(),
      ]);
      if (widget.store == null) {
        if (NakuDevice.hasNAS) {
          _nasSync ??= CinemaNASSync(_store);
          unawaited(_nasSync!.start());
        }
        await _health.load();
        final prefs = _store.extras['mediaCache'];
        if (prefs is Map) {
          await CinemaMediaCache.instance.configure(
            CinemaCachePreferences.parse(prefs),
          );
        }
        await CinemaMediaCache.instance.bindHistory(_store);
        unawaited(CinemaSourceSubscriptions(_store).refresh(automatic: true));
        if (mounted && Platform.isAndroid && !NakuDevice.isTV) {
          _sharedSources.setMethodCallHandler((call) async {
            if (call.method == 'pending') await _takeSources();
          });
          unawaited(_takeSources());
        }
      }

      _sourceSnapshot = _store.sources;
      _sourceConfiguration = jsonEncode(
        _sourceSnapshot.map((s) => s.toJson()).toList(),
      );
      if (!mounted) return;
      setState(() {});
      if (widget.initialStartup.section != CinemaStartupSection.douban) {
        await _browse();
      }
    } catch (e) {
      if (mounted) {
        if (_isCatalog) {
          setState(() {
            _catalog.error = '$e';
            _catalog.loading = false;
          });
        } else {
          _toast('资料加载失败，请重试');
        }
      }
    }
  }

  @override
  void dispose() {
    if (NakuDevice.isTV &&
        CinemaMiniClient.instance.trackPreferences == _tvTrackPreferences) {
      CinemaMiniClient.instance.trackPreferences = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _tvReconnect?.cancel();
    unawaited(_tvNetworkEvents?.cancel());
    _previewProbeDelay?.cancel();
    _posterRead?.cancel('已离开片库');
    _clearTVFocus();
    if (widget.store == null && Platform.isAndroid && !NakuDevice.isTV) {
      _sharedSources.setMethodCallHandler(null);
    }
    _tvNASCards?.dispose();
    _tvSessionTimer?.cancel();
    _previewTimer?.cancel();
    _tvQuery.dispose();
    _tvSearchFocus.dispose();
    _tvVoiceFocus.dispose();
    _tvSearchTab.dispose();
    _tvSubmitFocus.dispose();
    _tvSearchResultsNav.dispose();
    _tvSpotlight.dispose();
    _tvSpotlightDetail.dispose();
    _tvHomeFocus.dispose();
    _tvFavoritesFocus.dispose();
    _tvHistoryFocus.dispose();
    _sectionSwipe.dispose();
    _moyuSession.dispose();
    _resources.dispose();
    if (Platform.isAndroid) unawaited(CinemaLanCast.instance.stop());
    _nasSync?.dispose();
    _animeLibrary?.dispose();
    CinemaSettingsHostBinding.instance.unbind(this);
    _ratings.changes.removeListener(_onRatingsChanged);
    _ratingRefresh?.cancel();
    _scrollActivity.removeListener(_onScrollActivityChanged);
    _scrollActivity.dispose();
    _ratingTitles.dispose();
    for (final controller in _aggregateControllers.values) {
      controller.dispose();
    }
    for (final state in _catalogs.values) {
      state.generation++;
      state.discoveryCancel?.cancel();
      state.search.dispose();
    }
    unawaited(_togetherNotices?.cancel());
    if (widget.enableWatchTogether &&
        _together.onFollowRequested == _followPeer) {
      _together.onFollowRequested = null;
    }
    _store.removeListener(_onStoreChanged);
    _navigationPreferences.removeListener(_onNavigationChanged);
    _health.removeListener(_onHealthChanged);

    unawaited(_health.flush());
    unawaited(_store.flush());
    if (widget.store == null) _store.dispose();
    super.dispose();
  }

  String _sectionLabel(_Section section) => switch (section) {
    _Section.movies => '电影',
    _Section.series => '剧集',
    _Section.variety => '综艺',
    _Section.anime => '动漫',
    _Section.favorites => '我的收藏',
    _Section.history => '继续观看',
    _Section.settings => _showSourceManager ? '片源管理' : '设置',
  };

  String get _heading => _sectionLabel(_section);

  bool get _isCatalog => _section.kind != null;

  bool get _showsCatalogSort => _section.kind != null;

  CinemaCatalogSort get _currentCatalogSort =>
      _catalogSort[_section] ?? CinemaCatalogSort.latest;

  bool get _showsFeedPopularity =>
      !_searching && (_section != _Section.variety || _catalog.filters.isEmpty);

  String get _catalogSortExplanation {
    if (_searching &&
        NakuDevice.unifiedCinema &&
        _currentCatalogSort != CinemaCatalogSort.rating) {
      return '按片名和别名的匹配程度排列，同一剧集按季序展示。';
    }
    if (_currentCatalogSort == CinemaCatalogSort.popular &&
        _showsFeedPopularity) {
      return '按豆瓣近期热门顺序展示，打开详情可检测画质。';
    }
    if (_currentCatalogSort == CinemaCatalogSort.rating) {
      final works = [
        ..._catalogView.representatives,
        if (_searching && !NakuDevice.unifiedCinema)
          ..._visibleDiscoveryTitles(
            _catalog,
            _section,
          ).map((title) => title.metadata),
      ];
      final available = works
          .where((title) => _ratings.scoreFor(title, _scoreProvider) != null)
          .length;
      final loading = _ratingPreloads.contains(_section) ? ' · 后台补充评分中' : '';
      final scope = !_searching
          ? ''
          : NakuDevice.unifiedCinema
          ? ' · 优先片名相关性，同系列按季序'
          : _catalog.discovery.titles.isNotEmpty
          ? '；片源结果与相关作品分别排序'
          : '';
      return '已加载 $available/${works.length} 部有$_scoreProvider评分，缺失项排后$loading$scope';
    }
    if (_items.isEmpty) return _loading ? '正在汇总片源。' : '暂无片源作品可排序。';
    final popular = _currentCatalogSort == CinemaCatalogSort.popular;
    final available = _items
        .where(
          (item) =>
              popular ? item.sourceHits != null : item.sourceUpdatedAt != null,
        )
        .length;
    final metric = popular ? '热度' : '更新时间';
    if (available == 0) return '片源未提供可用$metric，保留目录顺序。';
    final scope = available < _items.length
        ? '已加载 $available/${_items.length} 项有$metric，缺失项排后。'
        : '';
    return popular
        ? '$scope按片源提供的数值排序，不代表真实播放量或外部榜单。'
        : '$scope按片源更新时间排序，不是影片上映时间。';
  }

  bool _matchesCategory(String name, [_Section? section]) {
    return switch (section ?? _section) {
      _Section.movies => RegExp(
        '电影|动作片|喜剧片|爱情片|科幻片|恐怖片|剧情片|战争片|纪录片|记录片|悬疑片|动画片|犯罪片|奇幻片|冒险片|惊悚片',
      ).hasMatch(name),
      _Section.series => RegExp(
        '电视剧|连续剧|大陆剧|国产剧|欧美剧|美国剧|英国剧|美剧|日剧|韩剧|日本剧|韩国剧|香港剧|港澳剧|台湾剧|海外剧|泰国剧|泰剧|Netflix自制剧|短剧',
      ).hasMatch(name),
      _Section.variety => cinemaVarietyCategory(name),
      _Section.anime => RegExp('动漫|动画').hasMatch(name),
      _ => true,
    };
  }

  bool _ordinaryCategory(String name) => cinemaOrdinaryCategory(name);

  bool _unifiedSearchSection(_Section section) =>
      (((NakuDevice.unifiedCinema || Platform.isWindows || _usesMobileLayout) &&
              !NakuDevice.isTV) ||
          (NakuDevice.isTV && _tvDestination == _TVDestination.search)) &&
      _aggregates(section);

  bool _searchCategoryMatches(String name, _Section section) =>
      _unifiedSearchSection(section)
      ? _ordinaryCategory(name)
      : _matchesCategory(name, section);

  bool _sameDiscoveryKind(CinemaTitle item, CinemaDiscoveryTitle title) {
    if (title.kind.isEmpty) return true;
    return title.kind == 'tv'
        ? _matchesCategory(item.category, _Section.series)
        : _matchesCategory(item.category, _Section.movies);
  }

  List<CinemaCategory> get _visibleCategories =>
      _categoryChoices(_categories, _section);

  List<CinemaCategory> _categoryChoices(
    List<CinemaCategory> categories,
    _Section section,
  ) {
    final roots = categories
        .where((c) => _matchesCategory(c.name, section))
        .map((c) => c.id)
        .toSet();
    final matches = categories
        .where(
          (c) =>
              _ordinaryCategory(c.name) &&
              (roots.contains(c.id) || roots.contains(c.parentId)),
        )
        .toList();
    final leaves = matches
        .where(
          (c) => !['电影', '电影片', '电视剧', '连续剧', '动漫', '动漫片'].contains(c.name),
        )
        .toList();
    return leaves.isEmpty ? matches : leaves;
  }

  CinemaSource? _findSource(String id) {
    if (id == cinemaNASSource.id) return cinemaNASSource;
    if (id == cinemaDirectSource.id) return cinemaDirectSource;
    for (final source in _store.sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  Future<void> _selectSection(_Section value, {bool browse = true}) async {
    _sectionSwipe.value = 0;
    if (value == _Section.favorites || value == _Section.history) {
      unawaited(_nasSync?.refresh());
    }
    if (value == _section && !_showSourceManager) {
      if (_searching ||
          (value == _Section.anime && _animeSearchQuery.isNotEmpty)) {
        await _exitSearch();
      }
      return;
    }
    ++_sectionRevision;
    _scrollActivity.reset();
    setState(() {
      _section = value;
      if (value == _Section.anime) _animeOpened = true;
      _showSourceManager = false;
    });
    final state = _catalog;
    if (!browse || !_isCatalog || state.loading) return;
    if (!state.initialized) {
      await _browse();
    } else if (!state.searching &&
        state.fetchedAt != null &&
        DateTime.now().difference(state.fetchedAt!) >
            const Duration(minutes: 5)) {
      // Refresh stale catalogues in place; the visible cards remain available.
      await _browse(page: state.page);
    }
  }

  String? _preferredCategory(_CatalogState state, _Section section) {
    final names = switch (section) {
      _Section.movies => ['剧情片', '科幻片', '动作片'],
      _Section.variety => ['大陆综艺', '港台综艺', '日韩综艺', '欧美综艺'],
      _Section.series => ['欧美剧', '美国剧', '国产剧', '大陆剧', '日剧'],
      _ => ['日韩动漫', '日本动漫', '国产动漫'],
    };
    for (final name in names) {
      final match = state.categories.where((c) => c.name == name).firstOrNull;
      if (match != null) return match.id;
    }
    return _categoryChoices(state.categories, section).firstOrNull?.id;
  }

  Future<void> _browse({
    int page = 1,
    bool refresh = false,
    bool append = false,
  }) async {
    if (!_isCatalog) return;
    final state = _catalog;
    final section = _section;
    final generation = ++state.generation;
    state.discoveryCancel?.cancel();
    if (_aggregates(section)) {
      _changed(state, () {
        state.searching = false;
        state.source = null;
        state.categories = [];
        state.categoryId = null;
      });
      await _aggregateFor(section).load(
        sources: _activeSources,
        kind: section.kind!,
        filters: state.filters,
        sort: _catalogSort[section] ?? CinemaCatalogSort.latest,
        refresh: refresh,
      );
      return;
    }
    final choices = _activeSources
        .where((s) => s.kind == CinemaSourceKind.maccms)
        .toList();
    if (choices.isEmpty) {
      _changed(state, () {
        state.loading = false;
        state.items = [];
        state.source = null;
        state.error = '还没有启用的影视接口。请到片源管理添加或启用一个接口。';
      });
      return;
    }
    final source =
        choices.where((s) => s.id == state.source?.id).firstOrNull ??
        choices.first;
    if (refresh) _repository.invalidateBrowseCache(source: source);
    final sourceKey = _sourceKey(source);
    _changed(state, () {
      state.source = source;
      state.loading = true;
      state.error = null;
      state.searching = false;
      state.categories = _knownCategories[sourceKey] ?? state.categories;
      state.categoryId ??= _preferredCategory(state, section);
      if (state.itemsContext != '$sourceKey|${state.categoryId}') {
        state.items = [];
        state.page = page;
        state.pageCount = 1;
      }
    });
    try {
      var result = await _repository.browse(
        source,
        categoryId: state.categoryId,
        page: page,
      );
      if (!mounted || generation != state.generation) return;
      if (result.categories.isNotEmpty) {
        state.categories = result.categories;
        _knownCategories[sourceKey] = result.categories;
      }
      if (state.categoryId == null) {
        _changed(
          state,
          () => state.categoryId = _preferredCategory(state, section),
        );
        if (state.categoryId != null) {
          result = await _repository.browse(
            source,
            categoryId: state.categoryId,
            page: page,
          );
          if (!mounted || generation != state.generation) return;
        }
      }
      _changed(state, () {
        final existing = append ? state.items : <CinemaTitle>[];
        final keys = existing.map((t) => t.key).toSet();
        state.items = [
          ...existing,
          ...result.items.where(
            (t) => _ordinaryCategory(t.category) && keys.add(t.key),
          ),
        ];
        state.itemsContext = '$sourceKey|${state.categoryId}';
        state.page = result.page;
        state.pageCount = result.pageCount;
        state.loading = false;
        state.initialized = true;
        state.fetchedAt = DateTime.now();
      });
    } catch (e) {
      if (mounted && generation == state.generation) {
        _changed(state, () {
          state.error = '$e';
          state.loading = false;
        });
      }
    }
  }

  List<CinemaTitle> _recalledTitles(CinemaHistoryQuery recall) => recall
      .matches(_store.history)
      .map((record) => record.title)
      .where((title) => _ordinaryCategory(title.category))
      .toList();

  bool _showHistorySearch(_CatalogState state, String keyword) {
    final recall = CinemaHistoryQuery.parse(keyword);
    if (recall == null) return false;
    if (!state.searching) state.browseSnapshot = _BrowseSnapshot(state);
    state.discoveryCancel?.cancel();
    final titles = _recalledTitles(recall);
    _changed(state, () {
      state.generation++;
      state.searching = true;
      state.historyQuery = recall;
      state.activeKeyword = keyword;
      state.filters = const CinemaFilters();
      state.items = titles;
      state.itemsContext = null;
      state.loading = false;
      state.error = null;
      state.discovery = const CinemaSearchDiscovery();
      state.discoveryLoading = false;
      state.discoveryMessage = '';
      state.sourceStatus.clear();
      state.searchPages.clear();
      state.searchMore.clear();
    });
    return true;
  }

  Timer? _previewTimer;
  void _previewSearch(TextEditingController field) {
    _previewTimer?.cancel();
    if (!_isCatalog ||
        field.value.composing.isValid && !field.value.composing.isCollapsed)
      return;
    final query = field.text.trim(), state = _catalog, section = _section;
    if (Platform.isMacOS && cinemaArchiveItem(query) != null) return;
    if (query.isEmpty || query == state.activeKeyword) return;
    _previewTimer = Timer(const Duration(milliseconds: 60), () {
      if (!mounted ||
          !identical(state, _catalog) ||
          field.text.trim() != query ||
          query == state.activeKeyword)
        return;
      if (_showHistorySearch(state, query)) return;
      final localQuery = CinemaLocalQuery(query);
      final pool = <CinemaTitle>[
        ...?_homeCache?.searchWorks(_activeSources, query),
        ..._store.favorites,
        ..._store.history.map((h) => h.title),
        ...state.items,
      ];
      final results = mergeCinemaSearchPage(
        [],
        pool.where(
          (t) =>
              localQuery.accepts(t) &&
              (t.category.isEmpty ||
                  _searchCategoryMatches(t.category, section)),
        ),
      );
      if (results.isEmpty) return;
      if (!state.searching) state.browseSnapshot = _BrowseSnapshot(state);
      state.discoveryCancel?.cancel();
      _changed(state, () {
        state.generation++;
        state.searching = true;
        state.historyQuery = null;
        state.activeKeyword = query;
        state.items = results;
        state.loading = false;
        state.itemsContext = null;
        state.discovery = const CinemaSearchDiscovery();
        state.discoveryMessage = '';
        state.sourceStatus.clear();
        state.searchPages.clear();
        state.searchMore.clear();
      });
    });
  }

  Future<void> _openArchiveItem(CinemaArchiveItem item) async {
    _previewTimer?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    final field = _search;
    final query = field.text;
    final selected = await showDialog<CinemaTitle>(
      context: context,
      builder: (_) => CinemaArchivePicker(item: item),
    );
    if (!mounted || selected == null) return;
    if (identical(field, _search) && field.text == query) {
      field.text = _catalog.activeKeyword;
    }
    await _openTitle(selected);
  }

  Future<void> _runSearch({bool loadMore = false}) async {
    _previewTimer?.cancel();
    if (!_isCatalog) return;
    final state = _catalog;
    final section = _section;
    final keyword = loadMore ? state.activeKeyword : state.search.text.trim();
    if (!loadMore && Platform.isMacOS) {
      final item = cinemaArchiveItem(keyword);
      if (item != null) return _openArchiveItem(item);
    }
    if (keyword.isEmpty) {
      await _exitSearch();
      return;
    }
    if (_showHistorySearch(state, keyword)) return;
    if (!state.searching) state.browseSnapshot = _BrowseSnapshot(state);
    final localQuery = CinemaLocalQuery(keyword);
    final resetFilters =
        !loadMore && (!state.searching || state.activeKeyword != keyword);
    final generation = loadMore ? state.generation : ++state.generation;
    final network = CinemaMediaNetwork.instance;
    _health.networkChanged(network.revision);
    // The catalogue can start immediately even when the OS proxy service
    // is busy. A changed interface invalidates negative route history.
    if (!loadMore) {
      unawaited(
        network.refresh().then<void>((_) {
          if (mounted) _health.networkChanged(network.revision);
        }, onError: (Object _) {}),
      );
    }
    final eligible = _activeSources.where((s) => s.searchable);
    final sources =
        [
              ...eligible.where((s) => s.quickSearch),
              ...eligible.where((s) => !s.quickSearch),
            ]
            .where(
              (s) =>
                  (section == _Section.anime ||
                      s.kind == CinemaSourceKind.maccms) &&
                  (!loadMore || state.searchMore.contains(s.id)),
            )
            .toList();
    _changed(state, () {
      state.loading = true;
      state.error = null;
      state.searching = true;
      state.historyQuery = null;
      if (resetFilters) state.filters = const CinemaFilters();
      state.itemsContext = null;
      state.initialized = true;
      if (!loadMore) {
        state.items =
            [
                  for (final catalogue in _catalogs.values) ...catalogue.items,
                  ..._store.favorites,
                  ..._store.history.map((h) => h.title),
                  ...?_homeCache?.searchWorks(sources, keyword),
                ]
                .where(
                  (t) =>
                      localQuery.accepts(t) &&
                      (t.category.isEmpty ||
                          _searchCategoryMatches(t.category, section)),
                )
                .toList();
        state.discoveryCancel?.cancel();
        state.discovery = const CinemaSearchDiscovery();
        state.discoveryMessage = '';
        state.sourceStatus.clear();
        state.searchPages.clear();
        state.searchMore.clear();
        state.activeKeyword = keyword;
      }
      for (final source in sources) {
        state.sourceStatus[source.name] = '搜索中';
      }
    });
    final discoveryFuture = !loadMore && widget.enableSearchDiscovery
        ? _discoverSearch(state, section, keyword, generation, sources)
        : Future<void>.value();
    if (sources.isEmpty) {
      await discoveryFuture;
      if (!mounted || generation != state.generation) return;
      _changed(state, () {
        if (state.discovery.titles.isEmpty) {
          state.error = '没有启用的片源，请先添加或启用。';
        } else {
          state.discoveryMessage = '没有启用的片源，当前仅显示作品资料。';
        }
        state.loading = false;
      });
      return;
    }
    // Start verified alternate titles with the first useful provider batch.
    // Keep one supplemental request per destination in flight. A slow provider
    // holds neither the primary query nor the aliases on other destinations.
    bool current() => mounted && generation == state.generation;
    final aliasLanes = <String, Future<void>>{};
    final scheduled = <String>{cinemaSearchKey(keyword)};
    final anchors = <String, CinemaTitle>{};
    Future<void> runAlias(CinemaSource source, String query) async {
      if (!current()) return;
      try {
        final result = await _repository.search(source, query);
        if (!current() || result.items.isEmpty) return;
        final incoming = result.items.map((item) => item.key).toSet();
        final groups = groupCinemaTitles(
          mergeCinemaSearchPage(anchors.values, result.items),
        );
        final matches = groups
            .where(
              (group) =>
                  group.variants.any((item) => anchors.containsKey(item.key)),
            )
            .expand((group) => group.variants)
            .where(
              (item) =>
                  incoming.contains(item.key) &&
                  _ordinaryCategory(item.category) &&
                  (item.category.isEmpty ||
                      _searchCategoryMatches(item.category, section)),
            )
            .map((item) => _withDiscoveryIdentity(item, state.discovery))
            .toList();
        if (matches.isEmpty) return;
        if (_homeCache != null) {
          unawaited(_homeCache.indexWorks(source, matches));
        }
        _changed(state, () {
          state.items = mergeCinemaSearchPage(state.items, matches);
          final count = state.items
              .where((item) => item.sourceId == source.id)
              .length;
          state.sourceStatus[source.name] = '$count 个结果';
        });
      } catch (_) {
        // An unavailable alias must not change primary query health.
      }
    }

    void offerAliases(List<CinemaTitle> rows) {
      if (loadMore || !current() || scheduled.length >= 4) return;
      final eligible = rows
          .where((row) => row.aliases.isNotEmpty && localQuery.accepts(row))
          .toList();
      if (eligible.isEmpty) return;
      for (final title in rankCinemaSearch(eligible, keyword).take(3)) {
        anchors[title.key] = title;
        for (final alias in cinemaTitleAliases(title.aliases)) {
          final normalized = cinemaSearchKey(alias);
          if (normalized.length < 2 || !scheduled.add(normalized)) continue;
          for (final source in sources) {
            final previous = aliasLanes[source.id] ?? Future<void>.value();
            aliasLanes[source.id] = previous.then(
              (_) => runAlias(source, alias),
            );
          }
          if (scheduled.length >= 4) return;
        }
      }
    }

    // Each destination owns its generation; slower sources don't hold up the
    // next available worker or overwrite a newer search.
    await _searchInPool(
      sources,
      () => mounted && generation == state.generation,
      (source) async {
        try {
          final page = loadMore ? (state.searchPages[source.id] ?? 1) + 1 : 1;
          final result = await _repository.searchProgressive(
            source,
            keyword,
            page: page,
            onBatch: (rows) {
              if (!mounted || generation != state.generation) return;
              final items = rows
                  .where(
                    (t) =>
                        _ordinaryCategory(t.category) &&
                        (t.category.isEmpty ||
                            _searchCategoryMatches(t.category, section)),
                  )
                  .map((t) => _withDiscoveryIdentity(t, state.discovery))
                  .toList();
              offerAliases(items);
              _changed(
                state,
                () => state.items = mergeCinemaSearchPage(state.items, items),
              );
            },
          );
          if (_homeCache != null)
            unawaited(_homeCache.indexWorks(source, result.items));
          if (!mounted || generation != state.generation) return;
          _changed(state, () {
            final items = result.items
                .map((title) => _withDiscoveryIdentity(title, state.discovery))
                .where(
                  (t) =>
                      _ordinaryCategory(t.category) &&
                      (t.category.isEmpty ||
                          _searchCategoryMatches(t.category, section)),
                )
                .toList();
            offerAliases(items);
            state.items = mergeCinemaSearchPage(state.items, items);
            state.searchPages[source.id] = result.page;
            if (result.hasMore) {
              state.searchMore.add(source.id);
            } else {
              state.searchMore.remove(source.id);
            }
            state.sourceStatus[source.name] =
                '${state.items.where((t) => t.sourceId == source.id).length} 个结果';
          });
        } catch (e) {
          if (!mounted || generation != state.generation) return;
          _changed(state, () => state.sourceStatus[source.name] = '连接失败：$e');
        }
      },
    );
    if (current()) await Future.wait(aliasLanes.values);
    await discoveryFuture;
    if (mounted && generation == state.generation) {
      _changed(state, () => state.loading = false);
      unawaited(_preloadRatings(section));
    }
  }

  Future<void> _exitSearch() async {
    _previewTimer?.cancel();
    ++_desktopSearchRevision;
    final state = _catalog;
    ++state.generation;
    state.discoveryCancel?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    final saved = state.browseSnapshot;
    setState(() {
      if (_section == _Section.anime) {
        _animeSearchQuery = '';
        ++_animeSearchRevision;
      }
      state.search.clear();
      state.searching = false;
      state.historyQuery = null;
      state.loading = false;
      state.activeKeyword = '';
      state.sourceStatus.clear();
      state.searchPages.clear();
      state.searchMore.clear();
      state.discovery = const CinemaSearchDiscovery();
      state.discoveryLoading = false;
      state.discoveryMessage = '';
      saved?.restore(state);
      state.browseSnapshot = null;
    });
    if (_isCatalog && !(saved?.initialized ?? state.initialized)) {
      await _browse();
    }
  }

  CinemaTitle _withDiscoveryIdentity(
    CinemaTitle title,
    CinemaSearchDiscovery discovery,
  ) => title.doubanId.isNotEmpty
      ? title
      : CinemaRatingIdentitySearch.match(title, discovery.titles) ?? title;

  Future<void> _searchInPool(
    List<CinemaSource> sources,
    bool Function() current,
    Future<void> Function(CinemaSource) search,
  ) async {
    var next = 0;
    Future<void> worker() async {
      while (current() && next < sources.length) {
        await search(sources[next++]);
      }
    }

    final parallel = Platform.isMacOS || Platform.isAndroid;
    await Future.wait(
      List.generate(
        parallel ? sources.length : sources.length.clamp(0, 3),
        (_) => worker(),
      ),
    );
  }

  Future<void> _discoverSearch(
    _CatalogState state,
    _Section section,
    String keyword,
    int generation,
    List<CinemaSource> sources,
  ) async {
    final cancel = state.discoveryCancel = CancelToken();
    bool current() =>
        mounted && generation == state.generation && !cancel.isCancelled;
    _changed(state, () => state.discoveryLoading = true);
    try {
      final result = await _discoveryRepository.searchCatalog(
        keyword,
        cancelToken: cancel,
        onPreview: (preview) {
          if (current()) _changed(state, () => state.discovery = preview);
        },
      );
      if (!current()) return;
      final season = cinemaSeasonName(keyword);
      final discovery = season == null ? result : result.forSeason(season);
      _changed(state, () {
        state.discovery = discovery;
        state.items = state.items
            .map((title) => _withDiscoveryIdentity(title, discovery))
            .toList();
        state.discoveryMessage = discovery.message;
        state.discoveryLoading = false;
      });
      // The initial query and its pagination remain independent of aliases.
      for (final query in discovery.queries) {
        if (!current()) return;
        await _searchInPool(sources, current, (source) async {
          try {
            final result = await _repository.search(source, query);
            if (!current()) return;
            final candidates = result.items.map(
              (title) => _withDiscoveryIdentity(title, discovery),
            );
            final matches =
                (season == null
                        ? discovery.matchingAlternatives(
                            candidates,
                            keyword,
                            query,
                          )
                        : candidates
                              .map(
                                (title) => discovery.matchSeasonAlternative(
                                  title,
                                  query,
                                  season,
                                ),
                              )
                              .nonNulls)
                    .where(
                      (t) =>
                          _ordinaryCategory(t.category) &&
                          (t.category.isEmpty ||
                              _searchCategoryMatches(t.category, section)),
                    )
                    .toList();
            _changed(state, () {
              state.items = mergeCinemaSearchPage(state.items, matches);
              final count = state.items
                  .where((t) => t.sourceId == source.id)
                  .length;
              if (count > 0) state.sourceStatus[source.name] = '$count 个结果';
            });
          } catch (_) {
            /* Ordinary source status remains visible. */
          }
        });
      }
    } catch (e) {
      if (current()) {
        _changed(
          state,
          () => state.discoveryMessage = '中英文与演员资料暂时不可用，已保留片源搜索结果。',
        );
      }
    } finally {
      if (current()) _changed(state, () => state.discoveryLoading = false);
    }
  }

  Future<void> _selectActor(CinemaDiscoveryPerson person) async {
    final state = _catalog;
    final section = _section;
    final people = state.discovery.people;
    state.discoveryCancel?.cancel('演员选择已改变');
    final cancel = state.discoveryCancel = CancelToken();
    final generation = ++state.generation;
    _changed(state, () {
      state.items = [];
      state.loading = false;
      state.discoveryLoading = true;
      state.discoveryMessage = '';
      state.searchMore.clear();
      state.searchPages.clear();
      state.sourceStatus.clear();
      state.discovery = CinemaSearchDiscovery(
        people: people,
        celebrityId: person.id,
        celebrityName: person.name,
      );
    });
    try {
      final result = await _discoveryRepository.actorWorks(
        person.id,
        person.name,
        cancelToken: cancel,
      );
      if (!mounted || generation != state.generation || cancel.isCancelled) {
        return;
      }
      _changed(state, () {
        state.discovery = CinemaSearchDiscovery(
          titles: result.titles,
          people: people,
          celebrityId: result.celebrityId,
          celebrityName: result.celebrityName,
          nextStart: result.nextStart,
          hasMore: result.hasMore,
          message: result.message,
        );
        state.discoveryMessage = result.message;
      });
    } catch (_) {
      if (mounted && generation == state.generation && !cancel.isCancelled) {
        _changed(state, () => state.discoveryMessage = '暂时无法读取这位演员的作品，请重试。');
      }
    } finally {
      if (mounted && generation == state.generation) {
        _changed(state, () => state.discoveryLoading = false);
        unawaited(_preloadRatings(section));
      }
    }
  }

  Future<void> _moreActorWorks() async {
    final state = _catalog;
    final section = _section;
    final generation = state.generation;
    final previous = state.discovery;
    if (state.discoveryLoading || !previous.hasMore) return;
    _changed(state, () => state.discoveryLoading = true);
    try {
      final next = await _discoveryRepository.actorWorks(
        previous.celebrityId,
        previous.celebrityName,
        start: previous.nextStart,
        cancelToken: state.discoveryCancel,
      );
      if (!mounted || generation != state.generation) return;
      final ids = previous.titles.map((t) => t.id).toSet();
      _changed(state, () {
        state.discovery = CinemaSearchDiscovery(
          titles: [
            ...previous.titles,
            ...next.titles.where((t) => ids.add(t.id)),
          ],
          people: previous.people,
          celebrityId: next.celebrityId,
          celebrityName: next.celebrityName,
          nextStart: next.nextStart,
          hasMore: next.hasMore,
        );
        state.discoveryMessage = next.message;
      });
    } catch (_) {
      if (mounted && generation == state.generation) {
        _changed(state, () => state.discoveryMessage = '暂时无法加载更多演员作品，请重试。');
      }
    } finally {
      if (mounted && generation == state.generation) {
        _changed(state, () => state.discoveryLoading = false);
        unawaited(_preloadRatings(section));
      }
    }
  }

  void _changeCatalogueFilters(CinemaFilters value) {
    if (value.year != _catalog.filters.year) _catalog.yearWasChosen = true;
    if (_aggregates(_section) && !_searching) {
      _changed(_catalog, () => _catalog.filters = value);
      unawaited(_browse());
      return;
    }
    final previous = _catalog.filters;
    final category =
        !_searching && value.genre != previous.genre && value.genre.isNotEmpty
        ? _visibleCategories
              .where(
                (c) =>
                    c.name == '${value.genre}片' || c.name == '${value.genre}电影',
              )
              .firstOrNull
        : null;
    _changed(_catalog, () => _catalog.filters = value);
    if (_searching) unawaited(_preloadRatings(_section));
    if (category != null && category.id != _categoryId) {
      _changed(_catalog, () => _categoryId = category.id);
      _browse();
    }
  }

  List<CinemaDiscoveryTitle> _visibleDiscoveryTitles(
    _CatalogState state,
    _Section section,
  ) => state.discovery.titles
      .where(
        (title) =>
            state.filters.matches(title.metadata) &&
            (_unifiedSearchSection(section) ||
                section == _Section.anime ||
                title.kind.isEmpty ||
                (section == _Section.series
                    ? title.kind == 'tv'
                    : title.kind != 'tv')) &&
            !state.items.any(
              (item) =>
                  (title.id.isNotEmpty && item.doubanId == title.id) ||
                  (_sameDiscoveryKind(item, title) &&
                      cinemaSearchKey(item.title) ==
                          cinemaSearchKey(title.title) &&
                      (item.year.isEmpty ||
                          title.year.isEmpty ||
                          item.year == title.year)),
            ),
      )
      .toList();

  Widget _discoveryResults({bool unified = false}) {
    final discovery = _catalog.discovery;
    var titles = unified
        ? <CinemaDiscoveryTitle>[]
        : _visibleDiscoveryTitles(_catalog, _section);
    if (_showsCatalogSort && _currentCatalogSort == CinemaCatalogSort.rating) {
      final byId = {for (final title in titles) title.id: title};
      titles = sortCinemaTitles(
        titles.map((title) => title.metadata).toList(),
        CinemaCatalogSort.rating,
        scoreOf: (title) => _ratings.scoreFor(title, _scoreProvider),
      ).map((title) => byId[title.id]!).toList();
    }
    if (titles.isEmpty &&
        discovery.people.isEmpty &&
        discovery.celebrityName.isEmpty &&
        !_catalog.discoveryLoading &&
        _catalog.discoveryMessage.isEmpty &&
        !discovery.hasMore) {
      return const SizedBox();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (discovery.people.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final person in discovery.people)
                    ChoiceChip(
                      key: ValueKey('discovery-person:${person.id}'),
                      selected: discovery.celebrityId == person.id,
                      avatar: const Icon(
                        Icons.person_outline_rounded,
                        size: 16,
                      ),
                      label: Text(
                        [
                          person.name,
                          person.originalName,
                        ].where((s) => s.isNotEmpty).toSet().join(' · '),
                      ),
                      onSelected:
                          _catalog.discoveryLoading &&
                              discovery.celebrityId == person.id
                          ? null
                          : (_) => _selectActor(person),
                    ),
                ],
              ),
            ),
          if (!unified ||
              discovery.celebrityName.isNotEmpty ||
              discovery.hasMore)
            Row(
              children: [
                Expanded(
                  child: Text(
                    discovery.celebrityName.isEmpty
                        ? '相关作品'
                        : '${discovery.celebrityName}参演作品',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                if (discovery.hasMore)
                  TextButton(
                    onPressed: _catalog.discoveryLoading
                        ? null
                        : _moreActorWorks,
                    child: const Text('更多参演作品'),
                  ),
              ],
            ),
          if (_catalog.discoveryLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_catalog.discoveryMessage.isNotEmpty)
            Text(
              _catalog.discoveryMessage,
              style: const TextStyle(color: CinemaTheme.muted, fontSize: 11),
            ),
          if (titles.isNotEmpty)
            SizedBox(
              height: 252,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: titles.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final title = titles[index];
                  return SizedBox(
                    width: 110,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      key: ValueKey('discovery-title:${title.id}'),
                      onTap: () => _openTitle(title.metadata),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: _poster(title.metadata, 110, 151),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            title.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                          Text(
                            title.year,
                            style: const TextStyle(
                              fontSize: 10,
                              color: CinemaTheme.muted,
                            ),
                          ),
                          const SizedBox(height: 5),
                          CinemaCardRatings(
                            title: title.metadata,
                            repository: _ratings,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openDoubanRecommendation(
    DoubanRecommendation recommendation,
  ) async {
    var work = CinemaDiscoveryTitle(
      id: recommendation.doubanId,
      title: recommendation.title,
      year: recommendation.year,
      poster: recommendation.poster,
      kind: '',
    ).metadata;
    if (NakuDevice.unifiedCinema) work = await _enrichBoardCard(work);
    if (mounted) await _openTitle(work, keepBrowseRoute: true);
  }

  Future<void> _openTitle(
    CinemaTitle title, {
    CinemaHistory? resume,
    List<CinemaTitle> variants = const [],
    bool keepBrowseRoute = false,
    CinemaTitle? resourceCard,
    bool originalOnly = false,
    Offset? presentationOrigin,
  }) async {
    final returnTo = _tvDestination;
    final origin = NakuDevice.isTV ? FocusManager.instance.primaryFocus : null;
    try {
      await _visitTitle(
        title,
        resume: resume,
        variants: variants,
        keepBrowseRoute: keepBrowseRoute,
        resourceCard: resourceCard,
        originalOnly: originalOnly,
        presentationOrigin: presentationOrigin,
      );
    } finally {
      if (mounted &&
          NakuDevice.isTV &&
          CinemaTVComfort(_store.extras).restoreFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              _tvDestination != returnTo ||
              ModalRoute.of(context)?.isCurrent != true) {
            return;
          }
          final posters = FocusScope.of(context).traversalDescendants.where(
            (node) =>
                node.debugLabel == 'Cinema poster' &&
                node.context?.mounted == true &&
                node.canRequestFocus,
          );
          final target =
              posters.where((node) => identical(node, origin)).firstOrNull ??
              posters
                  .where(
                    (node) =>
                        node.context!
                            .findAncestorWidgetOfExactType<_CinemaPosterLink>()
                            ?.work ==
                        title.key,
                  )
                  .firstOrNull;
          if (target != null) {
            target.requestFocus();
          } else if (!posters.any((node) => node.hasFocus) &&
              origin?.debugLabel == 'Cinema poster') {
            final nearby = posters.toList();
            if (presentationOrigin != null) {
              double distance(FocusNode n) =>
                  (n.rect.center - presentationOrigin).distanceSquared;
              nearby.sort((a, b) => distance(a).compareTo(distance(b)));
            }
            nearby.firstOrNull?.requestFocus();
          }
        });
      }
    }
  }

  Future<void> _visitTitle(
    CinemaTitle title, {
    required CinemaHistory? resume,
    required List<CinemaTitle> variants,
    required bool keepBrowseRoute,
    required CinemaTitle? resourceCard,
    required bool originalOnly,
    required Offset? presentationOrigin,
  }) async {
    if (NakuDevice.isTV &&
        title.sourceId == cinemaNASSource.id &&
        resume == null) {
      await _openTVNASTitle(title);
      return;
    }
    // Continue Watching should work immediately without catalogue access when
    // this exact episode has already been saved.
    if (resume != null) {
      try {
        final downloads = inject<DownloadController>();
        final route = resume.title.routes.elementAtOrNull(resume.routeIndex);
        final url = route?.episodes.elementAtOrNull(resume.episodeIndex)?.url;
        if (url != null) {
          final records = downloads.records.where((r) => r.isCinema).toList();
          // When the same episode is saved twice, continue the original copy first.
          if (resume.playedOriginal ??
              (resume.title.originalReference?.hash.isNotEmpty == true)) {
            records.sort(
              (a, b) => (b.sourceLabel == '原画' ? 1 : 0).compareTo(
                a.sourceLabel == '原画' ? 1 : 0,
              ),
            );
          }
          for (final record in records) {
            final metadata = jsonDecode(record.mediaMetadata) as Map;
            final stored = CinemaTitle.fromJson(
              Map<String, dynamic>.from(metadata['title']),
            );
            if (!cinemaSamePlaybackWork(stored, resume.title)) continue;
            final selected = cinemaResumeSelection(stored, resume);
            final savedUrl = selected == null
                ? null
                : stored
                      .routes[selected.routeIndex]
                      .episodes[selected.episodeIndex]
                      .url;
            for (final episode in record.episodes.values) {
              if ((episode.episodePageUrl == url ||
                      episode.episodePageUrl == savedUrl) &&
                  downloads.getLocalVideoPath(
                        record.bangumiId,
                        record.pluginName,
                        episode.episodeNumber,
                      ) !=
                      null) {
                _playOffline(record, episode);
                return;
              }
            }
          }
        }
      } catch (_) {
        /* Invalid or unavailable downloads fall back to online. */
      }
    }
    if (title.sourceId == cinemaNASSource.id) {
      final saved = resume ?? _store.historyFor(title);
      _playTitle(
        title,
        cinemaNASSource,
        saved?.routeIndex ?? 0,
        saved?.episodeIndex ?? 0,
        const [],
      );
      return;
    }
    if (title.isDirectMedia) {
      final saved = resume ?? _store.historyFor(title);
      final resumeAt = saved == null ? null : cinemaResumeSelection(title, saved);
      _playTitle(
        title,
        cinemaDirectSource,
        resumeAt?.routeIndex ?? 0,
        resumeAt?.episodeIndex ?? 0,
        const [],
        manualRouteSelection: true,
        autoSelectBestRoute: false,
        resumeHistory: saved,
      );
      return;
    }
    title = cinemaScopedPlaybackTitle(title);
    final currentSource = _findSource(title.sourceId);
    final restoreTVSources = NakuDevice.isTV && currentSource?.enabled != true;
    if (!restoreTVSources &&
        resume != null &&
        currentSource == null &&
        title.originalReference != null &&
        title.sourceId != originalCatalogSource.id) {
      final selection = cinemaResumeSelection(title, resume);
      if (selection != null) {
        _playTitle(
          title,
          originalCatalogSource,
          selection.routeIndex,
          selection.episodeIndex,
          variants,
          keepBrowseRoute: keepBrowseRoute,
          resumeHistory: resume,
          initialPositionSeconds: resume.positionSeconds,
        );
        return;
      }
    }
    if (resume != null &&
        title.sourceId == originalCatalogSource.id &&
        title.routes.any((r) => r.episodes.isNotEmpty)) {
      originalOnly = true;
    }
    if (resume == null &&
        title.sourceId == originalCatalogSource.id &&
        (NakuDevice.unifiedCinema && cinemaIsClassicWork(title) ||
            parseCinemaDoubanId(title.doubanId).isNotEmpty &&
            (widget.originalEngine ?? CinemaOriginalEngine.instance).available)) {
      originalOnly = true;
    }
    if (!restoreTVSources &&
        !originalOnly &&
        (title.sourceId == 'douban-discovery' || currentSource == null)) {
      final cached = _resources.peek(title, _activeSources);
      final found = cached?.variants.isNotEmpty == true
          ? cached!.variants
          : await resolveCinemaDiscoverySources(
              context,
              anchor: title,
              showDetailWhenEmpty: NakuDevice.unifiedCinema &&
                  title.sourceId == originalCatalogSource.id &&
                  (cinemaCanFindArchiveMovie(title) || cinemaCanFindPublicSeries(title)),
              localOriginal:
                  (widget.originalEngine ?? CinemaOriginalEngine.instance)
                      .available
                  ? originalCatalogDetail(title, search: widget.originalSearch)
                  : null,
              sources: _activeSources,
              repository: _repository,
            );
      if (!mounted || found == null || found.isEmpty) return;
      if (found.length == 1 &&
          found.single.sourceId == originalCatalogSource.id) {
        await _openTitle(
          found.single,
          resume: resume,
          keepBrowseRoute: keepBrowseRoute,
          resourceCard: resourceCard ?? title,
          originalOnly: true,
          presentationOrigin: presentationOrigin,
        );
        return;
      }
      // A visible card may finish fetching its routes while the foreground
      // search is in flight. Reuse that exact edition without delaying a tap.
      final confirmed = {
        for (final item
            in _resources.peek(title, _activeSources)?.variants ??
                const <CinemaTitle>[])
          if (item.routes.any((route) => route.episodes.isNotEmpty))
            item.key: item,
      };
      final available = [
        for (final item in found)
          if (_findSource(item.sourceId)?.enabled == true)
            if (confirmed[item.key] case final detail?
                when item.routes.isEmpty &&
                    cinemaSamePlaybackWork(item, detail))
              inheritCinemaRatingMetadata(detail, item)
            else
              item,
      ];
      if (available.isEmpty) return;
      final representative = groupCinemaTitles(
        [...available, title],
        sourcePriority: _store.enabledSources.map((s) => s.id).toList(),
      ).first.catalogTitle;
      await _openTitle(
        representative,
        resume: resume,
        resourceCard: resourceCard ?? title,
        variants: available,
        keepBrowseRoute: keepBrowseRoute,
        presentationOrigin: presentationOrigin,
      );
      return;
    }
    final source = originalOnly || restoreTVSources
        ? originalCatalogSource
        : currentSource;
    if (source == null) {
      _toast('此片源已移除，请重新添加后播放。');
      return;
    }
    if (resume != null && !restoreTVSources) {
      // A history click resumes saved media, not the details page's first item.
      // Its saved catalogue already contains the exact episode. Do not hold
      // navigation behind a fresh API call; expired URLs refresh in the player.
      final savedSelection = cinemaResumeSelection(title, resume);
      if (savedSelection != null) {
        _playTitle(
          originalLibraryTitle(title, null, identity: resume.title),
          source,
          savedSelection.routeIndex,
          savedSelection.episodeIndex,
          variants,
          keepBrowseRoute: keepBrowseRoute,
          resumeHistory: resume,
          initialPositionSeconds: cinemaResumePosition(
            title,
            resume,
            savedSelection.routeIndex,
            savedSelection.episodeIndex,
          ),
        );
        return;
      }
      try {
        final detail = await _repository.detail(source, title);
        if (!mounted) return;
        final selection = cinemaResumeSelection(detail, resume);
        if (selection != null) {
          _playTitle(
            detail,
            source,
            selection.routeIndex,
            selection.episodeIndex,
            variants,
            keepBrowseRoute: keepBrowseRoute,
            resumeHistory: resume,
            initialPositionSeconds: cinemaResumePosition(
              detail,
              resume,
              selection.routeIndex,
              selection.episodeIndex,
            ),
          );
          return;
        }
        _toast('历史集数无法与当前片源对应，请选择集数。');
      } catch (_) {
        if (!mounted) return;
        _toast('暂时无法刷新片源，请在详情中重试继续观看。');
      }
    }
    // An archived provider is useful for identity and episode matching only.
    // The TV detail can display it immediately while searching live providers.
    final detailTitle = restoreTVSources
        ? title.copyWith(sourceId: originalCatalogSource.id, routes: const [])
        : title;
    // A recommendation opens without a history argument. Freeze its work
    // history before probes replace the displayed source. Route/episode
    // indexes are provider-local; only the matching media inherits time.
    CinemaHistory? detailHistory = resume;
    if (NakuDevice.isTV && detailHistory == null) {
      final record = _store.historyForWork(title);
      if (record != null &&
          record.positionSeconds > 0 &&
          (record.durationSeconds <= 0 ||
              record.positionSeconds < record.durationSeconds - 8) &&
          cinemaSamePlaybackWork(record.title, title) &&
          CinemaPlayerPreferences.read().resume) {
        detailHistory = record;
      }
    }
    final previous = NakuDevice.isTV && detailHistory != null
        ? _savedTVEpisode(detailHistory)
        : null;
    // The home history tile resumes an explicit selection above. A detail
    // recommendation must not turn an old bonus clip into its main feature.
    final mainOnly =
        NakuDevice.isTV &&
        source.id != cinemaNASSource.id &&
        cinemaVarietyCategory(title.category);
    final saved =
        mainOnly && previous?.showEpisode.section != CinemaShowSection.main
        ? null
        : detailHistory;
    final historyEpisode = saved == null ? null : previous;
    final detailVariants = restoreTVSources
        ? [
            ...variants,
            ...?resume?.variants,
            ...?_resources.peek(title, _activeSources)?.variants,
          ]
        : variants;
    Widget buildDetails(BuildContext context) => _TitleDetails(
      mediaProbe: widget.detailMediaProbe,
      classicSources: widget.classicSources,
      originalSearch: widget.originalSearch,
      originalEngine: widget.originalEngine,
      originalIdentity: resourceCard,
      resolvedDetail: originalOnly || restoreTVSources,
      historyEpisode: historyEpisode,
      onQualityConfirmed: (tier) => _resources.confirmQuality(
        resourceCard ?? title,
        _activeSources,
        tier,
      ),
      title: detailTitle,
      source: source,
      variants: detailVariants
          .where(
            (v) =>
                v.sourceId != originalCatalogSource.id &&
                (!restoreTVSources || _findSource(v.sourceId)?.enabled == true),
          )
          .toList(),
      ratingsRepository: widget.ratingsRepository,
      resolveRatingsTitle: _resolveTVRatingTitle,
      artworkRepository: widget.artworkRepository,
      repository: _repository,
      store: _store,
      resume: saved,
      onRecommendationSelected: (recommendation) {
        Navigator.pop(context);
        if (keepBrowseRoute) {
          unawaited(_openDoubanRecommendation(recommendation));
          return;
        }
        if (!_isCatalog) {
          setState(() => _section = _sectionForCategory(title.category));
        }
        _search.text = recommendation.title;
        _runSearch();
      },
      onPlay:
          (
            detail,
            selectedSource,
            road,
            episode,
            allVariants,
            manual,
            quality,
            probeHandoff,
            original,
            originalLookup,
            qualityMode,
            showPlaylist,
          ) {
            final mainProgress =
                mainOnly &&
                    saved == null &&
                    CinemaPlayerPreferences.read().resume &&
                    showPlaylist?.section == CinemaShowSection.main
                ? cinemaResumePosition(
                    detail,
                    _store.historyFor(detail),
                    road,
                    episode,
                  )
                : 0;
            Navigator.pop(context);
            _playTitle(
              detail,
              selectedSource,
              road,
              episode,
              allVariants,
              manualRouteSelection: manual,
              autoSelectBestRoute: NakuDevice.unifiedCinema && !manual
                  ? true
                  : null,
              qualityMode: qualityMode,
              keepBrowseRoute: keepBrowseRoute,
              measuredQuality: quality,
              probeHandoff: probeHandoff,
              initialOriginal: original,
              initialOriginalLookup: originalLookup,
              showPlaylist: showPlaylist,
              resumeHistory: restoreTVSources ? resume : null,
              initialPositionSeconds:
                  original?.edition.online?.cloud?.supplementPart != null
                  ? cinemaResumePosition(detail, saved, road, episode)
                  : historyEpisode != null &&
                      saved != null &&
                      cinemaMatchPlaybackEpisode(
                            current: historyEpisode,
                            target: detail,
                            routeIndex: road,
                          ) ==
                          episode &&
                      (saved.durationSeconds <= 0 ||
                          saved.positionSeconds < saved.durationSeconds - 8)
                  ? saved.positionSeconds
                  : mainProgress > 0
                  ? mainProgress
                  : null,
            );
          },
    );
    if (NakuDevice.isTV) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/tv/details'),
          builder: (detailsContext) => Scaffold(
            backgroundColor: CinemaTheme.background,
            body: buildDetails(detailsContext),
          ),
        ),
      );
    } else if (Platform.isMacOS && MediaQuery.sizeOf(context).width >= 900) {
      final motion =
          !MediaQuery.disableAnimationsOf(context) &&
          !CinemaAppearanceScope.of(context).reduceMotion;
      final barrierLabel = MaterialLocalizations.of(
        context,
      ).modalBarrierDismissLabel;
      Widget dialog(BuildContext context) => Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(width: 1320, child: buildDetails(context)),
      );
      await showGeneralDialog<void>(
        context: context,
        barrierColor: const Color(0x22000000),
        barrierDismissible: true,
        barrierLabel: barrierLabel,
        transitionDuration: Duration(milliseconds: motion ? 210 : 0),
        pageBuilder: (context, _, _) => dialog(context),
        transitionBuilder: (context, animation, _, child) {
          if (!motion) return child;
          final size = MediaQuery.sizeOf(context);
          final center = size.center(Offset.zero);
          final origin = presentationOrigin ?? center;
          final t = Curves.easeOutCubic.transform(animation.value);
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: (origin - center) * (.09 * (1 - t)),
              child: Transform.scale(scale: .97 + .03 * t, child: child),
            ),
          );
        },
      );
    } else {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 1320),
        showDragHandle: false,
        builder: buildDetails,
      );
    }
    if (mounted) {
      setState(() {}); // Refresh poster summaries after rating edits.
    }
  }

  CinemaPlaybackCandidate? _savedTVEpisode(CinemaHistory history) {
    final title = cinemaScopedPlaybackTitle(history.title);
    final selection = cinemaResumeSelection(title, history);
    if (selection == null) return null;
    return CinemaPlaybackCandidate(
      title: title,
      source: originalCatalogSource,
      routeIndex: selection.routeIndex,
      episodeIndex: selection.episodeIndex,
    );
  }

  Future<void> _openAnimeHistory(History history) async {
    if (dialogs.isRunning) return;
    await dialogs.run((task) async {
      final token = RuleCancelToken();
      final result = await task.loading(
        message: '正在恢复动漫进度',
        barrierDismissible: true,
        onCancel: token.cancel,
        action: () =>
            inject<HistoryPlaybackService>().open(history, cancelToken: token),
      );
      switch (result) {
        case HistoryPlaybackReady(:final args):
          task.withContext(
            (context) => context.pushNamed('/video/', arguments: args),
          );
        case HistoryPlaybackUnavailable(:final reason):
          task.withContext(
            (context) =>
                context.pushNamed('/info/', arguments: history.bangumiItem),
          );
          _toast(reason);
      }
    }, errorMessage: '暂时无法继续播放，请重试');
  }

  void _toast(String message) {
    KazumiDialog.showToast(context: context, message: message);
  }

  @override
  Widget build(BuildContext context) {
    if (NakuDevice.isTV) return _buildHome(context);
    final sections = _visibleSections.toList();
    final index = sections.indexOf(_section);
    final previous = _section == _Section.history
        ? (_showAnimeDestination
              ? _Section.anime
              : _showVariety
              ? _Section.variety
              : _Section.series)
        : index > 0
        ? sections[index - 1]
        : null;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_desktopSearchActive) unawaited(_exitSearch());
        },
      },
      child: FocusScope(
        autofocus: true,
        child: CinemaMoyuHost(
          session: _moyuSession,
          child: CinemaSwipeNavigation(
            key: const ValueKey('cinema-home-swipe'),
            destination: (_section, _showAnimeDestination, _showSourceManager),
            onProgress: (progress) => _sectionSwipe.value = progress,
            backLabel: previous != null ? _sectionLabel(previous) : null,
            forwardLabel: index >= 0 && index + 1 < sections.length
                ? _sectionLabel(sections[index + 1])
                : null,
            onBack: previous != null ? () => _selectSection(previous) : null,
            onForward: index >= 0 && index + 1 < sections.length
                ? () => _selectSection(sections[index + 1])
                : null,
            child: _buildHome(context),
          ),
        ),
      ),
    );
  }

  Widget _buildHome(BuildContext context) {
    if (_showsCatalogSort &&
        _currentCatalogSort == CinemaCatalogSort.rating &&
        !_scrollActivity.value &&
        _ratingRefresh == null &&
        !_ratingsChangedWhileScrolling) {
      // A regular tab/query/provider/data change establishes a fresh baseline.
      // Do not absorb pending score changes during an unrelated rebuild: the
      // scheduled refresh still owns their eventual re-sort after scrolling.
      _displayedRatingFingerprint = _ratingSortFingerprint();
    }
    return Theme(
      data: CinemaTheme.of(context),
      child: Builder(
        builder: (context) {
          final wide =
              NakuDevice.isTV || MediaQuery.sizeOf(context).width >= 860;
          if (NakuDevice.isTV) return _tvScaffold();
          if (_usesMobileLayout) return _mobileScaffold();
          if (wide && Platform.isMacOS && !NakuDevice.isTV) {
            return _desktopCinemaScaffold();
          }
          return Scaffold(
            backgroundColor: CinemaTheme.background,
            drawer: wide
                ? null
                : Drawer(
                    backgroundColor: CinemaTheme.surface,
                    child: _navigation(closeDrawer: true),
                  ),
            body: CinemaCanvas(
              child: SafeArea(
                child: Column(
                  children: [
                    DragToMoveArea(
                      child: Container(
                        height: 40,
                        padding: EdgeInsets.only(
                          left: Platform.isMacOS ? 96 : 24,
                          right: 24,
                        ),
                        child: Row(
                          children: [
                            Text(
                              NakuDevice.isTV ? 'NAKU · TV' : 'NAKU播放器',
                              style: TextStyle(
                                fontSize: 12,
                                color: CinemaTheme.muted,
                              ),
                            ),
                            const Spacer(),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          if (wide)
                            SizedBox(
                              width: 216,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  12,
                                  10,
                                  14,
                                ),
                                child: CinemaGlass(child: _navigation()),
                              ),
                            ),

                          Expanded(
                            child: Column(
                              children: [
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    wide ? 36 : 16,
                                    22,
                                    wide ? 36 : 16,
                                    18,
                                  ),
                                  child: Row(
                                    children: [
                                      if (!wide)
                                        Builder(
                                          builder: (context) => IconButton(
                                            onPressed: () => Scaffold.of(
                                              context,
                                            ).openDrawer(),
                                            icon: const Icon(
                                              Icons.menu_rounded,
                                            ),
                                          ),
                                        ),
                                      if (_section == _Section.settings &&
                                          _showSourceManager)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            right: 8,
                                          ),
                                          child: IconButton(
                                            tooltip: '返回设置',
                                            onPressed: () => setState(
                                              () => _showSourceManager = false,
                                            ),
                                            icon: const Icon(
                                              Icons.arrow_back_rounded,
                                            ),
                                          ),
                                        ),
                                      Text(
                                        _heading,
                                        style: const TextStyle(
                                          fontSize: 27,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const Spacer(),
                                      if (_isCatalog)
                                        SizedBox(
                                          width: wide ? 330 : 190,
                                          child: TextField(
                                            controller: _search,
                                            onChanged: (_) =>
                                                _previewSearch(_search),
                                            onSubmitted: (_) => _runSearch(),
                                            decoration: InputDecoration(
                                              isDense: true,
                                              hintText: '中英文片名 / 演员',
                                              prefixIcon: const Icon(
                                                Icons.search_rounded,
                                                size: 20,
                                              ),
                                              suffixIcon: IconButton(
                                                tooltip: '搜索',
                                                onPressed: _runSearch,
                                                icon: const Icon(
                                                  Icons.arrow_forward_rounded,
                                                  size: 19,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: IndexedStack(
                                    index: _section == _Section.anime ? 1 : 0,
                                    children: [
                                      TickerMode(
                                        enabled: _section != _Section.anime,
                                        child: CinemaPaneTransition(
                                          destination: (
                                            _section,
                                            _showSourceManager,
                                          ),
                                          child: CinemaScrollNotifications(
                                            activity: _scrollActivity,
                                            child: _section == _Section.anime
                                                ? const SizedBox.shrink()
                                                : _content(wide),
                                          ),
                                        ),
                                      ),
                                      if (_animeOpened)
                                        TickerMode(
                                          enabled: _section == _Section.anime,
                                          child:
                                              widget.animePageBuilder?.call(
                                                context,
                                                _section == _Section.anime,
                                              ) ??
                                              CinemaAnimePage(
                                                searchQuery: _animeSearchQuery,
                                                searchRevision:
                                                    _animeSearchRevision,
                                                onReturnBrowse: _exitSearch,
                                                initialTab: widget
                                                    .initialStartup
                                                    .animeTab
                                                    .index,
                                                active:
                                                    _section == _Section.anime,
                                              ),
                                        )
                                      else
                                        const SizedBox.shrink(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  bool _mobileDrawerOpen = false;

  Widget _mobileScaffold() {
    final sections = _visibleSections.toList();
    const icons = [
      Icons.movie_outlined,
      Icons.tv_rounded,
      Icons.mic_none_rounded,
      Icons.animation_outlined,
      Icons.bookmark_border_rounded,
      Icons.history_rounded,
      Icons.person_outline_rounded,
    ];
    const labels = ['电影', '剧集', '综艺', '动漫', '收藏', '历史', '我的'];
    return PopScope<void>(
      canPop:
          _mobileDrawerOpen || (!_desktopSearchActive && !_showSourceManager),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showSourceManager) {
          setState(() => _showSourceManager = false);
        } else if (_desktopSearchActive) {
          unawaited(_exitSearch());
        }
      },
      child: CinemaMobileScaffold(
        onDrawerChanged: (open) => setState(() => _mobileDrawerOpen = open),
        heading: _showSourceManager
            ? '片源管理'
            : _section == _Section.settings
            ? '我的'
            : _desktopSearchActive
            ? '搜索结果'
            : _heading,
        selected: _section.name,
        destinations: [
          for (final section in sections)
            CinemaMobileDestination(
              section.name,
              labels[section.index],
              icons[section.index],
            ),
        ],
        onSelect: (id) => unawaited(_selectSection(_Section.values.byName(id))),
        drawer: _navigation(closeDrawer: true),
        onBack: _showSourceManager
            ? () => setState(() => _showSourceManager = false)
            : null,
        onHomeDisplay: _openHomeDisplay,
        onDownloads: () => context.pushNamed(DownloadPage.routePath),
        onUpdates: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const NakuUpdatePage(android: true),
          ),
        ),
        search: _isCatalog || _section == _Section.anime
            ? TextField(
                key: const ValueKey('mobile-search-field'),
                controller: _search,
                onChanged: (_) => _previewSearch(_search),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => unawaited(_submitDesktopSearch()),
                decoration: InputDecoration(
                  hintText: '搜索作品或演员',
                  filled: true,
                  fillColor: const Color(0xFF1B1B1D),
                  prefixIcon: _desktopSearchActive
                      ? IconButton(
                          tooltip: '返回主页',
                          onPressed: () => unawaited(_exitSearch()),
                          icon: const Icon(Icons.arrow_back_rounded),
                        )
                      : const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    tooltip: '搜索',
                    onPressed: () => unawaited(_submitDesktopSearch()),
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                ),
              )
            : null,
        body: IndexedStack(
          index: _section == _Section.anime ? 1 : 0,
          children: [
            TickerMode(
              enabled: _section != _Section.anime,
              child: CinemaScrollNotifications(
                activity: _scrollActivity,
                child: _section == _Section.anime
                    ? const SizedBox.shrink()
                    : _content(false),
              ),
            ),
            if (_animeOpened)
              TickerMode(
                enabled: _section == _Section.anime,
                child:
                    widget.animePageBuilder?.call(
                      context,
                      _section == _Section.anime,
                    ) ??
                    CinemaAnimePage(
                      searchQuery: _animeSearchQuery,
                      searchRevision: _animeSearchRevision,
                      onReturnBrowse: _exitSearch,
                      initialTab: widget.initialStartup.animeTab.index,
                      active: _section == _Section.anime,
                    ),
              )
            else
              const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }

  Future<void> _restoreTVSession() async {
    // Announce the authenticated TV immediately. Library migrations and sync
    // are independent of the LAN session and must not delay discovery.
    final library = _store.load().then<void>((_) {}, onError: (Object _) {});
    try {
      var session = await _nasPageCache.client.call('currentSession');
      if ((session['namespace'] as String? ?? '').isEmpty) {
        final saved = await _nasPageCache.client.call('savedLogin');
        if (saved.isNotEmpty) {
          session = await _nasPageCache.client.call('restore');
        }
      }
      if (!mounted) return;
      setState(() => _tvSession = session);
      final namespace = session['namespace'] as String? ?? '';
      if (namespace.isNotEmpty) {
        CinemaLanCast.instance.sessionReady();
        await library;
        if (mounted && _tvSession['namespace'] == namespace) {
          await _nasSync?.bind(namespace);
        }
      }
    } catch (_) {
      // Saved credentials and the existing sync document remain intact offline.
      if (mounted) setState(() => _tvSession = {'saved': true});
    }
  }

  Future<void> _refreshTVSession() async {
    if (_tvSessionChecking) return;
    _tvSessionChecking = true;
    try {
      final session = await _nasPageCache.client.call('currentSession');
      if (!mounted) return;
      if (jsonEncode(session) != jsonEncode(_tvSession)) {
        final changed = session['namespace'] != _tvSession['namespace'];
        setState(() => _tvSession = session);
        if (changed) CinemaLanCast.instance.sessionReady();
      }
      final namespace = session['namespace'] as String? ?? '';
      if (namespace.isNotEmpty &&
          (_nasSync?.account != namespace || _nasSync?.paused == true)) {
        await _nasSync?.bind(namespace);
      }
    } catch (_) {
      // A transient network failure is not an account logout.
    } finally {
      _tvSessionChecking = false;
    }
  }

  Future<void> _tvInput({bool phone = false}) async {
    if (_tvInputOpen || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _tvInputOpen = true;
    _previewTimer?.cancel();
    _tvSearchFocus.unfocus();
    try {
      Object? response = phone
          ? CinemaTVVoiceExit.phone
          : await cinemaTVVoicePrompt(context);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final wasVoice = response is String;
      if (response == CinemaTVVoiceExit.phone) {
        response = await showDialog<String>(
          context: context,
          builder: (_) => const CinemaTVPhonePrompt(),
        );
      }
      if (!mounted ||
          response == null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (_tvDestination != _TVDestination.search) {
        _tvQuery.clear();
        _tvSubmittedQuery = '';
        _tvSearchFilter = 'all';
        await _tvSelect(_TVDestination.search);
        if (!mounted || _tvDestination != _TVDestination.search) return;
      }
      if (response == CinemaTVVoiceExit.keyboard) {
        _tvSearchFocus.requestFocus();
      } else if (response is String) {
        _tvPickQuery(response);
        if (wasVoice && _tvSearchFilter != 'nas') {
          unawaited(_tvOfferSpelling(response, _tvVoiceTicket));
        }
      }
    } finally {
      _tvInputOpen = false;
    }
  }

  Future<void> _tvOfferSpelling(String title, int ticket) async {
    if (!RegExp(r'^[\u3400-\u9fff]{2,16}$').hasMatch(title)) return;
    // Only compare on the TV. Neither the candidates nor the local history
    // are passed to a recognition service or included in a network request.
    final choices = <String>{
      if (!CinemaPlayerPreferences.read().privateMode)
        for (final item in _store.history.take(64))
          cinemaMediaBaseTitle(item.title.title),
      for (final item in _store.favorites.take(64))
        cinemaMediaBaseTitle(item.title),
      for (final item
          in _catalog.browseSnapshot?.items.take(64) ?? const <CinemaTitle>[])
        cinemaMediaBaseTitle(item.title),
    }.where((item) => item.length == title.length).toList();
    if (choices.isEmpty || choices.contains(title)) return;
    try {
      final other = await const MethodChannel('naku/tv_voice')
          .invokeMethod<String>('similarTitle', {
            'title': title,
            'choices': choices,
          });
      if (!mounted ||
          ticket != _tvVoiceTicket ||
          other == null ||
          !choices.contains(other) ||
          _tvDestination != _TVDestination.search ||
          _tvSubmittedQuery != title ||
          _tvQuery.text != title) {
        return;
      }
      setState(() => _tvSoundMatch = other);
    } on PlatformException {
      // The original search is already in flight.
    } on MissingPluginException {
      // Devices without a local transliterator keep the original query.
    }
  }

  void _tvPickQuery(String text) {
    _tvQuery.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    unawaited(_tvRunSearch(fromInput: true));
  }

  Future<void> _tvSelect(_TVDestination destination) async {
    _previewTimer?.cancel();
    if (_tvDestination == _TVDestination.search &&
        destination == _TVDestination.search) {
      _tvVoiceFocus.requestFocus();
      return;
    }
    setState(() {
      _tvDestination = destination;
      if (destination == _TVDestination.nas) _tvNASOpened = true;
    });
    if (destination == _TVDestination.nas) return;
    if (destination == _TVDestination.mine) {
      await _selectSection(_tvHistory ? _Section.history : _Section.favorites);
      if (!mounted || _tvDestination != destination) return;
      unawaited(_refreshTVSession());
      return;
    }
    // Keep the software keyboard closed until the input itself is chosen.
    // A voice search never waits for a cold movie catalogue.
    final previousQuery = _tvQuery.text;
    if (destination == _TVDestination.search) {
      _tvVoiceFocus.requestFocus();
    }
    await _selectSection(switch (destination) {
      _TVDestination.series => _Section.series,
      _TVDestination.variety => _Section.variety,
      _ => _Section.movies,
    }, browse: destination != _TVDestination.search);
    if (!mounted || _tvDestination != destination) return;
    if (destination == _TVDestination.search) {
      if (previousQuery == _tvQuery.text && previousQuery.trim().isNotEmpty) {
        await _tvRunSearch();
      }
    } else if (_catalog.searching) {
      await _browse();
    }
  }

  Future<void> _tvReturnHome() async {
    _tvSearchFocus.unfocus();
    _tvQuery.clear();
    setState(() {
      _tvSubmittedQuery = '';
      _tvSearchFilter = 'all';
    });
    await _exitSearch();
    if (!mounted) return;
    await _tvSelect(_TVDestination.home);
    if (mounted && _tvDestination == _TVDestination.home) {
      _tvHomeFocus.requestFocus();
    }
  }

  Future<void> _tvRunSearch({bool fromInput = false}) async {
    final query = _tvQuery.text.trim();
    _tvVoiceTicket++;
    setState(() {
      _tvSoundMatch = null;
      _tvSubmittedQuery = query;
      if (_tvSearchFilter == 'nas' && CinemaHistoryQuery.parse(query) != null) {
        _tvSearchFilter = 'all';
      }
    });
    if (query.isEmpty) return;
    if (fromInput) {
      // Leaving the IME at an editable field traps vertical arrows in its
      // editing shortcuts. Continue from the selected results filter instead.
      (_tvSearchResultsNav.context == null
              ? _tvSubmitFocus
              : _tvSearchResultsNav)
          .requestFocus();
    } else {
      _tvSearchFocus.unfocus();
    }
    if (_tvSearchFilter == 'nas') return;
    if (!CinemaPlayerPreferences.read().privateMode &&
        CinemaHistoryQuery.parse(query) == null) {
      _tvRecent.remove(query);
      _tvRecent.insert(0, query);
      if (_tvRecent.length > 6) _tvRecent.removeLast();
    }
    _search.text = query;
    await _runSearch();
  }

  void _tvScope(String scope) {
    _previewTimer?.cancel();
    final wasNAS = _tvSearchFilter == 'nas';
    setState(() => _tvSearchFilter = scope);
    // All three online scopes filter the very same query. Do not start a new
    // network race or drop a partial match on every left/right selection.
    if (wasNAS &&
        scope != 'nas' &&
        _tvSubmittedQuery.isNotEmpty &&
        (!_searching || _catalog.activeKeyword != _tvSubmittedQuery)) {
      _tvPickQuery(_tvSubmittedQuery);
    }
  }

  static final _tvHiddenCategory = RegExp('动漫|番剧|里番');
  bool _tvTitleVisible(CinemaTitle title) =>
      _ordinaryCategory(title.category) &&
      !_tvHiddenCategory.hasMatch(title.category);

  Future<void> _receiveFromWeb() async {
    final client = _nasPageCache.client;
    final target = await showDialog<WebCastTarget>(
      context: context,
      builder: (_) => CinemaTVWebCast(
        client: client,
        sources: () => _store.enabledSources,
        detail: _repository.detail,
        search: (source, title) =>
            webCastFilmSearch(_repository, source, title),
      ),
    );
    if (!mounted ||
        target == null ||
        ModalRoute.of(context)?.isCurrent != true ||
        client.namespace != target.namespace) {
      return;
    }
    _playTitle(
      target.title,
      target.source,
      target.road,
      target.episode,
      [target.title],
      initialPositionSeconds: target.seconds,
      autoSelectBestRoute: true,
      qualityMode: CinemaPlaybackQuality.fullHD,
    );
  }

  Widget _tvNav(
    String label,
    VoidCallback onPressed, {
    bool selected = false,
    Key? key,
    FocusNode? focusNode,
    bool autofocus = false,
  }) {
    final screen = MediaQuery.sizeOf(context).width;
    final compact = screen < 910;
    final size = compact ? 16.0 : (screen < 1120 ? 17.0 : 19.0);
    final pad = compact ? 8.0 : (screen < 1120 ? 12.0 : 17.0);
    return Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: CinemaTVFocus(
          scale: 1,
          radius: 24,
          child: TextButton(
            key: key,
            focusNode: focusNode,
            autofocus: autofocus,
            onPressed: onPressed,
            style: CinemaTVButtons.style(chosen: selected).copyWith(
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? CinemaTVButtons.focus
                    : selected
                    ? CinemaTVButtons.selected
                    : Colors.transparent,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? CinemaTVButtons.ink
                    : selected
                    ? Colors.white
                    : const Color(0xffd1d3d9),
              ),
              side: const WidgetStatePropertyAll(BorderSide.none),
              shape: const WidgetStatePropertyAll(StadiumBorder()),
              textStyle: WidgetStatePropertyAll(
                TextStyle(
                  fontFamily: 'MI_Sans_Regular',
                  fontSize: size,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
              minimumSize: const WidgetStatePropertyAll(Size(48, 42)),
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: pad, vertical: 9),
              ),
            ),
            child: key == const ValueKey('tv-nav-search') && !compact
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.search_rounded, size: 20),
                      const SizedBox(width: 5),
                      Text(label),
                    ],
                  )
                : Text(label),
          ),
        ),
      ),
    );
  }

  Widget _tvScaffold() => CallbackShortcuts(
    bindings: {
      const SingleActivator(
        LogicalKeyboardKey.contextMenu,
        includeRepeats: false,
      ): () =>
          unawaited(showCinemaTVComfort(context, _store)),
      for (final key in [
        LogicalKeyboardKey.browserSearch,
        LogicalKeyboardKey.voiceDial,
      ])
        SingleActivator(key, includeRepeats: false): () =>
            unawaited(_tvInput()),
    },
    child: PopScope<void>(
      canPop: _tvDestination == _TVDestination.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_tvDestination == _TVDestination.search) {
            unawaited(_tvReturnHome());
          } else {
            unawaited(_tvSelect(_TVDestination.home));
            _tvHomeFocus.requestFocus();
          }
        }
      },
      child: Scaffold(
        backgroundColor: CinemaTheme.background,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                color: CinemaTheme.background,
                padding: EdgeInsets.symmetric(
                  horizontal: _tvGutter,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    const Text(
                      'NAKU',
                      style: TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1,
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      'TV',
                      style: TextStyle(color: CinemaTheme.copper, fontSize: 11),
                    ),
                    SizedBox(
                      width: MediaQuery.sizeOf(context).width >= 1120 ? 28 : 12,
                    ),
                    Expanded(
                      child: FocusTraversalGroup(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _tvNav(
                                '搜索',
                                () =>
                                    unawaited(_tvSelect(_TVDestination.search)),
                                selected:
                                    _tvDestination == _TVDestination.search,
                                focusNode: _tvSearchTab,
                                key: const ValueKey('tv-nav-search'),
                              ),
                              _tvNav(
                                '首页',
                                () => unawaited(_tvSelect(_TVDestination.home)),
                                selected: _tvDestination == _TVDestination.home,
                                focusNode: _tvHomeFocus,
                                autofocus: true,
                                key: const ValueKey('tv-nav-home'),
                              ),
                              _tvNav(
                                '电影',
                                () =>
                                    unawaited(_tvSelect(_TVDestination.movies)),
                                selected:
                                    _tvDestination == _TVDestination.movies,
                                key: const ValueKey('tv-nav-movies'),
                              ),
                              _tvNav(
                                '剧集',
                                () =>
                                    unawaited(_tvSelect(_TVDestination.series)),
                                selected:
                                    _tvDestination == _TVDestination.series,
                                key: const ValueKey('tv-nav-series'),
                              ),
                              _tvNav(
                                '综艺',
                                () => unawaited(
                                  _tvSelect(_TVDestination.variety),
                                ),
                                selected:
                                    _tvDestination == _TVDestination.variety,
                                key: const ValueKey('tv-nav-variety'),
                              ),
                              _tvNav(
                                '豆瓣榜单',
                                () => unawaited(_openDouban()),
                                key: const ValueKey('tv-nav-douban'),
                              ),
                              _tvNav(
                                'NAS',
                                () => unawaited(_tvSelect(_TVDestination.nas)),
                                selected: _tvDestination == _TVDestination.nas,
                                key: const ValueKey('tv-nav-nas'),
                              ),
                              _tvNav(
                                '投屏',
                                () => unawaited(_receiveFromWeb()),
                                key: const ValueKey('tv-nav-webcast'),
                              ),
                              _tvNav(
                                '我的',
                                () => unawaited(_tvSelect(_TVDestination.mine)),
                                selected: _tvDestination == _TVDestination.mine,
                                key: const ValueKey('tv-nav-mine'),
                              ),
                              _tvNav(
                                '屏保',
                                () => unawaited(
                                  CinemaTVApplication.maybeOf(context)
                                          ?.showScreensaver() ??
                                      Future<void>.value(),
                                ),
                                key: const ValueKey('tv-nav-screensaver'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: IndexedStack(
                  index: _tvDestination == _TVDestination.nas ? 1 : 0,
                  children: [
                    TickerMode(
                      enabled: _tvDestination != _TVDestination.nas,
                      child: CinemaScrollNotifications(
                        activity: _scrollActivity,
                        child: _tvBody(),
                      ),
                    ),
                    if (_tvNASOpened)
                      TickerMode(
                        enabled: _tvDestination == _TVDestination.nas,
                        child: CinemaNASPage(
                          key: const ValueKey('tv-nas-library'),
                          embedded: true,
                          active: _tvDestination == _TVDestination.nas,
                          cache: _nasPageCache,
                          store: _store,
                          sync: _nasSync,
                          onTitleSelected: _openTVNASTitle,
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _tvBody() => switch (_tvDestination) {
    _TVDestination.home => _tvHome(),
    _TVDestination.movies ||
    _TVDestination.series ||
    _TVDestination.variety => _tvCatalogue(),
    _TVDestination.search => _tvSearchBody(),
    _TVDestination.mine => _tvMine(),
    _TVDestination.nas => const SizedBox.shrink(),
  };

  // Keep artwork stable; focus-only transforms provide depth without backdrop blur.
  double get _tvGutter =>
      (MediaQuery.sizeOf(context).width * .04).clamp(32, 64);
  int get _tvColumns => MediaQuery.sizeOf(context).width >= 1100 ? 4 : 3;
  // Leave space for the title and rating line above the bottom safe area
  // on a 960×540 logical TV. The dedicated catalogue keeps its larger grid.
  int get _tvRailColumns {
    final screen = MediaQuery.sizeOf(context).width;
    return (screen / 174).round().clamp(6, 10);
  }

  double get _tvPosterWidth =>
      (MediaQuery.sizeOf(context).width - _tvGutter * 2 + 24) / _tvRailColumns -
      24;

  SliverPadding _tvPosterSliver(List<CinemaTitle> titles) {
    final variants = _catalogView.variants;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(_tvGutter, 8, _tvGutter, 40),
      sliver: SliverGrid.builder(
        findChildIndexCallback: _tvIndices(titles),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: _tvColumns,
          childAspectRatio: .61,
          crossAxisSpacing: 24,
          mainAxisSpacing: 28,
        ),
        itemCount: titles.length,
        itemBuilder: (_, i) => KeyedSubtree(
          key: ValueKey(titles[i].key),
          child: _titleCard(
            titles[i],
            variants: variants[titles[i].key] ?? const [],
          ),
        ),
      ),
    );
  }

  int? Function(Key) _tvIndices(List<CinemaTitle> titles) {
    final indices = {
      for (final (i, title) in titles.indexed) ValueKey(title.key): i,
    };
    return (key) => indices[key];
  }

  void _tvLibraryShortcut({required bool history}) {
    _tvHistory = history;
    _tvAccount = false;
    unawaited(_tvSelect(_TVDestination.mine));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _tvDestination != _TVDestination.mine ||
          _tvHistory != history ||
          _tvAccount) {
        return;
      }
      (history ? _tvHistoryFocus : _tvFavoritesFocus).requestFocus();
    });
  }

  Widget _tvRailHeading(String heading, {bool shortcuts = false}) {
    final text = Text(
      heading,
      style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(_tvGutter, shortcuts ? 2 : 12, _tvGutter, 4),
      child: !shortcuts
          ? text
          : Row(
              children: [
                text,
                const SizedBox(width: 16),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      children: [
                        for (final item in [
                          ('voice', Icons.mic_rounded, '语音搜索',
                            () => unawaited(_tvInput())),
                          ('favorites', Icons.bookmark_border_rounded, '我的收藏',
                            () => _tvLibraryShortcut(history: false)),
                          ('history', Icons.history_rounded, '观看历史',
                            () => _tvLibraryShortcut(history: true)),
                          ('remote', Icons.tune_rounded, '播放设置',
                            () => unawaited(showCinemaTVComfort(context, _store))),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: TextButton.icon(
                              key: ValueKey('tv-quick-${item.$1}'),
                              onPressed: item.$4,
                              style: CinemaTVButtons.style(chosen: item.$1 == 'voice').copyWith(
                                side: const WidgetStatePropertyAll(BorderSide.none),
                                shape: const WidgetStatePropertyAll(StadiumBorder()),
                                padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14, vertical: 9)),
                                textStyle: const WidgetStatePropertyAll(
                                  TextStyle(
                                    fontFamily: 'MI_Sans_Regular',
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              icon: Icon(item.$2, size: 19),
                              label: Text(item.$3),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _tvRail(
    String heading,
    List<CinemaTitle> titles, {
    bool shortcuts = false,
    List<CinemaHistory>? history,
  }) {
    final screen = MediaQuery.sizeOf(context).width;
    final width = history == null
        ? _tvPosterWidth
        : ((screen - 2 * _tvGutter + 24) / (screen >= 1220 ? 3 : 2) - 24)
            .clamp(326.0, 500.0);
    final height = history == null
        ? width * 1.24 + MediaQuery.textScalerOf(context).scale(71)
        : math.max(120.0, MediaQuery.textScalerOf(context).scale(87) + 36);
    final variants = _catalogView.variants;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _tvRailHeading(heading, shortcuts: shortcuts),
        SizedBox(
          height: height + 16,
          child: ListView.separated(
            key: PageStorageKey('tv-rail-$heading'),
            padding: EdgeInsets.fromLTRB(_tvGutter, 8, _tvGutter, 8),
            scrollDirection: Axis.horizontal,
            itemCount: titles.length,
            findItemIndexCallback: _tvIndices(titles),
            separatorBuilder: (_, _) => const SizedBox(width: 24),
            itemBuilder: (_, i) => SizedBox(
              key: ValueKey(titles[i].key),
              width: width,
              child: Focus(
                canRequestFocus: false,
                onFocusChange: (active) {
                  if (active && mounted) {
                    _tvSpotlight.value = (work: titles[i].key, resume: history != null);
                  }
                },
                child: _titleCard(
                  titles[i],
                  variants: variants[titles[i].key] ?? const [],
                  tvResumeCard: history?[i],
                  onOpen: history == null
                      ? null
                      : () => _openTitle(
                          titles[i],
                          resume: _store.historyFor(titles[i]),
                        ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _tvHome() {
    // The first browse starts after the library and metadata caches load.
    // A startup error may arrive before the catalogue publishes any snapshot.
    final loading = _loading || (!_catalog.initialized && _error == null);
    final titles = _catalogView.visible
        .where(_tvTitleVisible)
        .take(16)
        .toList();
    final history = _store.history
        .where(
          (h) =>
              _tvTitleVisible(h.title) &&
              h.positionSeconds > 0 &&
              (h.durationSeconds <= 0 ||
                  h.positionSeconds < h.durationSeconds * .95),
        )
        .take(12)
        .toList();
    final shelf = CustomScrollView(
      key: const PageStorageKey('tv-home-content'),
      slivers: [
        if (history.isNotEmpty)
          SliverToBoxAdapter(
            child: _tvRail(
              '继续观看',
              history.map((h) => h.title).toList(),
              history: history,
              shortcuts: true,
            ),
          ),
        if (titles.isNotEmpty)
          SliverToBoxAdapter(
            child: _tvRail('为你推荐', titles, shortcuts: history.isEmpty),
          ),
        if (history.isEmpty && titles.isEmpty)
          SliverToBoxAdapter(child: _tvRailHeading('为你推荐', shortcuts: true)),
        if (loading && titles.isEmpty)
          SliverToBoxAdapter(
            child: Semantics(
              liveRegion: true,
              label: '正在加载推荐',
              child: ExcludeSemantics(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(_tvGutter, 24, _tvGutter, 30),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (history.isNotEmpty) ...[
                        const Text(
                          '为你推荐',
                          style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 18),
                      ],
                      Row(
                        children: [
                          for (var i = 0; i < _tvRailColumns; i++) ...[
                            if (i > 0) const SizedBox(width: 24),
                            Expanded(
                              child: AspectRatio(
                                aspectRatio: 2 / 3,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF202024),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (titles.isEmpty && !loading)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _empty(
              '片库暂时未能加载',
              '仍可从 NAS 或我的收藏继续观看。',
              action: FilledButton(
                onPressed: () => _browse(refresh: true),
                child: const Text('重试'),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
    if (titles.isEmpty && history.isEmpty) return shelf;
    final screen = MediaQuery.sizeOf(context);
    final slot = (screen.height * (history.isEmpty && screen.height <= 600 ? .335 : .414)).clamp(152.0, 460.0);
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        top: 0, left: 0, right: 0, height: slot + 12,
        child: ListenableBuilder(
          listenable: Listenable.merge([_tvSpotlight,_tvSpotlightDetail,_ratings.changes]),
          builder: (context, _) {
            final wanted = _tvSpotlight.value;
            var resume = wanted?.resume == true
                ? history.where((h) => h.title.key == wanted?.work).firstOrNull : null;
            final match = wanted?.resume == false
                ? titles.where((t) => t.key == wanted?.work).firstOrNull : null;
            if (match == null) resume ??= history.firstOrNull;
            final title = resume?.title ?? match ?? titles.first;
            final extra = _tvSpotlightDetail.value;
            final private = title.isDirectMedia || title.sourceId == cinemaNASSource.id;
            final online = !private && !_catalog.recalling && !CinemaPlayerPreferences.read().privateMode;
            return CinemaTVSpotlight(
              title:title, history:resume, gutter:_tvGutter,
              extra:extra?.key == title.key ? extra : null,
              repository:widget.artworkRepository,
              identity:online ? _ratings.peek(title)?.identity ?? const RatingIdentity() : const RatingIdentity(),
              online:online,
              poster:()=> private || (title.poster.isEmpty && title.landscapePoster.isEmpty)
                ? const SizedBox.shrink()
                : _poster(title,null,null,_catalogView.variants[title.key]??const [],const SizedBox.shrink()),
            );
          },
        ),
      ),
      Positioned.fill(top:slot,child:shelf),
    ]);
  }

  Widget _tvCatalogue() {
    final titles = _catalogView.visible.where(_tvTitleVisible).toList();
    final aggregated = _aggregates(_section) && !_searching;
    final hasMore = aggregated
        ? _aggregateFor(_section).snapshot.hasMore
        : _page < _pageCount;
    return CustomScrollView(
      key: PageStorageKey('tv-catalogue-${_tvDestination.name}'),
      slivers: [
        if (titles.isNotEmpty) _tvPosterSliver(titles),
        if (_loading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        if (!_loading && titles.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _empty(
              '暂时没有作品',
              '稍后重试，或前往 NAS 观看你的片库。',
              action: FilledButton(
                onPressed: () => _browse(refresh: true),
                child: const Text('重试'),
              ),
            ),
          ),
        if (hasMore && titles.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 32),
              child: Center(
                child: TextButton(
                  onPressed: _loading
                      ? null
                      : () => aggregated
                            ? _aggregateFor(_section).loadMore()
                            : _browse(page: _page + 1, append: true),
                  child: const Text('更多作品'),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _tvSuggestions() {
    final recent =
        _tvSearchFilter == 'nas' ||
            _tvRecent.isEmpty ||
            CinemaPlayerPreferences.read().privateMode
        ? const <String>[]
        : _tvRecent;
    final suggestions =
        _tvSearchFilter == 'nas' || recent.isNotEmpty || _searching
        ? const <String>[]
        : _catalogView.visible
              .where(_tvTitleVisible)
              .map((t) => t.title)
              .where((title) => title.trim().isNotEmpty)
              .take(8)
              .toSet()
              .take(6)
              .toList();
    final candidates = recent.isNotEmpty ? recent : suggestions;
    if (candidates.isEmpty) return const SizedBox.shrink();
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: _tvGutter, vertical: 12),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                recent.isNotEmpty ? '本次搜索' : '大家在看',
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (recent.isNotEmpty)
              TextButton.icon(
                style: CinemaTVButtons.style(),
                onPressed: () {
                  setState(_tvRecent.clear);
                  _tvVoiceFocus.requestFocus();
                },
                icon: const Icon(Icons.close_rounded, size: 20),
                label: const Text('清空'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final title in candidates)
              TextButton(
                style: CinemaTVButtons.style(),
                onPressed: () => _tvPickQuery(title),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _tvSearchBody() {
    final scope = switch (_tvSearchFilter) {
      'movie' => _Section.movies,
      'series' => _Section.series,
      'variety' => _Section.variety,
      _ => null,
    };
    final online = _tvSubmittedQuery.isNotEmpty && _tvSearchFilter != 'nas';
    final visible = !online
        ? const <CinemaTitle>[]
        : _catalogView.visible
              .where(
                (title) =>
                    _ordinaryCategory(title.category) &&
                    (scope == null || _matchesCategory(title.category, scope)),
              )
              .toList();
    final compact =
        MediaQuery.sizeOf(context).width < 860 ||
        MediaQuery.textScalerOf(context).scale(18) > 21;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final actions = CinemaTVButtons.style().copyWith(
      minimumSize: const WidgetStatePropertyAll(Size(50, 54)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      ),
    );
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            _tvGutter,
            keyboard ? 2 : 12,
            _tvGutter,
            10,
          ),
          child: Row(
            children: [
              TextButton.icon(
                key: const ValueKey('tv-search-voice'),
                focusNode: _tvVoiceFocus,
                style: actions,
                onPressed: () => unawaited(_tvInput()),
                icon: const Icon(Icons.mic_rounded, size: 25),
                label: Text(compact ? '语音' : '语音搜索'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const ValueKey('tv-search-field'),
                  controller: _tvQuery,
                  // Editing shouldn't replace a submitted set of results or
                  // cancel discovery while the IME is composing another title.
                  onChanged: (text) {
                    if (text.isEmpty && _tvSubmittedQuery.isNotEmpty) {
                      setState(() => _tvSubmittedQuery = '');
                    }
                  },
                  focusNode: _tvSearchFocus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _tvRunSearch(fromInput: true),
                  style: const TextStyle(fontSize: 20),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xff202126),
                    contentPadding: const EdgeInsets.symmetric(
                      vertical: 15,
                      horizontal: 15,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: CinemaTVButtons.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Colors.white,
                        width: 3,
                      ),
                    ),
                    hintText: compact ? '输入片名' : '搜索电影、剧集、综艺与 NAS',
                    prefixIcon: _tvSubmittedQuery.isNotEmpty
                        ? IconButton(
                            key: const ValueKey('tv-exit-search'),
                            tooltip: '返回主页',
                            onPressed: _tvReturnHome,
                            icon: const Icon(Icons.arrow_back_rounded),
                          )
                        : const Icon(Icons.search_rounded),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              TextButton(
                key: const ValueKey('tv-search-submit'),
                focusNode: _tvSubmitFocus,
                style: actions,
                onPressed: () {
                  if (_tvQuery.text.trim().isEmpty) {
                    _tvSearchFocus.requestFocus();
                  } else {
                    unawaited(_tvRunSearch(fromInput: true));
                  }
                },
                child: const Text('搜索'),
              ),
              const SizedBox(width: 12),
              TextButton.icon(
                key: const ValueKey('tv-search-phone'),
                style: actions,
                onPressed: () => unawaited(_tvInput(phone: true)),
                icon: const Icon(Icons.qr_code_rounded, size: 22),
                label: Text(compact ? '手机' : '手机输入'),
              ),
            ],
          ),
        ),
        Flexible(
          fit: FlexFit.tight,
          child: LayoutBuilder(
            builder: (context, box) {
              if (box.maxHeight < 64) return const SizedBox.shrink();
              return Column(
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: _tvGutter - 2),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            if (_tvSoundMatch case final String other
                                when online)
                              Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: TextButton.icon(
                                  key: const ValueKey('tv-sound-match'),
                                  style: CinemaTVButtons.style(),
                                  icon: const Icon(
                                    Icons.hearing_rounded,
                                    size: 18,
                                  ),
                                  label: Text('你想找《$other》？'),
                                  onPressed: () => _tvPickQuery(other),
                                ),
                              ),
                            for (final option in [
                              ('all', '全部'),
                              ('movie', '电影'),
                              ('series', '剧集'),
                              ('variety', '综艺'),
                              if (CinemaHistoryQuery.parse(_tvSubmittedQuery) ==
                                  null)
                                ('nas', 'NAS'),
                            ])
                              _tvNav(
                                option.$2,
                                () => _tvScope(option.$1),
                                selected: _tvSearchFilter == option.$1,
                                focusNode: _tvSearchFilter == option.$1
                                    ? _tvSearchResultsNav
                                    : null,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 6,
                    child: online && _loading
                        ? const Center(
                            child: LinearProgressIndicator(minHeight: 2),
                          )
                        : null,
                  ),
                  Expanded(
                    child: _tvSubmittedQuery.isEmpty
                        ? _tvSuggestions()
                        : _tvSearchFilter == 'nas'
                        ? CinemaNASPage(
                            key: ValueKey('tv-nas-search:$_tvSubmittedQuery'),
                            embedded: true,
                            initialKeyword: _tvSubmittedQuery,
                            client: _nasPageCache.client,
                            store: _store,
                            sync: _nasSync,
                            onTitleSelected: _openTVNASTitle,
                          )
                        : visible.isEmpty && !_loading
                        ? SingleChildScrollView(
                            child: _catalog.recalling
                                ? _empty('观看记录里没有找到', '试试片名、演员或剧情关键词。')
                                : _empty('没有找到在线结果', '可换个片名，或切换 NAS 搜索自己的片库。'),
                          )
                        : _tvGrid(visible, history: _catalog.recalling),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _tvGrid(List<CinemaTitle> titles, {bool history = false}) {
    final view = _catalogView;
    String slot(CinemaTitle t) =>
        _tvDestination == _TVDestination.search ? view.slotOf(t) : t.key;
    final indices = {
      for (final (i, t) in titles.indexed)
        ValueKey('poster-slot:${slot(t)}'): i,
    };
    final search = _tvDestination == _TVDestination.search;
    final more = search && _searchMore.isNotEmpty;
    return LayoutBuilder(
      builder: (context, box) {
        // Reserve caption and rating space first. A focused row needs to fit
        // between the pinned search tools and the bottom of a 540p TV canvas.
        final usable = box.maxWidth - 2 * _tvGutter;
        final caption = MediaQuery.textScalerOf(context).scale(82);
        const gap = 18.0;
        final room = math.max(caption + 84, box.maxHeight - 24);
        final idealWidth = ((room - caption) / 1.40).clamp(140.0, 295.0);
        final count = ((usable + gap) / (idealWidth + gap)).round().clamp(3, 8);
        final width = (usable + gap) / count - gap;
        final height = math.min(room, width * 1.42 + caption);
        return CustomScrollView(
          key: PageStorageKey(
            'tv-library-${_tvDestination.name}-$_tvHistory-$_tvSearchFilter-$_tvSubmittedQuery',
          ),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                _tvGutter,
                10,
                _tvGutter,
                more ? 16 : 28,
              ),
              sliver: SliverGrid.builder(
                findChildIndexCallback: (key) => indices[key],
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: count,
                  mainAxisExtent: height,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: gap,
                ),
                itemCount: titles.length,
                itemBuilder: (_, i) => KeyedSubtree(
                  key: ValueKey('poster-slot:${slot(titles[i])}'),
                  child: _titleCard(
                    titles[i],
                    variants: view.variants[titles[i].key] ?? const [],
                    onOpen: history
                        ? () => _openTitle(
                            titles[i],
                            resume: _store.historyFor(titles[i]),
                          )
                        : null,
                  ),
                ),
              ),
            ),
            if (more)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 28),
                  child: Center(
                    child: TextButton(
                      style: CinemaTVButtons.style(),
                      onPressed: _loading
                          ? null
                          : () => _runSearch(loadMore: true),
                      child: const Text('加载更多'),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _tvMine() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(26, 20, 26, 16),
        child: Row(
          children: [
            _tvNav(
              '我的收藏',
              () => setState(() {
                _tvAccount = false;
                _tvHistory = false;
                _section = _Section.favorites;
              }),
              focusNode: _tvFavoritesFocus,
              selected: !_tvAccount && !_tvHistory,
            ),
            _tvNav(
              '观看历史',
              () => setState(() {
                _tvAccount = false;
                _tvHistory = true;
                _section = _Section.history;
              }),
              focusNode: _tvHistoryFocus,
              selected: !_tvAccount && _tvHistory,
            ),
            _tvNav('账号与连接', () {
              setState(() => _tvAccount = true);
              unawaited(_refreshTVSession());
            }, selected: _tvAccount),
          ],
        ),
      ),
      Expanded(
        child: _tvAccount
            ? Padding(
                padding: const EdgeInsets.fromLTRB(32, 8, 32, 32),
                child: Container(
                  color: const Color(0xFF161618),
                  padding: const EdgeInsets.all(28),
                  child: ListView(
                    children: [
                      Text(
                        (_tvSession['namespace'] as String? ?? '').isNotEmpty
                            ? '${_tvSession['username'] ?? 'NAS 用户'} · ${_tvSession['name'] ?? '我的 NAS'}'
                            : '连接 NAS，同步你的收藏与历史',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        '收藏与观看记录会自动同步。',
                        style: TextStyle(
                          color: CinemaTheme.muted,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (_nasSync != null)
                        ListenableBuilder(
                          listenable: _nasSync!,
                          builder: (_, _) => Text(
                            _nasSync!.status,
                            style: const TextStyle(
                              color: CinemaTheme.copper,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      const SizedBox(height: 24),
                      Wrap(
                        spacing: 14,
                        runSpacing: 14,
                        children: [
                          FilledButton(
                            onPressed: () async {
                              await _openNAS();
                              await _refreshTVSession();
                            },
                            child: const Text('NAS 账号与连接'),
                          ),
                          if (_nasSync != null)
                            ListenableBuilder(
                              listenable: _nasSync!,
                              builder: (_, _) {
                                final sync = _nasSync!;
                                return OutlinedButton.icon(
                                  onPressed: sync.canSyncNow
                                      ? sync.syncNow
                                      : null,
                                  icon: sync.busy
                                      ? const SizedBox.square(
                                          dimension: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.sync),
                                  label: Text(sync.busy ? '正在同步…' : '立即同步'),
                                );
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('tv-software-update'),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const CinemaTVUpdatePage(),
                            ),
                          ),
                          icon: const Icon(Icons.system_update_alt_rounded),
                          label: const Text('软件更新'),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('tv-playback-settings'),
                          onPressed: () => showCinemaTVComfort(context, _store),
                          icon: const Icon(Icons.settings_remote_outlined),
                          label: const Text('播放与遥控器'),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => _openTools(),
                          icon: const Icon(Icons.source_outlined),
                          label: const Text('片源订阅'),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ListenableBuilder(
                          listenable: CinemaBiliAccount.shared,
                          builder: (_, _) => TextButton.icon(
                            key: const ValueKey('tv-bili-login'),
                            style: CinemaTVButtons.style(),
                            onPressed: () => showBiliLogin(context),
                            icon: const Icon(Icons.live_tv_outlined),
                            label: Text('B 站 · ${CinemaBiliAccount.shared.label}'),
                          ),
                        ),
                      ),
                      ListenableBuilder(
                        listenable: CinemaMiniClient.instance,
                        builder: (_, _) {
                          final server = CinemaMiniClient.instance;
                          final other = server.otherServerAddress;
                          if (other == null || !server.connected) return const SizedBox.shrink();
                          return Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const ValueKey('tv-mini-switch'),
                              style: CinemaTVButtons.style(),
                              onPressed: server.canSwitchServer ? () => server.switchServer() : null,
                              icon: const Icon(Icons.swap_horiz_rounded),
                              label: Text('当前 ${server.serverAddress} · 切换到 $other'),
                            ),
                          );
                        },
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ListenableBuilder(
                          listenable: _store,
                          builder: (_, _) => TextButton.icon(
                            key: const ValueKey('tv-mini-server'),
                            onPressed: () async {
                              final saved = _store.extras['miniPlaybackMode'];
                              final active = miniModes.containsKey(saved) ? saved : 'auto';
                              final mode = await showDialog<String>(
                                context: context,
                                builder: (dialog) => SimpleDialog(
                                  title: const Text('Mac mini · 原画播放'),
                                  children: [
                                    for (final option in miniModes.entries)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 3),
                                        child: TextButton.icon(
                                          autofocus: active == option.key,
                                          style: CinemaTVButtons.style(
                                            chosen: active == option.key, centered: false,
                                          ),
                                          onPressed: () => Navigator.pop(dialog, option.key),
                                          icon: Icon(active == option.key
                                              ? Icons.check_rounded : Icons.circle_outlined),
                                          label: Text(option.value),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                              if (mode != null && mounted) {
                                await _store.setExtra('miniPlaybackMode', mode);
                              }
                            },
                            icon: const Icon(Icons.dns_outlined),
                            style: CinemaTVButtons.style(),
                            label: Text("Mac mini · ${miniModes[_store.extras['miniPlaybackMode']] ?? '自动'}"),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ListenableBuilder(
                        listenable: CinemaLanCast.instance,
                        builder: (_, _) => Text(
                          CinemaLanCast.instance.displayStatus,
                          style: const TextStyle(
                            color: CinemaTheme.muted,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : Builder(
                builder: (_) {
                  final titles =
                      (_tvHistory
                              ? _store.history.map((h) => h.title)
                              : _store.favorites)
                          .where(_tvTitleVisible)
                          .toList();
                  return titles.isEmpty
                      ? _empty(
                          _tvHistory ? '还没有观看历史' : '还没有收藏',
                          '在影片详情收藏，或连接同一 NAS 账号同步已有记录。',
                        )
                      : _tvGrid(titles, history: _tvHistory);
                },
              ),
      ),
    ],
  );

  Future<CinemaTitle> _resolveTVRatingTitle(CinemaTitle title) async {
    if (title.sourceId == cinemaNASSource.id) {
      final repository = _tvNASCards ??= CinemaTVNASMetadataRepository(
        _nasPageCache.client,
      );
      final metadata = await repository.resolve(title);
      return widget.enableSearchDiscovery
          ? _ratingIdentity.resolve(metadata.title)
          : metadata.title;
    }
    return _ratingTitles.resolve(title);
  }

  Future<void> _openTVNASTitle(CinemaTitle title) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/tv/details'),
        builder: (detailsContext) => Scaffold(
          backgroundColor: CinemaTheme.background,
          body: CinemaTVNASCard(
            title: title,
            repository: _tvNASCards ??= CinemaTVNASMetadataRepository(
              _nasPageCache.client,
            ),
            builder: (_, poster) => _TitleDetails(
              title: title,
              tvPoster: poster,
              source: cinemaNASSource,
              repository: _repository,
              store: _store,
              resolvedDetail: true,
              resume: _store.historyFor(title),
              ratingsRepository: widget.ratingsRepository,
              resolveRatingsTitle: _resolveTVRatingTitle,
              artworkRepository: widget.artworkRepository,
              onRecommendationSelected: (_) {},
              onPlay:
                  (
                    detail,
                    source,
                    road,
                    episode,
                    variants,
                    manual,
                    _,
                    _,
                    _,
                    _,
                    _,
                    showPlaylist,
                  ) {
                    Navigator.of(detailsContext).pop();
                    _playTitle(
                      detail,
                      source,
                      road,
                      episode,
                      variants,
                      manualRouteSelection: manual,
                      showPlaylist: showPlaylist,
                    );
                  },
            ),
          ),
        ),
      ),
    );
  }

  Widget _desktopCinemaScaffold() {
    final media = MediaQuery.of(context);
    return Scaffold(
      key: const ValueKey('cinema-mac-home-scaffold'),
      backgroundColor: CinemaTheme.background,
      body: CinemaCanvas(
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: IndexedStack(
                  index: _section == _Section.anime ? 1 : 0,
                  children: [
                    TickerMode(
                      enabled: _section != _Section.anime,
                      child: CinemaPaneTransition(
                        destination: (_section, _showSourceManager),
                        child: CinemaScrollNotifications(
                          activity: _scrollActivity,
                          child: _section == _Section.anime
                              ? const SizedBox.shrink()
                              : _content(true, topInset: 68),
                        ),
                      ),
                    ),
                    if (_animeOpened)
                      TickerMode(
                        enabled: _section == _Section.anime,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 68),
                          child:
                              widget.animePageBuilder?.call(
                                context,
                                _section == _Section.anime,
                              ) ??
                              CinemaAnimePage(
                                searchQuery: _animeSearchQuery,
                                searchRevision: _animeSearchRevision,
                                onReturnBrowse: _exitSearch,
                                initialTab:
                                    widget.initialStartup.animeTab.index,
                                active: _section == _Section.anime,
                              ),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                  ],
                ),
              ),
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: CinemaHeaderFrost(),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SizedBox(
                  height: 68,
                  child: Row(
                    children: [
                      if (_section == _Section.settings && _showSourceManager)
                        Padding(
                          padding: const EdgeInsets.only(left: 80),
                          child: IconButton(
                            tooltip: '返回设置',
                            onPressed: () =>
                                setState(() => _showSourceManager = false),
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                        ),
                      Expanded(
                        child: Stack(
                          children: [
                            const Positioned.fill(
                              child: DragToMoveArea(child: SizedBox.expand()),
                            ),
                            Padding(
                              padding: EdgeInsets.only(
                                left:
                                    _section == _Section.settings &&
                                        _showSourceManager
                                    ? 12
                                    : 96,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: InkWell(
                                  onTap: _toggleWindowTranslucency,
                                  borderRadius: BorderRadius.circular(6),
                                  child: Text(
                                    'NAKU播放器  $_applicationVersion',
                                    key: const ValueKey('cinema-app-version'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: CinemaTheme.muted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: (media.size.width * .28).clamp(220, 340),
                        child: TextField(
                          key: const ValueKey('cinema-unified-search'),
                          controller: _search,
                          onChanged: (_) => _previewSearch(_search),
                          onSubmitted: (_) => _submitDesktopSearch(),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            hintText: _section == _Section.anime
                                ? '搜索动漫'
                                : '搜索作品或演员',
                            prefixIcon: _desktopSearchActive
                                ? IconButton(
                                    tooltip: '返回浏览',
                                    onPressed: _exitSearch,
                                    icon: const Icon(
                                      Icons.arrow_back_rounded,
                                      size: 18,
                                    ),
                                  )
                                : const Icon(Icons.search_rounded, size: 18),
                            suffixIcon:
                                ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: _search,
                                  builder: (_, value, _) => Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (value.text.isNotEmpty ||
                                          _desktopSearchActive)
                                        IconButton(
                                          tooltip: '清空搜索',
                                          onPressed: _exitSearch,
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 17,
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: '搜索',
                                        onPressed: _submitDesktopSearch,
                                        icon: const Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 17,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: const UnderlineInputBorder(
                              borderSide: BorderSide(color: Color(0x50FFFFFF)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      TextButton.icon(
                        onPressed: _openNAS,
                        icon: const Icon(Icons.dns_outlined, size: 16),
                        label: const Text('NAS 影视'),
                      ),
                      if (Theme.of(context).platform == TargetPlatform.macOS)
                        IconButton(
                          key: const ValueKey('cinema-home-display-entry'),
                          tooltip: 'Home Display',
                          onPressed: _openHomeDisplay,
                          icon: const Icon(Icons.public_rounded, size: 19),
                        ),
                      IconButton(
                        key: const ValueKey('cinema-moyu-entry'),
                        tooltip: '摸鱼',
                        onPressed: _openMoyu,
                        icon: const Text('🐟', style: TextStyle(fontSize: 20)),
                      ),
                      if (NakuDevice.canDownload)
                        IconButton(
                          tooltip: '下载管理',
                          onPressed: () =>
                              context.pushNamed(DownloadPage.routePath),
                          icon: const Icon(
                            Icons.download_for_offline_outlined,
                            size: 19,
                          ),
                        ),
                      IconButton(
                        tooltip: '网页影院',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const CinemaWebsitesPage(),
                          ),
                        ),
                        icon: const Icon(Icons.language_rounded, size: 19),
                      ),
                      IconButton(
                        tooltip: '豆瓣榜单',
                        onPressed: _openDouban,
                        icon: const Icon(Icons.leaderboard_outlined, size: 19),
                      ),
                      if (widget.enableWatchTogether)
                        ListenableBuilder(
                          listenable: _together,
                          builder: (context, _) => IconButton(
                            key: const ValueKey('watch-together-entry'),
                            tooltip: 'NAS 用户配对',
                            onPressed: () => showCinemaSyncSheet(
                              context,
                              coordinator: _together,
                            ),
                            icon: Icon(
                              Icons.people_outline_rounded,
                              size: 19,
                              color: _together.isPaired
                                  ? CinemaTheme.copper
                                  : CinemaTheme.muted,
                            ),
                          ),
                        ),
                      PopupMenuButton<String>(
                        tooltip: '更多',
                        icon: const Icon(Icons.more_horiz_rounded, size: 20),
                        onSelected: (value) {
                          switch (value) {
                            case 'sources':
                              _openSourceSettings();
                            case 'tools':
                              _openTools();
                            case 'appearance':
                              showCinemaAppearanceSheet(context);
                            case 'update':
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const NakuUpdatePage(),
                                ),
                              );
                            case 'about':
                              showAboutDialog(
                                context: context,
                                applicationName: 'NAKU播放器',
                                applicationVersion: _applicationVersion,
                                applicationLegalese: '基于 Kazumi · GPL-3.0',
                                children: [
                                  TextButton(
                                    onPressed: () => launchUrl(
                                      Uri.parse(
                                        NakuUpdateService.repositoryUrl,
                                      ),
                                    ),
                                    child: const Text('NAKU播放器源代码'),
                                  ),
                                  TextButton(
                                    onPressed: () => launchUrl(
                                      Uri.parse(
                                        'https://github.com/Predidit/Kazumi',
                                      ),
                                    ),
                                    child: const Text('查看 Kazumi 开源项目'),
                                  ),
                                  if (Platform.isMacOS) _tvMazeAttribution(),
                                ],
                              );
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'sources', child: Text('片源管理')),
                          PopupMenuItem(value: 'tools', child: Text('影视工具')),
                          PopupMenuItem(value: 'appearance', child: Text('外观')),
                          PopupMenuItem(value: 'update', child: Text('检查更新')),
                          PopupMenuItem(value: 'about', child: Text('关于 NAKU')),
                        ],
                      ),
                      const SizedBox(width: 18),
                    ],
                  ),
                ),
              ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 100,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xA6080B10)],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 16,
                child: Center(
                  child: RepaintBoundary(
                    child: CinemaNavigationIsland<_Section>(
                      key: const ValueKey('cinema-floating-island'),
                      value: _section,
                      swipeProgress: _sectionSwipe,
                      onChanged: _selectSection,
                      keyFor: (section) =>
                          ValueKey('cinema-destination-${section.name}'),
                      destinations: [
                        (_Section.movies, Icons.local_movies_outlined, '电影'),
                        (_Section.series, Icons.tv_rounded, '剧集'),
                        if (_showVariety)
                          (_Section.variety, Icons.mic_none_rounded, '综艺'),
                        if (_showAnimeDestination)
                          (_Section.anime, Icons.animation_rounded, '动漫'),
                        (
                          _Section.favorites,
                          Icons.bookmark_border_rounded,
                          '我的收藏',
                        ),
                        (_Section.history, Icons.history_rounded, '继续观看'),
                        (_Section.settings, Icons.settings_outlined, '设置'),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleWindowTranslucency() async {
    final controls = widget.windowControls ?? DesktopWindowControls.instance;
    await controls.initialize();
    if (!mounted || controls.saving) return;
    final updated = await controls.update(
      controls.preferences.copyWith(
        translucent: !controls.preferences.translucent,
      ),
    );
    if (!updated && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controls.error ?? '窗口透明度未生效，请重试。')),
      );
    }
  }

  Widget _tvMazeAttribution() => TextButton(
    onPressed: () => launchUrl(Uri.parse('https://www.tvmaze.com/api#licensing')),
    child: const Text('剧集目录 · TVmaze（CC BY-SA）'),
  );

  void _showDesktopAbout() => showAboutDialog(
    context: context,
    applicationName: 'NAKU播放器',
    applicationVersion: _applicationVersion,
    applicationLegalese: '基于 Kazumi · GPL-3.0',
    children: [
      TextButton(
        onPressed: () => launchUrl(Uri.parse(NakuUpdateService.repositoryUrl)),
        child: const Text('NAKU播放器源代码'),
      ),
      TextButton(
        onPressed: () =>
            launchUrl(Uri.parse('https://github.com/Predidit/Kazumi')),
        child: const Text('查看 Kazumi 开源项目'),
      ),
      if (Platform.isMacOS) _tvMazeAttribution(),
    ],
  );

  Future<void> _submitDesktopSearch() async {
    final submission = ++_desktopSearchRevision;
    final query = _search.text;
    if (Platform.isMacOS) {
      final item = cinemaArchiveItem(query);
      if (item != null) return _openArchiveItem(item);
    }
    final recall = CinemaHistoryQuery.parse(query) != null;
    if (_section == _Section.anime && !recall) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _animeSearchQuery = query.trim();
        ++_animeSearchRevision;
      });
      return;
    }
    if (!_isCatalog || (_section == _Section.anime && recall)) {
      final target = _catalogs[_Section.movies]!;
      final opening = _selectSection(_Section.movies, browse: false);
      final navigation = _sectionRevision;
      final generation = target.generation;
      // Show the submitted query on its destination immediately. A later
      // catalogue reply must never write through the current-page getter.
      target.search.text = query;
      await opening;
      if (!mounted ||
          submission != _desktopSearchRevision ||
          navigation != _sectionRevision ||
          !identical(target, _catalog) ||
          generation != target.generation ||
          target.search.text != query) {
        return;
      }
    }
    await _runSearch();
  }

  Widget _navigation({bool closeDrawer = false}) {
    const icons = [
      Icons.local_movies_outlined,
      Icons.tv_rounded,
      Icons.mic_none_rounded,
      Icons.animation_rounded,
      Icons.bookmark_border_rounded,
      Icons.history_rounded,
      Icons.settings_outlined,
    ];
    const labels = ['电影', '剧集', '综艺', '动漫', '我的收藏', '继续观看', '设置'];
    return ListView(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(26, 27, 24, 8),
          child: Row(
            children: [
              Icon(Icons.waves_rounded, color: CinemaTheme.copper, size: 28),
              SizedBox(width: 10),
              Text(
                'NAKU',
                style: TextStyle(
                  fontSize: 24,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (NakuDevice.isTV)
          ListenableBuilder(
            listenable: CinemaLanCast.instance,
            builder: (_, _) => Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                CinemaLanCast.instance.displayStatus,
                style: const TextStyle(fontSize: 12, color: CinemaTheme.muted),
              ),
            ),
          ),
        const SizedBox(height: 28),
        for (final section in _visibleSections) ...[
          if (section == _Section.favorites)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 13),
              child: Divider(),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            child: ListTile(
              key: ValueKey('cinema-destination-${section.name}'),
              autofocus: NakuDevice.isTV && _section == section,
              selected: _section == section,
              selectedTileColor: CinemaTheme.accent.withValues(alpha: .12),
              selectedColor: CinemaTheme.accent,
              textColor: CinemaTheme.muted,
              iconColor: CinemaTheme.muted,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              dense: true,
              leading: Icon(icons[section.index], size: 20),
              title: Text(
                labels[section.index],
                style: const TextStyle(fontSize: 14),
              ),
              onTap: () {
                if (closeDrawer) Navigator.pop(context);
                _selectSection(section);
              },
            ),
          ),
          if (section == _Section.anime)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
              child: ListTile(
                dense: true,
                textColor: CinemaTheme.muted,
                iconColor: CinemaTheme.muted,
                leading: const Icon(Icons.language_rounded, size: 20),
                title: const Text('网页影院', style: TextStyle(fontSize: 14)),
                onTap: () {
                  if (closeDrawer) Navigator.pop(context);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const CinemaWebsitesPage(),
                    ),
                  );
                },
              ),
            ),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.dns_outlined, size: 20),
            title: const Text('NAS 影视', style: TextStyle(fontSize: 14)),
            onTap: () {
              if (closeDrawer) Navigator.pop(context);
              _openNAS();
            },
          ),
        ),
        if (Theme.of(context).platform == TargetPlatform.macOS ||
            _usesMobileLayout)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.public_rounded, size: 20),
              title: const Text('Home Display', style: TextStyle(fontSize: 14)),
              onTap: () {
                if (closeDrawer) Navigator.pop(context);
                _openHomeDisplay();
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
          child: ListTile(
            key: const ValueKey('cinema-moyu-entry'),
            dense: true,
            leading: const Text('🐟', style: TextStyle(fontSize: 20)),
            title: const Text('摸鱼', style: TextStyle(fontSize: 14)),
            onTap: () {
              if (closeDrawer) Navigator.pop(context);
              _openMoyu();
            },
          ),
        ),
        if (NakuDevice.canDownload)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            child: ListTile(
              dense: true,
              leading: const Icon(
                Icons.download_for_offline_outlined,
                size: 20,
              ),
              title: const Text('下载管理', style: TextStyle(fontSize: 14)),
              onTap: () {
                if (closeDrawer) Navigator.pop(context);
                context.pushNamed(DownloadPage.routePath);
              },
            ),
          ),
        if (widget.enableWatchTogether)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            child: ListenableBuilder(
              listenable: _together,
              builder: (context, _) => ListTile(
                key: const ValueKey('watch-together-entry'),
                dense: true,
                leading: Icon(
                  Icons.people_outline_rounded,
                  size: 20,
                  color: _together.isPaired
                      ? CinemaTheme.copper
                      : CinemaTheme.muted,
                ),
                title: const Text('NAS 用户配对', style: TextStyle(fontSize: 14)),
                subtitle: _together.isPaired
                    ? Text(
                        _together.session.connected
                            ? '已配对 · ${_together.peers.length} 人在线'
                            : '已配对 · 正在重连',
                        style: const TextStyle(
                          fontSize: 10,
                          color: CinemaTheme.muted,
                        ),
                      )
                    : null,
                onTap: () {
                  if (closeDrawer) Navigator.pop(this.context);
                  showCinemaSyncSheet(this.context, coordinator: _together);
                },
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.leaderboard_outlined, size: 20),
            title: const Text('豆瓣榜单'),
            onTap: () {
              if (closeDrawer) Navigator.pop(context);
              _openDouban();
            },
          ),
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 12, 20, 25),
          child: InkWell(
            onTap: Platform.isMacOS
                ? _toggleWindowTranslucency
                : _showDesktopAbout,
            child: Text(
              'NAKU播放器  $_applicationVersion',
              key: const ValueKey('cinema-app-version'),
              style: const TextStyle(
                fontSize: 10,
                height: 1.8,
                letterSpacing: .8,
                color: CinemaTheme.muted,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _catalogSortControls({bool compact = false}) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final sort in [
              CinemaCatalogSort.popular,
              CinemaCatalogSort.latest,
              CinemaCatalogSort.rating,
            ])
              ChoiceChip(
                key: ValueKey('catalog-sort-${sort.name}'),
                label: Text(switch (sort) {
                  CinemaCatalogSort.popular =>
                    _showsFeedPopularity ? '近期热门' : '热度',
                  CinemaCatalogSort.latest => '最新',
                  CinemaCatalogSort.rating => '评分',
                }),
                selected: _currentCatalogSort == sort,
                showCheckmark: !compact,
                backgroundColor: compact ? Colors.transparent : null,
                selectedColor: compact
                    ? const Color(0x14FFFFFF)
                    : CinemaTheme.copper.withValues(alpha: .18),
                labelStyle: compact
                    ? TextStyle(
                        fontFamily: CinemaTheme.of(
                          context,
                        ).textTheme.bodyMedium?.fontFamily,
                        color: _currentCatalogSort == sort
                            ? CinemaTheme.text
                            : CinemaTheme.muted,
                        fontWeight: _currentCatalogSort == sort
                            ? FontWeight.w600
                            : FontWeight.w400,
                      )
                    : null,
                side: BorderSide.none,
                onSelected: (_) {
                  if (_currentCatalogSort == sort) return;
                  setState(() {
                    _catalogSort[_section] = sort;
                    if (sort == CinemaCatalogSort.popular &&
                        !_catalog.yearWasChosen) {
                      _catalog.filters = _catalog.filters.copyWith(year: '');
                    }
                  });
                  if (_aggregates(_section) && !_searching) {
                    unawaited(_browse());
                  } else {
                    unawaited(_preloadRatings(_section));
                  }
                },
              ),
            if (_currentCatalogSort == CinemaCatalogSort.rating)
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: const ValueKey('catalog-rating-provider'),
                  value: _scoreProvider,
                  isDense: true,
                  style: const TextStyle(fontSize: 12, color: CinemaTheme.text),
                  items: [
                    for (final provider in ['豆瓣', 'IMDb', '烂番茄'])
                      DropdownMenuItem(value: provider, child: Text(provider)),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _scoreProviders[_section] = value);
                      unawaited(_preloadRatings(_section));
                    }
                  },
                ),
              ),
            if (compact)
              Tooltip(
                message: _catalogSortExplanation,
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 15,
                    color: CinemaTheme.muted,
                  ),
                ),
              ),
            if (!compact)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  switch (_currentCatalogSort) {
                    CinemaCatalogSort.popular =>
                      _showsFeedPopularity ? '豆瓣 · 近期热门' : '片源热度',
                    CinemaCatalogSort.latest => '已加载作品 · 片源更新时间',
                    CinemaCatalogSort.rating => '已加载作品 · 评分从高到低',
                  },
                  style: const TextStyle(
                    fontSize: 11,
                    color: CinemaTheme.muted,
                  ),
                ),
              ),
          ],
        ),
        if (!compact) const SizedBox(height: 7),
        if (!compact)
          Text(
            _catalogSortExplanation,
            style: const TextStyle(
              fontSize: 11,
              height: 1.5,
              color: CinemaTheme.muted,
            ),
          ),
      ],
    ),
  );

  CinemaCatalogView get _catalogView => _viewFor(_section);

  CinemaCatalogView _viewFor(_Section section) {
    final state = _catalogs[section]!;
    final searching = state.searching;
    final sort = _catalogSort[section] ?? CinemaCatalogSort.latest;
    final provider = _scoreProviders[section] ?? '豆瓣';
    final keepFeedOrder =
        !searching &&
        (section != _Section.variety || state.filters.isEmpty) &&
        sort == CinemaCatalogSort.popular;
    return state.viewCache.resolve(
      items: state.items,
      discovery: searching && NakuDevice.unifiedCinema
          ? state.metadata
          : const [],
      search: searching && !state.recalling ? state.activeKeyword : '',
      preferredKind: searching && NakuDevice.unifiedCinema
          ? section.kind
          : null,
      filters: state.filters,
      grouped: !state.recalling && (searching || _aggregates(section)),
      sourcePriority: _store.enabledSources.map((s) => s.id).toList(),
      sort: section.kind != null && !keepFeedOrder && !state.recalling ? sort : null,
      provider: provider,
      ratingRevision: _ratingRevision,
      scoreOf: (title) => _ratings.scoreFor(title, provider),
      onBackgroundReady: Platform.isMacOS && searching
          ? () {
              if (mounted && identical(state, _catalog)) setState(() {});
            }
          : null,
    );
  }

  Widget _content(bool wide, {double topInset = 0}) {
    if (topInset > 0 && !_isCatalog) {
      return Padding(
        padding: EdgeInsets.only(top: topInset),
        child: _content(wide),
      );
    }
    if (_section == _Section.settings) {
      if (_showSourceManager) return _sourceManager(wide);
      return CinemaSettingsPage(
        navigationPreferences: _navigationPreferences,
        platform: Platform.isAndroid
            ? TargetPlatform.android
            : Platform.isMacOS
            ? TargetPlatform.macOS
            : TargetPlatform.windows,
        enabledSourceCount: _store.enabledSources
            .where((source) => source.kind == CinemaSourceKind.maccms)
            .length,
        sourceCount: _store.sources
            .where((source) => source.kind == CinemaSourceKind.maccms)
            .length,
        onSources: () => setState(() => _showSourceManager = true),
        onTools: _openTools,
        onAppearance: () => showCinemaAppearanceSheet(context),
        onUpdates: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const NakuUpdatePage())),
      );
    }
    if (_section == _Section.favorites || _section == _Section.history) {
      return CinemaUnifiedLibrary(
        key: ValueKey(_section),
        store: _store,
        anime: _animeLibrary,
        history: _section == _Section.history,
        filters: _catalog.filters,
        onFilters: (value) => setState(() => _catalog.filters = value),
        titleCard: _titleCard,
        poster: _poster,
        onCinemaPlay: (record) => _openTitle(record.title, resume: record),
        onAnimePlay: _openAnimeHistory,
        sourceName: (id) => _findSource(id)?.name ?? '已移除的片源',
      );
    }
    final padding = wide ? 36.0 : 18.0;
    final searching = _searching;
    final aggregated = _aggregates(_section) && !searching;
    final snapshot = aggregated ? _aggregateFor(_section).snapshot : null;
    final view = _catalogView;
    final searchGroups = view.groups;
    final representatives = view.representatives;
    final unified = searching && NakuDevice.unifiedCinema;
    final visibleItems = view.visible;
    final variantsByKey = view.variants;
    final immersive = wide && (Platform.isMacOS || NakuDevice.isTV);
    final compactCatalog = immersive || _usesMobileLayout || Platform.isMacOS;
    final featured = immersive && aggregated && visibleItems.length >= 8
        ? visibleItems.take(4).toList()
        : <CinemaTitle>[];
    final featuredKeys = featured.map((title) => title.key).toSet();
    final wallItems = featured.isEmpty
        ? visibleItems
        : visibleItems
              .where((title) => !featuredKeys.contains(title.key))
              .toList();
    final wallIndices = {
      for (final (index, title) in wallItems.indexed)
        ValueKey('poster-slot:${view.slotOf(title)}'): index,
    };
    final wallChildren = SliverChildBuilderDelegate(
      (context, index) {
        final title = wallItems[index];
        return KeyedSubtree(
          key: ValueKey('poster-slot:${view.slotOf(title)}'),
          child: _titleCard(
            title,
            variants: variantsByKey[title.key] ?? const [],
            onOpen: _catalog.recalling
                ? () => _openTitle(title, resume: _store.historyFor(title))
                : null,
          ),
        );
      },
      childCount: wallItems.length,
      findChildIndexCallback: (key) => wallIndices[key],
    );
    // Keep this widget stable across scroll-only sliver constraint updates.
    final featuredWall = featured.isEmpty
        ? null
        : CinemaFeaturedWall(
            key: ValueKey('cinema-featured-${_section.name}'),
            topInset: topInset,
            titles: featured,
            posterFallback: (title) => _poster(
              title,
              null,
              null,
              variantsByKey[title.key] ?? const [],
              const ColoredBox(color: Color(0xFF111113)),
            ),
            artworkRepository: widget.artworkRepository,
            artworkChanges: _ratings.changes,
            artworkIdentity: (title) =>
                _ratings.peek(title)?.identity ?? const RatingIdentity(),
            onOpen: (title) => _openTitle(
              title,
              variants: variantsByKey[title.key] ?? const [],
            ),
            statusBuilder: (title) => Align(
              alignment: Alignment.centerLeft,
              child: CinemaResourceBadge(
                title: title,
                sources: _activeSources,
                variants: variantsByKey[title.key] ?? const [],
                service: _resources,
                compact: Platform.isMacOS && !NakuDevice.isTV,
              ),
            ),
          );
    return CustomScrollView(
      key: PageStorageKey(_catalogViewportKey),
      slivers: [
        if (featured.isEmpty && topInset > 0)
          SliverToBoxAdapter(child: SizedBox(height: topInset)),
        if (featuredWall != null)
          SliverLayoutBuilder(
            builder: (context, constraints) => SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: ConstrainedBox(
                  // The 60px floating navigation sits 16px from the bottom.
                  // Leave another 20px so the hero action stays clear of it.
                  constraints: BoxConstraints(
                    maxHeight: (constraints.viewportMainAxisExtent - 96).clamp(
                      0.0,
                      double.infinity,
                    ),
                  ),
                  child: featuredWall,
                ),
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(padding, 0, padding, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (searching && !_usesMobileLayout)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(
                      children: [
                        TextButton.icon(
                          key: const ValueKey('cinema-exit-search'),
                          onPressed: _exitSearch,
                          icon: const Icon(Icons.arrow_back_rounded, size: 18),
                          label: const Text('返回浏览'),
                        ),
                        if (unified) ...[
                          const Spacer(),
                          if (visibleItems.isNotEmpty)
                            Text(
                              '${visibleItems.length} 部作品',
                              style: const TextStyle(
                                fontSize: 12,
                                color: CinemaTheme.muted,
                              ),
                            ),
                          if (_sourceStatus.isNotEmpty)
                            PopupMenuButton<void>(
                              tooltip: '搜索片源状态',
                              icon: const Icon(
                                Icons.info_outline_rounded,
                                size: 17,
                                color: CinemaTheme.muted,
                              ),
                              itemBuilder: (_) => [
                                for (final entry in _sourceStatus.entries)
                                  PopupMenuItem<void>(
                                    enabled: false,
                                    child: Text(
                                      '${entry.key} · ${entry.value}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: CinemaTheme.text,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ],
                    ),
                  ),
                if (aggregated) ...[
                  Row(
                    children: [
                      Text(
                        compactCatalog ? _heading : '全部片源',
                        style: TextStyle(
                          color: CinemaTheme.muted,
                          fontSize: 13,
                        ),
                      ),
                      const Spacer(),
                      if (compactCatalog) _catalogStatusMenu(snapshot!),
                      Text(
                        '${searchGroups.length} 部作品',
                        style: const TextStyle(
                          color: CinemaTheme.muted,
                          fontSize: 12,
                        ),
                      ),
                      IconButton(
                        tooltip: '刷新',
                        onPressed: _loading
                            ? null
                            : () => _browse(refresh: true),
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),
                  if (!compactCatalog) ...[
                    Text(
                      snapshot!.message,
                      style: const TextStyle(
                        color: CinemaTheme.muted,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      children: [
                        for (final status in snapshot.sources)
                          Tooltip(
                            message:
                                status.error ??
                                (status.yearUnsupported
                                    ? '此源未按年份返回，已排除不匹配内容'
                                    : status.source.name),
                            child: Text(
                              '${status.source.name} · ${status.loading
                                  ? '读取中'
                                  : status.error != null
                                  ? '暂不可用'
                                  : status.yearUnsupported
                                  ? '待匹配'
                                  : status.loadedCount > 0
                                  ? '${status.loadedCount}'
                                  : snapshot.usesMetadataDiscovery
                                  ? '按作品匹配'
                                  : '暂无内容'}',
                              style: TextStyle(
                                fontSize: 10,
                                color: status.loading
                                    ? CinemaTheme.copper
                                    : CinemaTheme.muted,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
                if (!_searching && !aggregated)
                  Row(
                    children: [
                      Text(
                        '片源目录',
                        style: const TextStyle(
                          color: CinemaTheme.muted,
                          fontSize: 13,
                        ),
                      ),
                      const Spacer(),
                      if (_source != null)
                        DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _source!.id,
                            items: _activeSources
                                .where((s) => s.kind == CinemaSourceKind.maccms)
                                .map(
                                  (s) => DropdownMenuItem(
                                    value: s.id,
                                    child: Text(
                                      s.name,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (id) {
                              _changed(_catalog, () {
                                _source = _findSource(id!);
                                _categories = [];
                                _categoryId = null;
                              });
                              _browse();
                            },
                          ),
                        ),
                      IconButton(
                        tooltip: '刷新',
                        onPressed: _loading
                            ? null
                            : () => _browse(page: _page, refresh: true),
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),
                if (_searching && !_usesMobileLayout && !unified)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _sourceStatus.entries
                        .map(
                          (e) => Tooltip(
                            message: e.value,
                            child: Chip(
                              label: Text(
                                '${e.key} · ${e.value.startsWith('连接失败') ? '连接失败' : e.value}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              avatar: Icon(
                                e.value.startsWith('连接失败')
                                    ? Icons.error_outline
                                    : Icons.hub_outlined,
                                size: 14,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                if (_searching && _items.isNotEmpty && !unified)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      '${searchGroups.length} 部作品 · ${_items.length} 个片源版本，进入详情切换片源',
                      style: const TextStyle(
                        fontSize: 12,
                        color: CinemaTheme.muted,
                      ),
                    ),
                  ),
                if (!_searching && !aggregated && _visibleCategories.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: SizedBox(
                      height: 38,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: _visibleCategories
                            .map(
                              (c) => Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(
                                    c.name,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  selected: c.id == _categoryId,
                                  onSelected: (_) {
                                    _changed(
                                      _catalog,
                                      () => _categoryId = c.id,
                                    );
                                    _browse();
                                  },
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                CinemaFilterBar(
                  compact: compactCatalog,
                  variety: !_searching && _section == _Section.variety,
                  value: _catalog.filters,
                  items: aggregated ? representatives : _items,
                  onChanged: _changeCatalogueFilters,
                  scope: _catalog.recalling
                      ? '观看记录'
                      : _searching
                      ? '当前搜索结果'
                      : aggregated
                      ? '聚合目录'
                      : '已加载片源目录',
                ),
                if (_showsCatalogSort && !_catalog.recalling)
                  _catalogSortControls(compact: compactCatalog),
                if (_searching && !_catalog.recalling) _discoveryResults(unified: unified),
                if (_section == _Section.anime &&
                    !_searching &&
                    !Platform.isMacOS)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      '搜索同时查询动漫规则与影视接口；上方分类来自当前片源。',
                      style: TextStyle(
                        color: CinemaTheme.muted.withValues(alpha: .85),
                        fontSize: 11,
                      ),
                    ),
                  ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: 20),
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
              ],
            ),
          ),
        ),
        if (_error != null && visibleItems.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(padding, 0, padding, 16),
              child: Row(
                children: [
                  const Icon(
                    Icons.cloud_off_outlined,
                    size: 18,
                    color: CinemaTheme.muted,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '暂时无法刷新，保留上次加载的内容。',
                      style: TextStyle(color: CinemaTheme.muted),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _searching
                        ? _runSearch()
                        : _browse(page: _page, refresh: true),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ),
        if (_error != null && _items.isEmpty && visibleItems.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _empty(
              '暂时未能连接',
              _error!,
              action: FilledButton.tonal(
                onPressed: () =>
                    _searching ? _runSearch() : _browse(refresh: true),
                child: const Text('重新尝试'),
              ),
            ),
          )
        else if (visibleItems.isEmpty && !_loading)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _empty(
              _catalog.recalling ? '观看记录里没有找到' : '暂时没有结果',
              _catalog.recalling
                  ? '试试片名、演员或剧情关键词。'
                  : aggregated
                  ? '当前条件暂未返回作品，可调整筛选、继续加载或刷新重试。'
                  : !_catalog.filters.isEmpty
                  ? '已加载内容没有符合筛选的作品，可重置筛选或继续加载后续页。'
                  : _searching
                  ? '可从相关作品查找线路，或在片源管理启用其他来源。'
                  : '当前片源在这个分类暂未返回内容，可切换分类或片源。',
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padding, 0, padding, 28),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                final columns =
                    (constraints.crossAxisExtent / (immersive ? 205 : 165))
                        .floor()
                        .clamp(2, immersive ? 7 : 6);
                return SliverGrid(
                  delegate: wallChildren,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 18,
                    mainAxisSpacing: 24,
                    childAspectRatio: immersive ? .57 : .51,
                  ),
                );
              },
            ),
          ),
        if (aggregated && snapshot!.hasMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 28),
              child: Center(
                child: OutlinedButton.icon(
                  onPressed: _loading
                      ? null
                      : () => _aggregateFor(_section).loadMore(),
                  icon: const Icon(Icons.expand_more_rounded),
                  label: const Text('加载更多作品'),
                ),
              ),
            ),
          ),
        if (_searching && _searchMore.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 28),
              child: Center(
                child: OutlinedButton.icon(
                  onPressed: _loading ? null : () => _runSearch(loadMore: true),
                  icon: const Icon(Icons.expand_more),
                  label: const Text('加载更多搜索结果'),
                ),
              ),
            ),
          ),
        if (!aggregated &&
            !_searching &&
            !_catalog.filters.isEmpty &&
            _page < _pageCount)
          SliverToBoxAdapter(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: OutlinedButton.icon(
                  onPressed: _loading
                      ? null
                      : () => _browse(page: _page + 1, append: true),
                  icon: const Icon(Icons.filter_alt_outlined),
                  label: const Text('继续筛选后续页'),
                ),
              ),
            ),
          ),
        if (!aggregated && !_searching && _items.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 28),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: '上一页',
                    onPressed: _page > 1 && !_loading
                        ? () => _browse(page: _page - 1)
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    '$_page / $_pageCount',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CinemaTheme.muted,
                    ),
                  ),
                  IconButton(
                    tooltip: '下一页',
                    onPressed: _page < _pageCount && !_loading
                        ? () => _browse(page: _page + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
          ),
        if (immersive) const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }

  Widget _poster(
    CinemaTitle title,
    double? width,
    double? height, [
    List<CinemaTitle> variants = const [],
    Widget? empty,
  ]) {
    final placeholder = empty ?? _posterFallback(title.title);
    final portraits = {
      for (final item in [title, ...variants])
        if (item.poster.isNotEmpty) item.poster,
    };
    final urls = {
      ...portraits,
      for (final item in [title, ...variants])
        if (item.landscapePoster.isNotEmpty) item.landscapePoster,
    }.toList();
    Widget load(int index, int decodeWidth) {
      // A landscape fallback fills the tall frame by cropping both sides.
      // Keep its original decoding ceiling so the centre crop stays sharp.
      final imageWidth = NakuDevice.isTV && index >= portraits.length
          ? 640
          : decodeWidth;
      if (_catalog.recalling) {
        if (index == urls.length) return placeholder;
        return FutureBuilder(
          future: ProxyAwareImageCacheManager.cinemaInstance.getFileFromCache(urls[index]),
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) return placeholder;
            final file = snapshot.data?.file;
            if (file == null) return load(index + 1, decodeWidth);
            return Image.file(
              file,
              fit: BoxFit.cover,
              cacheWidth: imageWidth,
              errorBuilder: (_, _, _) => load(index + 1, decodeWidth),
            );
          },
        );
      }
      if (index == urls.length) {
        final grant = _repository.fallbackPoster(title);
        if (grant == null) return placeholder;
        return FutureBuilder<String>(
          future: grant,
          builder: (context, snapshot) {
            final url = snapshot.data;
            if (url == null || url.isEmpty) return placeholder;
            return CachedNetworkImage(
              imageUrl: url,
              cacheKey: 'catalog-poster:${title.key}:$url',
              cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
              memCacheWidth: decodeWidth,
              fit: BoxFit.cover,
              placeholder: (_, _) => placeholder,
              errorWidget: (_, _, _) => placeholder,
            );
          },
        );
      }
      return CachedNetworkImage(
        cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
        memCacheWidth: imageWidth,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        imageUrl: urls[index],
        fit: BoxFit.cover,
        placeholder: (_, _) => placeholder,
        errorWidget: (_, _, _) => load(index + 1, decodeWidth),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: width,
        height: height,
        child: NakuDevice.isTV
            ? cinemaTVSizedPoster((pixels) => load(0, pixels))
            : load(0, 480),
      ),
    );
  }

  Widget _posterFallback(String name) => LayoutBuilder(
    builder: (context, bounds) => bounds.maxWidth < 96 || bounds.maxHeight < 100
        ? ColoredBox(
            color: CinemaTheme.raised,
            child: Center(
              child: Icon(
                Icons.local_movies_outlined,
                size: 24,
                color: CinemaTheme.accent,
              ),
            ),
          )
        : Container(
            color: CinemaTheme.raised,
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.local_movies_outlined,
                  color: CinemaTheme.accent,
                  size: 30,
                ),
                const SizedBox(height: 15),
                Flexible(child: Text(
                  name,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: CinemaTheme.muted,
                    fontSize: 13,
                  ),
                )),
              ],
            ),
          ),
  );

  Widget _posterCardSurface({required Widget child}) =>
      Platform.isMacOS || NakuDevice.isTV
      ? child
      : CinemaGlass(
          blur: false,
          radius: 14,
          padding: const EdgeInsets.all(7),
          child: child,
        );

  Widget _catalogStatusMenu(CinemaAggregateSnapshot snapshot) =>
      PopupMenuButton<void>(
        tooltip: '片源状态',
        icon: const Icon(
          Icons.info_outline_rounded,
          size: 17,
          color: CinemaTheme.muted,
        ),
        itemBuilder: (_) => [
          PopupMenuItem<void>(
            enabled: false,
            child: SizedBox(
              width: 340,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    snapshot.message,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CinemaTheme.text,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final status in snapshot.sources)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Tooltip(
                        message: status.error ?? status.source.name,
                        child: Text(
                          '${status.source.name} · ${status.loading
                              ? '读取中'
                              : status.error != null
                              ? '暂不可用'
                              : status.yearUnsupported
                              ? '待匹配'
                              : status.loadedCount > 0
                              ? '${status.loadedCount}'
                              : snapshot.usesMetadataDiscovery
                              ? '按作品匹配'
                              : '暂无内容'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: CinemaTheme.muted,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );

  Widget _titleCard(
    CinemaTitle title, {
    List<CinemaTitle> variants = const [],
    VoidCallback? onOpen,
    CinemaHistory? tvResumeCard,
  }) {
    if (NakuDevice.isTV && !_catalog.recalling && title.sourceId == cinemaNASSource.id) {
      return CinemaTVNASCard(
        key: ValueKey('tv-nas-card:${title.key}'),
        title: title,
        repository: _tvNASCards ??= CinemaTVNASMetadataRepository(
          _nasPageCache.client,
        ),
        builder: (resolved, poster) => _resolvedTitleCard(
          resolved,
          variants: variants,
          onOpen: onOpen,
          nasPoster: poster,
          tvResumeCard: tvResumeCard,
        ),
      );
    }
    return _resolvedTitleCard(
      title, variants: variants, onOpen: onOpen, tvResumeCard: tvResumeCard,
    );
  }

  Widget _resolvedTitleCard(
    CinemaTitle title, {
    List<CinemaTitle> variants = const [],
    VoidCallback? onOpen,
    Widget? nasPoster,
    CinemaHistory? tvResumeCard,
  }) {
    if (tvResumeCard != null && onOpen != null) {
      return CinemaTVFocus(
        child: _CinemaPosterLink(
          work: title.key,
          linkKey: ValueKey('title-card:${title.key}'),
          quietHover: false,
          onActive: (selected) => _focusTVHistory(title, selected),
          onOpen: (_) => onOpen(),
          child: CinemaTVResumeTile(
            history: tvResumeCard,
            title: cinemaMediaBaseTitle(title.title),
            poster: nasPoster ?? _poster(title, null, null, variants),
            ratings: title.isDirectMedia || _catalog.recalling
                ? null
                : CinemaCardRatings(
                    title: title,
                    onlyAvailable: _tvDestination == _TVDestination.home,
                    repository: _ratings,
                    resolveTitle: _resolveTVRatingTitle,
                  ),
          ),
        ),
      );
    }
    final desktop = Platform.isMacOS && !NakuDevice.isTV;
    final watchProgramme = !_catalog.recalling && CinemaProgramme.instance.accepts(title);
    Widget badge(String text) => text.isEmpty
        ? const SizedBox.shrink()
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .8),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: NakuDevice.isTV ? 14 : 10,
                color: Colors.white,
              ),
            ),
          );
    final sourceCount = NakuDevice.isTV ? 0 : variants
        .where(
          (v) =>
              v.sourceId != 'douban-discovery' &&
              v.sourceId != originalCatalogSource.id,
        )
        .map((v) => v.sourceId)
        .toSet()
        .length;
    final metadata = [
      title.year,
      if (NakuDevice.isTV)
        _tvDisplayCategory(title.category)
      else if (sourceCount > 1 && (!desktop || _searching))
        '$sourceCount 个片源'
      else if (desktop)
        title.genres.split(RegExp(r'[/,，、|]')).first.trim()
      else if (title.sourceId != 'douban-discovery')
        _findSource(title.sourceId)?.name ?? title.category,
    ].where((s) => s.isNotEmpty).join(' · ');
    // The spotlight already shows the year and genre. Keep enough space for
    // the name and three scores in the compact recommendation row.
    final recommendation = NakuDevice.isTV && !_searching &&
        _tvDestination == _TVDestination.home && !_catalog.recalling;
    // Keep type and scores clear of the TV focus stroke.
    final labels = <Widget>[
      SizedBox(height: recommendation ? 6 : 10),
      Text(
        cinemaMediaBaseTitle(title.title),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: recommendation ? 16 : NakuDevice.isTV ? 18 : 13,
          fontWeight: FontWeight.w600,
        ),
      ),
      if (!recommendation && (metadata.isNotEmpty || desktop)) ...[
        const SizedBox(height: 4),
        if (metadata.isEmpty)
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(11) * 1.32,
          )
        else
          Text(
            metadata,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: NakuDevice.isTV ? 14 : 11,
              height: desktop ? 1.32 : null,
              color: CinemaTheme.muted,
            ),
          ),
      ],
      const SizedBox(height: 5),
      if (!title.isDirectMedia && !_catalog.recalling)
        CinemaCardRatings(
          title: title,
          onlyAvailable: desktop ||
              (NakuDevice.isTV && _tvDestination == _TVDestination.home),
          repository: _ratings,
          resolveTitle: NakuDevice.isTV
              ? _resolveTVRatingTitle
              : _ratingTitles.resolve,
        ),
    ];
    final captions = NakuDevice.isTV
        ? <Widget>[
            Padding(
              padding: recommendation
                  ? const EdgeInsets.fromLTRB(6, 0, 6, 6)
                  : const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: labels,
              ),
            ),
          ]
        : labels;
    return CinemaTVFocus(
      child: _CinemaPosterLink(
        work: title.key,
        onActive: onOpen != null
            ? (selected) => _focusTVHistory(title, selected)
            : (selected) => _warmSelection(title, selected),
        linkKey: _searching ? null : ValueKey('title-card:${title.key}'),
        quietHover: desktop,
        onOpen: (origin) {
          if (onOpen == null) _warmSelection(title, true, open: true);
          if (onOpen != null) {
            onOpen();
          } else {
            unawaited(
              _openTitle(title, variants: variants, presentationOrigin: origin),
            );
          }
        },
        child: KeyedSubtree(
          key: _searching ? ValueKey('title-card:${title.key}') : null,
          child: KeyedSubtree(
            key: _searching && title.sourceId == originalCatalogSource.id
                ? ValueKey('discovery-title:${title.id}')
                : null,
            child: _posterCardSurface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: CinemaPosterLift(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _poster(title, null, null, variants),
                          if (nasPoster != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(9),
                              child: nasPoster,
                            ),
                          if (!_catalog.recalling && !NakuDevice.isTV &&
                              (title.sourceId == 'douban-discovery' ||
                                  (_isCatalog && !_searching)))
                            Positioned(
                              top: 8,
                              left: 8,
                              right: 8,
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: CinemaResourceBadge(
                                  title: title,
                                  sources: _activeSources,
                                  variants: variants,
                                  service: _resources,
                                  compact: desktop,
                                ),
                              ),
                            ),
                          if (watchProgramme ||
                              !NakuDevice.isTV && title.remarks.isNotEmpty)
                            Positioned(
                              bottom: 8,
                              left: 8,
                              right: 8,
                              child: Align(
                                alignment: Alignment.bottomRight,
                                child: watchProgramme
                                    ? CinemaProgrammeBadge(
                                        title: title,
                                        builder: badge,
                                      )
                                    : badge(title.remarks),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  ...captions,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(String title, String description, {Widget? action}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(35),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.waves_rounded,
              color: CinemaTheme.copper,
              size: 45,
            ),
            const SizedBox(height: 22),
            Text(title, style: const TextStyle(fontSize: 21)),
            const SizedBox(height: 12),
            Text(
              description,
              textAlign: TextAlign.center,
              style: const TextStyle(
                height: 1.8,
                fontSize: 12,
                color: CinemaTheme.muted,
              ),
            ),
            if (action != null) ...[const SizedBox(height: 22), action],
          ],
        ),
      ),
    ),
  );

  Widget _sourceManager(bool wide) {
    final sources = _store.sources
        .where((s) => s.kind == CinemaSourceKind.maccms)
        .toList();
    return ReorderableListView(
      buildDefaultDragHandles: false,
      onReorderItem: (oldIndex, newIndex) async {
        final ids = sources.map((s) => s.id).toList();
        ids.insert(newIndex, ids.removeAt(oldIndex));
        try {
          await _store.reorderMovieSources(ids);
        } catch (error) {
          if (mounted) _toast('保存顺序失败：$error');
        }
      },
      padding: EdgeInsets.fromLTRB(wide ? 36 : 18, 8, wide ? 36 : 18, 36),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('片源管理', style: TextStyle(fontSize: 21)),
              ),
              FilledButton.icon(
                onPressed: () => _editSource(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加接口'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _health.probing
                    ? _health.cancelProbes
                    : () => checkCinemaSourceConnections(
                        _health,
                        _repository,
                        sources,
                      ),
                icon: Icon(
                  _health.probing
                      ? Icons.stop_circle_outlined
                      : Icons.monitor_heart_outlined,
                ),
                label: Text(
                  _health.probing
                      ? '停止检测 ${_health.completed}/${_health.total}'
                      : '检测全部片源',
                ),
              ),
              OutlinedButton.icon(
                onPressed: _openTools,
                icon: const Icon(Icons.rss_feed),
                label: const Text('订阅与批量导入'),
              ),
            ],
          ),
          if (_health.probing) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          const Text(
            '检测会分别连接目录、读取视频样片。拖动手柄可调整片源顺序。',
            style: TextStyle(
              fontSize: 12,
              height: 1.8,
              color: CinemaTheme.muted,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            MacOSSystemProxy.description,
            style: const TextStyle(fontSize: 11, color: CinemaTheme.muted),
          ),
          const SizedBox(height: 22),
        ],
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: () => context.pushNamed('/settings/plugin/'),
                icon: const Icon(Icons.data_object, size: 18),
                label: const Text('动漫规则管理'),
              ),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse('https://www.xn--kivn76b41nnhi.com/'),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('打开你提供的影视网站 ↗'),
              ),
            ],
          ),
          const SizedBox(height: 30),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: CinemaTheme.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Netflix 官方观看', style: TextStyle(fontSize: 16)),
                const SizedBox(height: 8),
                const Text(
                  'Netflix 官方内容仍需在受支持的浏览器中使用你的订阅观看。NAKU播放器的第三方片源不等同于 Netflix 官方接口。',
                  style: TextStyle(
                    color: CinemaTheme.muted,
                    fontSize: 12,
                    height: 1.8,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.parse('https://www.netflix.com/'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: const Text('前往 Netflix ↗'),
                ),
              ],
            ),
          ),
        ],
      ),
      children: [
        for (final (index, source) in sources.indexed)
          Container(
            key: ValueKey('source-order:${source.id}'),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: CinemaTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Platform.isMacOS
                  ? null
                  : Border.all(color: CinemaTheme.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  ReorderableDragStartListener(
                    index: index,
                    child: Tooltip(
                      message: '拖动调整播放优先级',
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          color: CinemaTheme.copper,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          source.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '目录  ${_health.connectionLabel(source)}${_health.cooling(source) ? ' · 稍后重试' : ''}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: CinemaTheme.muted,
                          ),
                        ),
                        Text(
                          '视频  ${_health.connectionLabel(source, media: true)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: CinemaTheme.muted,
                          ),
                        ),

                        Text(
                          source.kind == CinemaSourceKind.maccms
                              ? (_health.probeStage(source) ??
                                    Uri.tryParse(source.url)?.host ??
                                    '')
                              : 'Kazumi 动漫规则 · ${source.url}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: CinemaTheme.muted,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '检测此片源',
                    icon: const Icon(Icons.network_check_outlined, size: 18),
                    onPressed: _health.probing
                        ? null
                        : () => checkCinemaSourceConnections(
                            _health,
                            _repository,
                            [source],
                          ),
                  ),
                  IconButton(
                    tooltip: '健康记录',
                    icon: const Icon(Icons.monitor_heart_outlined, size: 19),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text('${source.name} · 健康记录'),
                        content: SizedBox(
                          width: 520,
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final media in [false, true]) ...[
                                  Text(media ? '实际视频' : '目录接口'),
                                  if (_health
                                      .history(source, media: media)
                                      .isEmpty)
                                    const Text('尚无记录'),
                                  for (final event in _health.history(
                                    source,
                                    media: media,
                                  ))
                                    ListTile(
                                      dense: true,
                                      leading: Icon(
                                        event.ok
                                            ? Icons.check_circle_outline
                                            : Icons.error_outline,
                                        color: event.ok
                                            ? CinemaTheme.copper
                                            : CinemaTheme.muted,
                                      ),
                                      title: Text(event.label),
                                      subtitle: Text(
                                        '${event.checkedAt.toLocal()}',
                                      ),
                                    ),
                                  const Divider(),
                                ],
                              ],
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_health.cooling(source))
                    IconButton(
                      tooltip: '解除临时冷却并重试',
                      onPressed: () => _health.restore(source),
                      icon: const Icon(Icons.restart_alt),
                    ),
                  Switch(
                    value: source.enabled,
                    onChanged: (enabled) async {
                      try {
                        await _store.saveSource(
                          source.copyWith(enabled: enabled),
                        );
                      } catch (e) {
                        _toast('$e');
                      }
                    },
                  ),
                  IconButton(
                    tooltip: '编辑',
                    onPressed: () => _editSource(source),
                    icon: const Icon(Icons.edit_outlined, size: 19),
                  ),
                  IconButton(
                    tooltip: '移除此片源',
                    onPressed: () async {
                      try {
                        await _store.removeSource(source.id);
                        if (!mounted) return;
                        KazumiDialog.showToast(
                          context: context,
                          message: '已移除 ${source.name}',
                          showActionButton: true,
                          actionLabel: '撤销',
                          onActionPressed: () async {
                            try {
                              await _store.saveSource(source);
                            } catch (error) {
                              if (mounted) _toast('恢复片源失败：$error');
                            }
                          },
                        );
                      } catch (e) {
                        _toast('$e');
                      }
                    },
                    icon: const Icon(Icons.remove_circle_outline, size: 19),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _editSource([CinemaSource? source]) async {
    if (source?.kind == CinemaSourceKind.kazumi) {
      await _importRules(existing: source);
      return;
    }
    final name = TextEditingController(text: source?.name ?? '');
    final url = TextEditingController(text: source?.url ?? '');
    String? error;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(source == null ? '添加影视接口' : '编辑片源'),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: '名称'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: url,
                  decoration: InputDecoration(
                    labelText: '接口地址',
                    hintText: 'https://example.com/api.php/provide/vod',
                    errorText: error,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  '支持标准 MacCMS V10 JSON 接口。请填写接口地址，而不是网站首页。',
                  style: TextStyle(color: CinemaTheme.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final uri = Uri.tryParse(url.text.trim());
                if (name.text.trim().isEmpty ||
                    uri == null ||
                    !['http', 'https'].contains(uri.scheme) ||
                    uri.host.isEmpty) {
                  setDialogState(() {
                    error = '请填写名称及有效的 HTTP / HTTPS 接口地址';
                  });
                  return;
                }
                try {
                  await _store.saveSource(
                    source == null
                        ? CinemaSource(
                            id: 'custom-${DateTime.now().microsecondsSinceEpoch}',
                            name: name.text.trim(),
                            kind: CinemaSourceKind.maccms,
                            url: uri.toString(),
                          )
                        : source.copyWith(
                            name: name.text.trim(),
                            url: uri.toString(),
                          ),
                  );
                  if (context.mounted) Navigator.pop(context);
                } catch (e) {
                  setDialogState(() {
                    error = '$e';
                  });
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    url.dispose();
  }

  Future<void> _importRules({CinemaSource? existing}) async {
    final controller = TextEditingController(
      text: existing == null
          ? ''
          : const JsonEncoder.withIndent('  ').convert(existing.rule),
    );
    String? error;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('导入 Kazumi 规则'),
          content: SizedBox(
            width: 600,
            child: TextField(
              controller: controller,
              maxLines: 12,
              decoration: InputDecoration(
                hintText: '粘贴规则 JSON 对象或数组',
                errorText: error,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  final parsed = jsonDecode(controller.text);
                  final rules = parsed is List ? parsed : [parsed];
                  if (rules.isEmpty || rules.length > 100) {
                    throw const FormatException('一次导入 1–100 条规则');
                  }
                  if (existing != null && rules.length != 1) {
                    throw const FormatException('编辑片源时仅填写一条规则');
                  }
                  final sources = <CinemaSource>[];
                  for (final value in rules) {
                    if (value is! Map) {
                      throw const FormatException('规则需要 JSON 对象');
                    }
                    final rule = Map<String, dynamic>.from(value);
                    final ruleName = rule['name']?.toString() ?? '';
                    final base = Uri.tryParse(
                      rule['baseURL']?.toString() ?? '',
                    );
                    if (ruleName.isEmpty ||
                        base == null ||
                        !['http', 'https'].contains(base.scheme) ||
                        base.host.isEmpty ||
                        rule['deprecated'] == true) {
                      throw const FormatException('规则缺少名称/有效地址，或已被标记为停用');
                    }
                    sources.add(
                      CinemaSource(
                        id: existing?.id ?? 'kazumi-${ruleName.toLowerCase()}',
                        name: ruleName,
                        kind: CinemaSourceKind.kazumi,
                        url: base.toString(),
                        rule: rule,
                        enabled: existing?.enabled ?? true,
                      ),
                    );
                  }
                  for (final source in sources) {
                    source.validate();
                  }
                  for (final source in sources) {
                    await _store.saveSource(source);
                  }
                  if (context.mounted) Navigator.pop(context);
                  _toast('已导入 ${sources.length} 条规则；动漫规则请在动漫的规则管理中导入');
                } catch (e) {
                  setDialogState(() {
                    error = '导入失败：$e';
                  });
                }
              },
              child: const Text('导入'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
  }
}

/// Retain the card as the route's focused child when going into a detail.
/// The navigator restores its focus scope even when detail hands off to video.
class _CinemaPosterLink extends StatefulWidget {
  const _CinemaPosterLink({
    this.work,
    this.onActive,
    required this.linkKey,
    required this.onOpen,
    required this.quietHover,
    required this.child,
  });

  final ValueChanged<Offset?> onOpen;
  final String? work;
  final ValueChanged<bool>? onActive;
  final Key? linkKey;
  final bool quietHover;
  final Widget child;

  @override
  State<_CinemaPosterLink> createState() => _CinemaPosterLinkState();
}

class _CinemaPosterLinkState extends State<_CinemaPosterLink> {
  final _focus = FocusNode(debugLabel: 'Cinema poster');
  bool _pressed = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InkWell(
    key: widget.linkKey,
    focusNode: _focus,
    onHover: Platform.isMacOS ? widget.onActive : null,
    onTapDown: Platform.isAndroid && !NakuDevice.isTV
        ? (_) => widget.onActive?.call(true) : null,
    onTapCancel: Platform.isAndroid && !NakuDevice.isTV
        ? () => widget.onActive?.call(false) : null,
    onFocusChange: NakuDevice.isTV ? widget.onActive : null,
    // The nearest Material belongs to the whole scaffold. Its ink paints
    // outside the viewport during scroll. The TV focus ring is local.
    overlayColor: NakuDevice.isTV
        ? const WidgetStatePropertyAll(Colors.transparent)
        : null,
    hoverColor: widget.quietHover ? Colors.transparent : null,
    onTap: () {
      // Commit the route's last focused child before a pointer tap pushes it.
      if (NakuDevice.isTV || Platform.isMacOS) {
        _focus.requestFocus();
        FocusManager.instance.applyFocusChangesIfNeeded();
      }
      final box = context.findRenderObject();
      final origin = box is RenderBox && box.hasSize
          ? box.localToGlobal(box.size.center(Offset.zero))
          : null;
      widget.onOpen(origin);
    },
    onHighlightChanged: Platform.isAndroid && !NakuDevice.isTV
        ? (pressed) => setState(() => _pressed = pressed)
        : null,
    borderRadius: BorderRadius.circular(10),
    child: NakuDevice.isTV ? widget.child : AnimatedScale(
      scale:
          _pressed &&
              !MediaQuery.disableAnimationsOf(context) &&
              !CinemaAppearanceScope.of(context).reduceMotion
          ? .985
          : 1,
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOutCubic,
      child: widget.child,
    ),
  );
}

class _TitleDetails extends StatefulWidget {
  const _TitleDetails({
    required this.title,
    required this.source,
    this.variants = const [],
    this.ratingsRepository,
    this.resolveRatingsTitle,
    this.artworkRepository,
    required this.repository,
    required this.store,
    required this.onPlay,
    required this.onRecommendationSelected,
    this.resume,
    this.resolvedDetail = false,
    this.historyEpisode,
    this.tvPoster,
    this.mediaProbe,
    this.classicSources,
    this.onQualityConfirmed,
    this.originalSearch,
    this.originalEngine,
    this.originalIdentity,
  });
  final CinemaOriginalEngine? originalEngine;
  final CinemaOriginalSearch? originalSearch;
  final CinemaTitle? originalIdentity;
  final CinemaMediaProbe? mediaProbe;
  final CinemaClassicSources Function()? classicSources;
  final ValueChanged<int>? onQualityConfirmed;
  final Widget? tvPoster;
  final CinemaTitle title;
  final CinemaSource source;
  final List<CinemaTitle> variants;
  final CinemaRatingsRepository? ratingsRepository;
  final Future<CinemaTitle> Function(CinemaTitle)? resolveRatingsTitle;
  final CinemaDetailArtworkRepository? artworkRepository;
  final CinemaRepository repository;
  final CinemaStore store;
  final CinemaHistory? resume;
  final CinemaPlaybackCandidate? historyEpisode;
  final bool resolvedDetail;
  final ValueChanged<DoubanRecommendation> onRecommendationSelected;
  final void Function(
    CinemaTitle,
    CinemaSource,
    int,
    int,
    List<CinemaTitle>,
    bool,
    CinemaMediaProbeResult?,
    CinemaProbeHandoff?,
    OriginalSelection?,
    OriginalLookup?,
    CinemaPlaybackQuality?,
    CinemaShowPlaylist?,
  )
  onPlay;
  @override
  State<_TitleDetails> createState() => _TitleDetailsState();
}

class _TitleDetailsState extends State<_TitleDetails> {
  // A discovery card may lack an ID or year. Only take a source-level
  // resume after that exact provider, media and main cut are confirmed.
  CinemaPlaybackCandidate? _resumeMain(CinemaTitle title) {
    final saved = widget.store.historyFor(title);
    if (saved == null ||
        saved.positionSeconds <= 0 ||
        (saved.durationSeconds > 0 &&
            saved.positionSeconds >= saved.durationSeconds - 8) ||
        !CinemaPlayerPreferences.read().resume)
      return null;
    final point = cinemaResumeSelection(title, saved);
    if (point == null) return null;
    return CinemaPlaybackCandidate(
      title: title,
      source: _comparison.catalogue.sourceFor(title),
      routeIndex: point.routeIndex,
      episodeIndex: point.episodeIndex,
    );
  }

  late final _initialResume = widget.resume == null
      ? null
      : cinemaResumeSelection(
          cinemaScopedPlaybackTitle(widget.title),
          widget.resume!,
        );
  AppLifecycleListener? _detailLifecycle;
  late final _comparison = CinemaDetailComparison(
    title: widget.title,
    source: widget.source,
    variants: widget.variants,
    sources: widget.store.enabledSources,
    repository: widget.repository,
    probe: widget.mediaProbe,
    onMeasured: widget.repository.health?.observeProbe,
    preferFullHD:
        _compactQuality ||
        (NakuDevice.isTV && widget.source.id != cinemaNASSource.id),
    fastStart: Platform.isMacOS || cinemaAndroidMedia,
    initialRoute: _initialResume?.routeIndex ?? 0,
    initialEpisode: _initialResume?.episodeIndex ?? 0,
    historyEpisode: widget.historyEpisode,
    mainResumeFor: NakuDevice.isTV ? _resumeMain : null,
    positionFor: (candidate) {
      if (!CinemaPlayerPreferences.read().resume) return 0;
      final saved = widget.resume ?? widget.store.historyFor(candidate.title);
      return cinemaResumePosition(candidate.title, saved,
          candidate.routeIndex, candidate.episodeIndex);
    },
  );
  Timer? _programmeRetry;
  Future<void> _readProgramme(int retries) async {
    final title = widget.title;
    final latest = await CinemaProgramme.instance.read(title, archive: true);
    if (!mounted || _disposing || widget.title.key != title.key) return;
    setState(() {
      _officialMain = latest;
      _programmeRead = true;
    });
    if (CinemaShowCalendar.of(title) != null) unawaited(_comparison.start());
    if (retries > 0 && CinemaProgramme.instance.needsRetry(title)) {
      _programmeRetry?.cancel();
      _programmeRetry = Timer(
        const Duration(seconds: 16),
        () => _readProgramme(retries - 1),
      );
    }
  }

  CinemaShowEpisode? _officialMain;
  bool _programmeRead = false;
  final _cutReads = <String>{}, _cutTokens = <CancelToken>{};
  void _scanCutDurations(List<CinemaTitle> titles) {
    if (_disposing || _cutTokens.length >= 2) return;
    for (final title in titles) {
      final calendar = CinemaShowCalendar.of(title);
      if (calendar == null) continue;
      for (final route in title.routes) {
        for (final episode in route.episodes.reversed) {
          if (_cutTokens.length >= 2) return;
          if (_cutReads.contains(episode.url) ||
              !episode.url.toLowerCase().contains('.m3u8') ||
              !CinemaShowEpisode.forRoute(title, route, episode).needsDuration) {
            continue;
          }
          _cutReads.add(episode.url);
          final token = CancelToken();
          _cutTokens.add(token);
          unawaited(
            CinemaProgramme.instance
                .duration(episode.url, token)
                .then((duration) {
                  if (!_disposing && mounted && duration != null) {
                    calendar.recordDuration(episode.url, duration);
                    unawaited(_comparison.start());
                  }
                })
                .whenComplete(() {
                  _cutTokens.remove(token);
                  if (mounted && !_disposing) setState(() {});
                }),
          );
        }
      }
    }
  }

  Widget _programmeStatus() {
    if (!CinemaProgramme.instance.accepts(widget.title)) {
      return const SizedBox.shrink();
    }
    final rows = _availableShowChoices(allRoutes: true);
    final available = cinemaLatestSourceMain(rows);
    final official = _officialMain;
    final air = official != null
        ? '第${official.issue}期${official.part}'
        : _programmeRead
        ? '暂无记录'
        : '查询中';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          Text(
            '官方已播　$air',
            style: TextStyle(
              color: CinemaTheme.muted,
              fontSize: NakuDevice.isTV ? 16 : 13,
            ),
          ),
          Text(
            '片源已更新　${available ?? (_discovering ? '查询中' : '暂无正片')}',
            style: TextStyle(
              color: CinemaTheme.muted,
              fontSize: NakuDevice.isTV ? 16 : 13,
            ),
          ),
        ],
      ),
    );
  }

  OriginalLookup? _originalLookup;
  CinemaTitle? _originalAnchor;
  CinemaTitle? _originalSubject;
  CinemaTitle? _originalScopeInput;
  String _originalLabel = '';
  late final _originalEngine =
      widget.originalEngine ?? CinemaOriginalEngine.instance;
  late final _originalSearch =
      widget.originalSearch ?? CinemaOriginalSearch.instance;
  int _originalRoad = 0, _originalEpisode = 0;

  void _retryOriginalOnNetworkChange() {
    if (!mounted || _disposing) return;
    if (_canSupplement && (_publicLookup != null || !_hasMeasuredRegular)) {
      unawaited(_discoverPublic(retry: true));
    }
    if (_originalLookup?.playbackMatches == null) {
      _matchOriginal();
    }
  }

  void _retryTVOriginal() {
    final lookup = _originalLookup, subject = _originalSubject;
    if (lookup == null || subject == null || _disposing || !mounted) return;
    final drive = CinemaMiniClient.instance.cloud(widget.store.extras['miniPlaybackMode']);
    debugPrint('NAKU-TV retry original work=${lookup.work != null} '
        'paired=${drive != null} busy=${lookup.cloudBusy}');
    if (lookup.cloudBusy) return;
    if (lookup.work == null || drive == null) {
      // A missing or ambiguous identity never even reached the server.
      // Resolve the current catalogue title again instead of refreshing null.
      _originalSearch.invalidate(subject, _originalLabel);
      _matchOriginal();
      return;
    }
    lookup.attachTVCloud(drive);
    if (!lookup.cloudBusy && lookup.tvCloudSelection == null) {
      lookup.refreshCloud(explicit: true);
    }
  }

  void _miniPairingChanged() {
    if (!mounted || _disposing) return;
    _originalLookup?.attachTVCloud(
      CinemaMiniClient.instance.cloud(widget.store.extras['miniPlaybackMode']),
    );
    _originalChanged();
  }

  void _matchOriginal() {
    if (widget.source.id == cinemaNASSource.id ||
        !_originalEngine.available && !Platform.isMacOS) {
      return;
    }
    final detail = _detail;
    void attach(CinemaTitle t) {
      if (!mounted || _disposing || !identical(detail, _detail)) return;
      t = _comparison.catalogue.loaded(t) ?? t;
      _originalScopeInput = t;
      final saved = widget.resume;
      final resume = saved == null ? null : cinemaResumeSelection(t, saved);
      final road =
          resume?.routeIndex ??
          (_routeChosen ? _road : cinemaPreferredRoute(t));
      final index =
          resume?.episodeIndex ??
          (road < 0 ? 0 : cinemaPreferredEpisode(t, road));
      final episode = road < 0 || index < 0
          ? null
          : t.routes.elementAtOrNull(road)?.episodes.elementAtOrNull(index);
      _originalAnchor = episode == null ? null : t;
      _originalRoad = road;
      _originalEpisode = index;
      final selected = widget.historyEpisode?.episode ?? episode;
      final base = widget.originalIdentity ?? widget.title;
      final identity = NakuDevice.isTV && !CinemaPlayerPreferences.read().privateMode
          ? cinemaMiniMovieIdentity(
              base, (widget.resume ?? widget.store.historyFor(base))?.title)
          : base;
      final subject = _originalSubject = identity.copyWith(
        aliases: {
          identity.aliases,
          t.title,
          t.aliases,
        }.where((s) => s.isNotEmpty && s != identity.title).join(' / '),
        year: identity.year.isNotEmpty ? identity.year : t.year,
        category: identity.category.isNotEmpty ? identity.category : t.category,
        actors: identity.actors.isNotEmpty ? identity.actors : t.actors,
        director: identity.director.isNotEmpty ? identity.director : t.director,
        durationText: identity.durationText.isNotEmpty ? identity.durationText : t.durationText,
        imdbId: identity.imdbId.isNotEmpty ? identity.imdbId : t.imdbId,
        doubanId: identity.doubanId.isNotEmpty ? identity.doubanId : t.doubanId,
      );
      _originalLabel = selected != null
          ? cinemaEpisodeLookupLabel(selected, title: t)
          : NakuDevice.isTV
          ? CinemaOriginalSearch.tvPlaceholderLabel(subject)
          : '第1集';
      if (_supplementKey != null && !_hasMeasuredRegular) {
        unawaited(_findQuarkSupplement());
      }
      final drive = NakuDevice.isTV
          ? CinemaMiniClient.instance.cloud(widget.store.extras['miniPlaybackMode'])
          : null;
      final lookup = drive != null
          ? _originalSearch.findForMini(subject, _originalLabel, drive)
          : _originalSearch.findForPlayback(
              subject, _originalLabel, includeArchive: Platform.isMacOS || NakuDevice.isTV,
            );
      if (!identical(lookup, _originalLookup)) {
        _originalLookup?.removeListener(_originalChanged);
        _originalLookup?.stopUnusedCloudWork();
        _originalLookup = lookup..addListener(_originalChanged);
      }
      _originalChanged();
    }

    attach(_selectedTitle);
    // A synchronous catalogue hit, its change notification and detail.then
    // can all deliver the very same immutable title. Do not restart Mini
    // metadata matching for the latter delivery. Explicit retries still run.
    unawaited(detail.then((title) {
      if (!mounted || _disposing || !identical(detail, _detail)) return;
      if (NakuDevice.isTV &&
          identical(_comparison.catalogue.loaded(title) ?? title, _originalScopeInput)) {
        return;
      }
      attach(title);
    }, onError: (Object _, StackTrace _) {}));
  }

  FocusNode? _originalFocus;
  Timer? _miniDwell;
  final _previewOwner = Object();
  Object? _warmingTicket;

  void _stopMiniDwell() {
    _miniDwell?.cancel();
    _miniDwell = null;
    if (_warmingTicket == null) return;
    _warmingTicket = null;
    CinemaMiniClient.instance.cancelPreview(owner: _previewOwner);
  }

  // The default OK target should benefit from the same preparation as
  // explicitly focusing Original. Never warm a different episode or run
  // automatic media reads after the viewer has chosen a source.
  bool get _previewingOriginal => _originalFocus?.hasFocus == true ||
      (_tvPlayFocus?.hasFocus == true && !_variantChosen && !_routeChosen &&
       widget.source.id != cinemaNASSource.id &&
       !cinemaVarietyCategory(widget.title.category) &&
       (widget.store.extras['miniPlaybackMode'] ?? 'auto') == 'auto');

  void _scheduleMiniDwell() {
    final selected = _originalLookup?.tvCloudSelection;
    if (_disposing || !_previewingOriginal || selected == null ||
        !CinemaMiniClient.canPrepareResume(selected.edition)) {
      _stopMiniDwell();
      return;
    }
    final ticket = selected.edition.online!.miniTicket;
    if (_warmingTicket == ticket) return;
    _stopMiniDwell();
    _warmingTicket = ticket;
    _miniDwell = Timer(Duration(milliseconds: _originalFocus?.hasFocus == true ? 260 : 520), () {
      if (!mounted || _disposing || !_previewingOriginal ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          _originalLookup?.tvCloudSelection?.edition.online?.miniTicket != ticket ||
          CinemaMiniClient.instance.outputMode(0, widget.store.extras['miniPlaybackMode']) != 'direct') {
        return;
      }
      final prefs = CinemaPlayerPreferences.read();
      if (prefs.privateMode) return;
      final saved = widget.resume ?? widget.store.historyFor(widget.title);
      final history = widget.historyEpisode;
      final resume = prefs.resume && history != null && saved != null &&
          saved.positionSeconds > 0 && (saved.durationSeconds <= 0 ||
          saved.positionSeconds < saved.durationSeconds - 8) &&
          selected.matches.acceptsEpisode(cinemaEpisodeLookupLabel(
              history.episode, title: history.title));
      CinemaMiniClient.instance.preparePlayback(
        selected, Duration(seconds: resume ? saved.positionSeconds : 0),
        owner: _previewOwner,
      );
    });
  }

  void _originalChanged() {
    if (!mounted || _disposing) return;
    if (_originalFocus != null || _tvPlayFocus != null) _scheduleMiniDwell();
    final matches = _originalLookup?.playbackMatches;
    final anchor = _originalAnchor;
    if (matches != null &&
        _originalSubject != null &&
        (anchor == null ||
            anchor.sourceId == originalCatalogSource.id &&
                matches.work.episodeCount >
                    (anchor.routes.firstOrNull?.episodes.length ?? 0))) {
      _originalAnchor = originalCatalogAnchor(_originalSubject!, matches);
      _originalRoad = 0;
      _originalEpisode = matches.work.series ? matches.work.episode! - 1 : 0;
    }
    setState(() {});
  }

  bool get _compactQuality =>
      NakuDevice.unifiedCinema &&
      !NakuDevice.isTV &&
      widget.source.id != cinemaNASSource.id;

  CinemaPlaybackCandidate? _recommended, _streaming4K;
  OriginalSelection? get _supportedOriginal => (NakuDevice.isTV
      ? _originalLookup?.tvCloudSelection : null) ?? _originalEngine.preferred(
    _originalLookup?.playbackMatches,
    compatibility: NakuDevice.isTV
        ? (e) => CinemaMiniClient.instance.rank(
            CinemaTVMediaEnvironment.instance.originalCompatibility(e),
            widget.store.extras['miniPlaybackMode'])
        : null,
    acceptsMeasured: NakuDevice.isTV && !CinemaMiniClient.instance.enabled(widget.store.extras['miniPlaybackMode'])
        ? CinemaTVMediaEnvironment.instance.supportsOriginalVideo
        : null,
  );
  // An unpaired TV keeps its ordinary default. A paired TV can open
  // a valid Mini ticket even before the regular comparison finishes.
  bool get _onlyOriginalPlayable =>
      !NakuDevice.isTV &&
      !_variantChosen &&
      !_routeChosen &&
      !_discovering &&
      !_comparison.running &&
      _recommended == null &&
      _originalAnchor != null &&
      _originalEngine.preferred(_originalLookup?.playbackMatches) != null;
  CinemaPlaybackCandidate? get _unmeasuredTVRoute => _comparison.candidates
      .where((c) => !_comparison.isUltraHD(c) && cinemaCandidateQuality(c) >= 0)
      .firstOrNull;

  bool get _androidHD => cinemaAndroidMedia && _comparison.preferFullHD;

  // Keep the play action enabled while its provisional fallback is being
  // checked. The label, phone chip and sample sent on play must agree.
  bool _checkingRegularHD(CinemaMediaProbeResult? sample) =>
      _androidHD && !_variantChosen && !_routeChosen &&
      (_comparison.measuringHD || _discovering) &&
      (sample == null || !sample.exactFullHD || !cinemaSustainableStartup(sample));

  void _publishMeasuredQuality() {
    if (widget.onQualityConfirmed == null) return;
    final tier = _comparison.candidates.fold<int>(
      0,
      (highest, candidate) => math.max(
        highest,
        _comparison.results[candidate.key]?.confirmedQualityTier ?? 0,
      ),
    );
    if (_androidHD && tier < 1080 && (_comparison.measuringHD || _discovering)) {
      return;
    }
    widget.onQualityConfirmed?.call(tier);
  }

  void _comparisonChanged() {
    if (!mounted || _disposing) return;
    if (widget.source.id == cinemaNASSource.id) return;
    if (_compactQuality || NakuDevice.isTV) {
      _streaming4K = _comparison.streaming4K;
    }
    final measured = _comparison.measuredRecommendation;
    _publishMeasuredQuality();
    final best = measured ?? _comparison.recommended;
    _checkPublicFallback();
    if (!_variantChosen && !_routeChosen) {
      _recommended = best;
      final scoped = _comparison.catalogue.loaded(_selectedTitle);
      if ((_originalSearch.quarkPlaybackOnly || _originalEngine.available) &&
          scoped != null &&
          !identical(scoped, _originalScopeInput)) {
        _matchOriginal();
      }
    }
    setState(() {});
  }

  int _preferredEpisode(CinemaTitle title, int route) =>
      !_routeChosen &&
          _recommended?.title.key == title.key &&
          _recommended?.routeIndex == route
      ? _recommended!.episodeIndex
      : cinemaPreferredEpisode(title, route);
  void _playCompared(
    CinemaTitle title,
    CinemaSource source,
    int route,
    int episode,
    List<CinemaTitle> variants,
    bool manual, {
    OriginalSelection? original,
    CinemaPlaybackQuality? qualityMode,
    CinemaShowPlaylist? showPlaylist,
  }) {
    if (title.isDirectMedia) {
      _comparison.pause();
      widget.onPlay(title, source, route, episode, const [], true,
          null, null, null, null, null, null);
      return;
    }
    source = title.sourceId == originalCatalogSource.id
        ? originalCatalogSource
        : widget.store.sources
                  .where((s) => s.id == title.sourceId)
                  .firstOrNull ??
              source;
    final recommendation = _recommended;
    final quality =
        original == null &&
            qualityMode != CinemaPlaybackQuality.ultraHD &&
            !manual &&
            !_checkingRegularHD(_comparison.results[recommendation?.key]) &&
            recommendation?.title.key == title.key &&
            recommendation?.routeIndex == route &&
            recommendation?.episodeIndex == episode
        ? _comparison.playbackSample(recommendation!)
        : null;
    final matches = original?.matches ?? _originalLookup?.playbackMatches;
    final label = cinemaEpisodeLookupLabel(
      title.routes[route].episodes[episode],
      title: title,
    );
    final coordinate = originalEpisode(label);
    final sameEpisode =
        matches?.acceptsEpisode(label) ??
        (label == _originalLabel ||
            NakuDevice.isTV && !manual &&
                _originalLookup?.samePendingTVMovie(_originalLabel, label) == true ||
            coordinate.episode != null &&
                coordinate == originalEpisode(_originalLabel));
    if (!_compactQuality &&
        original == null &&
        !manual &&
        _onlyOriginalPlayable &&
        sameEpisode) {
      original = _originalEngine.preferred(matches);
    }
    if (sameEpisode &&
        !manual &&
        (original != null || qualityMode == CinemaPlaybackQuality.ultraHD)) {
      _originalLookup?.uhdRoutes
        ?..clear()
        ..addAll(
          _comparison.candidates
              .where(
                (c) =>
                    _comparison.isUltraHD(c) ||
                    _comparison.results[c.key]?.hasUhdVariant == true,
              )
              .map((c) => c.key),
        );
    }
    CinemaProbeHandoff? handoff;
    if (!manual &&
        original == null &&
        source.kind == CinemaSourceKind.maccms &&
        qualityMode != CinemaPlaybackQuality.ultraHD &&
        _comparison.fastStart) {
      handoff = _comparison.handoff();
    } else {
      _comparison.pause();
    }
    if (NakuDevice.isTV && sameEpisode && !manual) {
      _originalLookup?.handoffTVCloud();
      final preview = _originalLookup?.tvCloudSelection;
      if (_warmingTicket != null && preview != null &&
          preview.edition.online?.miniTicket == _warmingTicket &&
          preview.matches.acceptsEpisode(label) &&
          (original == null || original.edition.hash == preview.edition.hash)) {
        CinemaMiniClient.instance.handoffPreview(_previewOwner, preview);
      }
    }
    widget.onPlay(
      originalLibraryTitle(
        title,
        sameEpisode ? matches : null,
        edition: original?.edition,
        identity: _originalSubject,
      ),
      source,
      route,
      episode,
      [
        for (final variant in variants)
          _comparison.catalogue.loaded(variant) ?? variant,
      ],
      manual ||
          (!_compactQuality &&
              !Platform.isWindows &&
              !NakuDevice.unifiedCinema &&
              _recommended != null),
      quality,
      handoff,
      original,
      sameEpisode ? _originalLookup : null,
      qualityMode ??
          (_compactQuality
              ? (original == null
                    ? CinemaPlaybackQuality.fullHD
                    : CinemaPlaybackQuality.ultraHD)
              : null),
      showPlaylist,
    );
  }

  late CinemaTitle _selectedTitle = cinemaScopedPlaybackTitle(widget.title);
  late CinemaSource _selectedSource = widget.source;
  late Future<CinemaTitle> _detail = widget.resolvedDetail
      ? Future.value(_selectedTitle)
      : _comparison.load(_selectedTitle);
  int _road = 0;
  int _informationTab = 0;
  CinemaTitle? _resolvedInput, _resolvedTitle;
  late List<CinemaTitle> _variants = [
    widget.title,
    ...widget.variants.where((v) => v.key != widget.title.key),
  ];
  CinemaClassicSources? _publicLookup;
  CinemaSupplementalCatalog? _extraCatalogue;
  final _extraVariants = <String, CinemaTitle>{};
  bool _checkingPublic = false, _checkingCatalogue = false;
  List<CinemaPlaybackCandidate> _publicRoutes = const [];
  CinemaPlaybackCandidate? _publicEpisodes;

  late final _privateVideoIndex = CinemaPublicVideoIndex.private();
  CinemaClassicSources _newPublicLibrary() =>
      widget.classicSources?.call() ?? CinemaClassicSources(
        videoIndex: CinemaPlayerPreferences.read().privateMode ? _privateVideoIndex : null,
      );

  bool _samePublicRoute(CinemaPlaybackCandidate? a, CinemaPlaybackCandidate b) =>
      a != null && a.title.key == b.title.key && a.routeIndex == b.routeIndex;

  Timer? _publicRetry, _boardDwell;
  OriginalMatches? _quarkSupplement;
  String? _supplementKey;
  bool _checkingQuark = false;
  int _supplementGeneration = 0;

  OriginalSelection? get _supplementSelection {
    final matches = _quarkSupplement;
    if (matches == null || matches.work.key != _supplementKey) return null;
    final edition = matches.editions.where(cinemaQuarkSupplementCandidate).firstOrNull;
    return edition == null ? null : (matches: matches, edition: edition);
  }

  Future<void> _findQuarkSupplement({bool refresh = false}) async {
    if (!_canSupplement || _disposing || !mounted ||
        widget.classicSources != null || !_originalSearch.quarkPlaybackOnly) return;
    final work = cinemaQuarkSupplementWork(_publicWork, episodeLabel: _originalLabel);
    if (!refresh && _supplementKey == work?.key) return;
    final ticket = ++_supplementGeneration;
    bool current() => mounted && !_disposing && ticket == _supplementGeneration;
    if (_supplementKey != work?.key) _quarkSupplement = null;
    _supplementKey = work?.key;
    _checkingQuark = work != null;
    if (work == null) return;
    // Respect the opt-in and the user's existing file-size limit. This is
    // independent of the UHD chooser and never supplies its ranking pool.
    try {
      await cinemaQuarkSupplements(
        work,
        current: current,
        index: _originalSearch.cloudIndex,
        onResults: (matches) {
          if (current()) setState(() => _quarkSupplement = matches);
        },
      );
    } on Exception {
      // Bilibili and the catalogue continue independently.
    } finally {
      if (current()) setState(() => _checkingQuark = false);
    }
  }

  void _playQuarkSupplement(OriginalSelection selection) {
    if (!cinemaQuarkSupplementCandidate(selection.edition)) return;
    final media = originalPlaybackTarget(_publicWork, selection);
    _playCompared(
      media.title, media.source, media.road, media.episode, _variants, true,
      original: selection, qualityMode: cinemaQuarkSupplementUhd(selection.edition)
          ? CinemaPlaybackQuality.ultraHD : CinemaPlaybackQuality.fullHD,
    );
  }

  CinemaTitle? _updatedPublicCard;
  CinemaTitle get _publicWork =>
      _updatedPublicCard ?? _originalSubject ?? widget.originalIdentity ?? widget.title;

  // Slow chart metadata must not permanently skip discovery. This reuses
  // the subject request started by the chart, even when ratings arrive late.
  Future<void> _completePublicCard(CinemaTitle card) async {
    if (!NakuDevice.unifiedCinema || card.sourceId != originalCatalogSource.id ||
        card.doubanId.isEmpty ||
        card.year.isNotEmpty && card.durationText.isNotEmpty &&
            card.category.isNotEmpty) return;
    try {
      final subject = await _artworkRatings.loadDoubanDetails(card);
      if (!mounted || _disposing || card.doubanId != subject.doubanId ||
          _publicWork.doubanId != card.doubanId) return;
      final before = _publicWork;
      final after = cinemaEnrichPublicWork(before, subject);
      if (after.year == before.year && after.category == before.category &&
          after.aliases == before.aliases && after.durationText == before.durationText &&
          after.actors == before.actors && after.director == before.director) return;
      final identityChanged = after.year != before.year || after.category != before.category;
      if (!identityChanged && _publicRoutes.isNotEmpty) return;
      setState(() {
        _updatedPublicCard = after;
        if (identityChanged) {
          _publicRoutes = const [];
          _publicEpisodes = null;
        }
      });
      if (_canSupplement && _boardDwell?.isActive != true &&
          (!_hasMeasuredRegular || _publicLookup != null)) {
        unawaited(_discoverPublic(retry: true));
      }
    } on Exception {
      // The partial chart card and other catalogues remain usable.
    }
  }
  bool get _canSupplement =>
      NakuDevice.unifiedCinema &&
      (widget.source.id == originalCatalogSource.id ||
          widget.source.kind == CinemaSourceKind.maccms) &&
      (cinemaCanFindArchiveMovie(_publicWork) || cinemaCanFindPublicSeries(_publicWork));

  bool get _hasMeasuredRegular => _comparison.candidates.any(
      (c) => (_comparison.results[c.key]?.confirmedQualityTier ?? 0) > 0);

  void _checkPublicFallback() {
    if (_disposing || !mounted || !_canSupplement || _boardDwell?.isActive == true ||
        _discovering || _comparison.running || _hasMeasuredRegular) return;
    if (_publicLookup == null) unawaited(_discoverPublic());
    if (_extraCatalogue == null) unawaited(_searchExtraCatalogue());
    unawaited(_findQuarkSupplement());
  }

  Future<void> _searchExtraCatalogue() async {
    if (!_canSupplement || _disposing || !mounted) return;
    _extraCatalogue?.close();
    final catalogue = _extraCatalogue = CinemaSupplementalCatalog(
      sources: widget.store.enabledSources,
      repository: widget.repository,
    );
    bool current() => mounted && !_disposing && _extraCatalogue == catalogue;
    _checkingCatalogue = true;
    try {
      await catalogue.search(
        _publicWork, known: _variants, cancelled: () => !current(),
        onBatch: (items) {
          if (!current()) return;
          final enabled = widget.store.enabledSources.map((s) => s.id).toList();
          final fresh = [
            for (final item in items)
              if (enabled.contains(item.sourceId) &&
                  !_variants.any((v) => v.key == item.key)) item,
          ];
          if (fresh.isEmpty) return;
          for (final item in fresh) {
            _extraVariants[item.key] = item;
          }
          setState(() => _variants = orderCinemaVariants([..._variants, ...fresh], enabled));
          _comparison.addVariants(fresh);
        },
      );
    } on Exception {
      // Independent of the primary catalogue and public streams.
    } finally {
      catalogue.close();
      if (current()) setState(() => _checkingCatalogue = false);
    }
  }

  Future<void> _discoverPublic({bool retry = false, bool afterPause = false}) async {
    if (!mounted || _disposing || !_canSupplement ||
        (_publicLookup != null && !retry)) return;
    _publicRetry?.cancel();
    _publicLookup?.close();
    final lookup = _publicLookup = _newPublicLibrary();
    bool current() => mounted && !_disposing && lookup == _publicLookup;
    void publish(List<CinemaPlaybackCandidate> routes) {
      if (!current()) return;
      setState(() {
        // A late, partial reply or a cooldown should not remove a working
        // choice already on screen. A changed identity clears this list above.
        if (routes.isEmpty && (lookup.limited || lookup.unavailable)) return;
        _publicRoutes = routes;
        // Do not keep a stale episode picker when a refresh replaces an upload.
        if (_publicEpisodes != null) {
          _publicEpisodes = _publicRoutes.where((r) => _samePublicRoute(_publicEpisodes, r)).firstOrNull;
        }
      });
    }
    _checkingPublic = true;
    if (retry) {
      setState(() {});
      if (!afterPause && !_hasMeasuredRegular) {
        unawaited(_searchExtraCatalogue());
        unawaited(_findQuarkSupplement(refresh: true));
      }
    }
    lookup.onFirst = publish;
    try {
      publish(await lookup.search(_publicWork));
    } on Exception {
      // A supplementary library must not invalidate an ordinary provider.
      publish(const []);
    } finally {
      lookup.close();
      if (current()) {
        setState(() => _checkingPublic = false);
        if (!afterPause && lookup.limited && _publicRoutes.isEmpty) {
          _publicRetry = Timer(lookup.retryIn + const Duration(seconds: 1), () {
            if (current() && !_hasMeasuredRegular &&
                ModalRoute.of(context)?.isCurrent == true) {
              unawaited(_discoverPublic(retry: true, afterPause: true));
            }
          });
        }
      }
    }
  }

  bool _discovering = true, _discoveryFailed = false;
  bool _variantChosen = false;
  bool _routeChosen = false;
  StreamSubscription<List<CinemaTitle>>? _discoverySubscription;
  ImageStream? _posterStream;
  ImageStreamListener? _posterListener;
  ImageProvider<Object>? _posterProvider;
  bool _posterDecoded = false;
  List<Color> _posterPalette = const [];
  String? _posterIdentity;
  CancelToken? _artworkCancel;
  bool _posterTerminal = false, _posterFailed = false, _attachingPoster = false;
  bool _posterLimited = false;
  bool _ratingsTerminal = false, _presentationReady = false, _disposing = false;
  bool _scoresTerminal = false, _informationTerminal = false;
  CinemaTitle? _ratingsTitle;
  CinemaTitle? _artworkTitle;
  int _detailGeneration = 0, _ratingTicket = 0, _posterTicket = 0;
  @override
  void initState() {
    super.initState();
    _comparison.addListener(_comparisonChanged);
    if (cinemaAndroidMedia && widget.source.id != cinemaNASSource.id) {
      // Refresh only the network identity on resume. An unchanged network
      // preserves the measurements and the user's manual selection.
      _detailLifecycle = AppLifecycleListener(
        onResume: () => unawaited(_comparison.start(forceNetworkRefresh: true)),
      );
    }
    if (NakuDevice.isTV) CinemaMiniClient.instance.addListener(_miniPairingChanged);
    if (CinemaProgramme.instance.accepts(widget.title)) {
      _officialMain = CinemaProgramme.instance.restore(widget.title);
      _readProgramme(2);
    }
    if (Platform.isMacOS) {
      MacOSSystemProxy.changes.addListener(_retryOriginalOnNetworkChange);
    }
    _artworkRatings.changes.addListener(_onArtworkIdentityChanged);
    _variants = orderCinemaVariants(
      _variants,
      widget.store.enabledSources.map((source) => source.id),
    );
    if (widget.resolvedDetail && widget.source.id != originalCatalogSource.id) {
      _discovering = false;
    } else if (widget.resume == null && _variants.isNotEmpty) {
      _selectVariant(_variants.first, automatic: true);
    }
    // Install the dwell timer before resuming comparisons: a synchronous
    // cache hit or an empty catalogue may notify listeners immediately.
    final classic = widget.source.id != cinemaNASSource.id &&
        (_publicWork.sourceId == originalCatalogSource.id || cinemaIsClassicWork(_publicWork));
    if (classic && NakuDevice.unifiedCinema && widget.classicSources == null) {
      _boardDwell = Timer(const Duration(milliseconds: 650), () {
        if (!mounted || _disposing || _hasMeasuredRegular) return;
        unawaited(_discoverPublic());
        unawaited(_findQuarkSupplement());
        _checkPublicFallback();
      });
    }
    // _selectVariant may already have started the exact lookup above.
    if (!NakuDevice.isTV || _originalLookup == null) _matchOriginal();
    if (widget.source.id != cinemaNASSource.id) {
      if (_discovering) _discover();
      _comparison.resume();
      if (!_discovering) _checkPublicFallback();
      if (classic) {
        unawaited(_completePublicCard(_publicWork));
        if (widget.classicSources != null) unawaited(_discoverPublic());
      }
    }
  }

  void _discover() {
    if (NakuDevice.isTV) {
      debugPrint('NAKU-TV catalogue loaded=${widget.store.loaded} total=${widget.store.sources.length} enabled=${widget.store.enabledSources.where((s) => s.kind == CinemaSourceKind.maccms).length}');
    }
    _discoverySubscription =
        discoverCinemaWorkSources(
          anchor: widget.title,
          known: _variants,
          fillAvailableSlots: true,
          parallelSources: Platform.isMacOS || Platform.isAndroid,
          sources: widget.store.enabledSources,
          repository: widget.repository,
          isCurrent: () => mounted && !_disposing,
          onSourceError: (source, error) {
            if (NakuDevice.isTV) debugPrint('NAKU-TV catalogue failed=${error.runtimeType}');
            if (mounted && !_disposing) setState(() => _discoveryFailed = true);
          },
        ).listen(
          (variants) {
            if (!mounted || _disposing) return;
            final priority = widget.store.enabledSources
                .map((s) => s.id)
                .toList();
            final arrivals = {for (final v in [..._extraVariants.values, ...variants]) v.key: v};
            setState(() => _variants = orderCinemaVariants(arrivals.values.toList(), priority));
            if (NakuDevice.isTV) debugPrint('NAKU-TV catalogue variants=${variants.length}');
            _comparison.addVariants(variants);
            if (!_variantChosen &&
                !_routeChosen &&
                widget.resume == null &&
                _variants.isNotEmpty) {
              final preferred = _variants.first;
              if (preferred.key != _selectedTitle.key &&
                  orderCinemaVariants([
                        preferred,
                        _selectedTitle,
                      ], priority).first.key ==
                      preferred.key) {
                _selectVariant(preferred, automatic: true);
              }
            }
          },
          onDone: () {
            if (!mounted || _disposing) return;
            setState(() => _discovering = false);
            if (_androidHD) _publishMeasuredQuality();
            _checkPublicFallback();
          },
          onError: (Object error, StackTrace stack) {
            if (mounted && !_disposing) {
              setState(() {
                _discovering = false;
                _discoveryFailed = true;
              });
              if (_androidHD) _publishMeasuredQuality();
              _checkPublicFallback();
            }
          },
        );
  }

  void _detachPoster() {
    final listener = _posterListener;
    if (listener != null) _posterStream?.removeListener(listener);
    _posterListener = null;
    _posterStream = null;
  }

  CinemaRatingsRepository get _artworkRatings =>
      widget.ratingsRepository ?? CinemaRatingsRepository.instance;

  void _onArtworkIdentityChanged() {
    if (!mounted || _disposing) return;
    final title = _artworkTitle ?? _ratingsTitle ?? _selectedTitle;
    final identity =
        _artworkRatings.peek(title)?.identity ?? const RatingIdentity();
    if (CinemaDetailArtworkRepository.identityKey(title, identity) !=
        _posterIdentity) {
      setState(() {});
    }
  }

  void _watchPoster(CinemaTitle title, {bool force = false}) {
    final identity =
        (widget.ratingsRepository ?? CinemaRatingsRepository.instance)
            .peek(title)
            ?.identity ??
        const RatingIdentity();
    final key = CinemaDetailArtworkRepository.identityKey(title, identity);
    if (!force && _posterIdentity == key) return;
    _artworkCancel?.cancel('Selected artwork changed');
    _detachPoster();
    _posterIdentity = key;
    final ticket = ++_posterTicket;
    _posterTerminal = false;
    _posterFailed = false;
    _posterLimited = false;
    _presentationReady = false;
    // Keep a decoded image during an identity upgrade or backend refresh.
    final previousImage = _posterDecoded ? _posterProvider : null;
    _posterProvider = previousImage;
    final cancel = _artworkCancel = CancelToken();
    bool current() => mounted && !_disposing && ticket == _posterTicket;
    (widget.artworkRepository ?? CinemaDetailArtworkRepository.instance)
        .resolveLandscape(
          title,
          identity: identity,
          cancelToken: cancel,
          isCurrent: current,
          force: force,
        )
        .then(
          (artwork) {
            if (!current()) return;
            _attachPoster(title, artwork, ticket, previousImage: previousImage);
            if (current()) setState(() {});
          },
          onError: (Object error, StackTrace stack) {
            if (!current()) return;
            _attachPoster(
              title,
              const CinemaDetailArtwork(url: ''),
              ticket,
              previousImage: previousImage,
            );
            if (current()) setState(() {});
          },
        );
  }

  void _attachPoster(
    CinemaTitle title,
    CinemaDetailArtwork artwork,
    int ticket, {
    bool fallback = false,
    ImageProvider<Object>? previousImage,
  }) {
    _detachPoster();
    final existingPoster = [
      title.poster,
      _selectedTitle.poster,
      widget.title.poster,
    ].where((url) => url.isNotEmpty).firstOrNull;
    if (!fallback && !artwork.usableLandscape) {
      final url = artwork.url.isNotEmpty ? artwork.url : existingPoster;
      if (url != null && url.isNotEmpty) {
        _attachPoster(
          title,
          CinemaDetailArtwork(url: url),
          ticket,
          fallback: true,
          previousImage: previousImage,
        );
        return;
      }
    }
    if (artwork.url.isEmpty) {
      _posterProvider = previousImage;
      _posterTerminal = true;
      _posterLimited = true;
      return;
    }
    // The file's original dimensions were checked before selecting HD. Fit
    // preserves them and caps decode memory; it never manufactures pixels.
    final provider = ResizeImage(
      CachedNetworkImageProvider(
        artwork.url,
        cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
        headers: artwork.headers.isEmpty ? null : artwork.headers,
      ),
      width: NakuDevice.isTV ? 1280 : 3200,
      height: NakuDevice.isTV ? 720 : 2400,
      policy: ResizeImagePolicy.fit,
    );
    _posterProvider = previousImage ?? provider;
    final stream = _posterStream = provider.resolve(
      createLocalImageConfiguration(context),
    );
    void terminal({required bool failed}) {
      if (!mounted || _disposing || ticket != _posterTicket) return;
      if (failed &&
          !fallback &&
          existingPoster != null &&
          existingPoster != artwork.url) {
        _attachPoster(
          title,
          CinemaDetailArtwork(url: existingPoster),
          ticket,
          fallback: true,
          previousImage: previousImage,
        );
        if (!_attachingPoster) setState(() {});
        return;
      }
      _posterTerminal = true;
      _posterProvider = failed ? previousImage : provider;
      _posterDecoded = _posterProvider != null;
      _posterFailed = failed && previousImage == null;
      _posterLimited =
          !_posterFailed && (failed || fallback || !artwork.highResolution);
      _detachPoster();
      if (!_attachingPoster) setState(() {});
    }

    final listener = _posterListener = ImageStreamListener((
      frame,
      synchronousCall,
    ) {
      // This clones the frame before the listener releases it, and only reads
      // back a 36x24 thumbnail once. Motion never samples artwork pixels.
      if (!NakuDevice.isTV) {
        unawaited(_samplePosterPalette(frame.image, ticket));
      }
      frame.dispose();
      terminal(failed: false);
    }, onError: (Object error, StackTrace? stack) => terminal(failed: true));
    _attachingPoster = true;
    stream.addListener(listener);
    _attachingPoster = false;
  }

  Future<void> _samplePosterPalette(ui.Image image, int ticket) async {
    try {
      final palette = await cinemaPosterPalette(image);
      if (!mounted || _disposing || ticket != _posterTicket) return;
      setState(() => _posterPalette = palette);
    } catch (_) {
      // Artwork remains usable even if a platform cannot read back colors.
    }
  }

  @override
  void dispose() {
    _disposing = true;
    _stopMiniDwell();
    _originalFocus?.dispose();
    _tvEpisodesFocus?.dispose();
    _tvSourcesFocus?.dispose();
    _tvPlayFocus?.dispose();
    _tvGuideFocus?.dispose();
    for (final node in _tvVariantFocus.values) {
      node.dispose();
    }
    for (final token in _cutTokens) {
      token.cancel();
    }
    _programmeRetry?.cancel();
    MacOSSystemProxy.changes.removeListener(_retryOriginalOnNetworkChange);
    CinemaMiniClient.instance.removeListener(_miniPairingChanged);
    _originalLookup?.removeListener(_originalChanged);
    _originalLookup?.stopUnusedCloudWork();
    _publicRetry?.cancel();
    _boardDwell?.cancel();
    _publicLookup?.close();
    _extraCatalogue?.close();
    _detailLifecycle?.dispose();
    _comparison.removeListener(_comparisonChanged);
    _comparison.dispose();
    _artworkRatings.changes.removeListener(_onArtworkIdentityChanged);
    _ratingTicket++;
    _posterTicket++;
    _artworkCancel?.cancel('Detail disposed');
    _detachPoster();
    unawaited(_discoverySubscription?.cancel());
    super.dispose();
  }

  void _selectVariant(CinemaTitle variant, {bool automatic = false}) {
    if (!automatic) _variantChosen = true;
    if (variant.key == _selectedTitle.key) return;
    final source = widget.store.sources
        .where((s) => s.id == variant.sourceId)
        .firstOrNull;
    if (source?.enabled != true) return;
    setState(() {
      _detailGeneration++;
      _ratingTicket++;
      _ratingsTitle = null;
      _ratingsTerminal = false;
      _scoresTerminal = false;
      _informationTerminal = false;
      _presentationReady = false;
      _selectedTitle = variant;
      _selectedSource = source!;
      _road = 0;
      _routeChosen = false;
      _detail = automatic && variant.routes.isNotEmpty
          ? Future.value(variant)
          : _comparison.load(variant);
    });
    _matchOriginal();
  }

  /// Catalogue quality labels choose a starting route; the existing player
  /// probes the stream and handles source failover after playback begins.
  int _preferredRoad(CinemaTitle title) {
    if (_routeChosen &&
        _road < title.routes.length &&
        title.routes[_road].episodes.isNotEmpty) {
      return _road;
    }
    if (!_routeChosen && _recommended?.title.key == title.key) {
      return _recommended!.routeIndex;
    }
    return cinemaPreferredRoute(title);
  }

  int _playSelectionTicket = 0;
  bool get _preferMainShow =>
      _comparison.preferMainShow && !_variantChosen && !_routeChosen;

  Future<void> _selectAndPlayVariant(CinemaTitle variant) async {
    if (widget.store.sourceById(variant.sourceId)?.enabled != true) return;
    final ticket = ++_playSelectionTicket;
    _selectVariant(variant);
    final generation = _detailGeneration;
    final source = _selectedSource;
    try {
      final title = await _detail;
      if (!mounted ||
          _disposing ||
          generation != _detailGeneration ||
          ticket != _playSelectionTicket) {
        return;
      }
      final best = _comparison.forVariant(title);
      final measured =
          best != null && _comparison.results[best.key]?.ok == true;
      final saved = widget.historyEpisode;
      final road = measured ? best.routeIndex : _preferredRoad(title);
      if (saved != null) {
        for (final candidate in {
          if (best != null) best.routeIndex,
          if (road >= 0) road,
          for (var i = 0; i < title.routes.length; i++) i,
        }) {
          final episode = cinemaMatchPlaybackEpisode(
            current: saved,
            target: title,
            routeIndex: candidate,
          );
          if (episode != null) {
            _playCompared(title, source, candidate, episode, _variants, true);
            return;
          }
        }
        KazumiDialog.showToast(context: context, message: '此片源暂未找到该集');
      } else if (cinemaVarietyCategory(title.category)) {
        final rows = _availableShowChoices();
        final first = rows
            .where((row) => row.info.section == CinemaShowSection.main)
            .firstOrNull;
        if (first == null) {
          KazumiDialog.showToast(context: context, message: '此片源暂无正片');
          return;
        }
        final target = measured && first.contains(best)
            ? best
            : first.candidate;
        _playQuality(
          target,
          showPlaylist: CinemaShowPlaylist.select(rows, first),
        );
      } else if (road >= 0) {
        final episode = measured
            ? best.episodeIndex
            : _preferredEpisode(title, road);
        _playCompared(title, source, road, episode, _variants, true);
      }
    } catch (_) {
      // The detail FutureBuilder displays the loading error and retry action.
    }
  }

  ({
    CinemaPlaybackCandidate? regular,
    ({CinemaPlaybackCandidate route, OriginalSelection? selection})? ultraHD,
  })
  _qualityOptions(
    CinemaTitle title,
    AsyncSnapshot<CinemaTitle> snapshot, {
    bool originalRequested = false,
  }) {
    // A NAS route is an actual library file. Names like "2160p" must not
    // reserve it for the online-only 4K picker, which NAS never displays.
    if (NakuDevice.isTV && widget.source.id == cinemaNASSource.id) {
      final road = _preferredRoad(title);
      if (road < 0 || title.sourceId != cinemaNASSource.id) {
        return (regular: null, ultraHD: null);
      }
      final file = CinemaPlaybackCandidate(
        title: title,
        source: cinemaNASSource,
        routeIndex: road,
        episodeIndex: _preferredEpisode(title, road),
      );
      return (
        regular: isNASMediaReference(file.episode.url) ? file : null,
        ultraHD: null,
      );
    }
    final anchor = _originalAnchor;
    final originalRoute = anchor?.routes.elementAtOrNull(_originalRoad);
    final originalEpisode = originalRoute?.episodes.elementAtOrNull(
      _originalEpisode,
    );
    final originalMatchesSection =
        !_preferMainShow ||
        anchor == null ||
        originalRoute == null ||
        originalEpisode == null ||
        CinemaShowEpisode.forRoute(
              anchor,
              originalRoute,
              originalEpisode,
            ).section ==
            CinemaShowSection.main;
    final selection = originalMatchesSection ? _supportedOriginal : null;
    final catalogue4K = !_originalSearch.quarkPlaybackOnly && (_compactQuality || NakuDevice.isTV)
        ? _streaming4K
        : null;
    final streaming = catalogue4K == null
        ? null
        : (route: catalogue4K, selection: null);
    CinemaPlaybackCandidate? regular = !_variantChosen && !_routeChosen
        ? _recommended
        : null;
    if (regular == null &&
        snapshot.hasData &&
        !_preferMainShow &&
        widget.historyEpisode == null &&
        title.sourceId != originalCatalogSource.id) {
      final road = _preferredRoad(title);
      if (road >= 0) {
        final candidate = CinemaPlaybackCandidate(
          title: title,
          source: _selectedSource,
          routeIndex: road,
          episodeIndex: _preferredEpisode(title, road),
        );
        if (NakuDevice.isTV
            ? _variantChosen || _routeChosen || !_comparison.isUltraHD(candidate)
            : !_compactQuality ||
            !_comparison.isUltraHD(candidate) &&
                (selection == null && streaming == null ||
                    _comparison.results[candidate.key]?.ok != false)) {
          regular = candidate;
        }
      }
    }
    // A catalogue can return a playable stream even when its server refuses
    // the short media probe. Keep a real route available for a direct attempt.
    if (NakuDevice.isTV &&
        !_variantChosen &&
        !_routeChosen &&
        regular == null) {
      regular = _unmeasuredTVRoute;
    }
    if (_compactQuality &&
        regular == null &&
        streaming == null &&
        (selection == null || anchor == null)) {
      regular = _comparison.candidates
          .where((c) => !_comparison.isUltraHD(c))
          .firstOrNull;
    }
    if (!_variantChosen && !_routeChosen && _publicRoutes.isNotEmpty &&
        (regular == null || _comparison.results[regular.key]?.ok == false ||
            !_hasMeasuredRegular && _catalogueSettled(snapshot))) {
      regular = _publicRoutes.first;
      final saved = widget.resume ?? widget.store.historyFor(regular.title);
      final resume = saved == null ? null : cinemaResumeSelection(regular.title, saved);
      if (resume != null && resume.routeIndex == regular.routeIndex) {
        regular = CinemaPlaybackCandidate(
          title: regular.title, source: regular.source,
          routeIndex: regular.routeIndex, episodeIndex: resume.episodeIndex,
        );
      }
    }
    if (selection == null ||
        !originalRequested && !_compactQuality && !_onlyOriginalPlayable &&
            !(NakuDevice.isTV && selection.edition.online?.miniTicket != null)) {
      return (regular: regular, ultraHD: streaming);
    }
    if (!_compactQuality && _onlyOriginalPlayable) regular = null;
    if (regular != null && !regular.title.isDirectMedia &&
        selection.matches.acceptsEpisode(regular.episode.name)) {
      return (
        regular: regular,
        ultraHD: (route: regular, selection: selection),
      );
    }
    if (anchor == null) return (regular: regular, ultraHD: streaming);
    final route = CinemaPlaybackCandidate(
      title: anchor,
      source: anchor.sourceId == originalCatalogSource.id
          ? originalCatalogSource
          : _selectedSource,
      routeIndex: _originalRoad,
      episodeIndex: _originalEpisode,
    );
    return (regular: regular, ultraHD: (route: route, selection: selection));
  }

  void _playQuality(
    CinemaPlaybackCandidate route, {
    OriginalSelection? original,
    CinemaPlaybackQuality? qualityMode,
    CinemaShowPlaylist? showPlaylist,
  }) {
    _playCompared(
      route.title,
      route.source,
      route.routeIndex,
      route.episodeIndex,
      _variants,
      _variantChosen || _routeChosen,
      original: original,
      qualityMode: qualityMode,
      showPlaylist: showPlaylist,
    );
  }

  Widget _actions(CinemaTitle title, AsyncSnapshot<CinemaTitle> snapshot) {
    final options = _qualityOptions(title, snapshot);
    final waitingForRegular =
        options.regular == null &&
        options.ultraHD?.selection?.edition.online?.miniTicket == null &&
        widget.source.id != cinemaNASSource.id &&
        widget.store.enabledSources.any(
          (s) => s.kind == CinemaSourceKind.maccms,
        ) &&
        !_hdReady(snapshot);
    final original = options.regular == null && !waitingForRegular
        ? options.ultraHD
        : null;
    final suggested = options.regular ?? original?.route;
    final mainOnly =
        NakuDevice.isTV &&
        widget.source.id != cinemaNASSource.id &&
        (cinemaVarietyCategory(widget.title.category) ||
            cinemaVarietyCategory(title.category) ||
            suggested != null &&
                cinemaVarietyCategory(suggested.title.category));
    final rows = mainOnly
        ? _availableShowChoices()
        : const <CinemaShowChoice>[];
    // A manual episode click has its own play action. The primary button
    // always follows the main programme, even on a bonus-first route.
    final requested = widget.historyEpisode ?? _comparison.mainResume;
    var picked = suggested;
    CinemaShowPlaylist? opening;
    if (mainOnly) {
      if (picked?.showEpisode.section != CinemaShowSection.main) {
        final main = requested == null
            ? rows.where((row) => row.info.section == CinemaShowSection.main).firstOrNull
            : cinemaPlayingShowRow(rows, requested);
        picked = main?.info.section == CinemaShowSection.main ? main?.candidate : null;
      }
      if (picked != null) opening = CinemaShowPlaylist.forPlayback(picked, rows);
    }
    final target = picked;
    final useOriginal = identical(target,suggested) ? original : null;
    final cloudFallback = !mainOnly && !_variantChosen && !_routeChosen &&
            (target == null || original == null && !target.title.isDirectMedia &&
                _comparison.results[target.key]?.ok == false)
        ? _supplementSelection : null;
    final playable = target != null;
    final retryTV = NakuDevice.isTV &&
        !playable &&
        !waitingForRegular &&
        widget.source.id != cinemaNASSource.id &&
        !_discovering && !_comparison.running && _catalogueSettled(snapshot);
    title = target?.title ?? title;
    final source = target?.source ?? _selectedSource;
    final route = target?.routeIndex ?? 0;
    final saved = widget.resume ?? widget.store.historyFor(title);
    final tvResume = NakuDevice.isTV && !mainOnly && saved != null && playable
        ? cinemaResumeSelection(title, saved)
        : null;
    final savedMedia = mainOnly ? requested : widget.historyEpisode;
    final continueOnTarget =
        NakuDevice.isTV &&
        savedMedia != null &&
        (target == null ||
            cinemaMatchPlaybackEpisode(
                  current: savedMedia,
                  target: title,
                  routeIndex: target.routeIndex,
                ) ==
                target.episodeIndex);
    final actions = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          key: const ValueKey('cinema-detail-primary-play'),
          autofocus: NakuDevice.isTV,
          focusNode: NakuDevice.isTV
              ? _tvPlayFocus ??= (FocusNode(debugLabel: 'TV play')
                ..addListener(_scheduleMiniDwell))
              : null,
          style: NakuDevice.isTV
              ? CinemaTVButtons.style(primary: true).copyWith(
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  ),
                )
              : FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF111114),
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                ),
          onPressed: cloudFallback != null
              ? () => _playQuarkSupplement(cloudFallback)
              : playable
              ? () => _playCompared(
                  title,
                  source,
                  tvResume?.routeIndex ?? target.routeIndex,
                  tvResume?.episodeIndex ?? target.episodeIndex,
                  _variants,
                  _variantChosen || _routeChosen,
                  showPlaylist: opening,
                  original: useOriginal?.selection,
                  qualityMode: _compactQuality && useOriginal != null
                      ? CinemaPlaybackQuality.ultraHD
                      : null,
                )
              : retryTV ? _retryQualityOptions : null,
          icon: Icon(retryTV ? Icons.refresh_rounded : Icons.play_arrow_rounded, size: 25),
          label: Text(
            retryTV
                ? (mainOnly ? '重试正片' : '重试常规线路')
                : tvResume != null ||
                      continueOnTarget ||
                      saved != null &&
                          !NakuDevice.isTV &&
                          widget.historyEpisode != null
                ? '继续观看'
                : _compactQuality && original != null
                ? (original.selection?.edition.bluRay1080 == true
                    ? '播放${original.selection!.edition.bluRayLabel}' : '播放 4K')
                : '开始观看',
          ),
        ),
        if (NakuDevice.canDownload && playable && !title.isDirectMedia)
          IconButton(
            tooltip: '下载',
            onPressed: () async {
              final section = _episodesExpanded ? _downloadSection : null;
              CinemaPlaybackCandidate? alternate;
              if (section != null &&
                  !_routeChosen &&
                  !_variantChosen &&
                  original == null &&
                  !title.routes[route].episodes.any(
                    (episode) => CinemaShowEpisode.forRoute(
                      title,
                      title.routes[route],
                      episode,
                    ).section == section,
                  )) {
                alternate = _availableShowChoices()
                    .where((row) => row.info.section == section)
                    .firstOrNull
                    ?.candidate;
              }
              await showCinemaDownloadSheet(
                context,
                title: originalLibraryTitle(
                  alternate?.title ?? title,
                  _originalLookup?.matches,
                  identity: _originalSubject,
                ),
                source: alternate?.source ??
                    (title.sourceId == originalCatalogSource.id
                        ? originalCatalogSource
                        : source),
                routeIndex: alternate?.routeIndex ?? route,
                history: saved,
                section: section,
                preferOriginal: original?.selection != null,
                originalEngine: _originalEngine,
              );
            },
            icon: const Icon(Icons.download_rounded, size: 21),
          ),
        if (NakuDevice.isTV)
          TextButton.icon(
            key: const ValueKey('tv-detail-favorite'),
            style: CinemaTVButtons.style().copyWith(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 18, vertical: 18),
              ),
            ),
            onPressed: () async {
              await widget.store.toggleFavorite(
                originalLibraryTitle(
                  title,
                  _originalLookup?.matches,
                  identity: _originalSubject,
                ),
              );
              if (mounted) setState(() {});
            },
            icon: Icon(
              widget.store.isFavorite(title)
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
            ),
            label: Text(widget.store.isFavorite(title) ? '已收藏' : '收藏'),
          )
        else
          IconButton(
            tooltip: widget.store.isFavorite(title) ? '取消收藏' : '收藏',
            onPressed: () async {
              await widget.store.toggleFavorite(
                originalLibraryTitle(
                  title,
                  _originalLookup?.matches,
                  identity: _originalSubject,
                ),
              );
              if (mounted) setState(() {});
            },
            icon: Icon(
              widget.store.isFavorite(title)
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              size: 20,
            ),
          ),
        if (Platform.isAndroid && !NakuDevice.isTV && playable)
          IconButton(
            tooltip: '发送到电视',
            onPressed: () => showCinemaCast(
              context,
              title: title,
              source: source,
              road: route,
              episode: target.episodeIndex,
              preferences: saved?.playbackPreferences,
            ),
            icon: const Icon(Icons.cast, size: 20),
          ),
        if (!NakuDevice.isTV &&
            widget.resume != null &&
            widget.resume!.title.key == _selectedTitle.key &&
            snapshot.hasData &&
            title.routes.isNotEmpty)
          TextButton.icon(
            onPressed: () {
              final selection = cinemaResumeSelection(title, widget.resume!);
              if (selection == null) {
                KazumiDialog.showToast(
                  context: context,
                  message: '片源的线路或集数已变化，请在下方重新选择。',
                );
                return;
              }
              _playCompared(
                title,
                source,
                selection.routeIndex,
                selection.episodeIndex,
                _variants,
                _variantChosen || _routeChosen,
              );
            },
            icon: const Icon(Icons.history_rounded, size: 18),
            label: const Text('继续观看'),
          ),
      ],
    );
    if (widget.source.id == cinemaNASSource.id) return actions;
    final result = target == null ? null : _comparison.results[target.key];
    final tier = result?.confirmedQualityTier ?? 0;
    final failed =
        _discoveryFailed ||
        snapshot.hasError ||
        _comparison.catalogue.errors.isNotEmpty;
    final status = switch ((target, original, waitingForRegular)) {
      _ when cloudFallback != null => '夸克 · ${cloudFallback.edition.online!.cloud!.verifiedSize}',
      (_, final original?, _) when original.selection != null => '原画线路',
      (_, _?, _) when tier <= 0 => '超高清线路',
      (final route?, _, _)
          when !route.title.isDirectMedia && _checkingRegularHD(result) =>
        '正在检测 1080p 线路',
      (final route?, _, _) => [
        if (tier > 0) '实测 ${_qualityLabel(tier, result)}',
        if (!NakuDevice.isTV) route.source.name else if (tier == 0) '常规线路',
      ].join(' · '),
      (_, _, true) => '正在查找常规线路…',
      _ when _checkingPublic || _checkingCatalogue || _checkingQuark => '正在查找其他片源…',
      _ when retryTV && _supportedOriginal != null =>
        '暂无常规线路，可手动选择原画',
      _ when !_uhdReady(snapshot) => '正在匹配原画…',
      _
          when !widget.store.enabledSources.any(
            (s) => s.kind == CinemaSourceKind.maccms,
          ) =>
        '尚未启用常规片源',
      _ when _originalLookup?.incomplete == true => '部分原画索引待重试',
      _ when failed => '部分线路读取失败',
      _ => '暂未找到可播放线路',
    };
    final canRetry =
        !retryTV &&
        cloudFallback == null && !_checkingQuark && !_checkingPublic && !_checkingCatalogue &&
        !waitingForRegular &&
        _catalogueSettled(snapshot) &&
        (target == null && _uhdReady(snapshot) ||
            options.regular == null && failed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        actions,
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                status,
                key: const ValueKey('cinema-detail-play-status'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: CinemaTheme.muted,
                  fontSize: NakuDevice.isTV ? 15 : 12,
                  height: 1.4,
                ),
              ),
            ),
            if (canRetry)
              TextButton(
                key: const ValueKey('cinema-detail-retry-sources'),
                onPressed: _retryQualityOptions,
                child: const Text('重试线路'),
              ),
          ],
        ),
      ],
    );
  }

  String _qualityLabel(int tier, CinemaMediaProbeResult? sample) => switch (tier) {
    1080 when cinemaAndroidMedia && sample != null && !sample.exactFullHD =>
      '${sample.width}×${sample.height}',
    0 => '待检测',
    2160 => '4K',
    4320 => '8K',
    _ => '${tier}p',
  };

  bool _catalogueSettled(AsyncSnapshot<CinemaTitle> snapshot) =>
      snapshot.connectionState == ConnectionState.done &&
      !_discovering &&
      !_comparison.running;

  bool _hdReady(AsyncSnapshot<CinemaTitle> snapshot) =>
      _comparison.results[_recommended?.key]?.ok == true ||
      _comparison.fullHDProbeComplete ||
      _catalogueSettled(snapshot);

  bool _uhdReady(AsyncSnapshot<CinemaTitle> snapshot) =>
      _originalEngine.preferred(_originalLookup?.playbackMatches) != null ||
      _streaming4K != null ||
      (_originalLookup?.playbackDone ?? !_originalEngine.available) &&
          _catalogueSettled(snapshot);

  Widget _qualityChip(
    String label, {
    required Key key,
    required String hint,
    required bool highlighted,
    required VoidCallback? onPlay,
    VoidCallback? onPick,
    String pickHint = '选择夸克原画版本',
  }) {
    final tint = _posterPalette.firstOrNull ?? const Color(0xFFB5C9D0);
    return CinemaSourceGlow(
      key: key,
      active: highlighted,
      dimmed: false,
      color: tint,
      original: true,
      inline: true,
      palette: _posterPalette,
      reduceMotion:
          CinemaAppearanceScope.of(context).reduceMotion ||
          MediaQuery.disableAnimationsOf(context),
      child: CinemaGlass(
        radius: 22,
        interactive: onPlay != null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: hint,
              child: Semantics(
                selected: highlighted,
                child: TextButton(
                  onPressed: onPlay,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(92, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: Platform.isAndroid
                        ? MaterialTapTargetSize.padded
                        : MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: highlighted ? Colors.white : CinemaTheme.text,
                    disabledForegroundColor: CinemaTheme.muted.withValues(
                      alpha: .62,
                    ),
                    shape: const StadiumBorder(),
                    side: highlighted
                        ? BorderSide(
                            color: Color.lerp(
                              Colors.white,
                              tint,
                              .38,
                            )!.withValues(alpha: .5),
                          )
                        : null,
                    textStyle: CinemaTheme.of(
                      context,
                    ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  // Keep the optical material and its silhouette out of the
                  // sampling pass. Only the label decodes with the source row.
                  child: CinemaNeonRegion(
                    ready: false,
                    intensity: .25,
                    child: Text(label),
                  ),
                ),
              ),
            ),
            if (onPick != null)
              IconButton(
                key: const ValueKey('detail-cloud-files'),
                tooltip: pickHint,
                onPressed: onPick,
                icon: const Icon(Icons.expand_more_rounded, size: 19),
              ),
          ],
        ),
      ),
    );
  }

  void _retryQualityOptions() {
    if (_discovering || _comparison.running) return;
    unawaited(_discoverPublic(retry: true));
    setState(() {
      _discovering = true;
      _discoveryFailed = false;
      if (_selectedTitle.sourceId != originalCatalogSource.id) {
        _detail = _comparison.load(_selectedTitle, retry: true);
      }
    });
    if (_originalSubject != null) {
      _originalSearch.invalidate(_originalSubject!, _originalLabel);
      _matchOriginal();
    }
    _discover();
    unawaited(_comparison.start(refresh: true));
  }

  bool _tvRefreshingSources = false;

  Future<void> _recheckTVSources() async {
    if (_tvRefreshingSources || _comparison.running || _disposing) return;
    setState(() => _tvRefreshingSources = true);
    try {
      // Keep the existing title, episode and manual selection. Recheck only
      // conventional routes, including failed detail reads, not 4K discovery.
      _comparison.catalogue.retryFailedDetails();
      await _comparison.start(refresh: true);
    } finally {
      if (mounted && !_disposing) setState(() => _tvRefreshingSources = false);
    }
  }

  bool _episodesExpanded = false;
  bool _tvSourcesExpanded = false;
  FocusNode? _tvEpisodesFocus, _tvSourcesFocus, _tvPlayFocus, _tvGuideFocus;
  final _tvVariantFocus = <String, FocusNode>{};
  ({CinemaTitle title, CinemaSource source, int road})? _tvSeason;

  void _focusTVControl(FocusNode? target) {
    if (target == null || target.context?.mounted != true) return;
    target.requestFocus();
    final box = target.context?.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      box.showOnScreen(rect: box.paintBounds.inflate(10));
    }
  }

  void _enterTVPicker({String? source}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (source != null && _tvSourcesExpanded) {
        _focusTVControl(_tvVariantFocus[source]);
      } else if (_episodesExpanded) {
        // Skip the search keyboard and land directly on a programme.
        final choices = _tvGuideFocus?.traversalDescendants.where(
          (node) =>
              node.context?.findAncestorWidgetOfExactType<ListTile>() != null,
        );
        _focusTVControl(choices?.firstOrNull);
      }
    });
  }

  KeyEventResult _tvDetailKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown &&
        _tvPlayFocus?.hasFocus == true &&
        _tvEpisodesFocus?.context?.mounted == true) {
      _focusTVControl(_tvEpisodesFocus);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp &&
        _tvEpisodesFocus?.hasFocus == true) {
      _focusTVControl(_tvPlayFocus);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _closeTVPicker() {
    final origin = _episodesExpanded ? _tvEpisodesFocus : _tvSourcesFocus;
    setState(() {
      if (_tvSourcesExpanded) _playSelectionTicket++;
      _episodesExpanded = _tvSourcesExpanded = false;
      _downloadSection = null;
      _tvSeason = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      _focusTVControl(origin?.context?.mounted == true ? origin : _tvPlayFocus);
    });
  }

  CinemaShowSection? _downloadSection;
  final _showGuide = CinemaShowGuide();
  void _toggleEpisodes() => setState(() {
    _episodesExpanded = !_episodesExpanded;
    _downloadSection = null;
  });
  Widget _episodeList(
    int length,
    String Function(int) label,
    void Function(int) select,
  ) {
    return SizedBox(
      width: double.infinity,
      height: math.min(288.0, length * 48.0),
      child: Material(
        type: MaterialType.transparency,
        child: ListView.builder(
          primary: false,
          itemExtent: 48,
          itemCount: length,
          itemBuilder: (context, i) => ListTile(
            title: Text(label(i), maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () {
              setState(() => _episodesExpanded = false);
              select(i);
            },
          ),
        ),
      ),
    );
  }

  void _playChosenEpisode(
    CinemaPlaybackCandidate choice, {
    CinemaShowPlaylist? showPlaylist,
  }) {
    final best = _variantChosen || _routeChosen ? null : _recommended;
    // Preserve a known measurement for this episode only.
    if (best != null &&
        cinemaMatchPlaybackEpisode(
              current: choice,
              target: best.title,
              routeIndex: best.routeIndex,
            ) ==
            best.episodeIndex) {
      _playQuality(best, showPlaylist: showPlaylist);
    } else {
      _playQuality(
        choice,
        showPlaylist: showPlaylist,
        qualityMode:
            !NakuDevice.isTV && (choice.source.id == originalCatalogSource.id ||
                _comparison.isUltraHD(choice))
            ? CinemaPlaybackQuality.ultraHD
            : CinemaPlaybackQuality.fullHD,
      );
    }
  }

  final _allShows = CinemaShowGuide();
  List<CinemaShowChoice> _availableShowChoices({bool allRoutes = false}) {
    final titles = [
      for (final v in _comparison.catalogue.variants)
        if (v.sourceId != 'douban-discovery' &&
            (allRoutes ||
                !_variantChosen && !_routeChosen ||
                v.key == _selectedTitle.key))
          if (_comparison.catalogue.loaded(v) case final t?
              when cinemaVarietyCategory(t.category))
            t,
    ];
    _scanCutDurations(titles);
    return (allRoutes ? _allShows : _showGuide).build(
      titles,
      _comparison.catalogue.sourceFor,
      road: !allRoutes && _routeChosen ? _road : null,
    );
  }

  Future<void> _openQuark(
    CinemaTitle title,
    AsyncSnapshot<CinemaTitle> snapshot, {
    required bool pick,
  }) async {
    final lookup = _originalLookup;
    if (lookup == null) return;
    if (!pick) {
      final config = await _originalSearch.cloudIndex?.configuration;
      if (!mounted || _disposing || lookup != _originalLookup) return;
      final current = _qualityOptions(title, snapshot, originalRequested: true);
      final anchor = current.regular ?? current.ultraHD?.route;
      if (config?.quark == true && anchor != null) {
        // Enter the player immediately. Let it subscribe to the matching
        // episode and retain an ordinary route if the grant fails.
        _playCompared(
          anchor.title, anchor.source, anchor.routeIndex, anchor.episodeIndex,
          _variants, false, qualityMode: CinemaPlaybackQuality.ultraHD,
        );
        return;
      }
    }
    final file = NakuDevice.isTV
        ? await showMiniQualities(context, lookup)
        : await showCloudMovies(context, lookup);
    if (!mounted || _disposing || file == null) return;
    final selection = lookup.selectCloudEdition(file);
    if (lookup != _originalLookup || selection == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('选集或片源已更新，请重新选择')),
      );
      return;
    }
    final current = _qualityOptions(title, snapshot, originalRequested: true);
    final route = current.regular ?? current.ultraHD?.route;
    if (selection.edition.online?.miniPart == null &&
        route != null && selection.matches.acceptsEpisode(
      cinemaEpisodeLookupLabel(route.episode, title: route.title),
    )) {
      _playCompared(
        route.title, route.source, route.routeIndex, route.episodeIndex,
        _variants, true, original: selection,
        qualityMode: CinemaPlaybackQuality.ultraHD,
      );
      return;
    }
    // A grant can arrive before the catalogue. Never substitute another episode.
    final target = originalPlaybackTarget(_originalSubject ?? title, selection);
    _playCompared(
      target.title, target.source, target.road, target.episode,
      _variants, true, original: selection,
      qualityMode: CinemaPlaybackQuality.ultraHD,
    );
  }

  Widget _qualityControls(
    CinemaTitle title,
    AsyncSnapshot<CinemaTitle> snapshot,
  ) {
    final options = _qualityOptions(title, snapshot);
    final regular = options.regular, original = options.ultraHD;
    final supplemental = _supplementSelection;
    final parts = <OriginalSelection>[
      if (supplemental != null) supplemental,
      if (supplemental != null && supplemental.edition.online!.cloud!.supplementPart == 1)
        for (final next in supplemental.matches.editions.where((e) =>
            cinemaQuarkSupplementCandidate(e) && e.online!.cloud!.supplementPart == 2).take(1))
          (matches: supplemental.matches, edition: next),
    ];
    final sample = regular == null ? null : _comparison.results[regular.key];
    final checkingHD = _checkingRegularHD(sample);
    final showChoices = _availableShowChoices();
    final direct = _publicEpisodes ??
        (regular?.title.isDirectMedia == true ? regular : null);
    final episodes = direct != null && direct.route.episodes.length > 1
        ? [for (var i = 0; i < direct.route.episodes.length; i++)
            CinemaPlaybackCandidate(title: direct.title, source: direct.source,
                routeIndex: direct.routeIndex, episodeIndex: i)]
        : showChoices.isEmpty
            ? _comparison.episodeChoices(original: original?.route)
            : const <CinemaPlaybackCandidate>[];
    final hdReady = _hdReady(snapshot), uhdReady = _uhdReady(snapshot);
    return Wrap(
      key: const ValueKey('cinema-detail-qualities'),
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (regular?.title.isDirectMedia != true && (regular != null || supplemental == null))
          _qualityChip(
            checkingHD ? '检测中' : (sample?.confirmedQualityTier ?? 0) > 0
              ? _qualityLabel(sample!.confirmedQualityTier, sample)
              : '常规',
          key: const ValueKey('detail-quality-regular'),
          highlighted: regular != null && !checkingHD,
          hint: checkingHD ? '正在检测 1080p 线路' : regular == null
              ? (hdReady ? '暂无常规线路' : '正在查找常规线路')
              : (sample?.confirmedQualityTier ?? 0) > 0
              ? '优先 1080p · 线路实测 ${_qualityLabel(sample!.confirmedQualityTier, sample)}'
              : '优先播放 1080p',
          onPlay: regular == null ? null : () => _playQuality(regular),
        ),
        for (final (i, part) in parts.indexed)
          _qualityChip(
            '夸克 · ${part.edition.online!.cloud!.verifiedSize}'
            '${parts.length > 1 ? (i == 0 ? ' 上' : ' 下') : ''}',
            key: ValueKey('detail-quark-supplement-$i'),
            highlighted: i == 0 && regular == null && original == null,
            hint: '播放夸克补充片源',
            onPlay: () => _playQuarkSupplement(part),
          ),
        if (_canSupplement && _publicRoutes.isEmpty && supplemental == null)
          TextButton.icon(
            key: const ValueKey('detail-supplement'),
            onPressed: _checkingPublic || _checkingCatalogue || _checkingQuark
                ? null
                : () => unawaited(_discoverPublic(retry: true)),
            icon: Icon(_publicLookup == null ? Icons.travel_explore_rounded : Icons.refresh_rounded, size: 18),
            label: Text(_checkingPublic || _checkingCatalogue || _checkingQuark
                ? '补搜中…'
                : _publicLookup == null ? '补充片源'
                : _publicLookup!.limited ? 'B站暂限 · 重查其他片源'
                : _publicLookup!.unavailable ? '连接失败 · 重查补充片源'
                : '重查补充片源'),
          ),
        for (final (i, route) in _publicRoutes.indexed)
          _qualityChip(
            _publicRoutes.where((other) => other.source.name == route.source.name).length == 1
                ? route.source.name
                : '${route.source.name} ${_publicRoutes.take(i).where((other) => other.source.name == route.source.name).length + 1}',
            key: ValueKey(route.routeIndex == 0 ? 'detail-public-${route.title.id}'
                : 'detail-public-${route.title.id}-${route.routeIndex}'),
            highlighted: _samePublicRoute(regular, route),
            hint: '播放 ${route.source.name}',
            onPlay: () => _playQuality(_samePublicRoute(regular, route) ? regular! : route),
            pickHint: '选择${route.source.name}集数',
            onPick: route.route.episodes.length < 2 || _samePublicRoute(regular, route) ? null : () {
              setState(() {
                _publicEpisodes = route;
                _episodesExpanded = true;
              });
            },
          ),
        if (_originalSearch.quarkPlaybackOnly && _originalLookup != null)
          _qualityChip(
            original?.selection?.edition.bluRay1080 == true
                ? original!.selection!.edition.bluRayLabel : original == null ? '原画' : '4K 原画',
            key: const ValueKey('source-original'),
            highlighted: regular == null && original != null,
            hint: '用夸克免转存播放原画',
            onPlay: () => _openQuark(title, snapshot, pick: false),
            onPick: () => _openQuark(title, snapshot, pick: true),
          )
        else
          _qualityChip(
            original?.selection?.edition.bluRay1080 == true
                ? original!.selection!.edition.bluRayLabel : original == null ? '原画' : '4K',
            key: const ValueKey('source-original'),
            highlighted: regular == null && original != null,
            hint: original == null
                ? (_originalLookup?.incomplete == true
                      ? '部分原画索引待重试'
                      : uhdReady
                      ? '暂无匹配的原画'
                      : '正在查找原画')
                : original.selection?.edition.chineseSubtitles == true
                ? '播放原画 · 中文字幕'
                : '播放原画',
            onPlay: original == null
                ? (_originalLookup?.incomplete == true
                      ? _retryQualityOptions
                      : null)
                : () => _playQuality(
                    original.route,
                    original: original.selection,
                    qualityMode: CinemaPlaybackQuality.ultraHD,
                  ),
          ),
        if (episodes.isNotEmpty || showChoices.isNotEmpty)
          TextButton.icon(
            key: const ValueKey('detail-quality-episodes'),
            onPressed: () {
              if (_episodesExpanded) _publicEpisodes = null;
              _toggleEpisodes();
            },
            icon: const Icon(Icons.playlist_play_rounded, size: 19),
            label: Text(_episodesExpanded ? '收起选集' : '选集'),
          ),
        if (_episodesExpanded && showChoices.isNotEmpty)
          CinemaShowPicker(
            choices: showChoices,
            onSectionChanged: (section) => _downloadSection = section,
            initialSection: _preferMainShow
                ? CinemaShowSection.main
                : showChoices.first.info.section,
            select: (playlist) {
              setState(() => _episodesExpanded = false);
              _playChosenEpisode(playlist.current, showPlaylist: playlist);
            },
          ),
        if (_episodesExpanded && episodes.isNotEmpty)
          _episodeList(
            episodes.length,
            (i) => episodes[i].episode.name,
            (i) => episodes[i].title.isDirectMedia
                ? _playQuality(episodes[i])
                : _playChosenEpisode(episodes[i]),
          ),
      ],
    );
  }

  Widget _variantLabel(CinemaTitle variant) {
    final choice = _comparison.forVariant(variant);
    final measured = choice == null ? null : _comparison.results[choice.key];
    final name =
        widget.store.sources
            .where((s) => s.id == variant.sourceId)
            .firstOrNull
            ?.name ??
        '已移除片源';
    final width = measured?.width ?? 0, height = measured?.height ?? 0;
    final quality = switch (measured?.confirmedQualityTier ?? 0) {
      0 => _comparison.pending.contains(choice?.key) ? '检测中' : '待检测',
      final tier => _qualityLabel(tier, measured),
    };
    final rate = measured?.mbps;
    final speed =
        measured?.ok == true && rate != null && rate.isFinite && rate > 0
        ? '${rate.toStringAsFixed(rate >= 10 ? 0 : 1)} Mbps'
        : null;
    final summary = [
      quality,
      if (Platform.isMacOS && speed != null) speed,
    ].join(' · ');
    final detail = [
      if ((measured?.confirmedQualityTier ?? 0) > 0) '$width × $height',
      if (measured?.ok == false) measured!.reason,
      if (_comparison.catalogue.errors.containsKey(variant.key))
        _comparison.catalogue.errors[variant.key]!,
    ].where((value) => value.isNotEmpty).join(' · ');
    final recommended =
        _recommended?.title.key == variant.key &&
        !_variantChosen &&
        !_routeChosen;
    final nameLabel = Text(
      cinemaVarietyCategory(variant.category) &&
              cinemaVarietyEdition.hasMatch(variant.title)
          ? '$name · 加更'
          : name,
      maxLines: NakuDevice.isTV ? 1 : null,
      overflow: NakuDevice.isTV ? TextOverflow.ellipsis : null,
      style: TextStyle(fontSize: NakuDevice.isTV ? 16 : 12),
    );
    return Tooltip(
      message: detail,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (NakuDevice.isTV) Flexible(child: nameLabel) else nameLabel,
              if (recommended) ...[
                const SizedBox(width: 6),
                const Tooltip(
                  message: '推荐',
                  child: Icon(
                    Icons.check_rounded,
                    size: 12,
                    color: CinemaTheme.muted,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            summary,
            style: TextStyle(
              fontSize: NakuDevice.isTV ? 13 : 11,
              color: CinemaTheme.muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sourceControls(
    CinemaTitle title,
    AsyncSnapshot<CinemaTitle> snapshot,
  ) {
    if (_compactQuality) {
      final quality = _qualityControls(title, snapshot);
      if (!Platform.isAndroid || _variants.length < 2) return quality;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          quality,
          PopupMenuButton<CinemaTitle>(
            tooltip: '换源',
            onSelected: _selectAndPlayVariant,
            itemBuilder: (_) => [
              for (final v in _variants.where(
                (v) => v.sourceId != originalCatalogSource.id,
              ))
                PopupMenuItem(value: v, child: _variantLabel(v)),
            ],
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.swap_horiz, size: 20),
                  SizedBox(width: 6),
                  Text('换源'),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (_onlyOriginalPlayable) title = _originalAnchor!;
    final recommendedKey = _variantChosen || _routeChosen
        ? null
        : _comparison.measuredRecommendation?.title.key;
    if (!_variantChosen && !_routeChosen && _recommended != null) {
      title = _recommended!.title;
    }
    final selectedSource =
        widget.store.sources
            .where((source) => source.id == title.sourceId)
            .firstOrNull ??
        _selectedSource;
    final road = title.routes.isEmpty
        ? 0
        : (_routeChosen ? _road : _preferredRoad(title)).clamp(
            0,
            title.routes.length - 1,
          );
    final preferredOriginal = _originalEngine.preferred(
      _originalLookup?.playbackMatches,
    );
    final ordinaryVariants = <String, CinemaTitle>{};
    for (final v in _variants.where(
      (v) => v.sourceId != originalCatalogSource.id,
    )) {
      ordinaryVariants.putIfAbsent(
        v.sourceId,
        () => _variantChosen && v.sourceId == _selectedTitle.sourceId
            ? _selectedTitle
            : _comparison.measuredForSource(v.sourceId)?.title ?? v,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '播放资源',
                  style: const TextStyle(
                    color: CinemaTheme.muted,
                    fontSize: 12,
                  ),
                ),
              ),
              if (_discovering || _comparison.running)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
            ],
          ),
          if (_variants.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_originalLookup case final lookup?)
                  if (preferredOriginal case (
                    matches: final matches,
                    edition: final edition,
                  ))
                    CinemaSourceGlow(
                      active: _originalAnchor != null,
                      original: true,
                      palette: _posterPalette,
                      dimmed: false,
                      color:
                          _posterPalette.firstOrNull ?? const Color(0xFFB5C9D0),
                      reduceMotion:
                          CinemaAppearanceScope.of(context).reduceMotion ||
                          MediaQuery.disableAnimationsOf(context),
                      child: ActionChip(
                        key: const ValueKey('source-original'),
                        shape: const StadiumBorder(),
                        side: BorderSide(
                          color: Colors.white.withValues(
                            alpha: _originalAnchor != null ? .12 : .26,
                          ),
                        ),
                        backgroundColor: const Color(0xDC222329),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        avatar: Icon(
                          Icons.high_quality_outlined,
                          size: 17,
                          color: _originalAnchor == null
                              ? null
                              : CinemaTheme.text.withValues(alpha: .84),
                        ),
                        label: Text(
                          [
                            '原画',
                            if (_originalEngine.measured(matches, edition)
                                case final video?)
                              '${video.width}×${video.height}'
                            else if (!edition.chineseSubtitles)
                              '${matches.editions.length} 个版本',
                            if (edition.chineseSubtitles) '中字',
                          ].join(' · '),
                        ),
                        onPressed: _originalAnchor == null
                            ? null
                            : () {
                                _playCompared(
                                  _originalAnchor!,
                                  widget.source,
                                  _originalRoad,
                                  _originalEpisode,
                                  _variants,
                                  true,
                                  original: preferredOriginal,
                                );
                              },
                      ),
                    )
                  else
                    ActionChip(
                      key: const ValueKey('source-original-status'),
                      avatar: lookup.playbackDone
                          ? const Icon(Icons.refresh_rounded, size: 15)
                          : const SizedBox.square(
                              dimension: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                              ),
                            ),
                      label: Text(
                        !lookup.playbackDone
                            ? '原画 · 匹配中'
                            : lookup.incomplete
                            ? '原画 · 连接失败，重试'
                            : '原画 · 暂无匹配',
                      ),
                      onPressed: lookup.playbackDone
                          ? () {
                              _originalSearch.invalidate(
                                _originalSubject!,
                                _originalLabel,
                              );
                              _matchOriginal();
                            }
                          : null,
                    ),
                for (final variant in ordinaryVariants.values)
                  CinemaSourceGlow(
                    key: ValueKey('source-glow:${variant.key}'),
                    active: recommendedKey == variant.key,
                    dimmed:
                        recommendedKey != null && recommendedKey != variant.key,
                    color:
                        _posterPalette.firstOrNull ?? const Color(0xFFB5C9D0),
                    reduceMotion:
                        CinemaAppearanceScope.of(context).reduceMotion ||
                        MediaQuery.disableAnimationsOf(context),
                    child: ChoiceChip(
                      key: ValueKey('source-variant:${variant.key}'),
                      showCheckmark: false,
                      side: BorderSide.none,
                      backgroundColor: Colors.transparent,
                      selectedColor: Colors.white.withValues(alpha: .08),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      label: _variantLabel(variant),
                      selected: variant.key == title.key,
                      onSelected: (_) => _selectAndPlayVariant(variant),
                    ),
                  ),
              ],
            ),
          ],
          if (_discoveryFailed)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '部分片源暂未返回，可继续使用已加载线路',
                style: TextStyle(color: CinemaTheme.muted, fontSize: 11),
              ),
            ),
          if (snapshot.connectionState != ConnectionState.done) ...[
            const SizedBox(height: 18),
            const LinearProgressIndicator(minHeight: 2),
          ],
          if (snapshot.hasError) ...[
            const SizedBox(height: 12),
            Text(
              '片源加载失败：${snapshot.error}',
              style: const TextStyle(color: CinemaTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            FilledButton.tonal(
              onPressed: () {
                setState(
                  () => _detail = widget.repository.detail(
                    _selectedSource,
                    _selectedTitle,
                  ),
                );
                _matchOriginal();
              },
              child: const Text('重试'),
            ),
          ],
          if (snapshot.hasData &&
              title.routes.isEmpty &&
              !_discovering &&
              _originalAnchor == null) ...[
            const SizedBox(height: 14),
            const Text(
              '这个结果暂未提供可播放线路，可尝试其他片源。',
              style: TextStyle(color: CinemaTheme.muted, fontSize: 12),
            ),
          ],
          if ((snapshot.hasData ||
                  _onlyOriginalPlayable ||
                  _recommended != null) &&
              title.routes.isNotEmpty) ...[
            const SizedBox(height: 16),
            if (title.routes.length > 1)
              PopupMenuButton<int>(
                key: const ValueKey('detail-route-menu'),
                tooltip: '选择线路',
                onSelected: (r) {
                  setState(() {
                    _selectedTitle = title;
                    _selectedSource = selectedSource;
                    _detail = Future.value(title);
                    _variantChosen = true;
                    _routeChosen = true;
                    _road = r;
                  });
                  _matchOriginal();
                },
                itemBuilder: (_) => [
                  for (var r = 0; r < title.routes.length; r++)
                    CheckedPopupMenuItem(
                      value: r,
                      checked: road == r,
                      child: Text(title.routes[r].name),
                    ),
                ],
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [Text('选择线路'), Icon(Icons.expand_more, size: 16)],
                  ),
                ),
              ),
            if (title.routes[road].episodes.length > 1 ||
                !cinemaHasMovieVersions(title, road))
              TextButton.icon(
                onPressed: _toggleEpisodes,
                icon: Icon(
                  _episodesExpanded ? Icons.expand_less : Icons.expand_more,
                ),
                label: Text(_episodesExpanded ? '收起选集' : '选集'),
              ),
            if (_episodesExpanded)
              _episodeList(
                title.routes[road].episodes.length,
                (i) => title.routes[road].episodes[i].name,
                (i) => _playCompared(
                  title,
                  selectedSource,
                  road,
                  i,
                  _variants,
                  _variantChosen ||
                      _routeChosen ||
                      cinemaHasMovieVersions(title, road),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _metadata(CinemaTitle title, {required bool cast}) {
    final values = cast
        ? {'导演': title.director, '演员 / 配音': title.actors}
        : {
            '地区': title.area,
            '语言': title.language,
            '类型': title.genres,
            '上映': title.releaseDateText,
            '片长': RegExp(r'^\d+$').hasMatch(title.durationText)
                ? '${title.durationText} 分钟'
                : title.durationText,
            '又名': title.aliases,
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (cast && values.values.every((value) => value.isEmpty))
          const Text(
            '此片源暂未提供演职员资料',
            style: TextStyle(color: CinemaTheme.muted, fontSize: 13),
          ),
        for (final entry in values.entries)
          if (entry.value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: cast ? 76 : 48,
                    child: Text(
                      entry.key,
                      style: const TextStyle(
                        color: CinemaTheme.muted,
                        fontSize: 11,
                        height: 1.9,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SelectableText(
                      entry.value,
                      style: const TextStyle(fontSize: 13, height: 1.7),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _information(
    CinemaTitle title,
    Widget details,
    Widget reviews,
  ) => Padding(
    key: const ValueKey('cinema-detail-information'),
    padding: const EdgeInsets.only(top: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 4,
          runSpacing: 6,
          children: [
            for (final (index, label) in ['简介', '演员', '相似推荐', '影评'].indexed)
              TextButton(
                key: ValueKey('cinema-detail-tab-$index'),
                style: TextButton.styleFrom(
                  foregroundColor: _informationTab == index
                      ? CinemaTheme.text
                      : CinemaTheme.muted,
                  backgroundColor: Colors.transparent,
                  padding: const EdgeInsets.fromLTRB(0, 6, 20, 8),
                  textStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: _informationTab == index
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
                onPressed: () => setState(() => _informationTab = index),
                child: Text(label),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (_informationTab == 0) ...[
          if (title.description.isNotEmpty)
            SelectableText(
              title.description,
              style: const TextStyle(fontSize: 14, height: 1.9),
            ),
          const SizedBox(height: 20),
          _metadata(title, cast: false),
        ],
        if (_informationTab == 1) _metadata(title, cast: true),
        // Keep both independently loaded views mounted when changing tabs;
        // their existing caches, identity edits and retry flows stay intact.
        Offstage(
          key: const ValueKey('cinema-detail-recommendations-pane'),
          offstage: _informationTab != 2,
          child: details,
        ),
        Offstage(
          key: const ValueKey('cinema-detail-reviews-pane'),
          offstage: _informationTab != 3,
          child: reviews,
        ),
      ],
    ),
  );

  static final _episodeStatus = RegExp(
    r'(?:更新至|更新到|全|共|第)\s*(?:第\s*)?[0-9零一二三四五六七八九十百两]+\s*(?:集|话|話|期)|已完[结結]|完[结結]|[连連][载載]中',
  );

  Widget _layout(
    BuildContext context,
    CinemaTitle title,
    AsyncSnapshot<CinemaTitle> snapshot,
    Widget ratings,
    Widget details,
    Widget reviews,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 820;
      final height = constraints.hasBoundedHeight
          ? constraints.maxHeight
          : MediaQuery.sizeOf(context).height * .88;
      final hasArtwork =
          !_posterFailed &&
          (_posterProvider != null ||
              !_posterTerminal &&
                  (_artworkTitle?.poster.isNotEmpty == true ||
                      _artworkTitle?.landscapePoster.isNotEmpty == true));
      // Leave the composition quiet above the information, while reserving a
      // title and playback action on short windows rather than an empty screen.
      final latestStart = (height - 220).clamp(60.0, 440.0);
      final informationTop = hasArtwork
          ? (height * (wide ? .48 : .40))
                .clamp(wide ? 228.0 : 172.0, wide ? 428.0 : 320.0)
                .clamp(60.0, latestStart)
          : 60.0;
      final feather = hasArtwork
          ? (informationTop * .22).clamp(48.0, 88.0)
          : 40.0;
      final left = Column(
        key: const ValueKey('cinema-detail-left'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.title,
            style: TextStyle(
              fontSize: wide ? 42 : 30,
              height: 1.14,
              fontWeight: FontWeight.w600,
              letterSpacing: -.8,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            [
              title.year,
              title.category,
              if (!cinemaVarietyCategory(title.category))
                if (_compactQuality)
                ?_episodeStatus.firstMatch(title.remarks)?.group(0)
              else
                title.remarks,
            ].where((value) => value.isNotEmpty).join(' · '),
            style: const TextStyle(color: CinemaTheme.muted, fontSize: 12),
          ),
          _programmeStatus(),
          const SizedBox(height: 26),
          CinemaNeonRegion(
            key: const ValueKey('cinema-detail-actions-region'),
            ready: true,
            child: _actions(title, snapshot),
          ),
          const SizedBox(height: 20),
          CinemaNeonRegion(
            key: const ValueKey('cinema-detail-ratings-region'),
            ready: _scoresTerminal,
            child: ratings,
          ),
          const SizedBox(height: 24),
          if (_compactQuality)
            CinemaNeonDecode(
              key: const ValueKey('cinema-detail-sources-region'),
              loading: !(_hdReady(snapshot) && _uhdReady(snapshot)),
              regional: true,
              revealOnEntry: true,
              reduceMotion: CinemaAppearanceScope.of(context).reduceMotion,
              child: _sourceControls(title, snapshot),
            )
          else
            CinemaNeonRegion(
              key: const ValueKey('cinema-detail-sources-region'),
              ready:
                  _originalLookup != null ||
                  snapshot.connectionState == ConnectionState.done &&
                      !_discovering,
              child: _sourceControls(title, snapshot),
            ),
          if (NakuDevice.unifiedCinema && _compactQuality &&
              (widget.source.id == originalCatalogSource.id ||
                  widget.source.kind == CinemaSourceKind.maccms) &&
              cinemaCanListPublicVideos(_publicWork))
            CinemaPublicResults(
              key: ValueKey((_publicWork.key, _publicWork.title, _publicWork.doubanId)),
              work: _publicWork,
              create: _newPublicLibrary,
              matches: _publicRoutes,
              onPlay: _playQuality,
            ),
        ],
      );
      final right = CinemaNeonRegion(
        key: const ValueKey('cinema-detail-information-region'),
        ready:
            snapshot.connectionState == ConnectionState.done &&
            (_informationTab < 2 || _informationTerminal),
        child: _information(title, details, reviews),
      );
      return SingleChildScrollView(
        key: const ValueKey('cinema-title-detail-layout'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(height: informationTop - feather),
            Stack(
              children: [
                Positioned.fill(
                  child: _DetailInformationFrost(
                    feather: feather,
                    palette: _posterPalette,
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: math.max(0, height - informationTop + feather),
                  ),
                  child: Padding(
                    key: const ValueKey('cinema-detail-information-surface'),
                    padding: EdgeInsets.fromLTRB(
                      wide ? 38 : 20,
                      feather,
                      wide ? 38 : 20,
                      32,
                    ),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 5, child: left),
                              const SizedBox(width: 28),
                              Expanded(flex: 6, child: right),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [left, const SizedBox(height: 24), right],
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );

  Future<void> _tvMoreVideos() async {
    final chosen = await showDialog<CinemaPlaybackCandidate>(
      context: context,
      builder: (dialog) => Dialog(
        backgroundColor: const Color(0xff191b21),
        child: SizedBox(width: 640, child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Text(cinemaCleanWorkTitle(_publicWork.title, _publicWork.year), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 22,fontWeight: FontWeight.w600))),
              IconButton(autofocus: true, tooltip:'返回详情', icon:const Icon(Icons.close), onPressed:()=>Navigator.pop(dialog)),
            ]),
            Flexible(child: SingleChildScrollView(child: Column(children:[
              for (final route in _publicRoutes)
                ListTile(
                  title: Text(route.source.name),
                  subtitle: Text(route.route.episodes.length > 1
                      ? '选集 · ${route.route.episodes.length}'
                      : route.episode.name),
                  leading: Icon(route.route.episodes.length > 1
                      ? Icons.video_library_outlined
                      : Icons.play_circle_outline_rounded),
                  focusColor: const Color(0xff344962),
                  onTap: () async {
                    final chosen = await cinemaTVPublicRoute(dialog, route);
                    if (chosen != null && dialog.mounted &&
                        ModalRoute.isCurrentOf(dialog) == true) {
                      Navigator.pop(dialog, chosen);
                    }
                  },
                ),
              CinemaPublicResults(
                work:_publicWork,create:_newPublicLibrary,matches:_publicRoutes,
                onPlay:(route)=>Navigator.pop(dialog,route),
              ),
            ]))),
          ]),
        )),
      ),
    );
    if (mounted && chosen != null) _playQuality(chosen);
  }

  ({Widget controls, Widget? picker}) _tvControls(
    CinemaTitle title,
    AsyncSnapshot<CinemaTitle> snapshot,
  ) {
    // Don't replace the list under the cursor when a late probe wins.
    final season = _tvSeason;
    if (!_variantChosen && !_routeChosen && _recommended != null) {
      title = _recommended!.title;
    }
    title = season?.title ?? title;
    final selectedSource =
        season?.source ??
        widget.store.sourceById(title.sourceId) ??
        _selectedSource;
    final road = season?.road ?? _preferredRoad(title);
    final showChoices = season == null
        ? _availableShowChoices()
        : const <CinemaShowChoice>[];
    final lookup = _originalLookup;
    final options = lookup == null
        ? null
        : _qualityOptions(title, snapshot, originalRequested: true);
    final original = options?.ultraHD;
    final hasMiniDrive =
        CinemaMiniClient.instance.cloud(
          widget.store.extras['miniPlaybackMode'],
        ) !=
        null;
    final pendingDrive = lookup?.cloudBusy == true && hasMiniDrive
        ? options?.regular
        : null;
    final retryDrive =
        hasMiniDrive &&
        lookup?.playbackDone == true &&
        lookup?.tvCloudSelection == null &&
        original == null &&
        _originalSubject != null;
    final episodes = road >= 0 && road < title.routes.length
        ? title.routes[road].episodes
        : const <CinemaEpisode>[];
    final canPick = showChoices.isNotEmpty || episodes.length > 1;
    final saved = widget.resume ?? widget.store.historyFor(title);
    final current = saved == null ? null : cinemaResumeSelection(title, saved);
    final variants = [
      for (final variant in _variants)
        if (widget.store.sourceById(variant.sourceId)?.enabled == true) variant,
    ];
    final active =
        variants.where((v) => v.key == title.key).firstOrNull ??
        variants.firstOrNull;
    Widget variantButton(CinemaTitle variant) => CinemaTVFocus(
      radius: 12,
      scale: 1,
      key: ValueKey('tv-source-control:${variant.key}'),
      child: ChoiceChip(
        key: ValueKey('source-variant:${variant.key}'),
        focusNode: _tvVariantFocus.putIfAbsent(
          variant.key,
          () => FocusNode(debugLabel: 'TV source ${variant.key}'),
        ),
        labelStyle: const TextStyle(fontFamily: 'MI_Sans_Regular'),
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 216),
          child: _variantLabel(variant),
        ),
        selected: variant.key == title.key,
        onSelected: (_) => _selectAndPlayVariant(variant),
      ),
    );
    final controls = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (canPick)
          TextButton.icon(
            key: const ValueKey('tv-detail-episodes'),
            focusNode: _tvEpisodesFocus ??= FocusNode(
              debugLabel: 'TV episodes',
            ),
            style: CinemaTVButtons.style(chosen: _episodesExpanded),
            onPressed: () {
              if (_episodesExpanded) return _closeTVPicker();
              if (_tvSourcesExpanded) _playSelectionTicket++;
              _tvSourcesExpanded = false;
              if (showChoices.isEmpty) {
                _tvSeason = (title: title, source: selectedSource, road: road);
              } else {
                _enterTVPicker();
              }
              _toggleEpisodes();
            },
            icon: Icon(
              _episodesExpanded
                  ? Icons.expand_less
                  : Icons.video_library_outlined,
            ),
            label: Text(
              '选集 · ${showChoices.isNotEmpty ? showChoices.length : episodes.length} 集',
            ),
          ),
        if (variants.length > 1)
          TextButton.icon(
            key: const ValueKey('tv-detail-sources'),
            focusNode: _tvSourcesFocus ??= FocusNode(debugLabel: 'TV sources'),
            style: CinemaTVButtons.style(chosen: _tvSourcesExpanded),
            onPressed: () {
              if (_tvSourcesExpanded) return _closeTVPicker();
              setState(() {
                _episodesExpanded = false;
                _tvSeason = null;
                _downloadSection = null;
                _tvSourcesExpanded = true;
              });
              _enterTVPicker(source: active?.key);
            },
            icon: Icon(
              _tvSourcesExpanded ? Icons.expand_less : Icons.swap_horiz_rounded,
            ),
            label: Text('换源 · ${variants.length}'),
          ),
        if (_originalEngine.available && lookup != null)
          CinemaTVFocus(
            radius: 12,
            scale: 1,
            child: ActionChip(
              key: const ValueKey('tv-detail-original'),
              focusNode: _originalFocus ??= (FocusNode(debugLabel: 'TV original')
                ..addListener(_scheduleMiniDwell)),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              labelStyle: TextStyle(
                fontFamily: 'MI_Sans_Regular',
                fontSize: 17,
                color: original == null ? null : const Color(0xffffc16a),
              ),
              label: Text(
                original?.selection?.edition.bluRay1080 == true
                    ? original!.selection!.edition.bluRayLabel
                    : original?.selection?.edition.online?.miniVerified == true
                    ? '夸克 4K 原画'
                    : original != null
                    ? (_comparison.results[original.route.key]?.confirmedQualityTier ?? 0) >= 2160
                        ? '4K 原画'
                        : '查找原画'
                    : pendingDrive != null
                    ? '查找原画'
                    : !lookup.playbackDone
                    ? '正在匹配原画'
                    : retryDrive && lookup.cloudErrors.contains('夸克登录已失效')
                    ? '请在 Mini 登录夸克'
                    : retryDrive && lookup.cloudErrors.contains('没有兼容当前屏幕的原画')
                    ? '重试兼容原画'
                    : retryDrive && lookup.cloudErrors.contains('夸克未允许读取')
                    ? '读取受限 · 重试'
                    : lookup.hasLowerDirectory || lookup.incomplete || retryDrive
                    ? '重试原画'
                    : _originalEngine.preferred(lookup.playbackMatches) !=
                              null &&
                          _supportedOriginal == null
                    ? '原画格式不兼容'
                    : '暂无原画',
              ),
              onPressed: original != null
                  ? () => _playQuality(
                      original.route,
                      original: original.selection,
                      qualityMode: CinemaPlaybackQuality.ultraHD,
                    )
                  : pendingDrive != null
                  ? () => _playQuality(
                      pendingDrive,
                      qualityMode: CinemaPlaybackQuality.ultraHD,
                    )
                  : retryDrive
                  ? _retryTVOriginal
                  : lookup.playbackDone && lookup.incomplete
                  ? _retryTVOriginal
                  : null,
            ),
          ),
        if (hasMiniDrive && lookup != null && lookup.canBroadenCloud)
          TextButton.icon(
            key: const ValueKey('tv-detail-mini-qualities'),
            style: CinemaTVButtons.style(),
            onPressed: () => _openQuark(title, snapshot, pick: true),
            icon: const Icon(Icons.video_settings_rounded, size: 20),
            label: const Text('查看其他清晰度'),
          ),
        if ((widget.source.id == originalCatalogSource.id ||
                widget.source.kind == CinemaSourceKind.maccms) &&
            cinemaCanListPublicVideos(_publicWork))
          TextButton.icon(
            key: const ValueKey('tv-public-videos'),
            style: CinemaTVButtons.style(),
            onPressed: _tvMoreVideos,
            icon: const Icon(Icons.live_tv_outlined, size: 20),
            label: const Text('B 站及更多'),
          ),
        if (active != null && (!_tvSourcesExpanded || variants.length == 1))
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 196),
            child: TextButton.icon(
              key: ValueKey('source-variant:${active.key}'),
              style: CinemaTVButtons.style(),
              icon: const Icon(Icons.play_circle_outline_rounded, size: 20),
              label: Text(
                widget.store.sourceById(active.sourceId)!.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () => _selectAndPlayVariant(active),
            ),
          ),
        if (active != null &&
            (_tvSourcesExpanded || variants.length == 1) &&
            widget.source.id != cinemaNASSource.id &&
            !title.isDirectMedia)
          IconButton(
            key: const ValueKey('tv-recheck-sources'),
            tooltip: _tvRefreshingSources || _comparison.running
                ? '检测中…'
                : '重新检测',
            style: CinemaTVButtons.style().copyWith(
              minimumSize: const WidgetStatePropertyAll(Size.square(48)),
              padding: const WidgetStatePropertyAll(EdgeInsets.all(10)),
            ),
            onPressed: _recheckTVSources,
            icon: Icon(
              _tvRefreshingSources || _comparison.running
                  ? Icons.hourglass_top_rounded
                  : Icons.refresh_rounded,
            ),
          ),
      ],
    );
    Widget? picker;
    if (_tvSourcesExpanded && variants.length > 1) {
      picker = Wrap(
        spacing: 12,
        runSpacing: 10,
        children: [for (final variant in variants) variantButton(variant)],
      );
    } else if (_episodesExpanded && showChoices.isNotEmpty) {
      picker = Focus(
        focusNode: _tvGuideFocus ??= FocusNode(
          debugLabel: 'TV programme guide',
        ),
        canRequestFocus: false,
        skipTraversal: true,
        child: CinemaShowPicker(
          choices: showChoices,
          onSectionChanged: (section) => _downloadSection = section,
          select: (playlist) {
            _closeTVPicker();
            _playChosenEpisode(playlist.current, showPlaylist: playlist);
          },
        ),
      );
    } else if (_episodesExpanded && episodes.length > 1) {
      final history = widget.historyEpisode;
      final index = current?.routeIndex == road
          ? current!.episodeIndex
          : history == null
          ? -1
          : cinemaMatchPlaybackEpisode(
                  current: history,
                  target: title,
                  routeIndex: road,
                ) ??
                -1;
      picker = CinemaTVEpisodeShelf(
        episodes: episodes,
        current: index,
        onExit: _closeTVPicker,
        select: (i) {
          _closeTVPicker();
          _playCompared(
            title,
            selectedSource,
            road,
            i,
            _variants,
            _variantChosen || _routeChosen,
          );
        },
      );
    }
    return (controls: controls, picker: picker);
  }

  Widget _tvDetail(CinemaTitle title, AsyncSnapshot<CinemaTitle> snapshot) {
    final viewport = MediaQuery.sizeOf(context);
    final compact = viewport.height < 600;
    final gutter = (viewport.width * .045).clamp(28.0, 96.0);
    final posterWidth = (viewport.width * .225).clamp(144.0, 340.0);
    const fallback = ColoredBox(
      color: Color(0xFF161618),
      child: Center(
        child: Icon(
          Icons.local_movies_outlined,
          color: CinemaTheme.muted,
          size: 38,
        ),
      ),
    );
    // A successful source comparison changes sourceId, not the image host.
    // Keep the chart artwork stable and use the supplier's image as backup.
    final card = widget.originalIdentity;
    final posters = {
      if (card?.sourceId == 'douban-discovery') card!.poster,
      title.poster,
      widget.title.poster,
    }.where((url) => url.isNotEmpty).toList();
    Widget image(int index) {
      if (index >= posters.length) return fallback;
      final url = posters[index];
      return CachedNetworkImage(
        imageUrl: url,
        cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
        httpHeaders: CinemaDetailArtwork(url: url).headers,
        memCacheWidth: cinemaTVPosterDecodeWidth(
          posterWidth,
          MediaQuery.devicePixelRatioOf(context),
        ),
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => image(index + 1),
      );
    }

    final poster = widget.tvPoster ?? image(0);
    final controls = _tvControls(title, snapshot);
    final saved = widget.resume;
    final metadata = {
      title.year,
      title.area,
      _tvDisplayCategory(title.category),
      title.durationText,
    }.where((s) => s.isNotEmpty).join('   ·   ');
    final detail = DecoratedBox(
      key: const ValueKey('tv-static-detail'),
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-.7, -.55),
          radius: 1.18,
          colors: [Color(0xff302820), Color(0xff171719), Color(0xff0b0b0d)],
        ),
      ),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _tvDetailKey,
        child: SingleChildScrollView(
          key: const ValueKey('cinema-title-detail-layout'),
          padding: EdgeInsets.fromLTRB(gutter, compact ? 22 : 42, gutter, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: posterWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          key: const ValueKey('tv-detail-poster'),
                          width: posterWidth,
                          height: posterWidth * 1.5,
                          child: RepaintBoundary(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: poster,
                            ),
                          ),
                        ),
                        if (saved != null && saved.positionSeconds > 0)
                          CinemaTVDetailProgress(history: saved),
                      ],
                    ),
                  ),
                  SizedBox(width: compact ? 24 : 40),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cinemaMediaBaseTitle(title.title),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact
                                ? 34
                                : viewport.width > 1500
                                ? 56
                                : 46,
                            height: 1.12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: compact ? 8 : 12),
                        Text(
                          metadata,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 16 : 18,
                            color: const Color(0xffd5d1c9),
                          ),
                        ),
                        SizedBox(height: compact ? 14 : 24),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: CinemaTVRatings(
                            title: title,
                            repository: widget.ratingsRepository,
                            resolveTitle: widget.resolveRatingsTitle,
                          ),
                        ),
                        SizedBox(height: compact ? 16 : 26),
                        // Keep a disabled play slot focused while a route resolves.
                        MediaQuery(
                          data: MediaQuery.of(context).copyWith(
                            navigationMode: NavigationMode.directional,
                          ),
                          child: _actions(title, snapshot),
                        ),
                        SizedBox(height: compact ? 10 : 16),
                        controls.controls,
                        _programmeStatus(),
                        if (snapshot.hasError && title.routes.isEmpty) ...[
                          const SizedBox(height: 12),
                          const Text('暂时未能读取影片，请返回后重试。'),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (controls.picker case final picker?) ...[
                SizedBox(height: compact ? 16 : 24),
                picker,
              ] else if (title.description.isNotEmpty ||
                  title.director.isNotEmpty ||
                  title.actors.isNotEmpty) ...[
                SizedBox(height: compact ? 18 : 28),
                CinemaTVSynopsis(title: title),
              ],
            ],
          ),
        ),
      ),
    );
    return PopScope<void>(
      canPop: !_episodesExpanded && !_tvSourcesExpanded,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && mounted && (_episodesExpanded || _tvSourcesExpanded)) {
          _closeTVPicker();
        }
      },
      child: detail,
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: CinemaTheme.of(context),
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * (NakuDevice.isTV ? 1 : .88),
      child: FutureBuilder<CinemaTitle>(
        future: _detail,
        initialData: _selectedTitle.routes.isNotEmpty ? _selectedTitle : null,
        builder: (context, latestResult) {
          final scoped = _comparison.catalogue.loaded(_selectedTitle);
          final latest = scoped == null || latestResult.data?.key != scoped.key
              ? latestResult
              : AsyncSnapshot<CinemaTitle>.withData(
                  latestResult.connectionState,
                  scoped,
                );
          // FutureBuilder keeps the prior result while the next source loads.
          // Preserve the page elements without presenting a prior route as new.
          final snapshot =
              latest.connectionState != ConnectionState.done &&
                  (latest.hasError || latest.data?.key != _selectedTitle.key)
              ? _selectedTitle.routes.isEmpty
                    ? const AsyncSnapshot<CinemaTitle>.nothing().inState(
                        latest.connectionState,
                      )
                    : AsyncSnapshot<CinemaTitle>.withData(
                        latest.connectionState,
                        _selectedTitle,
                      )
              : latest;
          // Keep rating identity widgets stable across tab, hover and source
          // discovery updates; merging metadata otherwise makes a new object
          // on every build and restarts independent ratings requests.
          if (snapshot.data != null &&
              (!identical(_resolvedInput, snapshot.data) ||
                  _resolvedTitle?.key != _selectedTitle.key)) {
            _resolvedInput = snapshot.data;
            _resolvedTitle = inheritCinemaRatingMetadata(
              inheritCinemaRatingMetadata(snapshot.data!, _selectedTitle),
              widget.title,
            );
          }
          final title = snapshot.data == null
              ? _selectedTitle
              : _resolvedTitle!;
          final artworkTitle = _artworkTitle;
          if (artworkTitle == null ||
              artworkTitle.key == title.key ||
              _posterProvider == null &&
                  artworkTitle.poster.isEmpty &&
                  artworkTitle.landscapePoster.isEmpty) {
            _artworkTitle = title;
          }
          if (!identical(_ratingsTitle, title)) {
            _ratingsTitle = title;
            _ratingTicket++;
            _ratingsTerminal = false;
            _scoresTerminal = false;
            _informationTerminal = false;
          }
          if (NakuDevice.isTV) return _tvDetail(title, snapshot);
          _watchPoster(_artworkTitle!);
          final generation = _detailGeneration;
          final ratingTicket = _ratingTicket;
          final sourceTerminal =
              snapshot.connectionState == ConnectionState.done;
          final readiness = [
            sourceTerminal,
            !_discovering,
            _ratingsTerminal,
            _posterTerminal,
          ];
          final completed = readiness.where((value) => value).length;
          // Readiness belongs to the current requests and decoded frame. A
          // prior source/identity finishing cannot latch later work as ready.
          _presentationReady = completed == readiness.length;
          return CinemaNeonDecode(
            key: const ValueKey('cinema-detail-page-reveal'),
            loading: !_presentationReady,
            progress: completed / readiness.length,
            regional: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: CinemaDetailFrost(
                        key: ValueKey('cinema-detail-frost'),
                      ),
                    ),
                  ),
                  if (_posterProvider != null)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: MediaQuery.sizeOf(context).height * .66,
                      child: CinemaNeonRegion(
                        key: const ValueKey('cinema-detail-poster-region'),
                        ready: _posterTerminal,
                        child: CinemaArtworkBackdrop(
                          image: _posterProvider!,
                          alignment: const Alignment(0, -.55),
                          shadeLeading: true,
                        ),
                      ),
                    ),
                  CinemaRatingsPanel(
                    title: title,
                    sourceName: _selectedSource.name,
                    repository: widget.ratingsRepository,
                    onRecommendationSelected: widget.onRecommendationSelected,
                    compact: true,
                    onLoadState: (state) {
                      if (!mounted ||
                          _disposing ||
                          generation != _detailGeneration ||
                          ratingTicket != _ratingTicket ||
                          state.titleKey != _selectedTitle.key ||
                          (_ratingsTerminal == state.terminal &&
                              _scoresTerminal == !state.ratingsLoading &&
                              _informationTerminal == !state.detailsLoading)) {
                        return;
                      }
                      setState(() {
                        _ratingsTerminal = state.terminal;
                        _scoresTerminal = !state.ratingsLoading;
                        _informationTerminal = !state.detailsLoading;
                      });
                    },
                    layoutBuilder: (context, ratings, details, reviews) =>
                        _layout(
                          context,
                          title,
                          snapshot,
                          ratings,
                          details,
                          reviews,
                        ),
                  ),
                  Positioned(
                    top: 12,
                    right: 14,
                    child: IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                  if (_posterTerminal &&
                      (_posterFailed || _posterLimited) &&
                      _ratingsTerminal)
                    Positioned(
                      top: 12,
                      left: 18,
                      child: TextButton.icon(
                        key: const ValueKey('cinema-detail-artwork-retry'),
                        onPressed: () =>
                            setState(() => _watchPoster(title, force: true)),
                        icon: const Icon(Icons.refresh_rounded, size: 14),
                        label: Text(
                          _posterFailed ? '海报暂未加载' : '高清海报暂不可用',
                          style: const TextStyle(
                            color: CinemaTheme.muted,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// The veil belongs to the scrolling information, not to the artwork. Its
/// feather finishes before text starts, so the image keeps its full composition.
class _DetailInformationFrost extends StatelessWidget {
  const _DetailInformationFrost({required this.feather, required this.palette});
  final double feather;
  final List<Color> palette;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: CinemaAppearanceScope.of(context),
    builder: (context, _) {
      final appearance = CinemaAppearanceScope.of(context);
      final solid = appearance.reduceTransparency;
      final atmosphere = CinemaPosterAtmosphere(
        palette: palette,
        active: palette.isNotEmpty && !appearance.reduceMotion,
      );
      final veil = CustomPaint(
        painter: _DetailInformationFrostPainter(feather, solid: solid),
        foregroundPainter: solid ? null : _DetailInformationFeather(feather),
        child: solid
            // Reducing transparency removes backdrop blur, not color motion.
            // Mask only the isolated color layer so the poster is never erased.
            ? ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => ui.Gradient.linear(
                  bounds.topLeft,
                  bounds.topLeft + Offset(0, feather),
                  const [Colors.transparent, Colors.white],
                ),
                child: atmosphere,
              )
            : atmosphere,
      );
      return IgnorePointer(
        child: ClipRect(
          key: const ValueKey('cinema-detail-information-frost'),
          child: solid
              ? veil
              : BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: veil,
                ),
        ),
      );
    },
  );
}

class _DetailInformationFrostPainter extends CustomPainter {
  const _DetailInformationFrostPainter(this.feather, {required this.solid});
  final double feather;
  final bool solid;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    if (solid) {
      // Without a backdrop layer, dstIn would also erase the artwork already
      // beneath us. Source-over alpha leaves that composition intact at the lip.
      canvas.drawRect(
        bounds,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(0, feather),
            const [
              Color(0x001B1B1F),
              Color(0x301B1B1F),
              Color(0xB81B1B1F),
              Color(0xFF1B1B1F),
            ],
            const [0, .32, .72, 1],
          ),
      );
      return;
    }
    canvas.drawRect(
      bounds,
      Paint()..color = const Color(0xFF1B1B1F).withValues(alpha: .92),
    );
  }

  @override
  bool shouldRepaint(_DetailInformationFrostPainter oldDelegate) =>
      oldDelegate.feather != feather || oldDelegate.solid != solid;
}

class _DetailInformationFeather extends CustomPainter {
  const _DetailInformationFeather(this.feather);
  final double feather;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Mask inside the backdrop layer so both tint and actual blur disappear
    // together above the information, without a rectangular filter boundary.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, feather),
          const [
            Colors.transparent,
            Color(0x30FFFFFF),
            Color(0xB8FFFFFF),
            Colors.white,
          ],
          const [0, .32, .72, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_DetailInformationFeather oldDelegate) =>
      oldDelegate.feather != feather;
}
