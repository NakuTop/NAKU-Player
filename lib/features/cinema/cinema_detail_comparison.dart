import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_player_preferences.dart';
import 'cinema_tv_response.dart';
import 'cinema_models.dart';
import 'cinema_media_identity.dart';
import 'cinema_series_episodes.dart';
import 'cinema_movie_versions.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_repository.dart';
import 'cinema_route_probe.dart';
import 'cinema_source_priority.dart';
import 'cinema_media_transport.dart';
import 'cinema_media_routing.dart';
import 'cinema_nas_media.dart';
import 'cinema_seasons.dart';
import 'cinema_variety_episode.dart';
import 'cinema_show_picker.dart' show CinemaShowGuide;
import 'cinema_tv_media_policy.dart';

/// A detail-screen session. Closing it cancels all media reads, and late
/// catalogue results cannot change a newer screen or a manual selection.
class CinemaDetailComparison extends ChangeNotifier {
  CinemaDetailComparison({
    required CinemaTitle title,
    required CinemaSource source,
    required Iterable<CinemaTitle> variants,
    required Iterable<CinemaSource> sources,
    required CinemaRepository repository,
    CinemaMediaProbe? probe,
    this.onMeasured,
    this.preferFullHD = false,
    this.fastStart = false,
    this.positionFor,
    this.mainResumeFor,
    this.initialRoute = 0,
    this.initialEpisode = 0,
    CinemaPlaybackCandidate? historyEpisode,
  }) : _anchor = historyEpisode,
       preferMainShow =
           historyEpisode == null &&
           cinemaVarietyCategory(title.category) &&
           (NakuDevice.isTV ||
               !cinemaVarietyEdition.hasMatch(title.title) ||
               cinemaVarietyEdition.stringMatch(title.title)!.contains('完整版')),
       catalogue = CinemaPlaybackCatalogue(
         title: title,
         source: source,
         variants: variants,
         sources: sources,
         repository: repository,
       ),
       _probe =
           probe ??
           CinemaMediaProbe.detail(
             tvStartup:
                 preferFullHD &&
                 fastStart &&
                 (Platform.isMacOS || cinemaAndroidMedia),
             preferFullHD: preferFullHD,
             supportsVariant: NakuDevice.isTV
                 ? CinemaTVMediaEnvironment.instance.supportsVariant
                 : null,
             routingPolicy:
                 !NakuDevice.isTV &&
                     (Platform.isMacOS || cinemaAndroidMedia) &&
                     source.id != cinemaNASSource.id
                 ? CinemaMediaRoutingPolicy.directOnly
                 : CinemaMediaRoutingPolicy.configured,
             allowHlsVariantFallback:
                 preferFullHD && (Platform.isMacOS || cinemaAndroidMedia),
           ),
       _ownsProbe = probe == null,
       _initialTitle = title;

  final void Function(CinemaSource, CinemaMediaProbeResult)? onMeasured;
  final CinemaPlaybackCatalogue catalogue;
  final CinemaMediaProbe _probe;
  final bool _ownsProbe, preferFullHD, preferMainShow, fastStart;
  static const _quickParallelism = 2;
  // A master playlist, a variant playlist and its first video sample are
  // separate requests. Give the sample time to confirm the advertised size.
  Duration get _quickTimeout => _androidRace
      ? const Duration(seconds: 5)
      : const Duration(milliseconds: 3200);
  final _quickResults = <String, CinemaMediaProbeResult>{};
  bool get _androidRace => cinemaAndroidMedia && fastStart && preferFullHD;
  static const _handoffAge = CinemaMediaProbeResult.startupLifetime;
  final _samples = <String, ({DateTime at, int position, Set<String> keys})>{};
  final _activePositions = <CinemaRouteProbeTarget, int>{};
  final int Function(CinemaPlaybackCandidate)? positionFor;
  int get _probePosition =>
      _anchor == null ? 0 : positionFor?.call(_anchor!) ?? 0;
  final CinemaTitle _initialTitle;
  final int initialRoute, initialEpisode;
  final results = <String, CinemaMediaProbeResult>{};
  final pending = <String>{};
  final _checked = <String>{};
  // Discovery can add multiple batches. Recheck a provisional result at most
  // once per media URL, including when several providers share that URL.
  final _rechecked = <String>{};
  final _retriedDetails = <String>{};
  static const _confirmationTimeout = Duration(seconds: 3);
  int _networkChecks = 0;
  bool get measuringHD => running || _androidRace && _networkChecks > 0;
  CinemaPlaybackCandidate? _anchor;
  CinemaPlaybackCandidate? _fastWinner;
  final _activeReads = <CinemaRouteProbeTarget, CancelToken>{};
  CinemaProbeHandoff? _transfer;
  CancelToken? _token;
  Completer<void>? _wake;
  bool _disposed = false, running = false, _again = false, _paused = false;
  int? _networkRevision;
  List<CinemaPlaybackCandidate> get candidates => _anchor == null
      ? const []
      : catalogue
            .matching(_anchor!)
            .where((c) => c.source.id != 'douban-discovery')
            .toList();
  bool isUltraHD(CinemaPlaybackCandidate route) {
    final result = results[route.key];
    final tier = result?.confirmedQualityTier ?? 0;
    if (tier > 0) return tier >= 2160;
    if (result?.qualityEvidence == CinemaQualityEvidence.manifest &&
        ((result?.width ?? 0) >= 3840 || (result?.height ?? 0) >= 2160)) {
      return true;
    }
    return cinemaCandidateQuality(route) >= 4;
  }

  bool get fullHDProbeComplete =>
      preferFullHD && !running && _quickResults.isNotEmpty;

  CinemaPlaybackCandidate? get streaming4K => candidates
      .where((c) => isUltraHD(c) || results[c.key]?.hasUhdVariant == true)
      .firstOrNull;

  int _hdPriority(CinemaPlaybackCandidate c) =>
      switch (cinemaCandidateQuality(c)) {
        3 => 0,
        2 || 0 => 1,
        1 => 2,
        _ => 3,
      };

  bool _autoEligible(CinemaPlaybackCandidate candidate) =>
      candidate.source.changeable ||
      candidate.source.id == _initialTitle.sourceId;

  CinemaPlaybackCandidate? get recommended {
    if (!preferFullHD) {
      return cinemaRecommendedCandidate(
        candidates.where(_autoEligible).toList(),
        sourceOrder: catalogue.sourceOrder,
        results: results,
      );
    }
    final options = candidates.where(
      (c) => _autoEligible(c) && !isUltraHD(c) && results[c.key]?.ok != false,
    );
    CinemaPlaybackCandidate? best;
    for (final c in options) {
      if (best == null || _hdPriority(c) < _hdPriority(best)) best = c;
    }
    return best;
  }

  CinemaPlaybackCandidate? get measuredRecommendation {
    final options = candidates
        .where((c) => _autoEligible(c) && (!preferFullHD || !isUltraHD(c)))
        .toList();
    if (_androidRace) return _androidMeasured(options);
    if (NakuDevice.isTV && preferFullHD) {
      return cinemaTVBestRegularCandidate(options, results);
    }
    if (fastStart || cinemaVarietyCategory(_initialTitle.category)) {
      final winner = cinemaFastestFullHD(
        options,
        results,
        supported: (r) => _supported(r) && cinemaSustainableStartup(r),
      );
      if (winner != null) return winner;
    }
    final early = options.where((c) => c.key == _fastWinner?.key).firstOrNull;
    if (early != null) return early;
    if (preferFullHD || Platform.isWindows) {
      final regular =
          (fastStart
              ? cinemaBestRegularCandidate(
                  options,
                  results: results,
                  supported: (result) =>
                      _supported(result) && cinemaSustainableStartup(result),
                )
              : null) ??
          cinemaFastestFullHD(options, results, supported: _supported) ??
          cinemaBestRegularCandidate(
            options,
            results: results,
            supported: _supported,
          );
      if (regular != null || preferFullHD) return regular;
    }
    return cinemaBestConfirmedCandidate(
      options,
      results: results,
      preferSpeed: Platform.isMacOS || Platform.isAndroid,
    );
  }

  // A source picker must describe the same edition as the play action. A
  // quicker 720p rendition is not a better version of a stable Full HD movie.
  CinemaPlaybackCandidate? _androidMeasured(
    Iterable<CinemaPlaybackCandidate> options,
  ) => cinemaAndroidRegularWinner(
    options.where((c) => !isUltraHD(c)),
    results,
    supported: _supported,
  );

  CinemaPlaybackCandidate? measuredForSource(String id) {
    final options = candidates.where((candidate) => candidate.source.id == id);
    if (NakuDevice.isTV && preferFullHD && !_androidRace) {
      return cinemaTVBestRegularCandidate(options, results);
    }
    if (_androidRace) {
      final regular = _androidMeasured(options);
      if (regular != null || NakuDevice.isTV) return regular;
    }
    return cinemaBestConfirmedCandidate(
      options,
      results: results,
      preferSpeed: Platform.isMacOS || Platform.isAndroid,
    );
  }

  bool _supported(CinemaMediaProbeResult result) =>
      !NakuDevice.isTV || CinemaTVMediaEnvironment.instance.supports(result);

  CinemaPlaybackCandidate? forVariant(CinemaTitle title) {
    final options = candidates.where((c) => c.title.key == title.key);
    if (NakuDevice.isTV && preferFullHD && !_androidRace) {
      final best = cinemaTVBestRegularCandidate(options, results);
      if (best != null) return best;
    }
    if (_androidRace) {
      final regular = _androidMeasured(options);
      if (regular != null || NakuDevice.isTV) return regular;
    }
    return cinemaBestConfirmedCandidate(
          options,
          results: results,
          preferSpeed: Platform.isMacOS || Platform.isAndroid,
        ) ??
        options.where((c) => results.containsKey(c.key)).firstOrNull ??
        cinemaRecommendedCandidate(options, sourceOrder: catalogue.sourceOrder);
  }

  List<CinemaTitle> _episodeTitles = const [];
  List<CinemaPlaybackCandidate> _episodes = const [];
  static final _series = RegExp(r'剧|劇|动漫|動畫|动画|番剧|综艺|綜藝');
  static final _film = RegExp(r'电影|電影|片$');

  /// The visible episode list belongs to the work, even if its fastest source
  /// only carries a few episodes. Picking an episode never pins its provider.
  List<CinemaPlaybackCandidate> episodeChoices({
    CinemaPlaybackCandidate? original,
  }) {
    final titles = [
      for (final v in catalogue.variants)
        if (v.sourceId != 'douban-discovery') ?catalogue.loaded(v),
      if (original != null && original.source.id == 'douban-discovery')
        original.title,
    ];
    if (listEquals(titles, _episodeTitles)) return _episodes;
    _episodeTitles = titles;
    final expectedSeason = cinemaPlaybackSeason(
      catalogue.loaded(_initialTitle) ?? _initialTitle,
    );
    final numbered = <(int, int, String), CinemaPlaybackCandidate>{};
    final named = <String, CinemaPlaybackCandidate>{};
    for (final title in titles) {
      final film = _film.hasMatch(title.category);
      final series =
          cinemaPlaybackSeason(title) != null ||
          cinemaVarietyCategory(title.category) ||
          !film && _series.hasMatch(title.category);
      final source = title.sourceId == 'douban-discovery'
          ? original!.source
          : catalogue.sourceFor(title);
      for (var r = 0; r < title.routes.length; r++) {
        if (cinemaHasMovieVersions(title, r)) continue;
        final items = title.routes[r].episodes;
        for (var e = 0; e < items.length; e++) {
          final label = items[e].name.trim();
          final coordinate = cinemaPlaybackEpisodeCoordinate(title, items[e]);
          final s = coordinate.season ?? expectedSeason ?? 1;
          if (label.isEmpty || expectedSeason != null && s != expectedSeason) {
            continue;
          }
          final part = cinemaPlaybackEpisodePart(label);
          final number = coordinate.episode;
          CinemaPlaybackCandidate candidate() => CinemaPlaybackCandidate(
            title: title,
            source: source,
            routeIndex: r,
            episodeIndex: e,
          );
          if (number != null &&
              number > 0 &&
              (!film || series || int.tryParse(label) == null)) {
            numbered.putIfAbsent((s, number, part), candidate);
          } else if (part.isNotEmpty ||
              series &&
                  items.length > 1 &&
                  cinemaVersionQuality(label) == 0 &&
                  !const {'正片', '播放'}.contains(label)) {
            named.putIfAbsent(
              '$s/${cinemaIdentityTypography(label).toLowerCase()}',
              candidate,
            );
          }
        }
      }
    }
    final order = numbered.keys.toList()
      ..sort((a, b) {
        final seasons = a.$1.compareTo(b.$1);
        if (seasons != 0) return seasons;
        final episodes = a.$2.compareTo(b.$2);
        return episodes == 0 ? a.$3.compareTo(b.$3) : episodes;
      });
    _episodes = [for (final key in order) numbered[key]!, ...named.values];
    return _episodes;
  }

  bool _hasPlayableRoute(CinemaTitle title) =>
      title.routes.any((route) => route.episodes.isNotEmpty);

  Future<CinemaTitle> load(CinemaTitle title, {bool retry = false}) {
    final cached = catalogue.loaded(title);
    if (retry && cached != null && !_hasPlayableRoute(cached)) {
      return catalogue.refresh(title);
    }
    return catalogue.load(title, retry: retry);
  }

  void addVariants(Iterable<CinemaTitle> values) {
    if (_disposed) return;
    catalogue.addVariants(values);
    unawaited(start());
  }

  Future<void> start({
    bool refresh = false,
    bool forceNetworkRefresh = false,
  }) async {
    if (_disposed) return;
    if (refresh) _paused = false;
    if (_paused) return;
    // TV uses the configured route, but its throughput history and probe
    // cache still belong to a single network (Wi-Fi/Ethernet/VPN).
    if (_probe.routingPolicy == CinemaMediaRoutingPolicy.directOnly ||
        (NakuDevice.isTV &&
            _ownsProbe &&
            preferFullHD &&
            catalogue.variants.any(
              (title) => title.sourceId != cinemaNASSource.id,
            ))) {
      final network = CinemaMediaNetwork.instance;
      _networkChecks++;
      try {
        await network.refresh(force: forceNetworkRefresh);
      } finally {
        _networkChecks--;
      }
      if (_disposed || _paused) return;
      if (_networkRevision != null && _networkRevision != network.revision) {
        if (running) {
          _resumeAfterCancellation = true;
          _token?.cancel('网络已切换');
        }
        catalogue.retryFailedDetails();
        refresh = true;
      }
      _networkRevision = network.revision;
    }
    if (refresh) {
      _probe.invalidate();
      results.clear();
      _checked.clear();
      _rechecked.clear();
      _retriedDetails.clear();
      _quickResults.clear();
      _samples.clear();
      _fastWinner = null;
    }
    if (running) {
      _again = true;
      if (_wake?.isCompleted == false) _wake!.complete();
      return;
    }
    running = true;
    final token = _token = CancelToken();
    final media = CancelToken();
    final inFlight = <CinemaRouteProbeTarget, CancelToken>{};
    // Limit simultaneous manifest checks on low-memory TVs. Video reads
    // still share the device's smaller startup budget across all sources.
    final raceSlots = _androidRace
        ? (NakuDevice.isTV ? 12 : 16)
        : NakuDevice.isTV
        ? 3
        : Platform.isAndroid
        ? 4
        : 6;
    Timer? reserveExpiry, siblingHedge;
    var allowSiblings = false;
    unawaited(token.whenCancel.then((_) => media.cancel()));
    final race = fastStart && preferFullHD && (!refresh || _androidRace);
    bool current() => !_disposed && !_paused && !token.isCancelled;
    final tasks = <Future<void>>{};
    final requested = <String>{};
    final queued = <CinemaRouteProbeTarget>[];
    final targets = <String, CinemaRouteProbeTarget>{};
    CinemaMediaProbe? confirmationProbe;
    final completed = preferFullHD
        ? _quickResults
        : <String, CinemaMediaProbeResult>{};
    var loading = 0, measuring = 0;
    final measuringSources = <String, int>{};
    final readingSources = <String>{};
    void wake() {
      if (_wake?.isCompleted == false) _wake!.complete();
    }

    void launch(Future<void> Function() operation) {
      late Future<void> task;
      task = Future<void>.sync(operation).whenComplete(() {
        tasks.remove(task);
        wake();
      });
      tasks.add(task);
    }

    // One preferred edition from each source gets a turn before extra versions
    // of the same source.
    Iterable<CinemaPlaybackCandidate> fairCandidates() sync* {
      final groups = <String, List<CinemaPlaybackCandidate>>{};
      for (final candidate in candidates) {
        // "4K" in a catalogue is often the name of a multivariant HLS
        // master. The full-HD probe reads only its ordinary renditions.
        final inspectMaster =
            fastStart &&
            CinemaRouteProbeBatch.isHls(candidate) &&
            !results.containsKey(candidate.key);
        if (preferFullHD &&
            (isUltraHD(candidate) && !inspectMaster ||
                cinemaCandidateQuality(candidate) < 0)) {
          continue;
        }
        groups.putIfAbsent(candidate.title.key, () => []).add(candidate);
      }
      for (final group in groups.values) {
        group.sort(
          (a, b) => preferFullHD
              ? _hdPriority(a).compareTo(_hdPriority(b))
              : cinemaCandidateQuality(b).compareTo(cinemaCandidateQuality(a)),
        );
      }
      for (var round = 0; groups.values.any((g) => g.length > round); round++) {
        if (preferFullHD &&
            !_androidRace &&
            round > 0 &&
            catalogue.unread.isNotEmpty) {
          break;
        }
        final row = groups.values
            .where((g) => round < g.length)
            .map((g) => g[round]);
        if (preferFullHD) {
          final ordered =
              NakuDevice.isTV &&
                  _ownsProbe &&
                  race &&
                  !CinemaPlayerPreferences.read().privateMode
              ? CinemaTVRouteExperience.shared.schedule(
                  row,
                  _networkRevision,
                  (c) => c.source.id,
                )
              : row;
          final roundCandidates = ordered.indexed.toList()
            ..sort((a, b) {
              final order = _hdPriority(a.$2).compareTo(_hdPriority(b.$2));
              return order == 0 ? a.$1.compareTo(b.$1) : order;
            });
          yield* roundCandidates.map((entry) => entry.$2);
        } else {
          yield* row;
        }
      }
    }

    try {
      while (current()) {
        _wake = Completer<void>();
        _again = false;
        for (final title in catalogue.variants) {
          if (requested.contains(title.key)) continue;
          final cached = catalogue.loaded(title);
          if (cached != null && (!refresh || _hasPlayableRoute(cached))) {
            requested.add(title.key);
            continue;
          }
          if (race ? readingSources.contains(title.sourceId) : loading >= 3) {
            continue;
          }
          requested.add(title.key);
          readingSources.add(title.sourceId);
          loading++;
          launch(() async {
            try {
              await load(title, retry: refresh);
            } catch (_) {
              // A slow or failed catalogue must not hold up the other sources.
            } finally {
              loading--;
              readingSources.remove(title.sourceId);
            }
          });
        }
        // A slower catalogue can add an earlier broadcast. Keep the same
        // guide order as the picker, never the response or upload order.
        final previous = preferMainShow ? null : _anchor;
        _anchor =
            (previous == null ? null : catalogue.rebased(previous)) ??
            (previous != null && cinemaVarietyCategory(previous.title.category)
                ? previous
                : null) ??
            _initialCandidate();
        if (_fastWinner != null &&
            !candidates.any((c) => c.key == _fastWinner?.key)) {
          _fastWinner = null;
        }
        final additions = race && _fastWinner != null
            ? const <CinemaRouteProbeTarget>[]
            : CinemaRouteProbeBatch.plan(
                fairCandidates().where((c) => !_checked.contains(c.key)),
                limit: candidates.length,
              );
        for (final next in additions) {
          final existing = targets[next.identity];
          final target = existing ?? next;
          if (existing == null && !completed.containsKey(next.identity)) {
            final sourceIds = next.candidates.map((c) => c.source.id).toSet();
            if (race) {
              // Manifests fan out independently. The media budget separately
              // bounds large video reads so a slow route cannot lock the list.
              if (measuring + queued.length >= raceSlots) continue;
              // Give each provider a head start. After that, use all free
              // manifest slots: a provider may expose many independent CDNs.
              if (!allowSiblings &&
                  sourceIds.any((id) => (measuringSources[id] ?? 0) > 0)) {
                if (_androidRace) {
                  siblingHedge ??= Timer(const Duration(milliseconds: 160), () {
                    allowSiblings = true;
                    wake();
                  });
                }
                continue;
              }
            } else if (preferFullHD &&
                measuring + queued.length >= _quickParallelism) {
              continue;
            }
            for (final id in sourceIds) {
              measuringSources[id] = (measuringSources[id] ?? 0) + 1;
            }
            targets[next.identity] = next;
            queued.add(next);
          } else if (existing != null) {
            existing.candidates.addAll(next.candidates);
          }
          for (final c in next.candidates) {
            _checked.add(c.key);
            final result = completed[target.identity];
            if (result != null) {
              results[c.key] = result;
            } else {
              pending.add(c.key);
            }
          }
        }
        // Never let an early low-resolution fallback freeze a short read or a
        // temporary failure in _checked. Finish primary discovery first, then
        // spend one bounded pass on ambiguous candidates of this episode only.
        if (_androidRace && tasks.isEmpty && queued.isEmpty && !_again) {
          final winner = measuredRecommendation;
          final best = winner == null ? null : results[winner.key];
          if (best != null &&
              best.confirmedQualityTier > 0 &&
              (!best.exactFullHD || !cinemaSustainableStartup(best))) {
            for (final title in catalogue.variants) {
              final loaded = catalogue.loaded(title);
              if (catalogue.sourceFor(title).kind != CinemaSourceKind.maccms ||
                  !(catalogue.errors.containsKey(title.key) ||
                      loaded != null && !_hasPlayableRoute(loaded)) ||
                  !_retriedDetails.add(title.key)) {
                continue;
              }
              launch(() async {
                // A transient detail error suppresses all routes for that
                // source. Late success still joins the race on this page.
                var late = false;
                final read = load(title, retry: true).then<void>((_) {
                  if (late && !_paused && !_disposed) unawaited(start());
                }, onError: (Object _) {});
                await read.timeout(_confirmationTimeout, onTimeout: () {
                  late = true;
                });
              });
            }
            for (final target in CinemaRouteProbeBatch.plan(
              fairCandidates().where(_autoEligible),
              limit: candidates.length,
            )) {
              final key = target.identity;
              final previous = completed[key];
              if (previous == null ||
                  !cinemaAndroidNeedsConfirmation(previous, playbackRate: 1) ||
                  !_rechecked.add(key)) {
                continue;
              }
              targets[key] = target;
              queued.add(target);
              pending.addAll(target.candidates.map((c) => c.key));
              for (final id in target.candidates.map((c) => c.source.id).toSet()) {
                measuringSources[id] = (measuringSources[id] ?? 0) + 1;
              }
              if (queued.length >= raceSlots) break;
            }
          }
        }
        final position = queued.isEmpty ? 0 : _probePosition;
        while (measuring < (race ? raceSlots : 3) &&
            queued.isNotEmpty &&
            current() &&
            !media.isCancelled) {
          final target = queued.removeAt(0);
          final sourceIds = target.candidates.map((c) => c.source.id).toSet();
          final attempt = CancelToken();
          _activeReads[target] = attempt;
          if (_androidRace) _activePositions[target] = position;
          unawaited(
            media.whenCancel.then((_) {
              if (_transfer?.owns(target) != true) attempt.cancel();
            }),
          );
          inFlight[target] = attempt;
          measuring++;
          final previous = completed[target.identity];
          launch(() async {
            void record(CinemaMediaProbeResult result) {
              // Keep a usable regular route if the refreshed playlist only
              // returned UHD (separate playback mode) or an unsupported codec.
              if (previous != null &&
                  previous.ok &&
                  previous.confirmedQualityTier > 0 &&
                  (!result.ok ||
                      !_supported(result) ||
                      result.confirmedQualityTier >= 2160 ||
                      result.confirmedQualityTier < previous.confirmedQualityTier)) {
                result = previous;
              }
              _transfer?.complete(target, result);
              if (!current() || attempt.isCancelled || media.isCancelled) {
                return;
              }
              completed[target.identity] = result;
              if (_androidRace &&
                  !identical(result, previous) &&
                  result.ok &&
                  result.confirmedQualityTier > 0) {
                _samples[target.identity] = (
                  at: result.sampledAt ?? DateTime.now(),
                  position: position,
                  keys: target.candidates.map((c) => c.key).toSet(),
                );
              }
              final sources = {
                for (final c in target.candidates) c.source.id: c.source,
              };
              for (final source in sources.values) {
                onMeasured?.call(source, result);
              }
              for (final c in target.candidates) {
                results[c.key] = result;
                pending.remove(c.key);
              }
              // On Android the first good stream is immediately actionable,
              // but keep other samples eligible until the user navigates.
              if (race &&
                  !_androidRace &&
                  _fastWinner == null &&
                  result.matchesFullHD &&
                  candidates.any(
                    (c) => target.candidates.any((t) => t.key == c.key),
                  ) &&
                  _supported(result) &&
                  cinemaSustainableStartup(result)) {
                _fastWinner = target.candidates.first;
                // The winner is immediately actionable. Let one active
                // alternate CDN finish sampling without delaying playback.
                final others = inFlight.entries
                    .where((e) => !identical(e.key, target))
                    .toList();
                final winnerHost = Uri.tryParse(target.url)?.host;
                final reserve =
                    others
                        .where(
                          (e) =>
                              Uri.tryParse(e.key.url)?.host != winnerHost,
                        )
                        .firstOrNull ??
                    others.firstOrNull;
                for (final entry in others) {
                  if (!identical(entry.value, reserve?.value)) {
                    entry.value.cancel();
                  }
                }
                queued.clear();
                if (reserve != null) {
                  reserveExpiry = Timer(
                    const Duration(milliseconds: 700),
                    () => reserve.value.cancel(),
                  );
                }
              }
              // The scheduler publishes the new recommendation with the
              // next batch below. Avoid rebuilding the detail page twice
              // for each response when many providers finish together.
              if (!_androidRace) notifyListeners();
            }

            try {
              // Re-read the master or truncated header with a fresh sample
              // cache. Keep the existing connection pool and media budget.
              final verification = previous != null && _androidRace;
              final timeout = verification ? _confirmationTimeout : _quickTimeout;
              final probe = verification && _ownsProbe
                  ? confirmationProbe ??= CinemaMediaProbe(
                      transport: _probe.transport,
                      mediaReadBudget: _probe.mediaReadBudget,
                      routingPolicy: _probe.routingPolicy,
                      supportsVariant: _probe.supportsVariant,
                      preferFullHD: true,
                      allowHlsVariantFallback: true,
                    )
                  : _probe;
              CinemaMediaProbeResult? shortHD;
              await CinemaRouteProbeBatch(probe).run(
                [target],
                cancel: attempt,
                positionSeconds: position,
                // Let the probe return a confirmed fallback on its own
                // deadline before the batch cancels the subscriber.
                budget: _androidRace
                    ? timeout + const Duration(milliseconds: 150)
                    : preferFullHD
                    ? timeout
                    : const Duration(seconds: 10),
                probeTimeout: preferFullHD
                    ? timeout
                    : const Duration(seconds: 9),
                onResult: (_, result) {
                  if (_androidRace && result.exactFullHD &&
                      result.tvCompletion != null &&
                      !cinemaSustainableStartup(result)) {
                    shortHD = result;
                  } else {
                    record(result);
                  }
                },
              );
              // The donated segment is already being finished on this socket.
              // Consume its speed now, without waiting for slower catalogues.
              if (shortHD case final sample?) {
                _rechecked.add(target.identity);
                final full = await Future.any<CinemaMediaProbeResult?>([
                  sample.tvCompletion!,
                  attempt.whenCancel.then((_) => null),
                ]).timeout(_confirmationTimeout, onTimeout: () => null);
                record(full ?? sample);
              }
              if (current() &&
                  !media.isCancelled &&
                  !attempt.isCancelled &&
                  !completed.containsKey(target.identity)) {
                final result = CinemaMediaProbeResult(
                  ok: false,
                  elapsedMs: preferFullHD
                      ? _quickTimeout.inMilliseconds
                      : 10000,
                  reason: '连接超时',
                );
                completed[target.identity] = result;
                for (final c in target.candidates) {
                  results[c.key] = result;
                  pending.remove(c.key);
                }
              }
            } finally {
              if (previous != null && current()) {
                pending.removeAll(target.candidates.map((c) => c.key));
              }
              _transfer?.complete(target, null);
              _activeReads.remove(target);
              _activePositions.remove(target);
              inFlight.remove(target);
              measuring--;
              for (final id in sourceIds) {
                final left = measuringSources[id]! - 1;
                if (left == 0) {
                  measuringSources.remove(id);
                } else {
                  measuringSources[id] = left;
                }
              }
            }
          });
        }
        notifyListeners();
        if (tasks.isEmpty && !_again) break;
        await Future.any([_wake!.future, token.whenCancel.then((_) {})]);
      }
    } finally {
      siblingHedge?.cancel();
      reserveExpiry?.cancel();
      token.cancel();
      running = false;
      if (identical(_token, token)) _token = null;
      _wake = null;
      // Only navigation cancellation leaves routes unchecked.
      _checked.removeAll(pending);
      if (!_disposed) {
        pending.clear();
        notifyListeners();
        if (_resumeAfterCancellation && !_paused) {
          _resumeAfterCancellation = false;
          unawaited(start());
        }
      }
    }
  }

  final _openingGuide = CinemaShowGuide();
  final CinemaPlaybackCandidate? Function(CinemaTitle)? mainResumeFor;
  CinemaPlaybackCandidate? _mainResume;
  CinemaPlaybackCandidate? get mainResume => _mainResume;
  Object? _lastGuide;

  CinemaPlaybackCandidate? _initialCandidate() {
    if (preferMainShow) {
      final loaded = [
        for (final v in catalogue.variants)
          if (v.sourceId != 'douban-discovery')
            if (catalogue.loaded(v) case final t?
                when cinemaVarietyCategory(t.category))
              t,
      ];
      final rows = _openingGuide.build(
        loaded,
        catalogue.sourceFor,
        classify: false,
      );
      if (!identical(_lastGuide, rows)) {
        _lastGuide = rows;
        _mainResume = null;
        if (mainResumeFor != null) {
          for (final title in loaded) {
            final previous = mainResumeFor!(title);
            if (previous != null &&
                rows.any(
                  (r) =>
                      r.info.section == CinemaShowSection.main &&
                      r.contains(previous),
                )) {
              _mainResume = previous;
              break;
            }
          }
        }
      }
      return _mainResume ??
          rows
              .where((row) => row.info.section == CinemaShowSection.main)
              .firstOrNull
              ?.candidate;
    }
    for (final variant in [
      _initialTitle,
      ...catalogue.variants.where((v) => v.key != _initialTitle.key),
    ]) {
      final title = catalogue.loaded(variant);
      if (title == null || title.routes.isEmpty) continue;
      final route =
          initialRoute < title.routes.length &&
              title.routes[initialRoute].episodes.isNotEmpty
          ? initialRoute
          : cinemaPreferredRoute(title);
      if (route < 0) continue;
      final episode = initialEpisode.clamp(
        0,
        title.routes[route].episodes.length - 1,
      );
      return CinemaPlaybackCandidate(
        title: title,
        source: catalogue.sourceFor(title),
        routeIndex: route,
        episodeIndex: episode,
      );
    }
    return null;
  }

  bool _resumeAfterCancellation = false;

  void resume() {
    _paused = false;
    if (running && _token?.isCancelled == true) {
      _resumeAfterCancellation = true;
    } else {
      unawaited(start());
    }
  }

  void pause() {
    _resumeAfterCancellation = false;
    _paused = true;
    _token?.cancel('离开详情对比');
  }

  CinemaMediaProbeResult? _freshSample(
    CinemaRouteProbeTarget target,
    int position,
  ) {
    final key = target.identity;
    // Reuse a live confirmation instead of reporting its provisional sample.
    if (_rechecked.contains(key) &&
        _activeReads.keys.any((read) => read.identity == key)) {
      return null;
    }
    final stamp = _samples[key];
    if (stamp == null ||
        target.hls && stamp.position != position ||
        !target.candidates.any((c) => stamp.keys.contains(c.key))) {
      return null;
    }
    final now = DateTime.now();
    if (now.isBefore(stamp.at) ||
        now.difference(stamp.at) >= _handoffAge ||
        cinemaSavedAddressExpired(target.url, now)) {
      return null;
    }
    final result = _quickResults[key];
    if (result == null ||
        !_supported(result) ||
        result.networkRevision != null &&
            result.networkRevision != CinemaMediaNetwork.instance.revision) {
      return null;
    }
    return result;
  }

  CinemaMediaProbeResult? playbackSample(CinemaPlaybackCandidate candidate) {
    if (!_androidRace) return results[candidate.key];
    final target = CinemaRouteProbeBatch.plan([candidate]).firstOrNull;
    return target == null ? null : _freshSample(target, _probePosition);
  }

  CinemaProbeHandoff? handoff() {
    if (_disposed || _paused) return null;
    final position = _probePosition;
    final completed = <CinemaRouteProbeTarget, CinemaMediaProbeResult>{};
    var active = _activeReads;
    if (_androidRace) {
      final current = candidates;
      final targets = CinemaRouteProbeBatch.plan(
        current,
        limit: current.length,
      );
      for (final target in targets) {
        final sample = _freshSample(target, position);
        if (sample != null) completed[target] = sample;
      }
      final finished = completed.keys.map((t) => t.identity).toSet();
      final currentKeys = current.map((c) => c.key).toSet();
      active = {
        for (final entry in _activeReads.entries)
          if (!finished.contains(entry.key.identity) &&
              (!entry.key.hls || _activePositions[entry.key] == position) &&
              entry.key.candidates.any((c) => currentKeys.contains(c.key)))
            entry.key: entry.value,
      };
    }
    if (active.isEmpty && completed.isEmpty) {
      pause();
      return null;
    }
    final transfer = _transfer = CinemaProbeHandoff(
      active,
      positionSeconds: position,
      completed: completed,
    );
    pause();
    return transfer;
  }

  @override
  void dispose() {
    _disposed = true;
    pause();
    if (_ownsProbe) {
      final transfer = _transfer;
      void close() => _probe.closeWhenIdle(graceful: _probe.tvStartup);
      if (transfer == null) {
        close();
      } else {
        unawaited(transfer.drained.whenComplete(close));
      }
    }
    super.dispose();
  }
}
