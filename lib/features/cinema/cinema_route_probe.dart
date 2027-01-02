import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'cinema_media_source.dart';
import 'cinema_media_transport.dart';
import 'cinema_playback_buffer.dart';
import 'cinema_playback_candidates.dart';

class CinemaRouteMeasurement {
  const CinemaRouteMeasurement(
    this.candidate,
    this.result, {
    this.playbackRate = 1,
  });
  final double playbackRate;
  final CinemaPlaybackCandidate candidate;
  final CinemaMediaProbeResult result;
  bool get usable =>
      result.ok &&
      result.mbps != null &&
      result.mbps!.isFinite &&
      result.mbps! > 0;
  bool get sufficient =>
      result.bitrate == null ||
      result.bitrate! <= 0 ||
      result.mbps! * 1000000 >=
          result.bitrate! * 1.3 * CinemaPlaybackBufferPolicy(playbackRate).rate;
}

/// Some HLS masters advertise a placeholder BANDWIDTH for every rendition.
/// The TV also knows the size and play time of the *actual* VOD segment,
/// including the one at a resume point. Never use the prefix length as its size.
int cinemaTVStartupBitrate(CinemaMediaProbeResult sample) {
  final advertised = sample.bitrate ?? 0;
  final range = sample.sampledRange;
  if (range == null || sample.segmentBytes <= 0 ||
      sample.segmentBytes < sample.sampleBytes) return advertised;
  final seconds = range.end - range.start;
  if (!seconds.isFinite || seconds < 1) return advertised;
  final measured = sample.segmentBytes * 8 / seconds;
  return measured > advertised && measured <= 500000000
      ? measured.ceil()
      : advertised;
}

/// A fast response wins only when its measured media can sustain playback.
bool cinemaSustainableStartup(
  CinemaMediaProbeResult result, {
  double playbackRate = 1,
  bool? television,
}) {
  final rate = CinemaPlaybackBufferPolicy(playbackRate).rate;
  final speed = result.startupMbps;
  final bitrate = cinemaTVStartupBitrate(result);
  // A small VOD sample can prove real headroom even below 4 Mbps. Require
  // two seconds of media, twice its bitrate including connection setup,
  // and a real segment length. A manifest label alone never qualifies.
  if (result.confirmedQualityTier == 1080 &&
      result.sampleBytes > 0 && result.sampleBytes <= 256 * 1024 &&
      (result.segmentBytes <= 0 || result.segmentBytes > result.sampleBytes) &&
      (result.mbps ?? 0) < 4 * rate) {
    if (bitrate < 100000 ||
        result.sampleBytes < 128 * 1024 ||
        result.segmentBytes <= result.sampleBytes ||
        result.sampledRange == null ||
        result.sampledRange!.end - result.sampledRange!.start < 1 ||
        result.sampleBytes * 8 < 2 * bitrate ||
        (result.mbps ?? 0) * 1000000 < 2 * bitrate * rate) {
      return false;
    }
  }
  // Progressive files do not always expose bitrate in their initial bytes.
  final minimumMbps = bitrate > 0
      ? bitrate * 1.3 / 1000000
      : result.confirmedQualityTier >= 1080 ? 8.0 : 4.0;
  return result.ok &&
      speed != null &&
      speed.isFinite &&
      speed >= minimumMbps * rate;
}

/// In a full-HD race the overall deadline only applies to unresolved starts.
/// A healthy substantial sample wins immediately. A smaller or borderline
/// read leaves a short opportunity for an already-running peer.
Duration? cinemaFullHDComparisonWindow(
  CinemaMediaProbeResult result, {
  double playbackRate = 1,
}) {
  if (!result.matchesFullHD ||
      !cinemaSustainableStartup(result, playbackRate: playbackRate)) {
    return null;
  }
  final rate = CinemaPlaybackBufferPolicy(playbackRate).rate;
  final bitrate = cinemaTVStartupBitrate(result);
  final strongMbps = bitrate > 0 ? bitrate * 2 / 1000000 : 12.0;
  if (result.sampleBytes >= 192 * 1024 && result.mbps! >= strongMbps * rate) {
    return Duration.zero;
  }
  return Duration(milliseconds: (result.routeMs * .3).round().clamp(45, 180));
}

/// Rank successful video reads by sustainable bandwidth, then actual speed and
/// response time. Exact ties retain catalogue/user order. Source labels never
/// supply a synthetic speed or quality score.
CinemaRouteMeasurement? cinemaBestMeasuredRoute(
  Iterable<CinemaRouteMeasurement> measurements,
) {
  CinemaRouteMeasurement? best;
  for (final value in measurements.where((m) => m.usable)) {
    if (best == null ||
        value.sufficient && !best.sufficient ||
        value.sufficient == best.sufficient &&
            (value.result.mbps! > best.result.mbps! ||
                value.result.mbps == best.result.mbps &&
                    (value.result.firstByteMs ?? value.result.elapsedMs) <
                        (best.result.firstByteMs ?? best.result.elapsedMs))) {
      best = value;
    }
  }
  return best;
}

class CinemaRouteProbeTarget {
  CinemaRouteProbeTarget(this.url, this.headers, this.hls);
  final String url;
  final Map<String, String> headers;
  final bool hls;
  final List<CinemaPlaybackCandidate> candidates = [];
  String get identity {
    final keys = headers.keys.toList()..sort();
    return jsonEncode([
      url,
      {for (final key in keys) key: headers[key]},
      hls,
    ]);
  }
}

/// One navigation only. The player must match both concrete episode and
/// request (URL, headers, HLS) before it can adopt a running detail read.
class CinemaProbeHandoff {
  final int positionSeconds;
  CinemaProbeHandoff(
    Map<CinemaRouteProbeTarget, CancelToken> active, {
    this.positionSeconds = 0,
    Map<CinemaRouteProbeTarget, CinemaMediaProbeResult> completed = const {},
  }) : _jobs = {
    for (final entry in active.entries)
      if (!entry.value.isCancelled)
        entry.key: (
          token: entry.value,
          result: Completer<CinemaMediaProbeResult?>(),
        ),
    // Keep finished samples on the same short-lived, single-navigation
    // handoff. take() checks request identity AND episode, not just a URL.
    for (final entry in completed.entries)
      if (entry.value.ok && !active.containsKey(entry.key))
        entry.key: (
          token: CancelToken(),
          result: Completer<CinemaMediaProbeResult?>()..complete(entry.value),
        ),
  };

  final Map<
    CinemaRouteProbeTarget,
    ({CancelToken token, Completer<CinemaMediaProbeResult?> result})
  >
  _jobs;
  final _claimed = <CinemaRouteProbeTarget>{};
  bool owns(CinemaRouteProbeTarget target) => _jobs.containsKey(target);

  void complete(CinemaRouteProbeTarget target, CinemaMediaProbeResult? result) {
    final job = _jobs[target];
    if (job != null && !job.result.isCompleted) job.result.complete(result);
  }

  Future<CinemaMediaProbeResult?>? take(
    CinemaRouteProbeTarget target, {
    Duration? maxWait,
    int position = 0,
  }) {
    if (target.hls && position != positionSeconds) return null;
    for (final entry in _jobs.entries) {
      final key = entry.key;
      if (key.identity == target.identity &&
          key.candidates.any(
            (a) => target.candidates.any((b) => a.key == b.key),
          ) &&
          _claimed.add(key)) {
        final job = entry.value;
        if (maxWait == null) return job.result.future;
        return job.result.future.timeout(maxWait, onTimeout: () {
          // Stop this inherited read before the player retries it. Other
          // sources still belong to the race and must remain eligible.
          if (!job.result.isCompleted) {
            job.token.cancel('详情读取未完成，由播放页重试');
            job.result.complete(null);
          }
          return null;
        });
      }
    }
    return null;
  }

  Future<void> get drained =>
      Future.wait(_jobs.values.map((e) => e.result.future));

  void cancel() {
    for (final entry in _jobs.entries) {
      if (!entry.value.result.isCompleted) {
        entry.value.token.cancel();
        entry.value.result.complete(null);
      }
    }
    _jobs.clear();
    _claimed.clear();
  }
}

class CinemaRouteProbeBatch {
  CinemaRouteProbeBatch(this.probe);
  final CinemaMediaProbe probe;

  static bool isHls(CinemaPlaybackCandidate candidate) {
    final path = Uri.tryParse(candidate.episode.url)?.path.toLowerCase() ?? '';
    return path.endsWith('.m3u8') ||
        !path.endsWith('.mp4') &&
            RegExp(
              r'm3u8|\bhls\b',
              caseSensitive: false,
            ).hasMatch(candidate.route.name);
  }

  // Distinct catalogue providers often redirect to one CDN. Give a separate
  // delivery path the first read slot without discarding any mirror.
  static List<CinemaPlaybackCandidate> independentFirst(
    Iterable<CinemaPlaybackCandidate> candidates,
    Map<String, CinemaMediaProbeResult> results, {
    CinemaPlaybackCandidate? avoid,
  }) {
    String? host(CinemaPlaybackCandidate candidate) =>
        results[candidate.key]?.segmentHost ??
        Uri.tryParse(candidate.episode.url)?.host;
    final avoidHost = avoid == null ? null : host(avoid);
    final seen = <String>{};
    final primary = <CinemaPlaybackCandidate>[];
    final mirrors = <CinemaPlaybackCandidate>[];
    final sameHost = <CinemaPlaybackCandidate>[];
    for (final candidate in candidates) {
      final domain = host(candidate);
      if (domain == null || domain.isEmpty) {
        mirrors.add(candidate);
      } else if (domain == avoidHost) {
        sameHost.add(candidate);
      } else if (seen.add(domain)) {
        primary.add(candidate);
      } else {
        mirrors.add(candidate);
      }
    }
    return [...primary, ...mirrors, ...sameHost];
  }

  static List<CinemaRouteProbeTarget> plan(
    Iterable<CinemaPlaybackCandidate> candidates, {
    Map<String, ({String url, Map<String, String> headers, bool hls})>
        resolved =
        const {},
    int limit = 12,
  }) {
    final grouped = <String, CinemaRouteProbeTarget>{};
    final seen = <String>{};
    for (final candidate in candidates) {
      if (!seen.add(candidate.key)) continue;
      final known = resolved[candidate.key];
      if (known == null &&
          !cinemaUsesDirectMedia(
            candidate.source,
            candidate.route,
            candidate.episode,
          )) {
        continue;
      }
      final url = known?.url ?? candidate.episode.url;
      final headers = known?.headers ?? candidate.source.headers;
      if (!{'http', 'https'}.contains(Uri.tryParse(url)?.scheme)) continue;
      final hls = known?.hls ?? isHls(candidate);
      final keys = headers.keys.toList()..sort();
      final identity = jsonEncode([
        url,
        {for (final key in keys) key: headers[key]},
        hls,
      ]);
      var target = grouped[identity];
      if (target == null) {
        if (grouped.length >= limit) continue;
        target = grouped[identity] = CinemaRouteProbeTarget(url, headers, hls);
      }
      target.candidates.add(candidate);
    }
    return grouped.values.toList();
  }

  Future<List<CinemaRouteMeasurement>> run(
    List<CinemaRouteProbeTarget> targets, {
    CancelToken? cancel,
    Duration budget = const Duration(seconds: 10),
    Duration probeTimeout = const Duration(seconds: 6),
    int concurrency = 2,
    int positionSeconds = 0,
    void Function(CinemaRouteProbeTarget target, CinemaMediaProbeResult result)?
    onResult,
  }) async {
    final owned = CancelToken();
    if (cancel?.isCancelled == true) owned.cancel();
    if (cancel != null) {
      unawaited(cancel.whenCancel.then((_) => owned.cancel()));
    }
    final deadline = Timer(budget, () => owned.cancel('本轮测速时限已到'));
    final results = <String, CinemaRouteMeasurement>{};
    var next = 0;
    Future<void> worker() async {
      while (!owned.isCancelled && next < targets.length) {
        final target = targets[next++];
        CinemaMediaProbeResult? result;
        try {
          result = await Future.any<CinemaMediaProbeResult?>([
            target.hls && positionSeconds > 0
                ? probe.measureAt(target.url, target.headers, hls: true,
                    positionSeconds: positionSeconds, cancel: owned, timeout: probeTimeout)
                : probe.measure(
              target.url,
              target.headers,
              hls: target.hls,
              cancel: owned,
              timeout: probeTimeout,
            ),
            owned.whenCancel.then((_) => null),
          ]);
        } catch (_) {
          result = const CinemaMediaProbeResult(
            ok: false,
            elapsedMs: 0,
            reason: '视频连接失败',
          );
        }
        if (owned.isCancelled || result == null) return;
        for (final candidate in target.candidates) {
          results[candidate.key] = CinemaRouteMeasurement(candidate, result);
        }
        onResult?.call(target, result);
      }
    }

    try {
      await Future.wait([
        for (var i = 0; i < targets.length && i < concurrency.clamp(1, 16); i++)
          worker(),
      ]);
      // Completion order is affected by latency; ties use the original plan.
      return [
        for (final target in targets)
          for (final candidate in target.candidates) ?results[candidate.key],
      ];
    } finally {
      deadline.cancel();
      owned.cancel();
    }
  }
}
