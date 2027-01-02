import 'cinema_media_transport.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_route_probe.dart';

int _quality(
  CinemaPlaybackCandidate candidate,
  CinemaMediaProbeResult? result,
) {
  if (cinemaCandidateQuality(candidate) < 0) {
    return cinemaCandidateQuality(candidate);
  }
  if ((result?.height ?? 0) > 0) return result!.height!;
  return switch (cinemaCandidateQuality(candidate)) {
    5 => 4320,
    4 => 2160,
    3 => 1080,
    2 => 720,
    1 => 480,
    final value => value,
  };
}

/// Source order, then resolution, then speed. Labels are only a fallback when
/// the actual video dimensions are not yet available.
CinemaPlaybackCandidate? cinemaRecommendedCandidate(
  Iterable<CinemaPlaybackCandidate> candidates, {
  required Iterable<String> sourceOrder,
  Map<String, CinemaMediaProbeResult> results = const {},
  bool Function(CinemaMediaProbeResult)? supported,
}) {
  final priority = {
    for (final entry in sourceOrder.toList().indexed) entry.$2: entry.$1,
  };
  final available =
      candidates
          .where((c) {
            final result = results[c.key];
            return result == null ||
                result.ok && (supported?.call(result) ?? true);
          })
          .toList()
          .indexed
          .toList()
        ..sort((a, b) {
          final source = (priority[a.$2.source.id] ?? priority.length)
              .compareTo(priority[b.$2.source.id] ?? priority.length);
          if (source != 0) return source;
          final ar = results[a.$2.key], br = results[b.$2.key];
          final quality = _quality(b.$2, br).compareTo(_quality(a.$2, ar));
          if (quality != 0) return quality;
          final speed = (br?.mbps ?? 0).compareTo(ar?.mbps ?? 0);
          if (speed != 0) return speed;
          final latency = (ar?.firstByteMs ?? 1000000).compareTo(
            br?.firstByteMs ?? 1000000,
          );
          return latency != 0 ? latency : a.$1.compareTo(b.$1);
        });
  return available.firstOrNull?.$2;
}

CinemaRouteMeasurement? cinemaBestSourcePriorityRoute(
  Iterable<CinemaRouteMeasurement> measurements, {
  required Iterable<String> sourceOrder,
  bool Function(CinemaMediaProbeResult)? supported,
}) {
  final usable = measurements.where((m) => m.usable).toList();
  final best = cinemaRecommendedCandidate(
    usable.map((m) => m.candidate),
    sourceOrder: sourceOrder,
    results: {for (final m in usable) m.candidate.key: m.result},
    supported: supported,
  );
  return usable.where((m) => m.candidate.key == best?.key).firstOrNull;
}

CinemaPlaybackCandidate? cinemaFastestFullHD(
  Iterable<CinemaPlaybackCandidate> candidates,
  Map<String, CinemaMediaProbeResult> results, {
  required bool Function(CinemaMediaProbeResult) supported,
  double playbackRate = 1,
}) {
  final contenders = <CinemaPlaybackCandidate>[];
  CinemaPlaybackCandidate? best;
  var stable = false;
  for (final c in candidates) {
    final r = results[c.key];
    if (r == null ||
        !r.ok ||
        !r.matchesFullHD ||
        !supported(r) ||
        cinemaCandidateQuality(c) < 0) {
      continue;
    }
    final prev = best == null ? null : results[best.key];
    final sustainable = cinemaSustainableStartup(r, playbackRate: playbackRate);
    if (sustainable) contenders.add(c);
    if (prev == null ||
        sustainable && !stable ||
        sustainable == stable &&
            (r.routeMs < prev.routeMs ||
                r.routeMs == prev.routeMs &&
                    (r.mbps ?? 0) > (prev.mbps ?? 0))) {
      best = c;
      stable = sustainable;
    }
  }
  // Do not delay startup for this tie-break. Compare actual segment density
  // only within one codec and the same scene, never download Mbps or a
  // playlist label. Anchor all margins to the fastest stable route.
  if (best == null || contenders.length < 2) return best;
  final first = results[best.key]!;
  final scene = first.sampledRange;
  if (scene == null || !const {'H.264', 'HEVC', 'AV1'}.contains(first.codec)) {
    return best;
  }
  double density(CinemaMediaProbeResult r) {
    final range = r.sampledRange;
    if (range == null ||
        r.codec != first.codec ||
        r.routeMs > first.routeMs + 80 ||
        r.sampleBytes <= 0 ||
        r.segmentBytes < r.sampleBytes ||
        (scene.start - range.start).abs() > .25 ||
        (scene.end - range.end).abs() > .25)
      return 0;
    final duration = range.end - range.start;
    if (!duration.isFinite || duration < 1) return 0;
    final bps = 8 * r.segmentBytes / duration;
    if (bps < 100000 ||
        bps > 500000000 ||
        (r.startupMbps ?? 0) * 1000000 <
            cinemaTVStartupBitrate(r) * 1.6 * playbackRate)
      return 0;
    return bps;
  }

  final baseline = density(first);
  if (baseline == 0) return best;
  var highest = baseline;
  for (final candidate in contenders) {
    final sample = results[candidate.key]!;
    final rate = density(sample);
    if (rate >= baseline * 1.3 &&
        (rate > highest ||
            rate == highest && sample.routeMs < results[best!.key]!.routeMs)) {
      best = candidate;
      highest = rate;
    }
  }
  return best;
}

/// The detail card, foreground race and in-player comparison use one
/// ordering. An exact raster with insufficient bandwidth cannot beat a
/// lower resolution that can actually sustain the selected playback rate.
CinemaPlaybackCandidate? cinemaAndroidRegularWinner(
  Iterable<CinemaPlaybackCandidate> candidates,
  Map<String, CinemaMediaProbeResult> results, {
  required bool Function(CinemaMediaProbeResult) supported,
  double playbackRate = 1,
  bool fullHDOnly = false,
}) {
  final options = candidates.where((c) {
    final r = results[c.key];
    return r != null &&
        r.ok &&
        r.confirmedQualityTier < 2160 &&
        cinemaCandidateQuality(c) >= 0 &&
        supported(r);
  }).toList();
  bool stable(CinemaMediaProbeResult r) =>
      cinemaSustainableStartup(r, playbackRate: playbackRate);
  final exact = cinemaFastestFullHD(
    options,
    results,
    supported: stable,
    playbackRate: playbackRate,
  );
  if (exact != null) return exact;
  final measured = options.where(
    (c) => results[c.key]!.confirmedQualityTier > 0,
  );
  if (!fullHDOnly) {
    final fallback = cinemaBestRegularCandidate(
      measured,
      results: results,
      supported: stable,
    );
    if (fallback != null) return fallback;
  }
  final provisional = cinemaFastestFullHD(
    options,
    results,
    supported: (_) => true,
    playbackRate: playbackRate,
  );
  if (fullHDOnly || provisional != null) return provisional;
  return cinemaBestRegularCandidate(measured, results: results) ??
      cinemaBestRegularCandidate(
        options,
        results: results,
        supported: stable,
      ) ??
      cinemaBestRegularCandidate(options, results: results);
}

/// Only wait for a close challenger when there is pending work. A slow
/// discovery tail must not consume the entire connection deadline.
Duration cinemaAndroidComparisonGrace(
  CinemaMediaProbeResult leader, {
  double playbackRate = 1,
}) {
  final window = cinemaFullHDComparisonWindow(
    leader,
    playbackRate: playbackRate,
  );
  if (window == Duration.zero) return const Duration(milliseconds: 85);
  return Duration(milliseconds: (leader.routeMs ~/ 2).clamp(135, 260));
}

/// Select a regular stream by the measured video first. A master-playlist label
/// or a fast first byte cannot promote a lower resolution to full HD.
CinemaPlaybackCandidate? cinemaBestRegularCandidate(
  Iterable<CinemaPlaybackCandidate> candidates, {
  required Map<String, CinemaMediaProbeResult> results,
  bool Function(CinemaMediaProbeResult)? supported,
}) {
  double speed(CinemaMediaProbeResult result) {
    final value = result.mbps;
    return value != null && value.isFinite && value > 0 ? value : 0;
  }

  CinemaPlaybackCandidate? best;
  CinemaMediaProbeResult? fastest;
  for (final candidate in candidates) {
    final result = results[candidate.key];
    if (result == null ||
        !result.ok ||
        result.confirmedQualityTier >= 2160 ||
        !(supported?.call(result) ?? true)) {
      continue;
    }
    if (fastest != null) {
      final path = _mediaPathPriority(
        result,
      ).compareTo(_mediaPathPriority(fastest));
      final quality = result.confirmedQualityTier.compareTo(
        fastest.confirmedQualityTier,
      );
      final rate = speed(result).compareTo(speed(fastest));
      final latency = (result.firstByteMs ?? result.elapsedMs).compareTo(
        fastest.firstByteMs ?? fastest.elapsedMs,
      );
      if (path < 0 ||
          path == 0 &&
              (quality < 0 ||
                  quality == 0 && (rate < 0 || rate == 0 && latency >= 0))) {
        continue;
      }
    }
    best = candidate;
    fastest = result;
  }
  return best;
}

int _mediaPathPriority(CinemaMediaProbeResult result) =>
    switch (result.viaProxy) {
      true => 0,
      false when result.confirmedQualityTier > 0 => 2,
      _ => 1,
    };

/// Compare successful media reads. Exact ties retain catalogue order.
CinemaPlaybackCandidate? cinemaBestConfirmedCandidate(
  Iterable<CinemaPlaybackCandidate> candidates, {
  required Map<String, CinemaMediaProbeResult> results,
  bool preferSpeed = false,
}) {
  double speed(CinemaMediaProbeResult r) {
    final value = r.mbps;
    return value != null && value.isFinite && value > 0 ? value : 0;
  }

  final usable =
      candidates.where((c) => results[c.key]?.ok == true).indexed.toList()
        ..sort((left, right) {
          final (indexA, a) = left;
          final (indexB, b) = right;
          final ar = results[a.key]!, br = results[b.key]!;
          final rate = speed(br).compareTo(speed(ar));
          final quality = br.confirmedQualityTier.compareTo(
            ar.confirmedQualityTier,
          );
          if (preferSpeed) {
            final path = _mediaPathPriority(
              br,
            ).compareTo(_mediaPathPriority(ar));
            if (path != 0) return path;
            if (rate != 0) return rate;
            if (quality != 0) return quality;
          }
          final edition = (cinemaCandidateQuality(b) >= 0 ? 1 : 0).compareTo(
            cinemaCandidateQuality(a) >= 0 ? 1 : 0,
          );
          if (edition != 0) return edition;
          if (quality != 0) return quality;
          if (rate != 0) return rate;
          final latency = (ar.firstByteMs ?? ar.elapsedMs).compareTo(
            br.firstByteMs ?? br.elapsedMs,
          );
          return latency != 0 ? latency : indexA.compareTo(indexB);
        });
  return usable.firstOrNull?.$2;
}
