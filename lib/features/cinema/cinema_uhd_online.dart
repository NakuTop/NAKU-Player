import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart' show CancelToken;
import 'cinema_bluray.dart';
import 'cinema_media_cache.dart';
import 'cinema_media_transport.dart';
import 'cinema_models.dart';
import 'cinema_original_engine.dart';
import 'cinema_original_match.dart';
import 'cinema_original_stream_view.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_route_probe.dart';
import 'cinema_tv_media_policy.dart';
import 'cinema_video_metadata.dart';

/// Only pass the catalogue's exact-episode projection. The hints are local
/// candidate keys, not URLs from an earlier route list.
List<OriginalEdition> cinemaUhdOnlineCandidates(
  Iterable<CinemaPlaybackCandidate> matching,
  Set<String> hints, {
  bool explore = false,
}) {
  final now = DateTime.now();
  final eligible = matching
      .where(
        (c) =>
            c.source.kind == CinemaSourceKind.maccms &&
            cinemaCandidateQuality(c) >= 0 &&
            !cinemaSavedAddressExpired(c.episode.url, now),
      )
      .toList();
  bool known(CinemaPlaybackCandidate c) =>
      hints.contains(c.key) || cinemaCandidateQuality(c) >= 4;
  bool disc(CinemaPlaybackCandidate c) {
    // Do not trust a provider, poster or site name as release evidence.
    final label = '${c.route.name} ${c.episode.name}';
    return cinemaBluRaySource(label) && (!originalQualityLabel(label) ||
        cinemaBluRay1080Label(label));
  }
  final targets = CinemaRouteProbeBatch.plan([
    ...eligible.where(known),
    ...eligible.where((c) => !known(c) && disc(c)),
    if (explore)
      ...eligible
          .where(
            (c) =>
                !known(c) && !disc(c) &&
                cinemaCandidateQuality(c) == 0 &&
                CinemaRouteProbeBatch.isHls(c),
          )
          .take(3),
  ]);
  final results = <OriginalEdition>[];
  for (final target in targets) {
    final url = Uri.tryParse(target.url);
    if (url == null || url.host.isEmpty || url.userInfo.isNotEmpty) continue;
    final provider = target.candidates.first.source;
    results.add(
      OriginalEdition.fromOnline(
        provider.name,
        OriginalOnline(
          target.hls ? OriginalTransport.hls : OriginalTransport.file,
          url,
          headers: Map.unmodifiable(target.headers),
          source: provider.name,
          discCandidate: target.candidates.every(disc),
        ),
      ),
    );
  }
  return results;
}

String cinemaPinUhdVariant(String text, Uri base, List<Uri> verified) {
  final variants = cinemaHlsVariants(text, base);
  if (variants.isEmpty) return text;
  for (final variant in variants) {
    if (verified.contains(variant.uri)) {
      return cinemaTVSelectHlsVariant(text, base, variant.uri);
    }
  }
  throw const FormatException('实测原画线路已变更');
}

bool _verifiedTrack(CinemaMediaProbeResult sample, bool disc) {
  if (sample.confirmedQualityTier == 0) return false;
  final width = sample.width!, height = sample.height!;
  return cinemaUhdFrame(width, height) || disc && cinemaBluRayFrame(width, height);
}

/// Split request setup from bandwidth without counting a playlist response
/// as video. A bad second sample must not be hidden by a fast first fragment.
OriginalStartupEvidence cinemaUhdEvidence(
  List<CinemaMediaProbeResult> samples,
  Duration elapsed, {
  bool allowSlow = false,
  bool discCandidate = false,
}) {
  var bytes = 0, micros = 0;
  double? requiredRate;
  for (final sample in samples) {
    final rate = sample.startupMbps;
    if (!_verifiedTrack(sample, discCandidate) ||
        sample.confirmedQualityTier != samples.first.confirmedQualityTier ||
        sample.sampleBytes < 64 << 10 ||
        rate == null ||
        !rate.isFinite ||
        rate <= 0) {
      throw const FormatException('未确认可用原画视频');
    }
    final time = max(1, (sample.sampleBytes * 8 / rate).ceil());
    final bits = sample.bitrate;
    final span = sample.sampledRange;
    final measured =
        span != null && span.end > span.start && sample.segmentBytes > 0
        ? sample.segmentBytes * 8 / (span.end - span.start)
        : 0.0;
    final need = max((bits ?? 0).toDouble(), measured) / 1000000;
    if (need.isFinite && need > 0 && need <= 500) {
      requiredRate = max(requiredRate ?? 0.0, need);
      if (!allowSlow && rate < need * 1.3) {
        throw OriginalSupplyTooSlow(
          sample.sampleBytes,
          Duration(microseconds: time),
          need,
        );
      }
    }
    bytes += sample.sampleBytes;
    micros += time;
  }
  if (bytes == 0) throw const FormatException('视频数据为空');
  return (
    confirmed4K: samples.first.confirmedQualityTier >= 2160,
    mediaBytes: bytes,
    readTime: Duration(microseconds: micros),
    mediaMbps: requiredRate,
    readyTime: elapsed,
  );
}

class CinemaUhdProbeFailure extends FormatException {
  CinemaUhdProbeFailure(this.sample) : super('未实测到原画');
  final CinemaMediaProbeResult sample;

  String? get resolution => sample.confirmedQualityTier > 0 &&
          sample.width != null && sample.height != null
      ? '${sample.width}×${sample.height}' : null;

  String get diagnostic => resolution == null
      ? 'reason=no-track stage=${sample.stage?.name ?? 'unknown'}'
      : 'reason=resolution measured=$resolution';
}

Future<OriginalStream> prepareCinemaUhdOnline(
  OriginalSelection selection,
  CancelToken cancel,
  Duration start, {
  required CinemaMediaProbe probe,
  required CinemaMediaCache cache,
  bool allowSlow = false,
  bool Function(CinemaVideoMetadata)? compatible,
  void Function(OriginalStartupPhase)? stage,
}) async {
  final web = selection.edition.online!;
  final hls = web.kind == OriginalTransport.hls;
  if (!hls && web.kind != OriginalTransport.file) throw const FormatException();
  final clock = Stopwatch()..start();
  final address = web.uri.toString();
  Future<CinemaMediaProbeResult> measure(int seconds) async {
    if (cancel.isCancelled) throw const FormatException('已停止检测');
    final result = await probe.measureAt(
      address,
      web.headers,
      hls: hls,
      cancel: cancel,
      timeout: const Duration(seconds: 8),
      positionSeconds: seconds,
    );
    if (cancel.isCancelled) throw const FormatException('已停止检测');
    if (!_verifiedTrack(result, web.discCandidate)) throw CinemaUhdProbeFailure(result);
    final track = CinemaVideoMetadata(
      result.width!,
      result.height!,
      result.codec,
    );
    if (compatible?.call(track) == false) throw OriginalVideoRejected(track);
    return result;
  }

  stage?.call(OriginalStartupPhase.requestingVideo);
  final first = await measure(start.inSeconds);
  stage?.call(OriginalStartupPhase.readingVideo);
  final samples = [first];
  if (first.sampledRange case final range? when hls) {
    final second = await measure(range.end.ceil());
    if (second.sampledRange == null ||
        second.sampledRange!.start + 0.01 < range.end ||
        first.hlsVariants.length != second.hlsVariants.length ||
        first.hlsVariants.any((v) => !second.hlsVariants.contains(v))) {
      throw const FormatException('连续视频分段验证失败');
    }
    samples.add(second);
  }
  final evidence = cinemaUhdEvidence(
    samples,
    clock.elapsed,
    allowSlow: allowSlow,
    discCandidate: web.discCandidate,
  );
  if (cancel.isCancelled) throw const FormatException('已停止检测');
  final file = OriginalFile(0, selection.edition.name, selection.edition.size);
  stage?.call(OriginalStartupPhase.openingVideo);
  if (!hls) {
    return OriginalStream(
      web.uri,
      web.headers,
      file,
      () async {},
      startup: evidence,
    );
  }
  final handle = await cache.open(
    address,
    web.headers,
    hls: true,
    detectAds: Platform.isMacOS,
    backgroundPrefetchAllowed: false,
    routingPolicy: probe.routingPolicy,
    manifestPolicy: (text, base) async =>
        cinemaPinUhdVariant(text, base, first.hlsVariants),
  );
  if (handle == null || cancel.isCancelled) {
    await handle?.session.close();
    throw const FormatException('无法固定已验证的视频线路');
  }
  return OriginalStream(
    Uri.parse(handle.url),
    const {},
    file,
    handle.session.close,
    startup: evidence,
  );
}
