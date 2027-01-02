import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/platform/logvar_credential_store.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_media_transport.dart';
import 'cinema_models.dart';
import 'cinema_original_match.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_route_probe.dart';
import 'cinema_source_priority.dart';
import 'cinema_video_metadata.dart';
import 'cinema_tv_route_score.dart';

/// A short-lived hint about media that actually rendered. Never used as a
/// bandwidth sample or to select another episode, network or credential.
class CinemaTVResumeWindow {
  CinemaTVResumeWindow({
    required CinemaPlaybackCandidate candidate,
    required this.revision,
    required this.at,
    required this.position,
    required this.bufferedUntil,
    required this.rate,
    this.measured,
  }) : key = candidate.key, request = _request(candidate);

  static String _request(CinemaPlaybackCandidate c) => CinemaRouteProbeTarget(
    c.episode.url, c.source.headers, CinemaRouteProbeBatch.isHls(c),
  ).identity;

  static const lifetime = Duration(minutes: 2);
  final String key, request;
  final int revision, position, bufferedUntil;
  final double rate;
  final DateTime at;
  final CinemaMediaProbeResult? measured;

  bool covers(
    CinemaPlaybackCandidate candidate, {
    required int network,
    required int offset,
    required double speed,
    required DateTime now,
  }) {
    final age = now.difference(at);
    return network > 0 && revision == network &&
        !age.isNegative && age < lifetime &&
        speed > 0 && speed <= rate &&
        offset > 0 && offset >= position - 4 &&
        offset <= bufferedUntil - (4 * speed).ceil() &&
        candidate.key == key && _request(candidate) == request &&
        !cinemaSavedAddressExpired(candidate.episode.url, now);
  }
}

/// TV reads the network's existing proxy; it never creates a proxy service.
class CinemaTVMediaEnvironment {
  CinemaTVMediaEnvironment({this.reader, this.supported, this.now});
  static final instance = CinemaTVMediaEnvironment();
  final Future<Map<String, dynamic>> Function()? reader;
  final bool Function()? supported;
  final DateTime Function()? now;
  Map<String, dynamic> _snapshot = const {};
  DateTime? _readAt;
  Future<void>? _reading;
  bool get available =>
      supported?.call() ?? (Platform.isAndroid && NakuDevice.isTV);
  Object get revision =>
      _snapshot['key']?.toString() ?? 'android-network-unknown';
  Future<void> refresh() async {
    if (!available) return;
    final at = now?.call() ?? DateTime.now();
    if (_readAt != null &&
        at.difference(_readAt!) < const Duration(seconds: 3)) {
      return;
    }
    if (_reading != null) return _reading;
    final task = () async {
      try {
        final result = reader != null
            ? await reader!()
            : await const MethodChannel(
                    'naku/device',
                  ).invokeMapMethod<String, dynamic>('mediaNetwork') ??
                  {};
        _snapshot = Map.of(result);
        _readAt = at;
      } on MissingPluginException {
        _readAt = at;
      } on PlatformException {
        // A transient read failure retains the last verified network snapshot.
      }
    }();
    _reading = task;
    try {
      await task;
    } finally {
      if (identical(_reading, task)) _reading = null;
    }
  }

  Uri? proxyFor(Uri uri, NetworkConfig configuration) {
    if (configuration.hasProxy) return configuration.proxyForUri(uri);
    if (!available || !configuration.followSystemProxy) {
      return configuration.proxyForUri(uri);
    }
    if (LogvarConfiguration.isPrivateHost(uri.host) || _excluded(uri.host)) {
      return null;
    }
    final host = '${_snapshot['proxyHost'] ?? ''}'.trim();
    final port = int.tryParse('${_snapshot['proxyPort']}');
    if (host.isNotEmpty &&
        !RegExp(r'[\s/@]').hasMatch(host) &&
        port != null &&
        port > 0 &&
        port <= 65535) {
      return Uri(scheme: 'http', host: host, port: port);
    }
    if (_snapshot['hasPac'] == true) {
      throw const FormatException('当前网络的 PAC 代理尚未提供可用连接，无法自动选择视频路径。');
    }
    return null;
  }

  bool _excluded(String host) {
    final rules = _snapshot['proxyExclusionList'];
    if (rules is! List) return false;
    return rules.any((rule) {
      final pattern = '$rule'.trim().toLowerCase();
      if (pattern.isEmpty) return false;
      if (pattern == '<local>') return !host.contains('.');
      return RegExp(
        '^${RegExp.escape(pattern).replaceAll(r'\*', '.*')}\$',
      ).hasMatch(host.toLowerCase());
    });
  }

  ({int width, int height})? sizeFor(String codec) {
    final normalized = codec
        .toUpperCase()
        .replaceAll('H.264', 'AVC')
        .replaceAll('H.265', 'HEVC');
    final rows = _snapshot['decoderCapabilities'];
    if (rows is! List) return null;
    for (final row in rows.whereType<Map>()) {
      if ('${row['codec']}'.toUpperCase() != normalized) continue;
      final w = int.tryParse('${row['maxWidth']}'),
          h = int.tryParse('${row['maxHeight']}');
      if (w != null && h != null && w > 0 && h > 0) {
        return (width: w, height: h);
      }
    }
    return null;
  }

  /// Send only codec limits. Never include network identity, device IDs or
  /// the complete audio devices list. An absent limit means "unreported".
  Map<String, dynamic> get playbackLimits {
    final caps = _snapshot['decoderCapabilities'];
    final display = _snapshot['displayCapabilities'];
    final outputs = _snapshot['audioOutputs'];
    // A connected HDMI sink may not be the active output. Negotiate 5.1
    // only if every advertised route explicitly has enough channels.
    final surround = outputs is List && outputs.isNotEmpty && outputs.every((device) {
      final counts = device is Map ? device['channelCounts'] : null;
      return counts is List && counts.whereType<int>().any((n) => n >= 6);
    });
    return {
      if (display is Map && display['known'] == true) ...{
        'hdr10': display['hdr10'] == true, 'hlg': display['hlg'] == true,
      },
      'channels': surround ? 6 : 2,
      'dolbyVision': supportsDolbyVision,
      for (final name in const ['AVC','HEVC','AV1','VP9'])
        if (sizeFor(name) case final size?) name: [size.width, size.height],
      if (caps is List)
        'rates': {
          for (final row in caps.whereType<Map>())
            if (const {'AVC','HEVC','AV1','VP9'}.contains(row['codec']))
              row['codec'] as String: {
                for (final k in const ['hdRate','uhdRate','hd10Rate','uhd10Rate','bitrate'])
                  if (row[k] is int && row[k] > 0) k: row[k],
              },
        },
    };
  }

  bool _supportsRate(String codec, int? w, int? h, double? rate, {int? depth}) {
    if (w == null || h == null || w <= 0 || h <= 0 || rate == null ||
        !rate.isFinite || rate < 1 || rate > 240) {
      return true;
    }
    final name = codec.toUpperCase().replaceAll('H.264','AVC').replaceAll('H.265','HEVC');
    final caps = _snapshot['decoderCapabilities'];
    if (caps is! List) return true;
    final key = w > 1920 || h > 1088 ? 'uhd' : 'hd';
    for (final row in caps.whereType<Map>()) {
      if (row['codec'] != name) continue;
      final ten = row['${key}10Rate'];
      final max = depth == 10 && ten is int && ten > 0 ? ten : row['${key}Rate'];
      return max is! int || max < 1 || rate <= max + 0.01;
    }
    return true;
  }

  bool supports(CinemaMediaProbeResult result) {
    if (!available ||
        result.codec.isEmpty ||
        result.width == null ||
        result.height == null) {
      return true;
    }
    final size = sizeFor(result.codec);
    // Older ROMs may fail to enumerate every codec. No snapshot is not a
    // blacklist: let the Media3 renderer validate the actual stream.
    final decoders = _snapshot['decoderCapabilities'];
    if (decoders is! List || decoders.isEmpty) return true;
    // The hardware enumeration omits Media3's bounded SDR AVC fallback.
    if (const {'AVC', 'H.264'}.contains(result.codec.toUpperCase()) &&
        result.width! <= 1920 && result.height! <= 1088) {
      return true;
    }
    return size != null &&
        result.width! <= size.width &&
        result.height! <= size.height;
  }

  bool get supportsDolbyVision {
    final display = _snapshot['displayCapabilities'];
    return display is Map && display['known'] == true && display['dolbyVision'] == true;
  }

  bool get preferServerDemux {
    final display = _snapshot['displayCapabilities'];
    return display is Map && display['legacyHuawei'] == true;
  }

  bool supportsPublicVideo(Map<String, dynamic> row) {
    if (!available) return true;
    final description = (row['codecs'] ?? '').toString().toLowerCase();
    final kind = row['codecid'];
    if (description.startsWith('dv') || row['id'] == 126) {
      return supportsDolbyVision;
    }
    final codec = switch (description) {
      String s when s.startsWith('av01') || kind == 13 => 'AV1',
      String s when s.startsWith('hev') || s.startsWith('hvc') || kind == 12 => 'HEVC',
      String s when s.startsWith('avc') || kind == 7 => 'AVC',
      _ => '',
    };
    if (codec == 'AV1' && preferServerDemux) return false;
    final caps = _snapshot['decoderCapabilities'];
    if (codec.isEmpty || caps is! List || caps.isEmpty) return true;
    final size = sizeFor(codec);
    final w = int.tryParse('${row['width']}') ?? 0;
    final h = int.tryParse('${row['height']}') ?? 0;
    final label = (row['frame_rate'] ?? row['frameRate'] ?? '').toString().split('/');
    final fps = (double.tryParse(label.first) ?? 0) /
        (label.length == 2 ? double.tryParse(label.last) ?? 1 : 1);
    if (!_supportsRate(codec, w, h, fps)) return false;
    return size == null ? codec == 'AVC' && w <= 1920 && h <= 1088
        : w <= size.width && h <= size.height;
  }

  bool supportsOriginalVideo(CinemaVideoMetadata video) {
    if (video.dvProfile == 5 && !supportsDolbyVision) return false;
    if (!_supportsRate(video.codec, video.width, video.height, video.frameRate,
        depth: video.bitDepth)) {
      return false;
    }
    final display = _snapshot['displayCapabilities'];
    if (display is Map && display['known'] == true &&
        (video.dvProfile == null || !supportsDolbyVision)) {
      if (video.transfer == 16 && display['hdr10'] != true) return false;
      if (video.transfer == 18 && display['hlg'] != true) return false;
    }
    final codecs = _snapshot['decoderCapabilities'];
    if (!available ||
        codecs is! List ||
        codecs.isEmpty ||
        !const {
          'AVC',
          'H.264',
          'HEVC',
          'H.265',
          'AV1',
          'VP9',
        }.contains(video.codec.toUpperCase())) {
      return true;
    }
    return supports(
      CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 0,
        width: video.width,
        height: video.height,
        codec: video.codec,
      ),
    );
  }

  /// Release names describe the encode only provisionally. A missing hardware
  /// snapshot cannot rule out a release, and hybrid DV/HDR10 remains playable.
  int originalCompatibility(OriginalEdition edition) {
    if (!available) return 0;
    final name = edition.name.toLowerCase();
    final codecs = _snapshot['decoderCapabilities'];
    final codec = RegExp(r'\b(?:av1|av01)\b').hasMatch(name)
        ? 'AV1'
        : RegExp(r'(?:x265|h[ .]?265|hevc)').hasMatch(name)
        ? 'HEVC'
        : RegExp(r'(?:x264|h[ .]?264|avc)').hasMatch(name)
        ? 'AVC'
        : '';
    final width = edition.bluRay1080 ? 1920 : 3840;
    final height = edition.bluRay1080 ? 1080 : 2160;
    if (codecs is List && codecs.isNotEmpty && codec.isNotEmpty) {
      final size = sizeFor(codec);
      if (size == null || (size.width < width && size.height < height)) return -1;
    }
    final hint = RegExp(r'(?:^|[^0-9])(?:2160p|1080p|4k[ ._-]?)?(50|60|59[.]94)(?:fps|p\b)').firstMatch(name);
    if (hint != null && !_supportsRate(codec, width, height, double.tryParse(hint[1]!))) return 1;
    final display = _snapshot['displayCapabilities'];
    final dv = RegExp(r'(?:\bdv\b|dovi|dolby[ ._-]*vision)').hasMatch(name);
    if (dv &&
        display is Map &&
        display['known'] == true &&
        display['dolbyVision'] != true) {
      if (RegExp(
        r'(?:profile|prof|p)[ ._-]*0?5\b|dv[ ._-]*only|dvhe\.05',
      ).hasMatch(name)) {
        return -1;
      }
      // Unknown DV profile ranks after an explicitly compatible encode.
      if (!RegExp(
        r'hdr10|hdr[ ._-]*10|hybrid|hdr[ ._-]+dv|dv[ ._-]+hdr',
      ).hasMatch(name)) {
        return 1;
      }
    }
    return 0;
  }

  /// Manifest hints eliminate unsupported DV-only variants before a speed
  /// measurement can prefer them. The native renderer validates actual tracks.
  bool supportsVariant(CinemaHlsVariant variant) {
    if (!_supportsRate(variant.codec, variant.width, variant.height, variant.frameRate)) {
      return false;
    }
    if (!supports(
      CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 0,
        codec: variant.codec,
        width: variant.width,
        height: variant.height,
      ),
    )) {
      return false;
    }
    final display = _snapshot['displayCapabilities'];
    if (display is! Map || display['known'] != true) return true;
    final profile = int.tryParse(
      RegExp(
            r'(?:dvhe|dvh1|dvav|dva1|dav1)\.(\d{2})\.',
            caseSensitive: false,
          ).firstMatch(variant.codecs)?[1] ??
          '',
    );
    if (profile != null &&
        display['dolbyVision'] != true &&
        !{7, 8, 9, 10}.contains(profile)) {
      return false;
    }
    if (variant.videoRange == 'PQ' &&
        display['hdr10'] != true &&
        display['dolbyVision'] != true) {
      return false;
    }
    if (variant.videoRange == 'HLG' &&
        display['hlg'] != true &&
        display['dolbyVision'] != true) {
      return false;
    }
    return true;
  }

  ({int width, int height}) get maximumSize {
    final sizes = [
      'AVC',
      'HEVC',
      'AV1',
      'VP9',
    ].map(sizeFor).whereType<({int width, int height})>().toList();
    sizes.sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));
    return sizes.firstOrNull ?? (width: 1920, height: 1080);
  }
}

/// Stop immediately once all candidates have finished. While competitors
/// are active, allow a little longer for a marginal or estimated short read.
Duration cinemaTVComparisonGrace(
  CinemaMediaProbeResult result, {
  required double playbackRate,
}) {
  final bitrate = cinemaTVStartupBitrate(result);
  final raw = result.mbps ?? 0;
  if (bitrate > 0 && raw * 1000000 >= 3 * bitrate * playbackRate &&
      raw >= 4 * playbackRate && result.sampleBytes >= 128 * 1024) {
    return const Duration(milliseconds: 80);
  }
  return const Duration(milliseconds: 280);
}

/// Allow a weak first read to be overtaken or verified without spending the
/// entire discovery deadline on it. This is not a sustainable-speed verdict.
Duration? cinemaTVProvisionalGrace(
  CinemaMediaProbeResult sample, {
  required double playbackRate,
}) {
  if (!sample.exactFullHD || sample.sampleBytes < 128 * 1024 ||
      sample.sampledRange == null || (sample.mbps ?? 0) <= 0) {
    return null;
  }
  final bitrate = cinemaTVStartupBitrate(sample);
  final headroom = bitrate > 0
      ? (sample.startupMbps ?? 0) * 1000000 / (bitrate * playbackRate)
      : 0.0;
  return Duration(milliseconds: headroom >= 1 ? 850 : 1450);
}

/// The initial TV HLS pass reads at most 256 KiB. A truncated sample can miss
/// the video header, or measure mostly connection setup. Recheck those reads
/// once, after giving other CDNs a chance to take the shared read slots.
bool cinemaTVNeedsFullSample(
  CinemaMediaProbeResult sample, {
  required double playbackRate,
}) {
  if (!sample.ok ||
      sample.sampleBytes <= 0 || sample.sampleBytes > 256 * 1024 ||
      sample.segmentBytes > 0 && sample.segmentBytes <= sample.sampleBytes) {
    return false;
  }
  return sample.confirmedQualityTier == 0 ||
      sample.confirmedQualityTier == 1080 &&
          !cinemaSustainableStartup(sample, playbackRate: playbackRate, television: true);
}

/// Detail, preheat handoff and startup agree on which first reads are
/// inconclusive. This predicate never expands a healthy 1080p or UHD read.
bool cinemaAndroidNeedsConfirmation(
  CinemaMediaProbeResult sample, {
  required double playbackRate,
}) {
  if (!sample.ok) {
    return !cinemaTVRejectsOrdinaryRead(sample) &&
        (sample.reason.contains('超时') ||
            sample.reason.contains('连接失败') ||
            sample.reason.startsWith('HTTP 5'));
  }
  if (sample.confirmedQualityTier >= 2160 ||
      NakuDevice.isTV && !CinemaTVMediaEnvironment.instance.supports(sample) ||
      sample.exactFullHD &&
          cinemaSustainableStartup(sample, playbackRate: playbackRate)) {
    return false;
  }
  return sample.hlsVariants.isNotEmpty ||
      sample.hlsFallbackSource != null ||
      cinemaTVNeedsFullSample(sample, playbackRate: playbackRate);
}

/// Range refusal is not conclusive: a player may still read a full segment.
/// Only definitive failures of the manifest or measured video rule out a
/// direct attempt when the comparison ran out of time.
bool cinemaTVRejectsOrdinaryRead(CinemaMediaProbeResult result) {
  if (result.ok) {
    return result.confirmedQualityTier >= 2160 ||
        !CinemaTVMediaEnvironment.instance.supports(result);
  }
  return result.stage == CinemaMediaStage.playlist &&
      (RegExp(r'^HTTP (401|403|404|410|444|451)\b').hasMatch(result.reason) ||
          result.reason == '此清单没有常规画质');
}

/// The caller passes only still-eligible matches of the current episode.
/// Prefer an untested regular source to a known failed anchor. If every
/// probe timed out, give a readable playlist a direct playback attempt.
CinemaPlaybackCandidate? cinemaTVUnmeasuredRegular(
  Iterable<CinemaPlaybackCandidate> choices,
  Map<String, CinemaMediaProbeResult> results,
) {
  CinemaPlaybackCandidate? best;
  var bestRank = -1;
  for (final candidate in choices) {
    if (candidate.source.kind != CinemaSourceKind.maccms) continue;
    final quality = cinemaCandidateQuality(candidate);
    if (quality < 0 || quality >= 4 && !CinemaRouteProbeBatch.isHls(candidate)) {
      continue;
    }
    final result = results[candidate.key];
    if (result != null && (result.ok || cinemaTVRejectsOrdinaryRead(result))) {
      continue;
    }
    final rank = result == null ? 2 : result.playlistRead ? 1 : 0;
    if (rank > bestRank) {
      best = candidate;
      bestRank = rank;
    }
  }
  return best;
}

/// A cropped or anamorphic stream can still be upgraded once buffered.
/// Never replace a larger UHD stream or react to an uninitialized decoder.
bool cinemaTVMayUpgradeRaster(int width, int height) =>
    width > 0 && height > 0 && width <= 2048 && height <= 1080 &&
    !cinemaIsFullHDRaster(width, height);

/// Only stop waiting for the catalogue after two distinct providers
/// delivered distinct playable video requests. A mirrored URL does not
/// count twice, nor does an advertised size or an unsustainable prefix.
bool cinemaTVHasStableAlternatives(
  Iterable<CinemaRouteProbeTarget> targets,
  Map<String, CinemaMediaProbeResult> samples, {
  required double playbackRate,
  required bool Function(CinemaMediaProbeResult) supported,
}) {
  final sources = <String>{};
  final addresses = <String>{};
  for (final target in targets) {
    if (addresses.contains(target.url)) continue;
    for (final candidate in target.candidates) {
      if (sources.contains(candidate.source.id)) continue;
      final result = samples[candidate.key];
      if (result == null || !supported(result) ||
          result.confirmedQualityTier < 720 || result.confirmedQualityTier > 1080 ||
          !cinemaSustainableStartup(result, playbackRate: playbackRate, television: true)) {
        continue;
      }
      sources.add(candidate.source.id);
      addresses.add(target.url);
      if (sources.length == 2) return true;
      break;
    }
  }
  return false;
}

/// The TV source badge, automatic selection and the player's "best" button
/// must all refer to the same edition. In particular, never replace a steady
/// Full HD stream with a 720p stream just because it downloads faster.
CinemaPlaybackCandidate? cinemaTVBestRegularCandidate(
  Iterable<CinemaPlaybackCandidate> choices,
  Map<String, CinemaMediaProbeResult> results, {
  double playbackRate = 1,
  bool Function(CinemaMediaProbeResult)? supported,
}) {
  final options = choices.where((c) => cinemaCandidateQuality(c) >= 0).toList();
  final accepts = supported ?? CinemaTVMediaEnvironment.instance.supports;
  bool stable(CinemaMediaProbeResult r) =>
      accepts(r) && cinemaSustainableStartup(r, playbackRate: playbackRate, television: true);
  // Only compare startup time after confirming this decoder can sustain
  // the exact raster. If all sources are marginal keep the largest reserve.
  final bestHD = CinemaTVRouteHistory.shared.choose(options, results,
      supported: stable, playbackRate: playbackRate);
  if (bestHD != null) return bestHD;
  CinemaPlaybackCandidate? backupHD;
  double bestReserve = -1;
  for (final option in options) {
    final result = results[option.key];
    if (result == null || !result.ok ||
        result.confirmedQualityTier != 1080 || !accepts(result)) {
      continue;
    }
    if (!stable(result)) {
      // A short, fast HTTP response can still starve the decoder. When
      // every route is marginal, maximize delivered seconds per second.
      final speed = result.startupMbps ?? 0;
      final bitrate = cinemaTVStartupBitrate(result);
      final reserve = speed.isFinite && speed > 0
          ? speed / (bitrate > 0 ? bitrate / 1000000 : 6.0)
          : 0.0;
      if (reserve > bestReserve ||
          reserve == bestReserve && result.routeMs < results[backupHD?.key]!.routeMs) {
        bestReserve = reserve;
        backupHD = option;
      }
      continue;
    }
  }
  return cinemaBestRegularCandidate(
        options,
        results: results,
        supported: (r) => stable(r) && r.confirmedQualityTier > 0,
      ) ??
      backupHD ??
      cinemaBestRegularCandidate(options, results: results, supported: accepts);
}

/// Prefer confirmed higher resolution only after meeting real bitrate headroom.
CinemaRouteMeasurement? cinemaBestMeasuredTVRoute(
  Iterable<CinemaRouteMeasurement> measurements, {
  bool Function(CinemaMediaProbeResult)? supported,
}) {
  final usable = measurements
      .where((m) => m.usable && (supported?.call(m.result) ?? true))
      .toList();
  if (usable.isEmpty) return null;
  final sufficient = usable.where((m) => m.sufficient).toList();
  if (sufficient.isEmpty) return cinemaBestMeasuredRoute(usable);
  sufficient.sort((a, b) {
    final pixelsA = (a.result.width ?? 0) * (a.result.height ?? 0);
    final pixelsB = (b.result.width ?? 0) * (b.result.height ?? 0);
    if (pixelsA != pixelsB) return pixelsB.compareTo(pixelsA);
    return b.result.mbps!.compareTo(a.result.mbps!);
  });
  return sufficient.first;
}

/// A cast receipt after original fallback belongs to the original request.
/// Changing the selected episode, part or route manually ends that handoff.
bool cinemaTVOriginalCastFallback({
  required String? requestKey,
  required CinemaPlaybackCandidate sent,
  required CinemaTitle title,
  required int routeIndex,
  required int episodeIndex,
}) =>
    requestKey == sent.key &&
    cinemaMatchPlaybackEpisode(
      current: sent,
      target: title,
      routeIndex: routeIndex,
    ) == episodeIndex;

/// Keep ordinary TV playback on the regular ladder even when a new signed
/// master no longer matches a probed URL. Explicit UHD remains available.
List<CinemaHlsVariant> cinemaTVHlsCandidates(
  Iterable<CinemaHlsVariant> variants, {
  required bool regularOnly,
  List<Uri> measuredHD = const [],
}) {
  final candidates = variants.where((v) =>
      !regularOnly || measuredHD.contains(v.uri) ||
      cinemaPreferredHlsVariant([v], fullHD: true) != null).toList();
  candidates.sort((a, b) {
    if (regularOnly) {
      final fullA = cinemaIsFullHDRaster(a.width, a.height);
      final fullB = cinemaIsFullHDRaster(b.width, b.height);
      if (fullA != fullB) return fullA ? -1 : 1;
    }
    final pa = (a.width ?? 0) * (a.height ?? 0);
    final pb = (b.width ?? 0) * (b.height ?? 0);
    return pa == pb ? b.bitrate.compareTo(a.bitrate) : pb.compareTo(pa);
  });
  return candidates;
}

/// A bitrate-only climb can replace 720p with another 720p or miss a more
/// efficient 1080p encode. Use dimensions to shortlist the cheapest HD
/// rendition and verify its current media bytes before committing.
CinemaHlsVariant? cinemaTVHlsUpgradeTarget(
  List<CinemaHlsVariant> variants,
  String current,
  Set<String> incompatible,
) {
  if (!variants.any((v) => v.uri.toString() == current)) return null;
  final hd = variants.where((v) =>
      v.uri.toString() != current &&
      !incompatible.contains(v.uri.toString()) &&
      cinemaIsFullHDRaster(v.width, v.height) &&
      cinemaPreferredHlsVariant([v], fullHD: true) != null).toList()
    ..sort((a, b) => a.bitrate.compareTo(b.bitrate));
  return hd.firstOrNull;
}

/// Try at most two renditions under one deadline. A verified or single
/// candidate goes straight to Media3, without downloading a second sample.
Future<CinemaHlsVariant> cinemaTVResolveHlsVariant(
  List<CinemaHlsVariant> candidates, {
  required Future<CinemaMediaProbeResult> Function(CinemaHlsVariant) measure,
  required bool Function(CinemaMediaProbeResult) supported,
  required double playbackRate,
  String? preferred,
  bool regularOnly = false,
  List<Uri> verified = const [],
}) async {
  if (candidates.isEmpty) throw const FormatException('没有这台电视可解码的 HLS 画质');
  if (candidates.length == 1) return candidates.first;
  final pinned = candidates.where((v) => v.uri.toString() == preferred).firstOrNull ??
      candidates.where((v) => verified.contains(v.uri)).firstOrNull;
  if (pinned != null) return pinned;
  final tested = candidates.take(2).toList();
  // Launch together, read in priority order. A usable top rendition should
  // not have to wait for a stalled lower one to time out.
  final samples = tested.map((v) async {
    try {
      return await measure(v).timeout(const Duration(seconds: 2));
    } catch (_) {
      return null;
    }
  }).toList();
  CinemaHlsVariant? reachable, stable;
  var stableTier = -1;
  CinemaHlsVariant? timedOut;
  for (var i = 0; i < tested.length; ++i) {
    final sample = await samples[i];
    final v = tested[i];
    if (sample == null || !sample.ok && sample.reason == '测速超时或已取消') {
      timedOut ??= v;
      continue;
    }
    if (!sample.ok || !supported(sample)) continue;
    final tier = sample.confirmedQualityTier;
    if (regularOnly && tier >= 2160) continue;
    final observed = cinemaTVStartupBitrate(sample);
    final bitrate = observed > v.bitrate ? observed : v.bitrate;
    final enough = (tier != 1080 ||
            cinemaSustainableStartup(sample, playbackRate: playbackRate, television: true)) &&
        (bitrate <= 0 ||
            (sample.startupMbps ?? 0) * 1000000 >= bitrate * 1.3 * playbackRate);
    // A labelled 1080p rendition can actually contain 720p. Compare its
    // sibling before settling for this lower stream. An actual HD video can
    // still be used immediately, without waiting for the lower rendition.
    if (enough && (sample.exactFullHD || !regularOnly && tier >= 2160)) return v;
    if (enough && tier > stableTier) {
      stable = v;
      stableTier = tier;
    }
    if (reachable == null ||
        sample.mbps != null && v.bitrate < reachable.bitrate) {
      reachable = v;
    }
  }
  // A slow probe alone is not evidence that the top rendition is broken.
  return stable ?? reachable ?? timedOut ??
      candidates.elementAtOrNull(2) ?? candidates.first;
}

/// Keep HLS rendition groups and headers while choosing only a video variant.
/// Opening the variant URL itself would silently lose external audio/subtitles.
String cinemaTVSelectHlsVariant(String manifest, Uri base, Uri selected) {
  final lines = manifest.split('\n');
  final remove = <int>{};
  for (var i = 0; i < lines.length; i++) {
    if (!lines[i].trim().startsWith('#EXT-X-STREAM-INF:')) continue;
    var next = i + 1;
    while (next < lines.length && lines[next].trim().isEmpty) {
      next++;
    }
    if (next >= lines.length || lines[next].trim().startsWith('#')) continue;
    if (base.resolve(lines[next].trim()) != selected) {
      remove.add(i);
      remove.add(next);
    }
  }
  return [
    for (var i = 0; i < lines.length; i++)
      if (!remove.contains(i)) lines[i],
  ].join('\n');
}

/// Reuse the probed video path while keeping its HLS rendition groups.
String cinemaPinMeasuredFullHDHls(
  String text,
  Uri base,
  CinemaMediaProbeResult? measured,
) {
  final variants = cinemaHlsVariants(text, base);
  if (variants.isEmpty) return text;
  if (measured != null && measured.matchesFullHD) {
    for (final uri in measured.hlsVariants) {
      if (variants.any((variant) => variant.uri == uri)) {
        return cinemaTVSelectHlsVariant(text, base, uri);
      }
    }
  }
  throw const FormatException('此清单已找不到实测 1080p 档位');
}
