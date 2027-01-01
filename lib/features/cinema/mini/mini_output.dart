import '../cinema_video_metadata.dart';

// Only known backward-compatible profiles can feed a legacy decoder.
// A mislabeled or incomplete Dolby sample must not become plain HEVC
// when an intermediary drops the container's Dolby configuration.
bool miniColorSupported(int? profile, {required bool dolbyVision}) =>
    profile == null ||
    (profile > 0 && dolbyVision) ||
    const {7, 8, 9}.contains(profile);

/// Only decoder limits travel over the authenticated session, never the full
/// snapshot (identifiers, proxy configuration or network information).
class MiniOutputPolicy {
  MiniOutputPolicy(Object? caps) {
    if (caps is! Map) return;
    _dolbyVision = caps['dolbyVision'] == true;
    if (caps['hdr10'] is bool) _hdr10 = caps['hdr10'];
    if (caps['hlg'] is bool) _hlg = caps['hlg'];
    if (caps['channels'] == 6) _channels = 6;
    if (caps['audioLanguage'] case final String language) {
      _language = _languageKey(language);
    }
    final rates = caps['rates'];
    if (rates is Map) {
      for (final k in codecs) {
        final row = rates[k];
        if (row is! Map) continue;
        for (final name in const [
          'hdRate',
          'uhdRate',
          'hd10Rate',
          'uhd10Rate',
          'bitrate',
        ]) {
          final value = row[name];
          if (value is int &&
              (name == 'bitrate'
                  ? value >= 1000000 && value <= 2000000000
                  : value >= 24 && value <= 240)) {
            _rates[(k, name)] = value;
          }
        }
      }
    }
    for (final k in codecs) {
      final pair = caps[k];
      if (pair is List &&
          pair.length == 2 &&
          pair.every((v) => v is int && v >= 128 && v <= 16384)) {
        limits[k] = (pair[0] as int, pair[1] as int);
      }
    }
  }
  bool _dolbyVision = false;
  bool? _hdr10, _hlg;
  int _channels = 2;
  String _language = '';
  final _rates = <(String, String), int>{};
  bool acceptsTransfer(CinemaVideoMetadata v) {
    if (v.dvProfile != null && _dolbyVision) return true;
    if ((v.transfer == 16 || v.dvProfile == 7) && _hdr10 == false) return false;
    if (v.transfer == 18 && _hlg == false) return false;
    return true;
  }

  int? _limit(String codec, bool uhd, int? depth) {
    final key = uhd ? 'uhd' : 'hd';
    final ten = depth == 10 ? _rates[(codec, '${key}10Rate')] : null;
    return ten ?? _rates[(codec, '${key}Rate')];
  }

  // Profile 5 has no HDR10 base layer. Relabelling it HEVC or transcoding
  // with a generic YUV filter would keep the green/magenta cast.
  bool acceptsColor(int? profile) =>
      miniColorSupported(profile, dolbyVision: _dolbyVision);
  static const codecs = ['HEVC', 'AVC', 'AV1', 'VP9'];
  final limits = <String, (int, int)>{};
  bool? fits(String codec, int width, int height) {
    final limit = limits[codec];
    if (limit == null) return null;
    return width <= limit.$1 && height <= limit.$2;
  }

  String decide(
    String requested,
    CinemaVideoMetadata? measured, {
    bool motion = false,
    double? mbps,
  }) {
    if (requested == 'hd') return 'hd';
    final codec = measured?.codec
        .toUpperCase()
        .replaceAll('H.264', 'AVC')
        .replaceAll('H.265', 'HEVC');
    final width = measured?.width ?? 3840, height = measured?.height ?? 2160;
    final capable = codec == null ? null : fits(codec, width, height);
    final uhd = width > 1920 || height > 1088;
    final fps = measured?.frameRate;
    final limit = _limit(codec ?? '', uhd, measured?.bitDepth);
    final bitrate = _rates[(codec, 'bitrate')];
    if ((limit != null && fps != null && fps > limit + 0.01) ||
        (bitrate != null && mbps != null && mbps * 1e6 > bitrate)) {
      if (motion &&
          uhd &&
          fps != null &&
          fps >= 47 &&
          (_limit('AVC', false, 8) ?? 0) >= fps &&
          !const {16, 18}.contains(measured?.transfer) &&
          measured?.dvProfile == null) {
        return 'hd';
      }
      return fits('HEVC', width, height) == false ? 'hd' : 'hevc';
    }
    // A remux copies the source level unchanged. Some 4K-only decoders
    // reject Level 6 streams even when the actual picture fits the display.
    if (codec == 'HEVC' &&
        capable == true &&
        (width >= 3840 || height >= 2160) &&
        const {180, 183, 186}.contains(measured?.hevcLevelIdc) &&
        fits('HEVC', 3840, 2160) == true &&
        fits('HEVC', 7680, 4320) == false) {
      return 'hevc';
    }
    if (requested != 'hevc' &&
        capable != false &&
        (capable == true || !const {'AV1', 'VP9'}.contains(codec))) {
      return requested;
    }
    return fits('HEVC', width, height) == false ? 'hd' : 'hevc';
  }

  /// Actual encoder parameters are derived from the measured input, not
  /// network strings. Matching direct and remux paths never drop frames.
  MiniEncodePlan encode(String mode, CinemaVideoMetadata? video) {
    final hevc = mode == 'hevc';
    final uhd =
        hevc &&
        ((video?.width ?? 3840) > 1920 || (video?.height ?? 2160) > 1088);
    final hdr =
        const {16, 18}.contains(video?.transfer) || video?.dvProfile == 7;
    if (video != null &&
        (!acceptsTransfer(video) ||
            !acceptsColor(video.dvProfile) ||
            (mode != 'direct' && video.dvProfile == 5) ||
            (mode == 'hd' && (hdr || video.dvProfile == 8)))) {
      throw const FormatException('此输出无法保留片源色彩');
    }
    final use10 =
        hevc && (hdr || video?.bitDepth == 10 || video?.dvProfile == 8);
    final supported = _limit(hevc ? 'HEVC' : 'AVC', uhd, use10 ? 10 : 8);
    final fps = video?.frameRate;
    String? cadence;
    double rate = fps ?? 24;
    if (mode != 'remux' &&
        mode != 'direct' &&
        supported != null &&
        fps != null &&
        fps > supported + 0.01) {
      final reduced = fps / (fps / (supported + 0.01)).ceil();
      rate = reduced < 23 ? supported.toDouble() : reduced;
      // 59.940 -> 30000/1001, 50 -> 25. Preserve the source timeline.
      final ntsc = (rate * 1001 / 1000).round();
      final fractional = ntsc * 1000 / 1001;
      if ((rate - fractional).abs() < 0.012) {
        cadence = '${ntsc * 1000}/1001';
      } else if ((rate - rate.round()).abs() < 0.012) {
        cadence = '${rate.round()}';
      } else {
        cadence = rate.toStringAsFixed(4);
      }
    }
    CinemaAudioStream? selected;
    int best = -1000;
    for (final track in video?.audio ?? const <CinemaAudioStream>[]) {
      if (track.index < 0 || track.index > 63) continue;
      final score =
          ((_language.isNotEmpty && _languageKey(track.language) == _language)
              ? 40
              : 0) +
          (track.original ? 8 : 0) +
          (track.primary ? 4 : 0) -
          (track.commentary ? 100 : 0);
      if (score > best) {
        best = score;
        selected = track;
      }
    }
    final n = selected?.channels ?? 0;
    // Only copy explicitly compatible AAC. The TV may have a native Dolby
    // decoder which crashes on AC-3; other tracks stay in a safe AAC layout.
    final copy =
        selected != null &&
        selected.codec == 'A_AAC' &&
        n >= 1 &&
        n <= _channels;
    return MiniEncodePlan(
      cadence: cadence,
      gop: (rate * 2).round().clamp(2, 480),
      tenBit: use10,
      audio: selected?.index ?? 0,
      channels: _channels >= 6 && n >= 6 ? 6 : 2,
      copyAudio: copy,
    );
  }
}

String _languageKey(String raw) {
  final code = raw.toLowerCase().split(RegExp('[-_]')).first;
  return const {
        'chi': 'zh',
        'zho': 'zh',
        'cmn': 'zh',
        'eng': 'en',
        'jpn': 'ja',
        'kor': 'ko',
        'fra': 'fr',
        'fre': 'fr',
        'deu': 'de',
        'ger': 'de',
        'spa': 'es',
      }[code] ??
      code;
}

class MiniEncodePlan {
  const MiniEncodePlan({
    this.cadence,
    this.gop = 48,
    this.tenBit = false,
    this.audio = 0,
    this.channels = 2,
    this.copyAudio = false,
  });
  final String? cadence;
  final int gop, audio, channels;
  final bool tenBit, copyAudio;

  List<String> filters(String mode) {
    final filters = [
      if (cadence != null) 'fps=$cadence',
      if (mode == 'hd')
        'scale=w=min(1920\\,iw):h=min(1080\\,ih):force_original_aspect_ratio=decrease:force_divisible_by=2',
    ];
    return filters.isEmpty ? [] : ['-vf', filters.join(',')];
  }
}
