import 'cinema_bluray.dart';
import 'cinema_cloud_read_hints.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:flutter/foundation.dart';
import 'package:xml/xml.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_media_identity.dart';
import 'cinema_archive_index.dart';
import 'cinema_cloud_index.dart';
import 'mini/mini_cloud_client.dart' show MiniCloudClient;
import 'cinema_models.dart';
import 'cinema_original_engine.dart';
import 'cinema_original_match.dart';
import 'cinema_playback_candidates.dart' show cinemaPlaybackEpisodePart;
import 'cinema_quark_supplement.dart';
import 'cinema_public_films.dart';
import 'cinema_variety_episode.dart';
import 'cinema_catalog_categories.dart' show cinemaVarietyCategory;
import 'cinema_media_routing.dart';
import 'cinema_search_discovery.dart';

// A catalogue-only identity can still be opened when the original is its only
// matching source. Its durable URL identifies the subject, never a local port.
const originalCatalogSource = CinemaSource(
  id: 'douban-discovery',
  name: '原画',
  kind: CinemaSourceKind.direct,
  url: 'https://movie.douban.com/',
);
Future<CinemaTitle?> originalCatalogDetail(
  CinemaTitle title, {
  CinemaOriginalSearch? search,
  String episode = '第1集',
}) async {
  if (title.sourceId != originalCatalogSource.id ||
      !RegExp(r'^\d+$').hasMatch(title.doubanId)) {
    return null;
  }
  final hasRoutes = title.routes.any((r) => r.episodes.isNotEmpty);
  if (hasRoutes && title.routes.first.episodes.length > 1) return title;
  final lookup = (search ?? CinemaOriginalSearch.instance).findForPlayback(
    title,
    episode,
    includeArchive: Platform.isMacOS || NakuDevice.isTV,
  );
  final matches = await lookup.nextAvailable((m) => m, playback: true);
  return matches == null
      ? (hasRoutes ? title : null)
      : originalCatalogAnchor(title, matches);
}

CinemaTitle? originalCatalogAnchor(CinemaTitle title, OriginalMatches matches) {
  final id = title.doubanId.isNotEmpty ? title.doubanId : matches.work.doubanId;
  if (parseCinemaDoubanId(id).isEmpty || matches.editions.isEmpty) return null;
  final series = matches.work.series;
  final listed = series
      ? (int.tryParse(
              RegExp(
                    r'(?:全|共)\s*(\d{1,3})\s*集',
                  ).firstMatch(title.remarks)?[1] ??
                  '',
            ) ??
            (matches.work.episodeCount > 0 ? matches.work.episodeCount : 1))
      : 1;
  final count = !series
      ? 1
      : [
          listed,
          matches.work.episodeCount,
          matches.work.episode ?? 1,
          title.routes.firstOrNull?.episodes.length ?? 0,
        ].reduce((a, b) => a > b ? a : b).clamp(1, 9999);
  return originalLibraryTitle(title, matches).copyWith(
    id: id,
    sourceId: originalCatalogSource.id,
    doubanId: id,
    routes: [
      CinemaRoute(
        name: '原画',
        episodes: [
          for (var i = 1; i <= count; i++)
            CinemaEpisode(
              name: series ? '第$i集' : '正片',
              url:
                  'https://movie.douban.com/subject/$id/#${series ? 'episode-$i' : 'film'}',
            ),
        ],
      ),
    ],
  );
}

/// Detail providers can have fewer aliases than the user's confirmed
/// original. Reuse names and identity only, never a URL, grant or episode.
CinemaTitle cinemaMiniMovieIdentity(CinemaTitle current, CinemaTitle? played) {
  if (played == null || played.originalReference == null ||
      played.originalReference!.season != null ||
      played.originalReference!.episode != null ||
      current.originalReference?.season != null ||
      cinemaSeasonName(current.title) != null ||
      cinemaSeasonName(played.title) != null ||
      cinemaVarietyCategory(current.category) ||
      !RegExp(r'电影|電影|片$').hasMatch(current.category)) {
    return current;
  }
  final a = current.subtitleImdbId, b = played.subtitleImdbId;
  final sameId = a.isNotEmpty && a == b ||
      current.doubanId.isNotEmpty && current.doubanId == played.doubanId;
  if (a.isNotEmpty && b.isNotEmpty && a != b ||
      current.doubanId.isNotEmpty && played.doubanId.isNotEmpty &&
          current.doubanId != played.doubanId ||
      current.year.isNotEmpty && played.year.isNotEmpty && current.year != played.year ||
      !sameId && (current.year.isEmpty || current.year != played.year ||
          cinemaWorkTitleKey(current.title, current.year) !=
              cinemaWorkTitleKey(played.title, played.year))) {
    return current;
  }
  final aliases = {
    ...cinemaTitleAliases(current.aliases),
    played.title,
    ...cinemaTitleAliases(played.aliases),
  }..remove(current.title)..remove('');
  return current.copyWith(
    aliases: aliases.join(' / '),
    imdbId: a.isEmpty && sameId ? b : current.imdbId,
  );
}

/// Keep catalogue routes and keys stable for history, favorites and downloads.
CinemaTitle originalLibraryTitle(
  CinemaTitle title,
  OriginalMatches? matches, {
  OriginalEdition? edition,
  CinemaTitle? identity,
  bool keepEdition = true,
}) {
  if (matches == null && (identity == null || identical(identity, title))) {
    return title;
  }
  final work = matches?.work,
      previous = title.originalReference ?? identity?.originalReference;
  final aliases =
      {
          if (work != null && work.names.isNotEmpty)
            work.series
                ? '${work.names.first} Season ${work.season}'
                : work.names.first,
          ...cinemaTitleAliases(title.aliases),
          if (identity != null) ...[
            identity.title,
            ...cinemaTitleAliases(identity.aliases),
          ],
          if (work != null)
            for (final name in work.names)
              if (work.series) '$name Season ${work.season}' else name,
        }
        ..remove(title.title)
        ..remove('');
  return title.copyWith(
    doubanId: title.doubanId.isNotEmpty
        ? title.doubanId
        : (work?.doubanId.isNotEmpty == true
              ? work!.doubanId
              : identity?.doubanId),
    aliases: aliases.join(' / '),
    year: title.year.isNotEmpty ? title.year : identity?.year,
    category: title.category.isNotEmpty ? title.category : identity?.category,
    originalReference: work == null
        ? previous
        : CinemaOriginalReference(
            imdbId: work.imdbId.isNotEmpty
                ? work.imdbId
                : previous?.imdbId ?? '',
            premiere: (work.years.toList()..sort()).firstOrNull ?? '',
            season: work.season,
            episode: work.episode,
            hash: edition?.online != null
                ? ''
                : edition?.hash ??
                      (keepEdition &&
                              previous?.season == work.season &&
                              previous?.episode == work.episode
                          ? previous?.hash ?? ''
                          : ''),
          ),
  );
}

/// Only send the identity of the selected film or episode. The TV opens its
/// own engine and independently resolves the edition from its catalogue.
({CinemaTitle title, CinemaSource source, int road, int episode})
originalCastTarget(
  CinemaTitle title,
  CinemaSource source,
  int road,
  int episode,
  OriginalSelection? selection,
) {
  if (selection == null) {
    return (title: title, source: source, road: road, episode: episode);
  }
  return originalPlaybackTarget(title, selection);
}

/// A local cloud edition may be ready before the ordinary catalogue.
/// Never use its private download address as a durable episode reference.
({CinemaTitle title, CinemaSource source, int road, int episode})
originalPlaybackTarget(CinemaTitle title, OriginalSelection selection) {
  final work = selection.matches.work;
  final chosen = originalLibraryTitle(
    title,
    selection.matches,
    edition: selection.edition,
  );
  final anchor = originalCatalogAnchor(chosen, selection.matches);
  if (anchor != null) {
    final episode = (work.episode ?? 1) - 1;
    final part = selection.edition.online?.part;
    if (part != null && episode >= 0 &&
        episode < anchor.routes.first.episodes.length) {
      // Two independently seekable files do not share a playback clock.
      final route = anchor.routes.first;
      final tag = part == 1 ? '上' : '下';
      final episodes = route.episodes.toList();
      final ep = episodes[episode];
      episodes[episode] = CinemaEpisode(
        name: '${ep.name}（$tag）',
        seasonEpisode: ep.seasonEpisode,
        url: '${ep.url}-part-$part',
      );
      return (
        title: anchor.copyWith(routes: [
          CinemaRoute(name:'夸克 · $tag',episodes:episodes),
        ]),
        source: originalCatalogSource, road: 0, episode: episode,
      );
    }
    return (
      title: anchor,
      source: originalCatalogSource,
      road: 0,
      episode: episode,
    );
  }
  // Some providers have an IMDb identity and no Douban subject. Retain their
  // work metadata and episode coordinate without transmitting the local URL.
  final identity = chosen.copyWith(
    sourceId: originalCatalogSource.id,
    id: chosen.key,
    routes: [
      CinemaRoute(
        name: '原画',
        episodes: [
          CinemaEpisode(
            name: work.show?.text ?? (work.series ? '第${work.episode}集' : '正片'),
            url: originalCatalogSource.url,
          ),
        ],
      ),
    ],
  );
  return (title: identity, source: originalCatalogSource, road: 0, episode: 0);
}

enum CloudAlternativeStatus { link, expired, restricted, unavailable, empty }

/// A focused, previously regular episode may still have an original. This
/// reservation owns no media bytes and cannot outlive its pairing or network.
class CinemaTVHistoryLookup {
  CinemaTVHistoryLookup({
    required CinemaOriginalSearch search,
    required CinemaTitle title,
    required String episode,
    required CinemaCloudIndex drive,
    required CinemaMediaNetwork network,
  }) : _title = title,
       _episode = episode,
       _drive = drive,
       _revision = drive.revision,
       _network = network,
       _networkRevision = network.revision,
       _lookup = search.findForMini(title, episode, drive);

  final CinemaTitle _title;
  final String _episode;
  final CinemaCloudIndex _drive;
  final int _revision;
  final CinemaMediaNetwork _network;
  final int _networkRevision;
  OriginalLookup? _lookup;

  bool current(CinemaCloudIndex? drive) =>
      _lookup != null && identical(_drive, drive) &&
      _revision == _drive.revision && _network.revision == _networkRevision &&
      identical(_lookup!._cloudIndex, drive);

  OriginalLookup? take({
    required CinemaTitle title,
    required String episode,
    required CinemaCloudIndex? drive,
  }) {
    if (!current(drive) || _title.key != title.key || _episode != episode ||
        _title.title != title.title || _title.year != title.year ||
        _title.doubanId != title.doubanId ||
        _title.subtitleImdbId != title.subtitleImdbId) {
      return null;
    }
    final result = _lookup!;
    _lookup = null;
    result.handoffTVCloud();
    return result;
  }

  void cancel() {
    final lookup = _lookup;
    _lookup = null;
    if (lookup == null || !identical(_drive, lookup._cloudIndex)) return;
    lookup.stopUnusedCloudWork(suspendTV: true);
  }
}

class OriginalLookup extends ChangeNotifier {
  final _ready = Completer<void>();
  final _finished = Completer<void>();
  final requestedIndexes = <String>{}, answeredIndexes = <String>{};
  final _pendingFiles = <String>{};
  int get awaitingFileMetadata => _pendingFiles.length;
  Future<void> get finished => _finished.future;
  DateTime? completedAt;
  OriginalMatches? matches;
  bool done = false;
  // Archive results are ephemeral playback candidates. Never expose them to
  // torrent downloads, saved magnets, or the completion barrier for BT.
  OriginalWork? _work;
  OriginalWork? get work => _work ?? matches?.work;
  CinemaArchiveIndex? _index;
  final _archive = <String, OriginalEdition>{};
  final uhdRoutes = <String>{};
  int _revision = 0;
  bool _searching = false;
  CinemaCloudIndex? _cloudIndex;
  int _cloudGeneration = 0;
  int _configuration = -1;
  bool _cloudBusy = false, _cloudStarting = false;
  bool _explicitCloud = false;
  bool get _currentConfig => _cloudIndex?.revision == _configuration;
  bool get publicSearchRequested => _explicitCloud && _currentConfig;
  final _cloud = <String, OriginalEdition>{};
  final _shares = <CloudShare>[];
  final _unavailable = <String>{};
  List<CloudShare> get cloudShares => List.unmodifiable(_currentConfig ? _shares : const <CloudShare>[]);
  // Keep arrival order for equally clear releases. Cloud, public and
  // torrent callbacks can arrive in either order.
  List<OriginalEdition> _qualityOrder(Iterable<OriginalEdition> entries) {
    final original = <OriginalEdition>[], discs = <OriginalEdition>[];
    for (final entry in entries) {
      (entry.bluRay1080 ? discs : original).add(entry);
    }
    return List.unmodifiable(original..addAll(discs));
  }

  List<OriginalEdition> get cloudFiles =>
      _currentConfig ? _qualityOrder(_cloud.values) : const [];
  Set<String> get cloudErrors => Set.unmodifiable(_unavailable);
  bool get cloudBusy => _cloudBusy || _cloudStarting;

  // Manual alternatives are scoped to a picker. They must never enter
  // playbackMatches, the UHD race, automatic retries or the season cache.
  int _otherTicket = 0;
  OriginalMatches? _otherMatches;
  bool _otherOpen = false, _otherBusy = false;
  CloudAlternativeStatus? _otherStatus;
  bool get canBroadenCloud => _currentConfig && _cloudIndex?.supportsOtherQualities == true && work != null &&
      work!.show == null && (!work!.series || work!.episode != null);
  bool get allCloudQualities => _otherOpen && _currentConfig;
  bool get otherCloudBusy => allCloudQualities && _otherBusy;
  CloudAlternativeStatus? get otherCloudStatus =>
      allCloudQualities ? _otherStatus : null;
  // A recent lower-resolution listing can open the picker directly. It
  // never authorizes playback until a fresh, explicit file verification.
  bool get hasLowerDirectory =>
      canBroadenCloud && !cloudBusy && _cloud.isEmpty &&
      _cloudCompleted != null &&
      DateTime.now().difference(_cloudCompleted!) < const Duration(minutes: 2) &&
      _shares.any((hit) => hit.lower != null);

  List<OriginalEdition> get otherCloudFiles =>
      allCloudQualities ? _otherMatches?.editions ?? const [] : const [];

  void closeOtherQualities({bool notify = true, OriginalEdition? selected}) {
    _otherTicket++;
    _otherOpen = _otherBusy = false;
    _otherStatus = null;
    if (selected == null || selected.online?.supplemental != true) {
      _otherMatches = null;
    }
    if (notify && hasListeners) notifyListeners();
  }

  Future<void> searchOtherQualities() async {
    final scope = work, index = _cloudIndex;
    if (!canBroadenCloud || scope == null || index == null || _otherBusy) return;
    final ticket = ++_otherTicket;
    bool current() => ticket == _otherTicket && _currentConfig &&
        work?.key == scope.key && _otherOpen;
    _otherOpen = _otherBusy = true;
    _otherMatches = null;
    _otherStatus = null;
    notifyListeners();
    final shares = <CloudShare>[];
    var unavailable = false;
    try {
      final config = await index.configuration;
      if (!current()) return;
      if (!config.quark) {
        _otherStatus = CloudAlternativeStatus.link;
        return;
      }
      await cinemaQuarkSupplements(
        scope,
        index: index,
        explicit: true,
        directories: cloudShares,
        current: current,
        share: shares.add,
        unavailable: (message) {
          if (!current()) return;
          unavailable = true;
          if (message == '夸克登录已失效') _otherStatus = CloudAlternativeStatus.expired;
          if (message == '夸克未允许读取') _otherStatus = CloudAlternativeStatus.restricted;
        },
        onResults: (matches) {
          if (!current()) return;
          _otherMatches = matches;
          notifyListeners();
        },
      );
    } on Exception {
      unavailable = true;
    } finally {
      if (current()) {
        _otherBusy = false;
        final blocked = shares.expand((s) => s.files).map((f) => f.blocked);
        if (_otherMatches == null) {
          _otherStatus ??= blocked.contains(401) || blocked.contains(31001)
              ? CloudAlternativeStatus.expired
              : blocked.contains(23018)
              ? CloudAlternativeStatus.restricted
              : unavailable || shares.any((s) => s.failed)
              ? CloudAlternativeStatus.unavailable
              : CloudAlternativeStatus.empty;
        }
        notifyListeners();
      }
    }
  }

  /// A far seek or server restart can invalidate an old handle. Renew only
  /// the exact manually chosen bytes, without changing either visible list.
  Future<OriginalSelection?> renewTVAlternative(
    OriginalSelection selected, {
    required bool Function() current,
    Future<void>? cancelled,
  }) async {
    final service = _cloudIndex, scope = selected.matches.work;
    final file = selected.edition;
    if (service == null || !_pairedTV || !canBroadenCloud ||
        file.online?.verifiedMiniAlternative != true) {
      return null;
    }
    final match = Completer<OriginalSelection?>();
    bool live() => !match.isCompleted && current() && _currentConfig &&
        identical(service, _cloudIndex) && sameTVWork(scope, work);
    if (!live()) return null;
    unawaited(service.search(scope, (next) {
      if (!live() || !cinemaQuarkSupplementCandidate(next) ||
          next.hash != file.hash || next.size != file.size ||
          next.online?.resolution != file.online?.resolution ||
          next.online?.miniPart != file.online?.miniPart ||
          next.online?.miniTicket == file.online?.miniTicket) {
        return;
      }
      match.complete((edition: next, matches: OriginalMatches(scope, [next])));
    }, current: live, supplemental: true, explicit: true).catchError((_) {})
      .whenComplete(() { if (!match.isCompleted) match.complete(null); }));
    cancelled?.then((_) {
      if (!match.isCompleted) match.complete(null);
    });
    return match.future.timeout(MiniCloudClient.searchBudget, onTimeout: () {
      if (!match.isCompleted) match.complete(null);
      return null;
    });
  }

  bool get playbackDone => done && !_searching && !cloudBusy;

  DateTime? _cloudCompleted;
  DateTime? _lastCloudHit;
  Timer? _cloudProgress;
  void _queueCloudProgress() {
    if (!hasListeners) return;
    _cloudProgress ??= Timer(const Duration(milliseconds: 100), () {
      _cloudProgress = null;
      if (_cloudBusy && _currentConfig && hasListeners) notifyListeners();
    });
  }
  void _cancelCloudProgress() {
    _cloudProgress?.cancel();
    _cloudProgress = null;
  }
  // Clicking into a running lookup subscribes to it. A disabled background
  // search still starts on demand and an explicit retry always starts fresh.
  void ensureCloudSearch() {
    final service = _cloudIndex;
    if (service == null) return;
    if (_work == null) {
      _explicitCloud = true;
      return;
    }
    if (!_currentConfig) {
      refreshCloud(explicit: true);
      return;
    }
    if (_cloudStarting || (_explicitCloud && _cloudBusy)) return;
    // A player waiting immediately after a tap must not see a finished,
    // empty lookup while the on-demand preference is being read.
    _cloudStarting = true;
    final generation = _cloudGeneration;
    unawaited(service.configuration.then((config) {
      if (generation != _cloudGeneration) return;
      _cloudStarting = false;
      if (!_currentConfig) {
        refreshCloud(explicit: true);
        return;
      }
      final previous = _cloudCompleted;
      // A direct Play after a failed background lookup gets a fresh
      // directory read. Repeated taps still join the same in-flight job.
      final playable = _cloud.values.any((e) => e.online?.cloud?.manualOnly != true);
      final fresh = previous != null && (playable || _explicitCloud && _unavailable.isEmpty) &&
          DateTime.now().difference(previous) <
              (playable ? const Duration(minutes: 2) : const Duration(seconds: 6));
      if ((_explicitCloud || config.bundled) && (_cloudBusy || fresh)) {
        _explicitCloud = true;
        notifyListeners();
        return;
      }
      refreshCloud(explicit: true);
    }, onError: (Object _) {
      if (generation != _cloudGeneration) return;
      _cloudStarting = false;
      _unavailable.add('夸克');
      notifyListeners();
    }));
  }

  void refreshCloud({bool explicit = false}) =>
      _startCloud(explicit: explicit);

  void _startCloud({bool explicit = false, bool keepMatches = false}) {
    _explicitCloud = explicit || _explicitCloud;
    final service = _cloudIndex, scope = _work;
    _cancelCloudProgress();
    closeOtherQualities(notify: false);
    final generation = ++_cloudGeneration;
    _cloudStarting = false;
    if (!keepMatches) {
      _cloud.clear();
      _lastCloudHit = null;
    }
    _cloudCompleted = null;
    _shares.clear();
    _unavailable.clear();
    _cloudBusy = false;
    if (service == null || scope == null) return;
    _configuration = service.revision;
    _cloudBusy = true;
    // A forced refresh renews a rejected ticket. Never reseed it from RAM.
    if (_pairedTV && !explicit) {
      final snapshot = service.recentMatches(scope);
      for (final file in snapshot) {
        _cloud[file.hash] = file;
      }
      if (snapshot.isNotEmpty) {
        _lastCloudHit ??= DateTime.now();
        debugPrint('NAKU-TV Mini recent=${snapshot.length}');
      }
    }
    if (explicit) notifyListeners();
    bool current() => generation == _cloudGeneration && _cloudBusy && _currentConfig;
    unawaited(service.search(scope, (edition) {
      if (!current() || _configuration != service.revision ||
          edition.online?.supplemental == true) {
        return;
      }
      _lastCloudHit = DateTime.now();
      _cloud[edition.hash] = edition;
      _cancelCloudProgress();
      notifyListeners();
    }, current: current, explicit: _explicitCloud, updated: () {
      if (current()) _queueCloudProgress();
    }, share: (share) {
      if (current() && _configuration == service.revision) _shares.add(share);
    }, unavailable: (name) {
      if (!current()) return;
      _unavailable.add(name);
      if (const {'夸克登录已失效', '没有兼容当前屏幕的原画', '夸克未允许读取'}.contains(name)) {
        _cloud.removeWhere((_, e) => e.online?.miniTicket != null);
        if (_cloud.isEmpty) _lastCloudHit = null;
      }
    }).catchError((Object _) {
      if (current()) _unavailable.add('网盘');
    }).whenComplete(() {
      if (generation != _cloudGeneration) return;
      _cancelCloudProgress();
      _cloudBusy = false;
      // If metadata added a translation during the original query, it is
      // useful as a second search only when the first one came up empty.
      if (_pairedTV && !_otherOpen && _currentConfig && _cloud.isEmpty &&
          !identical(scope, _work) && sameTVWork(scope, _work) &&
          _unavailable.every((e) => e == 'Mac mini')) {
        _startCloud();
        return;
      }
      _cloudCompleted = DateTime.now();
      notifyListeners();
    }));
  }
  bool get _dormant => playbackDone && !hasListeners;

  Timer? _tvHandoff;
  bool _pairedTV = false;

  // The same movie can be labelled 正片, HD or 4K across providers. Never
  // extend this rule to a numbered disc, series, or variety-show fragment.
  bool samePendingTVMovie(String from, String to) {
    final subject = work;
    return _cloudIndex != null && cloudBusy && subject != null &&
        !subject.series && subject.show == null && subject.episode == null &&
        _wholeFilmLabel(from) && _wholeFilmLabel(to);
  }

  static bool _wholeFilmLabel(String label) =>
      originalEpisode(label) == (season: null, episode: null) &&
      cinemaPlaybackEpisodePart(label).isEmpty &&
      !RegExp(r'第\s*[一二三四五六七八九十百0-9]+\s*[碟盘盤部期]').hasMatch(label);

  void handoffTVCloud() {
    if (!cloudBusy || _cloudIndex == null) return;
    _tvHandoff?.cancel();
    // The detail pops before the player has mounted and checked the network.
    // Release abandoned handoffs even if the destination route never starts.
    _tvHandoff = Timer(const Duration(seconds: 4), () {
      _tvHandoff = null;
      stopUnusedCloudWork();
    });
  }

  @override
  void dispose() {
    _tvHandoff?.cancel();
    _tvHandoff = null;
    _cloudGeneration++;
    _cloudBusy = _cloudStarting = false;
    _configuration = -1;
    closeOtherQualities(notify: false);
    _cancelCloudProgress();
    super.dispose();
  }

  /// The Mini session is ephemeral, unlike the content identity cached by
  /// the catalogue. An account switch invalidates the old tickets immediately.
  void attachTVCloud(CinemaCloudIndex? index) {
    _pairedTV = index != null;
    if (index == null && _cloudIndex == null) return;
    if (identical(_cloudIndex, index) && _currentConfig) {
      if (cloudBusy) return;
      final age = _cloudCompleted == null
          ? null : DateTime.now().difference(_cloudCompleted!);
      if (age != null && age < (_cloud.isEmpty
          ? const Duration(seconds: 8) : const Duration(minutes: 2))) {
        return;
      }
    }
    // Never reuse a ticket after a provider change, re-pairing or logout.
    // A revalidation returning zero rows must not displace a still-live hit.
    final hit = _lastCloudHit;
    final retain = index != null && identical(_cloudIndex, index) &&
        _currentConfig && hit != null &&
        DateTime.now().difference(hit) < const Duration(minutes: 5);
    _cloudIndex = index;
    _startCloud(keepMatches: retain);
  }

  // Never rank a drive ticket by torrent seed count. Keep the exact
  // work/episode binding when handing the shortlist to the player.
  OriginalSelection? get tvCloudSelection {
    final scope = work;
    if (scope == null) return null;
    final files = cloudFiles.where((e) => e.online?.miniTicket != null).toList()
      ..sort((a, b) {
        final rank = a.online!.miniPlaybackOrder.compareTo(b.online!.miniPlaybackOrder);
        return rank == 0 ? a.size.compareTo(b.size) : rank;
      });
    if (files.isEmpty) return null;
    return (matches: OriginalMatches(scope, files), edition: files.first);
  }

  /// Wait only for the paired Mini, never the separate swarm/archive indexes.
  Future<OriginalSelection?> firstTVCloud({
    required Future<void> skip,
    Duration budget = const Duration(milliseconds: 4500),
    Duration busyGrace = Duration.zero,
  }) async {
    _tvHandoff?.cancel();
    _tvHandoff = null;
    final result = Completer<OriginalSelection?>();
    Timer? settle;
    var settled = false;
    void check() {
      if (result.isCompleted) return;
      final scope = work;
      final best = tvCloudSelection;
      if (best != null) {
        // Give a slow or unverified first hit one short chance to lose
        // to a measured alternative. A known good file still starts now.
        if (!settled && cloudBusy && (best.edition.online?.miniPlaybackOrder ?? 0) > 0) {
          final grace = best.edition.bluRay1080
              ? _uhdWindow
              : const Duration(milliseconds: 480);
          settle ??= Timer(grace, () {
            settled = true;
            check();
          });
          return;
        }
        result.complete(best);
      } else if (_cloudIndex == null || !cloudBusy && done ||
          !cloudBusy && _cloudCompleted != null && !incomplete && scope != null &&
              (scope.imdbId.isNotEmpty || scope.doubanId.isNotEmpty)) {
        result.complete(null);
      }
    }
    addListener(check);
    try {
      check();
      final winner = Future.any<OriginalSelection?>([
        result.future, skip.then<OriginalSelection?>((_) => null),
      ]);
      return await winner.timeout(budget, onTimeout: () {
        // A cold, paired Mini can still be resolving the exact episode.
        // Keep the original listener so a user skip also cancels this wait.
        if (tvCloudSelection != null) return tvCloudSelection;
        if (!cloudBusy || busyGrace <= Duration.zero) return null;
        return winner.timeout(busyGrace, onTimeout: () => tvCloudSelection);
      });
    } finally {
      settle?.cancel();
      removeListener(check);
    }
  }

  void stopUnusedCloudWork({bool suspendTV = false}) {
    if (_tvHandoff != null || hasListeners) return;
    // A late identity response must not start another drive query after
    // the viewer scrolled away. A subsequent attachment can resume it.
    if (suspendTV && _pairedTV && !done) {
      _cloudIndex = null;
      _configuration = -1;
      _pairedTV = false;
    }
    if (_otherOpen) closeOtherQualities(notify: false);
    if (!cloudBusy) return;
    _cancelCloudProgress();
    _cloudGeneration++;
    _cloudStarting = false;
    _cloudCompleted = null;
    _cloudBusy = false;
    // A handoff can briefly have no listeners between closing the detail
    // sheet and mounting the player. Keep the service, invalidate its grants.
    _configuration = -1;
    _explicitCloud = false;
  }

  OriginalMatches? get playbackMatches {
    final scope = work;
    if ((_archive.isEmpty && (!_currentConfig || _cloud.isEmpty)) || scope == null) return matches;
    final playable = _currentConfig
        ? _cloud.values.where((e) => e.online?.cloud?.manualOnly != true)
        : const <OriginalEdition>[];
    if (_archive.isEmpty && playable.isEmpty) return matches;
    return OriginalMatches(
      scope,
      _qualityOrder([
        if (matches?.work.key == scope.key) ...matches!.editions,
        ...playable,
        ..._archive.values,
      ]),
    );
  }

  /// Only a manual click may add an ambiguous directory member. Recheck
  /// the current generation before using a result from an open dialog.
  OriginalSelection? selectCloudEdition(OriginalEdition requested) {
    final scope = work;
    if (requested.online?.supplemental == true) {
      final alternatives = _otherMatches;
      if (!_currentConfig || scope == null || alternatives == null ||
          alternatives.work.key != scope.key ||
          !alternatives.editions.any((e) => identical(e, requested)) ||
          !cinemaQuarkSupplementCandidate(requested)) {
        return null;
      }
      if (!_otherOpen) _otherMatches = null;
      return (edition: requested, matches: alternatives);
    }
    final chosen = _cloud[requested.hash];
    if (!_currentConfig || scope == null || chosen == null) return null;
    return (
      edition: chosen,
      matches: OriginalMatches(scope, [
        chosen,
        for (final other in playbackMatches?.editions ?? const <OriginalEdition>[])
          if (other.hash != chosen.hash) other,
      ]),
    );
  }

  /// A lookup may gain translations while the first Mini ticket is opening.
  /// An exact key also covers undated works and the full broadcast coordinate.
  /// Catalogue IDs are checked separately because the key omits them.
  static bool sameTVWork(OriginalWork? previous, OriginalWork? value) {
    if (previous == null ||
        value == null ||
        previous.keys.isEmpty ||
        previous.season != value.season ||
        previous.episode != value.episode ||
        previous.doubanId.isNotEmpty && previous.doubanId != value.doubanId ||
        previous.imdbId.isNotEmpty && previous.imdbId != value.imdbId ||
        value.episodeCount > 0 && (value.episode ?? 0) > value.episodeCount) {
      return false;
    }
    if (previous.key == value.key) return true;
    return previous.show == null &&
        value.show == null &&
        previous.years.isNotEmpty &&
        value.keys.containsAll(previous.keys) &&
        (setEquals(previous.years, value.years) ||
            // A later season can gain the series premiere year.
            previous.series && previous.episode != null &&
                value.years.containsAll(previous.years));
  }

  void _setWork(OriginalWork? value) {
    final changed =
        value?.key != _work?.key ||
        value?.doubanId != _work?.doubanId ||
        value?.actors != _work?.actors ||
        value?.imdbId != _work?.imdbId ||
        value?.names.join('|') != _work?.names.join('|');
    final previous = _work;
    _work = value;
    if (!changed) return;
    final hadMatches = _archive.isNotEmpty || _cloud.isNotEmpty || _shares.isNotEmpty;
    // Enrichment may supply a new translation after the first playable
    // edition arrives. Never lose that edition while the wider lookup runs.
    final compatible = _currentConfig &&
        previous != null && value != null &&
        previous.show == null && previous.years.isNotEmpty &&
        sameTVWork(previous, value);
    // If a verified season directory already covers the requested
    // episode, enriching the same work must not relaunch a helper, clear
    // the directory or re-request a second grant for the same file.
    final covered = compatible && _cloudIndex?.quarkOnly == true &&
        _shares.any((h) => h.seasonEpisodes.length > 1 &&
            h.seasonEpisodes.contains(value.episode) &&
            h.files.any((f) => f.resolve != null && !f.manualOnly && f.verifiedSize.isNotEmpty));
    // Do not cancel a live peer inspection for a new spelling of the
    // same feature. The completion handler retries with richer metadata.
    final continueTVQuery = _pairedTV && compatible && _cloudBusy;
    if (!covered && !continueTVQuery) {
      _startCloud(keepMatches: compatible);
    } else if (_otherOpen && previous.key != value.key) {
      closeOtherQualities(notify: false);
    }
    _archive.clear();
    _searching = false;
    _revision++;
    _searchArchive();
    if (hadMatches) notifyListeners();
  }

  void _searchArchive() {
    final index = _index, scope = work;
    if (index == null || scope == null || _searching) return;
    final revision = ++_revision;
    _searching = true;
    bool current() => revision == _revision && _searching;
    unawaited(
      index
          .search(scope, (edition) {
            if (!current()) return;
            _archive[edition.hash] = edition;
            notifyListeners();
          }, current: current)
          .timeout(const Duration(seconds: 15))
          .catchError((Object _) {
            // This optional catalogue must not fail independent lookups.
          })
          .whenComplete(() {
            if (!current()) return;
            _searching = false;
            notifyListeners();
          }),
    );
  }

  bool incomplete = false;
  Future<void> get ready => _ready.future;
  Future<void> waitForChinese({
    Duration budget = const Duration(milliseconds: 1400),
  }) async {
    if (done ||
        matches?.editions.any((edition) => edition.chineseSubtitles) == true) {
      return;
    }
    await nextAvailable(
      (matches) => matches?.editions
          .where((edition) => edition.chineseSubtitles)
          .firstOrNull,
      budget: budget,
    );
  }

  // A cached Blu-ray may arrive before the current UHD query has even
  // returned. Automatic starts give the faster tier a bounded head start.
  // Pinned and resumed files take the separate explicit-selection path.
  static const _uhdWindow = Duration(milliseconds: 2700);

  Future<OriginalSelection?> preferHigherOriginal(
    OriginalSelection? Function(OriginalMatches?) choose, {
    OriginalSelection? available,
    Duration grace = _uhdWindow,
    bool cloudOnly = false,
  }) async {
    final first = available ?? await nextAvailable(choose, playback: true);
    if (first == null || !first.edition.bluRay1080 || playbackDone ||
        cloudOnly && !cloudBusy || grace <= Duration.zero) {
      return first;
    }
    await nextAvailable((m) {
      final other = choose(m);
      if (cloudOnly && !cloudBusy) return other ?? first;
      return other != null && !other.edition.bluRay1080 ? other : null;
    }, playback: true, budget: grace);
    // Re-evaluate membership after waiting (logout, change of account, etc).
    return choose(playbackMatches);
  }

  // Do not wait for a full catalogue on a healthy link. A slow initial
  // range can precede a much lighter encode in a later directory.
  Future<OriginalSelection?> firstQuark(
    OriginalSelection? Function(OriginalMatches?) choose, {
    Duration? grace,
    OriginalSelection? available,
  }) async {
    final initial = available ?? await nextAvailable(choose, playback: true);
    if (initial == null || playbackDone || !cloudBusy) return initial;
    if (initial.edition.bluRay1080) {
      return preferHigherOriginal(
        choose,
        available: initial,
        grace: grace ?? _uhdWindow,
        cloudOnly: true,
      );
    }
    final budget = grace ?? originalQuarkChoiceWindow(initial);
    if (budget <= Duration.zero) return initial;
    await nextAvailable((m) {
      final other = choose(m);
      if (!cloudBusy) return other ?? initial;
      return other != null && originalQuarkReadyInstead(initial, other)
          ? other
          : null;
    }, playback: true, budget: budget);
    return choose(playbackMatches);
  }

  Future<void> waitForEdition(String hash) async {
    if (hash.isEmpty) return;
    await nextAvailable(
      (matches) => matches?.editions.where((v) => v.hash == hash).firstOrNull,
    );
  }

  Future<T?> nextAvailable<T>(
    T? Function(OriginalMatches?) select, {
    Duration? budget,
    bool playback = false,
    bool whileCloudBusy = false,
    Future<void>? cancelled,
  }) async {
    bool finished() =>
        whileCloudBusy ? !cloudBusy : (playback ? playbackDone : done);
    final current = select(playback ? playbackMatches : matches);
    if (current != null || finished()) return current;
    if (budget != null && budget <= Duration.zero) return null;
    final result = Completer<T?>();
    void changed() {
      final next = select(playback ? playbackMatches : matches);
      if ((next != null || finished()) && !result.isCompleted) {
        result.complete(next);
      }
    }

    addListener(changed);
    try {
      final pending = cancelled == null
          ? result.future
          : Future.any<T?>([result.future, cancelled.then<T?>((_) => null)]);
      return budget == null
          ? await pending
          : await pending.timeout(budget, onTimeout: () => null);
    } finally {
      removeListener(changed);
    }
  }

  void _update(OriginalMatches? value, {bool finished = false}) {
    matches = value;
    done = finished;
    if (finished) completedAt = DateTime.now();
    if (finished && !_finished.isCompleted) _finished.complete();
    if (!_ready.isCompleted &&
        (finished || value?.editions.isNotEmpty == true)) {
      _ready.complete();
    }
    notifyListeners();
  }
}

class CinemaOriginalSearch {
  CinemaOriginalSearch({
    Future<List<CinemaDiscoveryTitle>> Function(String)? identity,
    Future<Object?> Function(Uri)? get,
    this.archiveIndex,
    this.cloudIndex,
    this.quarkPlaybackOnly = false,
    this.lookupBudget = const Duration(seconds: 48),
  }) : _lookupIdentity = identity == null
           ? CinemaSearchDiscoveryRepository().originalNames
           : ((name, {CinemaTitle? subject}) => identity(name)),
       _get = get ?? _publicJson;
  static final instance = CinemaOriginalSearch(
    archiveIndex: CinemaArchiveIndex.instance,
    cloudIndex: Platform.isMacOS ? CinemaCloudIndex.instance : null,
    quarkPlaybackOnly: Platform.isMacOS && !const bool.fromEnvironment('NAKU_MINI'),
  );
  final CinemaArchiveIndex? archiveIndex;
  final CinemaCloudIndex? cloudIndex;
  final bool quarkPlaybackOnly;
  /// Resolve the identity on TV, leaving file search and reads to the Mini.
  OriginalLookup findForMini(CinemaTitle title, String episode, CinemaCloudIndex service) =>
      _find(title, episode, cloudOnly: true)..attachTVCloud(service);

  OriginalLookup findForPlayback(
    CinemaTitle title,
    String episode, {
    required bool includeArchive,
  }) {
    final lookup = quarkPlaybackOnly
        ? _find(title, episode, cloudOnly: true)
        : find(title, episode);
    final service = cloudIndex;
    if ((includeArchive || quarkPlaybackOnly) && service != null &&
        (!quarkPlaybackOnly || service.quarkOnly) &&
        (lookup._cloudIndex != service || lookup._configuration != service.revision)) {
      lookup._cloudIndex = service;
      lookup.refreshCloud();
    }
    if (!quarkPlaybackOnly && includeArchive && archiveIndex != null && lookup._index == null) {
      lookup._index = archiveIndex;
      lookup._searchArchive();
    }
    return lookup;
  }

  final Future<List<CinemaDiscoveryTitle>> Function(
    String, {
    CinemaTitle? subject,
  })
  _lookupIdentity;
  final Future<Object?> Function(Uri) _get;
  final Duration lookupBudget;
  final _queries = <String, OriginalLookup>{};

  /// Only release our cache references. A visible picker, live player or
  /// in-flight request still owns its lookup, and keeps its read grant.
  void releaseIdleLookups() {
    CloudReadHints.instance.clear();
    _queries.removeWhere((_, entry) => entry._dormant);
    _indexCache.clear();
    _indexBytes = 0;
  }

  String _key(CinemaTitle title, String episode) {
    final series = _seriesHint(title);
    final coordinate = originalEpisode(episode);
    return jsonEncode([
      CinemaMediaNetwork.instance.revision,
      if (cinemaVarietyCategory(title.category)) episode,
      title.doubanId.isEmpty ? title.key : title.doubanId,
      cinemaWorkTitleKey(title.title, title.year),
      cinemaTitleAliases(title.aliases).toSet().toList()..sort(),
      title.originalReference?.premiere,
      title.originalReference?.season,
      title.originalReference?.episode,
      title.releaseDateText,
      title.year,
      title.subtitleImdbId,
      series ? 'series' : title.category,
      if (series || coordinate.episode != null && coordinate.episode! > 1)
        [coordinate.season, coordinate.episode ?? episode],
    ]);
  }

  // Cache index responses rather than matched editions. A season pack can
  // then be matched independently against every requested episode.
  final _indexCache =
      <(int, Uri), ({DateTime until, Object value, int bytes})>{};
  final _pendingIndexes = <
    (int, Uri),
    ({Future<Object?> result, List<bool Function()> readers})
  >{};
  int _indexBytes = 0;
  final _indexSlots = <String, List<Future<void>>>{};
  Future<Object?> _indexRequest(Uri uri, bool Function() wanted) async {
    final slots = _indexSlots.putIfAbsent(uri.host, () => []);
    // Immediate identity, local name and dated queries can proceed together.
    // Aliases on a slow index leave capacity on independent hosts available.
    while (slots.length >= 6) {
      await Future.any(slots);
      if (!wanted()) return null;
    }
    final released = Completer<void>();
    slots.add(released.future);
    try {
      return await _readWithRetry(
        () => wanted()
            ? _get(uri).timeout(const Duration(seconds: 8))
            : Future<Object?>.value(null),
      );
    } finally {
      slots.remove(released.future);
      released.complete();
    }
  }

  Future<Object?> _readIndex(
    Uri uri,
    String field,
    bool Function() active,
  ) async {
    final key = (CinemaMediaNetwork.instance.revision, uri);
    final now = DateTime.now();
    final cached = _indexCache[key];
    if (cached != null && now.isBefore(cached.until)) return cached.value;
    // Only the waiting readers own queued work. A closed lookup must not
    // dispatch its old aliases, but the next episode may still need a pack.
    final pending = _pendingIndexes[key];
    if (pending != null) {
      pending.readers.add(active);
      return pending.result;
    }
    final readers = [active];
    Future<Object?> read() async {
      try {
        final value = await _indexRequest(uri, () => readers.any((r) => r()));
        final list = value is List && uri.host == 'apibay.org'
            ? value
            : value is Map
            ? value[field]
            : null;
        if (list is List && value != null) {
          final bytes = utf8.encode(jsonEncode(value)).length;
          if (bytes <= 512 * 1024) {
            _indexBytes -= _indexCache.remove(key)?.bytes ?? 0;
            while (_indexCache.isNotEmpty &&
                (_indexCache.length >= 128 ||
                    _indexBytes + bytes > 4 * 1024 * 1024)) {
              _indexBytes -= _indexCache.remove(_indexCache.keys.first)!.bytes;
            }
            _indexCache[key] = (
              until: now.add(
                list.isEmpty
                    ? const Duration(seconds: 20)
                    : const Duration(minutes: 4),
              ),
              value: value,
              bytes: bytes,
            );
            _indexBytes += bytes;
          }
        }
        return value;
      } finally {
        _pendingIndexes.remove(key);
      }
    }

    final result = read();
    _pendingIndexes[key] = (result: result, readers: readers);
    return result;
  }

  void invalidate(CinemaTitle title, String episode) {
    final key = _key(title, episode);
    _queries.remove(key)?.stopUnusedCloudWork();
    _queries.remove('quark|$key')?.stopUnusedCloudWork();
  }

  // Explicit torrent downloads retain their own cache. Opening details,
  // resuming or switching episodes must never start a swarm search on Mac.
  OriginalLookup find(CinemaTitle title, String episode) =>
      _find(title, episode, cloudOnly: false);

  OriginalLookup _find(CinemaTitle title, String episode, {required bool cloudOnly}) {
    final base = _key(title, episode);
    final key = cloudOnly ? 'quark|$base' : base;
    final previous = _queries[key];
    if (previous != null &&
        (!previous.done || previous.cloudBusy ||
            !previous._pendingFiles.any(
                  (hash) =>
                      CinemaOriginalEngine.instance.cachedManifest(hash) !=
                      null,
                ) &&
                DateTime.now().difference(previous.completedAt!) <
                    (cloudOnly && (previous.work == null ||
                        quarkPlaybackOnly && previous.playbackMatches == null)
                        ? const Duration(seconds: 6)
                        : previous.incomplete
                        ? const Duration(seconds: 15)
                        : cloudOnly
                        ? const Duration(minutes: 2)
                        : previous.matches?.editions.isNotEmpty == true
                        ? const Duration(minutes: 12)
                        : const Duration(seconds: 30)))) {
      return previous;
    }
    if (cloudOnly && _queries.length >= 12) {
      _queries.removeWhere((id, entry) =>
          id.startsWith('quark|') && entry._dormant &&
          entry.completedAt != null &&
          DateTime.now().difference(entry.completedAt!) >= const Duration(minutes: 2));
    }
    if (_queries.length >= 48) {
      final finished = _queries.keys
          .where((k) => _queries[k]!._dormant)
          .firstOrNull;
      _queries.remove(finished ?? _queries.keys.first)?.stopUnusedCloudWork();
    }
    final lookup = _queries[key] = OriginalLookup();
    unawaited(_search(lookup, title, episode, cloudOnly: cloudOnly));
    return lookup;
  }

  // A provider may still be loading the first regular route. A numbered
  // placeholder prevents a film lookup from following a later HD label.
  static String tvPlaceholderLabel(CinemaTitle title) =>
      RegExp(r'电影|電影|片$').hasMatch(title.category) &&
          !cinemaVarietyCategory(title.category) &&
          !_seriesHint(title)
      ? '正片'
      : '第1集';

  static bool _seriesHint(CinemaTitle t) =>
      t.originalReference?.season != null ||
      cinemaSeasonName(t.title) != null ||
      !RegExp(r'电影|電影|片$').hasMatch(t.category) &&
          t.routes.any(
            (r) =>
                r.episodes
                    .take(8)
                    .map((e) => originalEpisode(e.name).episode)
                    .nonNulls
                    .toSet()
                    .length >=
                2,
          ) ||
      RegExp(
        '连续剧|連續劇|电视剧|電視劇|剧集|美剧|欧美剧|国产剧|韩剧|日剧|港台剧|海外剧|日本剧|香港剧|韩国剧|台湾剧|泰国剧',
      ).hasMatch(t.category);

  Future<OriginalWork?> _work(
    CinemaTitle t,
    String label,
    List<CinemaDiscoveryTitle> found, {
    bool allowCatalogueYear = false,
  }) async {
    if (cinemaVarietyCategory(t.category)) {
      final show = CinemaShowEpisode(label);
      if (show.day.isEmpty && show.issue.isEmpty ||
          show.section == CinemaShowSection.pure ||
          show.section == CinemaShowSection.special) {
        return null;
      }
      final season = cinemaSeasonName(t.title);
      return OriginalWork(
        names: [season?.work ?? cinemaCleanWorkTitle(t.title, t.year)],
        years: {if (t.year.isNotEmpty) t.year},
        season: season?.number ?? 1,
        episode: int.tryParse(show.issue),
        show: show,
        doubanId: t.doubanId,
      );
    }
    if (RegExp('解说|解說|影评|影評|预告|預告|花絮').hasMatch('${t.category} ${t.title}')) {
      return null;
    }
    final local = cinemaCleanWorkTitle(
      t.doubanId.isEmpty ? t.title : cinemaRegionalTitle(t.title, t.year),
      t.year,
    );
    final localSeason = cinemaSeasonName(local);
    final coordinate = originalEpisode(label);
    final aliases = {local, ...cinemaTitleAliases(t.aliases)};
    String key(String name) => cinemaWorkTitleKey(name, t.year);
    final known = aliases.map(key).toSet();
    final imdb = t.subtitleImdbId;
    final exact = <CinemaDiscoveryTitle>[];
    for (final c in found) {
      if (!c.identityVerified) continue;
      final sameSubject = t.doubanId.isNotEmpty && t.doubanId == c.id;
      final sameImdb = imdb.isNotEmpty && imdb == c.imdbId;
      if (imdb.isNotEmpty && c.imdbId.isNotEmpty && !sameImdb ||
          t.doubanId.isNotEmpty &&
              !sameSubject &&
              !sameImdb &&
              !c.id.startsWith('wikidata:')) {
        continue;
      }
      final identifiedFilm =
          c.kind == 'movie' &&
          (sameSubject || sameImdb) &&
          (sameSubject && sameImdb ||
              [
                c.title,
                c.originalTitle,
                ...cinemaTitleAliases(c.aliases),
              ].any((name) => known.contains(key(name))));
      final nearPremiere =
          c.kind == 'movie' &&
          ((int.tryParse(t.year) ?? 0) - (int.tryParse(c.year) ?? -100))
                  .abs() ==
              1;
      final sameYear =
          t.year.isEmpty ||
          t.year == c.year ||
          identifiedFilm ||
          (sameSubject || sameImdb) && nearPremiere;
      if (!sameYear) continue;
      if (sameSubject ||
          sameImdb ||
          [
            c.title,
            c.originalTitle,
            ...cinemaTitleAliases(c.aliases),
          ].any((n) => known.contains(key(n)))) {
        exact.add(c);
      }
    }
    if (exact.map((c) => c.kind).toSet().length > 1) return null;
    final subject = exact.where((c) => c.id == t.doubanId).firstOrNull;
    final ids = exact.map((c) => c.imdbId).where((id) => id.isNotEmpty).toSet();
    final sameIdentity =
        exact.map((c) => c.id).toSet().length <= 1 ||
        ids.length == 1 && exact.every((c) => c.imdbId.isNotEmpty);
    final entry = subject ?? (sameIdentity ? exact.firstOrNull : null);
    if (entry == null && exact.isNotEmpty) return null;
    final peers = exact.where(
      (c) =>
          c.id == entry?.id ||
          entry?.imdbId.isNotEmpty == true && c.imdbId == entry?.imdbId,
    );
    var season =
        localSeason?.number ??
        cinemaSeasonName(entry?.originalTitle ?? '')?.number ??
        coordinate.season ??
        t.originalReference?.season;
    if (coordinate.season != null && season != coordinate.season) return null;
    final series = season != null || entry?.kind == 'tv' || _seriesHint(t);
    if (series &&
        season == null &&
        (entry?.kind == 'tv' || _seriesHint(t)) &&
        coordinate.episode != null) {
      season = 1;
    }
    if (series &&
        (season == null ||
            coordinate.episode == null ||
            coordinate.episode! < 1)) {
      return null;
    }
    if (!series &&
        (RegExp('综艺|解说|影评').hasMatch(t.category) ||
            coordinate.episode != null && coordinate.episode! > 1)) {
      return null;
    }
    if (entry != null &&
        ((series && entry.kind == 'movie') ||
            (!series && entry.kind == 'tv'))) {
      return null;
    }
    final names = <String>{};
    for (final n in [
      for (final c in peers) c.originalTitle,
      ...aliases,
      for (final c in peers) ...[c.title, ...cinemaTitleAliases(c.aliases)],
    ]) {
      final clean = (cinemaSeasonName(n)?.work ?? n)
          .replaceFirst(RegExp(r'\s*[(（](?:台|臺|港|大陆|中国大陆)[）)]$'), '')
          .trim();
      if (clean.isNotEmpty && clean.length <= 150) names.add(clean);
    }
    final stored = t.originalReference;
    final film = series ? null : cinemaPublicFilms[t.doubanId];
    final knownFilm =
        film != null &&
        (imdb.isEmpty || imdb == film.$1) &&
        film.$3.any((name) => known.contains(key(name)));
    if (knownFilm) names.addAll(film.$3);
    final releaseId = entry?.imdbId.isNotEmpty == true
        ? entry!.imdbId
        : knownFilm
        ? film.$1
        : imdb;
    final validYear = RegExp(r'^(?:18|19|20)\d{2}$');
    final years = <String>{};
    if (series) {
      for (final year in [
        for (final c in peers) ...[c.year, c.seriesPremiere],
        t.year,
        stored?.premiere,
      ]) {
        if (year != null && validYear.hasMatch(year)) years.add(year);
      }
    } else {
      // Index copies often use the regional rerelease year. Use a single
      // premiere for movie queries; a trusted ID can already search on its own.
      final publicYears = [
        if (knownFilm) film.$2,
        for (final c in peers) c.year,
      ].where(validYear.hasMatch).toList()..sort();
      final storedYear = stored != null && stored.imdbId == releaseId
          ? stored.premiere
          : '';
      final String? premiere =
          publicYears.firstOrNull ??
          (validYear.hasMatch(storedYear) ? storedYear : null) ??
          // A film card with an explicit type, year and subject ID is
          // sufficient for a cloud lookup even when identity APIs stall.
          // Rereleases and ambiguous seasons still require verified data.
          ((allowCatalogueYear || t.doubanId.isEmpty && releaseId.isEmpty) &&
                  validYear.hasMatch(t.year) &&
                  !RegExp(
                    '重映|复映|復映|再上映|re-release',
                    caseSensitive: false,
                  ).hasMatch(t.releaseDateText)
              ? t.year
              : null);
      if (premiere != null) years.add(premiere);
    }
    if (names.isEmpty || !series && years.isEmpty && releaseId.isEmpty) {
      return null;
    }
    if (series &&
        season! > 1 &&
        localSeason != null &&
        entry != null &&
        entry.seriesPremiere.isEmpty) {
      try {
        final first = await _lookupIdentity(
          '${localSeason.work} 第一季',
        ).timeout(const Duration(seconds: 3));
        final parent = first
            .where(
              (c) =>
                  c.identityVerified &&
                  c.kind == 'tv' &&
                  cinemaSeasonName(c.title)?.number == 1 &&
                  cinemaSeasonName(c.originalTitle)?.number == 1 &&
                  originalNameKey(cinemaSeasonName(c.title)!.work) ==
                      originalNameKey(localSeason.work) &&
                  names.any(
                    (n) =>
                        originalNameKey(n) ==
                        originalNameKey(
                          cinemaSeasonName(c.originalTitle)!.work,
                        ),
                  ),
            )
            .toList();
        if (parent.length == 1) years.add(parent.single.year);
      } catch (_) {}
    }
    final sorted = [
      ...names.where((name) => _latin(name) > 0),
      ...names.where((name) => _latin(name) == 0),
    ];
    return OriginalWork(
      names: sorted,
      years: years,
      actors: t.actors.trim().isEmpty ? entry?.actors ?? '' : t.actors,
      imdbId: releaseId,
      episodeCount: entry?.episodeCount ?? 0,
      doubanId: t.doubanId.isNotEmpty
          ? t.doubanId
          : parseCinemaDoubanId(entry?.id),
      season: season,
      episode: series ? coordinate.episode : null,
    );
  }

  static String _metaPremiere(Map meta) {
    final pattern = RegExp(r'^(?:18|19|20)\d{2}(?!\d)');
    for (final key in ['releaseInfo', 'year']) {
      final year = pattern.firstMatch('${meta[key]}')?[0];
      if (year != null) return year;
    }
    return '';
  }

  static int _latin(String n) => RegExp(r'[a-zA-Z]').hasMatch(n) ? 1 : 0;
  Future<void> _search(
    OriginalLookup lookup,
    CinemaTitle t,
    String label, {
    required bool cloudOnly,
  }) async {
    final requests = <Uri, Future<Object?>>{};
    final rows = <String, OriginalEdition>{};
    bool interrupted = false, accepting = true;
    OriginalWork? resolvedWork;
    // A precise ID can resolve before or after the catalogue. Keep its
    // translation and missing premiere across either order of arrival.
    ({String id, bool series, String name, String year})? indexIdentity;
    OriginalWork enriched(OriginalWork source) {
      final meta = indexIdentity;
      if (meta == null ||
          source.imdbId != meta.id ||
          source.series != meta.series ||
          source.show != null) {
        return source;
      }
      final addName = !source.keys.contains(originalNameKey(meta.name));
      final addYear =
          meta.year.isNotEmpty &&
          (source.years.isEmpty ||
              source.series &&
                  source.years.every((y) => meta.year.compareTo(y) < 0));
      if (!addName && !addYear) return source;
      return OriginalWork(
        names: [if (addName) meta.name, ...source.names],
        years: {...source.years, if (addYear) meta.year},
        actors: source.actors,
        imdbId: source.imdbId,
        doubanId: source.doubanId,
        episodeCount: source.episodeCount,
        season: source.season,
        episode: source.episode,
      );
    }

    Future<void> searchWork(
      OriginalWork source, {
      bool verified = false,
      bool resolveName = true,
    }) async {
      if (!accepting) return;
      final work = enriched(source);
      if (verified ||
          resolvedWork == null ||
          work.names.length > resolvedWork!.names.length &&
              work.years.containsAll(resolvedWork!.years) &&
              work.imdbId == resolvedWork!.imdbId) {
        if (verified && rows.isNotEmpty && resolvedWork?.key != work.key) {
          final sharedId =
              work.imdbId.isNotEmpty && work.imdbId == resolvedWork?.imdbId;
          rows.removeWhere(
            (_, e) =>
                work.matchOriginalRelease(
                  e.name,
                  tagged4K: true,
                  verifiedIdentity: sharedId,
                ) ==
                null,
          );
          lookup._update(
            rows.isEmpty
                ? null
                : OriginalMatches(work, List.unmodifiable(rows.values)),
          );
        }
        resolvedWork = work;
        lookup._setWork(work);
      }
      // Keep title/season enrichment shared, but never launch the old
      // torrent or public film lookups for this playback request.
      if (cloudOnly) return;
      Future<void> collect(
        Uri uri,
        String field,
        OriginalEdition? Function(Map) parse,
      ) async {
        if (!accepting) return;
        try {
          lookup.requestedIndexes.add(uri.host);
          final data = await requests.putIfAbsent(
            uri,
            () => _readIndex(uri, field, () => accepting),
          );
          if (!accepting) return;
          final list = data is List && uri.host == 'apibay.org'
              ? data
              : data is Map
              ? data[field]
              : null;
          if (list is! List) {
            interrupted = true;
            return;
          }
          lookup.answeredIndexes.add(uri.host);
          var changed = false;
          for (final v in list.whereType<Map>()) {
            final e = parse(v);
            if (e == null) continue;
            final chosen = resolvedWork!;
            if (chosen.key != work.key &&
                chosen.matchOriginalRelease(
                      e.name,
                      tagged4K: true,
                      verifiedIdentity:
                          work.imdbId.isNotEmpty &&
                          work.imdbId == chosen.imdbId,
                    ) ==
                    null) {
              continue;
            }
            final prior = rows[e.hash];
            lookup._pendingFiles.remove(e.hash);
            final merged = prior?.mergeIndexEvidence(e) ?? e;
            if (!identical(prior, merged)) {
              rows[e.hash] = merged;
              changed = true;
            }
          }
          if (rows.isNotEmpty &&
              (changed || !identical(lookup.matches?.work, resolvedWork))) {
            final sorted = rows.values.toList()
              ..sort((a, b) {
                final availability = a.compareAvailability(b);
                if (availability != 0) return availability;
                final pack = (a.pack ? 1 : 0).compareTo(b.pack ? 1 : 0);
                return pack != 0 ? pack : a.hash.compareTo(b.hash);
              });
            lookup._update(
              OriginalMatches(resolvedWork!, List.unmodifiable(sorted)),
            );
          }
        } on Exception {
          interrupted = true;
        }
      }

      // Knaben category IDs are exact. Some movie and TV subcategories omit
      // the parent ID, so classify each returned record by type and identity.
      String searchWords(String query) => query
          .replaceAll(RegExp(r'[!！?？:：&|()*"“”]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      Future<void> byName(String query, bool knaben) {
        final words = searchWords(query);
        return collect(
          knaben
              ? Uri.https('api.knaben.org', '/v2/search', {
                  'q': words,
                  's': '35',
                })
              : Uri.https('torrents-csv.com', '/service/search', {'q': words}),
          knaben ? 'hits' : 'torrents',
          (row) => parseOriginalIndexRow(work, row, knaben: knaben),
        );
      }

      if (work.show case final broadcast?) {
        final terms = {
          if (broadcast.day.isNotEmpty) broadcast.day,
          if (broadcast.issue.isNotEmpty) '第${broadcast.issue}期',
        };
        await Future.wait([
          for (final name in work.names.take(3))
            for (final term in terms)
              for (final tier in ['2160p', '1080p BluRay'])
                for (final knaben in [true, false])
                  byName(
                    [
                      name,
                      if (work.season != 1) '第${work.season}季',
                      term,
                      tier,
                    ].join(' '),
                    knaben,
                  ),
        ]);
        return;
      }
      final s = work.season.toString().padLeft(2, '0'),
          e = work.episode.toString().padLeft(2, '0');
      Future<void> batch(String n) => Future.wait([
        if (work.series) ...[
          byName('$n S${s}E$e 2160p', true),
          byName('$n S$s 2160p', true),
          byName('$n Season ${work.season}', false),
          byName('$n S${s}E$e', false),
        ] else ...[
          byName('$n 2160p', true),
          byName('$n 2160p', false),
        ],
      ]);
      final primary = work.names.first;
      final chineseName = work.names
          .where((n) => RegExp(r'[\u3400-\u9fff]').hasMatch(n))
          .firstOrNull;
      final internationalName = work.names.firstWhere(
        (n) => RegExp(r'[A-Za-z]').hasMatch(n),
        orElse: () => primary,
      );
      final coordinate = work.series ? 'S${s}E$e' : '2160p';
      final broadQuery = work.series
          ? '$internationalName S$s'
          : '$internationalName ${work.years.firstOrNull ?? '4K'}';
      final discQuery = !work.series && work.years.isEmpty
          ? '$internationalName 1080p BluRay'
          : '$broadQuery 1080p BluRay';
      final datedFirstSeason =
          work.season == 1 &&
              (work.episodeCount > 0 ||
                  cinemaSeasonName(cinemaCleanWorkTitle(t.title, t.year)) == null)
          ? work.years.firstOrNull
          : null;
      await Future.wait([
        for (final knaben in [true, false]) byName(broadQuery, knaben),
        batch(primary),
        // Broad search pages can be filled entirely with WEB encodes.
        // Probe one targeted disc page per host, not one per alias.
        for (final knaben in [true, false])
          byName(discQuery, knaben),
        if (work.series) byName('$internationalName S${s}E$e 1080p BluRay', true),
        // Search one native spelling per host before aliases fill the queue.
        // Only expand the query. The returned files still need exact season,
        // episode, release-year and UHD evidence from the regular matcher.
        if (chineseName != null &&
            work.series &&
            work.season! >= 1 &&
            work.season! <= 99) ...[
          byName(
            '$chineseName 第${cinemaChineseSeasonNumber(work.season!)}季',
            true,
          ),
          byName('$chineseName 第${work.season}季', false),
        ] else if (!work.series &&
            work.years.isNotEmpty &&
            chineseName != null &&
            chineseName != internationalName)
          for (final knaben in [true, false])
            byName('$chineseName ${work.years.first}', knaben),
        for (final query in {
          if (work.imdbId.isNotEmpty) work.imdbId,
          discQuery,
          for (final name in work.names.take(12))
            '$name ${work.series ? 'S$s' : work.years.firstOrNull ?? ''} 2160p',
        })
          collect(
            Uri.https('apibay.org', '/q.php', {'q': searchWords(query)}),
            '',
            (row) {
              if (!{
                '201',
                '202',
                '205',
                '207',
                '208',
                '209',
                '211',
                '212',
              }.contains('${row['category']}')) {
                return null;
              }
              final id = parseCinemaImdbId(row['imdb']);
              if (id.isNotEmpty && work.imdbId.isNotEmpty && id != work.imdbId) {
                return null;
              }
              return _originalEdition(
                work,
                name: row['name'],
                infoHash: row['info_hash'],
                seeds: row['seeders'],
                size: int.tryParse('${row['size']}'),
                verifiedIdentity: id.isNotEmpty && id == work.imdbId,
              );
            },
          ),
        if (chineseName != null) byName('$chineseName $coordinate 中字', true),
        byName('$internationalName $coordinate CHS', false),
        if (datedFirstSeason != null)
          for (final name in {chineseName ?? primary, internationalName}) ...[
            byName('$name $datedFirstSeason 2160p', true),
            byName('$name $datedFirstSeason', false),
          ],
        if (work.series) ...[
          byName('$internationalName S$s CHS', true),
          // Subtitle groups index individual episodes by number without an SxxExx tag.
          byName('$internationalName CHS', false),
        ],
        if (RegExp(
          r'动漫|動畫|动画|アニメ|anime',
          caseSensitive: false,
        ).hasMatch(t.category))
          for (final name in {
            internationalName,
            ...work.names.where((n) => RegExp(r'[ぁ-ヿ]').hasMatch(n)).take(1),
          })
            collect(
              Uri.https('nyaa.si', '/', {
                'page': 'rss',
                'c': '1_0',
                'q': searchWords(
                  work.series ? '$name S$s 2160p' : '$name 2160p',
                ),
              }),
              'torrents',
              (row) => parseOriginalIndexRow(work, row, knaben: false),
            ),
        for (final alias in {
          ...work.names.where((n) => _latin(n) > 0).take(3),
          ...work.names
              .where((n) => RegExp(r'[\u3400-\u9fff]').hasMatch(n))
              .take(4),
          ...work.names.where((n) => RegExp(r'[ぁ-ヿ가-힣]').hasMatch(n)).take(2),
          ...work.names,
        }.where((n) => n != primary).take(12))
          batch(alias),
        // Dated restorations often say 4K, UHD, or a pixel size instead of
        // 2160p. These narrower title/year lookups run before the ID indexes
        // settle so a slow provider cannot swallow the fallback window.
        if (!work.series && work.years.isNotEmpty)
          byName('$internationalName 4K', true),
        if (work.imdbId.isNotEmpty) ...[
          collect(
            Uri.https('therarbg.com', '/api/v1/title/${work.imdbId}/'),
            'torrents',
            (row) {
              if (parseCinemaImdbId(row['imdb']) != work.imdbId) return null;
              return _originalEdition(
                work,
                name: row['name'],
                infoHash: row['infoHash'],
                seeds: row['seeders'],
                size: int.tryParse('${row['size']}'),
                magnet: row['magnet'],
                verifiedIdentity: true,
              );
            },
          ),
          if (resolveName && indexIdentity == null)
            () async {
              final kind = work.series ? 'series' : 'movie';
              final uri = Uri.https(
                'v3-cinemeta.strem.io',
                '/meta/$kind/${work.imdbId}.json',
              );
              try {
                final data = await requests.putIfAbsent(uri, () => _get(uri));
                final meta = data is Map ? data['meta'] : null;
                if (!accepting ||
                    meta is! Map ||
                    meta['type'] != kind ||
                    parseCinemaImdbId(meta['id']) != work.imdbId) {
                  return;
                }
                final name = meta['name'];
                final current = resolvedWork!;
                if (name is! String ||
                    name.length > 150 ||
                    originalNameKey(name).isEmpty ||
                    current.imdbId != work.imdbId ||
                    current.series != work.series ||
                    indexIdentity != null) {
                  return;
                }
                indexIdentity = (
                  id: work.imdbId,
                  series: work.series,
                  name: name.trim(),
                  year: _metaPremiere(meta),
                );
                final joined = enriched(current);
                if (!identical(joined, current)) {
                  await searchWork(joined, verified: true, resolveName: false);
                }
              } on Exception {
                /* Other indexes are already running. */
              }
            }(),
        ],
        if (work.imdbId.isNotEmpty)
          collect(
            Uri.https(
              'torrentio.strem.fun',
              work.series
                  ? '/stream/series/${work.imdbId}:${work.season}:${work.episode}.json'
                  : '/stream/movie/${work.imdbId}.json',
            ),
            'streams',
            (row) => parseOriginalStream(
              work,
              row,
              verifiedIdentity: true,
              manifestFor: CinemaOriginalEngine.instance.cachedManifest,
              onMissingFile: (hash) {
                if (!rows.containsKey(hash)) lookup._pendingFiles.add(hash);
              },
            ),
          ),
      ]);
    }

    try {
      final knownKind =
          t.originalReference != null ||
          _seriesHint(t) ||
          cinemaVarietyCategory(t.category) ||
          RegExp(r'电影|電影|片$').hasMatch(t.category);
      final local = knownKind
          ? await _work(t, label, const [],
              allowCatalogueYear: cloudOnly && t.doubanId.isNotEmpty &&
                  RegExp(r'电影|電影|片$').hasMatch(t.category) &&
                  !_seriesHint(t) && OriginalLookup._wholeFilmLabel(label))
          : null;
      // An index can already match a provider alias while the official title
      // is still resolving. Keep listening for both on this open detail page.
      Future<List<CinemaDiscoveryTitle>> imdbTypes() async {
        final id = t.subtitleImdbId;
        if (knownKind || id.isEmpty) return const [];
        final hits = await Future.wait([
          for (final kind in ['movie', 'series'])
            () async {
              final uri = Uri.https(
                'v3-cinemeta.strem.io',
                '/meta/$kind/$id.json',
              );
              try {
                final result = await requests.putIfAbsent(
                  uri,
                  () => _get(uri).timeout(const Duration(seconds: 8)),
                );
                final meta = result is Map ? result['meta'] : null;
                if (meta is! Map ||
                    meta['type'] != kind ||
                    parseCinemaImdbId(meta['id']) != id ||
                    meta['name'] is! String) {
                  return null;
                }
                final name = (meta['name'] as String).trim();
                if (name.isEmpty || name.length > 150) return null;
                final premiere = _metaPremiere(meta);
                return CinemaDiscoveryTitle(
                  id: 'imdb:$id',
                  imdbId: id,
                  title: t.title,
                  originalTitle: name,
                  year: premiere,
                  kind: kind == 'movie' ? 'movie' : 'tv',
                  identityVerified: true,
                );
              } on Exception {
                return null;
              }
            }(),
        ]);
        return hits.nonNulls.toList();
      }

      Future<void> enrich() async {
        final name = t.doubanId.isEmpty
            ? t.title
            : cinemaRegionalTitle(t.title, t.year);
        final typed = imdbTypes();
        Future<List<CinemaDiscoveryTitle>> lookupNames() async {
          try {
            return await _readWithRetry(
              () => _lookupIdentity(
                cinemaCleanWorkTitle(name, t.year),
                subject: t,
              ),
            ).timeout(lookupBudget);
          } on Exception {
            interrupted = true;
            return const [];
          }
        }

        final names = lookupNames();
        final byId = await typed;
        if (!accepting) return;
        if (byId.length > 1) {
          interrupted = true;
          return;
        }
        Future<void> searchTyped() async {
          if (byId.isEmpty) return;
          final work = await _work(t, label, byId);
          if (work != null && resolvedWork == null) {
            await searchWork(work, verified: true, resolveName: false);
          }
        }

        final typedSearch = searchTyped();
        final supplied = await names;
        if (!accepting) return;
        if (byId.isNotEmpty &&
            supplied.any(
              (item) =>
                  item.identityVerified &&
                  item.imdbId == t.subtitleImdbId &&
                  item.kind != byId.single.kind,
            )) {
          accepting = false;
          rows.clear();
          lookup._setWork(null);
          lookup._update(null);
          interrupted = true;
          await typedSearch;
          return;
        }
        if (supplied.isEmpty) {
          if (local == null && byId.isEmpty) interrupted = true;
          await typedSearch;
          return;
        }
        final verified = await _work(t, label, [...byId, ...supplied]);
        final last = resolvedWork;
        if (verified != null &&
            (verified.key != last?.key ||
                verified.names.first != last?.names.first ||
                // A dated first season may say only "全 N 集". Reparse the
                // shared index once the catalogue confirms its exact count.
                !cloudOnly &&
                    verified.season == 1 &&
                    verified.episodeCount > 0 &&
                    verified.episodeCount != last?.episodeCount ||
                verified.imdbId != last?.imdbId)) {
          await searchWork(verified, verified: true);
        }
        await typedSearch;
      }

      await Future.wait([
        if (local != null) searchWork(local),
        enrich(),
      ]).timeout(cloudOnly && lookupBudget > const Duration(seconds: 8)
          ? const Duration(seconds: 8) : lookupBudget);
    } on Exception {
      interrupted = true;
    } finally {
      accepting = false;
      lookup.incomplete =
          interrupted ||
          lookup.matches == null && lookup.awaitingFileMetadata > 0;
      lookup._update(lookup.matches, finished: true);
    }
  }

  static Future<T> _readWithRetry<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on Exception catch (error) {
      final temporary =
          error is SocketException ||
          error is TimeoutException ||
          error is HttpException ||
          error is DioException &&
              const {
                DioExceptionType.connectionError,
                DioExceptionType.connectionTimeout,
                DioExceptionType.receiveTimeout,
                DioExceptionType.sendTimeout,
              }.contains(error.type);
      if (!temporary) rethrow;
    }
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return read();
  }

  static Future<Object?> _publicJson(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..findProxy = MacOSSystemProxy.findProxy;
    final timer = Timer(
      const Duration(seconds: 7),
      () => client.close(force: true),
    );
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(
        'Accept',
        uri.host == 'nyaa.si'
            ? 'application/rss+xml, application/xml'
            : 'application/json',
      );
      request.headers.set('User-Agent', 'NakuPlayer/Originals');
      final resp = await request.close();
      if (const {408, 502, 503, 504}.contains(resp.statusCode)) {
        throw HttpException('原画索引连接中断', uri: uri);
      }
      if (resp.statusCode != 200) return null;
      final bytes = <int>[];
      await for (final chunk in resp) {
        if (bytes.length + chunk.length > 1024 * 1024) return null;
        bytes.addAll(chunk);
      }
      final text = utf8.decode(bytes);
      if (uri.host == 'nyaa.si') return parseOriginalAnimeRss(text);
      return jsonDecode(text);
    } finally {
      timer.cancel();
      client.close(force: true);
    }
  }
}

Map<String, dynamic> parseOriginalAnimeRss(String text) {
  final root = XmlDocument.parse(text).rootElement;
  final channel = root.getElement('channel');
  if (root.name.local != 'rss' || channel == null) {
    throw const FormatException('原画索引格式无效');
  }
  const ns = 'https://nyaa.si/xmlns/nyaa';
  return {
    'torrents': [
      for (final item in channel.findElements('item').take(75))
        {
          'name': item.getElement('title')?.innerText,
          'infohash': item.getElement('infoHash', namespace: ns)?.innerText,
          'seeders': item.getElement('seeders', namespace: ns)?.innerText,
          'size_bytes': _originalRssSize(
            item.getElement('size', namespace: ns)?.innerText ?? '',
          ),
        },
    ],
  };
}

int? _originalRssSize(String text) {
  final m = RegExp(
    r'^([0-9]+(?:\.[0-9]+)?)\s*([kmgt]?)i?B$',
    caseSensitive: false,
  ).firstMatch(text.trim());
  if (m == null) return null;
  final power = ['', 'k', 'm', 'g', 't'].indexOf(m[2]!.toLowerCase());
  return (double.parse(m[1]!) * (1 << (10 * power))).round();
}

OriginalEdition? parseOriginalIndexRow(
  OriginalWork work,
  Map row, {
  required bool knaben,
}) {
  if (knaben) {
    final category = row['category']?.toString().toLowerCase() ?? '';
    if (!category.startsWith(work.series ? 'tv' : 'movies') &&
        !category.startsWith('anime')) {
      return null;
    }
  }
  return _originalEdition(
    work,
    name: row[knaben ? 'title' : 'name'],
    infoHash: row[knaben ? 'hash' : 'infohash'],
    size: _originalBytes(row[knaben ? 'bytes' : 'size_bytes']),
    seeds: row['seeders'],
    magnet: row['magnetUrl'],
  );
}

int? _originalBytes(Object? value) {
  final bytes = value is int
      ? value
      : value is String && RegExp(r'^[1-9]\d{0,15}$').hasMatch(value)
      ? int.tryParse(value)
      : null;
  return bytes != null && bytes > 0 && bytes <= 1 << 50 ? bytes : null;
}

final _streamSize = RegExp(
  r'💾\s*(\d+(?:\.\d+)?)\s*([KMGT])i?B\b',
  caseSensitive: false,
);
final _streamSeeds = RegExp(r'👤\s*(\d+)');

OriginalEdition? parseOriginalStream(
  OriginalWork work,
  Map row, {
  bool verifiedIdentity = false,
  List<OriginalFile>? Function(String hash)? manifestFor,
  void Function(String hash)? onMissingFile,
}) {
  if (['url', 'externalUrl', 'ytId'].any(row.containsKey)) return null;
  final rawHints = row['behaviorHints'];
  if (rawHints != null && rawHints is! Map) return null;
  final hints = rawHints is Map ? rawHints : const {};
  final description = row['description'] ?? row['title'];
  final details = description is String ? description : '';
  if (details.length > 4096) return null;
  final header = details.split('\n').first.trim();
  final reported = hints['filename'];
  if (reported != null && reported is! String) return null;
  var path = reported is String ? reported.trim() : '';
  int? size = _originalBytes(hints['videoSize']);
  if (verifiedIdentity) {
    final info = row['infoHash'];
    if (info is! String || !RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(info)) {
      return null;
    }
    final hash = info.toLowerCase();
    if (originalExcludedRelease(header)) {
      return null;
    }
    if (path.isEmpty) {
      path =
          [
                hints['fileName'],
                row['filename'],
                row['fileName'],
                if (originalVideoFilename(header)) header,
              ]
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .firstOrNull ??
          '';
    }
    if (path.length > 1400 ||
        originalExcludedRelease(path) ||
        !_eligibleStreamRelease(row, header, path)) {
      return null;
    }
    // Never substitute the total size of a multi-episode torrent for a file.
    size ??=
        _originalBytes(hints['fileSize']) ??
        _originalBytes(row['videoSize']) ??
        _originalBytes(row['fileSize']);
    if (path.isEmpty || (size == null && !_streamSize.hasMatch(details))) {
      final index = row['fileIdx'];
      if (index != null && (index is! int || index < 0)) return null;
      final manifest =
          manifestFor?.call(hash) ??
          _inlineFiles(row['files'] ?? hints['files']);
      if (manifest == null || manifest.isEmpty) {
        if (path.isEmpty ||
            (originalVideoFilename(path) &&
                work.matchOriginalRelease(
                      path.split('/').last,
                      verifiedIdentity: true,
                      tagged4K:
                          row['name'] is String &&
                          originalQualityLabel(row['name']),
                    ) !=
                    null)) {
          onMissingFile?.call(hash);
        }
        return null;
      }
      if (manifest.length > 400) return null;
      // A sparse record can only inherit file metadata within its own hash.
      // Apply the same work / episode / 4K checks as a complete record, then
      // confirm the *player* would select this exact file from the manifest.
      OriginalEdition? recovered;
      OriginalFile? matchedFile;
      final requested = path.replaceAll('\\', '/');
      for (final file in manifest) {
        if (file.id < 0 ||
            file.path.isEmpty ||
            file.path.length > 1400 ||
            (index != null && index != file.id) ||
            _originalBytes(file.length) == null ||
            (size != null && size != file.length)) {
          continue;
        }
        final candidate = file.path.replaceAll('\\', '/');
        if (requested.isNotEmpty &&
            requested != candidate &&
            !candidate.endsWith('/$requested')) {
          continue;
        }
        final edition = _parseOriginalFile(
          work,
          row,
          candidate,
          file.length,
          details,
          true,
        );
        if (edition == null) continue;
        if (recovered != null) return null;
        recovered = edition;
        matchedFile = file;
      }
      if (recovered == null) return null;
      final selected = originalMainFile(work, recovered, manifest);
      if (selected == null || !identical(selected, matchedFile)) return null;
      return recovered;
    }
  }
  return _parseOriginalFile(work, row, path, size, details, verifiedIdentity);
}

List<OriginalFile>? _inlineFiles(Object? raw) {
  if (raw is! List || raw.length > 400) return null;
  final result = <OriginalFile>[];
  final seen = <int>{};
  for (final item in raw) {
    if (item is! Map) return null;
    final path = item['path'] ?? item['name'];
    final length = _originalBytes(item['length'] ?? item['size']);
    final id = item['id'] ?? item['index'] ?? result.length;
    if (id is! int ||
        id < 0 ||
        !seen.add(id) ||
        length == null ||
        path is! String ||
        path.length > 1400) {
      return null;
    }
    result.add(OriginalFile(id, path, length));
  }
  return result;
}

// Provider quality, pack name and filename may each carry only one tag.
// A plain 1080p, a conflicting source or an unverified description cannot
// turn an unrelated file into a disc candidate.
bool _eligibleStreamRelease(Map row, String header, String path) {
  final label = row['name'] is String ? row['name'] as String : '';
  // A provider declaring a UHD-only stream and handing back a lower
  // release is an inconsistent row, not a second verified edition.
  if (originalQualityLabel(label) && !cinemaBluRay1080Label(label) &&
      (originalLowerResolution(header) || originalLowerResolution(path))) {
    return false;
  }
  final text = [label, header, path].join(' ');
  return !originalLowerResolution(text) || cinemaBluRay1080Label(text);
}

OriginalEdition? _parseOriginalFile(
  OriginalWork work,
  Map row,
  String path,
  int? size,
  String details,
  bool verifiedIdentity,
) {
  if (path.length > 1400 ||
      details.length > 4096 ||
      originalExcludedRelease(path) ||
      originalExcludedRelease(details.split('\n').first)) {
    return null;
  }
  final filename = path.replaceAll('\\', '/').split('/').last;
  if (!originalVideoFilename(filename)) return null;
  final header = details.split('\n').first;
  if (!_eligibleStreamRelease(row, header, path)) return null;
  final disc = cinemaBluRay1080Label(path) || verifiedIdentity &&
      cinemaBluRay1080Label([
        if (row['name'] is String) row['name'],
        header,
        path,
      ].join(' '));
  String releaseLabel(String title) {
    if (!disc || cinemaBluRay1080Label(title)) return title;
    return '${cinemaBluRayIdentity(title)} 1080p BluRay';
  }
  // An ID-scoped index may label the tier separately from the release name.
  // Stream dimensions must still be verified by the player before playback.
  final tagged4K =
      verifiedIdentity &&
      row['name'] is String &&
      originalQualityLabel(row['name'] as String) &&
      !originalLowerResolution(details.split('\n').first);
  if (size == null || size <= 0) {
    final match = _streamSize.firstMatch(details);
    if (match == null) return null;
    final amount = double.tryParse(match[1]!);
    if (amount == null || !amount.isFinite || amount <= 0 || amount > 1048576) {
      return null;
    }
    final unit = 'KMGT'.indexOf(match[2]!.toUpperCase()) + 1;
    size = (amount * (1 << (10 * unit))).round();
  }
  var release = releaseLabel(filename);
  if (!work.series &&
      verifiedIdentity &&
      (disc || !originalLowerResolution(path)) &&
      RegExp(
        r'^(?:movie|main(?:[ ._-]*feature)?|feature|video)\.(?:mkv|mp4|m4v|ts|m2ts)$',
        caseSensitive: false,
      ).hasMatch(filename)) {
    final parent = path
        .replaceAll('\\', '/')
        .split('/')
        .reversed
        .skip(1)
        .map(releaseLabel)
        .where(
          (part) =>
              work.matchOriginalRelease(
                part,
                verifiedIdentity: true,
                tagged4K: tagged4K,
              ) !=
              null,
        )
        .firstOrNull;
    if (parent != null) release = parent;
  }
  if (work.series && work.matchOriginalRelease(release, tagged4K: tagged4K) == null) {
    if (!disc && originalLowerResolution(path)) return null;
    final stem = filename.substring(0, filename.lastIndexOf('.'));
    final marker = originalEpisode(stem);
    final generic = RegExp(
      r'^(?:s\d|e(?:p(?:isode)?)?[ ._-]*\d|第|\d{1,4}(?:$|x\d))',
      caseSensitive: false,
    );
    if (marker.episode != work.episode ||
        marker.season != null && marker.season != work.season ||
        (!generic.hasMatch(stem) && work.matchOriginalRelease(releaseLabel(stem), tagged4K: true) == null)) {
      return null;
    }
    final contexts = [
      ...path.replaceAll('\\', '/').split('/').reversed.skip(1),
      details.split('\n').first,
    ];
    final parent = contexts
        .map(releaseLabel)
        .where((n) => work.matchOriginalRelease(n, tagged4K: tagged4K) != null)
        .firstOrNull;
    if (parent == null) return null;
    final candidate = OriginalEdition(
      hash: '',
      name: parent,
      size: size,
      seeds: 0,
      pack: true,
      magnet: '',
    );
    if (originalMainFile(work, candidate, [OriginalFile(0, path, size)]) ==
        null) {
      return null;
    }
    release = parent;
  }
  return _originalEdition(
    work,
    name: release,
    infoHash: row['infoHash'],
    trackerSources: row['sources'],
    subtitleHint:
        originalChineseSubtitles(path) ||
        originalChineseSubtitles(details.split('\n').first) ||
        details
            .split('\n')
            .where(
              (line) => RegExp(
                r'字幕|subtitles?\s*[:=]',
                caseSensitive: false,
              ).hasMatch(line),
            )
            .any(originalChineseSubtitles),
    size: size,
    seeds: int.tryParse(_streamSeeds.firstMatch(details)?[1] ?? ''),
    verifiedIdentity: verifiedIdentity,
    tagged4K: tagged4K,
  );
}

OriginalEdition? _originalEdition(
  OriginalWork work, {
  required Object? name,
  required Object? infoHash,
  required Object? size,
  required Object? seeds,
  Object? magnet,
  Object? trackerSources,
  bool subtitleHint = false,
  bool verifiedIdentity = false,
  bool tagged4K = false,
}) {
  final hash = infoHash is String ? infoHash.toLowerCase() : '';
  if (name is! String ||
      name.length > 1400 ||
      size is! int ||
      size <= 0 ||
      !RegExp(r'^[a-f0-9]{40}$').hasMatch(hash)) {
    return null;
  }
  final pack = work.matchOriginalRelease(
    name,
    verifiedIdentity: verifiedIdentity,
    tagged4K: tagged4K,
  );
  if (pack == null) return null;
  final raw = magnet;
  final trackers = <String>{};
  final provided = <String>[
    if (trackerSources is List)
      for (final value in trackerSources.whereType<String>().take(40))
        if (value.startsWith('tracker:') && value.length <= 512)
          value.substring(8),
  ];
  if (raw is String && raw.isNotEmpty) {
    if (raw.length > 16384) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'magnet' ||
        uri.queryParameters['xt']?.toLowerCase() != 'urn:btih:$hash') {
      return null;
    }
    provided.addAll(uri.queryParametersAll['tr'] ?? const <String>[]);
  }
  for (final v in provided) {
    final tr = Uri.tryParse(v);
    if (tr != null &&
        {'http', 'https', 'udp'}.contains(tr.scheme) &&
        tr.userInfo.isEmpty &&
        tr.query.isEmpty &&
        const {
          'tracker.opentrackr.org',
          'open.stealth.si',
          'tracker.torrent.eu.org',
          'open.demonii.com',
          'exodus.desync.com',
          'tracker.openbittorrent.com',
          'tracker.internetwarriors.net',
          'tracker.moeking.me',
          'tracker.theoks.net',
        }.contains(tr.host)) {
      trackers.add(v);
    }
  }
  trackers.addAll(const [
    'udp://tracker.opentrackr.org:1337/announce',
    'http://tracker.dler.com:6969/announce',
    'http://tracker.renfei.net:8080/announce',
    'udp://open.stealth.si:80/announce',
    'udp://tracker.torrent.eu.org:451/announce',
    'udp://open.demonii.com:1337/announce',
  ]);
  final magnetUri = Uri(
    scheme: 'magnet',
    queryParameters: {
      'xt': 'urn:btih:$hash',
      'dn': name,
      'tr': trackers.take(14).toList(),
    },
  ).toString();
  final seedCount = int.tryParse('$seeds') ?? 0;
  return OriginalEdition(
    hash: hash,
    name: name,
    size: size,
    seeds: seedCount > 0 ? seedCount : 0,
    pack: pack,
    subtitleHint: subtitleHint,
    magnet: magnetUri,
  );
}

/// The paired TV has already resolved catalogue aliases. Rebuild the magnet
/// locally with the same trusted tracker policy and episode guards.
OriginalEdition? originalPairedEdition(OriginalWork work, {
 required String name, required String infoHash, required int size, required int seeds,
}) => _originalEdition(work,name:name,infoHash:infoHash,size:size,seeds:seeds,
  verifiedIdentity:true,tagged4K:true);
