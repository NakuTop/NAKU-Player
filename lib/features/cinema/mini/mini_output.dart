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

  String decide(String requested, CinemaVideoMetadata? measured) {
    if (requested == 'hd') return 'hd';
    final codec = measured?.codec
        .toUpperCase()
        .replaceAll('H.264', 'AVC')
        .replaceAll('H.265', 'HEVC');
    final width = measured?.width ?? 3840, height = measured?.height ?? 2160;
    final capable = codec == null ? null : fits(codec, width, height);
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
}
