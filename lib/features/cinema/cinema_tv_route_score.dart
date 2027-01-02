import 'dart:math' as math;

import 'cinema_media_transport.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_route_probe.dart';

/// Full segments, never manifest BANDWIDTH, supply the quality estimate.
/// Only compare the same codec around the same playhead.
double _density(CinemaMediaProbeResult r, CinemaMediaProbeResult reference) {
  final scene = reference.sampledRange;
  final range = r.sampledRange;
  if (range == null ||
      scene == null ||
      r.codec != reference.codec ||
      !const {
        'H.264',
        'AVC',
        'H.265',
        'HEVC',
        'AV1',
        'VP9',
      }.contains(r.codec.toUpperCase()) ||
      r.sampleBytes <= 0 ||
      r.segmentBytes < r.sampleBytes) {
    return 0;
  }
  final seconds = range.end - range.start;
  final overlap =
      math.min(scene.end, range.end) - math.max(scene.start, range.start);
  if (!seconds.isFinite ||
      seconds < 1 ||
      !overlap.isFinite ||
      overlap < .5 * math.min(seconds, scene.end - scene.start) ||
      overlap <= 0) {
    return 0;
  }
  final rate = r.segmentBytes * 8 / seconds;
  return rate >= 100000 && rate <= 500000000 ? rate : 0;
}

typedef _Key = ({
  String source,
  String route,
  String host,
  bool? proxy,
  int revision,
});

_Key? _key(CinemaPlaybackCandidate c, CinemaMediaProbeResult sample) {
  final host = sample.segmentHost;
  if (host == null || host.isEmpty || (sample.networkRevision ?? 0) <= 0) {
    return null;
  }
  return (
    source: c.source.id,
    route: c.route.name,
    host: host.toLowerCase(),
    proxy: sample.viaProxy,
    revision: sample.networkRevision!,
  );
}

class _Experience {
  const _Experience(this.at, this.stall, this.mbps, this.stream, this.mediaBps);
  final DateTime at;
  final double stall, mbps;
  final int stream, mediaBps;
}

/// Bounded per-network memory. URL tokens, titles and playback positions
/// never leave the device or enter the store. No disk I/O on the frame path.
class CinemaTVRouteHistory {
  CinemaTVRouteHistory({DateTime Function()? now}) : _now = now ?? DateTime.now;
  static final shared = CinemaTVRouteHistory();
  final DateTime Function() _now;
  final _events = <_Key, _Experience>{};
  static const _lifetime = Duration(minutes: 45);
  int _stream(CinemaPlaybackCandidate c, CinemaMediaProbeResult s) =>
      Object.hash(c.key, c.episode.url, s.codec, s.width, s.height);

  double _weight(_Experience? e) {
    if (e == null) return 0;
    final age = _now().difference(e.at);
    return age.isNegative
        ? 0
        : 1 - (age.inMilliseconds / _lifetime.inMilliseconds).clamp(0, 1);
  }

  /// Store independent intervals, not overlapping snapshots of one stall.
  void observe(
    CinemaPlaybackCandidate c,
    CinemaMediaProbeResult sample, {
    required int playedMs,
    required int stalledMs,
    required int stalls,
    required int mediaBps,
    required double networkMbps,
  }) {
    final key = _key(c, sample);
    if (key == null ||
        !sample.exactFullHD ||
        playedMs < 0 ||
        stalledMs < 0 ||
        stalls < 0 ||
        (playedMs < 8000 && stalledMs < 500)) {
      return;
    }
    final old = _events.remove(key);
    final prior = _weight(old);
    final stall = ((stalledMs + stalls * 700) / math.max(playedMs, 10000) * 5)
        .clamp(0.0, 1.0);
    final recent = (old?.stall ?? 0) * prior;
    final penalty = stall > recent ? stall : recent * .75 + stall * .25;
    final previous = (old?.mbps ?? 0) * prior;
    final measured =
        networkMbps.isFinite && networkMbps > 0 && networkMbps <= 10000;
    final speed = !measured
        ? (prior > .5 ? old!.mbps : 0.0)
        : previous > 0
        ? .6 * networkMbps + .4 * old!.mbps
        : networkMbps;
    final stream = _stream(c, sample);
    final rate = mediaBps >= 100000 && mediaBps <= 500000000
        ? mediaBps
        : (old?.stream == stream && prior > 0 ? old!.mediaBps : 0);
    _events[key] = _Experience(_now(), penalty, speed, stream, rate);
    if (_events.length > 96) _events.remove(_events.keys.first);
  }

  double _cost(
    CinemaPlaybackCandidate c,
    CinemaMediaProbeResult r,
    CinemaMediaProbeResult first,
    double speed,
  ) {
    final e = _events[_key(c, r)];
    final weight = _weight(e);
    final observedRate = weight > 0 && e!.stream == _stream(c, r)
        ? e.mediaBps
        : 0;
    final need = math.max(observedRate, cinemaTVStartupBitrate(r));
    final raw = r.startupMbps!;
    // Avoid a one-off fast prefix outweighing repeated slow segment reads.
    final mbps = weight > 0 && e!.mbps > 0
        ? raw * (1 - .55 * weight) + math.min(raw, e.mbps) * .55 * weight
        : raw;
    final reserve = mbps / math.max(.1, (need > 0 ? need / 1e6 : 6.0) * speed);
    final risk =
        (1.65 - reserve).clamp(0.0, 1.65) * 700 +
        (e?.stall ?? 0) * weight * 1650;
    // Extra bandwidth has diminishing value beyond three times real-time.
    final margin = (reserve - 1.65).clamp(0.0, 1.35) * 38;
    final baseline = _density(first, first);
    final actual = _density(r, first);
    final quality = baseline > 0 && actual > 0 && reserve >= 1.65
        ? math.log(actual / baseline).clamp(-1.0, 1.0) * 355
        : 0.0;
    return r.routeMs.clamp(0, 3000) + risk - margin - quality;
  }

  /// Only verified sustainable Full HD reaches this stage. Same-score ties
  /// keep the fastest read, then the catalogue order.
  CinemaPlaybackCandidate? choose(
    Iterable<CinemaPlaybackCandidate> candidates,
    Map<String, CinemaMediaProbeResult> samples, {
    required bool Function(CinemaMediaProbeResult) supported,
    required double playbackRate,
  }) {
    final eligible = candidates.where((c) {
      final r = samples[c.key];
      return r != null &&
          r.exactFullHD &&
          cinemaCandidateQuality(c) >= 0 &&
          supported(r) &&
          cinemaSustainableStartup(r, playbackRate: playbackRate);
    }).toList();
    if (eligible.length < 2) return eligible.firstOrNull;
    final reference = eligible
        .map((c) => samples[c.key]!)
        .reduce(
          (a, b) =>
              a.routeMs < b.routeMs ||
                  a.routeMs == b.routeMs && a.mbps! >= b.mbps!
              ? a
              : b,
        );
    CinemaPlaybackCandidate? chosen;
    var minimum = double.infinity;
    for (final c in eligible) {
      final sample = samples[c.key]!;
      final cost = _cost(c, sample, reference, playbackRate);
      if (cost < minimum ||
          cost == minimum && sample.mbps! > samples[chosen?.key]!.mbps!) {
        minimum = cost;
        chosen = c;
      }
    }
    return chosen;
  }
}

/// Compare longer for a single sample or while the Mini has priority.
/// A completed source list always settles immediately.
Duration cinemaTVRaceAllowance({
  required Duration prefixGrace,
  required int independentHD,
  required bool waitingForMini,
}) {
  if (waitingForMini) return const Duration(milliseconds: 2200);
  if (independentHD >= 3) return prefixGrace;
  return Duration(
    milliseconds: math.max(
      prefixGrace.inMilliseconds,
      independentHD == 1 ? 690 : 350,
    ),
  );
}
