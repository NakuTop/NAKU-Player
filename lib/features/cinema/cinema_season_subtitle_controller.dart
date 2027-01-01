import 'dart:async';
import 'dart:io' show Platform;
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:flutter/foundation.dart';
import 'cinema_subtitle_auto_sync.dart';
import 'package:media_kit/media_kit.dart';
import 'cinema_external_subtitles.dart';
import 'cinema_caption_translation.dart';
import 'cinema_online_subtitles.dart';
import 'cinema_season_subtitle_preferences.dart';
import 'cinema_store.dart';
import 'cinema_subtitle_sync_preferences.dart';
import 'cinema_subtitle_timing.dart';
import 'cinema_media_identity.dart';
import 'cinema_macos_subtitles.dart';
import 'cinema_tv_native_player.dart' show CinemaTVNativePlayer;
import 'cinema_saved_subtitle.dart';
import 'cinema_season_subtitle_prefetch.dart';

typedef CinemaSeasonSubtitleApply =
    Future<void> Function(
      Player player,
      String text, {
      String title,
      String language,
      bool Function()? isCurrent,
    });

/// One playback owns its subtitle requests. Late results can never overwrite a
/// manual selection or load the preceding episode's captions into a new player.
class CinemaSeasonSubtitleController {
  CinemaSeasonSubtitleController({
    required this.player,
    required CinemaStore store,
    required this.seriesIdentity,
    required String mediaIdentity,
    required this.query,
    String imdbId = '',
    this.originalNames = const [],
    this.onMovieRuntime,
    this.localChineseSubtitle,
    this.miniTranslation,
    this.year = '',
    this.mediaRelease = '',
    this.canResume,
    bool automateMissing = false,
    this.originalPlayback = false,
    this.autoSync,
    this.seasonEpisodes = const [],
    this.prefetchClientFactory,
    CinemaOnlineSubtitles? client,
    CinemaSeasonSubtitleApply? apply,
  }) : _initialImdbId = imdbId,
       automateMissing = automateMissing || originalPlayback,
       preferences = CinemaSeasonSubtitlePreferences(store),
       _saved = CinemaSavedSubtitleStore(store, mediaIdentity),
       _client = client,
       _apply = apply ?? applyCinemaExternalSubtitle {
    bindCinemaSubtitleTiming(
      player,
      store,
      mediaIdentity,
      fallbackTiming: (_) => _inheritedTiming,
      onTimingSaved: (content, timing) async {
        final inherits = !_closed && content == _trackedFingerprint;
        await _saved.updateTiming(content, timing);
        if (inherits) {
          await preferences.updateTiming(seriesIdentity, query.season, timing);
        }
      },
    );
    cinemaExternalSubtitleState(player).disableSavedSelection = disable;
  }

  final bool automateMissing, originalPlayback;
  final CinemaSubtitleAutoSync? autoSync;
  final List<CinemaSubtitleQuery> seasonEpisodes;
  final CinemaOnlineSubtitles Function()? prefetchClientFactory;
  CinemaSeasonSubtitlePrefetch get prefetch =>
      CinemaSeasonSubtitlePrefetch.forStore(preferences.store);
  final status = ValueNotifier<String>('自动字幕待检查');
  bool automaticEnabled = true;
  final Player player;
  final String seriesIdentity, _initialImdbId, mediaRelease, year;
  final List<String> originalNames;
  final ValueChanged<Duration>? onMovieRuntime;
  final Future<({String name, String text})?> Function()? localChineseSubtitle;
  final Future<List<String>?> Function(List<String>)? miniTranslation;

  CinemaSubtitlePlayback? get searchPlayback => cinemaMacSubtitles
      ? (query: query, names: originalNames, release: mediaRelease)
      : null;
  String? _resolvedImdbId;
  String get imdbId => _resolvedImdbId ?? _initialImdbId;
  Future<String>? _identity;

  Future<String> _originalIdentity() => _identity ??= () async {
    final client = _client ??= CinemaOnlineSubtitles();
    final id = await client.resolveOriginal(
      type: query.type,
      year: year,
      imdbId: _initialImdbId,
      names: originalNames,
    );
    if (!_closed && id.isNotEmpty) _resolvedImdbId = id;
    return id;
  }();

  Future<void> _fetchRuntime() async {
    final id = await _originalIdentity();
    if (_closed || id.isEmpty || _client == null) return;
    final runtime = await _client!.originalMovieRuntime(id);
    if (!_closed && runtime != null) onMovieRuntime?.call(runtime);
  }

  final CinemaSubtitleQuery query;
  final bool Function()? canResume;
  final CinemaSeasonSubtitlePreferences preferences;
  final CinemaSavedSubtitleStore _saved;
  CinemaOnlineSubtitles? _client;
  final CinemaSeasonSubtitleApply _apply;
  CinemaSubtitleTiming? _inheritedTiming;
  String? _trackedFingerprint;
  int _revision = 0;
  bool _closed = false, _manual = false, _loaded = false;
  Future<void>? _attempt;
  Future<void> Function()? _resumeAfterSearch;
  final _tried = <String>{};
  void Function(String)? _watchTracks;
  String? _embeddedId;
  bool _checkingTracks = false, _checkAgain = false;
  Future<void>? _loading;

  CinemaSeasonSubtitleProfile? _seasonProfile() {
    if (query.type != 'series') return null;
    final value = preferences.read(seriesIdentity, query.season);
    // A previous automatic English fallback is not a language preference.
    if (cinemaMacSubtitles &&
        originalPlayback &&
        value != null &&
        !cinemaSubtitleLanguageMatches(value.language, 'zh') &&
        (!value.manual || !value.appliesTo(query.episode))) {
      return null;
    }
    return value;
  }

  // Keep detection scoped to the current decoded video. A manually imported
  // file or season choice wins even when restored from a prior session.
  bool _autoText(CinemaExternalSubtitleState ext) {
    if (_closed || !automaticEnabled || _pinned != null) return false;
    if (ext.active.value) {
      if (ext.origin != 'automatic') return false;
      final profile = _seasonProfile();
      return profile == null || !profile.manual || !profile.appliesTo(query.episode);
    }
    return !_manual && player.state.track.subtitle.id != 'no';
  }

  void sampleVideoCaptions(Duration clock) {
    final native = player;
    if (_closed || native is! CinemaTVNativePlayer ||
        !native.state.playing || native.state.buffering) return;
    final ext = cinemaExternalSubtitleState(native);
    final start = native.state.position;
    native.frameCaptions.tick(clock,
      hasText: ext.active.value ? ext.text.value.isNotEmpty : native.state.subtitle.isNotEmpty,
      automatic: _autoText(ext),
      current: () => !_closed && native.state.playing && !native.state.buffering &&
          (native.state.position-start).abs() < const Duration(seconds: 2) &&
          _autoText(ext));
  }

  void _revealManual() {
    final native = player;
    if (native is CinemaTVNativePlayer) native.frameCaptions.showAdditional(true);
  }

  // Track indices are valid only for one Media3 group. Keep the user's
  // explicit choice only while this exact file is open, including re-seeks.
  ({SubtitleTrack track, String? role})? _pinned;
  String? _recovering;

  void pinNativeSelection(SubtitleTrack track) {
    final native = player;
    if (native is! CinemaTVNativePlayer || !originalPlayback ||
        track.data || track.uri || const {'auto', 'no'}.contains(track.id)) {
      return;
    }
    _revealManual();
    _pinned = (track: track, role: native.trackRole('subtitle', track.id));
  }

  Future<void> _restorePinned(CinemaTVNativePlayer native) async {
    final pin = _pinned;
    if (pin == null || _closed || _recovering != null) return;
    final previous = pin.track;
    final selected = native.state.track.subtitle;
    if (selected.data || selected.uri || selected.id == 'no') return;
    final matching = native.state.tracks.subtitle.where((track) =>
        !track.data && !track.uri && !const {'no', 'auto'}.contains(track.id) &&
        native.supportsSubtitleTrack(track) &&
        native.trackRole('subtitle', track.id) == pin.role &&
        track.title == previous.title && track.language == previous.language &&
        track.codec == previous.codec).toList();
    final named = (previous.title ?? '').isNotEmpty ||
        (previous.language ?? '').isNotEmpty;
    final target = matching.where((t) => t.id == previous.id).firstOrNull ??
        (named && matching.length == 1 ? matching.single : null);
    if (target == null || selected.id == target.id) return;
    _recovering = target.id;
    try {
      await native.setSubtitleTrack(target);
    } catch (_) {
      // Wait for the next Media3 group, never retry on each clock tick.
    } finally {
      _recovering = null;
    }
  }

  // mpv may publish the video track before enumerating the subtitle tracks.
  // Install the observer only after honoring off/manual selections.
  Future<void> onEmbeddedTracksChanged() async {
    if (_pinned != null && player is CinemaTVNativePlayer) {
      await _restorePinned(player as CinemaTVNativePlayer);
      return;
    }
    if (_watchTracks == null || _manual || _closed) return;
    if (_checkingTracks) {
      _checkAgain = true;
      return;
    }
    _checkingTracks = true;
    try {
      do {
        _checkAgain = false;
        final notice = _watchTracks;
        if (notice == null || _closed || _manual) return;
        final revision = _revision;
        final before = _embeddedId;
        if (await _selectEmbeddedChinese(revision, notice) &&
            _current(revision) &&
            before != _embeddedId) {
          // Invalidate a still-running OCR pass, sidecar read or web request.
          _revision++;
          _trackedFingerprint = null;
          autoSync?.cancel();
        }
      } while (_checkAgain);
    } finally {
      _checkingTracks = false;
    }
  }

  Future<void> disable() async {
    automaticEnabled = false;
    beginManualSelection();
    status.value = '已关闭本视频自动字幕';
    // Hiding this episode's captions must not cancel the season the user
    // already chose to download. The season opt-out has its own cancellation.
    await _saved.disable();
  }

  Future<void> rememberNativeSelection(SubtitleTrack track) async {
    if (track.id == 'auto' && originalPlayback && player is CinemaTVNativePlayer) {
      await setAutomaticEnabled(true);
      return;
    }
    if (track.id == 'no') {
      await disable();
      return;
    }
    beginManualSelection();
    automaticEnabled = false;
    pinNativeSelection(track);
    status.value = '已记住手动选择的片源字幕';
    await _saved.save(
      CinemaSavedSubtitle(
        nativeTrack: track.id,
        title: track.title ?? '',
        language: track.language ?? '',
      ),
    );
  }

  Future<void> setAutomaticEnabled(bool enabled) async {
    if (_closed) return;
    if (!enabled) {
      await disable();
      await player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final native = player;
    if (native is CinemaTVNativePlayer) native.frameCaptions.showAdditional(false);
    _manual = false;
    _loaded = false;
    _pinned = null;
    _embeddedId = null;
    automaticEnabled = true;
    _client = null;
    _tried.clear();
    await _saved.clear();
    await load();
  }

  Future<void> rememberCurrent({bool align = true}) async {
    _revealManual();
    final inherit = await _primeSeasonFromCurrent();
    await _rememberFile(inheritToSeason: inherit);
    if (inherit) {
      await _cacheCurrentSeason();
      prefetchSeason();
    }
    if (align) _alignFresh();
  }

  /// Imported files and caches from older releases also seed a season search.
  /// Valid dialogue establishes the language; unknown release families are
  /// downloaded without transferring this file's timing to a different cut.
  Future<bool> _primeSeasonFromCurrent() async {
    final session = cinemaExternalSubtitleState(player);
    if (query.type != 'series' ||
        !session.active.value ||
        !cinemaSubtitleEpisodeMatches(
          session.title,
          query.season,
          query.episode,
        )) {
      return false;
    }
    var language = session.language;
    if (const ['', 'und', 'null'].contains(language)) {
      language = RegExp(r'[\u3400-\u9fff]').hasMatch(session.normalizedSubtitle)
          ? 'zh'
          : 'eng';
      session.language = language;
    }
    try {
      await preferences.remember(
        seriesIdentity: seriesIdentity,
        season: query.season,
        fromEpisode: query.episode,
        queryTitle: query.title,
        imdbId: imdbId,
        manual: session.origin == 'manual',
        row: {
          'verified': true,
          'subtitleFileName': session.title,
          'lang': language,
          'provider': '已加载文件',
        },
        timing: session.timing.value,
      );
      _trackedFingerprint = session.fingerprint;
      return true;
    } on FormatException {
      return false;
    }
  }

  void _alignFresh() {
    final session = cinemaExternalSubtitleState(player);
    if (session.delay == 0 && session.timing.value.scale == 1) {
      unawaited(autoSync?.run() ?? Future<void>.value());
    }
  }

  void beginManualSelection() {
    autoSync?.cancel();
    _manual = true;
    _pinned = null;
    _watchTracks = null;
    _embeddedId = null;
    _loading = null;
    _revision++;
    _inheritedTiming = null;
    _client?.close();
  }

  bool _current(int revision) => !_closed && !_manual && revision == _revision;

  Future<void> remember(CinemaOnlineSubtitleSelection selection) async {
    if (_closed) return;
    automaticEnabled = true;
    status.value = '已加载手动选择的字幕';
    final manualSession = cinemaExternalSubtitleState(player);
    _revealManual();
    manualSession.origin = 'manual';
    manualSession.sourceLabel.value =
        '手动搜索 · ${selection.row['provider'] ?? '在线字幕'}';
    final selected = selection.query;
    String canonical(String text) =>
        text.toLowerCase().replaceAll(RegExp(r'[\s._\-:：·]+'), '');
    final sameTitle =
        canonical(selected.title) == canonical(query.title) ||
        (imdbId.isNotEmpty && selection.imdbId == imdbId);
    final sameEpisode =
        sameTitle &&
        selected.type == query.type &&
        selected.season == query.season &&
        selected.episode == query.episode;
    await _rememberFile(
      inheritToSeason: sameEpisode && selection.applyToSeason,
      seasonPrefetch: sameEpisode && selection.applyToSeason,
    );
    if (query.type != 'series' ||
        !sameTitle ||
        selected.type != 'series' ||
        selected.season != query.season ||
        selected.episode != query.episode) {
      _alignFresh();
      return;
    }
    final session = cinemaExternalSubtitleState(player);
    if (!selection.applyToSeason) {
      _trackedFingerprint = null;
      await preferences.clear(seriesIdentity, query.season);
      prefetch.cancel(seriesIdentity);
      _alignFresh();
      return;
    }
    await preferences.remember(
      seriesIdentity: seriesIdentity,
      season: query.season,
      fromEpisode: query.episode,
      queryTitle: selected.title,
      imdbId: selection.imdbId,
      row: selection.row,
      manual: true,
      timing: session.timing.value,
    );
    _trackedFingerprint = session.fingerprint;
    final profile = preferences.read(seriesIdentity, query.season);
    if (profile != null) {
      await prefetch.rememberSource(seriesIdentity, profile, selection.row);
    }
    await _cacheCurrentSeason();
    prefetchSeason();
    _alignFresh();
  }

  void prefetchSeason({bool retry = false}) {
    final profile = preferences.read(seriesIdentity, query.season);
    if (query.type != 'series' || profile == null || seasonEpisodes.isEmpty) {
      return;
    }
    unawaited(
      prefetch
          .start(
            series: seriesIdentity,
            profile: profile,
            episodes: seasonEpisodes,
            currentEpisode: query.episode,
            clientFactory: cinemaMacSubtitles && originalNames.isNotEmpty
                ? () =>
                      (prefetchClientFactory?.call() ?? CinemaOnlineSubtitles())
                        ..useOriginalTitles(originalNames)
                : prefetchClientFactory,
            retry: retry,
          )
          .catchError((Object _) {}),
    );
  }

  Future<void> _cacheCurrentSeason({bool inheritToSeason = true}) async {
    final profile = preferences.read(seriesIdentity, query.season);
    final session = cinemaExternalSubtitleState(player);
    if (profile == null || !session.active.value) return;
    try {
      await prefetch.cache(
        seriesIdentity,
        profile,
        query.episode,
        CinemaSavedSubtitle(
          text: session.normalizedSubtitle,
          origin: session.origin,
          sourceLabel: session.sourceLabel.value,
          workTitle: query.title,
          workType: query.type,
          title: session.title,
          language: session.language,
          timing: session.timing.value,
          inheritToSeason: inheritToSeason,
        ),
      );
    } catch (_) {
      // A background cache failure must not reject the selected subtitle.
      if (!_closed) status.value = '本集字幕已加载，整季缓存暂时无法写入';
    }
  }

  Future<void> load({void Function(String message)? onNotice}) {
    final active = _loading;
    if (active != null) return active;
    late final Future<void> task;
    task = _load(onNotice: onNotice).whenComplete(() {
      if (identical(task, _loading)) _loading = null;
    });
    return _loading = task;
  }

  Future<void> _load({void Function(String message)? onNotice}) async {
    if (!_closed && onMovieRuntime != null && query.type == 'movie') {
      unawaited(_fetchRuntime());
    }
    if (_closed || _manual || _loaded) return;
    final revision = _revision;
    void notice(String message) {
      if (!_closed && NakuDevice.isTV && originalPlayback) {
        debugPrint('NAKU-TV captions active=$_loaded embedded=${_embeddedId != null} '
            'companion=${localChineseSubtitle != null} translator=${miniTranslation != null} '
            'tracks=${player.state.tracks.subtitle.length}');
      }
      if (!_closed) status.value = message;
      onNotice?.call(message);
    }

    await preferences.flush();
    await flushCinemaSubtitleTiming(preferences.store);
    if (!_current(revision)) return;
    final cachedProfile = _seasonProfile();
    try {
      var saved = await _saved.read();
      if (saved != null &&
          saved.nativeTrack == null &&
          !saved.disabled &&
          !cinemaSavedSubtitleMatches(saved, query)) {
        saved = null;
        notice('已忽略与本片不符的旧字幕，正在重新检查');
      }
      if (!_current(revision)) return;
      if (saved?.disabled == true) {
        automaticEnabled = false;
        try {
          await player.setSubtitleTrack(SubtitleTrack.no());
        } catch (_) {
          /* A failed backend must never resurrect a disabled cache. */
        }
        notice('已记住本视频关闭字幕');
        _loaded = true;
        return;
      }
      // Older TV builds persisted "auto" as a fixed track and disabled
      // Chinese discovery. Reinterpret only that sentinel, never "off".
      if (saved?.nativeTrack == 'auto' && originalPlayback &&
          player is CinemaTVNativePlayer) {
        saved = null;
      }
      if (saved?.nativeTrack != null) {
        final candidates = player.state.tracks.subtitle.where(
          (track) => !['no', 'auto'].contains(track.id),
        );
        final matches = candidates
            .where(
              (track) =>
                  (track.title ?? '') == saved!.title &&
                  (track.language ?? '') == saved.language &&
                  (saved.title.isNotEmpty || saved.language.isNotEmpty),
            )
            .toList();
        final track = saved!.nativeTrack == 'auto'
            ? SubtitleTrack.auto()
            : matches.isNotEmpty
            ? matches.first
            : saved.title.isEmpty && saved.language.isEmpty
            ? candidates
                  .where((track) => track.id == saved!.nativeTrack)
                  .firstOrNull
            : null;
        if (track != null) {
          await player.setSubtitleTrack(track);
          if (!_current(revision)) return;
          _loaded = true;
          automaticEnabled = false;
          pinNativeSelection(track);
          notice('已恢复手动选择的片源字幕');
          return;
        }
      }
      final manualFile =
          saved != null &&
          saved.nativeTrack == null &&
          saved.origin != 'automatic';
      if (originalPlayback &&
          !manualFile &&
          (cachedProfile == null ||
              cinemaSubtitleLanguageMatches(cachedProfile.language, 'zh'))) {
        if (cinemaMacSubtitles) _watchTracks = notice;
        if (await _selectEmbeddedChinese(revision, notice)) return;
      }
      if (!_current(revision)) return;
      if (saved != null &&
          saved.nativeTrack == null &&
          (!originalPlayback ||
              saved.origin != 'automatic' ||
              (cinemaSubtitleLanguageMatches(saved.language, 'zh') &&
                  await _hasChineseDialogue(saved.text)))) {
        _inheritedTiming = saved.timing;
        try {
          await _apply(
            player,
            saved.text,
            title: saved.title,
            language: saved.language,
            isCurrent: () => _current(revision),
          );
        } finally {
          _inheritedTiming = null;
        }
        if (!_current(revision)) return;
        final restored = cinemaExternalSubtitleState(player);
        restored.origin = saved.origin;
        restored.sourceLabel.value = saved.sourceLabel;
        _loaded = true;
        if (saved.inheritToSeason) {
          final profile = preferences.read(seriesIdentity, query.season);
          final family =
              profile == null ||
              cinemaSeasonSubtitleFamilyMatches(profile, {
                'subtitleFileName': saved.title,
                'lang': saved.language,
                'verified': true,
                'releaseFormat': profile.releaseFormat,
              });
          _trackedFingerprint = family
              ? cinemaExternalSubtitleState(player).fingerprint
              : null;
          if (!family) await _rememberFile(inheritToSeason: false);
          prefetchSeason();
        } else if (saved.seasonPrefetch && query.type == 'series') {
          if (preferences.read(seriesIdentity, query.season) == null &&
              await _primeSeasonFromCurrent()) {
            await _rememberFile(inheritToSeason: true);
            await _cacheCurrentSeason();
          }
          prefetchSeason();
        }
        notice('已恢复本视频字幕及对齐设置');
        return;
      }
    } catch (_) {
      if (!_current(revision)) return;
      notice('已保存字幕未能恢复，可手动搜索或导入');
    }
    if (!_current(revision)) return;
    // OCR and the companion-file read are independent and used to cost
    // up to two consecutive timeouts. Neither may delay the first frame.
    Future<bool>? burned;
    if (cinemaMacSubtitles && originalPlayback && cachedProfile == null) {
      burned = cinemaHasBurnedChinese(
        player,
        isCurrent: () => _current(revision) && !_loaded,
      );
    }
    if (cinemaMacSubtitles &&
        originalPlayback &&
        localChineseSubtitle != null &&
        (cachedProfile == null ||
            cinemaSubtitleLanguageMatches(cachedProfile.language, 'zh'))) {
      await _loadLocalChinese(revision, notice);
      if (_loaded || !_current(revision)) return;
    }
    if (query.type == 'series' && cachedProfile != null) {
      prefetchSeason();
      notice('正在读取本季字幕缓存，未完成时优先下载本集…');
      final cached = await prefetch.waitForEpisode(
        seriesIdentity,
        cachedProfile,
        query.episode,
      );
      if (!_current(revision)) return;
      if (cached != null &&
          (!originalPlayback ||
              !cinemaMacSubtitles ||
              cachedProfile.manual ||
              await _hasChineseDialogue(cached.text))) {
        if (!_current(revision)) return;
        _inheritedTiming = cached.timing;
        try {
          await _apply(
            player,
            cached.text,
            title: cached.title,
            language: cached.language,
            isCurrent: () => _current(revision),
          );
        } finally {
          _inheritedTiming = null;
        }
        if (!_current(revision)) return;
        final restored = cinemaExternalSubtitleState(player);
        restored.origin = 'automatic';
        restored.sourceLabel.value = '本季字幕缓存 · ${cached.sourceLabel}';
        _loaded = true;
        if (cached.inheritToSeason) {
          _trackedFingerprint = cinemaExternalSubtitleState(player).fingerprint;
        }
        await _rememberFile(inheritToSeason: cached.inheritToSeason);
        notice('已从本季缓存加载字幕及对齐设置');
        prefetchSeason();
        if (!cached.inheritToSeason) _alignFresh();
        return;
      }
    }
    // Built-in tracks take precedence over searching for another file.
    if (automateMissing) {
      final embedded = player.state.tracks.subtitle
          .where(
            (track) =>
                !['auto', 'no'].contains(track.id) &&
                !track.uri &&
                (!const {
                      'hdmv_pgs_subtitle',
                      'dvd_subtitle',
                      'dvb_subtitle',
                      'xsub',
                    }.contains(track.codec) ||
                    (player.platform is NativePlayer &&
                        player.platform!.configuration.libass)),
          )
          .toList();
      if (!originalPlayback && embedded.isNotEmpty) {
        final chinese = embedded
            .where(
              (track) =>
                  cinemaSubtitleLanguageMatches(track.language ?? '', 'zh') ||
                  RegExp(
                    r'中文|简体|繁体|中字|CHS|CHT',
                    caseSensitive: false,
                  ).hasMatch(track.title ?? ''),
            )
            .toList();
        final selected = chinese.isNotEmpty ? chinese.first : embedded.first;
        await player.setSubtitleTrack(selected);
        if (!_current(revision)) return;
        _loaded = true;
        notice(chinese.isNotEmpty ? '已选用片源内置中文字幕' : '片源已有字幕，保留内置轨道');
        return;
      }
      if (cachedProfile == null) {
        notice('正在检查画面字幕…');
        if (await (burned ??
            cinemaHasBurnedChinese(
              player,
              isCurrent: () => _current(revision),
            ))) {
          if (!_current(revision)) return;
          _loaded = true;
          notice('画面疑似已有中文字幕，已避免叠加；需要时可手动搜索');
          return;
        }
      }
    }
    if (!_current(revision)) return;
    await preferences.flush();
    if (!_current(revision)) return;
    final profile = _seasonProfile();
    if (profile == null || !profile.appliesTo(query.episode)) {
      if (automateMissing) {
        await _loadMissing(revision, notice);
      } else {
        notice('尚未为本视频选择字幕，可手动搜索或导入');
      }
      return;
    }
    var resumeOwnedPause = !originalPlayback && player.state.playing;

    Future<void> resume() async {
      if (!resumeOwnedPause) return;
      resumeOwnedPause = false;
      if (_current(revision) &&
          (canResume?.call() ?? true) &&
          !player.state.playing) {
        try {
          await player.play();
        } catch (_) {
          // A closing or failing backend must not leak an async error.
        }
      }
    }

    _resumeAfterSearch = resume;
    final client = _client ??= CinemaOnlineSubtitles();
    if (cinemaMacSubtitles) client.useOriginalTitles(originalNames);
    Future<void> tryRows(List<Map<String, dynamic>> rows) {
      final previous = _attempt ?? Future<void>.value();
      late Future<void> pending;
      pending = previous
          .catchError((Object _) {})
          .then((_) async {
            if (_current(revision) && !_loaded) {
              await _loadRows(rows, profile, revision, notice);
            }
          })
          .whenComplete(() {
            if (identical(_attempt, pending)) _attempt = null;
          });
      _attempt = pending;
      return pending;
    }

    try {
      if (resumeOwnedPause) await player.pause();
      if (!_current(revision)) return;
      notice(originalPlayback ? '正在匹配本集中文字幕' : '正在自动匹配本集字幕，播放已暂停以保留对白位置');
      final result = await client.aggregate(
        profile.queryTitle,
        'series',
        imdbId: profile.imdbId,
        season: query.season,
        episode: query.episode,
        language: profile.language,
        mediaRelease: mediaRelease,
        onVerified: (rows) => unawaited(
          tryRows(
            rows
                .where((row) => cinemaSeasonSubtitleFamilyMatches(profile, row))
                .toList(),
          ),
        ),
      );
      await tryRows(result.rows);
      if (_current(revision) && !_loaded) {
        notice('本集暂无可自动加载的同语言字幕，可打开在线搜索重试');
      }
    } catch (_) {
      if (_current(revision) && !_loaded) {
        notice('本集自动字幕连接失败，可打开在线搜索重试');
      }
    } finally {
      await resume();
      _resumeAfterSearch = null;
    }
    if (originalPlayback &&
        _current(revision) &&
        !_loaded &&
        cinemaSubtitleLanguageMatches(profile.language, 'zh')) {
      await _loadMissing(revision, notice);
    }
  }

  Future<bool> _selectEmbeddedChinese(
    int revision,
    void Function(String) notice,
  ) async {
    final session = cinemaExternalSubtitleState(player);
    final chinese = player.state.tracks.subtitle.where((track) {
      if (session.ownsTrack(track)) return false;
      if (track.uri || track.data || const {'no', 'auto'}.contains(track.id)) {
        return false;
      }
      final backend = player;
      if (backend is CinemaTVNativePlayer &&
          (!backend.supportsSubtitleTrack(track) ||
              const {'forced', 'commentary'}.contains(
                backend.trackRole('subtitle', track.id),
              ))) {
        return false;
      }
      if (cinemaMacSubtitles) {
        return cinemaMacChineseTrackRank(
              track.language ?? '',
              track.title ?? '',
            ) >
            0;
      }
      return cinemaSubtitleLanguageMatches(track.language ?? '', 'zh') ||
          RegExp(
            r'中文|简体|簡體|繁体|繁體|中字|中英|\b(?:Chinese|Mandarin|CHS|CHT)\b',
            caseSensitive: false,
          ).hasMatch(track.title ?? '');
    }).toList();
    if (cinemaMacSubtitles) {
      int rank(SubtitleTrack track) =>
          cinemaMacChineseTrackRank(track.language ?? '', track.title ?? '');
      chinese.sort((a, b) => rank(b).compareTo(rank(a)));
    }
    final partial = RegExp(
      r'forced|signs(?: and songs)?|commentary|强制|強制|仅标识|僅標識|评论|評論',
      caseSensitive: false,
    );
    if (chinese.isEmpty) return false;
    final excluded = await _nonDialogueIds();
    for (final track in chinese) {
      if (!_current(revision)) return false;
      if (excluded.contains(track.id) || partial.hasMatch(track.title ?? '')) {
        continue;
      }
      if (_embeddedId == track.id &&
          (player is! CinemaTVNativePlayer || player.state.track.subtitle.id == track.id)) {
        return true;
      }
      try {
        await player.setSubtitleTrack(track);
        if (!_current(revision)) return false;
        final backend = player.platform;
        if (cinemaMacSubtitles &&
            backend is NativePlayer &&
            await backend.getProperty('sid') != track.id) {
          continue;
        }
      } catch (_) {
        continue;
      }
      if (!_current(revision)) return false;
      _embeddedId = track.id;
      _loaded = true;
      notice('已选用片源内置中文字幕');
      return true;
    }
    return false;
  }

  // media_kit does not expose the Matroska forced-disposition flag. Read
  // mpv's track metadata, including its external flag on re-enumeration.
  Future<Set<String>> _nonDialogueIds() async {
    final backend = player.platform;
    final excluded = <String>{};
    if (!cinemaMacSubtitles || backend is! NativePlayer) return excluded;
    try {
      final count =
          int.tryParse(await backend.getProperty('track-list/count')) ?? 0;
      for (var i = 0; i < count && i < 128 && !_closed && !_manual; i++) {
        final key = 'track-list/$i';
        if (await backend.getProperty('$key/type') != 'sub') continue;
        if (await backend.getProperty('$key/forced') == 'yes' ||
            await backend.getProperty('$key/external') == 'yes') {
          excluded.add(await backend.getProperty('$key/id'));
        }
      }
    } catch (_) {
      // During track replacement, the next list event supplies fresh metadata.
    }
    return excluded;
  }

  Future<void> _loadLocalChinese(
    int revision,
    void Function(String) notice,
  ) async {
    try {
      final file = await localChineseSubtitle!().timeout(
        const Duration(seconds: 8),
      );
      if (!_current(revision) || file == null) return;
      final name = file.name.split(RegExp(r'[/\\]')).last;
      if (query.type == 'series'
          ? !cinemaSubtitleEpisodeMatches(name, query.season, query.episode)
          : cinemaExplicitSubtitleEpisode(name)) {
        return;
      }
      if (!await compute(cinemaVerifiedChineseDialogue, file.text) ||
          !_current(revision)) {
        return;
      }
      // Track metadata may arrive while the matching sidecar is being read.
      if (await _selectEmbeddedChinese(revision, notice) ||
          !_current(revision)) {
        return;
      }
      final session = cinemaExternalSubtitleState(player);
      if (session.active.value) return;
      await _apply(
        player,
        file.text,
        title: name,
        language: 'zh',
        isCurrent: () => _current(revision),
      );
      if (!_current(revision)) return;
      session.origin = 'automatic';
      session.sourceLabel.value = '同目录中文字幕';
      _loaded = true;
      notice('已加载同目录中文字幕');
      _alignFresh();
      // Do not seed public searches with a private sidecar filename.
      await _rememberFile(inheritToSeason: false, seasonPrefetch: false);
    } catch (_) {
      // An absent, malformed or unavailable file should not stop the search.
    }
  }

  Future<void> _loadMissing(int revision, void Function(String) notice) async {
    if (query.title.trim().isEmpty) {
      notice('缺少片名，请手动搜索字幕');
      return;
    }
    final client = _client ??= CinemaOnlineSubtitles();
    notice(originalPlayback ? '正在匹配中文字幕' : '未检测到字幕，正在搜索中文优先字幕…');
    try {
      if ((originalPlayback || cinemaMacSubtitles) &&
          originalNames.isNotEmpty) {
        client.useOriginalTitles(originalNames);
        await _originalIdentity();
        if (!_current(revision)) return;
      }
      var failedToAttach = false;
      final attempted = <(Object?, Object?)>{};
      Future<void> applyCandidates(
        List<Map<String, dynamic>> candidates,
      ) async {
        if (!_current(revision) || _loaded) return;
        final rows = chooseCinemaAutomaticSubtitles(
          originalPlayback
              ? candidates
                    .where(
                      (row) =>
                          cinemaSubtitleLanguageMatches('${row['lang']}', 'zh'),
                    )
                    .toList()
              : candidates,
          query: query,
          mediaRelease: mediaRelease,
          workNames: originalNames,
        );
        for (final row in rows) {
          if (_loaded || attempted.length >= 4) return;
          if (!attempted.add((row['url'], row['archiveEntry']))) continue;
          if (!_current(revision)) return;
          try {
            final text = await client.download(
              '${row['url']}',
              archiveEntry: row['archiveEntry'] as String?,
            );
            if (!_current(revision)) return;
            if (originalPlayback && !await _hasChineseDialogue(text)) continue;
            if (!_current(revision)) return;
            final session = cinemaExternalSubtitleState(player);
            if (session.active.value) return;
            failedToAttach = true;
            await _apply(
              player,
              text,
              title: '${row['subtitleFileName'] ?? '自动字幕'}',
              language: '${row['lang']}',
              isCurrent: () => _current(revision),
            );
            if (!_current(revision)) return;
            session.origin = 'automatic';
            session.sourceLabel.value = '自动搜索 · ${row['provider'] ?? '在线字幕'}';
            _loaded = true;
            final inherit = query.type == 'series';
            if (inherit) {
              await preferences.remember(
                seriesIdentity: seriesIdentity,
                season: query.season,
                fromEpisode: query.episode,
                queryTitle: query.title,
                imdbId: imdbId,
                row: row,
                timing: session.timing.value,
              );
              final profile = preferences.read(seriesIdentity, query.season);
              if (profile != null) {
                await prefetch.rememberSource(seriesIdentity, profile, row);
              }
              _trackedFingerprint = session.fingerprint;
            }
            await _rememberFile(inheritToSeason: inherit);
            if (inherit) {
              await _cacheCurrentSeason();
              prefetchSeason();
            }
            if (!_current(revision)) return;
            notice(
              cinemaSubtitleLanguageMatches('${row['lang']}', 'zh')
                  ? '已自动加载中文字幕 · ${row['provider'] ?? '在线字幕'}'
                  : '暂无匹配中文，已加载英文字幕 · ${row['provider'] ?? '在线字幕'}',
            );
            // Saved/manual timing always wins over a fresh audio estimate.
            if (session.delay == 0 && session.timing.value.scale == 1) {
              unawaited(autoSync?.run() ?? Future<void>.value());
            }
            return;
          } catch (_) {
            /* Try the next verified exact-episode candidate. */
          }
        }
      }

      // The Media3 backend never hosts Apple's translation channel. On an
      // older Mini, skip the native lookup and go straight to Chinese files.
      final useTranslation = originalPlayback &&
          (miniTranslation != null ||
              (Platform.isMacOS && !NakuDevice.isTV &&
                  await CinemaCaptionTranslation.available()));
      if (!_current(revision)) return;
      List<Map<String, dynamic>> fallback = const [];
      var pending = Future<void>.value();
      void enqueue(List<Map<String, dynamic>> rows) {
        if (!_current(revision) || _loaded || rows.isEmpty) return;
        pending = pending.then((_) => applyCandidates(rows));
      }

      try {
        final result = await client.aggregate(
          query.title,
          query.type,
          imdbId: imdbId,
          year: year,
          season: query.season,
          episode: query.episode,
          language: originalPlayback && !useTranslation ? 'zh' : 'zh-eng',
          mediaRelease: mediaRelease,
          onVerified: originalPlayback ? enqueue : null,
        );
        if (useTranslation) fallback = result.rows;
        enqueue(result.rows);
      } finally {
        await pending;
      }
      if (_loaded || !_current(revision)) return;
      if (fallback.isNotEmpty) {
        final english = chooseCinemaAutomaticSubtitles(
          fallback
              .where(
                (row) =>
                    cinemaSubtitleLanguageMatches('${row['lang']}', 'eng') &&
                    !cinemaSubtitleLanguageMatches('${row['lang']}', 'zh'),
              )
              .toList(),
          query: query,
          mediaRelease: mediaRelease,
          workNames: originalNames,
        );
        final session = cinemaExternalSubtitleState(player);
        bool current() =>
            _current(revision) && !_loaded && !session.active.value;
        for (final row in english.take(2)) {
          if (!current()) return;
          String source;
          try {
            source = await client.download(
              '${row['url']}',
              archiveEntry: row['archiveEntry'] as String?,
            );
          } catch (_) {
            continue;
          }
          if (!current()) return;
          final translator = miniTranslation == null ? '本机翻译' : '影音服务器翻译';
          notice('正在用${translator}中文字幕');
          final text = await CinemaCaptionTranslation.chineseSrt(
            source,
            pairedBatch: miniTranslation,
            current: current,
            progress: (percent) {
              if (current()) status.value = '${translator}中文字幕 · $percent%';
            },
          );
          if (!current()) return;
          if (text == null || !await _hasChineseDialogue(text)) break;
          if (!current()) return;
          try {
            await _apply(
              player,
              text,
              title: '简体中文 · $translator.srt',
              language: 'zh',
              isCurrent: () => _current(revision),
            );
          } catch (_) {
            failedToAttach = true;
            break;
          }
          if (!_current(revision)) return;
          session.origin = 'automatic';
          session.sourceLabel.value = '$translator · ${row['provider'] ?? '英文字幕'}';
          _loaded = true;
          await _rememberFile(inheritToSeason: false, seasonPrefetch: false);
          if (!_current(revision)) return;
          notice('已加载中文字幕 · $translator');
          if (session.delay == 0 && session.timing.value.scale == 1) {
            unawaited(autoSync?.run() ?? Future<void>.value());
          }
          return;
        }
      }
      if (_current(revision)) {
        notice(
          failedToAttach
              ? '字幕已匹配，加载失败，可在「在线字幕」中重试'
              : originalPlayback
              ? '暂无匹配的中文字幕'
              : '暂无可用的匹配字幕，可手动搜索或导入',
        );
      }
    } catch (_) {
      if (_current(revision) && !_loaded) notice('自动字幕连接失败，可手动搜索重试');
    }
  }

  static Future<bool> _hasChineseDialogue(String text) async =>
      text.length > 32768
      ? compute(cinemaVerifiedChineseDialogue, text)
      : cinemaVerifiedChineseDialogue(text);

  Future<void> _loadRows(
    List<Map<String, dynamic>> rows,
    CinemaSeasonSubtitleProfile profile,
    int revision,
    void Function(String)? onNotice,
  ) async {
    final candidates = List<Map<String, dynamic>>.of(rows);
    while (_current(revision) && !_loaded) {
      candidates.removeWhere(
        (row) => _tried.contains('${row['url']}|${row['archiveEntry']}'),
      );
      final row = chooseCinemaSeasonSubtitle(
        profile,
        candidates,
        season: query.season,
        episode: query.episode,
        playbackName: mediaRelease,
      );
      if (row == null) return;
      _tried.add('${row['url']}|${row['archiveEntry']}');
      try {
        final text = await _client!.download(
          '${row['url']}',
          archiveEntry: row['archiveEntry'] as String?,
        );
        if (!_current(revision)) return;
        if (originalPlayback &&
            cinemaSubtitleLanguageMatches(profile.language, 'zh') &&
            !await _hasChineseDialogue(text)) {
          continue;
        }
        final session = cinemaExternalSubtitleState(player);
        if (session.active.value) return;
        final family = cinemaSeasonSubtitleFamilyMatches(profile, row);
        _inheritedTiming = family
            ? preferences.read(seriesIdentity, query.season)?.timing ??
                  profile.timing
            : const CinemaSubtitleTiming();
        try {
          await _apply(
            player,
            text,
            title: '${row['subtitleFileName'] ?? '本季自动字幕'}',
            language: '${row['lang']}',
            isCurrent: () => _current(revision),
          );
        } finally {
          _inheritedTiming = null;
        }
        if (!_current(revision)) return;
        session.origin = 'automatic';
        session.sourceLabel.value = '本季自动匹配 · ${row['provider'] ?? '在线字幕'}';
        _loaded = true;
        _trackedFingerprint = family ? session.fingerprint : null;
        final saved = _rememberFile(inheritToSeason: family);
        await _resumeAfterSearch?.call();
        await saved;
        await _cacheCurrentSeason(inheritToSeason: family);
        prefetchSeason();
        if (!family) _alignFresh();
        onNotice?.call(
          family
              ? '本季字幕已自动加载，沿用对齐设置（${session.delay.toStringAsFixed(2)} 秒）'
              : '已加载本集字幕，版本不同，校准独立保存',
        );
      } catch (_) {
        // An unavailable candidate must not stop video or other subtitle rows.
      }
    }
  }

  Future<void> _rememberFile({
    required bool inheritToSeason,
    bool seasonPrefetch = true,
  }) async {
    final session = cinemaExternalSubtitleState(player);
    if (!session.active.value || session.normalizedSubtitle.isEmpty) return;
    await _saved.save(
      CinemaSavedSubtitle(
        text: session.normalizedSubtitle,
        origin: session.origin,
        sourceLabel: session.sourceLabel.value,
        workTitle: query.title,
        workType: query.type,
        title: session.title,
        language: session.language,
        timing: session.timing.value,
        inheritToSeason: inheritToSeason,
        seasonPrefetch: seasonPrefetch,
      ),
    );
  }

  Future<void> flush() async {
    await cinemaExternalSubtitleState(player).flush();
    await _saved.flush();
    await preferences.flush();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _watchTracks = null;
    autoSync?.cancel();
    _revision++;
    _client?.close();
    _inheritedTiming = null;
    _trackedFingerprint = null;
  }
}

/// Chinese first; only verified files from the exact episode query are eligible.
List<Map<String, dynamic>> chooseCinemaAutomaticSubtitles(
  List<Map<String, dynamic>> rows, {
  required CinemaSubtitleQuery query,
  String mediaRelease = '',
  Iterable<String> workNames = const [],
}) {
  final result = rows.where((row) {
    final language = '${row['lang'] ?? ''}';
    if (row['verified'] != true ||
        row['url'] is! String ||
        !(cinemaSubtitleLanguageMatches(language, 'zh') ||
            cinemaSubtitleLanguageMatches(language, 'eng'))) {
      return false;
    }
    if (!cinemaSubtitleCandidateMatches(row, query, workNames: workNames)) {
      return false;
    }
    if (query.type == 'series' &&
        !cinemaSubtitleEpisodeMatches(
          '${row['archiveEntry'] ?? row['subtitleFileName'] ?? ''}',
          query.season,
          query.episode,
        )) {
      return false;
    }
    return true;
  }).toList();
  int score(Map<String, dynamic> row) =>
      (cinemaSubtitleLanguageMatches('${row['lang']}', 'zh') ? 100000 : 0) +
      cinemaSubtitleReleaseScore(
            '${row['subtitleFileName']} ${row['releaseFormat']}',
            mediaRelease,
          ) *
          10 +
      (row['bilingual'] == true ? 5 : 0);
  result.sort((a, b) => score(b).compareTo(score(a)));
  return result;
}

/// Old releases could persist unrelated first search hits. Keep the file on
/// disk, but do not restore it as this work's subtitle. Explicit manual choices
/// in the new format remain under the user's control.
bool cinemaSavedSubtitleMatches(
  CinemaSavedSubtitle saved,
  CinemaSubtitleQuery query,
) {
  if (saved.origin == 'manual') return true;
  if (saved.workTitle.isNotEmpty) {
    return cinemaMediaTitleKey(saved.workTitle) ==
            cinemaMediaTitleKey(query.title) &&
        saved.workType == query.type &&
        !(query.type == 'movie' && cinemaExplicitSubtitleEpisode(saved.title));
  }
  return cinemaSubtitleCandidateMatches({
    'subtitleFileName': saved.title,
  }, query);
}
