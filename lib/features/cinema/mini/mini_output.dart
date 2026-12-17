import '../cinema_video_metadata.dart';

/// Only decoder limits travel over the authenticated session, never the full
/// snapshot (identifiers, proxy configuration or network information).
class MiniOutputPolicy {
  MiniOutputPolicy(Object? caps) {
    if (caps is! Map) return;
    for (final k in codecs) {
      final pair = caps[k];
      if (pair is List &&
          pair.length == 2 &&
          pair.every((v) => v is int && v >= 128 && v <= 16384)) {
        limits[k] = (pair[0] as int, pair[1] as int);
      }
    }
  }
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
    if (requested != 'hevc' &&
        capable != false &&
        (capable == true || !const {'AV1', 'VP9'}.contains(codec))) {
      return requested;
    }
    return fits('HEVC', width, height) == false ? 'hd' : 'hevc';
  }
}
