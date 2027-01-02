import 'mini/mini_client.dart';
import 'mini/mini_cloud_client.dart' show MiniCloudClient;
import 'mini/mini_quality_picker.dart';
import 'cinema_player_inspector.dart';
import 'cinema_presentation_progress.dart';
import 'package:clock/clock.dart' as monotonic;
import 'cinema_timeline_preview.dart';
import 'cinema_movie_versions.dart';
import 'cinema_original_match.dart';
import 'cinema_uhd_online.dart';
import 'cinema_uhd_history.dart';
import 'cinema_original_engine.dart';
import 'cinema_quark_supplement.dart';
import 'cinema_original_stream_view.dart' show OriginalSupplyTooSlow;
import 'cinema_original_playback_race.dart';
import 'cinema_original_stall_monitor.dart';
import 'cinema_playback_pressure.dart';
import 'cinema_original_startup_guard.dart';
import 'cinema_original_search.dart';
import 'cinema_cloud_panel.dart' show showCloudMovies;
import 'cinema_downloads.dart' show cinemaSavedOriginalTitle;
import 'cinema_video_metadata.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'cinema_playback_buffer.dart';
import 'cinema_tv_background_policy.dart';
import 'cinema_buffer_status.dart';
import 'cinema_homepod_player_route.dart';
import 'cinema_keyboard_transport.dart';
import 'cinema_subtitle_auto_sync.dart';
import 'cinema_danmaku.dart';
import 'cinema_logvar_client.dart';
import 'cinema_playback_recovery.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/services/platform/desktop_fullscreen.dart';
import 'cinema_lan_cast.dart';
import 'package:kazumi/features/cinema/naku_update_service.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/services/player/playback_quality.dart';
import 'cinema_quality_sheet.dart';
import 'cinema_tracks_sheet.dart';
import 'cinema_subtitle_appearance.dart';
import 'cinema_online_subtitles.dart';
import 'cinema_macos_subtitles.dart';
import 'cinema_file_captions.dart';
import 'cinema_media_identity.dart' show cinemaTitleAliases;
import 'cinema_live_subtitles.dart';
import 'cinema_tv_native_player.dart';
import 'cinema_tv_frame_captions.dart';
import 'cinema_tv_response.dart';
import 'cinema_tv_audio_tracks.dart';
import 'cinema_external_subtitles.dart';
import 'cinema_season_subtitle_controller.dart';
import 'cinema_mobile_playback_bar.dart';
import 'cinema_media_cache.dart';
import 'cinema_pause_cache_policy.dart';
import 'package:kazumi/services/platform/macos_playback_power.dart';
import 'package:kazumi/services/platform/desktop_window_bounds.dart';
import 'cinema_media_transport.dart';
import 'cinema_media_routing.dart';
import 'cinema_route_probe.dart';
import 'cinema_source_priority.dart';
import 'cinema_source_health.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:kazumi/services/player/playback_lifecycle.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'cinema_download_sheet.dart';
import 'cinema_media_source.dart';
import 'cinema_public_series.dart';
import 'cinema_nas_media.dart';
import 'cinema_scene_marks.dart';
import 'cinema_scene_panel.dart';
import 'cinema_season_skip.dart';
import 'cinema_settings_host_binding.dart';
import 'cinema_nas_playback.dart';
import 'cinema_rating_identity_search.dart';
import 'cinema_search_discovery.dart';
export 'cinema_media_source.dart' show cinemaUsesDirectMedia;
import 'package:kazumi/services/player/native_playback_setup.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/services/storage/storage.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/pages/player/player_keyboard_shortcuts.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/desktop_window_close.dart';
import 'package:kazumi/services/platform/desktop_window_controls.dart';
import 'package:kazumi/services/player/player_error_mapper.dart';
import 'package:kazumi/services/video_source/video_source_service.dart';
import 'package:kazumi/services/video_source/webview_video_source_service.dart';

import 'cinema_models.dart';
import 'cinema_catalog_work.dart';
import 'cinema_programme.dart';
import 'cinema_show_calendar.dart';
import 'cinema_playback_preferences.dart';
import 'cinema_ratings.dart';
import 'cinema_ratings_panel.dart';
import 'cinema_douban_reviews.dart';
import 'cinema_theme.dart';
import 'cinema_work_sources.dart';
import 'cinema_watch_together.dart';
import 'cinema_sync_sheet.dart';
import 'package:window_manager/window_manager.dart';
import 'package:kazumi/services/player/pip_utils.dart';
import 'package:kazumi/services/shaders/shader_asset_service.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:kazumi/utils/constants.dart';
import 'package:kazumi/utils/media.dart';

import 'cinema_playback_candidates.dart';
import 'cinema_series_episodes.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_aggregate_catalog.dart'
    show CinemaAggregateKind, cinemaMatchesAggregateKind;
import 'cinema_show_picker.dart';
import 'cinema_seasons.dart' show cinemaVarietyEdition;
import 'cinema_variety_episode.dart';
import 'cinema_repository.dart';
import 'cinema_store.dart';
import 'cinema_player_preferences.dart';
import 'cinema_video_gestures.dart';
import 'cinema_mobile_gestures.dart';
import 'cinema_mobile_video_controls.dart';
import 'cinema_player_entrance.dart';
import 'cinema_player_poster_light.dart';
import 'cinema_tv_player_controls.dart';
import 'cinema_tv_routes.dart';
import 'cinema_tv_preview.dart';
import 'cinema_tv_auxiliary.dart';
import 'cinema_tv_diagnostics.dart';
import 'cinema_tv_original_startup.dart';
import 'cinema_tv_comfort.dart';
import 'cinema_tv_media_policy.dart';
import 'cinema_tv_route_score.dart';
import 'cinema_tv_startup.dart';
import 'cinema_tv_session.dart';

/// Locate the saved episode in a fresh catalogue without trusting old indexes.
({int routeIndex, int episodeIndex})? cinemaResumeSelection(
  CinemaTitle current,
  CinemaHistory saved,
) {
  if (current.key != saved.title.key ||
      saved.routeIndex < 0 ||
      saved.routeIndex >= saved.title.routes.length) {
    return null;
  }
  final oldRoute = saved.title.routes[saved.routeIndex];
  if (saved.episodeIndex < 0 ||
      saved.episodeIndex >= oldRoute.episodes.length) {
    return null;
  }
  final oldEpisode = oldRoute.episodes[saved.episodeIndex];
  final hasScope = current.routes.any(
    (route) => route.episodes.any((episode) => episode.seasonEpisode != null),
  );
  final scopedSaved = cinemaScopedPlaybackTitle(
    saved.title,
    window: hasScope
        ? cinemaEpisodeWindow(current, [
            (title: current, origin: current.sourceId),
          ])
        : null,
  );
  final preserved = identical(scopedSaved, saved.title)
      ? oldEpisode
      : scopedSaved.routes
            .where((route) => route.name == oldRoute.name)
            .expand((route) => route.episodes)
            .where((episode) => episode.url == oldEpisode.url)
            .firstOrNull;
  if (preserved == null) return null;
  final oldNumber = cinemaPlaybackEpisodeCoordinate(scopedSaved, preserved);
  final show =
      cinemaVarietyCategory(scopedSaved.category) ||
          cinemaVarietyCategory(current.category)
      ? CinemaShowEpisode.forRoute(scopedSaved, oldRoute, preserved)
      : null;
  final byUrl = <({int routeIndex, int episodeIndex})>[];
  final byName = <({int routeIndex, int episodeIndex})>[];
  for (var route = 0; route < current.routes.length; route++) {
    for (
      var episode = 0;
      episode < current.routes[route].episodes.length;
      episode++
    ) {
      final candidate = current.routes[route].episodes[episode];
      if (show != null &&
          !show.compatibleSlot(
            CinemaShowEpisode.forRoute(
              current,
              current.routes[route],
              candidate,
            ),
          )) {
        continue;
      }
      final selection = (routeIndex: route, episodeIndex: episode);
      if (oldEpisode.url.isNotEmpty && candidate.url == oldEpisode.url) {
        byUrl.add(selection);
      }
      if (oldRoute.name.trim().isNotEmpty &&
          oldEpisode.name.trim().isNotEmpty &&
          current.routes[route].name.trim() == oldRoute.name.trim() &&
          (candidate.name.trim() == preserved.name.trim() ||
              show == null &&
                  oldNumber.season != null &&
                  oldNumber.episode != null &&
                  oldNumber ==
                      cinemaPlaybackEpisodeCoordinate(current, candidate))) {
        byName.add(selection);
      }
    }
  }
  if (byUrl.isNotEmpty) {
    // Identical media can appear in multiple routes; retain the old label
    // where possible, while allowing it to move to another route.
    return byUrl
            .where(
              (selection) =>
                  current.routes[selection.routeIndex].name == oldRoute.name,
            )
            .firstOrNull ??
        byUrl.first;
  }
  // Rotating signed links can change URL. Names are safe only if unambiguous.
  if (byName.length <= 1) return byName.firstOrNull;
  final first = byName.first;
  final route = current.routes[first.routeIndex];
  final url = route.episodes[first.episodeIndex].url;
  return url.isNotEmpty &&
          byName.every((row) =>
              row.routeIndex == first.routeIndex &&
              route.episodes[row.episodeIndex].url == url)
      ? first
      : null;
}

/// Legacy rows kept a file hash after original playback. Metadata without
/// a file, or a later successful ordinary stream, is not a 4K selection.
bool cinemaResumesOriginal(
  CinemaTitle title,
  CinemaHistory? history,
  int routeIndex,
  int episodeIndex,
) {
  if (history == null ||
      cinemaResumePosition(title, history, routeIndex, episodeIndex) == 0) {
    return false;
  }
  if (history.playedOriginal != null) return history.playedOriginal!;
  final ref = history.title.originalReference;
  if (ref == null || ref.hash.isEmpty) return false;
  if (ref.episode == null) return true;
  final episode = title.routes[routeIndex].episodes[episodeIndex];
  final part = originalEpisode(cinemaEpisodeLookupLabel(episode, title: title));
  return part.episode == ref.episode &&
      (part.season == null || part.season == ref.season);
}

/// Resume only the same source, title and media the user selected.
int cinemaResumePosition(
  CinemaTitle title,
  CinemaHistory? history,
  int routeIndex,
  int episodeIndex,
) {
  if (history == null || history.positionSeconds <= 0) {
    return 0;
  }
  final selection = cinemaResumeSelection(title, history);
  if (selection == null ||
      selection.routeIndex != routeIndex ||
      selection.episodeIndex != episodeIndex) {
    return 0;
  }
  if (history.durationSeconds > 0 &&
      history.positionSeconds >= history.durationSeconds - 8) {
    return 0;
  }
  return history.positionSeconds;
}

/// Route changes may carry a position only to one unambiguous matching episode.
({int episodeIndex, int positionSeconds})? cinemaRouteSwitchSelection({
  required CinemaEpisode currentEpisode,
  required CinemaRoute targetRoute,
  required int positionSeconds,
}) {
  final name = currentEpisode.name.trim();
  if (name.isEmpty) return null;
  final matches = <int>[];
  for (var index = 0; index < targetRoute.episodes.length; index++) {
    if (targetRoute.episodes[index].name.trim() == name) matches.add(index);
  }
  if (matches.length != 1) return null;
  return (
    episodeIndex: matches.single,
    positionSeconds: positionSeconds < 0 ? 0 : positionSeconds,
  );
}

/// Requires sustained lack of progress while playback is requested. Pausing,
/// seeking, resuming, and reaching the end all reset the observation window.
class CinemaPlaybackWatchdog {
  CinemaPlaybackWatchdog({this.timeout = const Duration(seconds: 30)});
  final Duration timeout;
  DateTime? _lastProgressAt;
  Duration? _lastPosition;
  bool _wasPlaying = false;
  DateTime? _lastSample;

  void reset() {
    _lastProgressAt = null;
    _lastPosition = null;
    _wasPlaying = false;
    _lastSample = null;
  }

  bool sample({
    required DateTime now,
    required Duration position,
    required bool playing,
    required bool completed,
  }) {
    final gap = _lastSample == null ? null : now.difference(_lastSample!);
    _lastSample = now;
    if (!playing ||
        completed ||
        !_wasPlaying ||
        position != _lastPosition ||
        (gap != null && (gap.isNegative || gap > timeout))) {
      _lastProgressAt = now;
    }
    _lastPosition = position;
    _wasPlaying = playing && !completed;
    return _wasPlaying &&
        _lastProgressAt != null &&
        now.difference(_lastProgressAt!) >= timeout;
  }
}

/// A separate player identity and history namespace from upstream Bangumi.
enum CinemaPlaybackQuality { fullHD, ultraHD }

typedef _MiniSeekBackup = ({
  OriginalSelection selection, OriginalStream stream, int position,
});

class CinemaPlayerPage extends StatefulWidget {
  const CinemaPlayerPage({
    super.key,
    required this.title,
    required this.source,
    required this.store,
    this.routeIndex = 0,
    this.episodeIndex = 0,
    this.variants = const [],
    this.repository,
    this.watchTogether,
    this.ratingsRepository,
    this.reviewsRepository,
    this.onRecommendationSelected,
    this.preferences,
    this.windowControls,
    this.createPlayer,
    this.subtitleClientFactory,
    this.nasPlayback,
    this.resolveNASRatings,
    this.videoSurfaceBuilder,
    this.mobileControls,
    this.offlinePaths,
    this.initialPositionSeconds,
    this.resumeHistory,
    this.castHandoff = false,
    this.initialPlaybackPreferences,
    this.mediaProbe,
    this.mediaCache,
    this.autoSelectBestRoute,
    this.qualityMode,
    this.manualRouteSelection = false,
    this.initialOriginal,
    this.initialOriginalLookup,
    this.showPlaylist,
    this.miniClient,
    this.originalEngine,
    this.originalSearch,
    this.originalFrameSignal,
    this.measuredQuality,
    this.probeHandoff,
    this.tvStartup,
    this.tvHistoryDrive = false,
    this.posterImage,
    this.backgroundPlaybackClock,
  });

  @visibleForTesting
  final bool? mobileControls;
  final CinemaNASPlaybackClient? nasPlayback;
  @visibleForTesting
  final Future<CinemaTitle> Function(CinemaTitle)? resolveNASRatings;
  final CinemaTitle title;
  final CinemaSource source;

  /// Original episode URLs mapped to verified local files, for offline-only use.
  final Map<String, String>? offlinePaths;
  final CinemaStore store;
  final int routeIndex;
  final int episodeIndex;
  final int? initialPositionSeconds;
  final CinemaHistory? resumeHistory;
  final bool castHandoff;
  final CinemaPlaybackPreferences? initialPlaybackPreferences;
  @visibleForTesting
  final CinemaMediaProbe? mediaProbe;
  @visibleForTesting
  final CinemaMediaCache? mediaCache;
  @visibleForTesting
  final bool? autoSelectBestRoute;
  final CinemaPlaybackQuality? qualityMode;

  /// An explicit source/route choice takes precedence over automatic startup.
  final bool manualRouteSelection;
  final OriginalSelection? initialOriginal;
  final OriginalLookup? initialOriginalLookup;
  final CinemaShowPlaylist? showPlaylist;
  @visibleForTesting
  final CinemaMiniClient? miniClient;
  @visibleForTesting
  final CinemaOriginalEngine? originalEngine;
  @visibleForTesting
  final CinemaOriginalSearch? originalSearch;
  @visibleForTesting
  final Future<void> Function(Player)? originalFrameSignal;
  final CinemaMediaProbeResult? measuredQuality;
  final CinemaProbeHandoff? probeHandoff;
  final CinemaTVStartup? tvStartup;
  final bool tvHistoryDrive;
  @visibleForTesting
  final ImageProvider? posterImage;
  @visibleForTesting
  final Duration Function()? backgroundPlaybackClock;
  final List<CinemaTitle> variants;
  final CinemaRepository? repository;
  final CinemaWatchTogether? watchTogether;
  final CinemaRatingsRepository? ratingsRepository;
  final CinemaDoubanReviewsRepository? reviewsRepository;
  final ValueChanged<DoubanRecommendation>? onRecommendationSelected;
  @visibleForTesting
  final CinemaPlayerPreferences? preferences;
  final DesktopWindowControls? windowControls;
  @visibleForTesting
  final Player Function(PlayerConfiguration configuration)? createPlayer;
  @visibleForTesting
  final CinemaOnlineSubtitles Function()? subtitleClientFactory;
  @visibleForTesting
  final Widget Function(BuildContext context, Player player)?
  videoSurfaceBuilder;

  @override
  State<CinemaPlayerPage> createState() => _CinemaPlayerPageState();
}

class _CinemaPlayerPageState extends State<CinemaPlayerPage>
    with WidgetsBindingObserver, WindowListener {
  static Color get _background => CinemaTheme.background;
  static Color get _surface => CinemaTheme.surface;
  static const _line = CinemaTheme.border;
  static const _text = CinemaTheme.text;
  static const _muted = CinemaTheme.muted;
  bool get _usesMobileControls =>
      widget.mobileControls ??
      (!NakuDevice.isTV && (Platform.isAndroid || Platform.isIOS));
  bool get _refinedPalette =>
      CinemaTheme.usesRefinedControls(Theme.of(context).platform);
  Color get _copper => CinemaTheme.of(context).colorScheme.primary;

  final _mobileControlsToggle = ValueNotifier<int>(0);
  final _resolver = WebViewVideoSourceService();
  final _health = CinemaSourceHealth.instance;
  late final _cache = widget.mediaCache ?? CinemaMediaCache.instance;
  final Map<String, CinemaMediaProbeResult> _probeResults = {};
  final Map<String, Future<String>> _tvHlsPolicies = {};
  final _tvHlsRejected = <String>{}, _tvHlsCodecRejected = <String>{};
  String? _tvHlsSelectionKey, _tvHlsLastVariant, _tvHlsPreferred;
  int _tvHlsDowngrades = 0, _tvHlsUpgradeProbes = 0;
  bool _tvHlsUpgrading = false;
  late final _startupMediaBudget = _compareAndroidRoutes
      ? CinemaMediaReadBudget.androidStartup()
      : CinemaMediaReadBudget();
  CinemaMediaProbe _createMediaProbe(CinemaMediaRoutingPolicy policy) =>
      CinemaMediaProbe(
        routingPolicy: policy,
        cache: widget.source.kind == CinemaSourceKind.maccms
            ? CinemaMediaProbe.sharedResults
            : null,
        supportsVariant: NakuDevice.isTV ? CinemaTVMediaEnvironment.instance.supportsVariant : null,
        mediaReadBudget: _startupMediaBudget,
        preferFullHD:
            widget.qualityMode != null ||
            widget.source.kind == CinemaSourceKind.maccms,
        allowHlsVariantFallback:
            (Platform.isMacOS || Platform.isAndroid) &&
            !widget.manualRouteSelection &&
            widget.qualityMode != CinemaPlaybackQuality.ultraHD,
      );
  CinemaMediaProbe? _configuredProbe, _directProbe;
  CinemaMediaProbe get _mediaProbe =>
      widget.mediaProbe ??
      (_ordinaryDirect
          ? _directProbe ??= _createMediaProbe(
              CinemaMediaRoutingPolicy.directOnly,
            )
          : _configuredProbe ??= _createMediaProbe(
              CinemaMediaRoutingPolicy.configured,
            ));
  final _mediaNetwork = CinemaMediaNetwork.instance;
  int? _ordinaryNetworkRevision;
  int _discoveryRevision = 0;
  Timer? _ordinaryNetworkRetry;
  CancelToken? _routeProbeToken;
  CinemaPlaybackCandidate? _routeComparisonAnchor;
  int _probeCompleted = 0, _probeTotal = 0;
  bool _automaticProbePending = false, _autoBestRoute = true;
  bool _manualRouteSelection = false;
  late final _originalEngine =
      widget.originalEngine ?? CinemaOriginalEngine.instance;
  CinemaOriginalSearch get _originalSearch =>
      widget.originalSearch ?? CinemaOriginalSearch.instance;
  bool get _quarkPlaybackOnly => _originalSearch.quarkPlaybackOnly;
  bool get _canLookupOriginal => _quarkPlaybackOnly || _originalEngine.available ||
      (_miniEnabled && _miniClient.cloud(widget.store.extras['miniPlaybackMode']) != null);
  bool _tvAutoCloud = false;
  OriginalMatches? _tvOnlineBackup;
  bool _tvNeedsFreshTicket = false;
  bool _tvDriveReopened = false;
  String? _starvedMiniRelease;
  Completer<void>? _tvCloudSkip;
  bool get _tvWaitingForQuark => _tvCloudSkip != null && !_tvCloudSkip!.isCompleted;
  void _skipTVCloud() {
    if (_tvWaitingForQuark) _tvCloudSkip!.complete();
    _tvCloudSkip = null;
    _wakeRegularRace?.call();
  }
  OriginalSelection? _original;
  OriginalMatches? _selectionOriginals;
  CinemaPlaybackCandidate? _uhdAnchor;
  int _networkCheck = 0;
  String? _uhdNetwork;
  int? _uhdRevision;

  void _primeUhdHistory() {
    final ticket = ++_networkCheck;
    _uhdNetwork = null;
    if (!_mixedUhd || _preferences.privateMode) return;
    final epoch = _mediaNetwork.revision;
    unawaited(() async {
      final history = CinemaUhdHistory.instance;
      final loading = history.load();
      final network = await CinemaUhdHistory.network(
        mode: _miniEnabled
            ? 'tv:${widget.store.extras['miniPlaybackMode']}'
            : Platform.operatingSystem,
      );
      await loading;
      if (_closing ||
          !mounted ||
          ticket != _networkCheck ||
          _mediaNetwork.revision != epoch)
        return;
      _uhdNetwork = network;
      _uhdRevision = epoch;
    }());
  }

  String? get _currentUhdNetwork =>
      _preferences.privateMode || _uhdRevision != _mediaNetwork.revision
      ? null
      : _uhdNetwork;

  void _recordUhd(OriginalSelection selection, {required bool stable}) {
    final network = _currentUhdNetwork;
    if (network == null) return;
    unawaited(
      CinemaUhdHistory.instance.record(
        network,
        selection.edition,
        stable: stable,
      ),
    );
  }

  bool get _mixedUhd => Platform.isMacOS || NakuDevice.isTV;
  // The detail page may already have an exact-episode UHD playlist even
  // when the Mini has no readable file. Keep only those catalogue versions.
  // prepareCinemaUhdOnline still has to verify the real track before opening.
  OriginalSelection? _tvOnlineUhd(CinemaPlaybackCandidate anchor) {
    final lookup = _originalLookup;
    final scope = lookup?.work;
    if (!NakuDevice.isTV || scope == null || _quarkPlaybackOnly ||
        _manualRouteSelection || widget.castHandoff || _tvOnlineBackup != null) {
      return null;
    }
    final choices = cinemaUhdOnlineCandidates(
      [anchor, ..._catalogue.matching(anchor)],
      lookup!.uhdRoutes,
    );
    if (choices.isEmpty) return null;
    final matches = OriginalMatches(scope, choices);
    final next = _originalEngine.preferred(matches, excluding: _triedOriginals);
    if (next != null) {
      _tvOnlineBackup = matches;
      _tvAutoCloud = false;
      _selectionOriginals = matches;
      _logOriginal(0, 'fallback', 'target=online-uhd candidates=${choices.length}');
    }
    return next;
  }

  OriginalMatches? get _playableOriginals {
    final lookup = _originalLookup;
    final backup = _tvOnlineBackup;
    if (backup != null) {
      // A timed-out lookup can still finish while the web candidate is
      // being checked. Include those files until a player actually wins.
      final lateMini = _miniEnabled ? lookup?.tvCloudSelection : null;
      if (lateMini != null &&
          OriginalLookup.sameTVWork(backup.work, lateMini.matches.work)) {
        return OriginalMatches(backup.work, [
          ...lateMini.matches.editions,
          ...backup.editions,
        ]);
      }
      return backup;
    }
    final base = lookup?.playbackMatches ?? _selectionOriginals;
    if (_tvAutoCloud && base != null) {
      // Preserve the verified shortlist order from the detail page. Raw
      // playbackMatches is insertion-ordered, so a late, lighter edition
      // could lose an otherwise equal tie to a large unprepared one.
      final current = lookup?.tvCloudSelection;
      if (current != null) return current.matches;
      return OriginalMatches(base.work, [
        for (final e in base.editions)
          if (e.online?.miniTicket != null) e,
      ]);
    }
    // Never add catalogue UHD streams to the Mac's Quark-only race.
    if (_quarkPlaybackOnly) return base;
    final anchor = _uhdAnchor;
    if (anchor == null) return base;
    final hints = lookup?.uhdRoutes ?? const <String>{};
    final versions = cinemaUhdOnlineCandidates(
      [anchor, ..._catalogue.matching(anchor)],
      hints,
      explore: base != null || hints.isNotEmpty,
    );
    if (versions.isEmpty) return base;
    final coord = originalEpisode(
      cinemaEpisodeLookupLabel(anchor.episode, title: anchor.title),
    );
    final scope =
        base?.work ??
        lookup?.work ??
        OriginalWork(
          names: [anchor.title.title],
          years: {if (anchor.title.year.isNotEmpty) anchor.title.year},
          season: coord.episode == null ? null : coord.season ?? 1,
          episode: coord.episode,
        );
    return OriginalMatches(scope, [
      ...?base?.editions.where(
        (e) =>
            e.transport == OriginalTransport.cloud ||
            e.transport == OriginalTransport.archive ||
            e.transport == OriginalTransport.torrent,
      ),
      ...versions,
    ]);
  }

  String _resumeOriginalHash = '';
  bool _pinnedOriginalVersion = false;
  bool get _resumeQuark =>
      _quarkPlaybackOnly &&
      widget.offlinePaths == null &&
      (widget.source.kind == CinemaSourceKind.maccms ||
          widget.source.id == originalCatalogSource.id) &&
      !widget.manualRouteSelection &&
      cinemaResumesOriginal(
        widget.title,
        widget.resumeHistory,
        widget.routeIndex,
        widget.episodeIndex,
      );
  late CinemaPlaybackQuality? _qualityMode =
      widget.qualityMode ??
      (_resumeQuark
          ? CinemaPlaybackQuality.ultraHD
          : NakuDevice.isTV &&
              widget.initialOriginal == null &&
              !widget.manualRouteSelection &&
              widget.offlinePaths == null &&
              widget.source.id != cinemaNASSource.id
          ? CinemaPlaybackQuality.fullHD
          : null);
  OriginalLookup? _originalLookup;
  OriginalStream? _originalLease;
  _MiniSeekBackup? _miniSeekBackup;
  void _releaseMiniBackup() {
    final backup = _miniSeekBackup;
    _miniSeekBackup = null;
    if (backup != null) unawaited(backup.stream.close());
  }
  CancelToken? _miniRestart;
  CancelToken? _tvSourceWarmup;
  OriginalMatches? _tvSourceSnapshot;
  String? _tvSourceHash;
  String? _tvSourceStatus;
  void _cancelTVSourceWarmup() {
    _tvSourceWarmup?.cancel('已退出原画切换');
    _tvSourceWarmup = null;
    _tvSourceHash = null;
    _tvSourceSnapshot = null;
    _tvSourceStatus = null;
  }

  final _miniExperience = CinemaMiniExperience();
  // A single torrent may carry several seasons or multiple cuts of one show.
  String _miniHintKey(OriginalSelection selection) =>
      '${selection.edition.hash}:${selection.matches.work.key}';
  OriginalPlaybackRace? _originalRace;
  bool _requireMeasuredFullHD = false;
  String? _castOriginalFallbackKey;
  final _triedOriginals = <String>{};
  final _slowCloudMirrors = CloudPlaybackMirrors();
  bool _cloudSelection = false;

  bool _macCloud(OriginalEdition? edition) =>
      Platform.isMacOS && !NakuDevice.isTV &&
      edition?.transport == OriginalTransport.cloud;

  final _originalAttempts = <String, int>{};
  int _nextOriginalAttempt = 0;
  final _originalWarmPhases =
      <int, ({
        int attempt, OriginalStartupPhase phase, bool mini,
        OriginalTransport transport,
      })>{};

  final _refusedRoutes = <String>{};
  CancelToken? _recoveryProbe;

  void _originalChanged() {
    if (!mounted || _closing) return;
    _originalRace?.refreshCandidates();
    final matches = _originalLookup?.playbackMatches;
    setState(() {
      if (_title.sourceId == originalCatalogSource.id &&
          matches != null &&
          matches.work.episodeCount >
              (_title.routes.firstOrNull?.episodes.length ?? 0)) {
        _title = originalCatalogAnchor(_title, matches) ?? _title;
      }
    });
  }

  void _retryOriginalOnNetworkChange() {
    final current = _selection;
    if (mounted &&
        !_closing &&
        current != null &&
        _originalLookup != null &&
        _originalRace == null &&
        _originalLookup!.playbackMatches == null) {
      if (_quarkPlaybackOnly && _originalLookup!.publicSearchRequested) {
        // Keep the pending episode waiter attached to the same lookup.
        _originalLookup!.refreshCloud(explicit: true);
        return;
      }
      setState(() => _lookupOriginal(current));
    }
  }

  CinemaPlaybackCandidate? _tvDeferredOriginal;

  void _startDeferredTVLookup() {
    final pending = _tvDeferredOriginal;
    if (pending == null || !mounted || _closing) return;
    _tvDeferredOriginal = null;
    _lookupOriginal(pending);
  }

  void _lookupOriginal(
    CinemaPlaybackCandidate anchor, {
    OriginalLookup? existing,
    bool defer = false,
  }) {
    _tvDeferredOriginal = null;
    _skipTVCloud();
    _tvAutoCloud = false;
    _tvOnlineBackup = null;
    _originalLookup?.removeListener(_originalChanged);
    if (NakuDevice.isTV && !identical(existing, _originalLookup)) {
      _originalLookup?.stopUnusedCloudWork();
    }
    _originalLookup = null;
    _closeOriginalRace();
    _triedOriginals.clear();
    _tvNeedsFreshTicket = false;
    _tvDriveReopened = false;
    _starvedMiniRelease = null;
    _slowCloudMirrors.clear();
    _cloudSelection = false;
    _originalAttempts.clear();
    _miniExperience.beginEpisode();
    _miniUndo = null;
    if (widget.offlinePaths != null ||
        anchor.title.isDirectMedia ||
        anchor.source.id == cinemaNASSource.id ||
        !_canLookupOriginal) {
      return;
    }
    if (defer && existing == null) {
      _tvDeferredOriginal = anchor;
      return;
    }
    _primeUhdHistory();
    final base = originalLibraryTitle(anchor.title, null, identity: _title);
    final subject = NakuDevice.isTV && !_preferences.privateMode
        ? cinemaMiniMovieIdentity(base, widget.store.historyFor(base)?.title)
        : base;
    final label = cinemaEpisodeLookupLabel(anchor.episode, title: anchor.title);
    final drive = NakuDevice.isTV && !widget.castHandoff
        ? _miniClient.cloud(widget.store.extras['miniPlaybackMode'])
        : null;
    _originalLookup = existing ?? (drive != null
        ? _originalSearch.findForMini(subject, label, drive)
        : _originalSearch.findForPlayback(subject, label, includeArchive: _mixedUhd));
    if (NakuDevice.isTV) _originalLookup!.attachTVCloud(drive);
    _originalLookup!.addListener(_originalChanged);
  }

  CinemaMiniClient get _miniClient => widget.miniClient ?? CinemaMiniClient.instance;

  bool get _miniEnabled =>
      NakuDevice.isTV &&
      _miniClient.enabled(
        widget.store.extras['miniPlaybackMode'],
      );
  int _originalRank(OriginalEdition e) => _miniClient.rank(
    CinemaTVMediaEnvironment.instance.originalCompatibility(e),
    widget.store.extras['miniPlaybackMode'],
  );

  OriginalSelection? _chooseOriginal(
    OriginalMatches? matches, {
    Set<String> attempted = const {},
  }) => _originalEngine.preferred(
    matches,
    excluding: {
      ..._triedOriginals,
      ...attempted,
      ..._slowCloudMirrors.skipped(matches),
      if (NakuDevice.isTV && matches != null)
        for (final e in matches.editions)
          if ((_tvAutoCloud && e.online?.miniTicket == null) ||
              (e.online?.miniTicket != null && !_miniEnabled)) e.hash,
      if (_quarkPlaybackOnly && matches != null)
        for (final e in matches.editions)
          if (e.transport != OriginalTransport.cloud ||
              e.online?.cloud?.manualOnly == true)
            e.hash,
    },
    historyRank: _mixedUhd
        ? (e) {
            if (_tvAutoCloud && e.online?.miniTicket != null) return e.online!.miniPlaybackOrder;
            final rank = CinemaUhdHistory.instance.rank(_currentUhdNetwork, e);
            if (rank > 0 || _resumeOriginalHash.isEmpty) return rank;
            return e.hash == _resumeOriginalHash ? -2 : rank;
          }
        : null,
    acceptsMeasured: NakuDevice.isTV && !_miniEnabled
        ? CinemaTVMediaEnvironment.instance.supportsOriginalVideo
        : null,
    compatibility: NakuDevice.isTV ? _originalRank : null,
  );

  OriginalSelection? _nextOriginal() => _chooseOriginal(_playableOriginals);

  int _castRequest = 0;
  bool _phoneBound = false;
  void _bindPhone(_CinemaPlayback current) {
    if (!NakuDevice.isTV || !widget.castHandoff || !_comfort.phone) return;
    _phoneBound = true;
    CinemaLanCast.instance.bindPlayer(
      widget.title,
      current.generation,
      (action, arg) => _remoteControl(current, action, arg),
    );
  }

  Future<Map<String, dynamic>> _remoteControl(
    _CinemaPlayback current,
    String action,
    int? arg,
  ) async {
    bool active() =>
        _isCurrent(current.generation) &&
        identical(current, _playback) &&
        _comfort.phone &&
        _tvPlaybackReady &&
        !_tvSheetOpen &&
        !_backgroundPaused &&
        !_together.following &&
        !_tvTimeline.active &&
        _tvQuickSeek.value == null &&
        ModalRoute.of(context)?.isCurrent == true;
    if (!active()) return {'ready': false};
    final player = current.player;
    final tv = player is CinemaTVNativePlayer ? player : null;
    final tracks = player.state.tracks;
    final audio = tracks.audio
        .where(
          (t) =>
              t.id != 'no' &&
              t.id != 'auto' &&
              (tv?.supportsAudioTrack(t) ?? true),
        )
        .toList();
    final subs = [
      SubtitleTrack.no(),
      SubtitleTrack.auto(),
      ...tracks.subtitle.where(
        (t) =>
            !t.uri &&
            !t.data &&
            t.id != 'no' &&
            t.id != 'auto' &&
            (tv?.supportsSubtitleTrack(t) ?? true),
      ),
    ];
    final playlist = _playOrder;
    final episodes = playlist == null
        ? [for (final e in _route!.episodes) e.name]
        : [
            for (final row in playlist.rows)
              row.label.isEmpty ? row.candidate.episode.name : row.label,
          ];
    final selected = playlist?.selectedIndex ?? _episodeIndex;
    // Guard against track list reordering even if the decoder did not reopen.
    final tracksKey = Object.hashAll([
      for (final a in audio) Object.hash(a.id, a.language, a.title),
      for (final s in subs) Object.hash(s.id, s.language, s.title),
      ...episodes,
    ]);
    if (action == 'status') {
      current.remoteTrackKey = tracksKey;
    } else if (current.remoteTrackKey != tracksKey) {
      return {'stale': true};
    }
    switch (action) {
      case 'play':
      case 'pause':
        if (player.state.playing != (action == 'play')) await _togglePlayback();
      case 'seek':
        if (arg == null || arg > current.tvSeekEnd.inMilliseconds) {
          return {'stale': true};
        }
        _seekTo(Duration(milliseconds: arg));
      case 'next':
      case 'prev':
        _changeEpisode(action == 'next' ? 1 : -1);
        return {'ready': false};
      case 'episode':
        if (arg == null || arg >= episodes.length || arg == selected) break;
        if (playlist != null) {
          final pick = CinemaShowPlaylist.select(
            playlist.rows,
            playlist.rows[arg],
          );
          unawaited(
            _startPlayback(
              anchor: pick.current,
              playWhenReady: true,
              showPlaylist: pick,
            ),
          );
        } else {
          unawaited(_selectEpisode(_routeIndex, arg, playWhenReady: true));
        }
        return {'ready': false};
      case 'audio':
        if (arg == null || arg >= audio.length) return {'stale': true};
        final chosen = audio[arg];
        await _beforeTrackSelection(current, false);
        if (!active() || !identical(tracks, player.state.tracks)) {
          return {'stale': true};
        }
        await player.setAudioTrack(chosen);
        _rememberPlaybackPreferences(
          current,
          CinemaPlaybackPreferences(
            audio: CinemaTrackPreference.describe(
              language: chosen.language,
              label: chosen.title,
            ),
          ),
        );
      case 'subtitle':
        if (arg == null || arg >= subs.length) return {'stale': true};
        final chosen = subs[arg];
        await _beforeTrackSelection(current, true);
        if (!active() || !identical(tracks, player.state.tracks)) {
          return {'stale': true};
        }
        current.subtitles?.beginManualSelection();
        await player.setSubtitleTrack(chosen);
        if (!active()) return {'stale': true};
        if (arg == 1) {
          final auto = current.subtitles;
          if (auto != null) {
            unawaited(auto.setAutomaticEnabled(true).catchError((Object _) {}));
          }
        } else {
          await current.subtitles?.rememberNativeSelection(chosen);
        }
        _rememberPlaybackPreferences(
          current,
          CinemaPlaybackPreferences(
            subtitle: arg == 0
                ? const CinemaTrackPreference(mode: 'off')
                : arg == 1
                ? const CinemaTrackPreference(mode: 'auto')
                : CinemaTrackPreference.describe(
                    language: chosen.language,
                    label: chosen.title,
                  ),
          ),
        );
    }
    if (!active()) return {'ready': false};
    String short(String value) =>
        value.length > 90 ? String.fromCharCodes(value.runes.take(90)) : value;
    String trackName(String? language, String? label, int index) {
      final name = [language, label]
          .whereType<String>()
          .where(
            (s) => s.isNotEmpty && !s.contains('://') && !s.startsWith('/'),
          )
          .join(' · ');
      return name.isEmpty ? '轨道 ${index + 1}' : short(name);
    }

    return {
      'title': short(_nowPlayingTitle),
      'ready': true,
      'playing': player.state.playing,
      'position': current.position.inMilliseconds,
      'duration': current.duration.inMilliseconds.clamp(0, 604800000),
      'seekEnd': current.tvSeekEnd.inMilliseconds.clamp(0, 604800000),
      'audio': [
        for (final (i, t) in audio.indexed) trackName(t.language, t.title, i),
      ],
      'audioIndex': audio.indexWhere(
        (t) => t.id == player.state.track.audio.id,
      ),
      'subtitle': [
        '关闭字幕',
        '自动匹配',
        for (final (i, t) in subs.skip(2).indexed)
          trackName(t.language, t.title, i),
      ],
      'subtitleIndex': subs.indexWhere(
        (t) => t.id == player.state.track.subtitle.id,
      ),
      if (episodes.length > 1 && episodes.length <= 500)
        'episode': episodes.map(short).toList(),
      'episodeIndex': selected,
      'next': _hasNext,
      'prev': _adjacentEpisode(-1) != null,
    };
  }
  Future<void> _castCurrent() {
    final current = _playback;
    final revision = current?.manualPlaybackRevision;
    final request = ++_castRequest;
    final generation = _generation;
    final selection = originalCastTarget(
      _title,
      _source,
      _routeIndex,
      _episodeIndex,
      _original,
    );
    return showCinemaCast(
      context,
      title: selection.title,
      source: selection.source,
      road: selection.road,
      episode: selection.episode,
      position: _playback?.position.inSeconds ?? 0,
      preferences: _playback?.playbackPreferences,
      currentPosition: () {
        if (!_isCurrent(generation) || !identical(current, _playback)) {
          throw const FormatException('播放内容已变更，请重新选择电视');
        }
        return current?.position.inSeconds ?? 0;
      },
      onPlaying: () {
        if (!_isCurrent(generation) || current == null ||
            request != _castRequest || !identical(current, _playback) ||
            current.manualPlaybackRevision != revision ||
            !current.player.state.playing) {
          return;
        }
        current.transferred = true;
        _pendingPlayIntent = false;
        unawaited(current.player.pause().catchError((Object _) {
          current.transferred = false;
          if (identical(current, _playback)) _pendingPlayIntent = true;
        }));
      },
    );
  }

  void _closeOriginalRace() {
    _originalRace?.close();
    _originalRace = null;
    _originalWarmPhases.clear();
  }

  void _closeOriginal({bool keepRace = false}) {
    _releaseMiniBackup();
    _cancelTVSourceWarmup();
    _playback?.miniCompanion?.cancel();
    _miniRestart?.cancel();
    _miniRestart = null;
    if (!keepRace) _closeOriginalRace();
    final stream = _originalLease;
    _originalLease = null;
    if (stream != null) unawaited(stream.close());
  }

  String _miniInitialMode(OriginalSelection selection, Duration start) {
    final preference = widget.store.extras['miniPlaybackMode'];
    final mode = _miniExperience.choose(
      _miniHintKey(selection),
      _miniClient.outputMode(
        CinemaTVMediaEnvironment.instance.originalCompatibility(selection.edition),
        preference,
      ),
      preference,
      DateTime.now(),
    );
    return miniInitialOutput(
      retryStarvedFile: _tvDriveReopened && !_pinnedOriginalVersion &&
          (preference == null || preference == 'auto') &&
          _starvedMiniRelease == _miniHintKey(selection),
      mode: mode,
      legacy: CinemaTVMediaEnvironment.instance.preferServerDemux,
      serverVersion: _miniClient.serverVersion,
      start: start,
      online: selection.edition.online,
    );
  }

  // A confirmed output failure can be retried with a different encoder.
  // Do not replay an ambiguous /open or retry a denied or non-UHD source.
  Future<OriginalStream?> _openMiniOriginal(
    OriginalSelection selection,
    CancelToken cancel,
    ValueChanged<OriginalStartupPhase> stage, {
    required String mode,
    required Duration position,
    required bool pinned,
    bool keepUhd = false,
  }) async {
    final tried = <String>{};
    final client = _miniClient;
    final file = selection.edition;
    final online = file.online;
    final drive = client.cloud(widget.store.extras['miniPlaybackMode']);
    while (!cancel.isCancelled && _miniEnabled && tried.add(mode)) {
      try {
        // Only an anonymous content identifier, never a ticket or share URL.
        if (online?.miniTicket != null && file.hash.startsWith('web-')) {
          final ident = RegExp(r'^web-([a-f0-9]{12})').firstMatch(file.hash)?.group(1);
          debugPrint('NAKU-TV Mini open file=$ident size=${file.size} '
              'probed=${online?.miniVerified} rank=${online?.miniRank} '
              'mode=$mode pinned=$pinned targetMs=${position.inMilliseconds}');
        }
        return await client.open(
          selection, cancel, stage,
          mode: mode, position: position, pinned: pinned,
        );
      } on MiniOutputFailed catch (error) {
        if (cancel.isCancelled || !mounted || !_miniEnabled ||
            selection.edition.online?.miniTicket == null || drive == null ||
            !identical(client.cloud(widget.store.extras['miniPlaybackMode']), drive)) {
          rethrow;
        }
        // Older Mini builds report only 'output'. The server can also have
        // promoted direct to remux or to HEVC after inspecting the real track.
        final actual = error.mode ?? mode;
        tried.add(actual);
        final next = miniRetryMode(actual, decoder: true);
        // Full HD is a compatibility transcode, not a downgrade for a Blu-ray.
        if (next == null || tried.contains(next) ||
            (keepUhd && next == 'hd' && !file.bluRay1080)) rethrow;
        _logOriginal(_originalAttempts[selection.edition.hash] ?? 0,
            'output', 'failed=$actual retry=$next');
        mode = next;
      }
    }
    return null;
  }

  bool _renewableMiniFailure(Object error) =>
      error is MiniTicketExpired || error is SocketException ||
      error is HttpException || error is TimeoutException;

  void _logOriginal(int attempt, String stage, String details) {
    KazumiLogger().i(
      'Cinema original attempt=$attempt stage=$stage $details',
      forceLog: true,
    );
  }

  void _publishOriginalWarmPhase() {
    if (!mounted ||
        _closing ||
        !_loading ||
        _originalLease != null ||
        _originalWarmPhases.isEmpty) {
      return;
    }
    // Keep the source paired with the visible attempt. An alternate can
    // already be reading locally while the first is waiting on the Mini.
    final warm = _originalWarmPhases.values.reduce(
      (a, b) => a.phase.index >= b.phase.index ? a : b,
    );
    final stage = (
      generation: _generation,
      attempt: warm.attempt,
      phase: warm.phase,
      mini: warm.mini,
      transport: warm.transport,
    );
    if (_originalStartup == stage) return;
    if (NakuDevice.isTV) {
      // Parallel preparations can emit many milestones. Leave the player
      // surface, subscriptions and controls out of these layout passes.
      _originalStartup = stage;
      _tvLoadRevision.value++;
    } else {
      setState(() => _originalStartup = stage);
    }
  }

  OriginalPlaybackRace _startOriginalRace(OriginalSelection first, Duration start) {
    final pinned = _pinnedOriginalVersion;
    final television = NakuDevice.isTV
        ? CinemaTVMediaEnvironment.instance
        : null;
    late final OriginalPlaybackRace race;
    race = OriginalPlaybackRace(
      first: first,
      alternate: pinned
          ? null
          : _originalEngine.alternate(
              first,
              excluding: {
                ..._triedOriginals,
                ..._slowCloudMirrors.skipped(first.matches),
              },
              compatibility: television == null ? null : _originalRank,
              acceptsMeasured: _miniEnabled
                  ? null
                  : television?.supportsOriginalVideo,
            ),
      firstExclusive: pinned,
      deferStandby: _tvAutoCloud || _quarkPlaybackOnly && _macCloud(first.edition),
      // Give the explicit file its own full startup opportunity. Once it
      // fails, an unresponsive chain of mirrors must not hide a regular route.
      fallbackWindow: _cloudSelection &&
              _failoverAnchor?.source.id != originalCatalogSource.id
          ? const Duration(seconds: 10)
          : null,
      miniWaiting: !_miniEnabled || pinned ? null : (hash) {
        final phase = _originalWarmPhases[_originalAttempts[hash]];
        return phase != null && phase.mini &&
            (phase.phase == OriginalStartupPhase.findingNodes ||
             phase.phase == OriginalStartupPhase.requestingVideo);
      },
      hedgeDelay: Duration.zero,
      comparisonWindow: const Duration(milliseconds: 550),
      independentCandidate: !_mixedUhd || pinned
          ? null
          : (attempted, busy) {
              final all = _playableOriginals ?? first.matches;
              return _chooseOriginal(
                all,
                attempted: {
                  ...attempted,
                  for (final e in all.editions)
                    if (busy.contains(e.transport)) e.hash,
                },
              );
            },
      nextCandidate: (attempted) => _chooseOriginal(
        _playableOriginals ?? first.matches,
        attempted: attempted,
      ),
      prepare: (selection, cancel) async {
        // A stale selection from an older details page must never launch
        // a torrent helper, even when carried as a pinned or backup version.
        if (_quarkPlaybackOnly &&
            (selection.edition.transport != OriginalTransport.cloud ||
                selection.edition.online?.cloud?.manualOnly == true &&
                    !(pinned && first.edition.hash == selection.edition.hash))) {
          throw const FormatException('请重新选择夸克原画');
        }
        final attempt = ++_nextOriginalAttempt;
        final hash = selection.edition.hash;
        _originalAttempts[hash] = attempt;
        final clock = Stopwatch()..start();
        var phase = OriginalStartupPhase.startingEngine;
        var phaseStarted = Duration.zero;
        String stageName(OriginalStartupPhase value) => switch (value) {
          OriginalStartupPhase.startingEngine => 'engine',
          OriginalStartupPhase.findingNodes => 'nodes',
          OriginalStartupPhase.requestingVideo => 'video-read',
          OriginalStartupPhase.readingVideo => 'video-read',
          OriginalStartupPhase.openingVideo => 'video-read',
        };
        final kind=selection.edition.transport;
        final catalogue=kind==OriginalTransport.hls || kind==OriginalTransport.file;
        final remoteFile = selection.edition.online?.miniTicket != null;
        var usingMini = !catalogue && (kind != OriginalTransport.cloud || remoteFile) &&
            television != null && _miniEnabled;
        void logStep(String stage, String details) => _logOriginal(
          attempt, stage, '$details server=${usingMini ? 'mini' : 'local'}',
        );
        try {
          void reportStage(OriginalStartupPhase next) {
              if (!identical(_originalRace, race) || cancel.isCancelled) return;
              if (usingMini && remoteFile) race.miniProgress(hash, next);
              final now = clock.elapsed;
              final ms = (now - phaseStarted).inMilliseconds;
              if (next == OriginalStartupPhase.findingNodes) {
                logStep('engine', 'status=ready ms=$ms');
                phaseStarted = now;
                logStep('nodes', 'status=waiting');
              } else if (next == OriginalStartupPhase.requestingVideo) {
                logStep('nodes', 'status=file-list ms=$ms');
                phaseStarted = now;
                logStep('video-read', 'status=waiting');
              } else if (next == OriginalStartupPhase.readingVideo) {
                logStep('video-read', 'status=first-byte ms=$ms');
                if (!usingMini && kind==OriginalTransport.torrent) {
                  unawaited(_originalEngine.peerSnapshot(selection.edition).then((peers) {
                    if (peers == null || cancel.isCancelled ||
                        !identical(_originalRace, race)) {
                      return;
                    }
                    logStep(
                      'nodes',
                      'status=connected peers=${peers.active} '
                          'seeders=${peers.seeders} known=${peers.available} '
                          'totalMbps=${peers.mbps.toStringAsFixed(2)}',
                    );
                  }),
                );
              }
            } else if (next == OriginalStartupPhase.openingVideo) {
              logStep('video-read', 'status=head-ready ms=$ms');
            }
            phase = next;
            _originalWarmPhases[attempt] = (
              attempt: attempt,
              phase: next,
              mini: usingMini,
              transport: kind,
            );
            _publishOriginalWarmPhase();
          }

          logStep('engine', 'status=starting transport=${kind.name}');
          if (catalogue) {
            final source = _mediaProbe;
            final stream = await prepareCinemaUhdOnline(
              selection,
              cancel,
              start,
              probe: CinemaMediaProbe(
                transport: source.transport,
                routingPolicy: source.routingPolicy,
                supportsVariant: NakuDevice.isTV ? CinemaTVMediaEnvironment.instance.supportsVariant : null,
                mediaReadBudget: _startupMediaBudget,
              ),
              cache: _cache,
              allowSlow: pinned && first.edition.hash == hash,
              compatible: television?.supportsOriginalVideo,
              stage: reportStage,
            );
            logStep(
              'video-read',
              'status=measured transport=${kind.name} bytes=${stream.startup?.mediaBytes}',
            );
            return stream;
          }
          if (television != null && usingMini) {
            reportStage(OriginalStartupPhase.startingEngine);
            final remote = await _openMiniOriginal(
              selection,
              cancel,
              reportStage,
              position: start,
              // Mini 1.1.0 uses this flag solely for its initial supply gate.
              // It still parses the real video track and reads media. Do not
              // pin the player's choice or disable later starvation recovery.
              pinned: pinned && first.edition.hash == hash ||
                  remoteFile && _tvAutoCloud &&
                      selection.edition.online!.miniRank.isEven &&
                      selection.edition.size > 0 && selection.edition.size <= 32000000000,
              mode: _miniInitialMode(selection, start),
            );
            if (remote != null) {
              final sample = remote.startup;
              logStep(
                'video-read',
                'server=mini mode=${remote.miniMode} '
                    'readyMs=${sample?.readyTime.inMilliseconds} '
                    'bytes=${sample?.mediaBytes} '
                    'readMs=${sample?.readTime.inMilliseconds} '
                    'throughputMbps=${sample == null ? null : originalStartupMbps(sample)?.toStringAsFixed(1)} '
                    'headroom=${sample == null ? null : originalStartupHeadroom(sample)?.toStringAsFixed(2)}',
              );
              return remote;
            }
            if (cancel.isCancelled || !identical(_originalRace, race)) {
              throw const FormatException('播放已取消');
            }
            if (remoteFile) throw const FormatException('网盘原画暂时不可读');
            logStep(stageName(phase), 'status=fallback target=local');
            usingMini = false;
            phaseStarted = clock.elapsed;
            logStep('engine', 'status=starting');
            reportStage(OriginalStartupPhase.startingEngine);
          }
          if (remoteFile) throw const FormatException('请重新连接 Mac mini');
          final ready = await _originalEngine.openPlayable(
            selection,
            resumeAt: Platform.isMacOS || NakuDevice.isTV ? start : Duration.zero,
            budget: const Duration(seconds: 25),
            minimumReadBudget: const Duration(seconds: 14),
            progressGrace: const Duration(seconds: 8),
            measurePayload: true,
            // Quark already inspected the file. Let the segmented reader
            // build a reserve on a slow start, without pinning auto choices.
            allowSlow: pinned && first.edition.hash == hash ||
                _quarkPlaybackOnly && _macCloud(selection.edition) &&
                    originalQuarkQuickStart(selection.edition),
            cancel: cancel,
            acceptsVideo: pinned && first.edition.hash == hash
                ? (v) => !Platform.isAndroid || v.dvProfile != 5 ||
                    CinemaTVMediaEnvironment.instance.supportsDolbyVision
                : (v) => (v.dvProfile != 5 || !Platform.isAndroid ||
                          CinemaTVMediaEnvironment.instance.supportsDolbyVision) &&
                      (selection.edition.acceptsOriginalFrame(v.width, v.height) ||
                          cinemaVerifiedQuarkSupplement(
                            selection.edition.online?.cloud, v.width, v.height,
                          )) &&
                      (television?.supportsOriginalVideo(v) ?? true),
            onStage: reportStage,
          );
          final sample = ready.stream.startup;
          if (sample != null) {
            if (_macCloud(selection.edition) && !cancel.isCancelled &&
                identical(_originalRace, race) &&
                originalMeasuredStarvation(sample)) {
              // Hand the requested lease to its decoder. Avoid racing another
              // copy of this same slow file against it while it fills.
              _slowCloudMirrors.remember(selection.edition);
            }
            final throughput = originalStartupMbps(sample)?.toStringAsFixed(1);
            final headroom = originalStartupHeadroom(
              sample,
            )?.toStringAsFixed(2);
            logStep(
              'video-read',
              'status=sample bytes=${sample.mediaBytes} '
                  'readMs=${sample.readTime.inMilliseconds} '
                  'readyMs=${sample.readyTime.inMilliseconds} '
                  'throughputMbps=${throughput ?? '-'} headroom=${headroom ?? '-'}',
            );
          }
          return ready.stream;
        } catch (error) {
          if (!cancel.isCancelled && identical(_originalRace, race)) {
            if(error is OriginalSupplyTooSlow || error is TimeoutException || error is SocketException){
              _recordUhd(selection,stable:false);
            }
            if (error is OriginalSupplyTooSlow && (usingMini || catalogue)) {
              _originalEngine.noteStarvation(selection);
            }
            final reason = switch (error) {
              OriginalVideoRejected() => error.diagnostic,
              OriginalSupplyTooSlow() =>
                'reason=supply bytes=${error.bytes} readMs=${error.elapsed.inMilliseconds} '
                'neededMbps=${error.requiredMbps.toStringAsFixed(1)}',
              SocketException() => 'reason=socket',
              TimeoutException() => 'reason=timeout',
              HttpException() => 'reason=stream-response',
              MiniTicketExpired() => 'reason=expired',
              MiniOutputFailed() => 'reason=output',
              CinemaUhdProbeFailure() => error.diagnostic,
              FormatException() => 'reason=payload',
              _ => 'reason=reader',
            };
            logStep(
              error is OriginalVideoRejected ? 'format' : stageName(phase),
              'status=failed ms=${(clock.elapsed - phaseStarted).inMilliseconds} $reason',
            );
          }
          rethrow;
        } finally {
          if (identical(_originalRace, race)) {
            _originalWarmPhases.remove(attempt);
            _publishOriginalWarmPhase();
          }
        }
      },
      onFailure: (selection, error) {
        if (_tvAutoCloud && selection.edition.online?.miniTicket != null &&
            _renewableMiniFailure(error)) {
          _tvNeedsFreshTicket = true;
        }
        _triedOriginals.add(selection.edition.hash);
        if (error is OriginalSupplyTooSlow && _macCloud(selection.edition)) {
          _slowCloudMirrors.remember(selection.edition);
        }
      },
    );
    return _originalRace = race;
  }

  Future<PreparedOriginal?> _takePreparedOriginal(
    OriginalPlaybackRace race,
    int generation,
  ) async {
    // The Mini can publish a second verified file several seconds after
    // the first. Limit the aggregate wait for late results across all files.
    final lateWait = monotonic.clock.stopwatch();
    while (_isCurrent(generation) && identical(_originalRace, race)) {
      final ready = await race.take();
      if (ready != null) return ready;
      final lookup = _originalLookup;
      if (!_isCurrent(generation) ||
          !identical(_originalRace, race) ||
          race.closed ||
          lookup == null ||
          lookup.playbackDone) {
        return null;
      }
      final waitingOnMini = lookup.cloudBusy &&
          (_tvAutoCloud || (_tvOnlineBackup != null && _miniEnabled));
      if (_tvOnlineBackup != null && !waitingOnMini) return null;
      // The first member can fail before the Mini has finished inspecting
      // the directory. Only wait on that job, never unrelated indexes.
      if (_tvAutoCloud && !waitingOnMini) return null;
      lateWait.start();
      final next = await lookup.nextAvailable(
        (_) => _chooseOriginal(_playableOriginals, attempted: race.attempted),
        playback: true,
        whileCloudBusy: waitingOnMini,
        budget: waitingOnMini ? MiniCloudClient.searchBudget - lateWait.elapsed
            : race.fallbackWindow == null ? null : const Duration(seconds: 2),
      );
      lateWait.stop();
      if (next == null) {
        // _advanceAfterFailure also asks this race for a backup. Do not
        // spend the late-result wait twice after a failed initial open.
        if (waitingOnMini && identical(_originalRace, race)) race.close();
        return null;
      }
    }
    return null;
  }

  bool _probingAutomatic = false;
  String? _probeStatus;
  final Set<String> _cacheBypass = {};
  final List<CancelToken> _probeTokens = [];
  bool _probingRoutes = false, _reverseEpisodes = false;
  Timer? _warmTimer;
  final _tvBackgroundPolicy = CinemaTVBackgroundPolicy();
  final _tvBackgroundWatch = Stopwatch()..start();
  final _tvBackgroundTokens = <CancelToken>{};
  bool _tvCurrentProbePending = false;
  bool _regularHDPromoted = false;
  Duration get _tvBackgroundNow =>
      widget.backgroundPlaybackClock?.call() ?? _tvBackgroundWatch.elapsed;

  final _tvMetadataPolicy = CinemaTVBackgroundPolicy.lightweight();
  bool _tvMetadataAllowed(_CinemaPlayback playback) =>
      identical(_playback, playback) && _tvMetadataPolicy.allowed &&
      !playback.player.state.buffering && playback.player.state.playing &&
      !_closing && !_loading && !_backgroundPaused && !_tvTimeline.active &&
      _tvQuickSeek.value == null && !_tvSheetOpen;

  bool _tvBackgroundAllowed(_CinemaPlayback playback) =>
      _tvUpdateBudget(playback, _tvBackgroundPolicy);

  bool _tvUpdateBudget(_CinemaPlayback playback, CinemaTVBackgroundPolicy policy) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return policy.update(
      now: _tvBackgroundNow,
      position: playback.position,
      bufferedUntil: playback.player.state.buffer,
      ready: playback.ready && !_loading && !_closing,
      playing: playback.player.state.playing,
      buffering: playback.player.state.buffering,
      foreground:
          !_backgroundPaused &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed),
      interacting: _tvSheetOpen || _tvTimeline.active || _tvQuickSeek.value != null,
      completed: playback.completed,
      rate: _rate,
    );
  }

  void _cancelTVBackground(String reason, {bool reset = false}) {
    if (!NakuDevice.isTV) return;
    if (reset) {
      _tvBackgroundPolicy.reset();
      _tvMetadataPolicy.reset();
    }
    if (_probingRoutes &&
        _probingAutomatic &&
        _tvBackgroundTokens.contains(_routeProbeToken)) {
      // An interrupted optional comparison can retry after playback recovers.
      _automaticProbePending = _autoBestRoute;
    }
    for (final token in _tvBackgroundTokens.toList()) {
      token.cancel(reason);
    }
    _tvBackgroundTokens.clear();
    _playback?.cancelNextWarmup(reason);
    _playback?.cacheSession?.backgroundPrefetchAllowed = false;
  }

  static CinemaTVResumeWindow? _tvRecentHD;
  static Timer? _tvRecentExpiry;

  static void _forgetTVResume() {
    _tvRecentHD = null;
    _tvRecentExpiry?.cancel();
    _tvRecentExpiry = null;
  }

  void _trackTVRoute(CinemaTVNativePlayer player, _CinemaPlayback playback,
      CinemaPlaybackCandidate route, CinemaMediaProbeResult sample, int generation) {
    var prior = const CinemaTVRouteMetrics();
    var reported = false;
    player.onRouteMetrics = (metrics) {
      if (!_isCurrent(generation) || !identical(_playback, playback) ||
          !_pendingPlayIntent || _backgroundPaused || _preferences.privateMode ||
          !playback.firstFrameRendered || playback.playedOriginal ||
          !cinemaIsFullHDRaster(playback.width, playback.height) ||
          sample.networkRevision != _mediaNetwork.revision || _selection?.key != route.key) {
        return;
      }
      final played = metrics.playedMs - prior.playedMs;
      final blocked = metrics.rebufferMs - prior.rebufferMs;
      if (played < (reported ? 20000 : 8000) && blocked < 500) return;
      final rate = metrics.networkBytes >= 512 * 1024 ? metrics.networkMbps : 0.0;
      final stalls = metrics.rebufferCount - prior.rebufferCount;
      CinemaTVRouteHistory.shared.observe(route, sample,
          playedMs: played, stalledMs: blocked, stalls: stalls,
          mediaBps: metrics.mediaBitrateBps, networkMbps: rate);
      if (!reported || blocked > 0 || prior.networkBytes < 512 * 1024 && rate > 0) {
        debugPrint('NAKU-TV route playedMs=${metrics.playedMs} '
            'mediaBps=${metrics.mediaBitrateBps} networkMbps=${rate.toStringAsFixed(2)} '
            'bytes=${metrics.networkBytes} stalls=${metrics.rebufferCount} '
            'stallMs=${metrics.rebufferMs}');
      }
      prior = metrics;
      reported = true;
    };
  }

  void _observeTVResume(_CinemaPlayback playback) {
    if (!_ordinaryNetworkScoped || _preferences.privateMode ||
        playback.playedOriginal || !playback.firstFrameRendered ||
        playback.cacheSession == null || _closing) {
      return;
    }
    final state = playback.player.state;
    final hd = cinemaIsFullHDRaster(playback.width, playback.height);
    final revision = _mediaNetwork.revision;
    final valid = hd && !playback.completed && _error == null &&
        !state.buffering && revision == _ordinaryNetworkRevision && revision > 0;
    final healthy = playback.resumeHealth.update(
      now: _tvBackgroundNow,
      position: playback.position,
      bufferedUntil: state.buffer,
      ready: valid && playback.ready && !_loading,
      playing: state.playing,
      buffering: state.buffering,
      foreground: !_backgroundPaused,
      interacting: _tvTimeline.active || _tvQuickSeek.value != null,
      rate: _rate,
    );
    final position = playback.position.inSeconds;
    final recent = _tvRecentHD;
    if (recent != null && (!valid || position < recent.position - 4 ||
        position >= recent.bufferedUntil - 2)) {
      _forgetTVResume();
    }
    if (!healthy || _tvRecentHD?.position == position) return;
    final c = _selection;
    if (c == null || c.source.kind != CinemaSourceKind.maccms ||
        c.title.key != playback.title.key || c.routeIndex != playback.routeIndex ||
        c.episodeIndex != playback.episodeIndex || !CinemaRouteProbeBatch.isHls(c)) {
      return;
    }
    if (_tvRecentHD == null) {
      debugPrint('NAKU-TV resume eligible ahead=${state.buffer.inSeconds - position}s');
    }
    final sample = _probeResults[c.key];
    _tvRecentHD = CinemaTVResumeWindow(
      candidate: c, revision: revision, at: DateTime.now(),
      position: position, bufferedUntil: state.buffer.inSeconds, rate: _rate,
      measured: _canReuseMeasurement(sample) && sample!.exactFullHD
          ? sample : null,
    );
    _tvRecentExpiry?.cancel();
    _tvRecentExpiry = Timer(CinemaTVResumeWindow.lifetime, _forgetTVResume);
  }

  void _syncTVBackground(_CinemaPlayback playback, int generation) {
    if (!NakuDevice.isTV ||
        !_isCurrent(generation) ||
        !identical(_playback, playback)) {
      return;
    }
    _observeTVResume(playback);
    _tvUpdateBudget(playback, _tvMetadataPolicy);
    if (!_tvBackgroundAllowed(playback)) {
      _cancelTVBackground('当前播放需要带宽，暂停后台优化');
      return;
    }
    _startDeferredTVLookup();
    if (_tvBackgroundTokens.isNotEmpty || _probingRoutes) {
      playback.cacheSession?.backgroundPrefetchAllowed = false;
      return;
    }
    if (_automaticProbePending &&
        !_usesNASPlayback &&
        widget.offlinePaths == null) {
      _automaticProbePending = false;
      _tvCurrentProbePending = false; // The route batch includes this stream.
      unawaited(_probeRoutes(automatic: true));
      return;
    }
    if (_tvCurrentProbePending) {
      _tvCurrentProbePending = false;
      unawaited(_probeCurrent(playback, generation));
      return;
    }
    if (_usesNASPlayback) {
      unawaited(_considerTVNASUpgrade(playback, generation));
    } else {
      unawaited(_considerTVHlsUpgrade(playback, generation));
      if (_tvBackgroundTokens.isEmpty) {
        unawaited(_considerBufferedFullHD(playback, generation));
      }
      if (_tvBackgroundTokens.isEmpty) unawaited(_warmStandby(playback));
    }
    if (_tvBackgroundTokens.isEmpty &&
        !playback.warmedNext &&
        playback.position.inSeconds > 15) {
      unawaited(_warmNext(playback, generation));
    }
    playback.cacheSession?.backgroundPrefetchAllowed =
        _tvBackgroundTokens.isEmpty && !playback.pressure.holdPrefetch;
  }

  /// A route that joined after the startup budget, or an expired master,
  /// must not strand the viewer at 720p. Recheck one exact episode at a time
  /// only after the playing decoder has a healthy reserve. Never run a second
  /// player or change an explicit selection. Limit promotion to once per play.
  Future<void> _considerBufferedFullHD(_CinemaPlayback playback, int generation) async {
    final android = _compareAndroidRoutes;
    bool eligible() =>
        _isCurrent(generation) &&
        identical(_playback, playback) &&
        !_regularHDPromoted &&
        !_manualRouteSelection &&
        _autoBestRoute &&
        (_qualityMode == CinemaPlaybackQuality.fullHD ||
            android && _qualityMode == null) &&
        _original == null &&
        widget.offlinePaths == null &&
        !_usesNASPlayback &&
        !_together.session.connected &&
        !_probingRoutes &&
        !_attempts.exhausted &&
        playback.firstFrameRendered &&
        cinemaTVMayUpgradeRaster(playback.width, playback.height) &&
        (playback.duration <= Duration.zero ||
            playback.duration - playback.position > const Duration(seconds: 30)) &&
        !widget.castHandoff && (NakuDevice.isTV || !_preferences.privateMode) &&
        (android && !NakuDevice.isTV
            ? _originalStartupVisible && !playback.completed && !_loading &&
                _pendingPlayIntent && playback.player.state.playing &&
                !playback.player.state.buffering &&
                playback.player.state.buffer - playback.position >=
                    const Duration(seconds: 12)
            : _tvBackgroundAllowed(playback));
    if (!eligible() ||
        _tvBackgroundNow < playback.hdCheckAfter) {
      return;
    }
    final current = _selection;
    if (current == null || current.source.kind != CinemaSourceKind.maccms) return;
    playback.hdCheckAfter = _tvBackgroundNow +
        (NakuDevice.isTV ? const Duration(seconds: 5) : const Duration(seconds: 2));
    // The decoder can disagree with the opening sample. Recover any
    // discovery stopped by the early win only once the buffer is healthy.
    _discovering ??= _discoverRoutes();
    final now = _tvBackgroundNow;
    bool mayRecheck(CinemaPlaybackCandidate c) {
      if (!android) return true;
      final retry = playback.hdRetryAfter[c.episode.url];
      if (retry != null) return now >= retry;
      final sample = _probeResults[c.key];
      // A low opening segment only identifies the rendition served then.
      // A later HLS read may expose a different variant at the current point.
      return sample == null || sample.exactFullHD ||
          sample.confirmedQualityTier == 0 ||
          sample.confirmedQualityTier < 2160 && CinemaRouteProbeBatch.isHls(c);
    }
    final alternatives = _catalogue.matching(current).where((c) =>
        c.source.kind == CinemaSourceKind.maccms &&
        c.source.id != originalCatalogSource.id &&
        c.episode.url != current.episode.url &&
        !playback.hdChecked.contains(c.episode.url) &&
        (!android || c.source.changeable || c.source.id == current.source.id) &&
        mayRecheck(c) &&
        !_attempts.contains(c) &&
        !_refusedRoutes.contains(_mediaRouteKey(c)) &&
        cinemaCandidateQuality(c) >= 0 &&
        (cinemaCandidateQuality(c) < 4 || CinemaRouteProbeBatch.isHls(c)));
    final ranked = CinemaRouteProbeBatch.independentFirst(
      alternatives, _probeResults, avoid: current,
    );
    bool deferred(CinemaPlaybackCandidate c) =>
        android && playback.hdRetryAfter.containsKey(c.episode.url);
    final firstPass = ranked.where((c) => !deferred(c));
    final remaining = firstPass.where((c) => _probeResults[c.key]?.exactFullHD != true);
    bool knownLower(CinemaPlaybackCandidate c) =>
        android && (_probeResults[c.key]?.confirmedQualityTier ?? 0) > 0;
    final target = CinemaRouteProbeBatch.plan([
      ...firstPass.where((c) => _probeResults[c.key]?.exactFullHD == true),
      ...remaining.where((c) => !knownLower(c)),
      if (android) ...remaining.where(knownLower),
      if (android) ...ranked.where(deferred),
    ], limit: 1).firstOrNull;
    if (target == null) return;
    final candidate = target.candidates.first;
    final address = candidate.episode.url;
    // Retry a transient miss only once, after untested alternatives. Never
    // retry a confirmed lower rendition again in this playback session.
    void finishCheck({bool retry = false}) {
      if (android && retry && !playback.hdRetryAfter.containsKey(address)) {
        playback.hdRetryAfter[address] = _tvBackgroundNow + const Duration(seconds: 6);
      } else {
        playback.hdRetryAfter.remove(address);
        playback.hdChecked.add(address);
      }
    }
    final token = CancelToken();
    if (android) playback.standbyProbe = token;
    _ownOptionalProbe(token);
    final at = playback.position.inSeconds;
    try {
      final media = _mediaProbe;
      final sample = widget.mediaProbe != null
          ? await media.measure(target.url, target.headers,
              cancel: token, hls: target.hls, timeout: const Duration(seconds: 4))
          : await CinemaMediaProbe(
              transport: media.transport, routingPolicy: media.routingPolicy,
              preferFullHD: true, quick: true, mediaReadBudget: _startupMediaBudget,
              supportsVariant: NakuDevice.isTV ? CinemaTVMediaEnvironment.instance.supportsVariant : null,
              allowHlsVariantFallback: android && media.allowHlsVariantFallback,
            ).measureAt(target.url, target.headers, hls: target.hls,
              positionSeconds: at, cancel: token, timeout: const Duration(seconds: 4));
      if (token.isCancelled || !eligible()) return;
      if (!_canReuseMeasurement(sample) ||
          !sample.exactFullHD ||
          (NakuDevice.isTV && !CinemaTVMediaEnvironment.instance.supports(sample)) ||
          !cinemaSustainableStartup(sample, playbackRate: _rate) ||
          target.hls && !sample.covers(playback.position.inSeconds) ||
          !_catalogue.matching(current).any((c) => c.key == candidate.key)) {
        finishCheck(retry: android &&
            (sample.exactFullHD && (!NakuDevice.isTV ||
                CinemaTVMediaEnvironment.instance.supports(sample)) ||
             sample.confirmedQualityTier == 0 &&
                (sample.ok || !cinemaTVRejectsOrdinaryRead(sample))));
        return;
      }
      finishCheck();
      _probeResults[candidate.key] = sample;
      _regularHDPromoted = true;
      await _useBestRoute(
        CinemaRouteMeasurement(candidate, sample, playbackRate: _rate),
        automatic: true,
      );
    } catch (_) {
      // A background read must not interrupt the playing route.
      if (!token.isCancelled && !_regularHDPromoted) finishCheck(retry: true);
    } finally {
      if (identical(playback.standbyProbe, token)) playback.standbyProbe = null;
      _releaseOptionalProbe(token);
    }
  }

  void _syncDesktopAndMobilePrefetch(_CinemaPlayback playback) {
    if (NakuDevice.isTV || !identical(_playback, playback)) return;
    final session = playback.cacheSession;
    if (_original != null || widget.offlinePaths != null) return;
    final state = playback.player.state;
    final permitted = playback.warmupPolicy.update(
      now: _tvBackgroundNow,
      position: playback.position,
      bufferedUntil: state.buffer,
      ready: playback.ready && playback.firstFrameRendered && !_loading,
      playing: state.playing,
      buffering: state.buffering,
      foreground: _originalStartupVisible,
      interacting:
          _probingRoutes ||
          playback.pressure.holdPrefetch ||
          (Platform.isMacOS && MacOSPlaybackPower.instance.thermalPressure) ||
          playback.pauseCache?.conserving == true,
      completed: playback.completed,
      rate: _rate,
    );
    session?.backgroundPrefetchAllowed = permitted;
    if (!permitted) {
      playback.cancelNextWarmup('当前播放优先，暂停下一集预热');
      playback.standbyProbe?.cancel('当前播放优先');
    } else {
      // Revisit late same-episode routes only while the current decoder
      // has a safe reserve. Share the standby slot and cancel it on seek.
      if (_compareAndroidRoutes && playback.standbyProbe == null &&
          playback.nextWarmup == null && !_regularHDPromoted &&
          cinemaTVMayUpgradeRaster(playback.width, playback.height) &&
          _tvBackgroundNow >= playback.hdCheckAfter) {
        unawaited(_considerBufferedFullHD(playback, playback.generation));
      }
      unawaited(_warmStandby(playback));
      if (playback.standbyProbe == null &&
          playback.position.inSeconds > 15 &&
          !playback.warmedNext) {
        unawaited(_warmNext(playback, playback.generation));
      }
    }
  }

  // Only after the existing TV/mobile reserve policy grants spare bandwidth.
  // Keep one small segment near the buffer edge. Never start a second decoder.
  Future<void> _warmStandby(_CinemaPlayback playback) async {
    if (!_ordinaryNetworkScoped ||
        _manualRouteSelection ||
        _original != null ||
        _qualityMode == CinemaPlaybackQuality.ultraHD ||
        widget.mediaProbe != null ||
        playback.nextWarmup != null ||
        playback.standbyProbe != null ||
        _probingRoutes ||
        _closing ||
        _tvBackgroundNow < playback.nextStandbyCheck) {
      return;
    }
    playback.nextStandbyCheck = _tvBackgroundNow + const Duration(seconds: 24);
    final current = _selection;
    if (current == null || !CinemaRouteProbeBatch.isHls(current)) return;
    final at = playback.player.state.buffer.inSeconds - 1;
    if (at <= playback.position.inSeconds ||
        playback.duration > Duration.zero &&
            at >= playback.duration.inSeconds - 2) {
      return;
    }
    final options = _catalogue
        .matching(current)
        .where(
          (c) =>
              c.episode.url != current.episode.url &&
              cinemaCandidateQuality(c) >= 0 &&
              cinemaCandidateQuality(c) < 4 &&
              _allowsOrdinaryFallback(c) &&
              !_attempts.contains(c) &&
              !_refusedRoutes.contains(_mediaRouteKey(c)) &&
              CinemaRouteProbeBatch.isHls(c),
        );
    final ranked = CinemaRouteProbeBatch.independentFirst(
      options,
      _probeResults,
      avoid: current,
    );
    final targets = CinemaRouteProbeBatch.plan(ranked);
    if (targets.isEmpty) return;
    final target = targets[playback.standbyIndex % targets.length];
    final token = playback.standbyProbe = CancelToken();
    _ownOptionalProbe(token);
    try {
      final media = _mediaProbe;
      final result =
          await CinemaMediaProbe(
            transport: media.transport,
            routingPolicy: media.routingPolicy,
            quick: true,
            preferFullHD: true,
            supportsVariant: NakuDevice.isTV ? CinemaTVMediaEnvironment.instance.supportsVariant : null,
            mediaReadBudget: _startupMediaBudget,
          ).measureAt(
            target.url,
            target.headers,
            hls: true,
            positionSeconds: at,
            cancel: token,
            timeout: const Duration(seconds: 4),
          );
      if (token.isCancelled || !identical(playback, _playback)) return;
      if (!result.covers(at) ||
          !_canReuseMeasurement(result) ||
          cinemaFullHDComparisonWindow(result, playbackRate: _rate) == null ||
          NakuDevice.isTV &&
              !CinemaTVMediaEnvironment.instance.supports(result)) {
        playback.standbyIndex++;
        return;
      }
      _standby = (
        at: _tvBackgroundNow,
        keys: target.candidates.map((c) => c.key).toSet(),
        result: result,
      );
    } catch (_) {
      if (!token.isCancelled) playback.standbyIndex++;
    } finally {
      playback.standbyProbe = null;
      _releaseOptionalProbe(token);
    }
  }

  ({Duration at, Set<String> keys, CinemaMediaProbeResult result})? _standby;

  void _ownOptionalProbe(CancelToken token) {
    _probeTokens.add(token);
    if (NakuDevice.isTV) {
      _tvBackgroundTokens.add(token);
      _playback?.cacheSession?.backgroundPrefetchAllowed = false;
    }
  }

  void _releaseOptionalProbe(CancelToken token) {
    _probeTokens.remove(token);
    _tvBackgroundTokens.remove(token);
  }

  void _updateProbeDisplay(VoidCallback change) {
    if (NakuDevice.isTV && (!_tvControlsVisible || _tvSheetOpen)) {
      change(); // Source measurements do not change the native video surface.
      if (_tvSheetOpen && mounted && !_closing) _panelRevision.value++;
    } else if (mounted && !_closing) {
      setState(change);
    }
  }

  Timer? _nasConnectionTimer;
  bool _checkingNASConnection = false;

  late CinemaTitle _title = widget.title;
  late CinemaSource _source = widget.source;
  CinemaShowPlaylist? _showPlaylist;
  late final CinemaPlaybackCatalogue _catalogue = CinemaPlaybackCatalogue(
    title: widget.title,
    source: widget.source,
    variants: [
      ...?widget.tvStartup?.loadedVariants,
      ...widget.variants,
    ],
    sources: widget.store.sources,
    repository: widget.repository ?? CinemaRepository(),
  );
  CinemaFailoverAttempts _attempts = CinemaFailoverAttempts();
  final Set<String> _detailAttempts = {};
  CinemaPlaybackCandidate? _failoverAnchor;
  _CinemaPlayback? _playback;
  CinemaPlaybackPreferences? _sessionPlaybackPreferences;
  final _recovery = CinemaPlaybackRecovery();
  bool _savedAddressChecked = false;
  int? _refreshingAddressGeneration;
  Timer? _recoveryTimer;
  Timer? _historyTimer;
  Timer? _loadTimer;
  int _generation = 0;
  int _entranceGeneration = 0;

  void _preparePlayerEntrance({bool selectionChanged = false}) {
    final entrance = _nativeEntranceKey.currentState;
    // A queued entrance may not have built yet. Coalesce internal requests
    // until that same visible load has completed, including automatic failover.
    final revealed =
        entrance?.widget.generation == _entranceGeneration &&
        entrance?.hasRevealedPlayback == true;
    final current = entrance?.widget.generation == _entranceGeneration;
    if (selectionChanged || current && (_error != null || revealed)) {
      _entranceGeneration++;
    }
  }

  Future<void>? _androidDecoderRetirement;
  int _routeIndex = 0;
  int _episodeIndex = 0;
  bool _requiresEpisodeSelection = false;
  ({String titleKey, int routeIndex, int episodeIndex, int positionSeconds})?
  _lastPlaybackProgress;
  bool _loading = true;
  String? _mobileMpvSelection;
  BiliPlaybackQuality? _biliQuality;
  bool _pendingPlayIntent = true;
  bool _queueingDownload = false;
  bool _closing = false;
  String _phase = '正在准备播放';
  ({
    int generation, int attempt, OriginalStartupPhase phase, bool mini,
    OriginalTransport transport,
  })? _originalStartup;
  String? _error;
  String? _historyError;
  String? _playbackNotice;
  double _rate = 1;
  double _volume = 100;
  double _audibleVolume = 100;
  bool _backgroundPaused = false;
  DesktopWindowControls get _windowControls =>
      widget.windowControls ?? DesktopWindowControls.instance;
  bool _manualPlaybackChanging = false;
  int _lifecycleRevision = 0;
  AppLifecycleState? _presentationLifecycle =
      WidgetsBinding.instance.lifecycleState;
  late final _preferences =
      widget.preferences ?? CinemaPlayerPreferences.read();
  late final _nasPlayback = widget.nasPlayback ?? CinemaNASPlaybackClient();
  late CinemaTitle _ratingsTitle = widget.title;
  CinemaNASPlaybackOptions? _nasOptions;
  String? _nasReference, _nasResolution;
  final _tvNASRejectedProfiles = <String>{};
  int _tvNASDowngrades = 0, _tvNASUpgradeProbes = 0;
  DateTime? _tvNASHealthySince, _tvNASLastProgress, _tvNASQualityChanged;
  bool _tvNASUpgrading = false;
  CinemaMediaProbe? _tvNASMediaProbe;
  CinemaMediaProbe get _nasProbe => _tvNASMediaProbe ??= CinemaMediaProbe(
    transport: CinemaMediaTransport.direct(),
  );
  int? _nasAudio, _nasSubtitle;
  final _playerFocus = FocusScopeNode(debugLabel: 'NAKU player');
  final _macOptionsAnchor = GlobalKey(
    debugLabel: 'Mac playback options trigger',
  );
  final _mobileControlsKey = GlobalKey<CinemaMobileVideoControlsState>();
  final _cinemaPageScroll = ScrollController();
  final _nativeEntranceKey = GlobalKey<CinemaPlayerEntranceState>();
  bool _exitCrtRequested = false, _allowPlayerPop = false;
  static const _startupSoundChannel = MethodChannel('naku/desktop-controls');
  static int _startupSoundSequence = DateTime.now().microsecondsSinceEpoch;
  int? _audibleEntranceGeneration, _audibleEntranceToken;

  void _playEntranceSound(int generation) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!_isCurrent(generation) ||
        !_usesMacCinemaLayout ||
        _volume <= 0 ||
        _windowControls.blocksPlayback ||
        _backgroundPaused ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        _playback?.ready != true ||
        _playback?.firstFrameRendered != true) {
      return;
    }
    _audibleEntranceGeneration = generation;
    final soundToken = ++_startupSoundSequence;
    _audibleEntranceToken = soundToken;
    unawaited(() async {
      try {
        await _startupSoundChannel.invokeMethod<bool>(
          'playCinemaStartupSound',
          {'generation': soundToken, 'volume': (_volume / 100).clamp(0, .6)},
        );
      } catch (_) {
        // Audio decoration must never delay or fail the actual media reveal.
      }
    }());
  }

  void _stopEntranceSound([int? generation]) {
    final audible = _audibleEntranceGeneration;
    if (audible == null || (generation != null && audible != generation)) {
      return;
    }
    _audibleEntranceGeneration = null;
    final soundToken = _audibleEntranceToken;
    _audibleEntranceToken = null;
    unawaited(() async {
      try {
        await _startupSoundChannel.invokeMethod<void>(
          'stopCinemaStartupSound',
          {'generation': soundToken},
        );
      } catch (_) {}
    }());
  }

  bool get _compareMacRoutes =>
      defaultTargetPlatform == TargetPlatform.macOS && !NakuDevice.isTV;

  bool get _compareAndroidRoutes => cinemaAndroidMedia;
  bool get _raceFullHD => _compareMacRoutes || _compareAndroidRoutes;

  bool get _ordinaryDirect =>
      !NakuDevice.isTV &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.android) &&
      _autoBestRoute &&
      !_manualRouteSelection &&
      _qualityMode != CinemaPlaybackQuality.ultraHD &&
      _original == null &&
      widget.offlinePaths == null &&
      !_usesNASPlayback;

  bool get _ordinaryNetworkScoped =>
      _ordinaryDirect ||
      Platform.isAndroid && NakuDevice.isTV && _autoBestRoute &&
          !_manualRouteSelection && widget.offlinePaths == null && !_usesNASPlayback;

  bool _measurementOnCurrentNetwork(CinemaMediaProbeResult result) =>
      !_ordinaryNetworkScoped ||
      widget.mediaProbe != null ||
      result.networkRevision == _mediaNetwork.revision &&
          (!_ordinaryDirect || !result.ok || result.viaProxy == false);

  bool _canReuseMeasurement(CinemaMediaProbeResult? result) =>
      result != null && result.ok && _measurementOnCurrentNetwork(result);

  Future<bool> _refreshOrdinaryNetwork(
    int generation, {
    bool force = true,
  }) async {
    if (!_ordinaryNetworkScoped) return false;
    await _mediaNetwork.refresh(force: force);
    if (!_isCurrent(generation)) return false;
    final previous = _ordinaryNetworkRevision;
    _health.networkChanged(_mediaNetwork.revision);
    _ordinaryNetworkRevision = _mediaNetwork.revision;
    if (previous == null || previous == _ordinaryNetworkRevision) return false;
    if (NakuDevice.isTV) _forgetTVResume();
    _routeProbeToken?.cancel('网络已切换');
    _recoveryProbe?.cancel('网络已切换');
    _playback?.standbyProbe?.cancel('网络已切换');
    _standby = null;
    _probeResults.clear();
    _refusedRoutes.clear();
    _cacheBypass.clear();
    _attempts = CinemaFailoverAttempts();
    _detailAttempts.clear();
    _catalogue.retryFailedDetails();
    _recovery.reset();
    _discoveryRevision++;
    _discovering = _discoverRoutes();
    return true;
  }

  bool get _backgroundMacRouting =>
      _compareMacRoutes &&
      _autoBestRoute &&
      !_manualRouteSelection &&
      widget.offlinePaths == null &&
      !_usesNASPlayback;

  bool get _usesMacDesktopPlayer =>
      defaultTargetPlatform == TargetPlatform.macOS &&
      !NakuDevice.isTV &&
      widget.mobileControls != true;
  bool get _usesMacCinemaLayout =>
      _usesMacDesktopPlayer && MediaQuery.sizeOf(context).width >= 980;
  Timer? _volumeSaveTimer;
  final _volumePersistence = CinemaVolumePersistence();
  bool _pip = false, _pipChanging = false;
  Completer<void>? _pipTransition;
  bool _fullscreen = false, _fullscreenChanging = false;
  // Keep the existing native video output alive across fullscreen/PiP layouts.
  final _videoSurfaceKey = GlobalKey(debugLabel: 'cinema-video-surface');
  bool _tvControlsVisible = true;
  bool _tvInfoVisible = false;
  bool _tvSheetOpen = false;
  final _tvHUDKey = GlobalKey(debugLabel: 'TV control surface');
  double _tvHUDHeight = 0;
  ({int generation, String message, CinemaPlaybackFailure failure})?
  _tvDeferredFailure;
  final _tvTimeline = CinemaTVSeekPreview();
  final _tvTimelineFocus = FocusNode(debugLabel: 'TV timeline');
  final _tvSourceFocus = FocusNode(debugLabel: 'TV sources');
  final _tvPlayFocus = FocusNode(debugLabel: 'TV play');
  final _tvLoadRevision = ValueNotifier<int>(0);
  final _tvPreferHDFocus = FocusNode(debugLabel: 'TV prefer 1080p');
  final _tvEpisodeFocus = FocusNode(debugLabel: 'TV episodes');
  final _tvAudioFocus = FocusNode(debugLabel: 'TV audio tracks');
  final _tvSubtitleFocus = FocusNode(debugLabel: 'TV subtitles');
  final _tvInfoFocus = FocusNode(debugLabel: 'TV playback info');
  final _tvDanmakuFocus = FocusNode(debugLabel: 'TV danmaku');
  final _tvScenesFocus = FocusNode(debugLabel: 'TV scenes');
  // A held key updates just the seek readout, never the full video surface.
  final _tvQuickSeek = ValueNotifier<
      ({LogicalKeyboardKey key, Duration origin, Duration target})?>(null);
  bool _androidPip = false;
  Timer? _tvControlsTimer;
  CinemaTVComfort get _comfort => CinemaTVComfort(widget.store.extras);
  FocusNode? _tvRemembered;
  LogicalKeyboardKey? _tvWaking;
  List<FocusNode> get _tvActions => [
    _tvPlayFocus,
    if (_hasTVEpisodes) _tvEpisodeFocus,
    if (_canChooseSource) _tvSourceFocus,
    _tvAudioFocus,
    _tvSubtitleFocus,
    _tvDanmakuFocus,
    _tvScenesFocus,
    if (_playback?.player is CinemaTVNativePlayer) _tvInfoFocus,
  ];
  void _hideTVControls() {
    _tvRemembered = [
      _tvTimelineFocus,
      ..._tvActions,
    ].where((node) => node.hasFocus).firstOrNull;
    setState(() => _tvControlsVisible = false);
    _playerFocus.requestFocus();
  }

  void _restoreTVControl() {
    final remembered = _tvRemembered;
    final eligible =
        _comfort.restoreFocus &&
        remembered != null &&
        (remembered == _tvTimelineFocus || _tvActions.contains(remembered)) &&
        remembered.context?.mounted == true &&
        remembered.canRequestFocus;
    (eligible ? remembered : _tvPlayFocus).requestFocus();
  }

  ({String hash, String mode, String key})? _miniUndo;
  ({String label, String? mode, bool undo}) _diagnosis(
    _CinemaPlayback current,
  ) {
    final original = _original, lease = _originalLease;
    final d = (current.player as CinemaTVNativePlayer).diagnostics;
    final info = d.status == '视频输出掉帧' || d.status == '片源数据供应不足'
        ? d.status
        : d.recent;
    final undo = _miniUndo;
    if (undo != null &&
        original?.edition.hash == undo.hash &&
        undo.key == _selection?.key &&
        _miniEnabled &&
        lease?.miniMode != undo.mode) {
      return (label: '恢复上次的处理方式', mode: undo.mode, undo: true);
    }
    if (info == '视频输出掉帧' &&
        _miniEnabled &&
        original != null &&
        lease?.miniMode != null) {
      final mode = miniRetryMode(lease!.miniMode, decoder: true);
      if (mode != null) {
        return (label: '本次使用 ${miniModes[mode]}', mode: mode, undo: false);
      }
    }
    if (info == '片源数据供应不足' &&
        widget.offlinePaths == null &&
        !_usesNASPlayback &&
        _canChooseSource) {
      return (label: '查看同集备选线路', mode: null, undo: false);
    }
    return (label: '收起信息', mode: null, undo: false);
  }

  void _applyDiagnosis() {
    final current = _playback!;
    final action = _diagnosis(current);
    _toggleTVInfo();
    final anchor = _selection, original = _original;
    if (action.mode != null &&
        anchor != null &&
        original != null &&
        _originalLease?.miniMode != null) {
      _miniUndo = action.undo
          ? null
          : (
              hash: original.edition.hash,
              mode: _originalLease!.miniMode!,
              key: anchor.key,
            );
      unawaited(
        _restartMini(
          anchor,
          original,
          action.mode!,
          _positionForEpisode(_routeIndex, _episodeIndex),
          _generation,
        ),
      );
    } else if (action.label == '查看同集备选线路') {
      if (_original == null) unawaited(_probeRoutes());
      unawaited(_showTVAction(_showSourcePicker, _tvSourceFocus));
    }
  }

  void _toggleTVInfo() {
    setState(() => _tvInfoVisible = !_tvInfoVisible);
    _scheduleTVControlsHide();
  }

  // A detached FocusNode retains its old context. Route TV keys by the
  // visible playback phase, including the gap between open and first frame.
  bool get _tvPlaybackReady =>
      !_loading &&
      !_closing &&
      _error == null &&
      _playback?.ready == true &&
      _playback?.firstFrameRendered == true;

  bool get _tvCanAutoHide =>
      NakuDevice.isTV &&
      _tvPlaybackReady &&
      _tvControlsVisible &&
      !_tvInfoVisible &&
      !_tvSheetOpen &&
      !_tvTimeline.active &&
      _miniRestart == null &&
      _playback!.player.state.playing &&
      !_playback!.player.state.buffering;

  void _scheduleTVControlsHide() {
    _tvControlsTimer?.cancel();
    if (!_tvCanAutoHide) return;
    final owner = _playback;
    final seconds = _comfort.hide;
    if (seconds == 0 || _tvQuickSeek.value != null) return;
    _tvControlsTimer = Timer(Duration(seconds: seconds), () {
      if (mounted &&
          identical(owner, _playback) &&
          _tvCanAutoHide &&
          ModalRoute.of(context)?.isCurrent == true) {
        _hideTVControls();
      }
    });
  }

  KeyEventResult _tvRemoteKey(KeyEvent event) {
    if (!NakuDevice.isTV ||
        _closing ||
        _tvSheetOpen ||
        ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (_tvWaking == key && event is! KeyDownEvent) {
      if (event is KeyUpEvent) _tvWaking = null;
      return KeyEventResult.handled;
    }
    final held = _tvQuickSeek.value;
    if (event is KeyUpEvent) {
      if (held == null || held.key != key) return KeyEventResult.ignored;
      _tvQuickSeek.value = null;
      if (!event.synthesized && _tvPlaybackReady) {
        if (held.target != held.origin) _seekTV(held.target);
        if (!_tvControlsVisible) {
          _showTVControls();
          return KeyEventResult.handled;
        }
      }
      _scheduleTVControlsHide();
      return KeyEventResult.handled;
    }
    if (held != null && event is KeyDownEvent && held.key != key) {
      _tvQuickSeek.value = null;
      _scheduleTVControlsHide();
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack ||
          key == LogicalKeyboardKey.gameButtonB) {
        return KeyEventResult.handled;
      }
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_playback?.player is CinemaTVNativePlayer &&
        (key == LogicalKeyboardKey.info ||
            (_loading && key == LogicalKeyboardKey.arrowUp))) {
      if (event is KeyDownEvent) _toggleTVInfo();
      return KeyEventResult.handled;
    }
    // Let the visible startup buttons handle direction and activation. The
    // playback HUD underneath must not interpret them as a seek or pause.
    if (!_tvPlaybackReady) return KeyEventResult.ignored;
    if (_tvInfoVisible &&
        const [
          LogicalKeyboardKey.select,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.gameButtonA,
        ].contains(key)) {
      if (event is KeyDownEvent) {
        _tvWaking = key;
        _applyDiagnosis();
      }
      return KeyEventResult.handled;
    }
    if (const [
      LogicalKeyboardKey.mediaPlayPause,
      LogicalKeyboardKey.mediaPlay,
      LogicalKeyboardKey.mediaPause,
      LogicalKeyboardKey.mediaTrackNext,
      LogicalKeyboardKey.mediaTrackPrevious,
    ].contains(key)) {
      if (event is KeyDownEvent) {
        if (key == LogicalKeyboardKey.mediaTrackNext ||
            key == LogicalKeyboardKey.mediaTrackPrevious) {
          final delta = key == LogicalKeyboardKey.mediaTrackNext ? 1 : -1;
          if (_adjacentEpisode(delta) != null) _changeEpisode(delta);
        } else if (key == LogicalKeyboardKey.mediaPlayPause ||
            _playback!.player.state.playing !=
                (key == LogicalKeyboardKey.mediaPlay)) {
          unawaited(_togglePlayback());
        }
      }
      return KeyEventResult.handled;
    }
    final arrowSeek = !_tvControlsVisible &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight);
    if (arrowSeek ||
        key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaRewind) {
      // After cancellation (Back, app switch or episode change), repeats
      // from the previous hold cannot start a second decoder seek.
      final current = _playback!;
      if (_tvInfoVisible ||
          current.tvSeekEnd <= Duration.zero ||
          event is KeyRepeatEvent && held?.key != key) {
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent) {
        _tvTimeline.cancel();
        _tvControlsTimer?.cancel();
        _cancelTVBackground('正在预览播放进度', reset: true);
      }
      final previous = held?.key == key ? held : null;
      final origin = previous?.origin ?? current.position;
      final target = _comfort.preview(
        previous?.target ?? origin,
        current.tvSeekEnd,
        forward: key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.mediaFastForward,
        repeat: event is KeyRepeatEvent,
      );
      _tvQuickSeek.value = (key: key, origin: origin, target: target);
      return KeyEventResult.handled;
    }
    // The information panel owns confirmation. Arrows must not change an
    // underlying selection or timeline while this panel is visible.
    if (_tvInfoVisible &&
        (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      return KeyEventResult.handled;
    }
    if (!_tvControlsVisible) {
      if (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.gameButtonA) {
        if (event is KeyDownEvent) {
          _tvWaking = key;
          final current = _playback!;
          if (current.skipUndo != null || current.skipOffer != null) {
            _useSkip(current);
            return KeyEventResult.handled;
          }
          _showTVControls();
          if (_comfort.confirmToggles) unawaited(_togglePlayback());
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown) {
        _showTVControls();
        return KeyEventResult.handled;
      }
    }
    if (_tvControlsVisible &&
        !_tvTimelineFocus.hasFocus &&
        !_tvActions.any((node) => node.hasFocus) &&
        const [
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.select,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.gameButtonA,
        ].contains(key)) {
      _restoreTVControl();
      _scheduleTVControlsHide();
      return KeyEventResult.handled;
    }
    // The focused control handles activity as well as key repeats.
    return KeyEventResult.ignored;
  }

  Completer<void>? _fullscreenTransition;
  final _panelRevision = ValueNotifier<int>(0);

  void _syncTVActivity() {
    if (!NakuDevice.isTV) return;
    final playback = _playback;
    CinemaTVPlaybackActivity.instance.setWatching(
      this,
      !_closing &&
          !_backgroundPaused &&
          _error == null &&
          (playback?.completed != true) &&
          ((_loading && _pendingPlayIntent) ||
              (playback != null &&
                  (playback.player.state.playing ||
                      playback.player.state.buffering &&
                          !_tvSheetOpen &&
                          _pendingPlayIntent))),
    );
  }

  void _showTVControls() {
    if (!mounted || !_tvPlaybackReady || _tvSheetOpen) return;
    if (!_tvControlsVisible) setState(() => _tvControlsVisible = true);
    final owner = _playback;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(owner, _playback) &&
          _tvPlaybackReady &&
          _tvControlsVisible &&
          !_tvSheetOpen &&
          _tvPlayFocus.context?.mounted == true) {
        _restoreTVControl();
      }
    });
    _scheduleTVControlsHide();
  }

  void _seekTV(Duration target) {
    _seekTo(target);
  }

  Future<void> _showTVAction(
    Future<void> Function() open,
    FocusNode restore,
  ) async {
    if (_tvSheetOpen) return;
    _tvQuickSeek.value = null;
    setState(() => _tvSheetOpen = true);
    _cancelTVBackground('正在操作播放面板', reset: true);
    _tvControlsTimer?.cancel();
    try {
      await open();
    } finally {
      _cancelTVSourceWarmup();
      _tvSheetOpen = false;
      if (mounted && !_closing) {
        if (_tvDeferredFailure == null && !_loading) {
          _pendingPlayIntent = _playback?.player.state.playing ?? false;
        }
        setState(() => _tvControlsVisible = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _tvPlaybackReady && _tvControlsVisible && !_tvSheetOpen) {
            if (_tvActions.contains(restore) &&
                restore.context?.mounted == true &&
                restore.canRequestFocus) {
              restore.requestFocus();
            } else {
              _restoreTVControl();
            }
          }
        });
        _scheduleTVControlsHide();
        final deferred = _tvDeferredFailure;
        _tvDeferredFailure = null;
        if (deferred != null) {
          _fail(
            deferred.generation,
            deferred.message,
            failure: deferred.failure,
          );
        }
      }
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    // The route sheet shares this live state, including automatic source changes.
    _panelRevision.value++;
    _syncTVActivity();
  }

  Future<void> _setFullscreen(bool next) async {
    if (Platform.isAndroid || Platform.isIOS) {
      await SystemChrome.setEnabledSystemUIMode(
        next || NakuDevice.isTV
            ? SystemUiMode.immersiveSticky
            : SystemUiMode.edgeToEdge,
      );
      if (!NakuDevice.isTV) {
        await SystemChrome.setPreferredOrientations(
          next
              ? [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
              : DeviceOrientation.values,
        );
      }
      if (mounted) setState(() => _fullscreen = next);
      return;
    }
    if (await DesktopFullscreen.isFullScreen() == next) {
      if (mounted && !_closing) setState(() => _fullscreen = next);
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.macOS) {
      await DesktopFullscreen.setFullScreen(next);
      if (mounted && !_closing) setState(() => _fullscreen = next);
      return;
    }
    final transition = Completer<void>();
    _fullscreenTransition = transition;
    // AppKit returns from toggleFullScreen before its window animation ends.
    // Wait for the actual transition before PiP reads or changes window bounds.
    try {
      await DesktopFullscreen.setFullScreen(next);
      await transition.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      if (await DesktopFullscreen.isFullScreen() != next) rethrow;
    } finally {
      if (identical(_fullscreenTransition, transition)) {
        _fullscreenTransition = null;
      }
    }
    if (mounted && !_closing) setState(() => _fullscreen = next);
  }

  Future<void> _toggleFullscreen() async {
    if (_fullscreenChanging) return;
    _fullscreenChanging = true;
    try {
      // A PiP request can still be changing native level/bounds before _pip
      // becomes true. Never send AppKit a fullscreen request in that interval.
      await _pipTransition?.future;
      if (!mounted || _closing) return;
      if (_pip) await _togglePip();
      final full = Platform.isAndroid || Platform.isIOS
          ? _fullscreen
          : await DesktopFullscreen.isFullScreen();
      await _setFullscreen(!full);
    } finally {
      _fullscreenChanging = false;
    }
  }

  void _fullscreenChanged(bool value) {
    final transition = _fullscreenTransition;
    if (transition != null && !transition.isCompleted) transition.complete();
    if (mounted && !_closing && (_fullscreen != value || (value && _pip))) {
      setState(() {
        _fullscreen = value;
        // The native green button can leave PiP without a Flutter button tap.
        if (value) _pip = false;
      });
    }
  }

  @override
  void onWindowEnterFullScreen() => _fullscreenChanged(true);

  @override
  void onWindowLeaveFullScreen() => _fullscreenChanged(false);

  bool get _canChooseSource => widget.offlinePaths == null && !_usesNASPlayback;
  bool get _canChooseEpisode {
    if (!_usesMacDesktopPlayer) return true;
    if (_showPlaylist != null || cinemaVarietyCategory(_title.category))
      return true;
    final route = _route;
    if (route == null || route.episodes.isEmpty) return false;
    if (!_canChooseSource) return route.episodes.length > 1;
    if (cinemaMatchesAggregateKind(_title, CinemaAggregateKind.series))
      return true;
    return !cinemaHasMovieVersions(_title, _routeIndex) &&
        (route.episodes.length > 1 ||
            !cinemaMatchesAggregateKind(_title, CinemaAggregateKind.movies));
  }

  Widget _routeChoices(BuildContext sheet) => ValueListenableBuilder<int>(
      valueListenable: _panelRevision,
      builder: (_, _, _) => _usesMacDesktopPlayer || NakuDevice.isTV
          ? SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: _sourceControls(onChosen: () => Navigator.pop(sheet)),
            )
          : _episodePanel(),
    );

  void _beginSourceLookup() {
    _startDeferredTVLookup();
    if (NakuDevice.isTV && !widget.castHandoff && _original == null) {
      // The panel can be opened long after startup, or after the Mini joined.
      final drive = _miniClient.cloud(widget.store.extras['miniPlaybackMode']);
      if (drive != null) {
        final anchor = _selection;
        if (_originalLookup == null && anchor != null) {
          _lookupOriginal(anchor);
        } else {
          _originalLookup?.attachTVCloud(drive);
        }
      }
    }
    _discovering ??= _discoverRoutes();
  }

  Future<void> _tvWatchPanel({required bool openSources}) {
    List<CinemaEpisode>? episodes;
    List<String>? labels;
    return showCinemaTVWatchPanel(
      context,
      openSources: openSources,
      allowSwitch: _canChooseSource && _hasTVEpisodes,
      sources: _routeChoices,
      beginSourceLookup: _beginSourceLookup,
      leaveSources: _cancelTVSourceWarmup,
      episodes: (panel) => ValueListenableBuilder<int>(
          valueListenable: _panelRevision,
          builder: (_, _, _) {
            final current = _selection;
            if (_showPlaying && current != null) {
              final rows = _showChoices(current);
              if (rows.isNotEmpty) {
                return CinemaShowPicker(
                  televisionPanel: true,
                  choices: rows,
                  current: _requiresEpisodeSelection ? null : current,
                  initialSection: _playOrder?.section ?? CinemaShowSection.main,
                  playingLabel: _playingEpisodeName,
                  select: (playlist) => _chooseProgramme(
                    playlist, () => Navigator.pop(panel),
                  ),
                );
              }
            }
            final route = _route;
            if (route == null || route.episodes.isEmpty) {
              return const Center(child: Text('暂时没有集数'));
            }
            if (!identical(episodes, route.episodes)) {
              episodes = route.episodes;
              labels = route.episodes.map(cinemaEpisodeDisplayName).toList();
            }
            return CinemaTVEpisodePicker(
              labels: labels!,
              current: _episodeIndex,
              onSelected: (index) {
                Navigator.pop(panel);
                unawaited(_selectEpisode(_routeIndex, index, playWhenReady: true));
              },
            );
          },
        ),
    );
  }

  Future<void> _showSourcePicker() {
    if (NakuDevice.isTV) return _tvWatchPanel(openSources: true);
    _beginSourceLookup();
    return showCinemaPlayerPanel<void>(
      context: context,
      title: '片源',
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 820),
      builder: (sheet) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * .8,
        child: _routeChoices(sheet),
      ),
    );
  }

  bool get _hasTVEpisodes =>
      (_route?.episodes.length ?? 0) > 1 ||
      (_showPlaying && _selection != null);

  void _chooseProgramme(CinemaShowPlaylist playlist, VoidCallback? close) {
    final current = _selection;
    close?.call();
    if (current != null &&
        !_requiresEpisodeSelection &&
        _playback?.ready == true &&
        (playlist.selected.contains(current) ||
            _showEpisodeOnCurrentRoute(playlist)?.key == current.key)) {
      // A new merged list may have arrived while this broadcast was playing.
      setState(() => _showPlaylist = playlist);
      return;
    }
    unawaited(_startPlayback(
      anchor: playlist.current,
      playWhenReady: true,
      showPlaylist: playlist,
    ));
  }

  Future<void> _showEpisodes() {
    if (!_canChooseEpisode) return Future.value();
    if (_original != null) _discovering ??= _discoverRoutes();
    if (NakuDevice.isTV) {
      final episodes = _route?.episodes ?? const <CinemaEpisode>[];
      if (episodes.isEmpty) return Future.value();
      return _tvWatchPanel(openSources: false);
    }
    return showCinemaPlayerPanel<void>(
      context: context,
      title: '选集',
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 820),
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .78,
        child: ValueListenableBuilder<int>(
          valueListenable: _panelRevision,
          builder: (_, _, _) => _episodePanel(
            includeSources: !_usesMacDesktopPlayer,
            onChosen: _usesMacDesktopPlayer || _showPlaying
                ? () => Navigator.pop(sheetContext)
                : null,
          ),
        ),
      ),
    );
  }

  Future<void> _toggleFavorite() async {
    try {
      await widget.store.toggleFavorite(
        originalLibraryTitle(
          _title,
          _originalLookup?.playbackMatches,
          edition: _original?.edition,
        ),
      );
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        KazumiDialog.showToast(context: context, message: '收藏未保存，请检查磁盘空间后重试。');
      }
    }
  }

  Rect? _windowBounds;
  bool _windowWasOnTop = false;
  SuperResolutionMode _superResolution = SuperResolutionMode.off;
  final _shaders = ShaderAssetService();
  Future<void>? _shaderReady;
  Future<void>? _discovering;
  late final _together = widget.watchTogether ?? CinemaWatchTogether.instance;
  final _syncOwner = Object();

  void _bindTogether() => _together.bindPlayback(
    owner: _syncOwner,
    closePlayback: _leave,
    position: () => _playback?.position ?? Duration.zero,
    duration: () => _playback?.duration ?? Duration.zero,
    playing: () => _playback?.player.state.playing ?? false,
    buffering: () => _loading || (_playback?.player.state.buffering ?? false),
    ready: () => _playback?.ready ?? false,
    playbackRate: () => _rate,
    applyRemote: (position, playing) async {
      final playback = _playback;
      if (playback == null || !playback.ready) return;
      playback.watchdog.reset();
      playback.originalStall.reset();
      playback.cloudWatch.reset();
      playback.supplyForecast.reset();
      if ((playback.position - position).inMilliseconds.abs() > 1500) {
        _cancelTVBackground('同步播放正在定位进度', reset: true);
        playback.danmaku?.prepareForSeek();
        await playback.player.seek(position);
      }
      if (!identical(playback, _playback)) return;
      if (playing && !_backgroundPaused && !_windowControls.blocksPlayback) {
        await playback.player.play();
      } else {
        await playback.player.pause();
      }
    },
  );

  Future<void> _discoverRoutes() async {
    if (widget.offlinePaths != null || widget.source.id == cinemaNASSource.id) {
      return;
    }
    final revision = _discoveryRevision;
    final direct = _ordinaryDirect;
    bool current() => mounted && !_closing && revision == _discoveryRevision;
    await for (final variants in discoverCinemaWorkSources(
      anchor: widget.title,
      fillAvailableSlots: true,
      parallelSources: _raceFullHD,
      maxParallelSources: NakuDevice.isTV ? 4 : null,
      known: widget.variants,
      sources: widget.store.enabledSources,
      repository: widget.repository ?? CinemaRepository(),
      isCurrent: current,
      maxDuration: direct ? const Duration(seconds: 7) : null,
    )) {
      if (!current()) return;
      setState(() => _catalogue.addVariants(variants));
      _originalRace?.refreshCandidates();
      _wakeRegularRace?.call();
    }
    final unread = _catalogue.unread.toList();
    // The direct race already reads pending details concurrently within its
    // own budget. Discovery can fill the rest without blocking playback.
    Future<void> loadDetails() async {
      for (var i = 0; i < unread.length && current(); i += 3) {
        await Future.wait(
          unread.skip(i).take(3).map((v) async {
            try {
              await _catalogue.load(v);
            } catch (_) {}
          }),
        );
        if (current()) {
          setState(() {});
          _originalRace?.refreshCandidates();
        }
      }
    }

    if (direct || _raceFullHD) {
      unawaited(loadDetails());
    } else {
      await loadDetails();
    }
  }

  bool _isSavedRoute(CinemaPlaybackCandidate? candidate) {
    if (candidate == null ||
        widget.offlinePaths != null ||
        widget.resumeHistory == null && !widget.castHandoff ||
        candidate.source.kind == CinemaSourceKind.direct ||
        candidate.source.id == originalCatalogSource.id ||
        candidate.source.id == cinemaNASSource.id ||
        candidate.title.key != widget.title.key)
      return false;
    final route = widget.title.routes.elementAtOrNull(widget.routeIndex);
    final episode = route?.episodes.elementAtOrNull(widget.episodeIndex);
    return episode != null &&
        candidate.route.name == route!.name &&
        candidate.episode.name == episode.name &&
        candidate.episode.url == episode.url;
  }

  Future<CinemaPlaybackCandidate?> _refreshSavedAddress(
    CinemaPlaybackCandidate saved,
  ) async {
    _savedAddressChecked = true;
    setState(() => _phase = '正在更新本集播放地址');
    try {
      final title = await _catalogue
          .refresh(saved.title)
          .timeout(const Duration(seconds: 4));
      final fresh = cinemaRefreshedRoute(saved, title);
      if (fresh == null ||
          fresh.episode.url == saved.episode.url &&
              cinemaUsesDirectMedia(saved.source, saved.route, saved.episode)) {
        return null;
      }
      return fresh;
    } catch (_) {
      return null;
    }
  }

  Future<void> _startInitialPlayback({int? resumeAt}) async {
    final saved = _selection;
    var anchor = saved;
    final quarkRequested = _quarkPlaybackOnly &&
        (widget.initialOriginal != null ||
            _qualityMode == CinemaPlaybackQuality.ultraHD);
    final raceSaved = _compareAndroidRoutes && _autoBestRoute &&
        !_manualRouteSelection && !widget.castHandoff &&
        widget.offlinePaths == null && !quarkRequested && saved?.source.kind == CinemaSourceKind.maccms;
    if (!_savedAddressChecked &&
        !quarkRequested &&
        saved != null &&
        _isSavedRoute(saved) &&
        cinemaSavedAddressExpired(saved.episode.url, DateTime.now())) {
      if (raceSaved) {
        // refresh() marks this listing unread synchronously. The foreground
        // race joins its pending detail alongside every other provider.
        _savedAddressChecked = true;
        unawaited(_catalogue.refresh(saved.title).then<void>(
          (_) => _wakeRegularRace?.call(),
          onError: (Object _) => _wakeRegularRace?.call(),
        ));
      } else {
        final generation = ++_generation;
        anchor = await _refreshSavedAddress(saved) ?? saved;
        if (!_isCurrent(generation)) return;
      }
    }
    await _startPlayback(
      anchor: anchor,
      resumeAt: resumeAt ?? widget.initialPositionSeconds,
      initial: true,
      // In auto mode history selects the episode and time, not the CDN.
      resumeSavedRoute: !raceSaved && !quarkRequested &&
          _isSavedRoute(saved) &&
          (!NakuDevice.isTV || !_autoBestRoute),
    );
  }

  Future<void> _selectEpisode(
    int routeIndex,
    int episodeIndex, {
    int? resumeAt,
    bool? playWhenReady,
    bool manual = true,
  }) {
    final episodeOnly = _compareAndroidRoutes &&
        routeIndex == _routeIndex && !cinemaHasMovieVersions(_title, routeIndex);
    if (manual && !episodeOnly &&
        (routeIndex != _routeIndex ||
            _original == null &&
                ((_quarkPlaybackOnly
                        ? _qualityMode != CinemaPlaybackQuality.ultraHD
                        : !_canLookupOriginal) ||
                    cinemaHasMovieVersions(_title, routeIndex)))) {
      _manualRouteSelection = true;
    }
    return _startPlayback(
      anchor: CinemaPlaybackCandidate(
        title: _title,
        source: _source,
        routeIndex: routeIndex,
        episodeIndex: episodeIndex,
      ),
      resumeAt: resumeAt,
      playWhenReady: playWhenReady,
    );
  }

  Future<void> _startPlayback({
    required CinemaPlaybackCandidate? anchor,
    int? resumeAt,
    bool initial = false,
    bool resumeSavedRoute = false,
    bool? playWhenReady,
    CinemaShowPlaylist? showPlaylist,
  }) async {
    if (_closing) return;
    _ordinaryNetworkRetry?.cancel();
    if (anchor == null) {
      if (initial) {
        await _playEpisode(
          _routeIndex,
          _episodeIndex,
          resumeAt: resumeAt,
          initial: true,
          playWhenReady: playWhenReady,
        );
      }
      return;
    }
    _showPlaylist =
        showPlaylist ??
        (initial ? widget.showPlaylist : null) ??
        (cinemaVarietyCategory(anchor.title.category) ||
                cinemaVarietyCategory(widget.title.category)
            ? CinemaShowPlaylist.forPlayback(anchor, _showChoices(anchor))
            : null);
    final offset =
        resumeAt ??
        _positionForEpisode(
          anchor.routeIndex,
          anchor.episodeIndex,
          title: anchor.title,
        );
    final automaticSelection =
        _autoBestRoute &&
        !_manualRouteSelection &&
        widget.offlinePaths == null &&
        !resumeSavedRoute;
    final compareShow = cinemaVarietyCategory(anchor.title.category);
    if (!initial || !automaticSelection ||
        (widget.probeHandoff != null && widget.probeHandoff!.positionSeconds != offset)) {
      widget.probeHandoff?.cancel();
    }
    final raceOrdinary =
        _raceFullHD &&
        anchor.source.kind == CinemaSourceKind.maccms;
    _preparePlayerEntrance(selectionChanged: !initial);
    _cancelRouteProbe();
    final generation = ++_generation;
    await _refreshOrdinaryNetwork(generation, force: Platform.isAndroid);
    if (!_isCurrent(generation)) return;
    final offered = widget.measuredQuality;
    final measured =
        initial &&
            (offset <= 0 && (!_compareAndroidRoutes || offered?.sampledRange == null) ||
                !raceOrdinary || offered?.covers(offset) == true ||
                !CinemaRouteProbeBatch.isHls(anchor)) &&
            (!_compareAndroidRoutes || offered?.freshForStartup(DateTime.now()) == true) &&
            _canReuseMeasurement(offered) &&
            (!_raceFullHD ||
                offered!.matchesFullHD &&
                    cinemaSustainableStartup(offered, playbackRate: _rate) &&
                    (!NakuDevice.isTV ||
                        CinemaTVMediaEnvironment.instance.supports(offered)))
        ? offered
        : null;
    _automaticProbePending =
        automaticSelection &&
        _qualityMode == null &&
        !(_raceFullHD && measured != null) &&
        !raceOrdinary;
    _probeResults.clear();
    if (measured != null) {
      _probeResults[anchor.key] = measured;
    }
    _refusedRoutes.clear();
    _attempts = CinemaFailoverAttempts();
    final stayOriginal = !initial &&
        _original != null &&
        (anchor.routeIndex == _routeIndex ||
            _quarkPlaybackOnly && showPlaylist != null);
    // The selected file belongs to the previous episode. Keep the Mini
    // preference on episode changes, never its ticket or a manual HD route.
    final continuingMini = stayOriginal &&
        _selection?.key != anchor.key &&
        _original?.edition.online?.miniTicket != null &&
        _original?.edition.online?.miniSupplemental != true &&
        widget.offlinePaths == null;
    final miniEligible = NakuDevice.isTV && (automaticSelection || continuingMini) &&
        !(initial && widget.initialOriginal?.edition.online?.miniSupplemental == true) &&
        !widget.castHandoff && !anchor.title.isDirectMedia &&
        widget.store.extras['miniPlaybackMode'] != 'local' &&
        (anchor.source.kind == CinemaSourceKind.maccms ||
            anchor.source.id == originalCatalogSource.id);
    // Consume the poster samples before the Mini lookup, not after their
    // freshness window expires. Never bind another episode or an old network.
    final tvFocus = NakuDevice.isTV && initial && automaticSelection &&
        _raceFullHD && _qualityMode == CinemaPlaybackQuality.fullHD &&
        !compareShow && _showPlaylist == null && !widget.castHandoff &&
        !_preferences.privateMode && _ordinaryNetworkScoped &&
        anchor.source.id != originalCatalogSource.id ? widget.tvStartup : null;
    if (tvFocus != null && tvFocus.matches(anchor, offset, widget.store.sources)) {
      final samples = tvFocus.measurements(_catalogue.matching(anchor), offset);
      _probeResults.addAll(samples);
      debugPrint('NAKU-TV startup prepared=${samples.length} '
          'ageMs=${tvFocus.elapsed.inMilliseconds} beforeMini=true');
    }
    var skipDrive = false;
    if (miniEligible && _miniClient.discovering) {
      final skip = _tvCloudSkip = Completer<void>();
      final wantsDrive = _qualityMode == CinemaPlaybackQuality.ultraHD ||
          widget.initialOriginal != null ||
          initial && widget.initialOriginalLookup?.tvCloudSelection != null ||
          !initial && _original?.edition.online?.miniTicket != null;
      setState(() => _phase = '正在连接 Mac mini');
      _discovering ??= _discoverRoutes();
      await _miniClient.waitForAttach(skip.future, wantsDrive
          ? const Duration(seconds: 6) : const Duration(milliseconds: 1500));
      if (!_isCurrent(generation)) return;
      skipDrive = skip.isCompleted;
      _skipTVCloud();
      if (skipDrive) _qualityMode = CinemaPlaybackQuality.fullHD;
      setState(() => _phase = '正在检测同集可用线路');
    }
    final preferMini = miniEligible && !skipDrive && _miniEnabled &&
        _miniClient.cloud(widget.store.extras['miniPlaybackMode']) != null;
    final repeatOriginal = stayOriginal && _selection?.key == anchor.key
        ? _original
        : null;
    final supplied = initial ? widget.initialOriginal : null;
    final eligible = !_quarkPlaybackOnly ||
        supplied == null ||
        (supplied.edition.transport == OriginalTransport.cloud &&
            (widget.manualRouteSelection ||
                supplied.edition.online?.cloud?.manualOnly != true));
    var requestedOriginal = eligible && !skipDrive ? supplied : null;
    _selectionOriginals = initial
        ? requestedOriginal?.matches
        : repeatOriginal?.matches;
    if (repeatOriginal == null) _pinnedOriginalVersion = false;
    _lookupOriginal(
      anchor,
      existing: initial && eligible ? widget.initialOriginalLookup : null,
      defer: !preferMini && NakuDevice.isTV && automaticSelection && !stayOriginal &&
          anchor.source.kind == CinemaSourceKind.maccms &&
          anchor.source.id != originalCatalogSource.id &&
          _qualityMode != CinemaPlaybackQuality.ultraHD &&
          (!initial || widget.initialOriginal == null),
    );
    final onlyOriginal = anchor.source.id == originalCatalogSource.id;
    final lookup = _originalLookup;
    // The paired Mini searches in parallel with the regular HD path. Ignore
    // late arrivals once a route has started. Respect a manually chosen route.
    Future<CinemaPlaybackCandidate?>? tvReserve;
    var cloudMiss = skipDrive;
    // A detail-page 4K button requests a quality, not the first edition
    // discovered while the ticket was still on its way. Manual routes win.
    if (preferMini && lookup != null) {
      final explicit4K = _qualityMode == CinemaPlaybackQuality.ultraHD ||
          requestedOriginal != null || stayOriginal;
      // 开始观看 also transfers the live detail query, even with a ready
      // regular route. Match the lifetime of the paired lookup in that case.
      final detailHandoff =
          initial && !widget.tvHistoryDrive && identical(lookup, widget.initialOriginalLookup);
      final waitForMini = explicit4K || detailHandoff;
      requestedOriginal = null;
      _selectionOriginals = null;
      final wait = monotonic.clock.stopwatch()..start();
      final skip = _tvCloudSkip = Completer<void>();
      setState(() => _phase = '正在匹配夸克原画');
      _discovering ??= _discoverRoutes();
      if (_raceFullHD && automaticSelection && !explicit4K &&
          !onlyOriginal && lookup.tvCloudSelection == null) {
        // A Mini lookup can outlive a 12s startup measurement. Recheck
        // at expiry while the original still has priority. Never move the
        // Mini deadline, start a second concurrent race or reuse stale data.
        Timer? renewal;
        var renewals = 0;
        bool waiting() => !skip.isCompleted && _isCurrent(generation) &&
            identical(skip, _tvCloudSkip) && identical(lookup, _originalLookup) &&
            lookup.tvCloudSelection == null;
        void prepareReserve() {
          final request = _bestRegularRoute(anchor, generation, offset)
              .catchError((Object _) => null);
          tvReserve = request;
          unawaited(request.then((candidate) {
            if (!waiting() || candidate == null || renewals >= 2) return;
            final stamp = _probeResults[candidate.key]?.sampledAt;
            if (stamp == null) return;
            final expires = stamp.add(CinemaMediaProbeResult.startupLifetime);
            final left = expires.difference(monotonic.clock.now());
            if (left > CinemaMediaProbeResult.startupLifetime) return;
            renewal = Timer(left + const Duration(milliseconds: 2), () {
              if (!waiting()) return;
              renewals++;
              debugPrint('NAKU-TV startup reserveRenewal=$renewals');
              prepareReserve();
            });
          }));
        }
        unawaited(skip.future.then((_) => renewal?.cancel()));
        prepareReserve();
      }
      // The same transient error may arrive either side of the handoff.
      // Retry only once, never on logout, denial, or an incompatible file.
      bool retryTransient() {
        if (lookup.cloudBusy || lookup.tvCloudSelection != null ||
            skip.isCompleted || !lookup.cloudErrors.contains('Mac mini') ||
            lookup.cloudErrors.any((name) => name != 'Mac mini') ||
            !_isCurrent(generation) || !identical(lookup, _originalLookup)) {
          return false;
        }
        final standby = explicit4K && _miniClient.switchToCloudStandby();
        if (standby) {
          lookup.attachTVCloud(_miniClient.cloud(widget.store.extras['miniPlaybackMode']));
        } else {
          lookup.refreshCloud(explicit: true);
        }
        debugPrint('NAKU-TV Mini retry standby=$standby');
        return true;
      }
      final retried = retryTransient();
      final initialWait = explicit4K
          ? const Duration(seconds: 16)
          : const Duration(milliseconds: 4500);
      var remote = await lookup.firstTVCloud(
        skip: skip.future,
        budget: initialWait,
        busyGrace: waitForMini
            ? MiniCloudClient.searchBudget - initialWait
            : const Duration(milliseconds: 6500),
      );
      if (!_isCurrent(generation)) return;
      // One aggregate deadline. A late network failure must not turn into
      // two full-length waits before we use the already measured HD route.
      final remaining = MiniCloudClient.searchBudget - wait.elapsed;
      if (waitForMini && remote == null && !retried &&
          remaining > Duration.zero && retryTransient()) {
        setState(() => _phase = '正在重新匹配原画');
        remote = await lookup.firstTVCloud(
          skip: skip.future,
          budget: remaining < initialWait ? remaining : initialWait,
          busyGrace: remaining > initialWait ? remaining - initialWait : Duration.zero,
        );
        if (!_isCurrent(generation)) return;
      }
      final skipped = skip.isCompleted;
      debugPrint('NAKU-TV Mini drive waitMs=${wait.elapsedMilliseconds} '
          'requested=$explicit4K skipped=$skipped '
          'available=${remote?.matches.editions.length ?? 0} '
          'busy=${lookup.cloudBusy} errors=${lookup.cloudErrors.length} '
          'handoff=$detailHandoff '
          'rank=${remote?.edition.online?.miniRank}');
      _skipTVCloud();
      if (!skipped && remote != null && _miniEnabled) {
        requestedOriginal = remote;
        _selectionOriginals = remote.matches;
        _tvAutoCloud = true;
      } else {
        if (!skipped && explicit4K) requestedOriginal = _tvOnlineUhd(anchor);
        if (requestedOriginal == null) {
          cloudMiss = true;
          _qualityMode = CinemaPlaybackQuality.fullHD;
          setState(() => _phase = '正在检测同集可用线路');
        }
      }
    }
    // A saved 4K preference is scoped to the episode, never to the expired
    // catalogue URL or to a torrent hash left by a previous version.
    final wantsQuark = _quarkPlaybackOnly &&
        widget.offlinePaths == null &&
        (onlyOriginal ||
            supplied != null ||
            stayOriginal ||
            !_manualRouteSelection &&
                _qualityMode == CinemaPlaybackQuality.ultraHD);
    if (wantsQuark && requestedOriginal?.edition.online?.supplemental != true) {
      lookup?.ensureCloudSearch();
    }
    final restoreOriginal =
        NakuDevice.isTV &&
        initial &&
        requestedOriginal == null &&
        !_manualRouteSelection &&
        _qualityMode == CinemaPlaybackQuality.ultraHD &&
        offset > 0 &&
        widget.offlinePaths == null &&
        anchor.source.kind == CinemaSourceKind.maccms &&
        cinemaResumesOriginal(
          anchor.title,
          widget.resumeHistory,
          anchor.routeIndex,
          anchor.episodeIndex,
        );
    _resumeOriginalHash = restoreOriginal
        ? widget.resumeHistory?.title.originalReference?.hash ?? ''
        : '';
    _uhdAnchor =
        _mixedUhd &&
            !_manualRouteSelection &&
            widget.offlinePaths == null &&
            (anchor.source.kind == CinemaSourceKind.maccms || onlyOriginal) &&
            anchor.source.id != cinemaNASSource.id &&
            (requestedOriginal != null ||
                stayOriginal ||
                _qualityMode == CinemaPlaybackQuality.ultraHD)
        ? anchor
        : null;
    if (_uhdAnchor != null) {
      if (!_quarkPlaybackOnly &&
          initial &&
          !restoreOriginal &&
          requestedOriginal == null &&
          _qualityMode == CinemaPlaybackQuality.ultraHD) {
        lookup?.uhdRoutes.add(anchor.key);
      }
      _discovering ??= _discoverRoutes();
    }
    if (onlyOriginal &&
        _qualityMode == null &&
        requestedOriginal == null &&
        !stayOriginal &&
        automaticSelection) {
      _discovering ??= _discoverRoutes();
      final ordinary = await _fastestOrdinary(anchor, generation, offset);
      if (!_isCurrent(generation)) return;
      if (ordinary != null) {
        await _playEpisode(
          ordinary.routeIndex,
          ordinary.episodeIndex,
          title: ordinary.title,
          source: ordinary.source,
          resumeAt: offset,
          initial: initial,
          continuingLoad: true,
          playWhenReady: playWhenReady,
        );
        return;
      }
    }
    if (restoreOriginal && lookup != null && !lookup.playbackDone) {
      // A history route describes the ordinary catalogue entry. Give the
      // real index a head start before adding unverified online alternatives.
      setState(() => _phase = '正在恢复原画');
      final watch = Stopwatch()..start();
      if (_resumeOriginalHash.isNotEmpty) {
        await lookup.nextAvailable(
          (matches) => matches?.editions
              .where((e) => e.hash == _resumeOriginalHash)
              .firstOrNull,
          playback: true,
          budget: const Duration(milliseconds: 1600),
        );
        if (!_isCurrent(generation)) return;
      }
      await lookup.nextAvailable(
        _chooseOriginal,
        playback: true,
        budget: const Duration(seconds: 5) - watch.elapsed,
      );
      if (!_isCurrent(generation)) return;
    }
    if (restoreOriginal && _resumeOriginalHash.isEmpty) {
      lookup?.uhdRoutes.add(anchor.key);
    }
    final wantsOriginal =
        !cloudMiss && widget.offlinePaths == null &&
        (wantsQuark ||
            requestedOriginal != null ||
            _uhdAnchor != null && _playableOriginals != null ||
            stayOriginal ||
            onlyOriginal &&
                (!NakuDevice.isTV ||
                    _qualityMode == CinemaPlaybackQuality.ultraHD));
    if (wantsOriginal &&
        lookup != null &&
        !restoreOriginal &&
        requestedOriginal == null &&
        !lookup.playbackDone) {
      if (wantsQuark) {
        setState(() => _phase = '正在匹配夸克原画');
        await lookup.firstQuark(_chooseOriginal);
      } else {
        if (_nextOriginal() == null) setState(() => _phase = '正在匹配原画');
        await lookup.preferHigherOriginal(_chooseOriginal);
      }
    }
    if (wantsOriginal &&
        !_pinnedOriginalVersion &&
        lookup != null &&
        !lookup.done &&
        !_mixedUhd &&
        _nextOriginal()?.edition.chineseSubtitles != true &&
        requestedOriginal?.edition.chineseSubtitles != true) {
      await lookup.waitForChinese(budget: const Duration(milliseconds: 800));
    }
    if (!_isCurrent(generation)) return;
    final original = wantsOriginal
        ? (_tvAutoCloud ? requestedOriginal : null) ??
              (widget.manualRouteSelection && requestedOriginal?.edition.transport == OriginalTransport.cloud
              ? requestedOriginal : null) ??
              (_pinnedOriginalVersion ? repeatOriginal : null) ??
              _nextOriginal() ??
              requestedOriginal
        : null;
    final quarkMiss = wantsQuark && original == null;
    if ((wantsQuark || restoreOriginal) && original == null) {
      _qualityMode = CinemaPlaybackQuality.fullHD;
      _uhdAnchor = null;
      if (quarkMiss) {
        _manualRouteSelection = false;
        _automaticProbePending = false;
        setState(() => _phase = '正在查找同集 1080p 线路');
      }
    }
    // A validated VOD resume must not launch an entire provider search at
    // the same time as the first frame. Failure and the source picker both
    // request discovery on demand. Never bypass show or original matching.
    final recent = _tvRecentHD;
    if (NakuDevice.isTV && initial && automaticSelection && original == null &&
        !onlyOriginal && !compareShow && _showPlaylist == null &&
        _qualityMode != CinemaPlaybackQuality.ultraHD &&
        !_preferences.privateMode && _ordinaryNetworkScoped &&
        recent != null && recent.covers(anchor, network: _mediaNetwork.revision,
            offset: offset, speed: _rate, now: DateTime.now())) {
      final sample = recent.measured;
      if (_canReuseMeasurement(sample)) _probeResults[anchor.key] = sample!;
      _forgetTVResume();
      debugPrint('NAKU-TV resume selected=1080 decision=direct-rendered');
      await _playEpisode(
        anchor.routeIndex, anchor.episodeIndex,
        title: anchor.title, source: anchor.source, resumeAt: offset,
        initial: true, continuingLoad: true, playWhenReady: playWhenReady,
      );
      return;
    }
    final startup = widget.tvStartup;
    if (startup != null && !NakuDevice.isTV && initial && _raceFullHD && automaticSelection &&
        original == null && !onlyOriginal && !compareShow && _showPlaylist == null &&
        _qualityMode == CinemaPlaybackQuality.fullHD && !_preferences.privateMode &&
        _ordinaryNetworkScoped && startup.matches(anchor, offset, widget.store.sources)) {
      final matches = _catalogue.matching(anchor);
      final ready = startup.measurements(matches, offset);
      final winner = cinemaFastestFullHD(matches, ready, playbackRate: _rate,
          supported: (r) => _canReuseMeasurement(r) &&
              cinemaSustainableStartup(r, playbackRate: _rate));
      final sample = ready[winner?.key];
      debugPrint('NAKU-TV startup prepared=${ready.length} '
          'ageMs=${startup.elapsed.inMilliseconds} full=${sample?.exactFullHD == true}');
      if (_compareAndroidRoutes) {
        // A focus preheat is capped. Seed the race with all finished reads
        // without allowing its three speculative requests to lock the route.
        _probeResults.addAll(ready);
      } else if (winner != null && sample != null && sample.exactFullHD &&
          _canReuseMeasurement(sample) &&
          cinemaSustainableStartup(sample, playbackRate: _rate, television: true)) {
        _probeResults.addAll(ready);
        debugPrint('NAKU-TV startup selected=1920x1080 decision=prepared');
        await _playEpisode(
          winner.routeIndex, winner.episodeIndex, title: winner.title, source: winner.source,
          resumeAt: offset, initial: true, continuingLoad: true, playWhenReady: playWhenReady,
        );
        return;
      }
    }
    if (original == null) _discovering ??= _discoverRoutes();
    if (stayOriginal && original == null) _manualRouteSelection = false;
    if (onlyOriginal && original == null) {
      // No local edition for this episode. Only real catalogue routes are
      // playable here; the subject URL is an identity for the library.
      Future<CinemaPlaybackCandidate?> ordinary() => _catalogue.firstMatching(
        anchor,
        accept: (c) => c.source.id != originalCatalogSource.id && !_rejectedTVRoute(c),
        isCurrent: () => _isCurrent(generation),
      );
      var next =
          await _bestRegularRoute(anchor, generation, offset) ??
          await ordinary();
      if (next == null && _isCurrent(generation)) {
        await _discovering;
        if (_isCurrent(generation)) next = await ordinary();
      }
      if (!_isCurrent(generation)) return;
      if (next != null) {
        _manualRouteSelection = false;
        await _playEpisode(
          next.routeIndex,
          next.episodeIndex,
          title: next.title,
          source: next.source,
          resumeAt: offset,
          initial: initial,
          continuingLoad: true,
          playWhenReady: playWhenReady,
        );
        return;
      }
      _releasePlayback();
      setState(() {
        _routeIndex = anchor.routeIndex;
        _episodeIndex = anchor.episodeIndex;
        _loading = false;
        _error = NakuDevice.isTV && !wantsOriginal
            ? '未找到同集常规线路，请重试或手动选择片源。'
            : '这一集暂未匹配到原画，可在播放线路中选择其他片源。';
      });
      return;
    }
    var selected = anchor;
    final compareRegular = measured == null || compareShow ||
        (_compareAndroidRoutes && raceOrdinary);
    if ((automaticSelection || quarkMiss) &&
        original == null &&
        _qualityMode == CinemaPlaybackQuality.fullHD &&
        compareRegular) {
      var best = await (tvReserve ?? _bestRegularRoute(anchor, generation, offset));
      if (!_isCurrent(generation)) return;
      if (tvReserve != null) {
        final result = _probeResults[best?.key];
        final changed = await _refreshOrdinaryNetwork(generation, force: false);
        if (!_isCurrent(generation)) return;
        if (changed || result != null && !result.freshForStartup(monotonic.clock.now()) ||
            best != null && cinemaSavedAddressExpired(best.episode.url, DateTime.now())) {
          best = await _bestRegularRoute(anchor, generation, offset);
          if (!_isCurrent(generation)) return;
        }
      }
      // A failed short range can still play. A rejected playlist or a
      // decoder-incompatible stream must not be blindly opened on expiry.
      if (best == null && _rejectedTVRoute(anchor)) {
        _releasePlayback();
        setState(() {
          _loading = false;
          _error = '暂未找到同集可播放的常规线路，请重试或手动选择片源。';
        });
        return;
      }
      selected = best ?? anchor;
    }
    if (automaticSelection &&
        original == null &&
        _qualityMode == null &&
        compareRegular) {
      selected =
          (raceOrdinary
              ? await _fastestOrdinary(anchor, generation, offset)
              : null) ??
          await _catalogue.firstMatching(
            anchor,
            accept: (candidate) =>
                candidate.source.id != originalCatalogSource.id,
            isCurrent: () => _isCurrent(generation),
          ) ??
          anchor;
    }
    if (!_isCurrent(generation)) return;
    // A calendar or a duration probe may identify a different edit during the race.
    if ((automaticSelection || quarkMiss) &&
        original == null &&
        _showPlaylist?.section == CinemaShowSection.main &&
        selected.showEpisode.section != CinemaShowSection.main) {
      final replacement = _showPlaylist!.mainReplacement(_showChoices(anchor));
      if (replacement == null) {
        _releasePlayback();
        setState(() {
          _loading = false;
          _error = '本期正片暂无匹配线路';
        });
        return;
      }
      selected =
          await _bestRegularRoute(replacement.candidate, generation, offset) ??
          replacement.candidate;
      if (!_isCurrent(generation)) return;
    }
    await _playEpisode(
      selected.routeIndex,
      selected.episodeIndex,
      title: selected.title,
      source: selected.source,
      resumeAt: offset,
      initial: initial,
      original: original,
      continuingLoad: true,
      playWhenReady: playWhenReady,
    );
  }

  Future<CinemaPlaybackCandidate?> _fastestOrdinary(
    CinemaPlaybackCandidate anchor,
    int generation,
    int position,
  ) async {
    if ((anchor.source.kind != CinemaSourceKind.maccms &&
            anchor.source.id != originalCatalogSource.id) ||
        !_isCurrent(generation)) {
      return null;
    }
    if (_raceFullHD) return _bestRegularRoute(anchor, generation, position);
    List<CinemaPlaybackCandidate> regular() => _catalogue
        .matching(anchor)
        .where((c) => c.source.id != originalCatalogSource.id)
        .toList();
    var known = regular();
    if (known.length < 2 &&
        _discovering != null &&
        (anchor.source.id == originalCatalogSource.id ||
            _catalogue.unread.isNotEmpty)) {
      await _discovering!.timeout(
        const Duration(milliseconds: 350),
        onTimeout: () {},
      );
      if (!_isCurrent(generation)) return null;
      known = regular();
    }
    final targets = CinemaRouteProbeBatch.plan(known, limit: known.length);
    if (targets.length < 2) {
      return targets.firstOrNull?.candidates.firstOrNull ?? known.firstOrNull;
    }
    final represented = <String>{};
    final primary = <CinemaRouteProbeTarget>[],
        alternatives = <CinemaRouteProbeTarget>[];
    for (final target in targets) {
      (represented.add(target.candidates.first.source.id)
              ? primary
              : alternatives)
          .add(target);
    }
    setState(() => _phase = '正在比较同集片源');
    final token = _routeProbeToken = CancelToken();
    try {
      final samples = await CinemaRouteProbeBatch(_mediaProbe).run(
        [...primary, ...alternatives],
        cancel: token,
        concurrency: 4,
        budget: const Duration(milliseconds: 1500),
        probeTimeout: const Duration(milliseconds: 1400),
      );
      if (!_isCurrent(generation) || token.isCancelled) return null;
      final best = _bestSourcePriority(
        samples.where((sample) => _canReuseMeasurement(sample.result)),
      );
      if (best != null && best.result.hlsFallbackSource != null) {
        _probeResults[best.candidate.key] = best.result;
      }
      return best?.candidate;
    } finally {
      if (identical(_routeProbeToken, token)) _routeProbeToken = null;
    }
  }

  Future<void> _togglePip() async {
    if (Platform.isAndroid) {
      setState(() => _androidPip = true);
      final entered = await PipUtils.enterAndroidPIPWindow(
        width: _playback?.width ?? 16,
        height: _playback?.height ?? 9,
      );
      if (mounted) setState(() => _androidPip = entered);
      return;
    }
    if (_pipChanging || (_fullscreenChanging && !_pip)) return;
    _pipChanging = true;
    final transition = Completer<void>();
    _pipTransition = transition;
    var changedWindow = false;
    try {
      if (!_pip) {
        if (await DesktopFullscreen.isFullScreen()) {
          await _setFullscreen(false);
        }
        _windowBounds = await windowManager.getBounds();
        _windowWasOnTop = await windowManager.isAlwaysOnTop();
        changedWindow = true;
        await windowManager.setMinimumSize(const Size(320, 180));
        await PipUtils.enterDesktopPIPWindow(
          width: _playback?.width ?? 16,
          height: _playback?.height ?? 9,
        );
        if (!mounted || _closing) {
          await _restoreWindow();
        } else {
          setState(() => _pip = true);
        }
      } else {
        await _restoreWindow();
        if (mounted) setState(() => _pip = false);
      }
    } catch (_) {
      if (changedWindow) {
        // A failed size/aspect request must not strand a normal-looking player
        // at the floating level with _pip still false.
        await _restoreWindow();
        if (mounted) setState(() => _pip = false);
      }
      if (mounted) {
        KazumiDialog.showToast(context: context, message: '暂时无法切换画中画');
      }
    } finally {
      _pipChanging = false;
      if (!transition.isCompleted) transition.complete();
      if (identical(_pipTransition, transition)) _pipTransition = null;
    }
  }

  Future<void> _restoreWindow() async {
    await windowManager.setAlwaysOnTop(_windowWasOnTop);
    await windowManager.setAspectRatio(0);
    final bounds = _windowBounds;
    if (bounds != null) {
      await restoreDesktopWindowBounds(bounds);
    } else {
      await windowManager.setMinimumSize(const Size(800, 600));
    }
  }

  Future<void> _applyShader(
    SuperResolutionMode mode, {
    bool save = true,
  }) async {
    final playback = _playback;
    if (playback == null || !playback.ready) return;
    final active = _selection;
    if (playback.androidNativeHls && mode == SuperResolutionMode.off) return;
    if (playback.androidNativeHls && active != null) {
      _mobileMpvSelection = active.key;
      setState(() => _superResolution = mode);
      await _playEpisode(
        active.routeIndex,
        active.episodeIndex,
        title: active.title,
        source: active.source,
        resumeAt: playback.position.inSeconds,
        automatic: true,
        playWhenReady: playback.player.state.playing,
      );
      return;
    }
    try {
      final native = playback.player.platform;
      if (native is! NativePlayer) throw StateError('Native player required');
      if (mode != SuperResolutionMode.off) {
        await (_shaderReady ??= _shaders.copyShadersToExternalDirectory());
      }
      if (!mounted || !identical(playback, _playback)) return;
      if (mode == SuperResolutionMode.off) {
        await native.command(['change-list', 'glsl-shaders', 'clr', '']);
      } else {
        final files = mode == SuperResolutionMode.efficiency
            ? mpvAnime4KShadersLite
            : mpvAnime4KShaders;
        for (final name in files) {
          if (!File('${_shaders.shadersDirectory.path}/$name').existsSync()) {
            throw StateError('Shader missing');
          }
        }
        await native.command([
          'change-list',
          'glsl-shaders',
          'set',
          buildShadersAbsolutePath(_shaders.shadersDirectory.path, files),
        ]);
      }
      if (mounted && identical(playback, _playback) && save) {
        setState(() => _superResolution = mode);
      }
    } catch (_) {
      if (mounted && identical(playback, _playback)) {
        setState(() => _superResolution = SuperResolutionMode.off);
        KazumiDialog.showToast(
          context: context,
          message: '当前渲染器无法启用超分辨率，已保留原始画面。',
        );
      }
    }
  }

  CinemaRoute? get _route =>
      _title.routes.isEmpty ? null : _title.routes[_routeIndex];
  CinemaEpisode? get _episode =>
      _requiresEpisodeSelection || _route == null || _route!.episodes.isEmpty
      ? null
      : _route!.episodes[_episodeIndex];
  CinemaPlaybackCandidate? _adjacentEpisode(int step) {
    final current = _selection;
    if (_requiresEpisodeSelection || current == null) return null;
    final playlist = _playOrder;
    if (playlist != null) return playlist.step(step)?.current;
    if (cinemaHasMovieVersions(_title, _routeIndex)) return null;
    CinemaPlaybackCandidate at(CinemaPlaybackCandidate source, int index) =>
        CinemaPlaybackCandidate(
          title: source.title,
          source: source.source,
          routeIndex: source.routeIndex,
          episodeIndex: index,
        );
    final local = current.episodeIndex + step;
    final next = local >= 0 && local < current.route.episodes.length
        ? at(current, local)
        : null;
    if (!_compareMacRoutes ||
        !_autoBestRoute ||
        _manualRouteSelection ||
        (_original != null && !_quarkPlaybackOnly) ||
        widget.offlinePaths != null) {
      return next;
    }
    final position = cinemaPlaybackEpisodeCoordinate(
      current.title,
      current.episode,
    );
    if (position.episode == null) return next;
    final target = position.episode! + step;
    if (target < 1 ||
        (next != null &&
            cinemaPlaybackEpisodeCoordinate(next.title, next.episode).episode ==
                target)) {
      return next;
    }
    // A fast route can contain a single episode. Navigate using another
    // matched listing of this same season, then measure the requested episode.
    for (final sibling in _catalogue.matching(current)) {
      if (sibling.source.id == originalCatalogSource.id) continue;
      final index = sibling.route.episodes.indexWhere((item) {
        final coord = cinemaPlaybackEpisodeCoordinate(sibling.title, item);
        return coord.episode == target &&
            (coord.season == null ||
                position.season == null ||
                coord.season == position.season);
      });
      if (index >= 0) return at(sibling, index);
    }
    return next;
  }

  bool get _hasNext => _adjacentEpisode(1) != null;

  final _updatePlaybackLease = NakuPlaybackUpdateLease();

  @override
  void initState() {
    super.initState();
    _fullscreen = NakuDevice.isTV;
    if (Platform.isMacOS) {
      CinemaCatalogWork.instance.enter(this);
      MacOSSystemProxy.changes.addListener(_retryOriginalOnNetworkChange);
    }
    if (Platform.isAndroid) {
      unawaited(
        PipUtils.setAndroidPIPInPlayerPage(true, supportsDanmaku: false),
      );
      const MethodChannel('com.predidit.kazumi/pip').setMethodCallHandler((
        call,
      ) async {
        if (!mounted) return;
        if (call.method == 'onModeChanged') {
          setState(
            () =>
                _androidPip = (call.arguments as Map?)?['isInPipMode'] == true,
          );
        }
        if (call.method == 'onAction') {
          final action = (call.arguments as Map?)?['action'];
          if (action == 'play_pause') await _togglePlayback();
          if (action == 'forward') _seekBy(10);
        }
      });
    }
    if (NakuDevice.isTV) {
      FocusManager.instance.addEarlyKeyEventHandler(_tvRemoteKey);
      var previewing = false;
      _tvTimeline.addListener(() {
        if (previewing == _tvTimeline.active) return;
        previewing = _tvTimeline.active;
        if (previewing) _cancelTVBackground('正在预览播放进度', reset: true);
        _scheduleTVControlsHide();
      });
      _scheduleTVControlsHide();
    }
    unawaited(_updatePlaybackLease.start());
    unawaited(_resolveNASRatingIdentity());
    _rate = _preferences.rate;
    _volume = _preferences.initialVolume;
    _audibleVolume = _preferences.volume > 0 ? _preferences.volume : 100;
    _superResolution = _preferences.superResolution;
    _reverseEpisodes = widget.store.extras['reverseEpisodes'] == true;
    _manualRouteSelection = widget.manualRouteSelection;
    // Resume and downloaded media can bypass the online route race.
    if (cinemaVarietyCategory(widget.title.category) || widget.showPlaylist != null) {
      CinemaProgramme.instance.restore(widget.title);
      _programmeRevision = CinemaShowCalendar.of(widget.title)?.revision ?? 0;
      _programmeUpdates = CinemaShowCalendar.updates.listen((calendar) {
        if (!mounted || _closing || _programmeRevision == calendar.revision ||
            !identical(calendar, CinemaShowCalendar.of(_title)) &&
                !identical(calendar, CinemaShowCalendar.of(widget.title))) {
          return;
        }
        // A calendar or a duration may arrive after the first frame. Refresh
        // the header and any open picker together, without reopening media.
        setState(() => _programmeRevision = calendar.revision);
      });
    }
    _autoBestRoute =
        _source.id != cinemaNASSource.id &&
        !_manualRouteSelection &&
        (widget.autoSelectBestRoute ??
            (NakuDevice.isTV || widget.store.extras['autoBestRoute'] != false));
    _automaticProbePending = _autoBestRoute && widget.offlinePaths == null;
    final cachePrefs = widget.store.extras['mediaCache'];
    if (cachePrefs is Map) {
      unawaited(_cache.configure(CinemaCachePreferences.parse(cachePrefs)));
    }

    _cache.addListener(_pauseCachePreferencesChanged);
    if (Platform.isMacOS) {
      MacOSPlaybackPower.instance.addListener(_pauseCachePreferencesChanged);
      unawaited(MacOSPlaybackPower.instance.initialize());
    }
    DesktopExitTasks.instance.register(this, _saveBeforeApplicationExit);
    _windowControls.register(this, _windowVisibilityChanged);
    _bindTogether();
    unawaited(_together.initialize());
    WidgetsBinding.instance.addObserver(this);
    if (!Platform.isAndroid && !Platform.isIOS) windowManager.addListener(this);
    if (!Platform.isAndroid && !Platform.isIOS && !NakuDevice.isTV) {
      unawaited(
        DesktopFullscreen.isFullScreen().then((value) {
          if (mounted && !_closing) setState(() => _fullscreen = value);
        }),
      );
    }
    if (widget.title.routes.isEmpty) {
      _loading = false;
      _error = '这个片源没有返回可播放的线路，请返回并更换片源。';
      return;
    }
    _routeIndex = widget.routeIndex.clamp(0, widget.title.routes.length - 1);
    final episodes = _route!.episodes;
    _episodeIndex = episodes.isEmpty
        ? 0
        : widget.episodeIndex.clamp(0, episodes.length - 1);
    _historyTimer = Timer.periodic(
      Duration(seconds: NakuDevice.isTV ? 15 : 8),
      (_) {
        unawaited(_persistProgress());
      },
    );
    if (NakuDevice.isTV && widget.tvStartup != null) {
      // The main surface is created later by _playEpisode. Start the
      // network check without waiting for a full poster-to-player frame.
      scheduleMicrotask(() {
        if (mounted) unawaited(_startInitialPlayback());
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_startInitialPlayback());
        }
      });
    }
  }

  bool _isCurrent(int generation) =>
      mounted && !_closing && generation == _generation;

  Future<void> _persistProgress([_CinemaPlayback? playback]) async {
    final current = playback ?? _playback;
    if (current == null || current.transferred || !current.ready || !current.firstFrameRendered) return;
    _lastPlaybackProgress = (
      titleKey: current.title.key,
      routeIndex: current.routeIndex,
      episodeIndex: current.episodeIndex,
      positionSeconds: current.completed ? 0 : current.position.inSeconds,
    );
    if (_preferences.privateMode) return;
    final progress = (
      position: current.position.inSeconds,
      duration: current.duration.inSeconds,
      completed: current.completed,
    );
    final revision = current.preferenceRevision;
    if (current.persistedProgress == progress &&
        current.persistedPreferenceRevision == revision) {
      return;
    }
    try {
      await widget.store.recordProgress(
        title: current.title,
        variants: _catalogue.variants,
        routeIndex: current.routeIndex,
        episodeIndex: current.episodeIndex,
        positionSeconds: progress.position,
        durationSeconds: progress.duration,
        playbackPreferences: current.playbackPreferences,
        playedOriginal: current.playedOriginal,
        contentAnchor: current.cacheSession?.playbackCut?.anchorAt(current.position),
      );
      current.persistedProgress = progress;
      current.persistedPreferenceRevision = revision;
      if (mounted && _historyError != null) {
        setState(() => _historyError = null);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _historyError = '本次进度未保存，请检查可用磁盘空间。');
      }
    }
  }

  Future<void> _playEpisode(
    int routeIndex,
    int episodeIndex, {
    int? resumeAt,
    CinemaTitle? title,
    CinemaSource? source,
    bool automatic = false,
    bool initial = false,
    bool continuingLoad = false,
    bool? playWhenReady,
    String? selectionNotice,
    OriginalSelection? original,
    BiliPlaybackQuality? biliQuality,
    PreparedOriginal? preparedOriginal,
    _MiniSeekBackup? miniSeekBackup,
  }) async {
    if (!automatic && !initial && !continuingLoad) {
      _skipTVCloud();
      _tvAutoCloud = false;
      _tvOnlineBackup = null;
    }
    final requested = title ?? _title;
    final matching = original?.matches ?? _originalLookup?.playbackMatches;
    final label = requested.routes
        .elementAtOrNull(routeIndex)
        ?.episodes
        .elementAtOrNull(episodeIndex)
        ?.name;
    var selectedTitle = originalLibraryTitle(
      requested,
      label != null && matching?.acceptsEpisode(label) == true
          ? matching
          : null,
      edition: original?.edition,
      identity: _title,
      keepEdition: widget.offlinePaths != null,
    );
    final selectedSource = source ?? _source;
    _ordinaryNetworkRetry?.cancel();
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _pendingPlayIntent =
        playWhenReady ??
        (automatic
            ? _pendingPlayIntent
            : NakuDevice.isTV && initial
            ? true
            : _preferences.autoPlay);
    if (_closing || selectedTitle.routes.isEmpty) {
      await preparedOriginal?.stream.close();
      return;
    }
    _recoveryProbe?.cancel('播放选择已变化');
    widget.tvStartup?.cancel();
    widget.probeHandoff?.cancel();
    _standby = null;
    if (miniSeekBackup != null && identical(_originalLease, miniSeekBackup.stream)) {
      _originalLease = null; // retain the previous window until first frame
    }
    _closeOriginal(keepRace: preparedOriginal != null);
    _miniSeekBackup = miniSeekBackup;
    _originalLease = preparedOriginal?.stream;
    _original = original;
    if (!automatic || _quarkPlaybackOnly) {
      _cloudSelection = _macCloud(original?.edition) || original?.edition.online?.miniTicket != null;
      if (!automatic) _slowCloudMirrors.clear();
    }
    if (initial && widget.manualRouteSelection && original?.edition.transport == OriginalTransport.cloud) {
      _pinnedOriginalVersion = true;
    }
    if (original != null) {
      _automaticProbePending = false;
      _qualityMode = original.edition.online?.supplemental == true &&
              !cinemaQuarkSupplementUhd(original.edition)
          ? CinemaPlaybackQuality.fullHD : CinemaPlaybackQuality.ultraHD;
      _selectionOriginals = original.matches;
    } else {
      _pinnedOriginalVersion = false;
      // A manual move out of an original changes the recovery ladder too.
      // Keep the selected route pinned. The mode matters once auto resumes.
      if ((NakuDevice.isTV ||
              _quarkPlaybackOnly && _qualityMode == CinemaPlaybackQuality.ultraHD) &&
          selectedSource.kind == CinemaSourceKind.maccms &&
          widget.offlinePaths == null) {
        _qualityMode = CinemaPlaybackQuality.fullHD;
        if (_quarkPlaybackOnly) _uhdAnchor = null;
      }
    }
    _preparePlayerEntrance(
      selectionChanged: !automatic && !initial && !continuingLoad,
    );
    final route = selectedTitle.routes[routeIndex];
    final offset =
        resumeAt ??
        _positionForEpisode(routeIndex, episodeIndex, title: selectedTitle);
    final watch = Stopwatch()..start();
    if (!automatic && !initial && !continuingLoad) {
      _automaticProbePending = false;
    }
    _cancelTVBackground('播放选择已变化', reset: true);
    _tvCurrentProbePending = false;
    _cancelRouteProbe();
    _tvHlsPolicies.clear();
    _warmTimer?.cancel();
    for (final token in _probeTokens) {
      token.cancel('播放选择已变化');
    }
    _probeTokens.clear();
    final old = _playback;
    _biliQuality = null;
    _stopEntranceSound();
    final generation = ++_generation;
    _nasConnectionTimer?.cancel();
    _nasConnectionTimer = null;
    unawaited(_together.clearPlaybackMedia(_syncOwner));
    _resolver.cancel();
    _loadTimer?.cancel();
    _playback = null;
    if (old != null) {
      old.subtitles?.close();
      _volume = old.player.state.volume;
      unawaited(_persistProgress(old));
      _retirePlayer(old);
    }
    setState(() {
      _title = selectedTitle;
      _source = selectedSource;
      _routeIndex = routeIndex;
      _episodeIndex = route.episodes.isEmpty ? 0 : episodeIndex;
      _requiresEpisodeSelection = false;
      _loading = true;
      _error = null;
      _playbackNotice = null;
      _probeStatus = selectionNotice;
      _phase =
          selectionNotice ??
          (automatic
              ? '自动换源 · ${selectedSource.name} / ${route.name}'
              : '正在连接片源');
    });
    if (_cinemaPageScroll.hasClients) _cinemaPageScroll.jumpTo(0);
    if (route.episodes.isEmpty) {
      _fail(generation, '这条线路没有集数，请选择另一条线路。');
      return;
    }
    final episode = route.episodes[episodeIndex];
    final selection = CinemaPlaybackCandidate(
      title: selectedTitle,
      source: selectedSource,
      routeIndex: routeIndex,
      episodeIndex: episodeIndex,
    );
    if (_tvHlsSelectionKey != selection.key) {
      _tvHlsRejected.clear();
      _tvHlsCodecRejected.clear();
      _tvHlsDowngrades = 0;
      _tvHlsUpgradeProbes = 0;
      _tvHlsSelectionKey = selection.key;
      _tvHlsPreferred = null;
    }
    _tvHlsLastVariant = null;
    _tvDeferredFailure = null;
    _tvControlsTimer?.cancel();
    _tvTimeline.cancel();
    _tvQuickSeek.value = null;
    _tvInfoVisible = false;
    if (!automatic) {
      _regularHDPromoted = false;
      _recovery.reset();
      _attempts = CinemaFailoverAttempts();
      _detailAttempts.clear();
      _requireMeasuredFullHD = false;
      _castOriginalFallbackKey = initial &&
              widget.castHandoff &&
              NakuDevice.isTV &&
              widget.source.id == originalCatalogSource.id &&
              original == null
          ? _castSelection.key
          : null;
      _failoverAnchor = selection;
    }
    if (original == null) _attempts.claim(selection);
    unawaited(_together.prepareMedia(_syncOwner, selectedTitle, episode));
    // Retain the intended position even if this route fails before becoming
    // ready. A subsequent route change can still continue the same episode.
    _lastPlaybackProgress = (
      titleKey: selectedTitle.key,
      routeIndex: routeIndex,
      episodeIndex: episodeIndex,
      positionSeconds: offset,
    );

    // Count setup, including URL resolution and cache setup, in the startup budget.
    final showDeadline =
        original == null && _hasShowAlternative(selection, verified: true);
    if (showDeadline) {
      _loadTimer = Timer(const Duration(seconds: 12), () {
        if (_isCurrent(generation) && _playback?.ready != true) {
          _fail(
            generation,
            '视频连接超时，请重试或更换线路。',
            failure: CinemaPlaybackFailure.transientNetwork,
          );
        }
      });
    }
    CinemaNASPlaybackSession? pendingNAS;
    try {
      if (Platform.isMacOS &&
          widget.createPlayer == null &&
          widget.offlinePaths == null &&
          !isNASMediaReference(episode.url)) {
        await MacOSSystemProxy.initialize();
        if (!_isCurrent(generation)) return;
      }
      final localFile = widget.offlinePaths?[episode.url];
      if (widget.offlinePaths != null &&
          (localFile == null || !await File(localFile).exists())) {
        throw const FormatException('本地视频不存在，请重新下载');
      }
      if (localFile != null && route.name == '原画') {
        selectedTitle = await cinemaSavedOriginalTitle(
          selectedTitle,
          localFile,
        );
        if (!_isCurrent(generation)) return;
        _title = selectedTitle;
      }
      var mediaUrl = localFile == null
          ? episode.url
          : File(localFile).uri.toString();
      var mediaFormat = VideoSourceFormat.auto;
      Map<String, String> mediaHeaders = const {};
      final nas = localFile == null && isNASMediaReference(episode.url);
      final publicVideo = selectedTitle.isDirectMedia &&
          isCinemaPublicVideo(episode.url);
      final routingPolicy = _ordinaryDirect && original == null && !nas &&
          !publicVideo
          ? CinemaMediaRoutingPolicy.directOnly
          : CinemaMediaRoutingPolicy.configured;
      if (original != null) {
        var request = original;
        final count =
            _playableOriginals?.editions.length ??
            original.matches.editions.length;
        final attempt =
            _triedOriginals.length +
            (_triedOriginals.contains(original.edition.hash) ? 0 : 1);
        setState(
          () => _phase = request.edition.online?.supplemental == true
              ? '正在连接夸克 · ${request.edition.online!.resolution}'
              : attempt > 1
              ? '正在尝试原画 $attempt/$count · ${request.edition.label}'
              : '正在连接原画 · ${request.edition.label}',
        );
        if (_cloudSelection) _discovering ??= _discoverRoutes();
        var ready = preparedOriginal;
        if (ready == null) {
          if (NakuDevice.isTV) {
            await CinemaTVMediaEnvironment.instance.refresh();
          }
          if (!_isCurrent(generation)) return;
          final matches = _playableOriginals ?? request.matches;
          if (!_pinnedOriginalVersion) {
            final best = _chooseOriginal(matches);
            if (best == null) {
              throw const FormatException('本机没有匹配的原画解码格式');
            }
            request = best;
          }
          final race = _startOriginalRace(request, Duration(seconds:offset));
          ready = await _takePreparedOriginal(race, generation);
          if (!_isCurrent(generation)) {
            await ready?.stream.close();
            return;
          }
          if (ready == null) {
            throw race.lastFailure ?? const FormatException('原画版本未能连接');
          }
        }
        if (ready.selection.edition.hash != request.edition.hash) {
          _pinnedOriginalVersion = false;
        }
        request = ready.selection;
        if (_tvOnlineBackup != null && request.edition.online?.miniTicket != null) {
          _tvAutoCloud = true;
          _tvOnlineBackup = null;
          _cloudSelection = true;
          _selectionOriginals = request.matches;
        }
        final stream = ready.stream;
        _original = request;
        original = request;
        _originalStartup = (
          generation: generation,
          attempt: _originalAttempts[request.edition.hash] ?? 0,
          phase: OriginalStartupPhase.openingVideo,
          mini: stream.miniMode != null,
          transport: request.edition.transport,
        );
        _triedOriginals.add(request.edition.hash);
        selectedTitle = originalLibraryTitle(
          selectedTitle,
          request.matches,
          edition: request.edition,
        );
        _title = selectedTitle;
        _originalLease = stream;
        mediaUrl = stream.url.toString();
        mediaHeaders = stream.headers;
        if (request.edition.transport == OriginalTransport.hls)
          mediaFormat = VideoSourceFormat.hls;
        if (stream.miniMode != null) {
          if (stream.miniMode != 'direct') mediaFormat = VideoSourceFormat.hls;
          _probeStatus = switch (stream.miniMode) {
            'hd' => 'Mac mini · 1080p 转码',
            'hevc' => 'Mac mini · HEVC 转码',
            'remux' => 'Mac mini · 原画转封装',
            _ => 'Mac mini · 原画直送',
          };
        }
      } else if (nas) {
        _nasConnectionTimer = Timer.periodic(
          const Duration(seconds: 15),
          (_) => unawaited(_checkNASConnection()),
        );
        setState(() => _phase = '正在准备 NAS 播放流');
        if (NakuDevice.isTV) await CinemaTVMediaEnvironment.instance.refresh();
        if (!_isCurrent(generation)) return;
        if (_nasReference != episode.url || _nasOptions == null) {
          final options = await _nasPlayback.options(episode.url);
          if (!_isCurrent(generation)) return;
          setState(() {
            _nasOptions = options;
            _nasReference = episode.url;
            _tvNASRejectedProfiles.clear();
            _tvNASDowngrades = 0;
            _tvNASUpgradeProbes = 0;
            _tvNASHealthySince = null;
            _tvNASLastProgress = null;
            _tvNASQualityChanged = null;
            _nasResolution = NakuDevice.isTV
                ? nasOriginalFileProfile
                : options.defaultProfile;
            _nasAudio = null;
            _nasSubtitle = -1;
          });
        }
        if (NakuDevice.isTV && _nasResolution == null) {
          throw const FormatException('NAS 未提供这台电视可解码的播放档位。');
        }
        if (_nasResolution != nasOriginalFileProfile) {
          pendingNAS = NakuDevice.isTV
              ? await _startTVNAS(episode.url, generation)
              : await _nasPlayback.start(
                  episode.url,
                  resolution: _nasResolution,
                  audio: _nasAudio,
                  subtitle: _nasSubtitle,
                );
          if (!_isCurrent(generation)) return;
          if (pendingNAS == null) return;
          mediaUrl = pendingNAS.url;
          mediaHeaders = pendingNAS.headers;
          mediaFormat = VideoSourceFormat.hls;
          _nasAudio = pendingNAS.audio;
          _nasSubtitle = pendingNAS.subtitle;
        }
      }
      if (original == null &&
          localFile == null &&
          (!nas || _nasResolution == nasOriginalFileProfile)) {
        if (!cinemaUsesDirectMedia(selectedSource, route, episode)) {
          setState(() => _phase = '正在解析播放页面');
        }
        final quality = _biliQuality = publicVideo && (Platform.isMacOS || Platform.isAndroid)
            ? (biliQuality ?? BiliPlaybackQuality())
            : null;
        final resolved = await resolveCinemaMedia(
          biliQuality: quality,
          source: selectedSource,
          route: route,
          episode: episode,
          resolve: (url, legacy) => _resolver.resolve(
            url,
            useLegacyParser: legacy,
            offset: offset,
            timeout: const Duration(seconds: 25),
          ),
        );
        if (!_isCurrent(generation)) return;
        mediaUrl = resolved.url;
        mediaFormat = resolved.format;
        mediaHeaders = resolved.headers;
      }
      if (!_isCurrent(generation)) return;
      // Each selection owns a player. A late response from an old selection
      // cannot seek, stop, or reopen the player's newer selection.
      if (Platform.isAndroid) {
        // Both phone mpv and TV MediaCodec own hardware resources at creation.
        // Candidate byte leases can be warm while the last decoder retires.
        await _androidDecoderRetirement;
        if (!_isCurrent(generation)) return;
      }
      final originalPlayback =
          (Platform.isMacOS || Platform.isAndroid) &&
          (original != null || localFile != null && route.name == '原画');
      // An original NAS file and an Archive movie use normal transport,
      // but need mpv image subtitles and the same automatic caption policy.
      final originalFileCaptions = cinemaMacSubtitles &&
          (nas && _nasResolution == nasOriginalFileProfile ||
              selectedTitle.isDirectMedia &&
                  Uri.tryParse(episode.url)?.host == 'archive.org');
      // Media3 reports a frame actually presented to the phone's surface.
      // Keep mpv for explicit decoder options, shaders and local originals.
      final nativeHls = Platform.isAndroid &&
          widget.createPlayer == null &&
          !NakuDevice.isTV &&
          original == null &&
          localFile == null &&
          !nas &&
          (publicVideo || (mediaFormat == VideoSourceFormat.hls ||
              Uri.tryParse(mediaUrl)?.path.toLowerCase().endsWith('.m3u8') == true) &&
          _preferences.hardwareAcceleration &&
          const {'auto', 'auto-safe', 'mediacodec'}.contains(_preferences.hardwareDecoder) &&
          _preferences.aspectRatio.fit == BoxFit.contain &&
          _superResolution == SuperResolutionMode.off &&
          _mobileMpvSelection != selection.key);
      final candidate = _CinemaPlayback(
        selectedTitle,
        routeIndex,
        episodeIndex,
        generation,
        _preferences,
        widget.createPlayer,
        originalPlayback: originalPlayback || originalFileCaptions,
        playedOriginal: original != null &&
            (original.edition.online?.supplemental != true ||
                cinemaQuarkSupplementUhd(original.edition)),
        androidNativeHls: nativeHls,
        miniDirectMbps: NakuDevice.isTV && _originalLease?.miniOffset != null
            // Allocate a bounded back buffer even for remux sessions that
            // have no direct-file estimate. Use a conservative 40 Mbps floor.
            ? math.max(40.0, _originalLease?.startup?.mediaMbps ?? 0.0)
            : NakuDevice.isTV && _originalLease?.miniMode == 'direct' &&
                  original?.edition.online?.miniTicket != null
                ? _originalLease?.startup?.mediaMbps
                : null,
        useMpvOriginalFrameSignal:
            Platform.isAndroid &&
            !NakuDevice.isTV &&
            !nativeHls &&
            widget.createPlayer == null,
      );
      final savedPreferences =
          widget.resumeHistory?.playbackPreferences ??
          widget.store.historyForWork(selectedTitle)?.playbackPreferences;
      final incoming = widget.initialPlaybackPreferences;
      _sessionPlaybackPreferences ??= incoming == null
          ? savedPreferences
          : (savedPreferences?.merge(incoming) ?? incoming);
      candidate.playbackPreferences = _sessionPlaybackPreferences;
      candidate.pendingAudio = _sessionPlaybackPreferences?.audio;
      candidate.pendingSubtitle = _sessionPlaybackPreferences?.subtitle;
      candidate.keyboardTransport = CinemaKeyboardTransport(
        player: candidate.player,
        skipSeconds: _preferences.arrowSkipSeconds,
        forwardRate: _preferences.longPressRate,
        onSeek: () {
          candidate.watchdog.reset();
          candidate.originalStall.reset();
          candidate.cloudWatch.reset();
          candidate.supplyForecast.reset();
          candidate.originalProgress.reset();
          candidate.danmaku?.prepareForSeek();
        },
        canResume: () =>
            !_closing &&
            identical(_playback, candidate) &&
            !_backgroundPaused &&
            !_windowControls.blocksPlayback &&
            (_preferences.backgroundPlayback ||
                !const {
                  AppLifecycleState.hidden,
                  AppLifecycleState.paused,
                  AppLifecycleState.detached,
                }.contains(WidgetsBinding.instance.lifecycleState)),
        setTemporaryRate: (rate) async {
          if (identical(_playback, candidate)) {
            await _setRate(rate, temporary: true);
          } else {
            await candidate.player.setRate(rate);
          }
        },
      );
      candidate.mobileHold = CinemaMobileHoldRate(
        isPlaying: () =>
            identical(_playback, candidate) &&
            !_loading &&
            !_closing &&
            candidate.player.state.playing,
        readRate: () => candidate.player.state.rate,
        rate: _preferences.longPressRate < 2 ? 2 : _preferences.longPressRate,
        setRate: (rate) async {
          if (identical(_playback, candidate)) {
            await _setRate(rate, temporary: true);
          } else {
            await candidate.player.setRate(rate);
          }
        },
      );
      final subtitlePlaybackRevision = candidate.manualPlaybackRevision;
      candidate.nasSession = pendingNAS;
      if (widget.createPlayer == null) {
        candidate.danmaku = CinemaDanmakuController(
          candidate.player,
          widget.store,
          '${selectedTitle.key}|${episode.url}',
          initialSources: candidate.playbackPreferences?.danmakuSources,
          onSelectedSources: (sources) => _rememberPlaybackPreferences(candidate,
            CinemaPlaybackPreferences(danmakuSources: sources)),
          backfillOffline: Platform.isMacOS && localFile != null,
          offlineDirectory: localFile == null
              ? null
              : File(localFile).parent.path,
          autoQuery: CinemaLogvarQuery.parse(
            selectedTitle.title,
            category: selectedTitle.category,
            episodeName: _subtitleNameForEpisode(episode),
            fallbackEpisode: episodeIndex + 1,
            year: selectedTitle.year,
            aliases: selectedTitle.aliases,
          ),
        );
        candidate.subtitleAutoSync = CinemaSubtitleAutoSync(
          candidate.player,
          media: () => candidate.mediaUrl ?? '',
          sampleSeconds:
              widget.store.extras['subtitleSyncSampleSeconds'] is num &&
                  (widget.store.extras['subtitleSyncSampleSeconds'] as num)
                      .isFinite
              ? (widget.store.extras['subtitleSyncSampleSeconds'] as num)
                    .round()
                    .clamp(5, 20)
              : 5,
          onSampleSecondsChanged: (value) =>
              widget.store.setExtra('subtitleSyncSampleSeconds', value),
          headers: () => candidate.mediaHeaders,
        );
      }
      // Decoder tuning and automatic caption selection have different platform
      // requirements. A paired Mini supplies A/V via HLS, not the text tracks.
      final tvOriginal = NakuDevice.isTV &&
          (original != null || localFile != null && route.name == '原画');
      final work = tvOriginal || originalPlayback ? original?.matches.work : null;
      final miniMovie = tvOriginal && work != null && !work.series &&
          _originalLease?.miniOffset != null &&
          (_originalLease?.containerDuration ?? Duration.zero) <=
              (_originalLease?.miniOffset ?? Duration.zero);
      if (miniMovie) {
        candidate.movieEstimate = cinemaMovieRuntime(selectedTitle.durationText.split(' / ').first);
      }
      final subtitleQuery = CinemaSubtitleQuery.parse(
        selectedTitle.title, category: selectedTitle.category,
        episodeName: _subtitleEpisodeName, fallbackEpisode: episodeIndex + 1,
      );
      final originalId = parseCinemaImdbId(work?.imdbId);
      candidate.subtitles = CinemaSeasonSubtitleController(
        player: candidate.player,
        autoSync: candidate.subtitleAutoSync,
        client: widget.subtitleClientFactory?.call(),
        prefetchClientFactory: widget.subtitleClientFactory,
        seasonEpisodes: [
          for (var index = 0; index < route.episodes.length; index++)
            CinemaSubtitleQuery.parse(
              selectedTitle.title,
              category: selectedTitle.category,
              episodeName: _subtitleNameForEpisode(route.episodes[index]),
              fallbackEpisode: index + 1,
            ),
        ],
        store: widget.store,
        // The work opened by the user owns the season, across route changes.
        seriesIdentity: widget.title.key,
        mediaIdentity: '${selectedTitle.key}|${episode.url}',
        query: work == null || work.show != null
            ? subtitleQuery
            : CinemaSubtitleQuery(subtitleQuery.title, work.series ? 'series' : 'movie',
                work.season ?? subtitleQuery.season, work.episode ?? subtitleQuery.episode),
        imdbId: originalId.isNotEmpty ? originalId : selectedTitle.subtitleImdbId,
        miniTranslation: tvOriginal ? original?.edition.online?.miniTranslation : null,
        localChineseSubtitle: originalPlayback && localFile != null
            ? () => cinemaFileCaptionCompanion(localFile)
            : cinemaMacSubtitles
            ? original?.edition.online?.cloud?.localChineseSubtitle ??
                original?.edition.online?.miniSubtitle
            : null,
        originalNames: cinemaMacSubtitles
            ? cinemaMacSubtitleAliases(
                [...?work?.names, ...cinemaTitleAliases(selectedTitle.aliases)],
                season: work?.season ??
                    (subtitleQuery.type == 'series' ? subtitleQuery.season : null),
              )
            : work?.names ?? const [],
        onMovieRuntime: miniMovie
            ? (runtime) {
                if (!_isCurrent(generation) || !identical(_playback, candidate) ||
                    candidate.duration > Duration.zero || candidate.movieEstimate == runtime) {
                  return;
                }
                setState(() => candidate.movieEstimate = runtime);
              }
            : null,
        year: selectedTitle.year.isNotEmpty || work == null || work.years.length != 1
            ? selectedTitle.year : work.years.single,
        mediaRelease: original?.edition.name ?? _subtitleEpisodeName,
        originalPlayback: originalPlayback || originalFileCaptions || tvOriginal,
        canResume: () =>
            _isCurrent(generation) &&
            identical(_playback, candidate) &&
            !_backgroundPaused &&
            !_windowControls.blocksPlayback &&
            candidate.manualPlaybackRevision == subtitlePlaybackRevision,
      );
      pendingNAS = null;
      _playback = candidate;
      candidate.mediaUrl = mediaUrl;
      candidate.mediaHeaders = mediaHeaders;
      candidate.mediaFormat = mediaFormat;
      // Local files and local original streams say nothing about an online
      // provider. Only a rendered video frame completes this measurement.
      if (localFile == null &&
          original == null &&
          widget.videoSurfaceBuilder == null) {
        candidate.firstFrameWatch = watch;
      }
      if (original == null &&
          localFile == null &&
          !nas &&
          !_cacheBypass.contains(selection.key) &&
          widget.createPlayer == null) {
        try {
          final upstreamHeaders = Map<String, String>.unmodifiable(
            mediaHeaders,
          );
          final measured = widget.measuredQuality;
          final strictFullHD = _requireMeasuredFullHD;
          final lastProbe = _probeResults[selection.key];
          final confirmedVariant = _canReuseMeasurement(lastProbe)
              ? lastProbe
              : null;
          final mode = _manualRouteSelection ? null : _qualityMode;
          final sourceUri = Uri.parse(mediaUrl);
          final pinOrdinaryFallback =
              _autoBestRoute &&
              !_manualRouteSelection &&
              mode != CinemaPlaybackQuality.ultraHD &&
              confirmedVariant?.hlsFallbackSource != null &&
              confirmedVariant!.hlsFallbackSource == sourceUri;
          final measuredFullHD =
              _raceFullHD &&
                  _autoBestRoute &&
                  mode != CinemaPlaybackQuality.ultraHD &&
                  !_manualRouteSelection &&
                  confirmedVariant?.matchesFullHD == true
              ? confirmedVariant!.hlsVariants
              : const <Uri>[];
          final preferredVariants =
              Platform.isMacOS &&
                  initial &&
                  (measured?.confirmedQualityTier ?? 0) >= 2160
              ? measured!.hlsVariants
              : const <Uri>[];
          final cached = await _cache.open(
            mediaUrl,
            upstreamHeaders,
            hls: mediaFormat == VideoSourceFormat.hls,
            detectAds: Platform.isMacOS,
            titleKey: _preferences.privateMode ? null : candidate.title.key,
            backgroundPrefetchAllowed: false,
            routingPolicy: routingPolicy,
            manifestPolicy: strictFullHD
                ? (text, base) async {
                    try {
                      return cinemaPinMeasuredFullHDHls(
                        text,
                        base,
                        confirmedVariant,
                      );
                    } on FormatException catch (error) {
                      if (_isCurrent(generation)) {
                        _fail(
                          generation,
                          error.message.toString(),
                          failure: CinemaPlaybackFailure.format,
                        );
                      }
                      rethrow;
                    }
                  }
                : NakuDevice.isTV
                ? (text, base) => _tvHlsPolicies.putIfAbsent(
                    '$base\n$text',
                    () => _chooseTVHlsManifest(
                      text,
                      base,
                      upstreamHeaders,
                      generation,
                      verifiedVariants: pinOrdinaryFallback && measuredFullHD.isEmpty &&
                              confirmedVariant.hlsFallbackVariants[base] != null
                          ? [confirmedVariant.hlsFallbackVariants[base]!]
                          : measuredFullHD,
                    ),
                  )
                : mode != null ||
                      pinOrdinaryFallback ||
                      measuredFullHD.isNotEmpty
                ? (text, base) async {
                    final variants = cinemaHlsVariants(text, base);
                    final verified = variants
                        .where((v) => measuredFullHD.contains(v.uri))
                        .firstOrNull;
                    if (verified != null) {
                      return cinemaTVSelectHlsVariant(text, base, verified.uri);
                    }
                    final measuredFallback = pinOrdinaryFallback
                        ? cinemaMeasuredFallbackHlsVariant(
                            variants,
                            sourceUri,
                            base,
                            confirmedVariant,
                          )
                        : null;
                    if (measuredFallback != null) {
                      return cinemaTVSelectHlsVariant(
                        text,
                        base,
                        measuredFallback.uri,
                      );
                    }
                    if (mode == null) return text;
                    final selected = cinemaPreferredHlsVariant(
                      variants,
                      fullHD: mode == CinemaPlaybackQuality.fullHD,
                    );
                    if (selected == null &&
                        variants.isNotEmpty &&
                        mode == CinemaPlaybackQuality.fullHD &&
                        variants.every(
                          (v) =>
                              (v.width ?? 0) > 2048 || (v.height ?? 0) > 1080,
                        )) {
                      if (_isCurrent(generation)) {
                        _refusedRoutes.add(_mediaRouteKey(selection));
                        _fail(
                          generation,
                          '这条线路没有 1080p 档位',
                          failure: CinemaPlaybackFailure.unavailable,
                        );
                      }
                      throw const FormatException('线路没有常规画质');
                    }
                    return selected == null
                        ? text
                        : cinemaTVSelectHlsVariant(text, base, selected.uri);
                  }
                : preferredVariants.isEmpty
                ? null
                : (text, base) async {
                    final selected = cinemaHlsVariants(text, base)
                        .where(
                          (variant) => preferredVariants.contains(variant.uri),
                        )
                        .firstOrNull;
                    return selected == null
                        ? text
                        : cinemaTVSelectHlsVariant(text, base, selected.uri);
                  },
          );
          if (!_isCurrent(generation)) {
            await cached?.session.close();
            return;
          }
          if (cached != null) {
            candidate.cacheSession = cached.session;
            if (Platform.isMacOS ||
                routingPolicy == CinemaMediaRoutingPolicy.directOnly) {
              cached.session.onRootManifestRefused = (status) {
                if (!_isCurrent(generation) || candidate.ready) return;
                _refusedRoutes.add(_mediaRouteKey(selection));
                _fail(
                  generation,
                  '${selectedSource.name}的视频服务返回 HTTP $status。',
                  failure: status == 404 || status == 410
                      ? CinemaPlaybackFailure.unavailable
                      : CinemaPlaybackFailure.accessDenied,
                );
              };
            }
            mediaUrl = cached.url;
            mediaHeaders = const {};
            mediaFormat = VideoSourceFormat.hls;
          } else if (strictFullHD &&
              confirmedVariant?.hlsVariants.isNotEmpty == true) {
            throw const FormatException('无法打开实测 1080p 档位');
          }
        } catch (_) {
          if (_requireMeasuredFullHD &&
              _probeResults[selection.key]?.hlsVariants.isNotEmpty == true) {
            rethrow;
          }
          /* Original URL remains usable if cache setup fails. */
        }
      }

      if (!Platform.isAndroid && candidate.player is CinemaTVNativePlayer) {
        await _androidDecoderRetirement;
        if (!_isCurrent(generation)) return;
      }
      if (NakuDevice.isTV && original == null && !nas) {
        debugPrint('NAKU-TV startup setupMs=${watch.elapsedMilliseconds} '
            'cache=${candidate.cacheSession != null}');
      }
      candidate.logStage('player-created');
      if (original != null) _watchOriginalDecode(candidate, original, offset);
      _listenTo(candidate, generation);
      // Observe before open so a synchronous first frame also starts the HUD
      // timer. A slow decoder must not spend the timer behind the loader.
      if (NakuDevice.isTV) _observeNativeFirstFrame(candidate);
      setState(
        () => _phase = offset > 0
            ? '正在恢复到 ${_time(Duration(seconds: offset))}'
            : '正在加载视频',
      );
      if (original == null && !showDeadline) {
        _loadTimer = Timer(const Duration(seconds: 35), () {
          if (_isCurrent(generation) && !candidate.ready) {
            candidate.logStage('timeout(lastStage=${candidate.lastStage})');
            _fail(
              generation,
              '视频连接超时，请重试或更换线路。',
              failure: CinemaPlaybackFailure.transientNetwork,
            );
          }
        });
      }
      if (Platform.isMacOS && widget.videoSurfaceBuilder == null) {
        // mpv starts in audio-only mode. Bind the texture before open even if
        // AppKit has suspended Flutter frames for a hidden window.
        await candidate.controller.platform.future;
        if (!_isCurrent(generation)) return;
        candidate.logStage('controller-ready');
        _observeNativeFirstFrame(candidate);
      }
      await candidate.player.setVolume(_volume);
      if (!_isCurrent(generation)) return;
      candidate.logStage('volume-ready');
      await candidate.player.setRate(_rate);
      if (!_isCurrent(generation)) return;
      candidate.logStage('rate-ready');
      if (candidate.player.platform is NativePlayer) {
        final native = candidate.player.platform as NativePlayer;
        await configureNativePlayback(
          native,
          Uri.parse(mediaUrl),
          isCurrent: () => _isCurrent(generation),
          diskCache: false,
          bufferBytes: _preferences.bufferSize,
          playbackRate: _rate,
          automaticRoute: original == null && !nas && localFile == null,
          routingPolicy: routingPolicy,
          mediaHeaders: mediaHeaders,
        );
        if (!_isCurrent(generation)) return;
        if (original != null) {
          if(original.edition.transport==OriginalTransport.torrent ||
             original.edition.transport==OriginalTransport.cloud ||
             original.edition.transport==OriginalTransport.archive){
            await configureLocalOriginalPlayback(native);
            if (_macCloud(original.edition)) {
              final reserve = originalCloudReserveSeconds(
                _originalLease?.startup,
                manual: _pinnedOriginalVersion || _quarkPlaybackOnly,
                limited: original.edition.online?.cloud?.limitedAt(DateTime.now()) == true,
                segmented: original.edition.online?.cloud?.segmented == true,
                bufferBytes: _preferences.bufferSize,
              );
              if (reserve > 0 && _isCurrent(generation)) {
                // This is a media-time threshold, not a fixed startup delay.
                await native.setProperty('cache-pause-initial', 'yes');
                final policy = OriginalCloudSeekBuffer(reserve, (value) async {
                  if (_isCurrent(generation)) {
                    await native.setProperty('cache-pause-wait', '$value');
                  }
                });
                candidate.cloudSeekBuffer = policy;
                await policy.prime(Duration(seconds: offset));
              }
            }
          }
          if (candidate.useMpvOriginalFrameSignal) {
            await native.setProperty('video-latency-hacks', 'no');
          }
        } else if (NakuDevice.isTV && nas) {
          await native.setProperty('http-proxy', '');
        }
        // Probe each input independently. Forcing HLS globally also forces
        // external SRT/ASS inputs through the HLS demuxer and rejects them.
        try {
          await PlaybackQualityPreferences.read().apply(native);
        } catch (_) {
          _playbackNotice = '部分画质增强无法应用，已保留原始播放';
        }
        if (!_isCurrent(generation)) return;
        await applyCinemaTrackPreferences(candidate.player, widget.store);
        if (Platform.isMacOS) {
          candidate.pauseCache = CinemaPauseCachePolicy(
            onChanged: (conserving) async {
              if (!_isCurrent(generation) || !identical(_playback, candidate)) {
                return;
              }
              if (conserving) {
                candidate.cacheSession?.backgroundPrefetchAllowed = false;
                candidate.cancelNextWarmup('长时间暂停，减少后台预取');
              }
              _syncDesktopAndMobilePrefetch(candidate);
              for (final name in ['cache-secs', 'demuxer-readahead-secs']) {
                if (!_isCurrent(generation) ||
                    !identical(_playback, candidate) ||
                    candidate.pauseCache?.conserving != conserving) {
                  return;
                }
                await native.setProperty(name, conserving ? '1' : '86400');
              }
            },
          );
        }
        candidate.logStage('native-config-ready');
      }
      candidate.logStage('open-start');
      if (candidate.player case final CinemaTVNativePlayer television) {
        final evidence = _probeResults[selection.key];
        if (original == null && localFile == null && !nas && !_preferences.privateMode &&
            evidence != null && evidence.exactFullHD && _canReuseMeasurement(evidence)) {
          _trackTVRoute(television, candidate, selection, evidence, generation);
        }
        television.originalPlayback = original != null;
        television.miniDirect = _originalLease?.miniMode == 'direct' &&
            original?.edition.online?.miniTicket != null;
        television.measuredSlowMini = television.miniDirect &&
            (original?.edition.online?.miniRank ?? 0) >= 2;
        television.miniRemux = _originalLease?.miniMode == 'remux' &&
            original?.edition.online?.miniTicket != null;
        television.miniOffset = _originalLease?.miniOffset;
        television.miniDuration = television.miniOffset == null
            ? null : _originalLease?.containerDuration;
        television.preferredAudioLanguage = cinemaTVPreferredAudioLanguage(
          trackPreferences: widget.store.extras['trackPreferences'],
          originalPlayback: original != null,
          workLanguage: selectedTitle.language,
        );
        television.mediaMimeType = mediaFormat == VideoSourceFormat.hls
            ? 'application/x-mpegURL'
            : null;
        television.httpProxy = original != null || nas || localFile != null
            ? null
            : (await CinemaMediaRouter.instance.select(
                Uri.parse(mediaUrl),
                mediaHeaders,
              )).proxy;
        if (!_isCurrent(generation)) return;
      }
      await candidate.homepodAudioRoute.prepareForOpen();
      if (!_isCurrent(generation)) return;
      await candidate.player.open(
        Media(
          mediaUrl,
          start: Duration(seconds: offset),
          httpHeaders: mediaHeaders,
        ),
        play:
            (NakuDevice.isTV
                ? _pendingPlayIntent
                : playWhenReady ?? _preferences.autoPlay) &&
            !_backgroundPaused &&
            !_windowControls.blocksPlayback,
      );
      if (!_isCurrent(generation)) return;
      if (offset > 0) {
        final history = widget.store.historyForWork(selectedTitle);
        if (history?.positionSeconds == offset) {
          final target = candidate.cacheSession?.playbackCut?.restore(history?.contentAnchor);
          if (target != null && (target - Duration(seconds: offset)).inMilliseconds.abs() > 750) {
            await candidate.player.seek(target);
            if (!_isCurrent(generation)) return;
          }
        }
      }
      candidate.logStage('open-return');
      candidate.homepodAudioRoute.logPlaybackState();
      if (_windowControls.blocksPlayback) {
        await candidate.player.pause();
        if (!_isCurrent(generation)) return;
      }
      candidate.opened = true;
      _updateReady(candidate, generation);
    } on VideoSourceCancelledException {
      // Cancellation is expected when the user chooses another episode.
    } on VideoSourceTimeoutException {
      _fail(
        generation,
        '播放页面解析超时，请重试或更换线路。',
        failure: CinemaPlaybackFailure.transientNetwork,
      );
    } on FormatException catch (error) {
      _fail(
        generation,
        error.message.toString(),
        failure: cinemaPlaybackException(error),
      );
    } catch (error) {
      _fail(
        generation,
        '播放失败。片源可能暂时不可用，请重试或更换线路。',
        failure: cinemaPlaybackException(error),
      );
    } finally {
      await pendingNAS?.close();
    }
  }

  List<String> get _tvNASProfiles {
    final size = CinemaTVMediaEnvironment.instance.maximumSize;
    return _nasOptions?.tvProfiles(
          maxWidth: size.width,
          maxHeight: size.height,
        ) ??
        const [];
  }

  bool get _regularTVHls =>
      !_manualRouteSelection &&
      !_usesNASPlayback &&
      _qualityMode != CinemaPlaybackQuality.ultraHD;

  Future<String> _chooseTVHlsManifest(
    String text,
    Uri base,
    Map<String, String> headers,
    int generation, {
    List<Uri> verifiedVariants = const [],
  }) async {
    final variants = cinemaHlsVariants(text, base);
    if (variants.isEmpty) return text;
    final environment = CinemaTVMediaEnvironment.instance;
    await environment.refresh();
    if (!_isCurrent(generation)) throw const FormatException('播放选择已更新');
    final candidates = cinemaTVHlsCandidates(
      variants.where((v) =>
          !_tvHlsRejected.contains(v.uri.toString()) && environment.supportsVariant(v)),
      regularOnly: _regularTVHls,
      measuredHD: verifiedVariants,
    );
    final token = CancelToken();
    _probeTokens.add(token);
    try {
      final selected = await cinemaTVResolveHlsVariant(
        candidates,
        preferred: _tvHlsPreferred,
        regularOnly: _regularTVHls,
        verified: verifiedVariants,
        supported: environment.supports,
        playbackRate: _rate,
        measure: (candidate) => _mediaProbe.measure(
          candidate.uri.toString(),
          headers,
          hls: true,
          cancel: token,
          timeout: const Duration(seconds: 2),
        ),
      );
      if (!_isCurrent(generation) || token.isCancelled) {
        throw const FormatException('播放选择已更新');
      }
      if (_tvHlsPreferred == selected.uri.toString()) _tvHlsPreferred = null;
      _tvHlsLastVariant = selected.uri.toString();
      return cinemaTVSelectHlsVariant(text, base, selected.uri);
    } finally {
      token.cancel('电视画质选择结束');
      _probeTokens.remove(token);
    }
  }

  bool _downgradeTVHLS(CinemaPlaybackFailure failure) {
    if (!NakuDevice.isTV ||
        _requireMeasuredFullHD ||
        _tvSheetOpen ||
        _usesNASPlayback ||
        _tvHlsLastVariant == null ||
        _tvHlsDowngrades >= 3 ||
        {
          CinemaPlaybackFailure.accessDenied,
          CinemaPlaybackFailure.unavailable,
        }.contains(failure)) {
      return false;
    }
    final variant = _tvHlsLastVariant!;
    if (!_tvHlsRejected.add(variant)) return false;
    if (failure == CinemaPlaybackFailure.decoder ||
        failure == CinemaPlaybackFailure.format) {
      _tvHlsCodecRejected.add(variant);
    }
    _tvHlsDowngrades++;
    _tvNASHealthySince = null;
    unawaited(
      _playEpisode(
        _routeIndex,
        _episodeIndex,
        resumeAt: _positionForEpisode(_routeIndex, _episodeIndex),
        automatic: true,
        playWhenReady: _pendingPlayIntent,
        selectionNotice: '正在自动调整播放画质，保留进度',
      ),
    );
    return true;
  }

  Future<void> _considerTVHlsUpgrade(
    _CinemaPlayback playback,
    int generation,
  ) async {
    if (!NakuDevice.isTV ||
        _requireMeasuredFullHD ||
        !_tvBackgroundAllowed(playback) ||
        _tvSheetOpen ||
        _usesNASPlayback ||
        _tvHlsUpgrading ||
        _tvHlsUpgradeProbes >= 2 ||
        _regularHDPromoted ||
        !_regularTVHls || !_autoBestRoute ||
        _together.session.connected ||
        !cinemaTVMayUpgradeRaster(playback.width, playback.height) ||
        _tvHlsLastVariant == null ||
        _tvNASHealthySince == null ||
        DateTime.now().difference(_tvNASHealthySince!).inSeconds <
            (_tvHlsRejected.isEmpty && _tvHlsUpgradeProbes == 0 ? 12 : 60) ||
        playback.mediaFormat != VideoSourceFormat.hls ||
        playback.mediaUrl == null) {
      return;
    }
    _tvHlsUpgrading = true;
    _tvHlsUpgradeProbes++;
    _tvNASHealthySince = null;
    final token = CancelToken();
    _ownOptionalProbe(token);
    try {
      final document = await _mediaProbe.transport.document(
        Uri.parse(playback.mediaUrl!),
        playback.mediaHeaders,
        cancel: token,
      );
      final variants = cinemaTVHlsCandidates(
        cinemaHlsVariants(document.text, document.uri),
        regularOnly: _regularTVHls,
      );
      final previous = _tvHlsLastVariant;
      if (previous == null || token.isCancelled || !_isCurrent(generation)) return;
      final candidate = cinemaTVHlsUpgradeTarget(
        variants.where(CinemaTVMediaEnvironment.instance.supportsVariant).toList(),
        previous,
        _tvHlsCodecRejected,
      );
      if (candidate == null) return;
      final sample = await _mediaProbe.measureAt(
        candidate.uri.toString(),
        playback.mediaHeaders,
        hls: true,
        positionSeconds: playback.position.inSeconds,
        cancel: token,
        timeout: const Duration(seconds: 5),
      );
      if (!_isCurrent(generation) ||
          !identical(_playback, playback) ||
          token.isCancelled ||
          !_tvBackgroundAllowed(playback) ||
          !playback.player.state.playing ||
          !_regularTVHls || !_autoBestRoute || _regularHDPromoted ||
          _tvHlsLastVariant != previous ||
          !sample.exactFullHD ||
          !sample.covers(playback.position.inSeconds) ||
          !_canReuseMeasurement(sample) ||
          !CinemaTVMediaEnvironment.instance.supports(sample) ||
          !cinemaSustainableStartup(sample, playbackRate: _rate) ||
          (sample.startupMbps ?? 0) * 1000000 < candidate.bitrate * 1.6 * _rate) {
        return;
      }
      _regularHDPromoted = true;
      _tvHlsRejected.remove(candidate.uri.toString());
      _tvHlsPreferred = candidate.uri.toString();
      await _playEpisode(
        _routeIndex,
        _episodeIndex,
        resumeAt: playback.position.inSeconds,
        automatic: true,
        playWhenReady: playback.player.state.playing,
        selectionNotice: '已确认更高画质可流畅播放，正在自动优化',
      );
    } catch (_) {
      // Background comparisons are optional and cannot fail active playback.
    } finally {
      _releaseOptionalProbe(token);
      if (token.isCancelled &&
          _isCurrent(generation) &&
          _tvHlsUpgradeProbes > 0) {
        _tvHlsUpgradeProbes--;
      }
      _tvHlsUpgrading = false;
    }
  }

  String? _lowerTVNASProfile() {
    final profiles = _tvNASProfiles;
    if (_nasResolution == nasOriginalFileProfile) {
      return profiles
          .where((p) => !_tvNASRejectedProfiles.contains(p))
          .firstOrNull;
    }
    final at = profiles.indexOf(_nasResolution ?? '');
    if (at < 0) return null;
    return profiles
        .skip(at + 1)
        .where((p) => !_tvNASRejectedProfiles.contains(p))
        .firstOrNull;
  }

  Future<CinemaNASPlaybackSession?> _startTVNAS(
    String reference,
    int generation,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final session = await _nasPlayback.start(
        reference,
        resolution: _nasResolution,
        audio: _nasAudio,
        subtitle: _nasSubtitle,
      );
      if (!_isCurrent(generation)) {
        await session.close();
        return null;
      }
      final token = CancelToken();
      _probeTokens.add(token);
      CinemaMediaProbeResult? result;
      try {
        result = await _nasProbe.measure(
          session.url,
          session.headers,
          hls: true,
          cancel: token,
          timeout: const Duration(seconds: 6),
        );
      } finally {
        _probeTokens.remove(token);
      }
      if (!_isCurrent(generation) || token.isCancelled) {
        await session.close();
        return null;
      }
      final unsupported =
          result.ok && !CinemaTVMediaEnvironment.instance.supports(result);
      final bitrate = result.bitrate ?? session.bitrate;
      final insufficient =
          result.ok &&
          bitrate > 0 &&
          result.mbps != null &&
          result.mbps! * 1000000 < bitrate * 1.3;
      if (unsupported) _tvNASRejectedProfiles.add(_nasResolution!);
      final lower = _lowerTVNASProfile();
      if ((unsupported || insufficient) &&
          lower != null &&
          attempt < 2 &&
          _tvNASDowngrades < 3) {
        await session.close();
        _tvNASDowngrades++;
        _tvNASQualityChanged = DateTime.now();
        setState(() {
          _nasResolution = lower;
          _phase = '正在自动选择更稳定的 NAS 画质';
        });
        continue;
      }
      if (unsupported) {
        await session.close();
        throw const FormatException('当前 NAS 视频编码超出这台电视的解码能力。');
      }
      return session;
    }
    return null;
  }

  bool _downgradeTVNAS(int generation, CinemaPlaybackFailure failure) {
    if (!NakuDevice.isTV ||
        _tvSheetOpen ||
        !_usesNASPlayback ||
        _tvNASDowngrades >= 3 ||
        {
          CinemaPlaybackFailure.accessDenied,
          CinemaPlaybackFailure.unavailable,
        }.contains(failure)) {
      return false;
    }
    if (failure == CinemaPlaybackFailure.decoder ||
        failure == CinemaPlaybackFailure.format) {
      _tvNASRejectedProfiles.add(_nasResolution ?? '');
    }
    final next = _lowerTVNASProfile();
    if (next == null) return false;
    final at = _positionForEpisode(_routeIndex, _episodeIndex);
    _tvNASDowngrades++;
    _tvNASHealthySince = null;
    _tvNASQualityChanged = DateTime.now();
    _nasResolution = next;
    unawaited(
      _playEpisode(
        _routeIndex,
        _episodeIndex,
        resumeAt: at,
        automatic: true,
        playWhenReady: _pendingPlayIntent,
        selectionNotice: '正在自动优化 NAS 播放，保留进度',
      ),
    );
    return true;
  }

  Future<void> _considerTVNASUpgrade(
    _CinemaPlayback playback,
    int generation,
  ) async {
    if (!NakuDevice.isTV ||
        !_tvBackgroundAllowed(playback) ||
        _tvSheetOpen ||
        !_usesNASPlayback ||
        _tvNASUpgrading ||
        _tvNASUpgradeProbes >= 2 ||
        _tvNASHealthySince == null ||
        DateTime.now().difference(_tvNASHealthySince!).inSeconds < 120 ||
        _nasReference == null) {
      return;
    }
    final profiles = _tvNASProfiles;
    final at = profiles.indexOf(_nasResolution ?? '');
    if (at <= 0) return;
    final higher = profiles
        .take(at)
        .where((p) => !_tvNASRejectedProfiles.contains(p))
        .lastOrNull;
    if (higher == null ||
        _tvNASQualityChanged != null &&
            DateTime.now().difference(_tvNASQualityChanged!).inSeconds < 120) {
      return;
    }
    _tvNASUpgrading = true;
    _tvNASUpgradeProbes++;
    _tvNASHealthySince = null;
    CinemaNASPlaybackSession? probe;
    final token = CancelToken();
    _ownOptionalProbe(token);
    try {
      probe = await _nasPlayback.start(
        _nasReference!,
        resolution: higher,
        audio: _nasAudio,
        subtitle: _nasSubtitle,
      );
      if (!_isCurrent(generation) ||
          !identical(_playback, playback) ||
          token.isCancelled ||
          !_tvBackgroundAllowed(playback)) {
        return;
      }
      final result = await _nasProbe.measure(
        probe.url,
        probe.headers,
        hls: true,
        cancel: token,
        timeout: const Duration(seconds: 6),
      );
      final bitrate = result.bitrate ?? probe.bitrate;
      if (!_isCurrent(generation) ||
          !identical(_playback, playback) ||
          token.isCancelled ||
          !_tvBackgroundAllowed(playback) ||
          !playback.player.state.playing ||
          !result.ok ||
          !CinemaTVMediaEnvironment.instance.supports(result) ||
          bitrate <= 0 ||
          (result.mbps ?? 0) * 1000000 < bitrate * 1.6) {
        return;
      }
      await probe.close();
      probe = null;
      _nasResolution = higher;
      _tvNASQualityChanged = DateTime.now();
      await _playEpisode(
        _routeIndex,
        _episodeIndex,
        resumeAt: playback.position.inSeconds,
        automatic: true,
        playWhenReady: playback.player.state.playing,
        selectionNotice: '已确认更高画质可稳定播放，正在自动优化',
      );
    } catch (_) {
      // A background quality check never interrupts a working stream.
    } finally {
      _releaseOptionalProbe(token);
      await probe?.close();
      if (token.isCancelled &&
          _isCurrent(generation) &&
          _tvNASUpgradeProbes > 0) {
        _tvNASUpgradeProbes--;
      }
      _tvNASUpgrading = false;
    }
  }

  Future<void> _resolveNASRatingIdentity() async {
    final original = widget.title;
    if (original.sourceId != cinemaNASSource.id ||
        original.doubanId.isNotEmpty ||
        widget.offlinePaths != null ||
        (widget.ratingsRepository != null &&
            widget.resolveNASRatings == null)) {
      return;
    }
    try {
      final resolve =
          widget.resolveNASRatings ??
          CinemaRatingIdentitySearch(
            search: CinemaSearchDiscoveryRepository().searchForIdentity,
          ).resolve;
      final resolved = await resolve(original);
      if (!mounted ||
          _closing ||
          resolved.key != original.key ||
          resolved.doubanId.isEmpty) {
        return;
      }
      setState(() => _ratingsTitle = resolved);
    } catch (_) {
      // An ambiguous or unavailable public match retains manual association.
    }
  }

  Future<void> _checkNASConnection() async {
    final playback = _playback, reference = _nasReference;
    if (!mounted ||
        _closing ||
        _loading ||
        _checkingNASConnection ||
        playback == null ||
        !_usesNASPlayback ||
        _nasOptions == null ||
        reference == null) {
      return;
    }
    _checkingNASConnection = true;
    final generation = _generation;
    try {
      final result = await _nasPlayback.client.call('autoConnect', {
        'namespace': parseNASMediaReference(reference)['nas'],
      });
      if (_isCurrent(generation) &&
          identical(playback, _playback) &&
          result['changed'] == true) {
        await _applyNASPlaybackChoice(
          CinemaNASPlaybackSelection(
            _nasResolution ?? _nasOptions!.defaultProfile,
            _nasAudio,
            _nasSubtitle,
          ),
        );
      }
    } catch (_) {
      // A failed probe cannot tear down a stream that is still playing.
    } finally {
      _checkingNASConnection = false;
    }
  }

  Future<void> _applyNASPlaybackChoice(
    CinemaNASPlaybackSelection choice,
  ) async {
    final playback = _playback;
    if (!_usesNASPlayback ||
        _closing ||
        _nasOptions == null ||
        !_nasOptions!.supportsProfile(choice.resolution)) {
      return;
    }
    final position = _positionForEpisode(_routeIndex, _episodeIndex);
    final play = NakuDevice.isTV && playback?.player is CinemaTVNativePlayer
        ? _pendingPlayIntent
        : playback?.ready == true &&
              (!NakuDevice.isTV || !playback!.player.state.buffering)
        ? playback!.player.state.playing
        : _pendingPlayIntent;
    _nasResolution = choice.resolution;
    _nasAudio = choice.audio;
    _nasSubtitle = choice.subtitle;
    await _playEpisode(
      _routeIndex,
      _episodeIndex,
      resumeAt: position,
      playWhenReady: play,
    );
  }

  Future<void> _showTracks() async {
    final playback = _playback;
    if (playback == null) return;
    await showCinemaTracksSheet(
      context,
      playback.player,
      widget.store,
      title: _title.title,
      imdbId: playback.subtitles?.imdbId ?? _title.subtitleImdbId,
      year: _title.year,
      liveSubtitles: playback.liveSubtitles,
      automation: playback.subtitles,
      beforeSelection: (subtitle) => _beforeTrackSelection(playback, subtitle),
      onSelection: (selected) => _rememberPlaybackPreferences(playback, selected),
      autoSync: playback.subtitleAutoSync,
      category: _title.category,
      episodeName: _subtitleEpisodeName,
      episodeNumber: _episodeIndex + 1,
      onSubtitleApplied: (selection) => _rememberSubtitle(playback, selection),
      nasControls:
          !NakuDevice.isTV &&
              _usesNASPlayback &&
              _nasOptions != null &&
              _nasResolution != nasOriginalFileProfile
          ? CinemaNASInlinePlaybackControls(
              options: _nasOptions!,
              resolution: _nasResolution ?? _nasOptions!.defaultProfile,
              audio: _nasAudio,
              subtitle: _nasSubtitle,
              onApply: (choice) {
                Navigator.pop(context);
                unawaited(_applyNASPlaybackChoice(choice));
              },
            )
          : null,
    );
  }

  Future<void> _rememberSubtitle(
    _CinemaPlayback playback,
    CinemaOnlineSubtitleSelection selection,
  ) async {
    if (!mounted || _closing || !identical(_playback, playback)) return;
    await _beforeTrackSelection(playback, true);
    final descriptor = CinemaTrackPreference.describe(
      language: selection.row['lang']?.toString(),
    );
    _rememberPlaybackPreferences(
      playback,
      CinemaPlaybackPreferences(
        subtitle: descriptor ?? const CinemaTrackPreference(mode: 'auto'),
      ),
    );
    await playback.subtitles?.remember(selection);
  }

  Future<void> _showOnlineSubtitles() async {
    final playback = _playback;
    if (playback == null) return;
    playback.subtitles?.beginManualSelection();
    await showCinemaOnlineSubtitles(
      context,
      playback.player,
      title: _title.title,
      playback: playback.subtitles?.searchPlayback,
      imdbId: playback.subtitles?.imdbId ?? _title.subtitleImdbId,
      year: _title.year,
      category: _title.category,
      episodeName: _subtitleEpisodeName,
      episodeNumber: _episodeIndex + 1,
      onApplied: (selection) => _rememberSubtitle(playback, selection),
      beforeApply: () => _beforeTrackSelection(playback, true),
    );
  }

  Future<void> _showDanmaku() async {
    final playback = _playback;
    if (playback == null) return;
    final controller = playback.danmaku ??= CinemaDanmakuController(
      playback.player,
      widget.store,
      '${_title.key}|${_episode?.url ?? ''}',
      initialSources: playback.playbackPreferences?.danmakuSources,
      onSelectedSources: (sources) => _rememberPlaybackPreferences(playback,
        CinemaPlaybackPreferences(danmakuSources: sources)),
      autoQuery: CinemaLogvarQuery.parse(
        _title.title,
        category: _title.category,
        episodeName: _subtitleEpisodeName,
        fallbackEpisode: _episodeIndex + 1,
        year: _title.year,
        aliases: _title.aliases,
      ),
    );
    if (mounted) setState(() {});
    if (mounted) {
      await showCinemaDanmakuSheet(context, controller, title: _title.title);
    }
  }

  Future<void> _showQuality() async {
    _startDeferredTVLookup();
    final playback = _playback;
    if (!_usesNASPlayback || _nasOptions == null) {
      if (playback == null) return;
      return showCinemaQualitySheet(context, playback.player);
    }
    final reference = _nasReference;
    final choice = await showCinemaNASPlaybackSheet(
      context,
      options: _nasOptions!,
      resolution: _nasResolution ?? _nasOptions!.defaultProfile,
      audio: _nasAudio,
      subtitle: _nasSubtitle,
      bitrate: playback?.nasSession?.bitrate ?? 0,
      onPlayerTracks: playback == null ? null : () => unawaited(_showTracks()),
      onPlayerQuality: playback == null
          ? null
          : () => unawaited(showCinemaQualitySheet(context, playback.player)),
    );
    if (choice != null &&
        mounted &&
        _usesNASPlayback &&
        reference == _nasReference) {
      await _applyNASPlaybackChoice(choice);
    }
  }

  String _skipKey(String owner) {
    final episode = _episode!, route = _route!;
    final coord = cinemaPlaybackEpisodeCoordinate(_title, episode);
    final isolated =
        coord.episode == null ||
        cinemaVarietyCategory(_title.category) ||
        _showPlaylist != null ||
        route.episodes.length < 2;
    return cinemaSeasonKey(
      account: owner,
      work: _title.key,
      season: coord.season,
      edition: _original == null ? route.name : 'uhd',
      isolated: isolated
          ? '${episode.seasonEpisode}|${episode.name}|$_episodeIndex'
          : null,
    );
  }

  Future<void> _restoreSkips(_CinemaPlayback current) async {
    if (widget.store.extras[CinemaSeasonMarks.storage] == null) return;
    final sync = CinemaSettingsHostBinding.instance.accountSync;
    try {
      final session = await (sync?.client ?? CinemaNASClient()).call(
        'currentSession',
      );
      if (!_isCurrent(current.generation) ||
          !identical(current, _playback) ||
          _episode == null ||
          current.skips != null) {
        return;
      }
      final ns = session['namespace'];
      final owner = ns is String && ns.isNotEmpty ? ns : 'guest';
      final marks = CinemaSeasonMarks.read(widget.store, _skipKey(owner));
      if (marks.empty) return;
      current.skipOwner = owner;
      current.skips = CinemaSkipRun(marks);
    } catch (_) {
      // Don't apply another account's markers if the local session is unknown.
    }
  }

  bool _ownsSkips(_CinemaPlayback current) {
    final sync = CinemaSettingsHostBinding.instance.accountSync;
    if (sync == null || !sync.accountConnected) {
      return current.skipOwner == 'guest';
    }
    return !sync.paused &&
        sync.store == widget.store &&
        current.skipOwner == sync.account;
  }

  void _offerSkip(_CinemaPlayback current) {
    final run = current.skips;
    if (run == null ||
        !current.firstFrameRendered ||
        current.skipUndo != null ||
        _together.following ||
        _loading ||
        _tvSheetOpen ||
        _backgroundPaused ||
        !_ownsSkips(current) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final at = current.position.inMilliseconds;
    final length = current.duration.inMilliseconds;
    final kind = run.offer(at, length);
    if (kind == current.skipOffer) return;
    setState(() => current.skipOffer = kind);
    if (kind != null && run.marks.mode == CinemaSkipMode.auto) {
      _useSkip(current);
    }
  }

  void _useSkip(_CinemaPlayback current) {
    if (!identical(current, _playback) ||
        !_isCurrent(current.generation) ||
        !_ownsSkips(current) ||
        _together.following) {
      return;
    }
    final back = current.skipUndo;
    if (back != null) {
      _seekTo(back);
      return;
    }
    final kind = current.skipOffer, run = current.skips;
    if (kind == null ||
        run == null ||
        !run.marks.matches(current.duration.inMilliseconds)) {
      return;
    }
    final target = kind == CinemaSkipPart.intro
        ? Duration(milliseconds: run.marks.intro)
        : current.duration - const Duration(seconds: 8);
    if (target <= current.position ||
        (NakuDevice.isTV && target > current.tvSeekEnd)) {
      return;
    }
    final origin = current.position;
    run.used.add(kind);
    _seekTo(target);
    setState(() => current.skipUndo = origin);
    current.undoTimer = Timer(const Duration(seconds: 6), () {
      if (identical(_playback, current) && _isCurrent(current.generation)) {
        setState(() => current.skipUndo = null);
      }
    });
  }

  Future<void> _showScenes({BuildContext? fromPanel}) async {
    final current = _playback;
    final episode = _episode;
    if (current == null || !current.ready || episode == null ||
        current.duration <= Duration.zero) {
      KazumiDialog.showToast(context: context, message: '画面就绪后可用');
      return;
    }
    final host = CinemaSettingsHostBinding.instance;
    final sync = host.accountSync;
    await sync?.start();
    // A restored sync checkpoint may outlive a login. Verify against the
    // in-process session without contacting the NAS or requesting credentials.
    String? owner;
    try {
      final session = await (sync?.client ?? CinemaNASClient()).call('currentSession');
      final namespace = session['namespace'];
      owner = namespace is String && namespace.isNotEmpty ? namespace : 'guest';
    } catch (_) {
      // Never guess which user owns a persisted set of marks.
    }
    if (!mounted || current != _playback ||
        (fromPanel != null && !fromPanel.mounted)) return;
    String? profile() {
      if (sync != host.accountSync ||
          sync != null && sync.store != widget.store) {
        return null;
      }
      if (sync == null || !sync.accountConnected) return owner == 'guest' ? owner : null;
      return !sync.paused && sync.account == owner ? owner : null;
    }
    final account = profile();
    if (account == null) {
      KazumiDialog.showToast(context: context, message: '账号切换中，请稍后再试');
      return;
    }
    bool active() => mounted && !_closing && current == _playback &&
        episode == _episode && account == profile();
    final work = current.title.key;
    final media = _original?.edition.hash ?? current.mediaUrl ?? episode.url;
    final repeated = _route!.episodes.where((e) => e.name == episode.name).length > 1;
    final name = '${episode.seasonEpisode}/${episode.name}/${repeated ? episode.url : ''}';
    CinemaSceneScope session() => CinemaSceneScope(
      account: account,
      work: work,
      name: name,
      media: media,
      duration: current.duration,
      cut: current.cacheSession?.playbackCut,
    );
    final id = _skipKey(account);
    if (current.skipOwner != account) {
      current.skipOwner = account;
      current.skips = null;
    }
    final skips = current.skips ??= CinemaSkipRun(
      CinemaSeasonMarks.read(widget.store, id),
    );
    Widget scenes(BuildContext _) => CinemaScenePanel(
        skipControls: CinemaSkipEditor(
          run: skips,
          active: active,
          single:
              cinemaVarietyCategory(_title.category) ||
              _showPlaylist != null ||
              _route!.episodes.length < 2 ||
              cinemaPlaybackEpisodeCoordinate(_title, episode).episode == null,
          position: () => current.position,
          duration: () => current.duration,
          save: (next) async {
            if (!active()) return;
            await next.save(widget.store, id);
            if (!active()) return;
            setState(() {
              current.skipOffer = null;
              skips.marks = next;
              skips.userSeek(
                current.position.inMilliseconds,
                current.duration.inMilliseconds,
              );
            });
          },
        ),
        active: active,
        changes: sync,
        session: session,
        position: () => current.position,
        label: _time,
      );
    final at = await (NakuDevice.isTV
        ? showCinemaTVPanel<Duration>(context, title: '书签与跳过', builder: scenes)
        : showCinemaPlayerPanel<Duration>(
            context: context, title: '场景书签与跳过', builder: scenes,
          ));
    if (at != null && active()) {
      if (fromPanel != null && fromPanel.mounted) Navigator.pop(fromPanel);
      _seekTo(at);
    }
  }

  Future<void> _showMobilePlaybackTools() async {
    final actions = <String, VoidCallback>{
      if (_playback != null) '场景书签': _showScenes,
      '清晰度与播放设置': () => unawaited(_showQuality()),
      '字幕与音轨': () => unawaited(_showTracks()),
      if (_playback != null) '在线搜索字幕': () => unawaited(_showOnlineSubtitles()),
      '弹幕': () => unawaited(_showDanmaku()),
      '播放倍速': _showSpeedOptions,
      '换源 / 选集': _showEpisodes,
      widget.store.isFavorite(_title) ? '取消收藏' : '收藏': _toggleFavorite,
      if (_playback != null) '保存截图': _screenshot,
      if (Platform.isAndroid && !NakuDevice.isTV && widget.offlinePaths == null)
        '发送到电视': () => unawaited(_castCurrent()),
      if (_hasNext) '下一集': () => _changeEpisode(1),
      if (_adjacentEpisode(-1) != null) '上一集': () => _changeEpisode(-1),
      '画中画': () => unawaited(_togglePip()),
      if (NakuDevice.canDownload && widget.offlinePaths == null)
        '下载选集': _downloadCurrent,
    };
    final action = await showCinemaPlayerPanel<VoidCallback>(
      context: context,
      title: '播放控制',
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('播放工具')),
              for (final entry in actions.entries)
                ListTile(
                  title: Text(entry.key),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, entry.value),
                ),
            ],
          ),
        ),
      ),
    );
    if (mounted && !_closing) action?.call();
  }

  Widget _playbackTools({bool overlay = false}) {
    final playback = _playback;
    Widget action(String text, IconData icon, VoidCallback? onPressed) =>
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: overlay ? Colors.white : const Color(0xFFCCCCCC),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            minimumSize: const Size(0, 40),
            textStyle: const TextStyle(fontSize: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          label: Text(text),
        );
    final tracks = action(
      _usesNASPlayback ? '外挂字幕 / 播放器音轨' : '字幕与音轨',
      Icons.closed_caption_outlined,
      playback == null ? null : _showTracks,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (overlay)
          Wrap(
            spacing: 4,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_usesNASPlayback && _nasOptions != null)
                CinemaNASInlinePlaybackControls(
                  key: ValueKey(
                    'nas-inline:$_nasReference:${overlay ? 'overlay' : 'detail'}',
                  ),
                  onPlayerTracks: _showTracks,
                  options: _nasOptions!,
                  resolution: _nasResolution ?? _nasOptions!.defaultProfile,
                  audio: _nasAudio,
                  subtitle: _nasSubtitle,
                  bitrate: playback?.nasSession?.bitrate ?? 0,
                  enabled: !_closing,
                  onApply: (choice) =>
                      unawaited(_applyNASPlaybackChoice(choice)),
                ),
              action('倍速', Icons.speed, _showSpeedOptions),
              tracks,
              action(
                '弹幕',
                Icons.comment_outlined,
                playback?.danmaku == null ? null : _showDanmaku,
              ),
              if (!NakuDevice.isTV)
                action('画中画', Icons.picture_in_picture_alt, _togglePip),
              if (!overlay)
                action(
                  _fullscreen ? '退出全屏' : '全屏',
                  Icons.fullscreen,
                  _toggleFullscreen,
                ),
              action('换源 / 选集', Icons.swap_horiz, _showEpisodes),
            ],
          ),
        if (!overlay) ...[
          if (_usesNASPlayback && _nasOptions != null)
            CinemaNASInlinePlaybackControls(
              options: _nasOptions!,
              resolution: _nasResolution ?? _nasOptions!.defaultProfile,
              audio: _nasAudio,
              subtitle: _nasSubtitle,
              enabled: !_closing,
              onPlayerTracks: _showTracks,
              onApply: (choice) => unawaited(_applyNASPlaybackChoice(choice)),
            ),
          Wrap(
            spacing: 4,
            runSpacing: 2,
            children: [
              tracks,
              action(
                '弹幕',
                Icons.comment_outlined,
                playback?.danmaku == null ? null : _showDanmaku,
              ),
              if (Platform.isAndroid && !NakuDevice.isTV)
                action('发送到电视', Icons.cast, _castCurrent),
              action(
                widget.store.isFavorite(_title) ? '已收藏' : '收藏',
                Icons.bookmark_border,
                _toggleFavorite,
              ),
              if (NakuDevice.canDownload && widget.offlinePaths == null)
                action('下载选集', Icons.download_rounded, _downloadCurrent),
              action(
                '保存截图',
                Icons.photo_camera_outlined,
                playback == null ? null : _screenshot,
              ),
              action(
                '在线搜索字幕',
                Icons.search,
                playback == null ? null : _showOnlineSubtitles,
              ),
              action(
                _usesNASPlayback ? '清晰度与 NAS 播放设置' : '画质信息与处理',
                Icons.tune,
                playback == null && !_usesNASPlayback ? null : _showQuality,
              ),
              action('超分辨率', Icons.auto_awesome, _showSuperResolutionOptions),
              action(
                'NAS 用户配对',
                Icons.people_outline,
                () => showCinemaSyncSheet(context, coordinator: _together),
              ),
              if (widget.offlinePaths == null && !_usesNASPlayback)
                action('播放线路测速', Icons.network_check, () {
                  _showSourcePicker();
                  _probeRoutes();
                }),
              if (_canRetryDirect)
                action('启用视频直连并重试', Icons.network_check, _retryDirect),
            ],
          ),
        ],
      ],
    );
  }

  Widget _macPlaybackOptions() {
    final playback = _playback;
    return IconButton(
      key: const ValueKey('cinema-mac-playback-options'),
      tooltip: '播放选项',
      icon: const Icon(Icons.tune_rounded),
      onPressed: () async {
        final action = await showCinemaPlayerPanel<VoidCallback>(
          context: context,
          title: '播放选项',
          builder: (panel) {
            Widget entry(String label, IconData icon, VoidCallback? action) =>
                ListTile(
                  leading: Icon(icon, size: 19),
                  title: Text(label),
                  enabled: action != null,
                  trailing: const Icon(Icons.chevron_right, size: 17),
                  onTap: action == null
                      ? null
                      : () => Navigator.pop(panel, action),
                );
            final controller = playback?.danmaku;
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
              children: [
                if (playback != null)
                  StreamBuilder<double>(
                    stream: playback.player.stream.rate,
                    initialData: _rate,
                    builder: (_, snapshot) {
                      final rate = snapshot.data ?? _rate;
                      final lower = defaultPlaySpeedList
                          .where((r) => r < rate)
                          .lastOrNull;
                      final higher = defaultPlaySpeedList
                          .where((r) => r > rate)
                          .firstOrNull;
                      VoidCallback? change(double? value) => value == null
                          ? null
                          : () {
                              if (identical(_playback, playback))
                                unawaited(_setRate(value));
                            };
                      return Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(left: 16),
                            child: Text('播放速度'),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '减慢',
                                onPressed: change(lower),
                                icon: const Icon(Icons.remove),
                              ),
                              TextButton(
                                onPressed: change(1),
                                child: Text('$rate×'),
                              ),
                              IconButton(
                                tooltip: '加快',
                                onPressed: change(higher),
                                icon: const Icon(Icons.add),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                if (controller != null)
                  ListenableBuilder(
                    listenable: controller,
                    builder: (_, _) => SwitchListTile.adaptive(
                      title: const Text('显示弹幕'),
                      secondary: const Icon(Icons.comment_outlined, size: 19),
                      value: controller.enabled,
                      onChanged: controller.setEnabled,
                    ),
                  ),
                entry(
                  '字幕与音轨',
                  Icons.subtitles_outlined,
                  playback == null ? null : _showTracks,
                ),
                entry(
                  '画质',
                  Icons.high_quality_outlined,
                  playback == null && !_usesNASPlayback ? null : _showQuality,
                ),
                entry(
                  '弹幕设置',
                  Icons.tune,
                  playback == null ? null : _showDanmaku,
                ),
                const Divider(height: 12),
                ExpansionTile(
                  title: const Text('更多工具'),
                  leading: const Icon(Icons.more_horiz),
                  children: [
                    entry(
                      '场景书签',
                      Icons.bookmarks_outlined,
                      playback == null ? null : _showScenes,
                    ),
                    entry(
                      '在线搜索字幕',
                      Icons.search,
                      playback == null ? null : _showOnlineSubtitles,
                    ),
                    entry(
                      '超分辨率',
                      Icons.auto_awesome_outlined,
                      () => _showSuperResolutionOptions(
                        trigger: _macOptionsAnchor,
                      ),
                    ),
                    entry(
                      '保存截图',
                      Icons.photo_camera_outlined,
                      playback == null ? null : _screenshot,
                    ),
                    if (NakuDevice.canDownload && widget.offlinePaths == null)
                      entry('下载选集', Icons.download_outlined, _downloadCurrent),
                    entry(
                      'NAS 用户配对',
                      Icons.people_outline,
                      () =>
                          showCinemaSyncSheet(context, coordinator: _together),
                    ),
                    if (widget.offlinePaths == null && !_usesNASPlayback)
                      entry('播放线路测速', Icons.network_check, () {
                        _showSourcePicker();
                        _probeRoutes();
                      }),
                    if (_canRetryDirect)
                      entry('启用视频直连并重试', Icons.refresh, _retryDirect),
                  ],
                ),
              ],
            );
          },
        );
        if (mounted && !_closing) action?.call();
      },
    );
  }

  String get _subtitleEpisodeName {
    final episode = _episode;
    if (episode == null) return '';
    return _subtitleNameForEpisode(episode);
  }

  String _subtitleNameForEpisode(CinemaEpisode episode) {
    final filename = isNASMediaReference(episode.url)
        ? (parseNASMediaReference(episode.url)['path'] ?? '')
              .split('/')
              .last
              .split('\\')
              .last
        : '';
    return '${cinemaEpisodeLookupLabel(episode, title: _title)} $filename'
        .trim();
  }

  bool get _usesNASPlayback =>
      widget.offlinePaths == null &&
      _nasReference != null &&
      _nasReference ==
          _title.routes[_routeIndex].episodes
              .elementAtOrNull(_episodeIndex)
              ?.url;

  Future<void> _beforeTrackSelection(
    _CinemaPlayback playback,
    bool subtitle,
  ) async {
    if (subtitle) {
      playback.pendingSubtitle = null;
    } else {
      playback.pendingAudio = null;
    }
    await playback.trackRestore;
  }

  void _rememberPlaybackPreferences(
    _CinemaPlayback playback,
    CinemaPlaybackPreferences choice,
  ) {
    if (!identical(_playback, playback) || !_isCurrent(playback.generation)) {
      return;
    }
    if (choice.audio != null) playback.pendingAudio = null;
    if (choice.subtitle != null) playback.pendingSubtitle = null;
    playback.playbackPreferences =
        playback.playbackPreferences?.merge(choice) ?? choice;
    _sessionPlaybackPreferences = playback.playbackPreferences;
    playback.preferenceRevision++;
    unawaited(_persistProgress(playback));
  }

  void _restorePlaybackTracks(_CinemaPlayback playback) {
    if (!playback.ready ||
        !identical(_playback, playback) ||
        !_isCurrent(playback.generation) ||
        playback.pendingAudio == null && playback.pendingSubtitle == null) {
      return;
    }
    if (playback.trackRestore != null) {
      playback.recheckTracks = true;
      return;
    }
    playback.trackRestore = _applyPlaybackTracks(playback).whenComplete(() {
      playback.trackRestore = null;
      if (playback.recheckTracks) {
        playback.recheckTracks = false;
        _restorePlaybackTracks(playback);
      }
    });
  }

  Future<void> _applyPlaybackTracks(_CinemaPlayback playback) async {
    final player = playback.player;
    final tracks = player.state.tracks;
    final tv = player is CinemaTVNativePlayer ? player : null;
    final audio = playback.pendingAudio;
    bool current() =>
        identical(_playback, playback) && _isCurrent(playback.generation);
    if (audio != null && current()) {
      final available = tracks.audio
          .where(
            (t) =>
                t.id != 'auto' &&
                t.id != 'no' &&
                (tv?.supportsAudioTrack(t) ?? true),
          )
          .toList();
      final match = audio.match([
        for (final t in available)
          CinemaTrackPreference.describe(
            language: t.language,
            label: t.title,
            role: tv?.trackRole('audio', t.id),
          ),
      ]);
      if (audio.mode == 'auto' || match >= 0) {
        try {
          if (match >= 0 &&
              player.state.track.audio.id != available[match].id) {
            await player.setAudioTrack(available[match]);
          }
          if (identical(playback.pendingAudio, audio)) {
            playback.pendingAudio = null;
          }
        } catch (_) {
          // A track list can be replaced while the backend applies it.
        }
      }
    }
    final sub = playback.pendingSubtitle;
    if (sub == null || !current()) return;
    final available = player.state.tracks.subtitle
        .where(
          (t) =>
              t.id != 'auto' &&
              t.id != 'no' &&
              !t.uri &&
              !t.data &&
              (tv?.supportsSubtitleTrack(t) ?? true),
        )
        .toList();
    final match = sub.match([
      for (final t in available)
        CinemaTrackPreference.describe(
          language: t.language,
          label: t.title,
          role: tv?.trackRole('subtitle', t.id),
        ),
    ]);
    if (sub.mode == 'track' && match < 0) return;
    try {
      if (sub.mode != 'auto') {
        playback.subtitles?.beginManualSelection();
        final selected = sub.mode == 'off'
            ? SubtitleTrack.no()
            : available[match];
        playback.subtitles?.pinNativeSelection(selected);
        // Pin 'off' even when the backend currently has no text track; the
        // manifest may announce a default caption later.
        if (sub.mode == 'off' ||
            player.state.track.subtitle.id != selected.id) {
          await player.setSubtitleTrack(selected);
        }
      }
      if (identical(playback.pendingSubtitle, sub)) {
        playback.pendingSubtitle = null;
      }
    } catch (_) {
      // Retain the semantic intent if a later manifest supplies new tracks.
    }
  }

  void _listenTo(_CinemaPlayback playback, int generation) {
    bool current() => _isCurrent(generation) && identical(_playback, playback);
    void observeFailure(String message) {
      if (!current() || playback.completed) return;
      final kind = playbackFailureKind(message);
      if (kind == null) return;
      if (playback.ready && !playback.player.state.buffering) return;
      final at = playback.position;
      playback.fatalErrorTimer ??= Timer(
        Duration(seconds: kind == PlaybackFailureKind.network ? 6 : 3),
        () {
          playback.fatalErrorTimer = null;
          if (current() &&
              !playback.completed &&
              playback.position <= at &&
              (!playback.ready || playback.player.state.buffering)) {
            if (_original != null && !playback.firstFrameRendered) {
              _observeOriginalStartup(playback);
              final guard = playback.originalStartupGuard;
              if (!_originalStartupVisible ||
                  guard.foregroundSeconds < 12 ||
                  guard.hasRecentProgress) {
                return;
              }
            }
            playback.logStage('failed(kind=${kind.name})');
            _fail(
              generation,
              kind == PlaybackFailureKind.network
                  ? '视频网络连接失败，请重试、更换线路或在网络设置调整视频连接。'
                  : '当前视频无法打开，正在尝试其他线路。',
              failure: cinemaPlaybackFailure(message),
            );
          }
        },
      );
    }

    playback.subscriptions.addAll([
      playback.player.stream.tracks.listen((_) {
        if (!current()) return;
        _restorePlaybackTracks(playback);
        unawaited(playback.subtitles?.onEmbeddedTracksChanged());
      }),
      playback.player.stream.log.listen((event) {
        if (playback.useMpvOriginalFrameSignal &&
            event.text.trim() == 'first video frame after restart shown') {
          _handleFirstFrame(playback);
        }
        observeFailure(event.text);
      }),
      playback.player.stream.position.listen((position) {
        if (!current()) return;
        if (NakuDevice.isTV && playback.firstFrameRendered &&
            position > playback.position && !playback.completed) {
          // Use the actual decoded timeline. Manual Mini selections have
          // neither a route race nor the standard startup stopwatch.
          playback.subtitles?.sampleVideoCaptions(position);
        }
        if (position > playback.position &&
            _playbackNotice != null &&
            playback.ready) {
          setState(() => _playbackNotice = null);
        }
        if (position > playback.position &&
            playback.firstFrameRendered &&
            !playback.player.state.buffering &&
            _selection != null) {
          _recovery.progress(_currentRecoveryKey(_selection!));
          if (_recoveryTimer != null) {
            _recoveryTimer?.cancel();
            _recoveryTimer = null;
            setState(() {
              _loading = false;
              _playbackNotice = null;
            });
          }
        }
        if (playback.cloudSeekBuffer != null &&
            position > playback.position &&
            !playback.player.state.buffering &&
            playback.player.state.playing) {
          playback.cloudSeekBuffer!.progressed(position);
        }
        playback.position = position;
        if (playback.awaitingTransfer && playback.firstFrameRendered && playback.ready) {
          final player = playback.player;
          playback.transferProgress.sample(
            playback.presentationClock.elapsed, position,
            playing: player.state.playing && !player.state.buffering && _originalStartupVisible,
            rate: player.state.rate,
          );
          final visibleFrames = player is! CinemaTVNativePlayer ||
              playback.handoffFrames.observe(
                player.diagnostics.totalRendered, playback.presentationClock.elapsed,
                moving: playback.transferProgress.moving > Duration.zero,
              );
          if (playback.transferProgress.handoffReady && visibleFrames) {
            playback.awaitingTransfer = false;
            _bindPhone(playback);
            CinemaLanCast.instance.frames.presented(widget.title);
          }
        }
        if (_original != null && position > Duration.zero) {
          playback.lastOriginalPosition = position;
        }
        if (playback.ready &&
            (playback._adFallbackActive ||
                playback.player.state.playing &&
                    !playback.player.state.buffering)) {
          playback.skipMarkedAd(position);
          if (!playback._adFallbackActive && playback.skips != null) {
            _offerSkip(playback);
          }
        }
        if (NakuDevice.isTV &&
            playback.ready &&
            playback.player.state.playing &&
            !playback.player.state.buffering) {
          final now = DateTime.now();
          if (_tvNASLastProgress == null ||
              now.difference(_tvNASLastProgress!).inSeconds > 3) {
            _tvNASHealthySince = now;
          }
          _tvNASHealthySince ??= now;
          _tvNASLastProgress = now;
        }
        playback.cacheSession?.update(
          position,
          buffering:
              playback.player.state.buffering ||
              (!NakuDevice.isTV && _probingRoutes),
          rate: _rate,
        );
        if (NakuDevice.isTV) {
          _syncTVBackground(playback, generation);
        } else {
          _syncDesktopAndMobilePrefetch(playback);
        }
      }),
      playback.player.stream.buffering.listen((value) {
        if (!current()) return;
        _syncPauseCache(playback);
        if (value) playback.continuity.reset();
        if (NakuDevice.isTV && playback.danmaku != null) {
          final budget = playback.tvCommentBudget;
          if (!_comfort.adaptive || !playback.firstFrameRendered ||
              _tvSheetOpen || _manualPlaybackChanging || _tvTimeline.active ||
              _tvQuickSeek.value != null || _backgroundPaused || _loading ||
              !_pendingPlayIntent && !playback.player.state.playing) {
            budget.reset();
            playback.danmaku?.reduceLoad = false;
          } else {
            budget.buffering(playback.presentationClock.elapsed, value);
            playback.danmaku?.reduceLoad =
                budget.limited || playback.pressure.reduceOverlay;
          }
        }
        if (value && playback.tvExperienceTimer?.isActive == true) {
          playback.tvEarlyStall = true;
        }
        if (value) playback.cancelNextWarmup('当前视频正在缓冲，暂停下一集预热');
        playback.cacheSession?.update(
          playback.position,
          buffering: value || (!NakuDevice.isTV && _probingRoutes),
          rate: _rate,
        );
        if (value) _tvNASHealthySince = null;
        if (NakuDevice.isTV) _scheduleTVControlsHide();
        _syncDesktopAndMobilePrefetch(playback);
        _syncTVBackground(playback, generation);
        _syncTVActivity();
      }),
      playback.player.stream.playing.listen((playing) {
        if (!playing) unawaited(playback.mobileHold?.release());
        if (!current()) return;
        playback.watchdog.reset();
        if (!playing) playback.continuity.reset();
        if (playing) playback.transferred = false;
        _syncPauseCache(playback);
        _syncDesktopAndMobilePrefetch(playback);
        _syncTVActivity();
        if (NakuDevice.isTV) {
          if (!playing) {
            _tvNASHealthySince = null;
            unawaited(_persistProgress(playback));
          }
          _syncTVBackground(playback, generation);
          _scheduleTVControlsHide();
        }
        if (Platform.isAndroid && !NakuDevice.isTV) {
          unawaited(
            PipUtils.updateAndroidPIPActions(
              playing: playing,
              danmakuEnabled: false,
              width: playback.width,
              height: playback.height,
            ),
          );
        }
      }),
      playback.player.stream.buffer.listen((_) {
        if (!current()) return;
        if (NakuDevice.isTV) {
          _syncTVBackground(playback, generation);
        } else {
          _syncDesktopAndMobilePrefetch(playback);
        }
      }),
      playback.player.stream.volume.listen((volume) {
        if (!current() || !volume.isFinite || volume == _volume) return;
        _volume = volume.clamp(0, 100).toDouble();
        if (_volume <= 0) _stopEntranceSound();
        if (_volume > 0) _audibleVolume = _volume;
        _volumePersistence.update(_volume);
        _volumeSaveTimer?.cancel();
        _volumeSaveTimer = Timer(const Duration(milliseconds: 300), () {
          unawaited(_saveVolume());
        });
      }),
      playback.player.stream.duration.listen((duration) {
        if (!current()) return;
        // A truncated read can make the decoder report the available prefix
        // as the duration immediately before it signals EOF.
        if (_original == null || duration > playback.duration) {
          playback.duration = duration;
        }
        _updateReady(playback, generation);
      }),
      playback.player.stream.width.listen((width) {
        if (!current()) return;
        if (playback.width == (width ?? 0)) return;
        setState(() => playback.width = width ?? 0);
        _updateReady(playback, generation);
      }),
      playback.player.stream.height.listen((height) {
        if (!current()) return;
        if (playback.height == (height ?? 0)) return;
        setState(() => playback.height = height ?? 0);
        _updateReady(playback, generation);
      }),
      playback.player.stream.completed.listen((completed) {
        if (!current()) return;
        if (playback.completed == completed) return;
        if (completed && _original != null) {
          final expected =
              _originalLease?.containerDuration ?? playback.duration;
          final position = playback.position > Duration.zero
              ? playback.position
              : playback.lastOriginalPosition;
          if (expected >= const Duration(seconds: 30) &&
              expected - position > const Duration(seconds: 8)) {
            playback.position = position;
            _logOriginal(
              playback.originalAttempt ?? 0,
              'video-read',
              'status=early-eof positionMs=${position.inMilliseconds} durationMs=${expected.inMilliseconds}',
            );
            _fail(
              generation,
              '原画提前中断，正在恢复当前集。',
              failure: CinemaPlaybackFailure.transientNetwork,
              recoverCurrent: false,
            );
            return;
          }
        }
        final newlyCompleted = completed && !playback.completed;
        setState(() => playback.completed = completed);
        if (completed) unawaited(_persistProgress(playback));
        if (newlyCompleted &&
            _preferences.autoPlayNext &&
            !_together.following) {
          _changeEpisode(1);
        }
      }),
      playback.player.stream.error.listen((message) {
        if (!current()) return;
        if (playback.player is CinemaTVNativePlayer) {
          final code = int.tryParse(
            RegExp(r'（(\d+)）').firstMatch(message)?[1] ?? '',
          );
          final status = int.tryParse(
            RegExp(r'HTTP (\d{3})').firstMatch(message)?[1] ?? '',
          );
          _fail(
            generation,
            '当前视频无法解码或连接，正在检查同集线路。',
            failure: message.contains('音轨') || message.contains('音频')
                ? CinemaPlaybackFailure.format
                : message.contains('编码或色彩')
                ? CinemaPlaybackFailure.decoder
                : cinemaMedia3Failure(code, httpStatus: status),
          );
          return;
        }
        observeFailure(message);
        // libmpv emits decoder fallback and transient TCP errors here too.
        // Keep playback running; a log line alone does not prove termination.
        final explanation = PlayerErrorMapper.toActionableMessage(
          message,
          isBuffering: playback.player.state.buffering,
        );
        // Native messages can contain signed URLs; persist categories only.
        if (_preferences.showPlayerError) {
          setState(
            () => _playbackNotice = explanation ?? '播放器报告异常；若无法继续，可重试或更换线路。',
          );
        }
      }),
    ]);
  }

  void _observeNativeFirstFrame(_CinemaPlayback playback) {
    if (playback.firstFrameObserved || playback.useMpvOriginalFrameSignal) {
      return;
    }
    playback.firstFrameObserved = true;
    final testFrame = _original == null ? null : widget.originalFrameSignal;
    if (testFrame == null &&
        widget.videoSurfaceBuilder != null &&
        !(widget.castHandoff && playback.player is CinemaTVNativePlayer)) {
      // An injected surface has no texture. For cast receipts Media3's
      // independent frame event is still required, even with a test surface.
      playback.firstFrameRendered = true;
      return;
    }
    unawaited(
      (testFrame?.call(playback.player) ??
              (playback.player is CinemaTVNativePlayer
                  ? (playback.player as CinemaTVNativePlayer)
                        .waitUntilFirstFrameRendered
                  : playback.controller.waitUntilFirstFrameRendered))
          .then<void>(
            (_) {
              _handleFirstFrame(playback);
            },
            onError: (Object error, StackTrace _) {
              if (_isCurrent(playback.generation) &&
                  identical(_playback, playback) &&
                  (Platform.isMacOS ||
                      NakuDevice.isTV ||
                      (Platform.isAndroid && _original != null) || playback.androidNativeHls)) {
                _fail(
                  playback.generation,
                  '视频画面未能初始化，请重试或更换线路。',
                  failure: playback.androidNativeHls
                      ? CinemaPlaybackFailure.decoder
                      : CinemaPlaybackFailure.unknown,
                );
              }
            },
          ),
    );
  }

  CinemaPlaybackCandidate get _castSelection => CinemaPlaybackCandidate(
    title: widget.title,
    source: widget.source,
    routeIndex: widget.routeIndex,
    episodeIndex: widget.episodeIndex,
  );

  void _handleFirstFrame(_CinemaPlayback playback) {
    if (!_isCurrent(playback.generation) ||
        !identical(_playback, playback) ||
        playback.firstFrameRendered) {
      return;
    }
    playback.firstFrameTimer?.cancel();
    playback.originalStartupTimer?.cancel();
    playback.miniCompanion?.cancel();
    if (_original != null) {
      playback.fatalErrorTimer?.cancel();
      playback.fatalErrorTimer = null;
    }
    _releaseMiniBackup();
    if (NakuDevice.isTV) playback.presentationClock.start();
    setState(() => playback.firstFrameRendered = true);
    if (playback.ready) {
      _finishOriginalStartup(playback);
      if (NakuDevice.isTV) _showTVControls();
    } else if (NakuDevice.isTV && playback.player is CinemaTVNativePlayer) {
      _updateReady(playback, playback.generation);
      if (!_isCurrent(playback.generation) || !identical(_playback, playback)) return;
    }
    _recordFirstFrame(playback);
    if (widget.castHandoff && NakuDevice.isTV) {
      final sent = _castSelection;
      final target = cinemaRefreshedRoute(sent, playback.title);
      final direct = target?.routeIndex == playback.routeIndex &&
          target?.episodeIndex == playback.episodeIndex;
      // A catalog original may have no provider ID in common with its HD
      // fallback. Validate the request independently of its resolution.
      final fallback = !direct && !_manualRouteSelection && _original == null &&
          cinemaTVOriginalCastFallback(
            requestKey: _castOriginalFallbackKey,
            sent: sent,
            title: playback.title,
            routeIndex: playback.routeIndex,
            episodeIndex: playback.episodeIndex,
          );
      if (direct || fallback) {
        playback.awaitingTransfer = true;
        playback.presentationClock.start();
      }
    }
    if (_phoneBound) _bindPhone(playback);
    playback.logStage('first-frame-rendered');
  }

  void _observeOriginalStartup(_CinemaPlayback playback) {
    final read = _originalLease?.readActivity;
    final player = playback.player;
    playback.originalStartupGuard.observe(
      deliveredBytes: read?.bytes,
      readIdle: read?.idle,
      decoderInputs: player is CinemaTVNativePlayer
          ? player.diagnostics.queuedVideoInputs
          : null,
      videoTrackReady: playback.width > 0 && playback.height > 0,
    );
  }

  bool get _originalStartupVisible =>
      !_backgroundPaused &&
      !_windowControls.hidden &&
      !_windowControls.blocksPlayback &&
      !_tvSheetOpen &&
      !const {
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      }.contains(_presentationLifecycle);

  // Keep a single hardware decoder. The Mini may prepare a video-copy
  // playlist from its current input, but direct output stays attached until
  // a complete segment exists and there is still no sign of a frame.
  Future<void> _prepareMiniCompanion(
    _CinemaPlayback playback,
    OriginalSelection original,
    OriginalStream direct,
    int startSeconds,
  ) async {
    final guard = playback.originalStartupGuard;
    final token = playback.miniCompanion = CancelToken();
    final attempt = playback.originalAttempt ?? 0;
    bool active() =>
        !token.isCancelled &&
        _isCurrent(playback.generation) &&
        identical(_playback, playback) &&
        identical(_originalLease, direct) &&
        _miniRestart == null &&
        _recoveryTimer == null &&
        _pendingPlayIntent &&
        _originalStartupVisible &&
        !playback.firstFrameRendered &&
        (widget.store.extras['miniPlaybackMode'] ?? 'auto') == 'auto';
    _logOriginal(attempt, 'video-read', 'status=preparing-remux');
    OriginalStream? ready;
    try {
      ready = await _miniClient.open(
        original, token, (_) {},
        mode: 'remux',
        sharedOnly: true,
        position: Duration(seconds: startSeconds),
        pinned: _pinnedOriginalVersion,
      );
    } catch (_) {
      // The active reader and the original race still own recovery.
      return;
    }
    if (ready == null) return;
    var handedOff = false;
    try {
      // The first 2 seconds of a fast conversion can overlap the first
      // queued decoder buffers. Wait for the next fresh foreground samples.
      for (var i = 0; i < 24 && active(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!active()) return;
        _observeOriginalStartup(playback);
        if (!guard.canWarmMini) return;
        if (!guard.canPromoteMini) continue;
        final selection = _selection;
        if (selection == null || ready.miniMode != 'remux') return;
        _logOriginalDecode(playback, 'handoff-remux');
        playback.originalStartupTimer?.cancel();
        handedOff = true;
        await _playEpisode(
          selection.routeIndex,
          selection.episodeIndex,
          title: selection.title,
          source: selection.source,
          resumeAt: startSeconds,
          automatic: true,
          original: original,
          preparedOriginal: (selection: original, stream: ready),
          playWhenReady: _pendingPlayIntent,
        );
        return;
      }
    } finally {
      if (!handedOff) await ready.close();
    }
  }

  void _watchOriginalDecode(
    _CinemaPlayback playback,
    OriginalSelection original,
    int startSeconds,
  ) {
    playback.originalAttempt = _originalAttempts[original.edition.hash];
    final leased = _originalLease;
    if (NakuDevice.isTV && original.edition.online?.miniTicket != null &&
        leased != null && leased.miniInterrupted != null) {
      unawaited(leased.miniInterrupted!.then((_) =>
          _recoverLostMini(playback, original, leased)));
    }
    playback.originalDecodeClock = monotonic.clock.stopwatch()..start();
    _logOriginalDecode(playback, 'starting');
    final guard = playback.originalStartupGuard;
    var requestedLinear = false;
    playback.originalStartupTimer = Timer.periodic(const Duration(seconds: 1), (
      timer,
    ) {
      if (!_isCurrent(playback.generation) ||
          !identical(_playback, playback) ||
          playback.firstFrameRendered) {
        timer.cancel();
        return;
      }
      final foreground = _originalStartupVisible;
      if (foreground) _observeOriginalStartup(playback);
      if (foreground && !requestedLinear && _originalLease?.slowDecoderIndex == true &&
          playback.player is CinemaTVNativePlayer) {
        requestedLinear = true;
        final native = playback.player as CinemaTVNativePlayer;
        unawaited(native.deferBlockedIndex().catchError((Object _) {
          // The active indexed reader and normal startup guard remain valid.
        }));
      }
      final cloudStarved = _macCloud(original.edition) &&
          playback.cloudWatch.stalled(
            now: playback.originalDecodeClock!.elapsed,
            position: playback.position,
            waiting: foreground && _pendingPlayIntent,
            read: _originalLease?.readActivity,
            requiredMbps: _originalLease?.startup?.mediaMbps,
            firstFrame: false,
          );
      final decision = guard.tick(
        foreground: foreground,
        backupReady: _originalRace?.hasPreparedBackup == true,
        primed: _originalLease?.hasPrimedMedia == true,
        awaitingBytesWithHealthyBackup: !_pinnedOriginalVersion &&
            (_originalLease?.readActivity?.pending ?? 0) > 0 &&
            _originalRace?.hasSustainableBackup == true,
        neededMbps: _originalLease?.startup?.mediaMbps,
      );
      final activeLease = _originalLease;
      final miniUnderfed = activeLease?.miniMode == 'direct' &&
          guard.miniUnderfed(
            pending: (activeLease?.readActivity?.pending ?? 0) > 0,
            neededMbps: activeLease?.startup?.mediaMbps,
          );
      if (decision == null && !cloudStarved) {
        final lease = activeLease;
        if (foreground && (guard.foregroundSeconds == 4 ||
            guard.foregroundSeconds == 12)) {
          _logOriginalDecode(playback, 'waiting');
        }
        if (playback.miniCompanion == null &&
            foreground && _pendingPlayIntent && _miniEnabled &&
            (widget.store.extras['miniPlaybackMode'] ?? 'auto') == 'auto' &&
            _miniRestart == null &&
            playback.player is CinemaTVNativePlayer &&
            lease != null && lease.miniSharedInput &&
            lease.miniMode == 'direct' && guard.canWarmMini && !miniUnderfed &&
            miniAllowCompanion(original.edition.online)) {
          unawaited(_prepareMiniCompanion(playback, original, lease, startSeconds));
        }
        if (!foreground || !guard.canWarmMini || !_pendingPlayIntent) {
          playback.miniCompanion?.cancel();
        }
        return;
      }
      timer.cancel();
      playback.miniCompanion?.cancel();
      final read = _originalLease?.readActivity;
      final constrained = decision == CinemaOriginalStartupTimeout.insufficientSupply;
      playback.keepOriginalForRetry = constrained && !cloudStarved;
      if (cloudStarved) {
        _slowCloudMirrors.remember(original.edition);
        _originalEngine.noteStarvation(original);
        _recordUhd(original, stable: false);
      }
      if (miniUnderfed) _starvedMiniRelease = _miniHintKey(original);
      final awaitingMiniSegments = _originalLease?.miniOffset != null &&
          read != null && read.bytes == 0;
      final waitingForData = awaitingMiniSegments || cloudStarved || constrained || miniUnderfed ||
          decision == CinemaOriginalStartupTimeout.noProgress &&
          read != null &&
          read.pending > 0 &&
          (read.bytes == 0 || read.idle >= const Duration(seconds: 5));
      _logOriginal(
        playback.originalAttempt ?? 0,
        'decode',
        'status=startup-timeout reason=${awaitingMiniSegments ? 'mini-no-segments' : miniUnderfed ? 'mini-supply' : decision?.name ?? 'cloud-starvation'} '
            'foregroundSeconds=${guard.foregroundSeconds}',
      );
      _fail(
        playback.generation,
        waitingForData ? '原画一直等不到后续数据，正在查找同集其他版本。' : '原画未显示首帧，正在查找同集其他版本。',
        failure: waitingForData
            ? CinemaPlaybackFailure.transientNetwork
            : CinemaPlaybackFailure.decoder,
      );
    });
  }

  void _logOriginalDecode(
    _CinemaPlayback playback,
    String status, {
    CinemaPlaybackFailure? failure,
  }) {
    final attempt = playback.originalAttempt;
    final clock = playback.originalDecodeClock;
    if (attempt == null || clock == null) return;
    final read = _originalLease?.readActivity;
    if (read != null && status != 'starting') {
      _logOriginal(
        attempt,
        'video-read',
        'status=$status requests=${read.requests} bytes=${read.bytes} '
            'pending=${read.pending} idleMs=${read.idle.inMilliseconds}',
      );
    }
    _logOriginal(
      attempt,
      'decode',
      'status=$status ms=${clock.elapsedMilliseconds}'
          '${failure == null ? '' : ' reason=${failure.name}'}',
    );
  }

  void _recordFirstFrame(_CinemaPlayback playback) {
    final clock = playback.firstFrameWatch;
    if (clock == null ||
        _error != null ||
        !playback.ready ||
        !playback.firstFrameRendered) {
      return;
    }
    playback.firstFrameWatch = null;
    playback.presentationClock.start();
    if (NakuDevice.isTV && !_preferences.privateMode && _original == null &&
        _source.kind == CinemaSourceKind.maccms && playback.player is CinemaTVNativePlayer) {
      final source = _source.id;
      final network = _ordinaryNetworkRevision;
      final ms = clock.elapsedMilliseconds;
      playback.tvExperienceTimer = Timer(const Duration(seconds: 7), () {
        if (!mounted || _closing || !identical(playback, _playback) ||
            _preferences.privateMode || _mediaNetwork.revision != network ||
            !playback.player.state.playing) return;
        CinemaTVRouteExperience.shared.record(network, source, DateTime.now(),
            width: playback.width, height: playback.height,
            firstFrameMs: ms, stalled: playback.tvEarlyStall);
      });
    }
    // Android's mpv surface can report a resize before it presents a frame.
    // Its dimensions confirm video, while Media3 and the Mac texture also
    // provide a rendered-frame signal.
    final rendered =
        Platform.isMacOS ||
        playback.player is CinemaTVNativePlayer ||
        playback.useMpvOriginalFrameSignal;
    _health.observe(
      _source,
      ok: true,
      media: true,
      confirmedVideo: true,
      firstFrameMs: rendered ? clock.elapsedMilliseconds : null,
      stage: rendered ? CinemaMediaStage.firstFrame : null,
    );
  }

  void _syncPauseCache(_CinemaPlayback playback) {
    if (!Platform.isMacOS || !identical(_playback, playback) || _closing) {
      return;
    }
    final state = playback.player.state;
    playback.pauseCache?.update(
      playing: state.playing,
      buffering: state.buffering,
      ready: playback.ready,
      lowPowerMode: MacOSPlaybackPower.instance.lowPowerMode,
      backgrounded:
          _windowControls.hidden ||
          _backgroundPaused ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused,
      enabled: _cache.preferences.pauseEconomy,
    );
  }

  void _pauseCachePreferencesChanged() {
    final playback = _playback;
    if (playback == null || _closing) return;
    _syncPauseCache(playback);
    _syncDesktopAndMobilePrefetch(playback);
  }

  void _finishOriginalStartup(_CinemaPlayback playback) {
    if (_original == null) return;
    _logOriginalDecode(playback, 'first-frame');
    playback.cloudWatch.reset();
    playback.originalStartupTimer?.cancel();
    final race = _originalRace;
    if (race == null || playback.reserveLimit != null) return;
    playback.presentationClock.start();
    // The player owns the selected stream. Keep only the existing warm
    // alternate (never a second decoder) until movement and buffer agree.
    playback.reserveLimit = Timer(const Duration(seconds: 24), () {
      if (_isCurrent(playback.generation) && identical(playback, _playback) &&
          identical(race, _originalRace)) {
        _closeOriginalRace();
      }
    });
  }

  void _syncFirstFrameTimeout(_CinemaPlayback playback) {
    final limit = playback.firstFrameTimeout;
    if (limit == null || playback.firstFrameRendered) return;
    if ((Platform.isMacOS || NakuDevice.isTV) &&
        (_windowControls.hidden ||
            (_presentationLifecycle != null &&
                _presentationLifecycle != AppLifecycleState.resumed))) {
      playback.firstFrameTimer?.cancel();
      playback.firstFrameTimer = null;
      return;
    }
    playback.firstFrameTimer ??= Timer(limit, () {
      if (_isCurrent(playback.generation) &&
          identical(_playback, playback) &&
          !playback.firstFrameRendered) {
        _fail(
          playback.generation,
          '视频已有媒体信息，但未能显示首帧，请重试或更换线路。',
          failure: playback.androidNativeHls
              ? CinemaPlaybackFailure.decoder : CinemaPlaybackFailure.unknown,
        );
      }
    });
  }

  void _updateReady(_CinemaPlayback playback, int generation) {
    if (!_isCurrent(generation) ||
        playback.ready ||
        !playback.opened) {
      return;
    }
    final original = _original;
    if (NakuDevice.isTV && playback.player is CinemaTVNativePlayer) {
      // Media3 may announce a provisional size before it renders anything.
      // Read both dimensions from one snapshot, never two separate callbacks.
      final frame = playback.player.state;
      playback.width = frame.width ?? 0;
      playback.height = frame.height ?? 0;
      if (!playback.firstFrameRendered) {
        if (original == null && playback.width > 0 && playback.height > 0) {
          _loadTimer?.cancel();
          playback.firstFrameTimeout ??= Duration(
            seconds: _hasShowAlternative(_selection, verified: true) ? 12 : 30,
          );
          _syncFirstFrameTimeout(playback);
        }
        return;
      }
    }
    if (playback.width <= 0 || playback.height <= 0) return;
    if (original != null) {
      // Mini has already checked the source track. A compatible transcode
      // describes only this TV's output and must never poison the source cache.
      final mode = NakuDevice.isTV ? _originalLease?.miniMode : null;
      if (mode != 'hd' && mode != 'hevc') {
        _originalEngine.record(
          original.matches,
          original.edition,
          CinemaVideoMetadata(playback.width, playback.height, ''),
        );
        final online = original.edition.online;
        final file = online?.cloud;
        if (online?.miniSupplemental == true &&
            (!online!.verifiedMiniAlternative ||
                online.resolution != '${playback.width}×${playback.height}')) {
          _fail(generation, '此文件的实际画质与预检不一致。', failure: CinemaPlaybackFailure.format);
          return;
        }
        if (file?.supplemental == true && !cinemaVerifiedQuarkSupplement(
          file, playback.width, playback.height,
        )) {
          _fail(generation, '此文件的实际画质与预检不一致。', failure: CinemaPlaybackFailure.format);
          return;
        }
        if (online?.supplemental != true &&
            (!_pinnedOriginalVersion || original.edition.online!=null) &&
            !original.edition.acceptsOriginalFrame(playback.width, playback.height)) {
          _fail(generation, '此版本实测画质与原画不符。', failure: CinemaPlaybackFailure.format);
          return;
        }
      }
    } else if (_requireMeasuredFullHD &&
        CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 0,
          width: playback.width,
          height: playback.height,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        ).exactFullHD == false) {
      _fail(
        generation,
        '实际画质与实测 1080p 不符，正在查找同集线路。',
        failure: CinemaPlaybackFailure.format,
      );
      return;
    }
    playback.ready = true;
    // Give a newly opened track its own grace period for first presentation.
    playback.cloudWatch.reset();
    unawaited(_restoreSkips(playback));
    _restorePlaybackTracks(playback);
    if (original != null && !playback.firstFrameRendered) {
      _logOriginalDecode(playback, 'video-track-ready');
    }
    if (playback.firstFrameRendered) _finishOriginalStartup(playback);
    _syncPauseCache(playback);
    if (original == null &&
        (_usesMacCinemaLayout || NakuDevice.isTV || playback.androidNativeHls) &&
        widget.videoSurfaceBuilder == null &&
        !playback.firstFrameRendered) {
      playback.firstFrameTimeout = Duration(
        seconds: _hasShowAlternative(_selection, verified: true) ? 12 : 30,
      );
      _syncFirstFrameTimeout(playback);
    }
    playback.bufferMonitor.start();
    unawaited(playback.danmaku?.loadAutomatic());
    // A cached caption is available immediately, before MPV's asynchronous
    // open has necessarily loaded a video. Add it only once the video exists.
    unawaited(
      playback.subtitles!.load(
        onNotice: (message) {
          if (_isCurrent(generation) && identical(_playback, playback)) {
            setState(() => _playbackNotice = message);
          }
        },
      ),
    );
    _recordFirstFrame(playback);
    if (NakuDevice.isTV) {
      _tvCurrentProbePending = true;
    } else {
      _warmTimer = Timer(const Duration(seconds: 12), () {
        if (_isCurrent(generation) && !playback.player.state.buffering) {
          if (_original == null &&
              _qualityMode != CinemaPlaybackQuality.ultraHD) {
            unawaited(_probeCurrent(playback, generation));
          }
        }
      });
    }
    if (_episode != null) {
      unawaited(_together.updateMedia(_syncOwner, _title, _episode!));
    }
    if (_superResolution != SuperResolutionMode.off) {
      unawaited(_applyShader(_superResolution, save: false));
    }
    playback.logStage(
      'video-ready(width=${playback.width},height=${playback.height})',
    );
    _loadTimer?.cancel();
    playback.watchdogTimer = Timer.periodic(
      Duration(seconds: original == null ? 3 : 2),
      (_) {
        if (!_isCurrent(generation) || _error != null) return;
        final state = playback.player.state;
        if (!playback.continuityReported && playback.firstFrameRendered &&
            original == null &&
            widget.offlinePaths == null &&
            _source.id != cinemaNASSource.id &&
            !_title.isDirectMedia) {
          playback.continuity.sample(
            playback.presentationClock.elapsed, playback.position,
            playing: state.playing && !state.buffering && !playback.completed && _originalStartupVisible,
            rate: state.rate,
          );
          if (playback.continuity.sustained) {
            playback.continuityReported = true;
            playback.logStage('continuous-position-120s');
            _health.sustainedPlayback(_source);
          }
        }
        if (!playback.firstFrameRendered ||
            playback.completed ||
            _backgroundPaused ||
            _windowControls.blocksPlayback ||
            _tvSheetOpen ||
            _loading ||
            _manualPlaybackChanging ||
            _miniRestart != null ||
            _tvTimeline.active ||
            _tvQuickSeek.value != null) {
          playback.originalStall.reset();
          if (playback.firstFrameRendered) playback.cloudWatch.reset();
          playback.supplyForecast.reset();
          playback.originalProgress.reset();
          playback.resetPressure();
          playback.watchdog.reset();
          return;
        }
        final diagnostics = switch (playback.player) {
          CinemaTVNativePlayer native => native.diagnostics,
          _ => null,
        };
        final buffered = diagnostics?.aheadMs;
        final ahead = buffered == null
            ? state.buffer - playback.position
            : Duration(milliseconds: buffered);
        final expected =
            state.playing || (state.buffering && _pendingPlayIntent);
        final automatic = !NakuDevice.isTV || _comfort.adaptive;
        if (!automatic && playback.danmaku?.reduceLoad == true) {
          playback.tvCommentBudget.reset();
          playback.danmaku?.reduceLoad = false;
        }
        if (automatic) {
          if (expected && diagnostics == null) unawaited(playback.sampleMpv());
          final pressure = playback.pressure;
          pressure.sample(
            now: playback.presentationClock.elapsed,
            position: playback.position,
            ahead: ahead,
            playing: expected,
            buffering: state.buffering,
            rate: state.rate,
            lost: diagnostics?.totalDropped ?? playback.mpvDropped,
            shown: diagnostics?.totalRendered,
            fps: diagnostics?.fps ?? playback.sourceFps,
          );
          if (NakuDevice.isTV && playback.danmaku != null) {
            playback.tvCommentBudget.sample(
              playback.presentationClock.elapsed,
              healthy: state.playing && !state.buffering &&
                  !pressure.holdPrefetch && !pressure.reduceOverlay,
            );
          }
          final thinComments = pressure.reduceOverlay ||
              (NakuDevice.isTV && playback.tvCommentBudget.limited);
          playback.danmaku?.reduceLoad = thinComments;
          if (NakuDevice.isTV && !pressure.holdPrefetch && !thinComments &&
              !_preferences.privateMode && _tvMetadataAllowed(playback) &&
              playback.player is CinemaTVNativePlayer &&
              state.playing && !state.buffering &&
              (diagnostics?.drops ?? 0) == 0) {
            final at = playback.position;
            unawaited(playback.tvRecentFrames.sample(
              now: playback.presentationClock.elapsed,
              position: at,
              capture: () => playback.player.safeScreenshot(format: 'image/jpeg-preview'),
              current: () => _isCurrent(generation) &&
                  identical(_playback, playback) && !_preferences.privateMode &&
                  (playback.position - at).abs() < const Duration(seconds: 1),
            ));
          }
          if (pressure.holdPrefetch) {
            playback.cacheSession?.backgroundPrefetchAllowed = false;
            playback.cancelNextWarmup('优先保证当前播放');
          }
          final mode = _originalLease?.miniMode;
          if (original != null &&
              mode != null &&
              !playback.modeRemembered &&
              pressure.stable) {
            _miniExperience.success(
              _miniHintKey(original),
              mode,
              DateTime.now(),
            );
            playback.modeRemembered = true;
          }
        }
        if (original != null) {
          var depletedWithBackup = false;
          if (Platform.isMacOS && !_pinnedOriginalVersion &&
              playback.firstFrameRendered && !playback.completed) {
            final elapsed = playback.presentationClock.elapsed;
            final forecast = playback.supplyForecast;
            final depleted = forecast.sample(elapsed:elapsed, position:playback.position,
              ahead:ahead, playing:expected, buffering:state.buffering, rate:state.rate);
            final last = playback.lastForecastWarm;
            if (!(_quarkPlaybackOnly && _macCloud(original.edition)) &&
                forecast.atRisk && _originalRace == null &&
                (last == null || elapsed-last > const Duration(seconds:30))) {
              final reserve = _nextOriginal();
              if (reserve != null && reserve.matches.work.key == original.matches.work.key) {
                playback.lastForecastWarm = elapsed;
                final race = _startOriginalRace(reserve,playback.position);
                race.prepareStandby();
                playback.reserveLimit?.cancel();
                playback.reserveLimit = Timer(const Duration(seconds:20),(){
                  if (identical(race,_originalRace) && identical(playback,_playback)) _closeOriginalRace();
                });
              }
            }
            depletedWithBackup = depleted && _originalRace?.hasSustainableBackup == true;
          }
          if (_originalRace != null && playback.reserveLimit != null) {
            playback.originalProgress.sampleOriginal(
              playback.presentationClock.elapsed,
              playback.position,
              playing: state.playing && !state.buffering,
              rate: state.rate,
              needsFrameCounter: diagnostics != null,
              rendered: diagnostics?.totalRendered,
            );
            if (!playback.supplyForecast.atRisk &&
                playback.originalProgress.releaseReserve(ahead, state.rate)) {
              _recordUhd(original, stable: true);
              playback.reserveLimit?.cancel();
              _closeOriginalRace();
            }
          }
          final miniRead = NakuDevice.isTV && _originalLease?.miniMode == 'direct'
              ? _originalLease?.readActivity : null;
          final reason = playback.originalStall.sample(
            now: DateTime.now(),
            television: NakuDevice.isTV,
            awaitingRefill: diagnostics?.waitingForNativeRefill == true,
            readingMini: miniRead != null && miniRead.pending > 0 &&
                miniRead.bytes > 0 && miniRead.idle < const Duration(milliseconds: 1500),
            position: playback.position,
            expectedPlaying:
                state.playing ||
                (state.buffering && _pendingPlayIntent && !_manualPlaybackChanging),
            buffering: state.buffering,
            bufferedAhead: ahead,
            renderedFrames: diagnostics?.totalRendered,
            droppedFrames: diagnostics?.totalDropped,
            decoderInputs: diagnostics?.queuedVideoInputs,
            playbackRate: state.rate,
            videoFrameRate: diagnostics?.fps,
          );
          final cloudStarved = _macCloud(original.edition) &&
              playback.cloudWatch.stalled(
                now: playback.presentationClock.elapsed,
                position: playback.position,
                waiting: _originalStartupVisible && expected && state.buffering,
                read: _originalLease?.readActivity,
                requiredMbps: _originalLease?.startup?.mediaMbps,
                firstFrame: true,
              );
          if (reason != null || cloudStarved || depletedWithBackup || (automatic && playback.pressure.overloaded)) {
            final starved = cloudStarved || depletedWithBackup || reason == OriginalStallReason.starvation;
            if (starved && _macCloud(original.edition)) {
              _slowCloudMirrors.remember(original.edition);
            }
            if (starved){
              // A direct stream that really played can recover in the same
              // format. Only a stranded preview warrants changing the reader.
              if (miniRead != null && original.edition.online?.miniTicket != null &&
                  (diagnostics?.totalRendered ?? 2) <= 1) {
                _starvedMiniRelease = _miniHintKey(original);
              }
              _originalEngine.noteStarvation(original);
              _recordUhd(original,stable:false);
            }
            _logOriginal(
              playback.originalAttempt ?? 0,
              starved ? 'video-read' : 'decode',
              'status=playback-stall reason=${reason?.name ?? (starved ? 'starvation' : 'sustained-drops')} aheadMs=${ahead.inMilliseconds}',
            );
            _fail(
              generation,
              starved ? '原画持续缓冲，正在查找同集其他版本。' : '原画持续掉帧，正在查找同集其他版本。',
              failure: starved
                  ? CinemaPlaybackFailure.transientNetwork
                  : CinemaPlaybackFailure.decoder,
              recoverCurrent: false,
            );
            return;
          }
        }
        if (original == null &&
            automatic &&
            widget.offlinePaths == null &&
            !playback.title.isDirectMedia) {
          final reason = playback.originalStall.sample(
            now: DateTime.now(),
            position: playback.position,
            expectedPlaying: expected,
            buffering: state.buffering,
            bufferedAhead: ahead,
            renderedFrames: diagnostics?.totalRendered,
            droppedFrames: diagnostics?.totalDropped,
            decoderInputs: diagnostics?.queuedVideoInputs,
            playbackRate: state.rate,
            videoFrameRate: diagnostics?.fps,
          );
          if (reason != null || playback.pressure.overloaded) {
            final data = reason == OriginalStallReason.starvation;
            playback.logStage(data ? 'low-buffer' : 'decoder-pressure');
            _fail(
              generation,
              data ? '缓冲不足，正在恢复同集播放' : '持续掉帧，正在调整播放方式',
              failure: data
                  ? CinemaPlaybackFailure.transientNetwork
                  : CinemaPlaybackFailure.decoder,
              recoverCurrent: data,
            );
            return;
          }
        }
        if (_biliQuality?.starved(
              now: playback.presentationClock.elapsed,
              position: playback.position,
              waiting: state.buffering && expected && _pendingPlayIntent,
            ) == true &&
            _lowerBiliQuality(generation)) {
          return;
        }
        if (playback.watchdog.sample(
          now: DateTime.now(),
          position: playback.position,
          playing: state.playing,
          completed: playback.completed,
        )) {
          _fail(
            generation,
            '视频已连续 30 秒没有播放进展，请重试或更换线路。',
            failure: CinemaPlaybackFailure.transientNetwork,
            recoverCurrent: original == null,
          );
        }
      },
    );
    setState(() => _loading = false);
    if (NakuDevice.isTV) {
      _showTVControls();
      _syncTVBackground(playback, generation);
    } else if (_automaticProbePending) {
      _automaticProbePending = false;
      unawaited(_probeRoutes(automatic: true));
    }
  }

  bool _hasShowAlternative(
    CinemaPlaybackCandidate? selection, {
    bool verified = false,
  }) {
    if (selection == null || _attempts.exhausted) return false;
    final legacyShow =
        Platform.isMacOS &&
        _autoBestRoute &&
        !_manualRouteSelection &&
        widget.offlinePaths == null &&
        cinemaVarietyCategory(selection.title.category);
    if (!_ordinaryDirect && !legacyShow) return false;
    return _catalogue
        .matching(selection)
        .any(
          (c) =>
              c.episode.url != selection.episode.url &&
              !_attempts.contains(c) &&
              !_refusedRoutes.contains(_mediaRouteKey(c)) &&
              _allowsOrdinaryFallback(c) &&
              (!verified ||
                  legacyShow ||
                  _canReuseMeasurement(_probeResults[c.key])),
        );
  }

  Future<void> _reopenSavedAfterFailure(
    CinemaPlaybackCandidate saved,
    int generation,
    String message,
    CinemaPlaybackFailure failure,
  ) async {
    _refreshingAddressGeneration = generation;
    final position = _positionForEpisode(saved.routeIndex, saved.episodeIndex);
    final fresh = await _refreshSavedAddress(saved);
    if (!_isCurrent(generation)) return;
    _refreshingAddressGeneration = null;
    if (fresh == null) {
      _fail(generation, message, failure: failure);
      return;
    }
    await _playEpisode(
      fresh.routeIndex,
      fresh.episodeIndex,
      title: fresh.title,
      source: fresh.source,
      resumeAt: position,
      automatic: true,
      playWhenReady: _pendingPlayIntent,
    );
  }

  // Reopen just this BV/CID, preserving its timeline, before considering
  // another upload. A user selection or a new episode gets a fresh ladder.
  bool _lowerBiliQuality(int generation) {
    final quality = _biliQuality;
    final current = _selection;
    if (quality == null ||
        !_isCurrent(generation) ||
        current == null ||
        !isCinemaPublicVideo(current.episode.url) ||
        !quality.downgrade()) {
      return false;
    }
    final position = _positionForEpisode(current.routeIndex, current.episodeIndex);
    unawaited(_playEpisode(
      current.routeIndex,
      current.episodeIndex,
      title: current.title,
      source: current.source,
      resumeAt: position,
      automatic: true,
      playWhenReady: _pendingPlayIntent,
      selectionNotice: 'B 站 · 正在调整画质',
      biliQuality: quality,
    ));
    return true;
  }

  void _fail(
    int generation,
    String message, {
    CinemaPlaybackFailure failure = CinemaPlaybackFailure.unknown,
    bool recoverCurrent = true,
  }) {
    if (!_isCurrent(generation) ||
        _miniRestart != null ||
        _recoveryTimer != null ||
        _refreshingAddressGeneration == generation)
      return;
    _playback?.miniCompanion?.cancel();
    if (NakuDevice.isTV) _forgetTVResume();
    _cancelTVBackground('当前播放正在恢复', reset: true);
    if (NakuDevice.isTV && _tvSheetOpen) {
      _tvDeferredFailure = (
        generation: generation,
        message: message,
        failure: failure,
      );
      return;
    }
    final selection = _selection;
    final currentPlayer = _playback;
    if (_miniSeekBackup != null && selection != null) {
      unawaited(_advanceAfterFailure(message));
      return;
    }
    if ((failure == CinemaPlaybackFailure.transientNetwork ||
            failure == CinemaPlaybackFailure.decoder ||
            failure == CinemaPlaybackFailure.format) &&
        _lowerBiliQuality(generation)) {
      return;
    }
    if (selection != null && currentPlayer?.androidNativeHls == true &&
        _mobileMpvSelection != selection.key &&
        (failure == CinemaPlaybackFailure.decoder || failure == CinemaPlaybackFailure.format)) {
      _mobileMpvSelection = selection.key;
      unawaited(_playEpisode(
        selection.routeIndex, selection.episodeIndex,
        title: selection.title, source: selection.source,
        resumeAt: _positionForEpisode(selection.routeIndex, selection.episodeIndex),
        automatic: true, playWhenReady: _pendingPlayIntent,
      ));
      return;
    }
    if (widget.offlinePaths == null && _original == null) {
      final started = _playback?.firstFrameRendered == true;
      _health.observe(
        _source,
        ok: false,
        media: true,
        stage: started ? CinemaMediaStage.playback : CinemaMediaStage.startup,
        reason: switch (failure) {
          CinemaPlaybackFailure.accessDenied => '访问被拒绝',
          CinemaPlaybackFailure.unavailable => '地址不可用',
          CinemaPlaybackFailure.decoder => '解码失败',
          CinemaPlaybackFailure.format => '格式不兼容',
          CinemaPlaybackFailure.transientNetwork => '传输中断',
          CinemaPlaybackFailure.unknown => started ? '视频未能继续' : '未能出画',
        },
      );
    }
    if (NakuDevice.isTV && _original == null) {
      _mediaProbe.invalidate();
      final uri = Uri.tryParse(_playback?.mediaUrl ?? '');
      if (uri != null && uri.hasAuthority) {
        _mediaProbe.transport.router?.invalidate(uri);
      }
    }
    if (_original != null) {
      final playback = _playback;
      if (playback != null && !playback.firstFrameRendered) {
        _logOriginalDecode(playback, 'failed', failure: failure);
      }
      // Use the same rendition once for each compatible conversion. A
      // stalled network should move to the warm backup, not start re-encoding.
      final lease = _originalLease;
      if (_tvAutoCloud && lease?.miniMode != null &&
          failure == CinemaPlaybackFailure.transientNetwork) {
        _tvNeedsFreshTicket = true;
      }
      final raw = _originalEngine.measured(_original!.matches, _original!.edition);
      final belowUhd = raw != null && !_original!.edition.acceptsOriginalFrame(raw.width, raw.height) &&
          _original?.edition.online?.verifiedMiniAlternative != true;
      if (lease != null && !belowUhd &&
          selection != null &&
          _miniEnabled &&
          (failure == CinemaPlaybackFailure.decoder ||
              failure == CinemaPlaybackFailure.format)) {
        final mode = miniRetryMode(
          lease.miniMode,
          decoder: failure == CinemaPlaybackFailure.decoder,
        );
        if (mode != null &&
            _miniExperience.attempt(_miniHintKey(_original!), mode)) {
          if (playback?.firstFrameRendered == true && lease.miniMode != null) {
            _miniUndo = (
              hash: _original!.edition.hash,
              mode: lease.miniMode!,
              key: selection.key,
            );
          }
          unawaited(
            _restartMini(
              selection,
              _original!,
              mode,
              _positionForEpisode(_routeIndex, _episodeIndex),
              generation,
            ),
          );
          return;
        }
      }
      // A failure of the byte path can use the already prepared copy of
      // this episode. A decoder failure gets a restart on the same bytes.
      final readyAlternative =
          failure == CinemaPlaybackFailure.transientNetwork &&
          (!_pinnedOriginalVersion || _macCloud(_original?.edition)) &&
          _originalRace?.hasPreparedBackup == true;
      if (recoverCurrent &&
          !readyAlternative &&
          playback?.firstFrameRendered == true &&
          selection != null &&
          _scheduleCurrentRecovery(selection, generation, failure)) {
        return;
      }
      unawaited(_advanceAfterFailure(message));
      return;
    }
    if (!_savedAddressChecked &&
        _isSavedRoute(selection) &&
        failure != CinemaPlaybackFailure.decoder &&
        failure != CinemaPlaybackFailure.format) {
      unawaited(
        _reopenSavedAfterFailure(selection!, generation, message, failure),
      );
      return;
    }
    if (failure == CinemaPlaybackFailure.format &&
        (_downgradeTVHLS(failure) || _downgradeTVNAS(generation, failure))) {
      return;
    }
    if (_ordinaryDirect &&
        selection != null &&
        (failure == CinemaPlaybackFailure.accessDenied ||
            failure == CinemaPlaybackFailure.unavailable ||
            failure == CinemaPlaybackFailure.transientNetwork &&
                _hasShowAlternative(selection))) {
      _refusedRoutes.add(_mediaRouteKey(selection));
      unawaited(_advanceAfterFailure(message));
      return;
    }
    if ((_playback?.ready != true ||
            widget.videoSurfaceBuilder == null &&
                _playback?.firstFrameRendered != true) &&
        _hasShowAlternative(selection)) {
      _refusedRoutes.add(_mediaRouteKey(selection!));
      unawaited(_advanceAfterFailure(message));
      return;
    }
    if (!NakuDevice.isTV &&
        !_requireMeasuredFullHD &&
        _playback?.cacheSession != null &&
        failure != CinemaPlaybackFailure.accessDenied &&
        failure != CinemaPlaybackFailure.unavailable &&
        failure != CinemaPlaybackFailure.decoder &&
        failure != CinemaPlaybackFailure.format &&
        selection != null &&
        _cacheBypass.add(selection.key)) {
      unawaited(
        _playEpisode(
          _routeIndex,
          _episodeIndex,
          resumeAt: _positionForEpisode(_routeIndex, _episodeIndex),
          automatic: true,
        ),
      );
      return;
    }
    if (recoverCurrent &&
        selection != null &&
        _scheduleCurrentRecovery(selection, generation, failure)) {
      return;
    }
    if (_downgradeTVHLS(failure) || _downgradeTVNAS(generation, failure)) {
      return;
    }
    if (selection != null && _probeResults.containsKey(selection.key)) {
      setState(
        () => _probeResults[selection.key] = const CinemaMediaProbeResult(
          ok: false,
          elapsedMs: 0,
          reason: '测速后播放失败',
        ),
      );
    }
    unawaited(_advanceAfterFailure(message));
  }

  String _currentRecoveryKey(CinemaPlaybackCandidate selection) {
    final original = _original;
    return original == null
        ? selection.key
        : 'original:${original.edition.hash}:${selection.key}';
  }

  bool _scheduleCurrentRecovery(
    CinemaPlaybackCandidate selection,
    int generation,
    CinemaPlaybackFailure failure,
  ) {
    if (widget.offlinePaths != null) return false;
    final playback = _playback;
    final original = _original;
    final delay = _recovery.retry(
      _currentRecoveryKey(selection),
      failure,
      networkAttempts: original == null ? 2 : 1,
      restartDecoder: playback?.player is CinemaTVNativePlayer,
    );
    if (delay == null) return false;
    final at = _positionForEpisode(_routeIndex, _episodeIndex);
    if (playback?.ready == true && playback!.player is! CinemaTVNativePlayer) {
      _pendingPlayIntent = playback.player.state.playing;
    }
    final phase = failure == CinemaPlaybackFailure.decoder
        ? '正在恢复当前视频解码'
        : '网络连接中断，${delay.inMilliseconds / 1000} 秒后重试当前集';
    setState(() {
      _loading = true;
      _phase = phase;
      if (!_backgroundMacRouting) _playbackNotice = phase;
    });
    _recoveryTimer = Timer(delay, () {
      _recoveryTimer = null;
      if (!_isCurrent(generation)) return;
      // The current lease belongs to the player, not the race. Move that
      // lease atomically to the replacement decoder. Starting a fresh race
      // would skip the selected hash and discard the warm backup.
      final stream = _originalLease;
      PreparedOriginal? reuse;
      if (original != null && stream != null) {
        reuse = (selection: original, stream: stream);
        _originalLease = null;
      }
      unawaited(
        _playEpisode(
          selection.routeIndex,
          selection.episodeIndex,
          title: selection.title,
          source: selection.source,
          resumeAt: at,
          automatic: true,
          original: original,
          preparedOriginal: reuse,
          playWhenReady: _pendingPlayIntent && !_windowControls.blocksPlayback,
        ),
      );
    });
    return true;
  }

  void _releasePlayback({bool keepOriginalRace = false}) {
    _closeOriginal(keepRace: keepOriginalRace);
    _cancelTVBackground('当前播放已释放', reset: true);
    _stopEntranceSound();
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _resolver.cancel();
    _loadTimer?.cancel();
    final old = _playback;
    unawaited(_together.clearPlaybackMedia(_syncOwner));
    _playback = null;
    if (old != null) {
      _volume = old.player.state.volume;
      unawaited(_persistProgress(old));
      _retirePlayer(old);
    }
  }

  void _retirePlayer(_CinemaPlayback old) {
    final disposal = old.dispose();
    if (!Platform.isAndroid && old.player is! CinemaTVNativePlayer) {
      unawaited(disposal);
      return;
    }
    final previous = _androidDecoderRetirement;
    _androidDecoderRetirement = () async {
      try {
        await previous;
        await disposal;
      } catch (_) {
        // A failed old decoder must not retain ownership of the next one.
      }
    }();
  }

  bool _rejectedTVRoute(CinemaPlaybackCandidate candidate) {
    if (!NakuDevice.isTV || !_autoBestRoute || _manualRouteSelection) return false;
    final result = _probeResults[candidate.key];
    return result != null && _measurementOnCurrentNetwork(result) &&
        cinemaTVRejectsOrdinaryRead(result);
  }

  bool _allowsOrdinaryFallback(CinemaPlaybackCandidate candidate) =>
      candidate.source.id != originalCatalogSource.id &&
      (_qualityMode != CinemaPlaybackQuality.fullHD ||
          _manualRouteSelection ||
          cinemaCandidateQuality(candidate) < 4);

  VoidCallback? _wakeRegularRace;

  Future<CinemaPlaybackCandidate?> _bestRegularRoute(
    CinemaPlaybackCandidate anchor,
    int generation,
    int position,
  ) async {
    if (!_raceFullHD) return _legacyRegularRoute(anchor, generation);
    final measured = await _measureRegularRoutes(anchor, generation, position);
    if ((!Platform.isAndroid && !_compareAndroidRoutes) ||
        !_isCurrent(generation) ||
        !_ordinaryNetworkScoped) {
      return measured;
    }
    // Check again at handoff: the device may move to another Wi-Fi or VPN
    // while the old network's media request is finishing.
    final changed = await _refreshOrdinaryNetwork(generation);
    if (!changed) return _isCurrent(generation) ? measured : null;
    if (!_isCurrent(generation)) return null;
    final retried = await _measureRegularRoutes(anchor, generation, position);
    if (!_isCurrent(generation)) return null;
    final changedAgain = await _refreshOrdinaryNetwork(generation);
    return _isCurrent(generation) && !changedAgain ? retried : null;
  }

  Future<CinemaPlaybackCandidate?> _measureRegularRoutes(
    CinemaPlaybackCandidate anchor,
    int generation,
    int position,
  ) async {
    _recoveryProbe?.cancel('重新选择');
    final token = _recoveryProbe = CancelToken();
    bool current() => _isCurrent(generation) && !token.isCancelled;
    final android = _compareAndroidRoutes;
    var timedOut = false;
    final deadline = Timer(const Duration(seconds: 7), () {
      timedOut = true;
      token.cancel('本轮线路检查结束');
    });
    var changed = Completer<void>();
    void wake() {
      if (!changed.isCompleted) changed.complete();
    }

    _wakeRegularRace = wake;
    var readingCalendar =
        CinemaProgramme.instance.accepts(anchor.title) &&
        CinemaShowCalendar.of(anchor.title) == null;
    if (readingCalendar) {
      unawaited(
        CinemaProgramme.instance
            .read(anchor.title, archive: true)
            .timeout(const Duration(milliseconds: 1200), onTimeout: () => null)
            .whenComplete(() {
              readingCalendar = false;
              wake();
            }),
      );
    }
    final discovery = _discovering;
    var discovering = discovery != null;
    if (discovery != null) {
      unawaited(
        discovery.then<void>(
          (_) {
            discovering = false;
            wake();
          },
          onError: (Object _) {
            discovering = false;
            wake();
          },
        ),
      );
    }
    final loading = <String>{}, reading = <String>{};
    final tested = <String, CinemaMediaProbeResult>{};
    final measuring = <String>{};
    final activeSources = <String, int>{};
    final samples = <String, CinemaMediaProbeResult>{};
    final tv = NakuDevice.isTV;
    final watch = monotonic.clock.stopwatch()..start();
    // Keep the player's routing, cookies, network and read permits. A full
    // 1.5 MiB read per candidate used to consume slower peers' queue budgets.
    CinemaMediaProbe tvProbe({required bool quick}) => CinemaMediaProbe(
      transport: _mediaProbe.transport,
      cache: quick ? CinemaMediaProbe.sharedResults : null,
      tvStartup: quick,
      routingPolicy: _mediaProbe.routingPolicy,
      supportsVariant: NakuDevice.isTV ? CinemaTVMediaEnvironment.instance.supportsVariant : null,
      mediaReadBudget: _startupMediaBudget,
      preferFullHD: true,
      allowHlsVariantFallback: _mediaProbe.allowHlsVariantFallback,
      quick: quick,
    );
    // Keep negative samples scoped to one race, including the larger read.
    late final quickTV = tvProbe(quick: true);
    late final fullTV = tvProbe(quick: false);
    final verified = <String>{};
    var verifying = 0;
    var checkedFallback = false;
    // End an idle discovery tail only after existing media reads have
    // finished. Never cut off a live HD contender for an unverified choice.
    var tvIdleAllowed = false;
    var comparisonReady = false;
    final comparisonTimer = Timer(const Duration(milliseconds: 2000), () {
      comparisonReady = true;
      wake();
    });
    // A lower resolution can end an idle catalogue wait, never an active
    // same-episode read. A healthy HD result still uses its short grace.
    final tvIdle = android ? Timer(const Duration(milliseconds: 4500), () {
      tvIdleAllowed = true;
      wake();
    }) : null;
    Timer? tvComparisonLimit;
    var tvComparisonElapsed = false;
    Timer? settlement;
    var settled = false;
    Duration? firstTVHD;
    Duration? tvDeadline;
    List<CinemaPlaybackCandidate> options() => _catalogue
        .matching(anchor)
        .where((c) => c.source.changeable || c.source.id == anchor.source.id)
        .where(
          (c) =>
              c.source.id != originalCatalogSource.id &&
              cinemaCandidateQuality(c) >= 0 &&
              (cinemaCandidateQuality(c) < 4 ||
                  CinemaRouteProbeBatch.isHls(c) ||
                  !cinemaHasMovieVersions(c.title, c.routeIndex)) &&
              !_attempts.contains(c) &&
              (!android || !cinemaSavedAddressExpired(c.episode.url, DateTime.now())) &&
              !_refusedRoutes.contains(_mediaRouteKey(c)),
        )
        .toList();
    bool usable(CinemaMediaProbeResult result) =>
        _canReuseMeasurement(result) &&
        (!NakuDevice.isTV ||
            CinemaTVMediaEnvironment.instance.supports(result));
    bool sustained(CinemaMediaProbeResult result) =>
        cinemaSustainableStartup(result, playbackRate: _rate);
    void observe(
      CinemaPlaybackCandidate candidate,
      CinemaMediaProbeResult result,
    ) {
      if (!_measurementOnCurrentNetwork(result)) return;
      _probeResults[candidate.key] = result;
      samples[candidate.key] = result;
    }

    try {
      if (!current()) return null;
      if (!_tvWaitingForQuark) setState(() => _phase = '正在检测同集可用线路');
      while (current()) {
        changed = Completer<void>();
        for (final variant in _catalogue.unread.toList()) {
          if (reading.contains(variant.sourceId) || !loading.add(variant.key)) {
            continue;
          }
          reading.add(variant.sourceId);
          unawaited(
            _catalogue
                .load(variant)
                .then<void>((_) {}, onError: (_) {})
                .whenComplete(() {
                  reading.remove(variant.sourceId);
                  wake();
                }),
          );
        }
        final candidates = CinemaRouteProbeBatch.independentFirst(
          options(),
          _probeResults,
          avoid: _attempts.contains(anchor) ? _selection : null,
        );
        // Candidates discovered after OK can inherit a late poster read too.
        final focus = widget.tvStartup;
        if (tv && focus != null && !readingCalendar && !_preferences.privateMode &&
            _ordinaryNetworkScoped && focus.matches(anchor, position, widget.store.sources)) {
          final prepared = focus.measurements(candidates, position);
          for (final entry in prepared.entries) {
            if (!samples.containsKey(entry.key) && _canReuseMeasurement(entry.value)) {
              _probeResults.putIfAbsent(entry.key, () => entry.value);
            }
          }
        }
        // Check again as matching sources arrive. Do not turn a cached
        // rendition into a successful measurement at an unrelated position.
        final recent = _tvRecentHD;
        if (tv && recent != null && position > 0 && !readingCalendar &&
            _ordinaryNetworkScoped && !_preferences.privateMode &&
            _qualityMode != CinemaPlaybackQuality.ultraHD) {
          for (final candidate in candidates) {
            if (!recent.covers(candidate, network: _mediaNetwork.revision,
                offset: position, speed: _rate, now: DateTime.now())) continue;
            final sample = recent.measured;
            if (_canReuseMeasurement(sample)) _probeResults[candidate.key] = sample!;
            _forgetTVResume();
            if (!cinemaVarietyCategory(anchor.title.category) && _showPlaylist == null) {
              _discoveryRevision++;
              _discovering = null;
            }
            debugPrint('NAKU-TV resume selected=1080 decision=rendered '
                'elapsed=${watch.elapsedMilliseconds}ms');
            return candidate;
          }
        }
        final now = tv ? monotonic.clock.now() : DateTime.now();
        // A successful read of the opening segment proves nothing about
        // the segment at a later seek or handoff position.
        for (final candidate in candidates) {
          if (position > 0 && CinemaRouteProbeBatch.isHls(candidate)) {
            final saved = _probeResults[candidate.key];
            if (android && saved != null && saved.freshForStartup(now) &&
                saved.covers(position)) {
              observe(candidate, saved);
              continue;
            }
            final spare = _standby;
            if (spare != null &&
                _tvBackgroundNow - spare.at < const Duration(seconds: 28) &&
                spare.keys.contains(candidate.key) &&
                spare.result.covers(position) &&
                sustained(spare.result)) {
              observe(candidate, spare.result);
            }
            continue;
          }
          final saved = _probeResults[candidate.key];
          if (saved != null && ((!tv && !android) || saved.ok) &&
              (!android || saved.freshForStartup(now)) &&
              (!android || !CinemaRouteProbeBatch.isHls(candidate) ||
                  saved.sampledRange == null || saved.covers(position))) {
            observe(candidate, saved);
          }
        }
        final best = cinemaFastestFullHD(
          candidates,
          samples,
          supported: (r) => usable(r) && sustained(r),
          playbackRate: _rate,
        );
        if (tv && best == null && !readingCalendar) {
          final choice = cinemaTVBestRegularCandidate(
            candidates, samples, playbackRate: _rate, supported: usable,
          );
          final provisional = samples[choice?.key];
          final allowance = provisional == null ? null :
              cinemaTVProvisionalGrace(provisional, playbackRate: _rate);
          if (allowance != null) {
            // A marginal prefix may end the foreground wait, but should
            // not cancel better reads while the Mini is still searching.
            if (tvComparisonElapsed && !_tvWaitingForQuark &&
                activeSources.isEmpty && reading.isEmpty && !discovering) break;
            tvComparisonLimit ??= Timer(allowance, () {
              tvComparisonElapsed = true;
              wake();
            });
          }
        }
        if (best != null && !readingCalendar) {
          final window = cinemaFullHDComparisonWindow(
            samples[best.key]!,
            playbackRate: _rate,
          )!;
          // Give already running TV competitors a brief chance to beat a
          // fast prefix. The idle check below still ends a finished race.
          final grace = android && !tv
              ? cinemaAndroidComparisonGrace(samples[best.key]!, playbackRate: _rate)
              : tv
                  ? cinemaTVComparisonGrace(samples[best.key]!, playbackRate: _rate)
                  : window;
          if (tv) {
            // Preserve original priority. Use its search time to compare
            // additional HD lanes, then settle without adding a second wait.
            firstTVHD ??= watch.elapsed;
            final hosts = <String>{};
            for (final c in candidates) {
              final r = samples[c.key];
              if (r != null && r.exactFullHD && usable(r) && sustained(r)) {
                hosts.add(r.segmentHost ?? c.source.id);
              }
            }
            final until = firstTVHD + cinemaTVRaceAllowance(
              prefixGrace: grace, independentHD: hosts.length,
              waitingForMini: _tvWaitingForQuark,
            );
            final remaining = until - watch.elapsed;
            if (remaining <= Duration.zero || (settled && tvDeadline == until)) break;
            if (tvDeadline != until) {
              tvDeadline = until;
              settlement?.cancel();
              settled = false;
              // The timer can wake a fraction of a millisecond early. Mark
              // only this deadline settled so a changed race can reschedule.
              settlement = Timer(remaining, () {
                settled = true;
                wake();
              });
            }
          } else {
            if (grace == Duration.zero || settled) break;
            settlement ??= Timer(grace, () {
              settled = true;
              wake();
            });
          }
        } else {
          settlement?.cancel();
          settlement = null;
          firstTVHD = tvDeadline = null;
          settled = false;
        }
        final targets = CinemaRouteProbeBatch.plan(
          candidates,
          limit: candidates.length,
        );
        // A single hanging provider must not prevent confirmation of another
        // provider's fast prefix. Share the existing read permits and deadline.
        // Verify weak HD prefixes first. A transient failure or an ambiguous
        // HLS master gets one extra read only after primary reads are issued.
        // Share the existing request budget and overall seven-second deadline.
        CinemaMediaProbeResult? sampleFor(CinemaRouteProbeTarget target) =>
            tested[target.identity] ?? target.candidates
                .map((c) => samples[c.key]).whereType<CinemaMediaProbeResult>().firstOrNull;
        final confirmations = <CinemaRouteProbeTarget>{};
        final slots = (android ? 2 : 1) - verifying;
        if (best == null && slots > 0 && (android || verified.length < 2)) {
          final uncertain = <CinemaRouteProbeTarget>[];
          for (final target in targets) {
            final result = sampleFor(target);
            if (result == null || verified.contains(target.identity) ||
                measuring.contains(target.identity)) continue;
            if (android) {
              if (!cinemaAndroidNeedsConfirmation(result, playbackRate: _rate)) continue;
            } else if (!target.hls || !usable(result) ||
                target.candidates.any((c) => (activeSources[c.source.id] ?? 0) >= 2) ||
                !cinemaTVNeedsFullSample(result, playbackRate: _rate)) {
              continue;
            }
            if (result.exactFullHD) {
              confirmations.add(target);
              if (confirmations.length == slots) break;
            } else if (android || !checkedFallback) {
              uncertain.add(target);
            }
          }
          final firstPassPending = targets.any((t) =>
              sampleFor(t) == null && !measuring.contains(t.identity));
          if (!android || !firstPassPending) {
            confirmations.addAll(uncertain.take(slots - confirmations.length));
          }
          if (confirmations.isNotEmpty) {
            targets.removeWhere(confirmations.contains);
            targets.insertAll(0, confirmations);
          }
        }
        for (final target in targets) {
          final identity = target.identity;
          final sourceKeys = target.candidates.map((c) => c.source.id).toSet();
          final previous = tested[identity];
          final verifySample = confirmations.contains(target);
          final prior = verifySample ? sampleFor(target) : null;
          if (previous != null && !verifySample) {
            for (final c in target.candidates) {
              observe(c, previous);
            }
            continue;
          }
          // Distinct paths already lead the plan. Keep manifests moving
          // even when the same provider exposes several independent CDNs.
          // The shared media budget separately limits large range reads.
          if ((android ? measuring.length >= (tv ? 12 : 16) :
                  sourceKeys.any((id) => (activeSources[id] ?? 0) >= 2)) ||
              !verifySample && target.candidates.every((c) => samples.containsKey(c.key)) ||
              !measuring.add(identity)) {
            continue;
          }
          if (verifySample) {
            verifying++;
            if (prior?.exactFullHD != true) checkedFallback = true;
            verified.add(identity);
          }
          for (final source in sourceKeys) {
            activeSources.update(
              source,
              (count) => count + 1,
              ifAbsent: () => 1,
            );
          }
          Future<CinemaMediaProbeResult> read() async {
            // Handoff and home preheat samples are not in tested yet.
            // Finish their existing socket instead of starting a duplicate.
            final completion = prior?.tvCompletion;
            if (prior != null && prior.exactFullHD && completion != null) {
              final full = await completion.timeout(
                const Duration(milliseconds: 1100), onTimeout: () => null,
              );
              if (full != null && usable(full) && full.exactFullHD) return full;
              if (!current()) return prior;
            }
            final inherited = verifySample ? null : widget.probeHandoff?.take(
              target,
              maxWait: android ? const Duration(milliseconds: 850)
                  : const Duration(milliseconds: 1500),
              position: position,
            );
            if (inherited != null) {
              final result = await inherited;
              if (!current()) throw const FormatException('播放选择已变化');
              if (result != null &&
                  result.confirmedQualityTier > 0 &&
                  (!android || result.freshForStartup(DateTime.now())) &&
                  (!target.hls || position == 0 && result.sampledRange == null ||
                      result.covers(position)) &&
                  _canReuseMeasurement(result)) {
                return result;
              }
            }
            final probe = widget.mediaProbe == null && (tv || android || target.hls)
                ? ((android || target.hls) && !verifySample ? quickTV : fullTV)
                : _mediaProbe;
            final timeout = verifySample
                ? const Duration(seconds: 2)
                : const Duration(seconds: 5);
            return position > 0 && target.hls && widget.mediaProbe == null
                ? probe.measureAt(
                    target.url,
                    target.headers,
                    hls: true,
                    positionSeconds: position,
                    cancel: token,
                    timeout: timeout,
                  )
                : probe.measure(
                    target.url,
                    target.headers,
                    hls: target.hls,
                    cancel: token,
                    timeout: timeout,
                  );
          }

          unawaited(
            read()
                .then<void>(
                  (result) {
                    if (!current()) return;
                    if (verifySample &&
                        (!usable(result) ||
                            result.confirmedQualityTier == 0 ||
                            result.confirmedQualityTier >= 2160 ||
                            result.confirmedQualityTier <
                                (prior?.confirmedQualityTier ?? 0) ||
                            prior?.exactFullHD == true && !result.exactFullHD)) {
                      return;
                    }
                    tested[identity] = result;
                    for (final c in target.candidates) {
                      observe(c, result);
                    }
                  },
                  onError: (Object _) {
                    if (!current() || verifySample) return;
                    tested[identity] = const CinemaMediaProbeResult(
                      ok: false,
                      elapsedMs: 0,
                      reason: '视频连接失败',
                    );
                  },
                )
                .whenComplete(() {
                  if (verifySample) verifying--;
                  measuring.remove(identity);
                  for (final source in sourceKeys) {
                    final active = activeSources[source]!;
                    if (active == 1) {
                      activeSources.remove(source);
                    } else {
                      activeSources[source] = active - 1;
                    }
                  }
                  wake();
                }),
          );
        }
        // Two independent measured alternatives have settled. Don't spend
        // the rest of seven seconds on a catalogue-only tail. A pending
        // detail or media read can still supply a full-size contender.
        if (comparisonReady && !readingCalendar && (!android || !discovering) && activeSources.isEmpty &&
            reading.isEmpty && cinemaTVHasStableAlternatives(
              targets, samples, playbackRate: _rate, supported: usable,
            )) {
          break;
        }
        if (tvIdleAllowed && !_tvWaitingForQuark && !readingCalendar && activeSources.isEmpty &&
            reading.isEmpty && samples.values.any((r) =>
                usable(r) && r.confirmedQualityTier > 0 &&
                r.confirmedQualityTier < 2160 && sustained(r))) {
          // Only catalogue lookups remain. Keep discovery alive so a
          // late Full HD route can be verified once playback is buffered.
          break;
        }
        if (tv && tvIdleAllowed && !readingCalendar && activeSources.isEmpty &&
            tested.isNotEmpty && !samples.values.any(usable) &&
            _autoBestRoute && !_manualRouteSelection &&
            cinemaTVUnmeasuredRegular(candidates, samples) != null) {
          break;
        }
        if (activeSources.isEmpty && reading.isEmpty &&
            !readingCalendar && !discovering) {
          break;
        }
        await Future.any([changed.future, token.whenCancel]);
      }
      if (!_isCurrent(generation) || token.isCancelled && !timedOut) {
        return null;
      }
      final candidates = options();
      if (NakuDevice.isTV) {
        final winner = cinemaTVBestRegularCandidate(
          candidates, samples, playbackRate: _rate, supported: usable,
        );
        final fallback = winner == null && _autoBestRoute && !_manualRouteSelection
            ? cinemaTVUnmeasuredRegular(candidates, samples)
            : null;
        final selected = samples[winner?.key];
        debugPrint('NAKU-TV ordinary samples=${samples.length} '
            'hd=${samples.values.where((r) => r.exactFullHD).length} '
            'selected=${selected?.width ?? 0}x${selected?.height ?? 0} '
            'decision=${winner != null ? "measured" : fallback != null ? "unverified" : "none"} '
            'sustainable=${selected != null && sustained(selected)} '
            'variants=${_catalogue.variants.length} same=${candidates.length} '
            'tested=${tested.length} verifying=${verified.length} pending=${measuring.length} '
            'details=${reading.length} discovery=$discovering deadline=$timedOut '
            'elapsed=${watch.elapsedMilliseconds}ms queue=${selected?.mediaQueueMs ?? 0}ms '
            'bytes=${selected?.sampleBytes ?? 0} '
            'mbps=${selected?.startupMbps?.toStringAsFixed(2) ?? "-"} '
            'bitrate=${selected?.bitrate ?? 0} '
            'effective=${selected == null ? 0 : cinemaTVStartupBitrate(selected)} '
            'rawMbps=${selected?.mbps?.toStringAsFixed(2) ?? "-"} '
            'segmentBytes=${selected?.segmentBytes ?? 0}');
        if (selected?.exactFullHD == true && sustained(selected!) &&
            !cinemaVarietyCategory(anchor.title.category) &&
            _showPlaylist == null && _discovering != null) {
          // Stop grouping late search pages while the TV parses its first
          // playlist. Keep every already-discovered route for failover.
          _discoveryRevision++;
          _discovering = null;
        }
        return winner ?? fallback;
      }
      if (android) {
        return cinemaAndroidRegularWinner(
          candidates,
          samples,
          supported: usable,
          playbackRate: _rate,
          fullHDOnly: _requireMeasuredFullHD,
        );
      }
      final best = cinemaFastestFullHD(
        candidates,
        samples,
        supported: (r) => usable(r) && sustained(r),
        playbackRate: _rate,
      );
      if (best != null) return best;
      bool eligible(CinemaMediaProbeResult result) =>
          usable(result) &&
          (!_requireMeasuredFullHD || result.exactFullHD);
      return cinemaBestRegularCandidate(
            candidates,
            results: samples,
            supported: (r) => eligible(r) && sustained(r),
          ) ??
          cinemaFastestFullHD(
            candidates,
            samples,
            supported: eligible,
            playbackRate: _rate,
          ) ??
          cinemaBestRegularCandidate(
            candidates,
            results: samples,
            supported: eligible,
          );
    } finally {
      if (identical(_wakeRegularRace, wake)) _wakeRegularRace = null;
      widget.probeHandoff?.cancel();
      settlement?.cancel();
      tvIdle?.cancel();
      comparisonTimer.cancel();
      tvComparisonLimit?.cancel();
      deadline.cancel();
      token.cancel('线路比较结束');
    }
  }

  Future<CinemaPlaybackCandidate?> _legacyRegularRoute(
    CinemaPlaybackCandidate anchor,
    int generation,
  ) async {
    _recoveryProbe?.cancel('重新选择');
    final token = _recoveryProbe = CancelToken();
    final started = <String>{}, loading = <String>{};
    final watch = Stopwatch()..start();
    int active = 0, reading = 0;
    bool discovering = _discovering != null;
    _discovering?.then<void>(
      (_) => discovering = false,
      onError: (Object _, StackTrace _) {
        discovering = false;
      },
    );
    final measured = <String, CinemaMediaProbeResult>{};
    List<CinemaPlaybackCandidate> options() => _catalogue
        .matching(anchor)
        .where(
          (c) =>
              _allowsOrdinaryFallback(c) &&
              !_attempts.contains(c) &&
              !_refusedRoutes.contains(_mediaRouteKey(c)),
        )
        .toList();
    CinemaPlaybackCandidate? best() => cinemaBestRegularCandidate(
      options(),
      results: measured,
      supported: (result) =>
          _canReuseMeasurement(result) &&
          (!_requireMeasuredFullHD || result.exactFullHD) &&
          (!NakuDevice.isTV ||
              CinemaTVMediaEnvironment.instance.supports(result)),
    );
    try {
      while (_isCurrent(generation) &&
          !token.isCancelled &&
          watch.elapsed < const Duration(seconds: 8)) {
        for (final variant in _catalogue.unread.toList()) {
          if (reading >= 4) break;
          if (!loading.add(variant.key)) continue;
          reading++;
          unawaited(
            _catalogue
                .load(variant)
                .then<void>((_) {}, onError: (_) {})
                .whenComplete(() => reading--),
          );
        }
        final candidates = options();
        final groups = <String, List<CinemaPlaybackCandidate>>{};
        for (final c in candidates) {
          groups.putIfAbsent(c.source.id, () => []).add(c);
          final known = _probeResults[c.key];
          if (_canReuseMeasurement(known)) {
            measured.putIfAbsent(c.key, () => known!);
          }
        }
        final fair = [
          for (
            var round = 0;
            groups.values.any((g) => g.length > round);
            round++
          )
            for (final group in groups.values)
              if (group.length > round) group[round],
        ];
        for (final target in CinemaRouteProbeBatch.plan(
          fair,
          limit: fair.length,
        )) {
          if (active >= 4) break;
          if (target.candidates.every((c) => measured.containsKey(c.key)) ||
              !started.add(target.identity)) {
            continue;
          }
          active++;
          unawaited(
            _mediaProbe
                .measure(
                  target.url,
                  target.headers,
                  hls: target.hls,
                  cancel: token,
                  timeout: const Duration(seconds: 7),
                )
                .then<void>((result) {
                  if (token.isCancelled || !_isCurrent(generation)) return;
                  if (!_measurementOnCurrentNetwork(result)) return;
                  for (final c in target.candidates) {
                    measured[c.key] = result;
                    _probeResults[c.key] = result;
                  }
                }, onError: (_) {})
                .whenComplete(() => active--),
          );
        }
        if (active == 0 && reading == 0 && !discovering) return best();
        await Future.any([
          Future<void>.delayed(const Duration(milliseconds: 100)),
          token.whenCancel,
        ]);
      }
      return _isCurrent(generation) && !token.isCancelled ? best() : null;
    } finally {
      token.cancel('线路比较结束');
    }
  }

  String _mediaRouteKey(CinemaPlaybackCandidate c) =>
      '${c.source.id}|${c.episode.url}';

  Future<void> _advanceAfterFailure(
    String message, {
    bool explicit = false,
    bool preferFullHD = false,
  }) async {
    final backup = _miniSeekBackup;
    final selected = _selection;
    if (backup != null && selected != null && !explicit && !preferFullHD) {
      _miniSeekBackup = null;
      _logOriginal(_playback?.originalAttempt ?? 0, 'seek',
          'status=restored position=${backup.position}');
      await _playEpisode(
        selected.routeIndex, selected.episodeIndex,
        title: selected.title, source: selected.source,
        automatic: true, resumeAt: backup.position, original: backup.selection,
        preparedOriginal: (selection: backup.selection, stream: backup.stream),
        playWhenReady: _pendingPlayIntent,
      );
      return;
    }
    final failedOriginal = _original != null;
    final reacquire = !explicit && !preferFullHD && _tvAutoCloud &&
        !_tvDriveReopened && !_pinnedOriginalVersion &&
        (_tvNeedsFreshTicket || _playback?.firstFrameRendered == true) &&
        _original?.edition.online?.miniTicket != null && _miniEnabled;
    if (widget.offlinePaths != null ||
        !explicit &&
            (Platform.isMacOS && !NakuDevice.isTV || widget.castHandoff) &&
            _manualRouteSelection &&
            !failedOriginal &&
            !_usesNASPlayback) {
      ++_generation;
      _releasePlayback();
      setState(() {
        _loading = false;
        _error = message;
      });
      return;
    }
    _preparePlayerEntrance();
    final generation = ++_generation;
    final anchor = _failoverAnchor;
    final position = _positionForEpisode(_routeIndex, _episodeIndex);
    final directRetry = !explicit && !failedOriginal && _ordinaryDirect;
    final race = !explicit && failedOriginal && !preferFullHD
        ? _originalRace
        : null;
    final leased = _originalLease, previous = _original;
    if (race != null && leased != null && previous != null &&
        _playback?.keepOriginalForRetry == true &&
        race.keepForRetry((selection: previous, stream: leased))) {
      _originalLease = null;
    }
    _releasePlayback(keepOriginalRace: race != null);
    setState(() {
      _loading = true;
      _error = null;
      _playbackNotice = null;
      _phase = '当前线路未能继续，正在查找同集的其他线路';
    });
    final recovering4K =
        failedOriginal || !NakuDevice.isTV && _qualityMode == CinemaPlaybackQuality.ultraHD;
    final checkNetwork = !explicit && !failedOriginal && _ordinaryNetworkScoped;
    if (checkNetwork) {
      await _refreshOrdinaryNetwork(generation);
      if (!_isCurrent(generation)) return;
      _discovering ??= _discoverRoutes();
    }
    if (anchor != null &&
        (recovering4K ||
            checkNetwork ||
            _refusedRoutes.isNotEmpty ||
            _qualityMode == CinemaPlaybackQuality.fullHD &&
                !_manualRouteSelection) &&
        !explicit) {
      if (!recovering4K) {
        final reachable = await _bestRegularRoute(anchor, generation, position);
        if (!_isCurrent(generation)) return;
        if (reachable != null) {
          await _playEpisode(
            reachable.routeIndex,
            reachable.episodeIndex,
            title: reachable.title,
            source: reachable.source,
            resumeAt: position,
            automatic: true,
          );
          return;
        }
      }
      PreparedOriginal? prepared;
      OriginalSelection? nextOriginal;
      if (recovering4K && !preferFullHD) {
        if (race != null) {
          _publishOriginalWarmPhase();
          prepared = await _takePreparedOriginal(race, generation);
          if (!_isCurrent(generation)) {
            await prepared?.stream.close();
            return;
          }
          nextOriginal = prepared?.selection;
        } else {
          nextOriginal = _nextOriginal();
          final lookup = _originalLookup;
          if (nextOriginal == null && lookup != null) {
            nextOriginal = await lookup.nextAvailable(
              _chooseOriginal,
              playback: true,
            );
          }
          if (!_isCurrent(generation)) return;
        }
      }
      final lookup = _originalLookup;
      var skippedDriveRecovery = false;
      if (reacquire && nextOriginal == null && lookup != null && previous != null &&
          OriginalLookup.sameTVWork(previous.matches.work, lookup.work) &&
          _miniClient.cloud(widget.store.extras['miniPlaybackMode']) != null) {
        // One fresh ticket after a live disconnect. Never replay an expired
        // address, switch episodes or loop when the server refuses the file.
        _tvDriveReopened = true;
        _closeOriginalRace();
        final skip = _tvCloudSkip = Completer<void>();
        setState(() => _phase = '正在恢复夸克原画');
        lookup.refreshCloud(explicit: true);
        const recoveryWait = Duration(seconds: 8);
        final fresh = await lookup.firstTVCloud(
          skip: skip.future,
          budget: recoveryWait,
          // During startup the ticket can expire before a decoder ever
          // opened the file. Reuse the live query until the new grant arrives.
          // Keep the shorter recovery for an interrupted, playing stream.
          busyGrace: leased == null
              ? MiniCloudClient.searchBudget - recoveryWait
              : Duration.zero,
        );
        if (!_isCurrent(generation)) return;
        skippedDriveRecovery = skip.isCompleted;
        _skipTVCloud();
        if (!skippedDriveRecovery && fresh != null && OriginalLookup.sameTVWork(previous.matches.work, fresh.matches.work) &&
            fresh.edition.online?.miniTicket != previous.edition.online?.miniTicket) {
          _triedOriginals.remove(fresh.edition.hash);
          _selectionOriginals = fresh.matches;
          nextOriginal = fresh;
          debugPrint('NAKU-TV Mini drive refreshed sameEpisode=true resumeSeconds=$position');
        }
      }
      if (failedOriginal && nextOriginal == null && _tvAutoCloud && !preferFullHD &&
          !skippedDriveRecovery && !_pinnedOriginalVersion) {
        nextOriginal = _tvOnlineUhd(anchor);
      }
      if (nextOriginal != null) {
        _pinnedOriginalVersion = false;
        await _playEpisode(
          anchor.routeIndex,
          anchor.episodeIndex,
          title: anchor.title,
          source: anchor.source,
          resumeAt: position,
          automatic: true,
          original: nextOriginal,
          preparedOriginal: prepared,
          playWhenReady: _pendingPlayIntent,
          selectionNotice: '正在尝试同集的其他原画版本',
        );
        return;
      }
      _closeOriginalRace();
      if (recovering4K) {
        if (NakuDevice.isTV) {
          // A timeout cancels the outstanding file. Don't attribute that
          // cancellation to a different file's earlier rejection.
          final error = race?.replacementTimedOut == true ? null : race?.lastFailure;
          final reason = switch (error) {
            null when race?.replacementTimedOut == true => 'backup-timeout',
            OriginalSupplyTooSlow() => 'supply',
            OriginalVideoRejected() => 'track',
            CinemaUhdProbeFailure() => error.diagnostic,
            MiniOutputFailed() => 'output',
            MiniTicketExpired() => 'expired',
            SocketException() || HttpException() || TimeoutException() => 'network',
            _ => leased == null ? 'prepare' : 'playback',
          };
          _logOriginal(0, 'fallback', 'target=ordinary reason=${preferFullHD || skippedDriveRecovery ? 'user' : reason} '
              'files=${_triedOriginals.length} refreshed=$_tvDriveReopened');
          if (!preferFullHD && !skippedDriveRecovery && mounted &&
              error is CinemaUhdProbeFailure && error.resolution != null) {
            KazumiDialog.showToast(
              context: context, message: '此线路实测 ${error.resolution}，正在选择常规线路',
            );
          }
          _tvOnlineBackup = null;
          _tvAutoCloud = false;
        }
        // Still race measured Full HD first. For TV and cloud playback allow
        // a lower resolution if no matching Full HD route survived.
        _requireMeasuredFullHD =
            failedOriginal && !NakuDevice.isTV && !_cloudSelection;
        _castOriginalFallbackKey =
            failedOriginal && widget.castHandoff && NakuDevice.isTV ? anchor.key : null;
        _qualityMode = CinemaPlaybackQuality.fullHD;
        _discovering ??= _discoverRoutes();
        _manualRouteSelection = false;
        if (NakuDevice.isTV || preferFullHD || _cloudSelection) {
          _autoBestRoute = true;
          _original = null;
          _originalStartup = null;
          _pinnedOriginalVersion = false;
          _phase = '正在查找同集 1080p 线路';
        }
        final next = await _bestRegularRoute(anchor, generation, position);
        if (!_isCurrent(generation)) return;
        if (next != null) {
          await _playEpisode(
            next.routeIndex,
            next.episodeIndex,
            title: next.title,
            source: next.source,
            resumeAt: position,
            automatic: true,
            selectionNotice: '正在切换到${next.source.name}',
          );
          return;
        }
      }
    }
    if (!explicit && _requireMeasuredFullHD && _isCurrent(generation)) {
      setState(() {
        _loading = false;
        _error = '$message\n暂未找到同集可播放的实测 1080p 线路，可重试或手动选源。';
      });
      return;
    }
    while (_isCurrent(generation) && anchor != null && !_attempts.exhausted) {
      bool accept(CinemaPlaybackCandidate candidate) {
        final result = _probeResults[candidate.key];
        return _allowsOrdinaryFallback(candidate) &&
            (explicit ||
                candidate.source.changeable ||
                candidate.source.id == anchor.source.id) &&
            (explicit || !_rejectedTVRoute(candidate)) &&
            !_attempts.contains(candidate) &&
            !_refusedRoutes.contains(_mediaRouteKey(candidate)) &&
            (!directRetry ||
                result == null ||
                result.ok ||
                !_measurementOnCurrentNetwork(result));
      }

      final next = directRetry
          ? _catalogue.matching(anchor).where(accept).firstOrNull
          : await _catalogue.firstMatching(
              anchor,
              accept: accept,
              isCurrent: () => _isCurrent(generation),
            );
      if (!_isCurrent(generation)) return;
      if (next != null) {
        await _playEpisode(
          next.routeIndex,
          next.episodeIndex,
          title: next.title,
          source: next.source,
          resumeAt: position,
          automatic: true,
        );
        return;
      }
      if (directRetry) break;
      final unread = _catalogue.unread
          .where((item) => !_detailAttempts.contains(item.key))
          .firstOrNull;
      if (unread == null && _discovering != null) {
        setState(() => _phase = '正在等待其他片源的线路');
        final pending = _discovering;
        _discovering = null;
        await pending;
        if (!_isCurrent(generation)) return;
        continue;
      }
      if (unread == null || _detailAttempts.length >= 8) break;
      _detailAttempts.add(unread.key);
      setState(
        () => _phase = '自动换源 · 正在读取${_catalogue.sourceFor(unread).name}线路',
      );
      try {
        final pending = _catalogue.load(unread);
        setState(() {});
        await pending;
      } catch (_) {
        // One source's detail error must not abort the finite candidate scan.
      }
      if (!_isCurrent(generation)) return;
      setState(() {});
    }
    if (!_isCurrent(generation)) return;
    if (!explicit &&
        !directRetry &&
        anchor != null &&
        _originalLookup != null &&
        !NakuDevice.isTV &&
        _qualityMode != CinemaPlaybackQuality.fullHD) {
      await _originalLookup!.nextAvailable(
        _chooseOriginal,
        playback: true,
        budget: const Duration(seconds: 3),
      );
      if (!_isCurrent(generation)) return;
      final next = _nextOriginal();
      if (next != null) {
        await _playEpisode(
          anchor.routeIndex,
          anchor.episodeIndex,
          title: anchor.title,
          source: anchor.source,
          resumeAt: position,
          automatic: true,
          original: next,
        );
        return;
      }
    }
    setState(() {
      _loading = false;
      final limited = _attempts.exhausted || _detailAttempts.length >= 8;
      _error =
          '$message\n${limited ? '已达本轮自动尝试上限' : '已尝试所有能确认同集的可用线路'}'
          '（${_attempts.count} 条）。${NakuDevice.isTV ? '可重新自动查找或返回片库。' : '可重试或在播放列表中手动选择片源与集数。'}';
    });
    if (checkNetwork && anchor != null) {
      _waitForOrdinaryNetwork(generation, message);
    }
  }

  void _waitForOrdinaryNetwork(int generation, String message) {
    _ordinaryNetworkRetry?.cancel();
    var checking = false;
    _ordinaryNetworkRetry = Timer.periodic(const Duration(seconds: 3), (
      timer,
    ) async {
      if (!_isCurrent(generation) || !_ordinaryNetworkScoped) {
        timer.cancel();
        return;
      }
      if (checking || _backgroundPaused) return;
      checking = true;
      final changed = await _refreshOrdinaryNetwork(generation);
      checking = false;
      if (timer.isActive && changed && _isCurrent(generation)) {
        timer.cancel();
        unawaited(_advanceAfterFailure(message));
      }
    });
  }

  CinemaPlaybackCandidate? get _selection => _episode == null
      ? null
      : CinemaPlaybackCandidate(
          title: _title,
          source: _source,
          routeIndex: _routeIndex,
          episodeIndex: _episodeIndex,
        );

  Future<void> _readSourceRoutes(CinemaTitle variant) async {
    final pending = _catalogue.load(variant, retry: true);
    setState(() {});
    try {
      await pending;
    } catch (_) {
      // The catalogue exposes the error on this source's retry button.
    } finally {
      if (mounted && !_closing) setState(() {});
    }
  }

  Future<void> _loadAndSwitchVariant(CinemaTitle variant) async {
    _preparePlayerEntrance(selectionChanged: true);

    _manualRouteSelection = true;
    _automaticProbePending = false;
    _cancelRouteProbe();
    final current = _selection;
    final position = _positionForEpisode(_routeIndex, _episodeIndex);
    final generation = ++_generation;
    _releasePlayback();
    setState(() {
      _loading = true;
      _error = null;
      _phase = '正在读取${_catalogue.sourceFor(variant).name}线路';
    });
    try {
      final pending = _catalogue.load(variant, retry: true);
      setState(() {});
      final detail = await pending;
      if (!_isCurrent(generation)) return;
      final next = current == null
          ? null
          : _catalogue
                .matching(current)
                .where((candidate) => candidate.title.key == detail.key)
                .firstOrNull;
      if (next != null) {
        await _playEpisode(
          next.routeIndex,
          next.episodeIndex,
          title: detail,
          source: _catalogue.sourceFor(detail),
          resumeAt: position,
          continuingLoad: true,
        );
        return;
      }
      _selectForManual(detail, 0);
    } catch (_) {
      if (!_isCurrent(generation)) return;
      setState(() {
        _loading = false;
        _error = '暂未读取到此片源线路，可点击该片源重试或选择其他片源。';
      });
    }
  }

  void _selectForManual(CinemaTitle title, int routeIndex) {
    _preparePlayerEntrance();
    _manualRouteSelection = true;
    _automaticProbePending = false;
    _cancelRouteProbe();
    ++_generation;
    _releasePlayback();
    setState(() {
      if ((NakuDevice.isTV || _quarkPlaybackOnly) &&
          title.sourceId != originalCatalogSource.id) {
        _original = null;
        _pinnedOriginalVersion = false;
        _qualityMode = CinemaPlaybackQuality.fullHD;
      }
      _title = title;
      _source = _catalogue.sourceFor(title);
      _routeIndex = routeIndex;
      _episodeIndex = 0;
      _requiresEpisodeSelection = true;
      _loading = false;
      _playbackNotice = null;
      _error = title.routes.isEmpty
          ? '此片源暂无线路，请选择其他片源。'
          : '无法确认这条线路的对应集数，请在播放列表中手动选择。';
    });
  }

  Future<void> _probeCurrent(_CinemaPlayback playback, int generation) async {
    if (_original != null ||
        _probingRoutes ||
        playback.mediaUrl == null ||
        !playback.mediaUrl!.startsWith('http') ||
        widget.offlinePaths != null ||
        (NakuDevice.isTV && !_tvBackgroundAllowed(playback))) {
      return;
    }
    final token = CancelToken();
    _ownOptionalProbe(token);
    try {
      final result =
          await (NakuDevice.isTV && _usesNASPlayback ? _nasProbe : _mediaProbe)
              .measure(
                playback.mediaUrl!,
                playback.mediaHeaders,
                cancel: token,
                hls: playback.mediaFormat == VideoSourceFormat.hls,
              );
      if (!_isCurrent(generation) ||
          token.isCancelled ||
          (NakuDevice.isTV && !_tvBackgroundAllowed(playback))) {
        return;
      }
      final key = _selection?.key;
      if (key != null) _updateProbeDisplay(() => _probeResults[key] = result);
      _health.observeProbe(_source, result);
    } catch (_) {
      // Optional diagnostics must not fail the current media route.
    } finally {
      _releaseOptionalProbe(token);
    }
  }

  Future<void> _warmNext(_CinemaPlayback playback, int generation) async {
    if (_original != null) return;
    if (_source.id == cinemaNASSource.id) return;
    if (playback.pauseCache?.conserving == true) return;
    if (NakuDevice.isTV && !_tvBackgroundAllowed(playback)) return;
    if (_probingRoutes ||
        !_isCurrent(generation) ||
        !playback.firstFrameRendered ||
        playback.warmedNext ||
        widget.offlinePaths != null ||
        _route == null ||
        playback.player.state.buffering ||
        !CinemaPlaybackBufferPolicy(
          _rate,
        ).mayWarmNext(playback.position, playback.player.state.buffer)) {
      return;
    }
    final playlist = _playOrder;
    final CinemaEpisode episode;
    if (playlist == null) {
      if (_episodeIndex + 1 >= _route!.episodes.length) return;
      episode = _route!.episodes[_episodeIndex + 1];
    } else {
      final next = playlist.step(1);
      if (next == null) return;
      final local = _showEpisodeOnCurrentRoute(next);
      if (local == null) return;
      episode = local.episode;
    }
    // Only already-resolved direct streams are warmed; a background resolver
    // must not open webviews or execute the next episode's page during playback.
    if (!cinemaUsesDirectMedia(_source, _route!, episode)) return;
    final token = CancelToken();
    playback.nextWarmup = token;
    playback.warmedNext = true;
    _ownOptionalProbe(token);
    try {
      await _cache.warmNext(
        episode.url,
        _source.headers,
        cancel: token,
        titleKey: _preferences.privateMode ? null : playback.title.key,
        routingPolicy:
            playback.cacheSession?.routingPolicy ??
            (_ordinaryDirect
                ? CinemaMediaRoutingPolicy.directOnly
                : CinemaMediaRoutingPolicy.configured),
        playingSize: (width: playback.width, height: playback.height),
      );
    } finally {
      _releaseOptionalProbe(token);
      // A cancelled request may finish after playback has resumed or changed.
      // It only owns this playback's token, never another episode's warmup.
      if (identical(playback.nextWarmup, token)) {
        playback.nextWarmup = null;
        if (token.isCancelled) playback.warmedNext = false;
      }
    }
  }

  void _cancelRouteProbe() {
    _routeProbeToken?.cancel('播放选择已变化');
    _routeProbeToken = null;
    _probingRoutes = false;
  }

  CinemaRouteMeasurement? get _bestMeasuredRoute {
    final current = _selection;
    final anchor = _routeComparisonAnchor;
    if (current == null ||
        anchor == null ||
        widget.offlinePaths != null ||
        cinemaMatchPlaybackEpisode(
              current: current,
              target: anchor.title,
              routeIndex: anchor.routeIndex,
            ) !=
            anchor.episodeIndex) {
      return null;
    }
    final measurements = [
      for (final candidate in [
        current,
        ..._catalogue
            .matching(current)
            .where(
              (c) =>
                  c.key != current.key &&
                  c.source.id != originalCatalogSource.id,
            ),
      ])
        if (_probeResults[candidate.key] case final result?)
          CinemaRouteMeasurement(candidate, result, playbackRate: _rate),
    ];
    return _bestSourcePriority(measurements);
  }

  CinemaRouteMeasurement? _bestSourcePriority(
    Iterable<CinemaRouteMeasurement> values,
  ) {
    values = values.where(
      (sample) => _measurementOnCurrentNetwork(sample.result),
    );
    if (_compareAndroidRoutes && !NakuDevice.isTV && _qualityMode != CinemaPlaybackQuality.ultraHD) {
      final measured = values.where((m) => m.usable).toList();
      final best = cinemaAndroidRegularWinner(
        measured.map((m) => m.candidate),
        {for (final m in measured) m.candidate.key: m.result},
        playbackRate: _rate,
        supported: _canReuseMeasurement,
      );
      return measured.where((m) => m.candidate.key == best?.key).firstOrNull;
    }
    if (_qualityMode == CinemaPlaybackQuality.fullHD) {
      final measured = values.toList();
      final candidates = measured.map((r) => r.candidate);
      final results = {for (final r in measured) r.candidate.key: r.result};
      final best = NakuDevice.isTV
          ? cinemaTVBestRegularCandidate(candidates, results, playbackRate: _rate)
          : cinemaBestRegularCandidate(candidates, results: results);
      if (best == null && NakuDevice.isTV) return null;
      if (best != null) {
        return measured.firstWhere((r) => r.candidate.key == best.key);
      }
    }
    if (_compareMacRoutes) {
      final usable = values.where((value) => value.usable).toList();
      final best = cinemaBestConfirmedCandidate(
        usable.map((value) => value.candidate),
        preferSpeed: true,
        results: {
          for (final value in usable) value.candidate.key: value.result,
        },
      );
      return usable
          .where((value) => value.candidate.key == best?.key)
          .firstOrNull;
    }
    return cinemaBestSourcePriorityRoute(
      values,
      sourceOrder: _catalogue.sourceOrder,
      supported: NakuDevice.isTV
          ? CinemaTVMediaEnvironment.instance.supports
          : null,
    );
  }

  bool get _playWhenSwitchingSource {
    final playback = _playback;
    if (NakuDevice.isTV && playback?.player.state.buffering == true) {
      return _pendingPlayIntent;
    }
    if (playback == null || !playback.opened) return _preferences.autoPlay;
    return _together.session.waitingForBuffer
        ? _together.session.intendedPlaying
        : playback.player.state.playing;
  }

  Future<void> _useBestRoute(
    CinemaRouteMeasurement best, {
    bool automatic = false,
  }) async {
    if (_closing || _selection?.key == best.candidate.key) return;
    if (automatic && NakuDevice.isTV && _tvSheetOpen) return;
    if (!automatic) _manualRouteSelection = true;
    final position = _positionForEpisode(_routeIndex, _episodeIndex);
    final candidate = best.candidate;
    await _playEpisode(
      candidate.routeIndex,
      candidate.episodeIndex,
      title: candidate.title,
      source: candidate.source,
      resumeAt: position,
      playWhenReady: _playWhenSwitchingSource,
      automatic: automatic,
      selectionNotice: automatic ? '已自动选择本次最佳线路，保留播放进度' : '已使用本次推荐线路',
    );
  }

  bool _shouldAutomaticallyUpgrade(
    CinemaRouteMeasurement best,
    CinemaPlaybackCandidate current,
  ) {
    if (_compareAndroidRoutes && !NakuDevice.isTV && _qualityMode != CinemaPlaybackQuality.ultraHD) {
      final video = _playback;
      if (video == null || !best.result.exactFullHD ||
          !cinemaSustainableStartup(best.result, playbackRate: _rate) ||
          (CinemaRouteProbeBatch.isHls(best.candidate) &&
              !best.result.covers(video.position.inSeconds))) {
        return false;
      }
      // Never restart a healthy decoder merely to improve a benchmark.
      return cinemaTVMayUpgradeRaster(video.width, video.height) ||
          video.player.state.buffering;
    }
    if (_qualityMode == CinemaPlaybackQuality.fullHD) {
      if (NakuDevice.isTV) {
        return best.result.exactFullHD &&
            cinemaSustainableStartup(best.result, playbackRate: _rate) &&
            cinemaTVBestRegularCandidate(
              [current, best.candidate], _probeResults, playbackRate: _rate,
            )?.key == best.candidate.key;
      }
      return cinemaBestRegularCandidate(
            [current, best.candidate],
            results: _probeResults,
            supported: NakuDevice.isTV
                ? CinemaTVMediaEnvironment.instance.supports
                : null,
          )?.key ==
          best.candidate.key;
    }
    if (_compareMacRoutes) {
      return cinemaBestConfirmedCandidate(
            [current, best.candidate],
            results: _probeResults,
            preferSpeed: true,
          )?.key ==
          best.candidate.key;
    }
    final order = _catalogue.sourceOrder.toList();
    final before = order.indexOf(best.candidate.source.id),
        now = order.indexOf(current.source.id);
    if (before >= 0 && now >= 0 && before != now) return before < now;
    if (cinemaCandidateQuality(best.candidate) < 0 &&
        cinemaCandidateQuality(current) >= 0) {
      return false;
    }
    final measured = _probeResults[current.key];
    final height = measured?.height ?? 0, nextHeight = best.result.height ?? 0;
    if (height > 0 && nextHeight > 0) {
      return nextHeight > height ||
          nextHeight == height &&
              (best.result.mbps ?? 0) >
                  (measured?.mbps ?? double.infinity) * 1.2;
    }
    final quality = cinemaCandidateQuality(
      best.candidate,
    ).compareTo(cinemaCandidateQuality(current));
    return quality > 0 ||
        quality == 0 &&
            measured?.ok == true &&
            (best.result.mbps ?? 0) > (measured?.mbps ?? double.infinity) * 1.2;
  }

  Future<void> _probeRoutes({bool automatic = false}) async {
    if ((automatic && _original != null) ||
        _probingRoutes ||
        _selection == null) {
      return;
    }
    if (automatic &&
        NakuDevice.isTV &&
        (_playback == null || !_tvBackgroundAllowed(_playback!))) {
      if (automatic) _automaticProbePending = _autoBestRoute;
      return;
    }
    if (!automatic) _mediaProbe.invalidate();
    final generation = _generation;
    for (final background in _probeTokens) {
      background.cancel('线路测速优先，暂停重复采样和下一集预热');
    }
    _probeTokens.clear();
    final token = _routeProbeToken = CancelToken();
    if (automatic) {
      _ownOptionalProbe(token);
    } else {
      _probeTokens.add(token);
    }
    _updateProbeDisplay(() {
      _probingRoutes = true;
      _probingAutomatic = automatic;
      _probeCompleted = _probeTotal = 0;
      _probeStatus = automatic ? '正在自动比较播放线路' : '正在比较播放线路';
      _routeComparisonAnchor = _selection;
      _probeResults.clear();
    });
    if (NakuDevice.isTV) {
      _playback?.cacheSession?.backgroundPrefetchAllowed = false;
    } else {
      _playback?.cacheSession?.update(_playback!.position, buffering: true);
    }
    try {
      // Give in-flight details a brief chance to join without delaying playback
      // for slow catalogue APIs. Web page resolvers are never navigated here.
      if (automatic && !_compareAndroidRoutes && _discovering != null) {
        try {
          await _discovering!.timeout(const Duration(milliseconds: 1200));
        } catch (_) {}
      }
      if (!_isCurrent(generation) ||
          token.isCancelled ||
          (automatic &&
              NakuDevice.isTV &&
              (_playback == null || !_tvBackgroundAllowed(_playback!)))) {
        return;
      }
      final current = _selection!;
      final playback = _playback;
      final resolved =
          <String, ({String url, Map<String, String> headers, bool hls})>{};
      // During original playback the selection still names its ordinary
      // episode. Do not time the Mini or the TV loopback as that route.
      if (playback?.mediaUrl != null && (!NakuDevice.isTV || _original == null)) {
        final path =
            Uri.tryParse(playback!.mediaUrl!)?.path.toLowerCase() ?? '';
        resolved[current.key] = (
          url: playback.mediaUrl!,
          headers: playback.mediaHeaders,
          hls:
              playback.mediaFormat == VideoSourceFormat.hls ||
              !path.endsWith('.mp4') &&
                  cinemaUsesDirectMedia(
                    current.source,
                    current.route,
                    current.episode,
                  ) &&
                  RegExp(
                    r'm3u8|\bhls\b',
                    caseSensitive: false,
                  ).hasMatch(current.route.name),
        );
      }
      final android = _compareAndroidRoutes;
      final at = android ? playback?.position.inSeconds ?? 0 : 0;
      final requested = <String, CinemaRouteProbeTarget>{};
      List<CinemaRouteProbeTarget> newTargets() {
        final options = [
          if (_original == null || NakuDevice.isTV && current.source.id != originalCatalogSource.id) current,
          ..._catalogue.matching(current).where((c) =>
              c.key != current.key && c.source.id != originalCatalogSource.id),
        ];
        final plan = CinemaRouteProbeBatch.plan(
          android ? CinemaRouteProbeBatch.independentFirst(options, _probeResults) : options,
          resolved: resolved,
          limit: android ? options.length : 12,
        );
        final added = <CinemaRouteProbeTarget>[];
        for (final target in plan) {
          final existing = requested[target.identity];
          if (existing == null) {
            requested[target.identity] = target;
            added.add(target);
          } else {
            // A late provider can point to the same request. Reuse its read.
            final sample = _probeResults[existing.candidates.first.key];
            for (final c in target.candidates) {
              if (sample != null) _probeResults[c.key] = sample;
              if (!existing.candidates.any((v) => v.key == c.key)) {
                existing.candidates.add(c);
              }
            }
          }
        }
        _updateProbeDisplay(() => _probeTotal = requested.length);
        return added;
      }
      final budget = Duration(seconds: automatic ? 10 : 30);
      final watch = Stopwatch()..start();
      Future<List<CinemaRouteMeasurement>> measure(
        List<CinemaRouteProbeTarget> subset,
      ) => CinemaRouteProbeBatch(_mediaProbe).run(
        subset,
        cancel: token,
        budget: budget - watch.elapsed,
        concurrency: android ? (NakuDevice.isTV ? 8 : 12) : 2,
        positionSeconds: at,
        onResult: (target, result) {
          if (!_isCurrent(generation) ||
              token.isCancelled ||
              (automatic &&
                  NakuDevice.isTV &&
                  (_playback == null || !_tvBackgroundAllowed(_playback!)))) {
            return;
          }
          _updateProbeDisplay(() {
            _probeCompleted++;
            for (final candidate in target.candidates) {
              _probeResults[candidate.key] = result;
            }
          });
          final seen = <String>{};
          for (final candidate in target.candidates) {
            if (seen.add(candidate.source.id)) {
              _health.observeProbe(candidate.source, result);
            }
          }
        },
      );
      final first = measure(newTargets());
      // Do not wait to start known requests. Reconcile late catalogue
      // responses once, bounded separately from the media deadline.
      if (android && (_discovering != null || _catalogue.unread.isNotEmpty)) {
        Future<void> joinDetails() async {
          await _discovering;
          if (!_isCurrent(generation) || token.isCancelled) return;
          await Future.wait(_catalogue.unread.toList().map((title) async {
            try {
              await _catalogue.load(title);
            } catch (_) {}
          }));
        }
        try {
          await Future.any<void>([
            joinDetails(),
            token.whenCancel.then<void>((_) {}),
          ]).timeout(const Duration(milliseconds: 1200));
        } catch (_) {}
      }
      final measurements = await first;
      if (android && _isCurrent(generation) && !token.isCancelled &&
          watch.elapsed < budget) {
        final late = newTargets();
        if (late.isNotEmpty) measurements.addAll(await measure(late));
      }
      if (!_isCurrent(generation) ||
          token.isCancelled ||
          (automatic &&
              NakuDevice.isTV &&
              (_playback == null || !_tvBackgroundAllowed(_playback!)))) {
        return;
      }
      final best = _bestSourcePriority(measurements);
      _updateProbeDisplay(() {
        _probeTotal = _probeCompleted;
        _probingRoutes = false;
        _probeStatus = best == null
            ? '本次未测得可用线路，保留当前播放'
            : automatic
            ? '已完成画质检测'
            : '本次测速完成，可使用推荐线路';
      });
      if (automatic &&
          !_manualRouteSelection &&
          best != null &&
          (best.candidate.source.changeable ||
              best.candidate.source.id == current.source.id) &&
          _selection?.key != best.candidate.key &&
          _shouldAutomaticallyUpgrade(best, current)) {
        await _useBestRoute(best, automatic: true);
      }
    } finally {
      _releaseOptionalProbe(token);
      if (identical(_routeProbeToken, token)) {
        _routeProbeToken = null;
        if (mounted && !_closing) {
          _updateProbeDisplay(() => _probingRoutes = false);
        }
      }
      if (!_probingRoutes && mounted && !_closing) {
        final playback = _playback;
        playback?.cacheSession?.update(
          playback.position,
          buffering: playback.player.state.buffering,
          rate: _rate,
        );
      }
    }
  }

  Future<void> _screenshot() async {
    final playback = _playback;
    if (playback == null || !playback.ready) return;
    playback.manualPlaybackRevision++;
    try {
      final bytes = await playback.player.screenshot(format: 'image/png');
      if (bytes == null || !mounted) return;
      final name = _title.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final file = await FilePicker.platform.saveFile(
        dialogTitle: '保存播放截图',
        fileName: '$name-${playback.position.inSeconds}s.png',
        type: FileType.custom,
        allowedExtensions: const ['png'],
        bytes: bytes,
      );
      if (file != null && mounted) {
        KazumiDialog.showToast(context: context, message: '截图已保存');
      }
    } catch (_) {
      if (mounted) {
        KazumiDialog.showToast(context: context, message: '当前视频暂时无法截图');
      }
    }
  }

  Future<void> _downloadCurrent() async {
    if (_queueingDownload || widget.offlinePaths != null) return;
    setState(() => _queueingDownload = true);
    try {
      await showCinemaDownloadSheet(
        context,
        title: originalLibraryTitle(
          _title,
          _originalLookup?.playbackMatches,
          edition: _original?.edition,
        ),
        source: _source,
        routeIndex: _routeIndex,
        episodeIndex: _episodeIndex,
        section: _playOrder?.section,
        positionSeconds: _playback?.position.inSeconds,
        durationSeconds: _playback?.duration.inSeconds,
        preferOriginal: _original != null,
        originalEngine: _originalEngine,
      );
    } finally {
      if (mounted) setState(() => _queueingDownload = false);
    }
  }

  Future<void> _retryDirect() async {
    await GStorage.putSetting(SettingsKeys.mediaDirectConnection, true);
    DioFactory.resetDownloadClient();
    if (mounted && !_closing) {
      await _playEpisode(
        _routeIndex,
        _episodeIndex,
        resumeAt: _positionForEpisode(_routeIndex, _episodeIndex),
      );
    }
  }

  Future<void> _setRate(double rate, {bool temporary = false}) async {
    final playback = _playback;
    if (playback == null) return;
    if (!temporary) await playback.mobileHold?.release();
    try {
      _cancelTVBackground('播放速度已变化', reset: true);
      await playback.player.setRate(rate);
      if (mounted && identical(playback, _playback)) {
        if (!temporary) setState(() => _rate = rate);
        final policy = CinemaPlaybackBufferPolicy(rate);
        if (!policy.mayWarmNext(
          playback.position,
          playback.player.state.buffer,
        )) {
          playback.cancelNextWarmup('倍速提高，优先缓存当前集');
        }
        playback.cacheSession?.update(
          playback.position,
          buffering: playback.player.state.buffering,
          rate: rate,
        );
        final native = playback.player.platform;
        if (native is NativePlayer) {
          try {
            for (final entry
                in policy.rateProperties(_preferences.bufferSize).entries) {
              if (!mounted || !identical(playback, _playback)) return;
              if (playback.cloudSeekBuffer != null && entry.key == 'cache-pause-wait') continue;
              await native.setProperty(entry.key, entry.value);
            }
          } catch (_) {
            KazumiLogger().w('Cinema: optional rate cache policy unavailable');
          }
        }
      }
    } catch (_) {
      if (mounted && identical(playback, _playback)) {
        KazumiDialog.showToast(
          context: context,
          message: '暂时无法更改倍速，请在视频加载后重试。',
        );
      }
    }
  }

  Future<void> _saveVolume() async {
    _volumeSaveTimer?.cancel();
    try {
      await _volumePersistence.flush();
    } catch (_) {
      // An unavailable settings store must not stop playback or block exit.
      KazumiLogger().w('Cinema: could not save remembered volume');
    }
  }

  Future<void> _setVolume(double volume) async {
    final player = _playback?.player;
    if (player == null || _closing) return;
    await player.setVolume(volume.clamp(0, 100).toDouble());
  }

  void _changeEpisode(int delta) {
    if (_closing ||
        (_loading && _recoveryTimer == null) ||
        _requiresEpisodeSelection) {
      return;
    }
    final playlist = _playOrder?.step(delta);
    final target = playlist == null
        ? _adjacentEpisode(delta)
        : (_manualRouteSelection
                  ? _showEpisodeOnCurrentRoute(playlist)
                  : null) ??
              _catalogue.rebased(playlist.current) ??
              playlist.current;
    if (target != null) {
      unawaited(
        _startPlayback(
          anchor: target,
          resumeAt: 0,
          playWhenReady: _pendingPlayIntent,
          showPlaylist: playlist,
        ),
      );
    }
  }

  CinemaPlaybackCandidate? _showEpisodeOnCurrentRoute(
    CinemaShowPlaylist playlist,
  ) {
    final current = _selection;
    if (current == null) return null;
    final index = cinemaMatchPlaybackEpisode(
      current: playlist.current,
      target: current.title,
      routeIndex: current.routeIndex,
    );
    if (index == null) return null;
    final target = CinemaPlaybackCandidate(
      title: current.title,
      source: current.source,
      routeIndex: current.routeIndex,
      episodeIndex: index,
    );
    return CinemaShowChoice(target).info.section == playlist.section
        ? target
        : null;
  }

  void _changeSpeed(int direction) {
    final choices = direction > 0
        ? defaultPlaySpeedList.where((value) => value > _rate)
        : defaultPlaySpeedList.reversed.where((value) => value < _rate);
    if (choices.isNotEmpty) unawaited(_setRate(choices.first));
  }

  Map<String, PlayerShortcutAction> get _keyboardActions => {
    'playorpause': _togglePlayback,
    'forward': () {
      if (_playback?.ready == true) {
        return _playback?.keyboardTransport?.press(1);
      }
    },
    'rewind': () {
      if (_playback?.ready == true) {
        return _playback?.keyboardTransport?.press(-1);
      }
    },
    'next': () => _changeEpisode(1),
    'prev': () => _changeEpisode(-1),
    'volumeup': () => _setVolume(_volume + 10),
    'volumedown': () => _setVolume(_volume - 10),
    'togglemute': () => _setVolume(_volume > 0 ? 0 : _audibleVolume),
    'fullscreen': _toggleFullscreen,
    'exitfullscreen': () async {
      if (_fullscreen) await _toggleFullscreen();
    },
    'skip': () => _seekBy(_preferences.buttonSkipSeconds),
    'speed1': () => _setRate(1),
    'speed2': () => _setRate(2),
    'speed3': () => _setRate(3),
    'speedup': () => _changeSpeed(1),
    'speeddown': () => _changeSpeed(-1),
    'episodes': _showEpisodes,
    'pip': _togglePip,
    'together': () => showCinemaSyncSheet(context, coordinator: _together),
    'favorite': _toggleFavorite,
    'screenshot': _screenshot,
  };

  Future<void> _togglePlayback() async {
    final playback = _playback;
    if (playback == null || _closing || _loading || _manualPlaybackChanging) {
      return;
    }
    _manualPlaybackChanging = true;
    try {
      await _windowControls.refreshVisibility();
      if (!mounted ||
          _closing ||
          !identical(playback, _playback) ||
          _windowControls.blocksPlayback) {
        return;
      }
      _backgroundPaused = false;
      playback.manualPlaybackRevision++;
      final intendedPlaying = !playback.player.state.playing;
      playback.originalStall.reset();
      playback.cloudWatch.reset();
      playback.supplyForecast.reset();
      if (NakuDevice.isTV) _pendingPlayIntent = intendedPlaying;
      await playback.player.playOrPause();
      if (identical(playback, _playback)) {
        _pendingPlayIntent = intendedPlaying;
        _syncTVActivity();
        if (NakuDevice.isTV) {
          if (!intendedPlaying) {
            _showTVControls();
          } else {
            _scheduleTVControlsHide();
          }
        }
      }
    } finally {
      _manualPlaybackChanging = false;
    }
  }

  Widget _playPauseButton() {
    final player = _playback?.player;
    if (player == null) return const SizedBox.shrink();
    return StreamBuilder<bool>(
      key: ValueKey(player),
      stream: player.stream.playing,
      initialData: player.state.playing,
      builder: (_, snapshot) => IconButton(
        tooltip: snapshot.data == true ? '暂停' : '播放',
        onPressed: _togglePlayback,
        color: Colors.white,
        icon: TweenAnimationBuilder<double>(
          tween: Tween(end: snapshot.data == true ? 1 : 0),
          duration: _preferences.disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 200),
          builder: (_, value, _) => AnimatedIcon(
            icon: AnimatedIcons.play_pause,
            progress: AlwaysStoppedAnimation(value),
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  Future<void>? _leaving;
  Future<void> _leave() => _leaving ??= _leaveOnce();

  Future<void> _saveBeforeApplicationExit() async {
    if (!mounted) return;
    _closing = true;
    _syncTVActivity();
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    ++_generation;
    _historyTimer?.cancel();
    _loadTimer?.cancel();
    _resolver.cancel();
    final playback = _playback;
    // Save the final local progress before process termination. A window hide
    // does not invoke this hook or disturb the current route/playback session.
    try {
      await _saveVolume();
      await _persistProgress(playback);
      await widget.store.flush();
    } finally {
      _playback = null;
      try {
        await _together.detachPlayback(_syncOwner);
      } finally {
        if (playback != null) await playback.dispose();
      }
    }
  }

  Future<void> _leaveOnce() async {
    if (_closing) return;
    final animateExit =
        _usesMacCinemaLayout &&
        !_pip &&
        !_loading &&
        _error == null &&
        _playback?.ready == true &&
        _playback?.firstFrameRendered == true;
    _stopEntranceSound();
    _exitCrtRequested = true;
    _closing = true;
    _recoveryTimer?.cancel();
    _syncTVActivity();
    _recoveryTimer = null;
    _resolver.cancel();
    if (_usesMacDesktopPlayer && _playback?.firstFrameRendered != true) {
      _loadTimer?.cancel();
      _recoveryProbe?.cancel('退出播放');
      _cancelRouteProbe();
      _closeOriginal();
    }
    // Silence the existing backend first, retaining its final video texture for
    // the CRT contraction. The backend is disposed by the same cleanup below.
    try {
      await _playback?.player.pause();
    } catch (_) {
      // Disposal below still closes a backend that is already failing.
    }
    if (_usesMacCinemaLayout) {
      await _nativeEntranceKey.currentState?.closeForExit(animate: animateExit);
    }
    await _pipTransition?.future;
    if (_fullscreen) await _setFullscreen(false);
    if (_pip) {
      await _restoreWindow();
      _pip = false;
    }
    await _together.detachPlayback(_syncOwner);
    await _saveVolume();
    await _persistProgress();
    try {
      await widget.store.flush();
    } catch (_) {}
    // Close the old backend before Home resolves/pushes a follow target.
    final old = _playback;
    _playback = null;
    if (old != null) await old.dispose();
    if (mounted) {
      if (_usesMacCinemaLayout || NakuDevice.isTV) {
        setState(() => _allowPlayerPop = true);
        await WidgetsBinding.instance.endOfFrame;
      }
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _presentationLifecycle = state;
    final video = _playback;
    if ((Platform.isMacOS || NakuDevice.isTV) && video != null) {
      _syncFirstFrameTimeout(video);
    }
    if (video != null) _syncDesktopAndMobilePrefetch(video);
    if (state != AppLifecycleState.resumed) {
      if (NakuDevice.isTV) {
        _tvQuickSeek.value = null;
        _tvTimeline.cancel();
        _tvWaking = null;
      }
      unawaited(_playback?.mobileHold?.release());
      _stopEntranceSound();
      _cancelTVBackground('应用已离开前台', reset: true);
      if (_tvSourceWarmup != null) _cancelTVSourceWarmup();
    }
    final playback = _playback;
    if (playback != null) _syncPauseCache(playback);
    final revision = ++_lifecycleRevision;
    if (!_fullscreenChanging &&
        _fullscreenTransition == null &&
        !_pipChanging &&
        (NakuDevice.isTV || !_preferences.backgroundPlayback) &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) &&
        !_pip &&
        !_androidPip) {
      unawaited(_pauseInBackground(revision));
    } else if (state == AppLifecycleState.resumed) {
      _backgroundPaused = false;
      if (NakuDevice.isTV) _scheduleTVControlsHide();
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_persistProgress());
    }
  }

  Future<void> _windowVisibilityChanged(bool hidden) async {
    if (!mounted || _closing) return;
    final video = _playback;
    if (Platform.isMacOS && video != null) _syncFirstFrameTimeout(video);
    if (video != null) _syncDesktopAndMobilePrefetch(video);
    if (!hidden) {
      _backgroundPaused = false;
      final playback = _playback;
      if (playback != null) _syncPauseCache(playback);
      return;
    }
    _stopEntranceSound();
    final playback = _playback;
    if (playback != null) _syncPauseCache(playback);
    if (!_windowControls.blocksPlayback) return;
    _backgroundPaused = true;
    await _playback?.player.pause();
    _syncTVActivity();
    await _persistProgress();
  }

  Future<void> _pauseInBackground(int revision) async {
    if (!await isPlaybackWindowBackgrounded() ||
        !mounted ||
        _closing ||
        revision != _lifecycleRevision ||
        _fullscreenChanging ||
        _fullscreenTransition != null ||
        _pipChanging) {
      return;
    }
    _backgroundPaused = true;
    await _playback?.player.pause();
  }

  @override
  void dispose() {
    unawaited(_programmeUpdates?.cancel());
    if (Platform.isMacOS) CinemaCatalogWork.instance.leave(this);
    _recoveryProbe?.cancel('退出播放');
    widget.probeHandoff?.cancel();
    MacOSSystemProxy.changes.removeListener(_retryOriginalOnNetworkChange);
    _skipTVCloud();
    _originalLookup?.removeListener(_originalChanged);
    _originalLookup?.stopUnusedCloudWork();
    _closeOriginal();
    _mobileControlsToggle.dispose();
    _cache.removeListener(_pauseCachePreferencesChanged);
    if (Platform.isMacOS) {
      MacOSPlaybackPower.instance.removeListener(_pauseCachePreferencesChanged);
    }
    CinemaTVPlaybackActivity.instance.release(this);
    _stopEntranceSound();
    _tvControlsTimer?.cancel();
    if (_phoneBound) CinemaLanCast.instance.unbindPlayer(widget.title);
    FocusManager.instance.removeEarlyKeyEventHandler(_tvRemoteKey);
    if (Platform.isAndroid) {
      const MethodChannel('com.predidit.kazumi/pip').setMethodCallHandler(null);
      unawaited(PipUtils.setAndroidPIPInPlayerPage(false));
      if (!NakuDevice.isTV) {
        unawaited(
          SystemChrome.setPreferredOrientations(DeviceOrientation.values),
        );
      }
    }
    _nasConnectionTimer?.cancel();
    unawaited(_updatePlaybackLease.close());
    DesktopExitTasks.instance.unregister(this);
    _windowControls.unregister(this);
    WidgetsBinding.instance.removeObserver(this);
    if (!Platform.isAndroid && !Platform.isIOS) {
      windowManager.removeListener(this);
    }
    _panelRevision.dispose();
    _tvLoadRevision.dispose();
    _playerFocus.dispose();
    _tvTimeline.dispose();
    _tvQuickSeek.dispose();
    for (final node in [
      _tvTimelineFocus,
      _tvPlayFocus,
      _tvPreferHDFocus,
      _tvSourceFocus,
      _tvEpisodeFocus,
      _tvAudioFocus,
      _tvSubtitleFocus,
      _tvDanmakuFocus,
      _tvScenesFocus,
      _tvInfoFocus,
    ]) {
      node.dispose();
    }
    _cinemaPageScroll.dispose();
    _warmTimer?.cancel();
    _cancelTVBackground('播放器已关闭', reset: true);
    _cancelRouteProbe();
    for (final token in _probeTokens) {
      token.cancel('播放器已关闭');
    }
    _probeTokens.clear();
    _ordinaryNetworkRetry?.cancel();
    widget.tvStartup?.cancel();
    _configuredProbe?.closeWhenIdle();
    _directProbe?.closeWhenIdle();
    _tvNASMediaProbe?.transport.dio.close(force: true);
    _volumeSaveTimer?.cancel();
    unawaited(_saveVolume());
    unawaited(_together.detachPlayback(_syncOwner));
    if (_pip) unawaited(_restoreWindow());
    _closing = true;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    ++_generation;
    _historyTimer?.cancel();
    _loadTimer?.cancel();
    final playback = _playback;
    _playback = null;
    if (playback != null) {
      unawaited(_persistProgress(playback));
      unawaited(playback.dispose());
    }
    _resolver.cancel();
    unawaited(_resolver.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _usesMacCinemaLayout
        ? _allowPlayerPop
        : NakuDevice.isTV
        ? _allowPlayerPop
        : !(_usesMobileControls && _fullscreen),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _usesMobileControls && _fullscreen) {
        unawaited(_toggleFullscreen());
        return;
      }
      if (!didPop && _usesMacCinemaLayout && !_allowPlayerPop) {
        unawaited(_leave());
        return;
      }
      if (!didPop && NakuDevice.isTV && _fullscreen) {
        if (_tvQuickSeek.value != null) {
          _tvQuickSeek.value = null;
          _scheduleTVControlsHide();
        } else if (_tvInfoVisible) {
          _toggleTVInfo();
        } else if (_tvTimeline.active) {
          _tvTimeline.cancel();
        } else if (_tvControlsVisible && _tvPlaybackReady) {
          _hideTVControls();
        } else {
          setState(() => _allowPlayerPop = true);
          unawaited(_leave());
        }
      }
    },
    child: FocusScope(
      node: _playerFocus,
      autofocus: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildPlayer(context),
          if (_playback?.keyboardTransport case final transport?)
            Positioned(
              top: 60,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: ListenableBuilder(
                  listenable: transport,
                  builder: (context, _) => transport.label.isEmpty
                      ? const SizedBox.shrink()
                      : Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black87,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Text(
                                transport.label,
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ),
          // TV registers _tvRemoteKey as its sole early key handler. A
          // second transport would commit again from a different clock.
          if (!NakuDevice.isTV)
            PlayerKeyboardShortcuts(
              focusScopeNode: _playerFocus,
              shortcuts: _preferences.shortcuts,
              actions: _keyboardActions,
              longPressActions: {
                for (final direction in const {
                  'forward': 1,
                  'rewind': -1,
                }.entries)
                  if (_playback?.keyboardTransport case final transport?)
                    direction.key: PlayerLongPressShortcutActions(
                      holdDelay: const Duration(milliseconds: 400),
                      onRepeat: () => transport.hold(direction.value),
                      onRelease: transport.release,
                      onCancel: () => transport.release(cancel: true),
                    ),
              },
              isBlocked: () =>
                  _closing ||
                  HardwareKeyboard.instance.isMetaPressed ||
                  HardwareKeyboard.instance.isControlPressed ||
                  HardwareKeyboard.instance.isAltPressed,
            ),
        ],
      ),
    ),
  );

  Widget _buildPlayer(BuildContext context) {
    if (_androidPip) {
      return Scaffold(backgroundColor: Colors.black, body: _videoSurface());
    }
    if (_fullscreen || NakuDevice.isTV) {
      return Theme(
        data: CinemaTheme.of(context),
        child: Scaffold(backgroundColor: Colors.black, body: _videoSurface()),
      );
    }
    if (_pip) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _videoSurface(),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton.filledTonal(
                tooltip: '退出画中画',
                onPressed: _togglePip,
                icon: const Icon(Icons.picture_in_picture_alt),
              ),
            ),
          ],
        ),
      );
    }
    if (_usesMacCinemaLayout) return _macCinemaPlayer();
    return Theme(
      data: CinemaTheme.of(context),
      child: Scaffold(
        backgroundColor: _background,
        appBar: AppBar(
          backgroundColor: _background,
          leading: IconButton(
            tooltip: '返回片库',
            onPressed: _leave,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          titleSpacing: 4,
          title: Row(
            children: [
              const Text(
                'NAKU播放器',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 19,
                  letterSpacing: 3,
                ),
              ),
              const SizedBox(width: 16),
              Container(width: 1, height: 18, color: _line),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  _usesMacDesktopPlayer || _showPlaying ? _nowPlayingTitle : widget.title.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, color: _muted),
                ),
              ),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 980;
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(28, 18, 28, 28),
                        child: _mainColumn(),
                      ),
                    ),
                    Container(width: 1, color: _line),
                    SizedBox(
                      width: 310,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: CinemaGlass(child: _episodePanel()),
                      ),
                    ),
                  ],
                );
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  _mainColumn(),
                  if (!_usesMacDesktopPlayer) ...[
                    const SizedBox(height: 24),
                    _episodePanel(embedded: true),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// The first viewport is the cinema. Metadata stays below it in the same
  /// scroll view, with separate episode and source inspectors.
  Widget _macCinemaPlayer() => Theme(
    data: CinemaTheme.of(context),
    child: Scaffold(
      key: const ValueKey('cinema-mac-immersive-page'),
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          key: const ValueKey('cinema-mac-page-scroll'),
          controller: _cinemaPageScroll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                key: const ValueKey('cinema-mac-player-viewport'),
                height: box.maxHeight,
                child: _videoSurface(),
              ),
              ColoredBox(
                color: const Color(0xFF09090B),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(48, 28, 48, 48),
                  child: _mainColumn(includeVideo: false),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _mainColumn({bool includeVideo = true}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (includeVideo) ...[
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(aspectRatio: 16 / 9, child: _videoSurface()),
        ),
        const SizedBox(height: 12),
      ],
      if (_usesMacDesktopPlayer) ...[
        Wrap(
          spacing: 8,
          children: [
            if (_canChooseEpisode)
              TextButton.icon(
                key: const ValueKey('cinema-mac-episode-chooser'),
                onPressed: _showEpisodes,
                icon: const Icon(Icons.playlist_play_rounded, size: 20),
                label: const Text('选集'),
              ),
            if (_canChooseSource)
              TextButton.icon(
                key: const ValueKey('cinema-mac-source-chooser'),
                onPressed: _showSourcePicker,
                icon: const Icon(Icons.alt_route_rounded, size: 20),
                label: const Text('片源'),
              ),
          ],
        ),
        if (includeVideo) _playbackTools(),
      ] else if (includeVideo && Platform.isAndroid && !NakuDevice.isTV)
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: _showEpisodes,
              icon: const Icon(Icons.swap_horiz),
              label: Text(_canChooseSource ? '换源 / 选集' : '选集'),
            ),
            TextButton.icon(
              onPressed: _showMobilePlaybackTools,
              icon: const Icon(Icons.tune),
              label: const Text('播放设置'),
            ),
            if (_usesNASPlayback) _playbackTools(),
          ],
        )
      else if (includeVideo)
        _playbackTools(),
      const SizedBox(height: 20),
      if (includeVideo &&
          !_backgroundMacRouting &&
          widget.offlinePaths == null &&
          (_probingRoutes ||
              _probeStatus != null ||
              _bestMeasuredRoute != null)) ...[
        _routeRecommendation(),
        const SizedBox(height: 16),
      ],
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _title.title,
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${_source.name}  /  ${_usesMacDesktopPlayer || _showPlaying ? _playingEpisodeName : _episode?.name ?? '暂无集数'}',
                  style: const TextStyle(color: _muted, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (widget.offlinePaths != null) _tag('离线播放'),
          if (_title.year.isNotEmpty) _tag(_title.year),
          if (_title.category.isNotEmpty) _tag(_title.category),
          if (!Platform.isAndroid && _title.remarks.isNotEmpty)
            _tag('片源标注 · ${_title.remarks}'),
          if ((_playback?.width ?? 0) > 0 && (_playback?.height ?? 0) > 0)
            _tag(
              '媒体尺寸 · ${_playback!.width} × ${_playback!.height}',
              accent: true,
            ),
        ],
      ),
      if (_playback?.completed == true) ...[
        const SizedBox(height: 16),
        Text(
          _hasNext ? '本集已结束，可以继续下一集。' : '播放已结束。',
          style: TextStyle(color: _copper),
        ),
      ],
      if (_historyError != null) ...[
        const SizedBox(height: 14),
        Text(
          _historyError!,
          style: const TextStyle(color: Color(0xFFFFBB94), fontSize: 12),
        ),
      ],
      if (_playbackNotice != null && _error == null) ...[
        const SizedBox(height: 14),
        Row(
          children: [
            Icon(Icons.info_outline_rounded, size: 17, color: _copper),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _playbackNotice!,
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
            ),
            TextButton(
              onPressed: () => _selectEpisode(
                _routeIndex,
                _episodeIndex,
                resumeAt: _playback?.ready == true
                    ? _playback!.position.inSeconds
                    : null,
              ),
              child: const Text('重试'),
            ),
          ],
        ),
      ],
      if (_title.description.isNotEmpty) ...[
        const SizedBox(height: 26),
        const Divider(color: _line),
        const SizedBox(height: 14),
        const Text(
          '关于本片',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 9),
        SelectableText(
          _title.description,
          style: const TextStyle(color: _muted, fontSize: 13, height: 1.8),
        ),
      ],
      const SizedBox(height: 24),
      if (!widget.title.isDirectMedia && widget.offlinePaths == null)
        CinemaRatingsPanel(
          key: ValueKey('playing-work-details:${widget.title.key}'),
          // Playback routes belong to the same verified work. Keep its metadata
          // anchor stable while changing source or episode, including ID-less ones.
          title: _ratingsTitle,
          sourceName: widget.source.name,
          repository: widget.ratingsRepository,
          reviewsRepository: widget.reviewsRepository,
          onRecommendationSelected: widget.onRecommendationSelected == null
              ? null
              : (recommendation) async {
                  final onSelected = widget.onRecommendationSelected!;
                  await _leave();
                  onSelected(recommendation);
                },
        ),
    ],
  );

  Future<void> _showTVMore() async {
    final current = _playback;
    if (current == null) return;
    final next = _hasTVEpisodes && _hasNext;
    final previous = _hasTVEpisodes && _adjacentEpisode(-1) != null;
    // Keep the parent route mounted underneath the submenu. Back restores
    // the previously focused item without reconstructing the video surface.
    Future<void> speed(BuildContext parent) async {
      final rate = await showCinemaTVPanel<double>(
        parent, title: '播放速度',
        builder: (panel) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Column(
            children: [
              for (final value in defaultPlaySpeedList)
                CinemaTVAuxiliaryAction(
                  label: value == 1 ? '正常速度' : '$value×',
                  selected: value == _rate,
                  autofocus: value == _rate,
                  onPressed: () => Navigator.pop(panel, value),
                ),
            ],
          ),
        ),
      );
      if (mounted && !_closing && identical(current, _playback) && rate != null) {
        if (parent.mounted) Navigator.pop(parent);
        await _setRate(rate);
      }
    }

    final direction = await showCinemaTVPanel<int>(
      context, title: '更多',
      builder: (panel) => ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          for (final delta in [if (next) 1, if (previous) -1])
            CinemaTVAuxiliaryAction(
              autofocus: delta > 0 || !next,
              label: delta > 0 ? '下一集' : '上一集',
              onPressed: () => Navigator.pop(panel, delta),
            ),
          CinemaTVAuxiliaryAction(
            key: const ValueKey('tv-scene-marks'),
            autofocus: !next && !previous,
            label: '书签与跳过',
            onPressed: () => _showScenes(fromPanel: panel),
          ),
          CinemaTVAuxiliaryAction(
            label: '播放速度',
            subtitle: '$_rate×',
            onPressed: () => speed(panel),
          ),
          CinemaTVAuxiliaryAction(
            label: '播放与遥控器',
            onPressed: () => showCinemaTVComfort(panel, widget.store),
          ),
        ],
      ),
    );
    if (mounted && !_closing && identical(current, _playback) && direction != null) {
      _changeEpisode(direction);
    }
  }

  void _measureTVHUD() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing || _tvSheetOpen) return;
      final layout = _tvHUDKey.currentContext?.findRenderObject();
      if (layout is RenderBox &&
          layout.hasSize &&
          _tvHUDHeight != layout.size.height) {
        setState(() => _tvHUDHeight = layout.size.height);
      }
    });
  }

  Widget _tvControlOverlay(_CinemaPlayback playback) {
    _measureTVHUD();
    final comfort = _comfort;
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _measureTVHUD();
        return false;
      },
      child: SizeChangedLayoutNotifier(
        key: _tvHUDKey,
        child: MediaQuery(
          data: comfort.hudMedia(MediaQuery.of(context)),
          child: _tvControlContent(playback),
        ),
      ),
    );
  }

  Widget _tvControlContent(_CinemaPlayback playback) => CinemaTVControlSurface(
    child: CinemaTVControlNavigation(
      timeline: _tvTimelineFocus,
      actions: _tvActions,
      singleRow: true,
      onActivity: _scheduleTVControlsHide,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _nowPlayingTitle,
                    key: const ValueKey('tv-now-playing'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    [
                      if (playback.miniSeekNotice != null) playback.miniSeekNotice!
                      else if (_original == null) _source.name
                      else switch (_originalLease?.miniMode) {
                        'direct' => 'Mini · 原画直送',
                        'remux' => 'Mac mini · 原画转封装',
                        'hevc' => 'Mini · 兼容转码',
                        'hd' => 'Mac mini · 1080p 转码',
                        _ => '原画',
                      },
                      if (playback.width > 0 && playback.height > 0)
                        '${playback.width} × ${playback.height}',
                      if (_rate != 1) '$_rate×',
                    ].join(' · '),
                    style: const TextStyle(
                      color: Color(0xffd6d9df),
                      fontSize: 15,
                      height: 1.2,
                    ),
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          RepaintBoundary(
            child: StreamBuilder<void>(
              key: ObjectKey(playback),
              stream: _tvSheetOpen ? null : playback.tvClock,
              builder: (_, _) => CinemaTVTimeline(
                compact: true,
                step: _comfort.step,
                position: playback.position,
                duration: playback.tvDisplayDuration,
                buffered: playback.player.state.buffer,
                miniAhead: _tvSheetOpen ? null : _originalLease?.miniAhead,
                miniFileBytes: _originalLease?.file.length,
                seekLimit: playback.tvSeekEnd,
                estimated: playback.duration <= Duration.zero &&
                    playback.movieEstimate != null,
                preview: _tvTimeline,
                focusNode: _tvTimelineFocus,
                onCommit: _seekTV,
                onActivity: _scheduleTVControlsHide,
              ),
            ),
          ),
          const SizedBox(height: 6),
          StreamBuilder<bool>(
            key: ObjectKey(playback.player),
            stream: playback.player.stream.playing,
            initialData: playback.player.state.playing,
            builder: (_, playing) => CinemaTVActionRow(
              actions: [
                CinemaTVPlaybackAction(
                  _tvPlayFocus,
                  playing.data == true ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  playing.data == true ? '暂停' : '播放',
                  _togglePlayback,
                ),
                if (_hasTVEpisodes)
                  CinemaTVPlaybackAction(
                    _tvEpisodeFocus, Icons.playlist_play_rounded, '选集',
                    () => _showTVAction(_showEpisodes, _tvEpisodeFocus),
                  ),
                if (_canChooseSource)
                  CinemaTVPlaybackAction(
                    _tvSourceFocus, Icons.live_tv_outlined, '画质与片源',
                    () => _showTVAction(_showSourcePicker, _tvSourceFocus),
                    compact: '片源', weight: 16,
                  ),
                CinemaTVPlaybackAction(
                  _tvAudioFocus, Icons.audiotrack_outlined, '音轨',
                  () => _showTVAction(
                    () => showCinemaTVAudioTracks(
                      context,
                      player: playback.player,
                      store: widget.store,
                      originalPlayback: _original != null,
                      workLanguage: playback.title.language,
                      beforeSelect: () => _beforeTrackSelection(playback, false),
                      onSelected: (track) => _rememberPlaybackPreferences(
                        playback, CinemaPlaybackPreferences(audio: track),
                      ),
                    ),
                    _tvAudioFocus,
                  ),
                  key: const ValueKey('tv-audio-panel-entry'),
                ),
                CinemaTVPlaybackAction(
                  _tvSubtitleFocus, Icons.subtitles_outlined, '字幕',
                  () => _showTVAction(_showTracks, _tvSubtitleFocus),
                ),
                CinemaTVPlaybackAction(
                  _tvDanmakuFocus, Icons.comment_outlined, '弹幕',
                  () => _showTVAction(_showDanmaku, _tvDanmakuFocus),
                ),
                CinemaTVPlaybackAction(
                  _tvScenesFocus, Icons.more_horiz_rounded, '更多',
                  () => _showTVAction(_showTVMore, _tvScenesFocus),
                  key: const ValueKey('tv-more'),
                ),
                if (playback.player is CinemaTVNativePlayer)
                  CinemaTVPlaybackAction(
                    _tvInfoFocus, Icons.info_outline, '播放信息', _toggleTVInfo,
                    compact: '信息', weight: 14,
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  ButtonStyle _tvButtonStyle({bool primary = false}) => ButtonStyle(
    animationDuration: Duration.zero,
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 17, vertical: 10),
    ),
    minimumSize: const WidgetStatePropertyAll(Size(88, 44)),
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const Color(0xFFF5F5F7)
          : primary
          ? const Color(0xFF343438)
          : const Color(0xFF1C1C20),
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const Color(0xFF111114)
          : Colors.white,
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    ),
    side: WidgetStateProperty.resolveWith(
      (states) => BorderSide(
        color: states.contains(WidgetState.focused)
            ? Colors.white
            : const Color(0x55FFFFFF),
        width: states.contains(WidgetState.focused) ? 3 : 1,
      ),
    ),
  );
  bool get _canPreferTVHD => NakuDevice.isTV && (_tvWaitingForQuark || _canPreferHD);

  bool get _canPreferHD =>
      !_closing &&
      _original != null &&
      _failoverAnchor != null &&
      _error == null &&
      !_usesNASPlayback &&
      widget.offlinePaths == null;

  void _preferHD() {
    if (_tvWaitingForQuark) {
      _skipTVCloud();
      return;
    }
    if (!_canPreferHD) return;
    unawaited(_advanceAfterFailure('暂未找到同集可播放的线路', preferFullHD: true));
  }

  Widget _tvLoadOrError() {
    final startup = !_tvWaitingForQuark && _originalStartup?.generation == _generation
        ? _originalStartup
        : null;
    final diagnostics = switch (_playback?.player) {
      CinemaTVNativePlayer p => p.diagnostics,
      _ => null,
    };
    final source = _tvWaitingForQuark
        ? OriginalTransport.cloud
        : startup?.transport ?? _original?.edition.transport;
    final route = switch (source) {
      OriginalTransport.cloud => '夸克原画',
      OriginalTransport.torrent => '种子原画',
      OriginalTransport.archive || OriginalTransport.hls ||
      OriginalTransport.file => '在线原画',
      null when widget.offlinePaths != null => '本地视频',
      null when _usesNASPlayback => 'NAS 片库',
      null when _playback == null => '准备播放',
      null => _source.name,
    };
    final retry = _error != null && _episode != null;
    return CinemaTVLoadView(
      title: _nowPlayingTitle,
      poster: _title.poster,
      route: route,
      error: _error != null,
      status: _error != null
          ? Text(_error!, style: const TextStyle(
              color: Color(0xffdce1e8), fontSize: 20, height: 1.45,
            ))
          : startup != null
          ? CinemaTVOriginalStartupLabel(
              key: ValueKey((_generation, startup.attempt)),
              phase: startup.phase,
              mini: startup.mini,
              transport: startup.transport,
              diagnostics: diagnostics,
            )
          : CinemaTVOriginalStartupLabel.regular(
              key: ValueKey(_generation),
              status: _tvWaitingForQuark && _phase == '正在匹配夸克原画'
                  ? 'Mac mini · 正在匹配夸克原画' : _phase,
              matching: _tvWaitingForQuark,
              opening: !_tvWaitingForQuark && _playback != null,
              awaitingFrame: !_tvWaitingForQuark && !_loading,
              diagnostics: diagnostics,
            ),
      actions: Wrap(
        key: ValueKey((_canPreferTVHD, retry)),
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          if (_canPreferTVHD)
            FilledButton.icon(
              autofocus: true,
              focusNode: _tvPreferHDFocus,
              style: _tvButtonStyle(primary: true),
              onPressed: _preferHD,
              icon: const Icon(Icons.hd_outlined),
              label: const Text('优先 1080p'),
            ),
          if (retry)
            FilledButton.icon(
              autofocus: true,
              style: _tvButtonStyle(primary: true),
              onPressed: _retryTVAutomatically,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新自动查找'),
            ),
          if (retry && _canChooseSource)
            OutlinedButton(
              style: _tvButtonStyle(),
              onPressed: _showSourcePicker,
              child: const Text('换源'),
            ),
          OutlinedButton(
            style: _tvButtonStyle(),
            autofocus: !_canPreferTVHD && !retry,
            onPressed: _leave,
            child: const Text('返回'),
          ),
        ],
      ),
    );
  }

  void _retryTVAutomatically() {
    _attempts = CinemaFailoverAttempts();
    _detailAttempts.clear();
    _recovery.reset();
    _mediaProbe.invalidate();
    _cacheBypass.clear();

    _tvNASRejectedProfiles.clear();
    _tvHlsRejected.clear();
    _tvHlsCodecRejected.clear();
    _tvHlsDowngrades = 0;
    _tvHlsUpgradeProbes = 0;
    _tvNASDowngrades = 0;
    _tvNASUpgradeProbes = 0;
    _automaticProbePending = _source.id != cinemaNASSource.id;
    unawaited(
      _startInitialPlayback(
        resumeAt: _positionForEpisode(_routeIndex, _episodeIndex),
      ),
    );
  }

  Widget _videoGestures(
    _CinemaPlayback playback,
    bool mobile, {
    required Widget child,
  }) {
    void toggle() {
      if (!_loading && !_closing) unawaited(_togglePlayback());
    }

    if (mobile && !_androidPip) {
      return CinemaMobileGestures(
        key: ValueKey(playback),
        isOverControl: (position) =>
            _mobileControlsKey.currentState?.containsControl(position) ?? false,
        onTap: () => _mobileControlsToggle.value++,
        onTogglePlayback: toggle,
        onSeek: _seekBy,
        onHoldStart: () => playback.mobileHold?.start() ?? false,
        onHoldEnd: () => unawaited(playback.mobileHold?.release()),
        holdLabel:
            '${_preferences.longPressRate < 2 ? 2 : _preferences.longPressRate}×',
        child: child,
      );
    }
    return CinemaVideoGestures(
      controlsInsets: EdgeInsets.only(
        top: _pip ? 0 : 52,
        bottom: _pip ? 48 : 108,
      ),
      onTogglePlayback: toggle,
      onToggleFullscreen: () => unawaited(_toggleFullscreen()),
      onWindowDrag: _usesMacCinemaLayout && !_fullscreen
          ? () => unawaited(windowManager.startDragging())
          : null,
      child: child,
    );
  }

  String _playbackLoadingLabel({required bool firstFrame}) {
    if (firstFrame) return '等待画面';
    if (_originalStartup case (
      generation: final generation,
      attempt: _,
      phase: final phase,
      mini: final mini,
      transport: _,
    ) when generation == _generation) {
      final label = switch (phase) {
        OriginalStartupPhase.startingEngine =>
          _quarkPlaybackOnly ? '正在打开夸克原画' : '正在启动原画引擎',
        OriginalStartupPhase.findingNodes =>
          _quarkPlaybackOnly ? '正在连接夸克' : '正在连接节点',
        OriginalStartupPhase.requestingVideo => '正在等待视频数据',
        OriginalStartupPhase.readingVideo => '正在读取视频',
        OriginalStartupPhase.openingVideo => '正在打开视频',
      };
      return mini ? 'Mac mini · $label' : label;
    }
    if (_backgroundMacRouting && _phase == '正在比较同集片源') {
      return '正在查找可播放线路';
    }
    return _phase;
  }

  CinemaSubtitleAppearance get _subtitleAppearance =>
      CinemaSubtitleAppearance.from(widget.store.extras['subtitleAppearance']);

  Widget _videoSurface() => LayoutBuilder(
    key: _videoSurfaceKey,
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 850;
      final nativeCinema = (_usesMacCinemaLayout || NakuDevice.isTV) && !_pip;
      final macDesktop = _usesMacDesktopPlayer && !_pip;
      final mobile = _usesMobileControls;
      final playback = _playback;
      final entranceGeneration = _generation;
      if (playback != null &&
          (!Platform.isMacOS || widget.videoSurfaceBuilder != null)) {
        _observeNativeFirstFrame(playback);
      }
      final awaitingPicture =
          playback?.ready == true && playback?.firstFrameRendered != true;
      final waitingForFirstFrame = nativeCinema && awaitingPicture;
      final television = NakuDevice.isTV;
      final mountTVHUD =
          television &&
          _tvControlsVisible &&
          _tvPlaybackReady &&
          playback != null;
      final tvHUDClearance = mountTVHUD && !_tvSheetOpen
          ? math.max(CinemaTVControlSurface.subtitleClearance, _tvHUDHeight + 8)
          : 0.0;
      final videoPlayer = playback?.player;
      final frameCaptions = television && videoPlayer is CinemaTVNativePlayer
          ? videoPlayer.frameCaptions
          : null;
      final captionUpdates = frameCaptions == null
          ? widget.store
          : Listenable.merge([widget.store, frameCaptions]);
      double captionClearance() =>
          frameCaptions?.value == TVCaptionPlacement.lifted
          ? math.max(tvHUDClearance, constraints.maxHeight * .19)
          : tvHUDClearance;
      final tvPanelClearance = television && _tvSheetOpen
          ? cinemaTVPanelRightClearance(constraints.maxWidth)
          : 0.0;
      final compactMobileHeader =
          constraints.maxWidth < 310 ||
          MediaQuery.textScalerOf(context).scale(14) > 18;
      if (!Platform.isMacOS && widget.videoSurfaceBuilder == null) {
        playback?.observeControllerInitialization();
      }
      final controlsTheme = MaterialDesktopVideoControlsThemeData(
        visibleOnMount: true,
        toggleFullscreenOnDoublePress: false,
        playAndPauseOnTap: false,
        keyboardShortcuts: const {},
        controlsHoverDuration: _preferences.controlsHoverDuration,
        controlsTransitionDuration: _preferences.disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 150),
        seekBarTransitionDuration: _preferences.disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 300),
        seekBarThumbTransitionDuration: _preferences.disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 150),
        volumeBarTransitionDuration: _preferences.disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 150),
        buttonBarHeight: _pip ? 48 : 72,
        automaticallyImplySkipNextButton: false,
        automaticallyImplySkipPreviousButton: false,
        seekBarPreviewBuilder: macDesktop && playback != null
            ? (_, position) => CinemaTimelinePreview(
                key: ObjectKey(playback),
                time: position,
                label: _time(position),
                frames:
                    widget.createPlayer == null && playback.firstFrameRendered
                    ? playback.timelineFrames
                    : null,
              )
            : null,
        seekBarPreviewWidth: 190,
        onSeek: macDesktop ? _seekTo : null,
        seekBarPositionColor: _refinedPalette
            ? CinemaTheme.controlTint
            : const Color(0xFF3388FF),
        seekBarThumbColor: _refinedPalette
            ? CinemaTheme.controlTint
            : const Color(0xFF3388FF),
        volumeBarActiveColor: _refinedPalette
            ? CinemaTheme.controlTint
            : const Color(0xFF3388FF),
        primaryButtonBar: const [],
        bufferingIndicatorBuilder:
            nativeCinema && (_loading || waitingForFirstFrame)
            ? (_) => const SizedBox.shrink()
            : (_) => const SizedBox.square(
                key: ValueKey('cinema-buffering-indicator'),
                dimension: 24,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2.5,
                ),
              ),
        topButtonBar: _pip
            ? const []
            : [
                IconButton(
                  tooltip: '返回',
                  onPressed: mobile && _fullscreen ? _toggleFullscreen : _leave,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                Expanded(
                  child: macDesktop || _showPlaying
                      ? _playbackHeading()
                      : Text(
                          '${_title.title} · ${_episode?.name ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, color: Colors.white),
                        ),
                ),
                if (macDesktop) ...[
                  if (_canChooseEpisode)
                    IconButton(
                      tooltip: '选集',
                      onPressed: _showEpisodes,
                      icon: const Icon(Icons.playlist_play_rounded),
                    ),
                  if (_canChooseSource)
                    IconButton(
                      tooltip: '片源',
                      onPressed: _showSourcePicker,
                      icon: const Icon(Icons.alt_route_rounded),
                    ),
                ],
                if (mobile) ...[
                  if (compactMobileHeader)
                    IconButton(
                      tooltip: '换源',
                      onPressed: _showEpisodes,
                      icon: const Icon(Icons.swap_horiz, size: 21),
                    )
                  else
                    TextButton.icon(
                      onPressed: _showEpisodes,
                      icon: const Icon(Icons.swap_horiz, size: 19),
                      label: const Text('换源'),
                    ),
                  IconButton(
                    tooltip: '弹幕',
                    onPressed: _showDanmaku,
                    icon: const Icon(Icons.comment_outlined, size: 21),
                  ),
                ],
                if (mobile)
                  IconButton(
                    tooltip: '播放工具',
                    onPressed: _showMobilePlaybackTools,
                    icon: const Icon(Icons.more_vert),
                  ),
                if (!mobile)
                  IconButton(
                    tooltip: widget.store.isFavorite(_title) ? '已收藏' : '收藏',
                    onPressed: _toggleFavorite,
                    icon: Icon(
                      widget.store.isFavorite(_title)
                          ? Icons.bookmark
                          : Icons.bookmark_border,
                    ),
                  ),
              ],
        bottomButtonBar: mobile && !_pip
            ? [
                Expanded(
                  child: StreamBuilder<bool>(
                    stream: playback?.player.stream.playing,
                    initialData: playback?.player.state.playing ?? false,
                    builder: (context, playing) => StreamBuilder<Duration>(
                      stream: playback?.displayPosition,
                      initialData: playback?.position ?? Duration.zero,
                      builder: (context, position) => CinemaMobilePlaybackBar(
                        playing: playing.data ?? false,
                        fullscreen: _fullscreen,
                        position: _time(position.data ?? Duration.zero),
                        duration: _time(playback?.duration ?? Duration.zero),
                        resolution:
                            (playback?.width ?? 0) > 0 &&
                                (playback?.height ?? 0) > 0
                            ? '${playback!.width} × ${playback.height}'
                            : '',
                        onBackward: playback == null
                            ? null
                            : () => _seekBy(-_preferences.buttonSkipSeconds),
                        onPlay: playback == null
                            ? null
                            : () => unawaited(_togglePlayback()),
                        onForward: playback == null
                            ? null
                            : () => _seekBy(_preferences.buttonSkipSeconds),
                        onQuality: playback == null && !_usesNASPlayback
                            ? null
                            : () => unawaited(_showQuality()),
                        onTracks: playback == null
                            ? null
                            : () => unawaited(_showTracks()),
                        onFullscreen: () => unawaited(_toggleFullscreen()),
                      ),
                    ),
                  ),
                ),
              ]
            : [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_pip && playback != null)
                        StreamBuilder<Duration>(
                          stream: playback.displayPosition,
                          initialData: playback.position,
                          builder: (context, snapshot) => Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Row(
                              children: [
                                Text(
                                  _time(snapshot.data ?? Duration.zero),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFFBBBBBB),
                                  ),
                                ),
                                const Spacer(),
                                CinemaBufferStatus(
                                  monitor: playback.bufferMonitor,
                                  capacity: _preferences.bufferSize,
                                  rate: _rate,
                                  routeLabel: () =>
                                      playback.cacheSession?.networkRoute ?? '',
                                ),
                                const Spacer(),
                                Text(
                                  _time(playback.duration),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFFBBBBBB),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(
                        height: 44,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: (constraints.maxWidth * .45).clamp(
                                    0,
                                    260,
                                  ),
                                ),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!_pip)
                                        IconButton(
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 36,
                                                height: 40,
                                              ),
                                          padding: EdgeInsets.zero,
                                          tooltip: '上一集',
                                          icon: const Icon(
                                            Icons.skip_previous_rounded,
                                          ),
                                          onPressed:
                                              _adjacentEpisode(-1) != null &&
                                                  (!_loading ||
                                                      _recoveryTimer != null)
                                              ? () => _changeEpisode(-1)
                                              : null,
                                        ),
                                      if (!_pip)
                                        IconButton(
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 36,
                                                height: 40,
                                              ),
                                          padding: EdgeInsets.zero,
                                          tooltip:
                                              '后退 ${_preferences.buttonSkipSeconds} 秒',
                                          icon: const Icon(
                                            Icons.replay_10_rounded,
                                          ),
                                          onPressed: playback == null
                                              ? null
                                              : () => _seekBy(
                                                  -_preferences
                                                      .buttonSkipSeconds,
                                                ),
                                        ),
                                      _playPauseButton(),
                                      if (!_pip)
                                        IconButton(
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 36,
                                                height: 40,
                                              ),
                                          padding: EdgeInsets.zero,
                                          tooltip:
                                              '快进 ${_preferences.buttonSkipSeconds} 秒',
                                          icon: const Icon(
                                            Icons.forward_10_rounded,
                                          ),
                                          onPressed: playback == null
                                              ? null
                                              : () => _seekBy(
                                                  _preferences
                                                      .buttonSkipSeconds,
                                                ),
                                        ),
                                      if (!_pip)
                                        IconButton(
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 36,
                                                height: 40,
                                              ),
                                          padding: EdgeInsets.zero,
                                          tooltip: '下一集',
                                          icon: const Icon(
                                            Icons.skip_next_rounded,
                                          ),
                                          onPressed:
                                              _hasNext &&
                                                  (!_loading ||
                                                      _recoveryTimer != null)
                                              ? () => _changeEpisode(1)
                                              : null,
                                        ),
                                      if (!_pip) ...[
                                        const SizedBox(width: 24),
                                        if (!Platform.isMacOS &&
                                            wide &&
                                            widget.videoSurfaceBuilder == null)
                                          const MaterialDesktopVolumeButton(),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              if (Platform.isMacOS && !_pip)
                                StreamBuilder<double>(
                                  stream: playback?.player.stream.volume,
                                  initialData: _volume,
                                  builder: (_, snapshot) {
                                    final volume = (snapshot.data ?? _volume)
                                        .clamp(0.0, 100.0);
                                    return Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: volume > 0 ? '静音' : '取消静音',
                                          onPressed: playback == null
                                              ? null
                                              : () => _setVolume(
                                                  volume > 0
                                                      ? 0
                                                      : (_audibleVolume > 0
                                                            ? _audibleVolume
                                                            : 100),
                                                ),
                                          icon: Icon(
                                            volume > 0
                                                ? Icons.volume_up_rounded
                                                : Icons.volume_off_rounded,
                                          ),
                                        ),
                                        SizedBox(
                                          width: (constraints.maxWidth * .14)
                                              .clamp(48.0, 104.0),
                                          child: Slider(
                                            key: const ValueKey(
                                              'cinema-fixed-volume',
                                            ),
                                            value: volume,
                                            max: 100,
                                            semanticFormatterCallback: (v) =>
                                                '音量 ${v.round()}%',
                                            onChanged: playback == null
                                                ? null
                                                : _setVolume,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (!_pip) ...[
                                          IconButton(
                                            tooltip: _usesNASPlayback
                                                ? '外挂字幕 / 播放器音轨'
                                                : '字幕与音轨',
                                            onPressed: playback == null
                                                ? null
                                                : _showTracks,
                                            icon: const Icon(
                                              Icons.subtitles_outlined,
                                              size: 20,
                                            ),
                                          ),
                                          if (_usesNASPlayback &&
                                              _nasOptions != null)
                                            CinemaNASInlinePlaybackControls(
                                              key: ValueKey(
                                                'nas-bottom:$_nasReference',
                                              ),
                                              onPlayerTracks: _showTracks,
                                              options: _nasOptions!,
                                              resolution:
                                                  _nasResolution ??
                                                  _nasOptions!.defaultProfile,
                                              audio: _nasAudio,
                                              subtitle: _nasSubtitle,
                                              enabled: !_closing,
                                              bitrate:
                                                  playback
                                                      ?.nasSession
                                                      ?.bitrate ??
                                                  0,
                                              onApply: (choice) => unawaited(
                                                _applyNASPlaybackChoice(choice),
                                              ),
                                            ),
                                          IconButton(
                                            tooltip: '弹幕',
                                            onPressed: playback?.danmaku == null
                                                ? null
                                                : _showDanmaku,
                                            icon: const Icon(
                                              Icons.comment_outlined,
                                              size: 20,
                                            ),
                                          ),
                                          _speedControl(),
                                          if (_fullscreen &&
                                              !nativeCinema &&
                                              !Platform.isMacOS) ...[
                                            IconButton(
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 36,
                                                    height: 40,
                                                  ),
                                              padding: EdgeInsets.zero,
                                              tooltip: '保存截图',
                                              onPressed: playback == null
                                                  ? null
                                                  : _screenshot,
                                              icon: const Icon(
                                                Icons.photo_camera_outlined,
                                                size: 22,
                                              ),
                                            ),
                                            IconButton(
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 36,
                                                    height: 40,
                                                  ),
                                              padding: EdgeInsets.zero,
                                              tooltip: '画质信息与处理',
                                              onPressed:
                                                  playback == null &&
                                                      !_usesNASPlayback
                                                  ? null
                                                  : _showQuality,
                                              icon: const Icon(
                                                Icons.tune_rounded,
                                                size: 22,
                                              ),
                                            ),
                                            IconButton(
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 36,
                                                    height: 40,
                                                  ),
                                              padding: EdgeInsets.zero,
                                              tooltip: '超分辨率',
                                              onPressed:
                                                  _showSuperResolutionOptions,
                                              icon: const Icon(
                                                Icons.auto_awesome_outlined,
                                                size: 22,
                                              ),
                                            ),
                                            IconButton(
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 36,
                                                    height: 40,
                                                  ),
                                              padding: EdgeInsets.zero,
                                              tooltip: 'NAS 用户配对',
                                              onPressed: () =>
                                                  showCinemaSyncSheet(
                                                    context,
                                                    coordinator: _together,
                                                  ),
                                              icon: const Icon(
                                                Icons.people_outline,
                                                size: 22,
                                              ),
                                            ),
                                            if (NakuDevice.canDownload &&
                                                widget.offlinePaths == null)
                                              IconButton(
                                                constraints:
                                                    const BoxConstraints.tightFor(
                                                      width: 36,
                                                      height: 40,
                                                    ),
                                                padding: EdgeInsets.zero,
                                                tooltip: '下载选集',
                                                onPressed: _downloadCurrent,
                                                icon: const Icon(
                                                  Icons.download_rounded,
                                                  size: 22,
                                                ),
                                              ),
                                          ],
                                          if (nativeCinema ||
                                              Platform.isMacOS && !_pip)
                                            KeyedSubtree(
                                              key: _macOptionsAnchor,
                                              child: _macPlaybackOptions(),
                                            ),
                                          IconButton(
                                            constraints:
                                                const BoxConstraints.tightFor(
                                                  width: 36,
                                                  height: 40,
                                                ),
                                            padding: EdgeInsets.zero,
                                            tooltip: '画中画',
                                            onPressed: _togglePip,
                                            icon: const Icon(
                                              Icons
                                                  .picture_in_picture_alt_outlined,
                                            ),
                                          ),
                                          if (!macDesktop)
                                            IconButton(
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 36,
                                                    height: 40,
                                                  ),
                                              padding: EdgeInsets.zero,
                                              tooltip: '线路 / 选集',
                                              onPressed: _showEpisodes,
                                              icon: const Icon(
                                                Icons.playlist_play_rounded,
                                              ),
                                            ),
                                        ],
                                        IconButton(
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 36,
                                                height: 40,
                                              ),
                                          padding: EdgeInsets.zero,
                                          tooltip: _fullscreen ? '退出全屏' : '全屏',
                                          onPressed: _toggleFullscreen,
                                          icon: Icon(
                                            _fullscreen
                                                ? Icons.fullscreen_exit_rounded
                                                : Icons.fullscreen_rounded,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
      );
      Widget mobileControls(_CinemaPlayback session) => SafeArea(
        child: CinemaMobileVideoControls(
          key: _mobileControlsKey,
          player: session.player,
          toggle: _mobileControlsToggle,
          topBar: controlsTheme.topButtonBar,
          bottomBar: controlsTheme.bottomButtonBar,
          onSeek: _seekTo,
          hideAfter: _preferences.controlsHoverDuration,
        ),
      );
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CinemaPlayerPosterLight(
              posterUrl: nativeCinema && !NakuDevice.isTV
                  ? (widget.title.poster.isNotEmpty
                        ? widget.title.poster
                        : _title.poster)
                  : '',
              image: nativeCinema && !NakuDevice.isTV
                  ? widget.posterImage
                  : null,
              builder: (context, lampColor, lampReady) => CinemaPlayerEntrance(
                lampColor: lampColor,
                lampReady: lampReady,
                key: _nativeEntranceKey,
                generation: _entranceGeneration,
                // These are observed milestones, not a simulated download
                // percentage. An unknown network wait keeps its current lamp.
                loadStage: playback == null
                    ? CinemaPlayerLoadStage.connecting
                    : playback.ready
                    ? CinemaPlayerLoadStage.waitingForFrame
                    : CinemaPlayerLoadStage.opening,
                // The existing generation-safe gate requires open plus real video
                // dimensions. No timer or poster load can admit the lamp reveal.
                ready:
                    !_loading &&
                    playback?.ready == true &&
                    playback?.firstFrameRendered == true &&
                    (playback?.width ?? 0) > 0 &&
                    (playback?.height ?? 0) > 0,
                hasError: _error != null || (_closing && !_exitCrtRequested),
                enabled: nativeCinema && !NakuDevice.isTV,
                onReveal: () => _playEntranceSound(entranceGeneration),
                onCancel: () => _stopEntranceSound(entranceGeneration),
                reduceMotion:
                    _preferences.disableAnimations ||
                    MediaQuery.disableAnimationsOf(context),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (playback != null)
                      _videoGestures(
                        playback,
                        mobile,
                        child: MaterialDesktopVideoControlsTheme(
                          normal: controlsTheme,
                          fullscreen: controlsTheme,
                          child:
                              widget.videoSurfaceBuilder?.call(
                                context,
                                playback.player,
                              ) ??
                              (playback.player is CinemaTVNativePlayer
                                  ? Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        ListenableBuilder(
                                          listenable: captionUpdates,
                                          builder: (context, _) => CinemaTVNativeVideo(
                                            key: ValueKey(playback),
                                            player: playback.player as CinemaTVNativePlayer,
                                            subtitleAppearance: _subtitleAppearance,
                                            subtitleBottomInset: captionClearance(),
                                            subtitleRightInset: tvPanelClearance,
                                          ),
                                        ),
                                        if (mobile && !_androidPip)
                                          mobileControls(playback),
                                      ],
                                    )
                                  : ListenableBuilder(
                                      listenable: Listenable.merge([
                                        widget.store,
                                        cinemaExternalSubtitleState(
                                          playback.player,
                                        ).active,
                                      ]),
                                      builder: (context, _) => Video(
                                        key: ValueKey(playback),
                                        controller: playback.controller,
                                        fit: _preferences.aspectRatio.fit,
                                        aspectRatio: _preferences
                                            .aspectRatio
                                            .frameAspectRatio,
                                        controls: NakuDevice.isTV || _androidPip
                                            ? NoVideoControls
                                            : mobile
                                            ? (_) => mobileControls(playback)
                                            : MaterialDesktopVideoControls,
                                        subtitleViewConfiguration:
                                            _subtitleAppearance.configurationFor(
                                              television: NakuDevice.isTV,
                                              insets: television
                                                  ? EdgeInsets.fromLTRB(
                                                      16,
                                                      0,
                                                      16 + tvPanelClearance,
                                                      _subtitleAppearance
                                                          .tvBottomInset(
                                                            constraints
                                                                .maxHeight,
                                                            controlsClearance:
                                                                tvHUDClearance,
                                                          ),
                                                    )
                                                  : null,
                                              visible:
                                                  !cinemaExternalSubtitleState(
                                                    playback.player,
                                                  ).active.value,
                                            ),
                                        pauseUponEnteringBackgroundMode: false,
                                      ),
                                    )),
                        ),
                      ),
                    if (playback != null)
                      Positioned.fill(
                        right: tvPanelClearance,
                        child: ListenableBuilder(
                          listenable: captionUpdates,
                          builder: (context, _) {
                            if (frameCaptions?.hidden == true) {
                              return const SizedBox.shrink();
                            }
                            return CinemaExternalSubtitleOverlay(
                              player: playback.player,
                              appearance: _subtitleAppearance,
                              television: television,
                              controlsClearance: captionClearance(),
                            );
                          },
                        ),
                      ),
                    if (playback != null)
                    if (playback.danmaku case final danmaku?)
                      Positioned.fill(
                        child: television
                            ? ListenableBuilder(
                                listenable: Listenable.merge([
                                  widget.store,
                                  playback.liveSubtitles,
                                  cinemaExternalSubtitleState(playback.player).active,
                                ]),
                                child: RepaintBoundary(
                                  child: CinemaDanmakuOverlay(controller: danmaku),
                                ),
                                builder: (_, layer) => StreamBuilder(
                                  stream: playback.player.stream.track,
                                  builder: (_, _) {
                                    final player = playback.player;
                                    final captions = player.state.track.subtitle.id != 'no' ||
                                        playback.liveSubtitles.enabled ||
                                        cinemaExternalSubtitleState(player).active.value;
                                    return ClipRect(
                                      clipper: CinemaTVCommentClip(
                                        right: tvPanelClearance,
                                        bottom: captions
                                            ? _subtitleAppearance.tvCaptionBand(
                                                constraints.maxHeight,
                                                controlsClearance: tvHUDClearance,
                                              )
                                            : tvHUDClearance,
                                      ),
                                      child: layer,
                                    );
                                  },
                                ),
                              )
                            : CinemaDanmakuOverlay(controller: danmaku),
                      ),
                    if (playback != null && NakuDevice.isTV)
                      Positioned.fill(
                        right: tvPanelClearance,
                        child: ListenableBuilder(
                          listenable: Listenable.merge([
                            widget.store,
                            playback.liveSubtitles,
                          ]),
                          builder: (context, _) => CinemaTVSubtitleText(
                            text: playback.liveSubtitles.text,
                            appearance: _subtitleAppearance,
                            controlsClearance: tvHUDClearance,
                          ),
                        ),
                      ),
                    if (playback != null && !NakuDevice.isTV)
                      Positioned(
                        left: 20,
                        right: 20,
                        bottom: _pip ? 12 : 74,
                        child: IgnorePointer(
                          child: ListenableBuilder(
                            listenable: playback.liveSubtitles,
                            builder: (context, _) =>
                                playback.liveSubtitles.text.isEmpty
                                ? const SizedBox.shrink()
                                : Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 7,
                                      ),
                                      color: const Color(0xB3000000),
                                      child: Text(
                                        playback.liveSubtitles.text,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: CinemaSubtitleAppearance.from(
                                            widget
                                                .store
                                                .extras['subtitleAppearance'],
                                          ).fontSize,
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (mountTVHUD)
              Align(
                alignment: Alignment.bottomCenter,
                // Keep the remote focus nodes attached to the player route.
                child: Offstage(
                  offstage: _tvSheetOpen,
                  child: _tvControlOverlay(playback),
                ),
              ),
            // The diagnostics card stays accessible above the startup
            // surface. Neither surface is mounted during normal playback.
            if (television && (_loading || waitingForFirstFrame || _error != null))
              ListenableBuilder(
                listenable: _tvLoadRevision,
                builder: (_, _) => _tvLoadOrError(),
              ),
            if (playback?.player case final CinemaTVNativePlayer native
                when television && _tvPlaybackReady && !_tvSheetOpen &&
                    !_tvInfoVisible && !_tvTimeline.active)
              CinemaTVRebufferNotice(
                key: ObjectKey(native),
                diagnostics: native.diagnostics,
              ),
            if (playback?.player case final CinemaTVNativePlayer native
                when television &&
                    _tvInfoVisible &&
                    !_tvSheetOpen &&
                    _error == null)
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: CinemaTVPlaybackInfo(
                      miniSupply: _originalLease?.miniSupply,
                      diagnostics: native.diagnostics,
                      action: _tvPlaybackReady
                          ? () => _diagnosis(playback!).label
                          : null,
                      original: _original != null,
                      offline: widget.offlinePaths != null,
                    ),
                  ),
                ),
              ),
            if (playback != null &&
                !_loading &&
                !_tvSheetOpen &&
                !_pip &&
                !_androidPip &&
                (playback.skipOffer != null || playback.skipUndo != null) &&
                _ownsSkips(playback))
              Positioned(
                right: 22,
                bottom: television && _tvControlsVisible
                    ? _tvHUDHeight + 18
                    : 92,
                child: SafeArea(
                  child: FilledButton.tonalIcon(
                    onPressed: () => _useSkip(playback),
                    icon: Icon(
                      playback.skipUndo != null ? Icons.undo : Icons.skip_next,
                    ),
                    label: Text(
                      playback.skipUndo != null
                          ? '撤销跳过'
                          : playback.skipOffer == CinemaSkipPart.intro
                          ? '跳过片头'
                          : '跳过片尾',
                    ),
                  ),
                ),
              ),
            if (television && playback != null && _tvPlaybackReady && !_tvSheetOpen)
              Positioned.fill(
                bottom: _subtitleAppearance.tvCaptionBand(
                  constraints.maxHeight, controlsClearance: tvHUDClearance,
                ),
                child: IgnorePointer(
                  child: ValueListenableBuilder(
                    valueListenable: _tvQuickSeek,
                    builder: (_, seek, _) => seek == null
                        ? const SizedBox.shrink()
                        : CinemaTVQuickSeekFeedback(
                            frame: playback.tvRecentFrames.near(seek.target),
                            origin: seek.origin,
                            forward: seek.key == LogicalKeyboardKey.arrowRight ||
                                seek.key == LogicalKeyboardKey.mediaFastForward,
                            target: seek.target,
                            duration: playback.tvDisplayDuration,
                            estimated: playback.duration <= Duration.zero &&
                                playback.movieEstimate != null,
                          ),
                  ),
                ),
              ),
            if (mountTVHUD && !_tvSheetOpen)
              Positioned.fill(
                bottom: _subtitleAppearance.tvCaptionBand(
                  constraints.maxHeight, controlsClearance: tvHUDClearance,
                ),
                child: IgnorePointer(
                  child: ListenableBuilder(
                    listenable: _tvTimeline,
                    builder: (_, _) {
                      final target = _tvTimeline.target;
                      final image = target == null ? null : playback.tvRecentFrames.near(target);
                      if (image == null) return const SizedBox.shrink();
                      return Center(child: CinemaTVRecentStill(frame: image));
                    },
                  ),
                ),
              ),
            if (nativeCinema &&
                !television &&
                !_closing &&
                _error == null &&
                (_loading || waitingForFirstFrame))
              Positioned(
                left: 24,
                right: 24,
                bottom: 24,
                child: _CinemaStartupStatus(
                  preferHD: macDesktop && _canPreferHD ? _preferHD : null,
                  label: _playbackLoadingLabel(
                    firstFrame: waitingForFirstFrame,
                  ),
                ),
              ),
            if (!television &&
                (_error != null ||
                    (!nativeCinema && (_loading || waitingForFirstFrame))))
                ColoredBox(
                  color: nativeCinema && _error == null
                      ? Colors.transparent
                      : const Color(0xEE0B0C0D),
                  child: Align(
                    alignment: nativeCinema
                        ? const Alignment(0, .56)
                        : Alignment.center,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_loading || waitingForFirstFrame)
                            SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: _copper,
                              ),
                            )
                          else
                            Icon(
                              Icons.error_outline_rounded,
                              color: _copper,
                              size: 30,
                            ),
                          const SizedBox(height: 16),
                          Text(
                            _error ??
                                _playbackLoadingLabel(
                                  firstFrame: waitingForFirstFrame,
                                ),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: _text, fontSize: 14),
                          ),
                          const SizedBox(height: 16),
                          if (_usesNASPlayback && _nasOptions != null)
                            CinemaNASInlinePlaybackControls(
                              options: _nasOptions!,
                              resolution:
                                  _nasResolution ?? _nasOptions!.defaultProfile,
                              audio: _nasAudio,
                              subtitle: _nasSubtitle,
                              enabled: !_closing,
                              onPlayerTracks: playback == null
                                  ? null
                                  : _showTracks,
                              onApply: (choice) =>
                                  unawaited(_applyNASPlaybackChoice(choice)),
                            ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              if (macDesktop && _canPreferHD)
                                OutlinedButton.icon(
                                  onPressed: _preferHD,
                                  icon: const Icon(Icons.hd_outlined),
                                  label: const Text('优先 1080p'),
                                ),
                              if (_canChooseEpisode)
                                OutlinedButton.icon(
                                  onPressed: _showEpisodes,
                                  icon: const Icon(Icons.playlist_play),
                                  label: Text(macDesktop ? '选集' : '线路 / 选集'),
                                ),
                              if (macDesktop && _canChooseSource)
                                OutlinedButton.icon(
                                  onPressed: _showSourcePicker,
                                  icon: const Icon(Icons.alt_route_rounded),
                                  label: const Text('片源'),
                                ),
                              if (_canRetryDirect)
                                OutlinedButton.icon(
                                  onPressed: _retryDirect,
                                  icon: const Icon(Icons.network_check_rounded),
                                  label: const Text('启用视频直连并重试'),
                                ),
                              if (_fullscreen)
                                OutlinedButton.icon(
                                  onPressed: _toggleFullscreen,
                                  icon: const Icon(Icons.fullscreen_exit),
                                  label: const Text('退出全屏'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (_loading || waitingForFirstFrame) ...[
                            if (!macDesktop)
                              TextButton(
                                onPressed: _cancelLoading,
                                child: const Text('取消'),
                              ),
                          ] else if (_episode != null)
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: () => _selectEpisode(
                                    _routeIndex,
                                    _episodeIndex,
                                    resumeAt: playback?.ready == true
                                        ? playback!.position.inSeconds
                                        : null,
                                  ),
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('重试'),
                                ),
                                if (_canChooseSource &&
                                    (_title.routes.length > 1 ||
                                        _catalogue.variants.length > 1))
                                  OutlinedButton(
                                    onPressed: _tryNextRoute,
                                    child: const Text('更换线路'),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            // Keep the same exit available when fullscreen bypasses the
            // immersive page or the desktop controls have not mounted yet.
            if (macDesktop &&
                (nativeCinema || _fullscreen) &&
                (_loading || awaitingPicture || _error != null))
              Positioned(
                top: MediaQuery.paddingOf(context).top + 12,
                left: 16,
                child: IconButton.filledTonal(
                  tooltip: '返回片库',
                  onPressed: _closing ? null : _leave,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              ),
          ],
        ),
      );
    },
  );

  bool get _canRetryDirect {
    final url = Uri.tryParse(_playback?.mediaUrl ?? _episode?.url ?? '');
    return widget.offlinePaths == null &&
        url != null &&
        NetworkConfig.forMedia().proxyForUri(url) != null;
  }

  void _cancelLoading() {
    if (_closing || (!_loading && _playback?.firstFrameRendered == true)) {
      return;
    }
    ++_generation;
    _closeOriginal();
    _recoveryProbe?.cancel('用户取消');
    _cancelRouteProbe();
    _resolver.cancel();
    _loadTimer?.cancel();
    final current = _playback;
    _playback = null;
    if (current != null) {
      unawaited(current.player.pause().catchError((_) {}));
      unawaited(current.dispose());
    }
    setState(() {
      _loading = false;
      _error = '已取消加载';
    });
  }

  Future<void> _showSpeedOptions() async {
    final selected = await showCinemaSettingsDialog<double>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('倍速'),
        children: [
          for (final rate in defaultPlaySpeedList)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, rate),
              child: Text('$rate×'),
            ),
        ],
      ),
    );
    if (mounted && selected != null) await _setRate(selected);
  }

  Future<void> _showSuperResolutionOptions({GlobalKey? trigger}) async {
    if (trigger != null && trigger.currentContext != null) {
      final selected = await showCinemaPlayerAnchoredMenu<SuperResolutionMode>(
        context: context,
        trigger: trigger,
        items: [
          for (final mode in SuperResolutionMode.values)
            CheckedPopupMenuItem(
              value: mode,
              checked: mode == _superResolution,
              child: Text(
                mode == SuperResolutionMode.off
                    ? '关闭超分辨率'
                    : 'Anime4K · ${mode.label}',
              ),
            ),
        ],
      );
      if (mounted && selected != null) await _applyShader(selected);
      return;
    }
    final selected = await showCinemaSettingsDialog<SuperResolutionMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('超分辨率'),
        children: [
          for (final mode in SuperResolutionMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, mode),
              child: Text(
                mode == SuperResolutionMode.off
                    ? '关闭超分辨率'
                    : 'Anime4K · ${mode.label}',
              ),
            ),
        ],
      ),
    );
    if (mounted && selected != null) await _applyShader(selected);
  }

  Widget _speedControl() => PopupMenuButton<double>(
    tooltip: '倍速',
    onSelected: _setRate,
    enabled: _playback != null && !_loading,
    popUpAnimationStyle:
        _preferences.disableAnimations ||
            MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    itemBuilder: (_) => [
      for (final rate in defaultPlaySpeedList)
        CheckedPopupMenuItem(
          value: rate,
          checked: _rate == rate,
          child: Text('$rate×'),
        ),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: Text(_rate == 1 ? '倍速' : '$_rate×'),
    ),
  );

  Future<OriginalSelection?> _renewMiniFile(
    OriginalLookup lookup,
    OriginalSelection original,
    CancelToken token,
  ) async {
    final work = original.matches.work;
    final file = original.edition;
    final ticket = file.online?.miniTicket;
    bool current() => !token.isCancelled && identical(lookup, _originalLookup) &&
        OriginalLookup.sameTVWork(work, lookup.work);
    if (!current() || ticket == null) return null;
    if (file.online?.miniSupplemental == true) {
      final drive = _miniClient.cloud(widget.store.extras['miniPlaybackMode']);
      if (drive == null || !drive.supportsOtherQualities) return null;
      return lookup.renewTVAlternative(
        original,
        current: current,
        cancelled: token.whenCancel,
      );
    }
    OriginalSelection? renewed() {
      if (!current()) return null;
      final match = lookup.selectCloudEdition(file);
      final next = match?.edition.online?.miniTicket;
      return next != null && next != ticket && match?.edition.size == file.size
          ? match
          : null;
    }
    final existing = renewed();
    if (existing != null) return existing;
    // A rapid second seek may arrive during the first refresh. Join that
    // request when it has already discarded the stale grant.
    if (!lookup.cloudBusy || lookup.selectCloudEdition(file) != null) {
      lookup.refreshCloud(explicit: true);
    }
    return lookup.nextAvailable(
      (_) => renewed(),
      playback: true,
      whileCloudBusy: true,
      cancelled: token.whenCancel,
      budget: MiniCloudClient.searchBudget,
    );
  }

  // A Mini lease can be rejected while the decoder is still playing a
  // full buffer. Prepare the exact same file in parallel with that buffer,
  // only after a new, authenticated callback. Never replay the failed URL.
  final _miniRecoveries = <DateTime>[];
  Future<void> _recoverLostMini(_CinemaPlayback playback,
      OriginalSelection original, OriginalStream lost) async {
    final anchor = _selection, lookup = _originalLookup;
    final mode = lost.miniMode;
    final generation = playback.generation;
    final now = DateTime.now();
    _miniRecoveries.removeWhere((t) => now.difference(t).inMinutes >= 3);
    if (anchor == null || lookup == null || mode == null || _miniRestart != null ||
        !identical(_playback, playback) || !identical(_originalLease, lost) ||
        !_isCurrent(generation) || !_miniEnabled || !playback.firstFrameRendered ||
        _miniRecoveries.length >= 2 || !OriginalLookup.sameTVWork(original.matches.work, lookup.work)) {
      return;
    }
    _miniRecoveries.add(now);
    final cancel = _miniRestart = CancelToken();
    final drive = _miniClient.cloud(widget.store.extras['miniPlaybackMode']);
    bool current() => !cancel.isCancelled && identical(_miniRestart, cancel) &&
        _isCurrent(generation) && identical(_playback, playback) &&
        identical(_originalLease, lost) && !playback.completed;
    bool paired() => drive != null && identical(drive,
        _miniClient.cloud(widget.store.extras['miniPlaybackMode']));
    int at() => _positionForEpisode(anchor.routeIndex, anchor.episodeIndex);
    OriginalStream? ready;
    try {
      debugPrint('NAKU-TV Mini recovering before starvation '
          'aheadMs=${(playback.player.state.buffer - playback.position).inMilliseconds}');
      if (!await _miniClient.waitForRenewal(cancel) || !current() || !paired()) return;
      final next = await _renewMiniFile(lookup, original, cancel);
      if (next == null || !current() || !paired()) return;
      final position = at();
      final ahead = playback.player.state.buffer.inSeconds - position;
      final target = position + (_pendingPlayIntent ? (ahead - 2).clamp(0, 12) : 0);
      ready = await _openMiniOriginal(next, cancel, (_) {},
          mode: mode, position: Duration(seconds: target), pinned: true, keepUhd: mode != 'hd');
      if (ready == null || !current() || !paired()) return;
      // Never jump forward over footage if the new playlist arrives early.
      while (current() && paired() && at() < target) {
        if (playback.player.state.buffering && _pendingPlayIntent) return;
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
      if (!current() || !paired()) return;
      final resume = at(), stream = ready;
      ready = null;
      _miniRestart = null;
      debugPrint('NAKU-TV Mini recovered sameFile=true resumeSeconds=$resume');
      await _playEpisode(anchor.routeIndex, anchor.episodeIndex,
          title: anchor.title, source: anchor.source, resumeAt: resume,
          automatic: true, original: next,
          preparedOriginal: (selection: next, stream: stream),
          playWhenReady: _pendingPlayIntent);
    } catch (error) {
      if (current()) debugPrint('NAKU-TV Mini recovery failed=${error.runtimeType}');
    } finally {
      await ready?.close();
      if (current()) {
        _miniRestart = null;
        _fail(generation, '原画连接中断', failure: CinemaPlaybackFailure.transientNetwork);
      } else if (identical(_miniRestart, cancel)) {
        _miniRestart = null;
      }
    }
  }

  // Keep the old stream usable until the new window renders a frame. A
  // failed seek is not evidence that the movie or the chosen file is bad.
  Future<void> _restartMini(
    CinemaPlaybackCandidate selection,
    OriginalSelection original,
    String mode,
    int at,
    int generation, {
    bool seeking = false,
  }) async {
    if (!_isCurrent(generation)) return;
    _miniRestart?.cancel();
    final playback = _playback;
    playback?.miniCompanion?.cancel();
    final token = _miniRestart = CancelToken();
    final client = _miniClient;
    final drive = client.cloud(widget.store.extras['miniPlaybackMode']);
    final attempt = playback?.originalAttempt ?? 0;
    bool live() => _isCurrent(generation) && !token.isCancelled &&
        identical(_miniRestart, token) && identical(_playback, playback);
    bool paired() => _miniEnabled && identical(_miniClient, client) &&
        identical(client.cloud(widget.store.extras['miniPlaybackMode']), drive);
    if (seeking) {
      playback?.miniNoticeTimer?.cancel();
      final clock = CinemaTVTimeline.time(Duration(seconds: at));
      setState(() => playback?.miniSeekNotice = '原画定位至 $clock');
    } else {
      setState(() {
        _loading = true;
        _originalStartup = null;
        _phase = 'Mac mini · 正在准备视频';
      });
      unawaited(playback?.player.pause().catchError((Object _) {}));
    }
    OriginalStream? stream;
    var file = original;
    var renewed = false;
    final stage = seeking ? 'seek' : 'restart';
    _logOriginal(attempt, stage, 'status=opening target=$at mode=$mode');
    try {
      while (live() && paired()) {
        try {
          stream = await _openMiniOriginal(
            file, token, (_) {}, mode: mode, position: Duration(seconds: at),
            pinned: seeking || _pinnedOriginalVersion,
            keepUhd: seeking && mode != 'hd',
          );
          break;
        } catch (error) {
          if (!live()) return;
          _logOriginal(attempt, stage, 'status=failed reason=${error.runtimeType}');
          if (!_renewableMiniFailure(error)) break;
          final lookup = _originalLookup;
          if (!seeking || renewed || lookup == null || drive == null || !paired()) {
            if (!seeking && _tvAutoCloud) _tvNeedsFreshTicket = true;
            break;
          }
          renewed = true;
          final fresh = await _renewMiniFile(lookup, file, token);
          if (fresh == null) break;
          file = fresh;
        }
      }
    } catch (error) {
      _logOriginal(attempt, stage, 'status=renew-failed reason=${error.runtimeType}');
    }
    if (!live()) {
      await stream?.close();
      return;
    }
    _miniRestart = null;
    if (stream == null || !paired() ||
        seeking && mode != 'hd' && stream.miniMode == 'hd' && !file.edition.bluRay1080) {
      if (seeking) {
        _logOriginal(attempt, stage, 'status=retained target=$at');
        setState(() => playback?.miniSeekNotice = '定位未完成，已保留原画');
        playback?.miniNoticeTimer = Timer(const Duration(seconds: 4), () {
          if (_isCurrent(generation) && identical(playback, _playback)) {
            setState(() => playback.miniSeekNotice = null);
          }
        });
        _showTVControls();
      } else {
        await _advanceAfterFailure('Mac mini 未能继续播放');
      }
      await stream?.close();
      return;
    }
    final previous = _originalLease;
    final backup = seeking && previous != null && playback?.firstFrameRendered == true
        ? (stream: previous, selection: original,
            position: _positionForEpisode(_routeIndex, _episodeIndex))
        : null;
    _logOriginal(attempt, stage, 'status=prepared target=$at mode=${stream.miniMode}');
    await _playEpisode(
      selection.routeIndex, selection.episodeIndex,
      title: selection.title, source: selection.source, resumeAt: at,
      automatic: true, original: file,
      preparedOriginal: (selection: file, stream: stream),
      miniSeekBackup: backup,
      playWhenReady: seeking ? _playWhenSwitchingSource : _pendingPlayIntent,
    );
  }

  void _seekTo(Duration position) {
    final playback = _playback;
    playback?.continuity.reset();
    if (playback == null || !playback.ready) return;
    final limit = NakuDevice.isTV ? playback.tvSeekEnd : playback.duration;
    if (limit <= Duration.zero) return;
    playback.tvExperienceTimer?.cancel();
    if (NakuDevice.isTV && _original != null) {
      final target = Duration(milliseconds: position.inMilliseconds.clamp(0, limit.inMilliseconds));
      final generation = _generation;
      final player = playback.player;
      final server = _originalLease;
      final cold = server?.miniMode != null &&
          (server?.miniOffset != null || _original?.edition.online?.miniTicket != null) &&
          !(player is CinemaTVNativePlayer && player.canSeekMiniLocally(target));
      if (playback.miniSeekNotice != null) {
        _miniRestart?.cancel();
        _miniRestart = null;
      }
      playback.tvSeekGate.issue(target, cold: cold, send: (latest) {
        if (_isCurrent(generation) && identical(playback, _playback) && playback.ready) {
          _commitSeek(playback, latest, playback.tvSeekEnd);
        }
      });
      return;
    }
    _commitSeek(playback, position, limit);
  }

  void _commitSeek(_CinemaPlayback playback, Duration position, Duration limit) {
    if (limit <= Duration.zero) return;
    playback.skips?.userSeek(
      position.inMilliseconds,
      playback.duration.inMilliseconds,
    );
    playback.undoTimer?.cancel();
    if (playback.skipOffer != null || playback.skipUndo != null) {
      setState(() {
        playback.skipOffer = null;
        playback.skipUndo = null;
      });
    }
    playback.watchdog.reset();
    playback.resetPressure();
    playback.originalStall.reset();
    playback.cloudWatch.reset();
    playback.supplyForecast.reset();
    playback.originalProgress.reset();
    _castRequest++;
    _cancelTVBackground('用户正在定位播放进度', reset: true);
    playback.warmupPolicy.reset();
    if (_compareAndroidRoutes) playback.standbyProbe?.cancel('正在定位播放进度');
    playback.cacheSession?.backgroundPrefetchAllowed = false;
    playback.cancelNextWarmup('用户正在定位播放进度');
    if (NakuDevice.isTV) {
      playback.tvCommentBudget.seeking(playback.presentationClock.elapsed);
    }
    playback.danmaku?.prepareForSeek();
    final server = _originalLease;
    final anchor = _selection;
    final native = playback.player;
    final original = _original;
    final target = Duration(
      milliseconds: position.inMilliseconds.clamp(0, limit.inMilliseconds),
    );
    if (server != null && server.miniMode != null && anchor != null &&
        original != null && (server.miniOffset != null ||
            original.edition.online?.miniTicket != null)) {
      final local = native is CinemaTVNativePlayer && native.canSeekMiniLocally(target);
      if (!local) {
        final mode = server.miniMode == 'direct' && target > Duration.zero
            ? 'remux' : server.miniMode!;
        unawaited(_restartMini(anchor, original, mode, target.inSeconds,
            _generation, seeking: true));
        return;
      }
      _miniRestart?.cancel();
      _miniRestart = null;
      if (playback.miniSeekNotice != null) {
        playback.miniNoticeTimer?.cancel();
        setState(() => playback.miniSeekNotice = null);
        _scheduleTVControlsHide();
      }
    }
    if (_original != null && position <= Duration.zero) {
      playback.lastOriginalPosition = Duration.zero;
    }
    final buffer = playback.cloudSeekBuffer;
    unawaited(
      buffer == null
          ? playback.player.seek(target)
          : buffer.seek(target, playback.player.seek).catchError((Object _) {
              if (identical(playback, _playback) && mounted && !_closing) {
                setState(() => _playbackNotice = '定位失败，请重试');
              }
            }),
    );
  }

  void _seekBy(int seconds) {
    final playback = _playback;
    if (playback == null || !playback.ready) return;
    _seekTo((playback.tvSeekGate.pending ?? playback.position) + Duration(seconds: seconds));
  }

  void _tryNextRoute() {
    _attempts = CinemaFailoverAttempts();
    _detailAttempts.clear();
    _failoverAnchor = _selection;
    if (_selection != null) _attempts.claim(_selection!);
    unawaited(_advanceAfterFailure('手动换线未找到可接续的线路。', explicit: true));
  }

  void _switchLoadedRoute(
    CinemaTitle title,
    int route, {
    CinemaPlaybackCandidate? matched,
  }) {
    if (_closing) return;
    _manualRouteSelection = true;
    _automaticProbePending = false;
    if (_probingRoutes) {
      _cancelRouteProbe();
      setState(() => _probeStatus = '已手动选择，取消自动切换');
    }
    if (_closing ||
        (_playback != null &&
            _original == null &&
            title.key == _title.key &&
            route == _routeIndex &&
            (matched == null || matched.episodeIndex == _episodeIndex) &&
            !_requiresEpisodeSelection)) {
      return;
    }
    final current = _selection;
    final position = _positionForEpisode(_routeIndex, _episodeIndex);
    final episode =
        matched?.episodeIndex ??
        (current == null
            ? null
            : cinemaMatchPlaybackEpisode(
                current: current,
                target: title,
                routeIndex: route,
              ));
    final broadcastMatch =
        episode == null &&
            current != null &&
            cinemaVarietyCategory(current.title.category)
        ? _catalogue
              .matching(current)
              .where((c) => c.title.key == title.key && c.routeIndex == route)
              .singleOrNull
        : null;
    final selectedEpisode = episode ?? broadcastMatch?.episodeIndex;
    if (selectedEpisode == null) {
      _selectForManual(title, route);
      return;
    }
    unawaited(
      _playEpisode(
        route,
        selectedEpisode,
        title: broadcastMatch?.title ?? title,
        source: broadcastMatch?.source ?? _catalogue.sourceFor(title),
        resumeAt: position,
        playWhenReady: matched == null ? null : _playWhenSwitchingSource,
      ),
    );
  }

  int _positionForEpisode(
    int routeIndex,
    int episodeIndex, {
    CinemaTitle? title,
  }) {
    final selected = title ?? _title;
    final playback = _playback;
    if (playback != null &&
        playback.ready &&
        (!_cloudSelection || playback.firstFrameRendered) &&
        playback.title.key == selected.key &&
        playback.routeIndex == routeIndex &&
        playback.episodeIndex == episodeIndex) {
      return playback.completed ? 0 : playback.position.inSeconds;
    }
    final saved = _lastPlaybackProgress;
    if (saved != null &&
        saved.titleKey == selected.key &&
        saved.routeIndex == routeIndex &&
        saved.episodeIndex == episodeIndex) {
      return saved.positionSeconds;
    }
    return cinemaResumePosition(
      selected,
      _preferences.resume ? widget.store.historyFor(selected) : null,
      routeIndex,
      episodeIndex,
    );
  }

  String _routeProbeLabel(
    CinemaTitle title,
    int route, {
    bool recommended = false,
    int? episodeIndex,
  }) {
    final selection = _selection;
    if (selection == null) return '';
    final index =
        episodeIndex ??
        cinemaMatchPlaybackEpisode(
          current: selection,
          target: title,
          routeIndex: route,
        );
    if (index == null) return '';
    final result = _probeResults['${title.key}::$route::$index'];
    return result == null
        ? ''
        : '\n${recommended ? '本次最佳 · ' : ''}${result.labelForRate(_rate)}';
  }

  Widget _routeRecommendation({bool compact = false, VoidCallback? onChosen}) {
    final best = _bestMeasuredRoute;
    return Container(
      key: ValueKey(
        compact ? 'route-recommendation-panel' : 'route-recommendation-main',
      ),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _copper.withValues(alpha: .09),
        border: Border.all(
          color: _copper.withValues(alpha: _refinedPalette ? .20 : .55),
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_probingRoutes)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _copper,
                  ),
                )
              else
                Icon(
                  best == null ? Icons.speed : Icons.workspace_premium,
                  size: 21,
                  color: _copper,
                ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _probingRoutes
                      ? '正在寻找最优线路'
                      : best != null
                      ? '本次最佳线路'
                      : '测速结果',
                  style: TextStyle(
                    color: _copper,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (_probeTotal > 0)
                Text(
                  '$_probeCompleted/$_probeTotal',
                  style: const TextStyle(color: _text, fontSize: 12),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (!_probingRoutes && best != null) ...[
            Text(
              '${best.candidate.source.name} · ${best.candidate.route.name}',
              style: const TextStyle(color: _text, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '${best.result.mbps!.toStringAsFixed(1)} Mbps',
              style: TextStyle(
                color: _copper,
                fontSize: compact ? 22 : 28,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              best.result.labelForRate(_rate),
              style: const TextStyle(color: _text, fontSize: 12),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            _probeStatus ?? '按实测速度和码率余量推荐',
            style: const TextStyle(color: _muted, fontSize: 12, height: 1.5),
          ),
          if (!_probingRoutes &&
              best != null &&
              _selection?.key != best.candidate.key)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.icon(
                onPressed: () {
                  onChosen?.call();
                  _useBestRoute(best);
                },
                icon: const Icon(Icons.bolt, size: 18),
                label: const Text('使用推荐线路'),
              ),
            ),
        ],
      ),
    );
  }

  bool _isSelectedEpisode(int index) =>
      !_requiresEpisodeSelection && index == _episodeIndex;

  StreamSubscription<CinemaShowCalendar>? _programmeUpdates;
  int _programmeRevision = 0;
  final _playerShowGuide = CinemaShowGuide();
  final _playingRouteGuide = CinemaShowGuide();

  // The header is rebuilt as playback progresses. Recompute its identity only
  // when the media, an available route or the programme changes.
  (CinemaTitle, int, int, CinemaShowPlaylist?, int, int, bool)? _headingKey;
  ({String label, CinemaShowPlaylist? order}) _programmePresentation = (
    label: '',
    order: null,
  );

  bool get _showPlaying =>
      _showPlaylist != null ||
      cinemaVarietyCategory(_title.category) ||
      cinemaVarietyCategory(widget.title.category);

  CinemaShowPlaylist? get _playOrder =>
      _showPlaylist == null
      ? _showPlaylist
      : _currentProgramme.order;

  String get _playingEpisodeName => _currentProgramme.label;

  ({String label, CinemaShowPlaylist? order}) get _currentProgramme {
    final current = _selection;
    if (current == null || _requiresEpisodeSelection) {
      return (label: '', order: null);
    }
    if (!_showPlaying) {
      return (label: cinemaEpisodeDisplayName(current.episode), order: null);
    }
    final key = (
      current.title,
      current.routeIndex,
      current.episodeIndex,
      _showPlaylist,
      _catalogue.episodeRevision,
      _programmeRevision,
      _manualRouteSelection,
    );
    if (_headingKey == key) return _programmePresentation;
    final rows = _showChoices(current);
    final row = cinemaPlayingShowRow(rows, current);
    final active = row ?? CinemaShowChoice(current);
    final saved = _showPlaylist?.selected;
    // A manual source can have just a date. Only carry a subtitle across if
    // the selected broadcast is demonstrably the same as the playing media.
    final useSaved =
        saved != null &&
        !identical(active, saved) &&
        (active.issue.isEmpty && saved.issue.isNotEmpty ||
            active.caption.isEmpty &&
                saved.caption.isNotEmpty &&
                (active.issue.isEmpty || saved.issue.isNotEmpty)) &&
        saved.part == active.part &&
        saved.info.compatibleSlot(active.info) &&
        cinemaPlayingShowRow([saved], current) != null;
    // Keep the selected order when a manual route is shorter. Only re-anchor
    // it when new programme evidence changes the active section or slot.
    final regroup =
        row != null &&
        saved != null &&
        (saved.group != active.group ||
            saved.info.section != active.info.section ||
            saved.issue.isEmpty && active.issue.isNotEmpty);
    _headingKey = key;
    return _programmePresentation = (
      label: (useSaved ? saved : active).displayLabel,
      order: regroup ? CinemaShowPlaylist.select(rows, row) : _showPlaylist,
    );
  }

  String get _nowPlayingTitle {
    final title = _showPlaying
        ? widget.title.title.replaceFirst(cinemaVarietyEdition, '').trim()
        : _title.title;
    final episode = _playingEpisodeName;
    return [
      if (title.isNotEmpty) title,
      if (episode.isNotEmpty && episode != title) episode,
    ].join(' · ');
  }

  Widget _playbackHeading() {
    final title = _nowPlayingTitle;
    return Tooltip(
      message: title,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth <
              MediaQuery.textScalerOf(context).scale(14) * 19;
          final episode = _playingEpisodeName;
          return Text(
            compact && _showPlaying && episode.isNotEmpty ? episode : title,
            key: ValueKey(_usesMacDesktopPlayer ? 'mac-now-playing' : 'mobile-now-playing'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: Colors.white),
          );
        },
      ),
    );
  }

  List<CinemaShowChoice> _showChoices(CinemaPlaybackCandidate current) {
    final rows = _playerShowGuide.build(
      [
        current.title,
        if (!_manualRouteSelection && widget.offlinePaths == null)
          for (final v in _catalogue.variants)
            if (v.key != current.title.key && v.sourceId != 'douban-discovery')
              ?_catalogue.loaded(v),
      ],
      _catalogue.sourceFor,
      // The catalogue has already classified all sources together. A
      // filtered manual route cannot invalidate that shared evidence.
      classify: !cinemaVarietyCategory(widget.title.category),
      road: _manualRouteSelection || widget.offlinePaths != null
          ? current.routeIndex
          : null,
    );
    if (!_manualRouteSelection &&
        widget.offlinePaths == null &&
        !rows.any((r) => r.contains(current)) &&
        current.showEpisode.section == CinemaShowSection.pure &&
        cinemaPlayingShowRow(rows, current) == null) {
      // Anonymous clips cannot be mapped to another source by index.
      return _playingRouteGuide.build(
        [current.title],
        _catalogue.sourceFor,
        road: current.routeIndex,
        classify: false,
      );
    }
    return rows;
  }

  Widget _episodePanel({
    bool embedded = false,
    bool includeSources = true,
    VoidCallback? onChosen,
  }) {
    final current = _selection;
    final playlist = _playOrder;
    final choices =
        current != null && _showPlaying
        ? _showChoices(current)
        : const <CinemaShowChoice>[];
    final route = _route;
    final currentEpisodeKey = GlobalKey();
    Widget header(int count) => Row(
          children: [
            const Text(
              '播放列表',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            if (choices.isEmpty)
              IconButton(
                tooltip: '定位当前集',
                icon: const Icon(Icons.my_location, size: 19),
                onPressed: () {
                  final current = currentEpisodeKey.currentContext;
                  if (current != null) {
                    Scrollable.ensureVisible(
                      current,
                      duration: _preferences.disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      alignment: .35,
                    );
                  }
                },
              ),
            IconButton(
              tooltip: _reverseEpisodes ? '选集正序' : '选集倒序',
              icon: const Icon(Icons.swap_vert),
              onPressed: () {
                setState(() => _reverseEpisodes = !_reverseEpisodes);
                unawaited(
                  widget.store.setExtra('reverseEpisodes', _reverseEpisodes),
                );
              },
            ),
            Text(
              choices.isEmpty
                  ? '${route?.episodes.length ?? 0} 集'
                  : '$count 项',
              key: const ValueKey('playlist-visible-count'),
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        );
    final filteredHeader = choices.isNotEmpty;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!filteredHeader) ...[
          header(choices.length),
          const SizedBox(height: 20),
        ],
        if (choices.isNotEmpty)
          CinemaShowPicker(
            choices: choices,
            headerBuilder: filteredHeader ? header : null,
            reverse: _reverseEpisodes,
            current: _requiresEpisodeSelection ? null : current,
            playingLabel: _playingEpisodeName,
            initialSection: playlist?.section ?? CinemaShowSection.main,
            select: (playlist) => _chooseProgramme(playlist, onChosen),
          ),
        if (includeSources) ...[_sourceControls(), const SizedBox(height: 20)],
        if (route == null || route.episodes.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text('暂时没有集数', style: TextStyle(color: _muted)),
          )
        else if (choices.isEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final index in List.generate(
                route.episodes.length,
                (i) => _reverseEpisodes ? route.episodes.length - 1 - i : i,
              ))
                SizedBox(
                  width: _usesMacDesktopPlayer &&
                          cinemaEpisodeDisplayName(route.episodes[index]).length > 7
                      ? 216
                      : embedded ? 130 : 118,
                  child: OutlinedButton(
                    key: _isSelectedEpisode(index) ? currentEpisodeKey : null,
                    onPressed: () {
                      onChosen?.call();
                      if (onChosen != null &&
                          _playback?.ready == true &&
                          _isSelectedEpisode(index))
                        return;
                      unawaited(_selectEpisode(_routeIndex, index));
                    },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 14,
                      ),
                      backgroundColor: _isSelectedEpisode(index)
                          ? _copper.withValues(alpha: 0.12)
                          : _surface,
                      foregroundColor: _isSelectedEpisode(index)
                          ? _copper
                          : _text,
                      side: BorderSide(
                        color: _isSelectedEpisode(index) ? _copper : _line,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                    child: Text(
                      _usesMacDesktopPlayer
                          ? cinemaEpisodeDisplayName(route.episodes[index])
                          : route.episodes[index].name,
                      maxLines: _usesMacDesktopPlayer ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 26),
        Text(
          _preferences.privateMode ? '隐身模式已开启，本次不会保存观看记录。' : '播放进度会自动保存在这台电脑。',
          style: const TextStyle(color: _muted, fontSize: 11, height: 1.7),
        ),
      ],
    );
    return embedded
        ? content
        : SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
            child: content,
          );
  }

  // Keep the current decoder, sound and clock alive while the paired Mini
  // checks the selected file. Only commit a lease for the same visible panel.
  Future<void> _switchTVDrive(
    OriginalMatches list,
    OriginalEdition chosen,
    VoidCallback close, {
    OriginalSelection? chosenAlternative,
  }) async {
    final lookup = _originalLookup;
    final drive = _miniClient.cloud(widget.store.extras['miniPlaybackMode']);
    final generation = _generation;
    final playing = _playback;
    if (_tvSourceHash == chosen.hash && _tvSourceWarmup != null) return;
    _cancelTVSourceWarmup();
    if (drive == null || lookup == null ||
        !OriginalLookup.sameTVWork(list.work, lookup.work)) {
      setState(() => _tvSourceStatus = '原画列表已变化，请重新打开片源');
      return;
    }
    final start = _positionForEpisode(_routeIndex, _episodeIndex);
    // The old decoder may report a transient zero while the new file is
    // opening. Follow forward progress, but never undo the user's position.
    int handoffTime() => math.max(start, _positionForEpisode(_routeIndex, _episodeIndex));
    final token = _tvSourceWarmup = CancelToken();
    bool live() => _isCurrent(generation) && _tvSheetOpen &&
        identical(playing, _playback) && identical(_tvSourceWarmup, token) &&
        !token.isCancelled && identical(_originalLookup, lookup) &&
        identical(_miniClient.cloud(widget.store.extras['miniPlaybackMode']), drive) &&
        OriginalLookup.sameTVWork(list.work, lookup.work);
    void status(String text) {
      if (live() && _tvSourceStatus != text) setState(() => _tvSourceStatus = text);
    }
    _tvSourceSnapshot = list;
    _tvSourceHash = chosen.hash;
    status('Mac mini · 正在读取原画');
    final used = <String>{};
    final pending = monotonic.clock.stopwatch();
    var renewed = false;
    var reason = '原画暂时不可读，保留当前播放';
    var hold = false;
    var committed = false;
    final revision = playing?.manualPlaybackRevision;
    bool canResume() => hold && !committed && _isCurrent(generation) &&
        identical(playing, _playback) && playing?.manualPlaybackRevision == revision;
    Future<void> holdForWindow() async {
      if (playing == null || hold || !_playWhenSwitchingSource || !live()) return;
      hold = true;
      await playing.player.pause();
    }
    OriginalStream? stream;
    try {
      await CinemaTVMediaEnvironment.instance.refresh();
      if (!live()) return;
      var selected = chosenAlternative ?? lookup.selectCloudEdition(chosen);
      // Always try the requested file first, even when the server has
      // changed the order of the files or re-issued their tickets.
      while (live() && selected != null && used.length < 3) {
        final current = selected;
        final file = current.edition;
        if (file.online?.miniTicket == null || !used.add(file.hash)) break;
        final attempt = ++_nextOriginalAttempt;
        final manual = file.hash == chosen.hash;
        final mode = _miniInitialMode(current, Duration(seconds: handoffTime()));
        // Keep playing during the first prepare. A cancelled or failed
        // handoff must never interrupt the current route.
        var requested = Duration(seconds: handoffTime());
        _logOriginal(attempt, 'panel', 'status=opening selected=$manual renewed=$renewed');
        try {
          stream = await _openMiniOriginal(
            current, token, (phase) {
              if (!manual) return;
              status(switch (phase) {
                OriginalStartupPhase.openingVideo => 'Mac mini · 正在准备画面',
                OriginalStartupPhase.readingVideo => 'Mac mini · 正在读取视频',
                _ => 'Mac mini · 正在连接原画',
              });
            },
            mode: mode,
            position: requested,
            pinned: manual,
            keepUhd: mode != 'hd',
          );
          // A server may discover a decoder constraint during the actual
          // probe. Rebase a promoted stream once instead of asking a short
          // manifest for an unavailable timestamp, or replaying old dialogue.
          if (live() && stream?.miniOffset != null && !hold &&
              handoffTime() > requested.inSeconds) {
            await holdForWindow();
            if (!live()) return;
            final effective = stream!.miniMode!;
            _logOriginal(attempt, 'panel',
                'status=rebase from=${requested.inSeconds} to=${handoffTime()} mode=$effective');
            await stream.close();
            stream = null;
            if (!live()) return;
            requested = Duration(seconds: handoffTime());
            stream = await _openMiniOriginal(
              current, token, (_) {}, mode: effective, position: requested,
              pinned: manual, keepUhd: effective != 'hd',
            );
          }
        } catch (error) {
          if (!live()) return;
          _logOriginal(attempt, 'panel', 'status=failed reason=${error.runtimeType}');
          if (manual && error is MiniStreamResponse) {
            // The server finished this attempt. Reopening the same grant
            // renews the cloud URL against the original file ID and size.
            // Refreshing the directory here may drop that exact file.
            if (!renewed && !error.recoveredAtHost) {
              renewed = true;
              status('Mac mini · 正在重连所选文件');
              used.remove(file.hash);
              selected = current;
              continue;
            }
            reason = '所选原画读取中断，保留当前播放';
            break;
          }
          if (manual && !renewed && _renewableMiniFailure(error)) {
            renewed = true;
            status('Mac mini · 正在重新连接所选版本');
            final fresh = await _renewMiniFile(lookup, current, token);
            if (!live()) return;
            if (fresh != null) {
              used.remove(file.hash);
              selected = fresh;
              continue;
            }
          }
          reason = switch (error) {
            MiniTicketExpired() => '原画地址已失效，保留当前播放',
            OriginalVideoRejected() => '所选文件与预检不符，保留当前播放',
            OriginalSupplyTooSlow() => '原画读取速度不足，保留当前播放',
            MiniOutputFailed() => '兼容转换失败，保留当前播放',
            _ => reason,
          };
        }
        if (!live()) return;
        if (stream != null) {
          final ready = (selection: current, stream: stream);
          final offset = miniHandoffPosition(
            windowed: stream.miniOffset != null,
            requested: requested.inSeconds,
            current: handoffTime(),
          );
          final play = canResume() || _playWhenSwitchingSource;
          committed = true;
          _logOriginal(attempt, 'panel', 'status=prepared resumeSeconds=$offset mode=${stream.miniMode}');
          _tvSourceWarmup = null;
          _tvSourceHash = null;
          _tvSourceSnapshot = null;
          _tvSourceStatus = null;
          _tvNeedsFreshTicket = false;
          _tvDriveReopened = renewed;
          _triedOriginals
            ..clear()
            ..addAll(used.where((hash) => hash != file.hash));
          _originalAttempts
            ..clear()
            ..[file.hash] = attempt;
          _pinnedOriginalVersion = manual;
          _manualRouteSelection = true;
          _automaticProbePending = false;
          close();
          stream = null; // ownership passes to the player
          await _playEpisode(
            _routeIndex, _episodeIndex, resumeAt: offset, playWhenReady: play,
            original: current, preparedOriginal: ready,
          );
          return;
        }
        // A manually selected lower resolution is not an invitation to
        // silently swap back to 4K or a different cut.
        // A transport failure says nothing about other cuts. Do not select
        // a sibling just because it ranked first in a refreshed directory.
        if (chosenAlternative != null || manual && renewed) break;
        // Keep playing the current route while the same directory is being
        // inspected. Never take a result for a closed panel or a new episode.
        pending.start();
        selected = await lookup.nextAvailable<OriginalSelection>((_) {
          if (!live()) return null;
          final next = lookup.tvCloudSelection?.matches.editions.where((e) =>
              e.hash != _original?.edition.hash && !used.contains(e.hash)).firstOrNull;
          return next == null ? null : lookup.selectCloudEdition(next);
        }, playback: true, whileCloudBusy: true,
            cancelled: token.whenCancel,
            budget: MiniCloudClient.searchBudget - pending.elapsed);
        pending.stop();
        if (!live() || selected == null) break;
        status('Mac mini · 正在尝试其他原画版本');
      }
    } finally {
      if (identical(_tvSourceWarmup, token)) {
        _cancelTVSourceWarmup();
        if (_isCurrent(generation) && _tvSheetOpen) {
          setState(() => _tvSourceStatus = reason);
        }
      }
      await stream?.close();
      if (canResume() && _tvSourceWarmup == null) {
        await playing?.player.play().catchError((Object _) {});
      }
    }
  }

  Future<void> _pickQuarkOriginal(
    OriginalLookup lookup,
    VoidCallback? onChosen,
  ) async {
    final generation = _generation;
    final edition = NakuDevice.isTV
        ? await showMiniQualities(context, lookup, playingHash: _original?.edition.hash)
        : await showCloudMovies(context, lookup);
    if (!_isCurrent(generation) ||
        !identical(lookup, _originalLookup) ||
        edition == null) {
      return;
    }
    final selection = lookup.selectCloudEdition(edition);
    if (selection == null) return;
    if (NakuDevice.isTV && onChosen != null && _playback?.ready == true &&
        _original?.edition.hash != edition.hash) {
      if (!_tvSheetOpen) return;
      await _switchTVDrive(selection.matches, edition, onChosen,
          chosenAlternative: edition.online?.miniSupplemental == true ? selection : null);
      return;
    }
    onChosen?.call();
    if (_playback?.ready == true && _original?.edition.hash == edition.hash) {
      return;
    }
    _triedOriginals.clear();
    _originalAttempts.clear();
    _pinnedOriginalVersion = true;
    _manualRouteSelection = true;
    _automaticProbePending = false;
    await _playEpisode(
      _routeIndex,
      _episodeIndex,
      resumeAt: _positionForEpisode(_routeIndex, _episodeIndex),
      playWhenReady: _playWhenSwitchingSource,
      original: selection,
    );
  }

  Widget _sourceControls({VoidCallback? onChosen}) {
    final current = _selection;
    final tv = NakuDevice.isTV && onChosen != null;
    // Keep manual switching on a confirmed match for the currently playing clip.
    final sameEpisode = <(String, int), CinemaPlaybackCandidate>{};
    final matches = onChosen != null && current != null
        ? _catalogue.matching(current) : const <CinemaPlaybackCandidate>[];
    for (final candidate in matches) {
        sameEpisode.putIfAbsent((
          candidate.title.key,
          candidate.routeIndex,
        ), () => candidate);
    }
    // Use the full candidate key (including URL fingerprint), never an index
    // from a previous episode projection. An original keeps its HD anchor.
    final tvSamples = <String, CinemaMediaProbeResult>{};
    if (tv && !_probingRoutes) {
      for (final candidate in matches) {
        final sample = _probeResults[candidate.key];
        if (candidate.source.id != originalCatalogSource.id &&
            sample != null && _canReuseMeasurement(sample) &&
            CinemaTVMediaEnvironment.instance.supports(sample)) {
          tvSamples[candidate.key] = sample;
        }
      }
    }
    final tvBest = tvSamples.isEmpty ? null : cinemaTVBestRegularCandidate(
      matches.where((c) => tvSamples.containsKey(c.key)),
      tvSamples, playbackRate: _rate,
    );
    final best = tv
        ? tvBest == null ? null : CinemaRouteMeasurement(
            tvBest, tvSamples[tvBest.key]!, playbackRate: _rate,
          )
        : _probingRoutes ? null : _bestMeasuredRoute;
    Widget routeChip(CinemaTitle detail, int route, {int? version}) {
      final road = detail.routes[route];
      final source = _catalogue.sourceFor(detail);
      final match = sameEpisode[(detail.key, route)];
      final available =
          onChosen == null ||
          current == null ||
          match != null ||
          version != null &&
              cinemaHasMovieVersions(current.title, current.routeIndex) &&
              cinemaSamePlaybackWork(current.title, detail);
      final target = version == null
          ? match
          : CinemaPlaybackCandidate(
              title: detail,
              source: source,
              routeIndex: route,
              episodeIndex: version,
            );
      final selected =
          _original == null &&
          _title.key == detail.key &&
          _routeIndex == route &&
          (version == null || _episodeIndex == version);
      final recommended =
          best?.candidate.title.key == detail.key &&
          best?.candidate.routeIndex == route &&
          (version == null || best?.candidate.episodeIndex == version);
      final label = [
        source.name,
        road.name,
        if (version != null) road.episodes[version].name,
        if (!available) '缺本集',
      ].join(' · ');
      final key = ValueKey(
        version == null
            ? 'playback-route:${detail.key}:$route'
            : 'playback-version:${detail.key}:$route:$version',
      );
      final probe = tv ? '' : _routeProbeLabel(
        detail,
        route,
        recommended: recommended,
        episodeIndex: version,
      );
      void choose() {
        onChosen?.call();
        _switchLoadedRoute(detail, route, matched: target);
      }
      if (tv) {
        final sample = target == null ? null : tvSamples[target.key];
        final active = _playback;
        final size = selected && active != null && active.width > 0 && active.height > 0
            ? '${active.width} × ${active.height}'
            : sample?.qualityEvidence == CinemaQualityEvidence.videoHeader &&
                    (sample?.width ?? 0) > 0 && (sample?.height ?? 0) > 0
                ? '${sample!.width} × ${sample.height}'
                : '';
        final stable = sample != null && sample.exactFullHD &&
            cinemaSustainableStartup(sample, playbackRate: _rate, television: true);
        final description = [
          if (size.isNotEmpty) size,
          if (version != null) road.episodes[version].name,
          if (detail.routes.length > 1 && road.name.isNotEmpty) road.name,
          if (sample?.mbps case final speed? when speed.isFinite && speed > 0)
            '${speed.toStringAsFixed(1)} Mbps',
          if (!available) '缺本集',
        ].join(' · ');
        return CinemaTVAuxiliaryAction(
          key: key,
          label: recommended && !selected
              ? stable ? '稳定 1080p · ${source.name}' : '推荐 · ${source.name}'
              : source.name,
          subtitle: description.isEmpty ? null : description,
          selected: selected,
          autofocus: selected && available,
          onPressed: available ? choose : null,
        );
      }
      return ChoiceChip(
        key: key,
        label: Text('$label$probe', style: const TextStyle(fontSize: 11)),
        selected: selected,
        avatar: recommended
            ? Icon(Icons.workspace_premium, color: _copper, size: 18)
            : null,
        side: recommended
            ? BorderSide(
                color: _copper.withValues(alpha: _refinedPalette ? .3 : 1),
                width: _refinedPalette ? 1 : 1.5,
              )
            : null,
        onSelected: available ? (_) => choose() : null,
        selectedColor: _copper.withValues(alpha: _refinedPalette ? .12 : .25),
      );
    }

    Widget regularRoutes() {
      Widget? playing, recommended;
      final others = <Widget>[];
      for (final variant in _catalogue.variants) {
        if (variant.sourceId == originalCatalogSource.id) continue;
        final detail = _catalogue.loaded(variant);
        if (detail == null) {
          final loading = _catalogue.isLoading(variant);
          others.add(CinemaTVAuxiliaryAction(
            key: ValueKey('tv-load:${variant.key}'),
            label: _catalogue.sourceFor(variant).name,
            subtitle: loading ? '读取中' :
                _catalogue.errors.containsKey(variant.key) ? '重试读取' : '读取线路',
            onPressed: loading ? null : () => _readSourceRoutes(variant),
          ));
          continue;
        }
        if (detail.routes.isEmpty) {
          others.add(CinemaTVAuxiliaryAction(
            label: _catalogue.sourceFor(detail).name,
            subtitle: '暂无线路', onPressed: null,
          ));
        }
        for (var i = 0; i < detail.routes.length; i++) {
          final count = detail.routes[i].episodes.length;
          final versions = count > 1 && cinemaHasMovieVersions(detail, i);
          for (var j = 0; j < (versions ? count : 1); j++) {
            final tile = routeChip(detail, i, version: versions ? j : null);
            if (_original == null && detail.key == _title.key &&
                i == _routeIndex && (!versions || j == _episodeIndex)) {
              playing = tile;
            } else if (best?.candidate.title.key == detail.key &&
                best?.candidate.routeIndex == i &&
                (!versions || best?.candidate.episodeIndex == j)) {
              recommended = tile;
            } else {
              others.add(tile);
            }
          }
        }
      }
      return CinemaTVRegularRoutes(
        key: const ValueKey('tv-regular-routes'),
        playing: playing,
        preferred: recommended,
        others: others,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: Text(
              '播放线路',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _muted, fontSize: NakuDevice.isTV ? 17 : 12),
            )),
            if (_canChooseSource)
              TextButton.icon(
                onPressed: _probingRoutes || tv && _tvSourceWarmup != null
                    ? null : _probeRoutes,
                icon: const Icon(Icons.speed, size: 18),
                label: Text(
                  _probingRoutes ? '测速 $_probeCompleted/$_probeTotal' :
                      tv && _original != null && best == null ? '查找 1080p' : '重新测速',
                ),
              ),
          ],
        ),
        if (widget.offlinePaths == null) ...[
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '打开影片时自动选线',
              style: TextStyle(fontSize: NakuDevice.isTV ? 18 : 12),
            ),
            subtitle: NakuDevice.isTV ? null : Text(
              _compareAndroidRoutes ? '优先稳定的 1920 × 1080，同画质选起播更快的线路' : '按片源顺序优先高清；手动选择会取消自动切换',
              style: const TextStyle(fontSize: 11),
            ),
            value: _autoBestRoute && !_manualRouteSelection,
            onChanged: (value) {
              setState(() {
                _autoBestRoute = value;
                _manualRouteSelection = !value;
                if (value && NakuDevice.isTV && _original == null &&
                    _source.kind == CinemaSourceKind.maccms) {
                  _qualityMode = CinemaPlaybackQuality.fullHD;
                  _regularHDPromoted = false;
                  _tvHlsUpgradeProbes = 0;
                  _playback?.hdChecked.clear();
                  _playback?.hdRetryAfter.clear();
                  _playback?.hdCheckAfter = Duration.zero;
                }
                _automaticProbePending = value && _playback?.ready != true;
                if (!value && _probingAutomatic) {
                  _cancelRouteProbe();
                  _probeStatus = '已关闭自动选线，保留当前线路';
                }
              });
              unawaited(widget.store.setExtra('autoBestRoute', value));
              if (value && _playback?.ready == true) {
                unawaited(_probeRoutes(automatic: true));
              }
            },
          ),
          if (tv && !_probingRoutes && _probeStatus != null && best == null)
            Text(_probeStatus!, style: const TextStyle(color: _muted, fontSize: 15)),
          if (!tv && (_probingRoutes || _probeStatus != null || best != null)) ...[
            _routeRecommendation(compact: true, onChosen: onChosen),
            const SizedBox(height: 12),
          ],
        ],
        if (!NakuDevice.isTV)
          const Text(
            '仅比较同一作品和集数；推荐基于本次实际视频读取，未解析的网页线路需先播放。',
            style: TextStyle(color: _muted, fontSize: 11),
          ),
        const SizedBox(height: 10),
        if (_originalLookup case final lookup? when NakuDevice.isTV && lookup.canBroadenCloud)
          ListTile(
            key: const ValueKey('tv-player-mini-qualities'),
            title: const Text('查看其他清晰度'),
            subtitle: Text(_tvSourceStatus ?? '夸克原画'),
            leading: const Icon(Icons.video_settings_rounded),
            onTap: () {
              if (_tvSourceWarmup != null) setState(_cancelTVSourceWarmup);
              _pickQuarkOriginal(lookup, onChosen);
            },
          ),
        if (_originalLookup case final lookup? when _quarkPlaybackOnly)
          ListTile(
            title: const Text('夸克原画'),
            subtitle: _original == null
                ? (lookup.cloudFiles.any((e) => e.online?.cloud?.manualOnly == true)
                    ? const Text('有文件待手动确认')
                    : null)
                : Text(
                    _original!.edition.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            selected: _original != null,
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _pickQuarkOriginal(lookup, onChosen),
          )
        else if ((_tvSourceSnapshot ?? _originalLookup?.playbackMatches) case final matches?
            when matches.editions.isNotEmpty)
          ExpansionTile(
            title: const Text('原画'),
            subtitle: Text(_tvSourceStatus ?? (tv && _original != null
                ? switch (_originalLease?.miniMode) {
                    'hevc' => 'Mini · 兼容转码',
                    'hd' => 'Mini · 1080p 转码',
                    'direct' => 'Mini · 原画直送',
                    'remux' => 'Mini · 原画转封装',
                    _ => '正在播放',
                  }
                : '${matches.editions.length} 个版本')),
            key: tv ? const ValueKey('tv-original-editions') : null,
            initiallyExpanded: !tv && _original != null,
            leading: tv ? Icon(_original == null ? Icons.movie_outlined : Icons.check_rounded) : null,
            onExpansionChanged: (open) {
              if (!open && _tvSourceWarmup != null) setState(_cancelTVSourceWarmup);
            },
            tilePadding: EdgeInsets.zero,
            children: [
              for (final edition in matches.editions)
                ListTile(
                  key: tv ? ValueKey(edition.hash) : null,
                  dense: !tv,
                  selected: _original?.edition.hash == edition.hash,
                  title: Text(edition.label),
                  subtitle: Text(
                    edition.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    if (NakuDevice.isTV && onChosen != null && _playback?.ready == true &&
                        edition.online?.miniTicket != null && _original?.edition.hash != edition.hash) {
                      unawaited(_switchTVDrive(matches, edition, onChosen));
                      return;
                    }
                    onChosen?.call();
                    if (onChosen != null &&
                        _playback?.ready == true &&
                        _original?.edition.hash == edition.hash)
                      return;
                    _triedOriginals.clear();
                    _originalAttempts.clear();
                    _pinnedOriginalVersion = true;
                    _manualRouteSelection = true;
                    _automaticProbePending = false;
                    unawaited(
                      _playEpisode(
                        _routeIndex,
                        _episodeIndex,
                        resumeAt: _positionForEpisode(
                          _routeIndex,
                          _episodeIndex,
                        ),
                        playWhenReady: onChosen == null
                            ? null
                            : _playWhenSwitchingSource,
                        original: (matches: matches, edition: edition),
                      ),
                    );
                  },
                ),
            ],
          ),
        if (_originalLookup case final lookup?
            when !_quarkPlaybackOnly && lookup.playbackMatches == null && _tvSourceSnapshot == null)
          ListTile(
            dense: true,
            title: const Text('原画'),
            subtitle: Text(
              _tvSourceStatus ?? (!lookup.playbackDone
                  ? '匹配中'
                  : lookup.incomplete
                  ? '连接失败，点此重试'
                  : '暂无匹配'),
            ),
            trailing: lookup.playbackDone
                ? const Icon(Icons.refresh_rounded, size: 16)
                : const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  ),
            onTap: lookup.playbackDone
                ? () {
                    final anchor = _selection;
                    if (anchor == null) return;
                    (widget.originalSearch ?? CinemaOriginalSearch.instance)
                        .invalidate(
                          originalLibraryTitle(
                            anchor.title,
                            null,
                            identity: _title,
                          ),
                          cinemaEpisodeLookupLabel(
                            anchor.episode,
                            title: anchor.title,
                          ),
                        );
                    setState(() => _lookupOriginal(anchor));
                  }
                : null,
          ),
        if (tv) regularRoutes() else
        for (final variant in _catalogue.variants.where(
          (v) => v.sourceId != originalCatalogSource.id,
        )) ...[
          if (_catalogue.loaded(variant) case final detail?)
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (var i = 0; i < detail.routes.length; i++)
                  if (onChosen != null &&
                      detail.routes[i].episodes.length > 1 &&
                      cinemaHasMovieVersions(detail, i))
                    for (
                      var version = 0;
                      version < detail.routes[i].episodes.length;
                      version++
                    )
                      routeChip(detail, i, version: version)
                  else
                    routeChip(detail, i),
                if (detail.routes.isEmpty)
                  Text(
                    '${_catalogue.sourceFor(detail).name}：暂无线路',
                    style: TextStyle(color: _muted, fontSize: NakuDevice.isTV ? 16 : 11),
                  ),
              ],
            )
          else
            OutlinedButton(
              onPressed: _catalogue.isLoading(variant)
                  ? null
                  : onChosen == null
                  ? () => _loadAndSwitchVariant(variant)
                  : () => _readSourceRoutes(variant),
              child: Text(
                '${_catalogue.sourceFor(variant).name} · ${_catalogue.isLoading(variant)
                    ? '读取中'
                    : _catalogue.errors.containsKey(variant.key)
                    ? '重试读取'
                    : '读取线路'}',
                style: TextStyle(fontSize: NakuDevice.isTV ? 17 : 11),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _tag(String label, {bool accent = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: accent ? _copper.withValues(alpha: 0.1) : _surface,
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: _line),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 11, color: accent ? _copper : _muted),
    ),
  );

  static String _time(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }
}

class _CinemaStartupStatus extends StatefulWidget {
  const _CinemaStartupStatus({required this.label, this.preferHD});
  final String label;
  final VoidCallback? preferHD;

  @override
  State<_CinemaStartupStatus> createState() => _CinemaStartupStatusState();
}

class _CinemaStartupStatusState extends State<_CinemaStartupStatus> {
  Timer? _show;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _show = Timer(const Duration(milliseconds: 350), () {
      setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _show?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final label = IgnorePointer(
      child: Semantics(
        liveRegion: true,
        child: Text(
          widget.label,
          key: const ValueKey('cinema-startup-status'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: Color(0xffd1cdd2)),
        ),
      ),
    );
    if (widget.preferHD == null) return label;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        label,
        TextButton.icon(
          onPressed: widget.preferHD,
          icon: const Icon(Icons.hd_outlined, size: 18),
          label: const Text('优先 1080p'),
          style: TextButton.styleFrom(foregroundColor: Colors.white),
        ),
      ],
    );
  }
}

class _CinemaPlayback {
  _CinemaPlayback(
    this.title,
    this.routeIndex,
    this.episodeIndex,
    this.generation,
    this.preferences,
    this.createPlayer, {
    required this.originalPlayback,
    required this.playedOriginal,
    required this.androidNativeHls,
    required this.miniDirectMbps,
    required this.useMpvOriginalFrameSignal,
  });
  // originalPlayback controls mpv tuning. The source flag also covers TV
  // streams rendered by Media3 and belongs to this playback generation.
  final bool originalPlayback;
  final bool playedOriginal;
  final bool androidNativeHls;
  final double? miniDirectMbps;
  final bool useMpvOriginalFrameSignal;
  final CinemaTitle title;
  final int routeIndex;
  final int episodeIndex;
  final int generation;
  final CinemaPlayerPreferences preferences;
  final Player Function(PlayerConfiguration configuration)? createPlayer;
  CinemaPlaybackPreferences? playbackPreferences;
  CinemaTrackPreference? pendingAudio, pendingSubtitle;
  int preferenceRevision = 0, persistedPreferenceRevision = 0;
  Future<void>? trackRestore;
  bool recheckTracks = false;
  late final Player player = _createPlayer();
  late final CinemaHomePodPlayerRoute homepodAudioRoute;

  Player _createPlayer() {
    final config = preferences.configurationFor(
      originalPlayback: originalPlayback,
      verboseFrameSignal: useMpvOriginalFrameSignal,
    );
    final created =
        createPlayer?.call(config) ??
        (Platform.isAndroid && (NakuDevice.isTV || androidNativeHls)
            ? CinemaTVNativePlayer(configuration: config, miniDirectMbps: miniDirectMbps)
            : Player(configuration: config));
    homepodAudioRoute = CinemaHomePodPlayerRoute(created);
    return created;
  }

  late final controller = VideoController(
    player,
    initializeBeforeFrame: Platform.isMacOS,
    configuration: preferences.videoConfiguration,
  );
  late final resumeHealth = CinemaTVBackgroundPolicy(
    minimumReserve: const Duration(seconds: 8),
    stableFor: const Duration(seconds: 8),
  );
  late final liveSubtitles = CinemaLiveSubtitles(player);
  late final bufferMonitor = CinemaBufferMonitor(player);
  CinemaKeyboardTransport? keyboardTransport;
  CinemaMobileHoldRate? mobileHold;
  CinemaSeasonSubtitleController? subtitles;
  CinemaSubtitleAutoSync? subtitleAutoSync;
  CinemaDanmakuController? danmaku;
  Duration? _lastAdSeekEnd;
  final _adSeekClock = Stopwatch();
  bool _adActionPending = false;
  bool _adFallbackActive = false;
  bool _adMuted = false;
  double? _adOriginalRate;
  static const _adRate = 2.0;

  void skipMarkedAd(Duration position) {
    if (_adActionPending) return;
    final ad = cacheSession?.adBreaks
        .where((ad) => position >= ad.start && position < ad.end)
        .firstOrNull;
    if (ad == null || _lastAdSeekEnd != ad.end) {
      if (_adFallbackActive) {
        _lastAdSeekEnd = null;
        _adFallbackActive = false;
        _runAdAction(_restoreAdPlayback);
        return;
      }
      _lastAdSeekEnd = null;
      if (ad == null) return;
      _lastAdSeekEnd = ad.end;
      _adSeekClock
        ..reset()
        ..start();
      danmaku?.prepareForSeek();
      _runAdAction(() => player.seek(ad.end));
    } else if (!_adFallbackActive &&
        _adSeekClock.elapsed >= const Duration(milliseconds: 1200)) {
      _adFallbackActive = true;
      _runAdAction(() async {
        final native = player.platform;
        if (native is NativePlayer) {
          try {
            if (await native.getProperty('mute') == 'no' &&
                player.state.position >= ad.start &&
                player.state.position < ad.end) {
              await native.setProperty('mute', 'yes');
              _adMuted = true;
            }
          } catch (_) {
            // Some backends only support playback speed changes.
          }
        }
        if (player.state.position >= ad.start &&
            player.state.position < ad.end &&
            player.state.rate < _adRate) {
          _adOriginalRate = player.state.rate;
          await player.setRate(_adRate);
        }
      });
    }
  }

  Future<void> _restoreAdPlayback() async {
    final rate = _adOriginalRate;
    _adOriginalRate = null;
    final native = player.platform;
    try {
      if (_adMuted && native is NativePlayer) {
        await native.setProperty('mute', 'no');
      }
    } finally {
      _adMuted = false;
      if (rate != null && player.state.rate == _adRate) {
        await player.setRate(rate);
      }
    }
  }

  void _runAdAction(Future<void> Function() action) {
    _adActionPending = true;
    unawaited(
      Future<void>.sync(action)
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(() => _adActionPending = false),
    );
  }

  String lastStage = 'created';
  bool _controllerDiagnosticsAttached = false;

  void logStage(String stage) {
    lastStage = stage;
    KazumiLogger().i('Cinema playback $generation: $stage', forceLog: true);
  }

  void observeControllerInitialization() {
    if (player is CinemaTVNativePlayer) return;
    if (_controllerDiagnosticsAttached) return;
    _controllerDiagnosticsAttached = true;
    // Observe when the video surface first needs the lazy controller, without
    // moving its creation earlier in the playback lifecycle.
    unawaited(
      controller.platform.future.then<void>(
        (_) => logStage('controller-ready'),
        onError: (Object error, StackTrace _) {
          // Exception messages may contain media paths or URLs.
          logStage('controller-error(type=${error.runtimeType})');
        },
      ),
    );
  }

  // These controls display whole seconds. Keep decoder precision for playback,
  // subtitles and cache decisions without rebuilding the control rows per tick.
  // Subscribe only while the HUD is visible. Buffering can continue while
  // paused and a final playlist may arrive without another position tick.
  late final tvClock = Stream<void>.multi((out) {
    final clocks = [
      for (final stream in [player.stream.position, player.stream.duration, player.stream.buffer])
        stream.map((d) => d.inSeconds).distinct().listen((_) => out.add(null)),
    ];
    out.onCancel = () async {
      for (final sub in clocks) {
        await sub.cancel();
      }
    };
  });
  Duration? movieEstimate;
  Duration get tvDisplayDuration {
    if (duration > Duration.zero) return duration;
    final estimate = movieEstimate;
    if (estimate == null || estimate <= position || estimate < player.state.buffer) {
      return Duration.zero;
    }
    return estimate;
  }

  Duration get tvSeekEnd {
    final display = tvDisplayDuration;
    if (display > Duration.zero) return display;
    final native = player;
    if (native is CinemaTVNativePlayer && native.miniOffset != null) {
      return native.seekableEnd;
    }
    return duration;
  }

  late final displayPosition = player.stream.position.distinct(
    (previous, next) => previous.inSeconds == next.inSeconds,
  );
  final subscriptions = <StreamSubscription<dynamic>>[];
  Timer? fatalErrorTimer;
  final watchdog = CinemaPlaybackWatchdog();
  final originalStall = CinemaOriginalStallMonitor();
  final cloudWatch = CloudPlaybackWatch();
  final supplyForecast = CinemaSupplyForecast();
  Duration? lastForecastWarm;
  final pressure = CinemaPlaybackPressure();
  late final tvCommentBudget = CinemaTVCommentBudget();
  int? remoteTrackKey;
  bool modeRemembered = false;
  String? skipOwner;
  CinemaSkipRun? skips;
  CinemaSkipPart? skipOffer;
  Duration? skipUndo;
  Timer? undoTimer;
  bool _readingDrops = false;
  int? mpvDropped;
  double? sourceFps;
  int counterEpoch = 0;
  Future<void> sampleMpv() async {
    if (_readingDrops || player is CinemaTVNativePlayer) return;
    final epoch = counterEpoch;
    _readingDrops = true;
    try {
      final engine = player.platform;
      if (engine is! NativePlayer) return;
      final counters = await Future.wait([
        engine.getProperty('frame-drop-count'),
        engine.getProperty('decoder-frame-drop-count'),
        if (sourceFps == null) engine.getProperty('container-fps'),
      ]).timeout(const Duration(milliseconds: 700));
      if (epoch != counterEpoch) return;
      if (counters.length > 2) sourceFps = double.tryParse(counters[2]);
      mpvDropped =
          (int.tryParse(counters[0]) ?? 0) + (int.tryParse(counters[1]) ?? 0);
    } catch (_) {
      mpvDropped = null;
    } finally {
      _readingDrops = false;
    }
  }

  void resetPressure() {
    counterEpoch++;
    mpvDropped = null;
    pressure.reset();
    if (NakuDevice.isTV) tvCommentBudget.reset();
    danmaku?.reduceLoad = false;
  }

  Timer? watchdogTimer;
  Timer? miniNoticeTimer;
  final tvSeekGate = CinemaTVSeekGate();
  final tvRecentFrames = CinemaTVRecentFrames();
  Timer? tvExperienceTimer;
  bool tvEarlyStall = false;
  String? miniSeekNotice;
  Duration position = Duration.zero;
  Duration lastOriginalPosition = Duration.zero;
  Duration duration = Duration.zero;
  int width = 0;
  int height = 0;
  bool opened = false;
  bool firstFrameObserved = false, firstFrameRendered = false;
  Timer? firstFrameTimer;
  Duration? firstFrameTimeout;
  int manualPlaybackRevision = 0;
  String? mediaUrl;
  late final timelineFrames = CinemaTimelineFrames(_previewMedia);
  Future<CinemaPreviewMedia?> _previewMedia(Duration target) async {
    final uri = Uri.tryParse(mediaUrl ?? '');
    if (!ready || player.state.buffering || uri == null) return null;
    final last = duration - const Duration(milliseconds: 120);
    if (last <= Duration.zero) return null;
    final at = target > last ? last : target;
    if (uri.scheme == 'file') {
      return (url: uri, offset: at, hlsSegment: false);
    }
    final session = cacheSession;
    if (session == null) return null;
    final fragment = await session.previewSegment(
      at,
      allowFetch:
          !player.state.playing ||
          player.state.buffer - position > const Duration(seconds: 14),
    );
    return fragment == null
        ? null
        : (url: fragment.url, offset: fragment.offset, hlsSegment: true);
  }

  Map<String, String> mediaHeaders = const {};
  VideoSourceFormat mediaFormat = VideoSourceFormat.auto;
  CinemaCacheSession? cacheSession;
  CinemaPauseCachePolicy? pauseCache;
  CinemaNASPlaybackSession? nasSession;
  Stopwatch? firstFrameWatch;
  int? originalAttempt;
  Stopwatch? originalDecodeClock;
  bool keepOriginalForRetry = false;
  final originalStartupGuard = CinemaOriginalStartupGuard();
  CancelToken? miniCompanion;
  Timer? originalStartupTimer, reserveLimit;
  final continuity = CinemaPresentationProgress();
  bool continuityReported = false;
  final presentationClock = monotonic.clock.stopwatch();
  final originalProgress = CinemaPresentationProgress();
  final transferProgress = CinemaPresentationProgress();
  bool awaitingTransfer = false, transferred = false;
  final handoffFrames = CinemaCastRenderedProgress();
  final warmupPolicy = CinemaTVBackgroundPolicy(
    minimumReserve: const Duration(seconds: 20),
  );
  bool warmedNext = false;
  CancelToken? nextWarmup;
  CancelToken? standbyProbe;
  Duration nextStandbyCheck = Duration.zero;
  final hdChecked = <String>{};
  final hdRetryAfter = <String, Duration>{};
  Duration hdCheckAfter = Duration.zero;
  int standbyIndex = 0;

  void cancelNextWarmup(String reason) {
    final token = nextWarmup;
    if (token == null) return;
    nextWarmup = null;
    warmedNext = false;
    token.cancel(reason);
  }

  OriginalCloudSeekBuffer? cloudSeekBuffer;
  bool ready = false;
  bool completed = false;
  ({int position, int duration, bool completed})? persistedProgress;
  Future<void>? _disposal;

  Future<void> dispose() => _disposal ??= _dispose();
  Future<void> _dispose() async {
    cloudSeekBuffer?.close();
    standbyProbe?.cancel('播放已结束');
    timelineFrames.close();
    pauseCache?.close();
    firstFrameTimer?.cancel();
    originalStartupTimer?.cancel();
    undoTimer?.cancel();
    tvSeekGate.close();
    tvRecentFrames.close();
    tvExperienceTimer?.cancel();
    miniNoticeTimer?.cancel();
    miniCompanion?.cancel();
    reserveLimit?.cancel();
    // Reading player also initializes its route binding if creation was lazy.
    final disposingPlayer = player;
    await homepodAudioRoute.dispose();
    if (disposingPlayer is CinemaTVNativePlayer) {
      try {
        await player.stop();
      } catch (_) {
        // Release below still closes a terminal MediaCodec error.
      }
    }
    await mobileHold?.close();
    await keyboardTransport?.close();
    try {
      await subtitles?.flush();
    } catch (_) {
      KazumiLogger().w('Cinema: subtitle preferences could not be saved');
    }
    subtitles?.close();
    subtitleAutoSync?.dispose();
    await danmaku?.close();
    cancelNextWarmup('播放已结束，取消下一集预热');
    liveSubtitles.dispose();
    bufferMonitor.dispose();
    // External close detaches its listeners synchronously. Persistence and
    // cancellation completion must not delay decoder or NAS task release.
    final closingExternal = closeCinemaExternalSubtitles(player);
    // Keep early errors observed while still awaiting/reporting them below.
    closingExternal.ignore();
    final closingNAS = nasSession?.close();
    final closingCache = cacheSession?.close();
    // Disk pruning and NAS teardown can finish after the decoder is released.
    final housekeeping = Future.wait<void>([
      closingExternal,
      if (closingCache != null) closingCache,
      if (closingNAS != null) closingNAS,
    ]);
    housekeeping.ignore();
    watchdogTimer?.cancel();
    fatalErrorTimer?.cancel();
    try {
      await Future.wait([
        for (final subscription in subscriptions) subscription.cancel(),
      ]);
    } finally {
      subscriptions.clear();
      try {
        await player.dispose();
      } finally {
        await housekeeping;
      }
    }
  }
}
