import 'cinema_bluray.dart';
import 'cinema_media_transport.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_route_probe.dart';

// The Windows client can inspect direct streams, not mounted disc images.
// Only a release/route label plus a measured track qualifies as Blu-ray.
bool cinemaMeasuredDisc(CinemaPlaybackCandidate c, CinemaMediaProbeResult? r) =>
    r != null &&
    r.ok &&
    r.qualityEvidence == CinemaQualityEvidence.videoHeader &&
    cinemaBluRayFrame(r.width ?? 0, r.height ?? 0) &&
    cinemaBluRaySource('${c.route.name} ${c.episode.name}') &&
    cinemaCandidateQuality(c) >= 0;

int _originalRank(CinemaPlaybackCandidate c, CinemaMediaProbeResult? r) {
  if (r == null || !r.ok || cinemaCandidateQuality(c) < 0) return 0;
  if (r.confirmedQualityTier >= 2160) return 2;
  return cinemaMeasuredDisc(c, r) ? 1 : 0;
}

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

/// Measured originals, then user source order. Labels are only a fallback when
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
          final tier = _originalRank(
            b.$2,
            results[b.$2.key],
          ).compareTo(_originalRank(a.$2, results[a.$2.key]));
          if (tier != 0) return tier;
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
      final quality = result.confirmedQualityTier.compareTo(
        fastest.confirmedQualityTier,
      );
      final rate = speed(result).compareTo(speed(fastest));
      final latency = (result.firstByteMs ?? result.elapsedMs).compareTo(
        fastest.firstByteMs ?? fastest.elapsedMs,
      );
      if (quality < 0 ||
          quality == 0 && (rate < 0 || rate == 0 && latency >= 0)) {
        continue;
      }
    }
    best = candidate;
    fastest = result;
  }
  return best;
}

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
