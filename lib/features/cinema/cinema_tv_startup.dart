import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_media_routing.dart';
import 'cinema_media_transport.dart';
import 'cinema_models.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_repository.dart';
import 'cinema_route_probe.dart';
import 'cinema_tv_media_policy.dart';

/// One focused history poster. No player, disk writes or history updates.
/// When the viewer presses OK, the foreground race can adopt pending reads
/// through CinemaMediaProbe.sharedResults using the exact URL, headers,
/// network and playback position.
class CinemaTVStartup {
  CinemaTVStartup({
    required this.anchor,
    required this.offset,
    required List<CinemaSource> sources,
    required List<CinemaTitle> variants,
    required CinemaRepository repository,
    CinemaMediaProbe? probe,
    CinemaMediaNetwork? network,
  }) : _sources = sources,
       _network = network ?? CinemaMediaNetwork.instance,
       _probe =
           probe ??
           CinemaMediaProbe(
             tvStartup: true,
             routingPolicy: NakuDevice.isTV
                 ? CinemaMediaRoutingPolicy.configured
                 : CinemaMediaRoutingPolicy.directOnly,
             quick: true,
             preferFullHD: true,
             allowHlsVariantFallback: true,
             cache: CinemaMediaProbe.sharedResults,
             supportsVariant: NakuDevice.isTV ? CinemaTVMediaEnvironment.instance.supportsVariant : null,
             mediaReadBudget: CinemaMediaReadBudget.androidStartup(),
           ),
       catalogue = CinemaPlaybackCatalogue(
         title: anchor.title,
         source: anchor.source,
         variants: variants,
         sources: sources,
         repository: repository,
       );

  final CinemaPlaybackCandidate anchor;
  final int offset;
  final CinemaPlaybackCatalogue catalogue;
  final List<CinemaSource> _sources;
  final CinemaMediaNetwork _network;
  final CinemaMediaProbe _probe;
  final _watch = Stopwatch();
  final _cancel = CancelToken();
  final _requests = <String>{};
  final _byRequest = <String, CinemaMediaProbeResult>{};
  int? _revision;
  Timer? _expiry;
  static const _lifetime = Duration(seconds: 12);

  Duration get elapsed => _watch.elapsed;

  Iterable<CinemaTitle> get loadedVariants sync* {
    if (!_active) return;
    for (final title in catalogue.variants) {
      if (title.key == anchor.title.key) continue;
      final detail = catalogue.loaded(title);
      if (detail != null) yield detail;
    }
  }

  static bool eligible(CinemaPlaybackCandidate anchor) =>
      anchor.source.kind == CinemaSourceKind.maccms &&
      anchor.source.enabled &&
      !anchor.title.isDirectMedia &&
      !cinemaVarietyCategory(anchor.title.category) &&
      CinemaRouteProbeBatch.isHls(anchor) &&
      !cinemaSavedAddressExpired(anchor.episode.url, DateTime.now());

  bool get _active =>
      !_cancel.isCancelled &&
      _watch.elapsed < _lifetime &&
      (_revision == null || _revision == _network.revision);

  bool matches(
    CinemaPlaybackCandidate next,
    int position,
    List<CinemaSource> sources,
  ) =>
      _active &&
      offset == position &&
      anchor.key == next.key &&
      anchor.episode.url == next.episode.url &&
      identical(next.source, anchor.source) &&
      _sources.length == sources.length &&
      _sources.asMap().entries.every((e) => identical(e.value, sources[e.key]));

  Future<void> start() async {
    if (_watch.isRunning || !eligible(anchor) || _cancel.isCancelled) return;
    _watch.start();
    _expiry = Timer(_lifetime, cancel);
    try {
      await Future.wait([
        _network.refresh(),
        if (NakuDevice.isTV) CinemaTVMediaEnvironment.instance.refresh(),
      ]);
      if (!_active || (_network.tracksAndroid && _network.revision <= 0)) return;
      _revision = _network.revision;
      final reads = <Future<void>>[];
      void schedule() {
        if (!_active || _requests.length >= 3) return;
        final matches = catalogue
            .matching(anchor)
            .where(
              (c) =>
                  (c.source.changeable || c.source.id == anchor.source.id) &&
                  eligible(c) &&
                  cinemaCandidateQuality(c) >= 0,
            );
        // Start with the actual last route, even when a catalogue puts a
        // different provider first. Select the winner by video evidence.
        for (final target in CinemaRouteProbeBatch.plan([
          anchor,
          ...matches,
        ], limit: 3)) {
          if (_requests.length >= 3) break;
          if (!_requests.add(target.identity)) continue;
          reads.add(_read(target));
        }
      }

      schedule();
      final ids = <String>{};
      final unread = catalogue.unread
          .where((title) {
            final source = catalogue.sourceFor(title);
            return source.kind == CinemaSourceKind.maccms &&
                source.changeable &&
                ids.add(source.id);
          })
          .take(3)
          .toList();
      await Future.wait(
        unread.map((title) async {
          if (!_active || _requests.length >= 3) return;
          try {
            await catalogue.load(title);
            schedule();
          } catch (_) {
            // A preview failure must not block a foreground detail retry.
          }
        }),
      );
      await Future.wait(reads);
    } catch (_) {
      // Playback has its own fresh catalogue and normal network fallback.
    }
  }

  Future<void> _read(CinemaRouteProbeTarget target) async {
    try {
      final result = await _probe.measureAt(
        target.url,
        target.headers,
        hls: true,
        cancel: _cancel,
        positionSeconds: offset,
        timeout: const Duration(seconds: 5),
      );
      if (!_active || !result.ok || result.networkRevision != _revision) return;
      _byRequest[target.identity] = result;
      final completed = await result.tvCompletion;
      if (_active &&
          completed != null &&
          completed.ok &&
          completed.networkRevision == _revision) {
        _byRequest[target.identity] = completed;
      }
    } catch (_) {
      // A cancelled speculative sample has no effect on the next viewer.
    }
  }

  /// Rebind only to candidates the live player independently matched.
  /// A lower rendition can inform fallback, never bypass the full race.
  Map<String, CinemaMediaProbeResult> measurements(
    List<CinemaPlaybackCandidate> choices,
    int position,
  ) {
    if (!_active ||
        _revision == null ||
        position != offset ||
        _byRequest.isEmpty) {
      return const {};
    }
    final ready = <String, CinemaMediaProbeResult>{};
    for (final target in CinemaRouteProbeBatch.plan(
      choices,
      limit: choices.length,
    )) {
      final result = _byRequest[target.identity];
      if (result == null ||
          !result.covers(position) ||
          cinemaSavedAddressExpired(target.url, DateTime.now())) {
        continue;
      }
      for (final c in target.candidates) {
        ready[c.key] = result;
      }
    }
    return ready;
  }

  void cancel() {
    if (_cancel.isCancelled) return;
    _expiry?.cancel();
    _cancel.cancel('海报预读结束');
    _byRequest.clear();
    // A transferred segment may still have an active playback subscriber.
    _probe.closeWhenIdle(graceful: true);
  }
}
