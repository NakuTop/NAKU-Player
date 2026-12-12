import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'cinema_hls_ads.dart';

/// An edition-bound content clock. Only the digest leaves this device.
class CinemaContentAnchor {
  const CinemaContentAnchor(this.scope, this.positionMs, this.durationMs);
  final String scope;
  final int positionMs, durationMs;
  Map<String, dynamic> toJson() => {
    'scope': scope,
    'positionMs': positionMs,
    'durationMs': durationMs,
  };
  static CinemaContentAnchor? parse(Object? raw) {
    if (raw is! Map) return null;
    final scope = raw['scope'],
        position = raw['positionMs'],
        duration = raw['durationMs'];
    if (scope is! String ||
        !RegExp(r'^hls-v1:[a-f0-9]{64}$').hasMatch(scope) ||
        position is! int ||
        duration is! int ||
        duration <= 0 ||
        position < 0 ||
        position > duration)
      return null;
    return CinemaContentAnchor(scope, position, duration);
  }
}

class CinemaPlaybackCut {
  const CinemaPlaybackCut(this.scope, this.durationMs, this.breaks);
  final String scope;
  final int durationMs;
  final List<CinemaHlsAdBreak> breaks;

  CinemaContentAnchor? anchorAt(Duration media) {
    var time = media.inMicroseconds;
    for (final ad in breaks) {
      time -= (media.inMicroseconds - ad.start.inMicroseconds).clamp(
        0,
        (ad.end - ad.start).inMicroseconds,
      );
    }
    final ms = (time / 1000).round();
    return ms < 0 || ms > durationMs
        ? null
        : CinemaContentAnchor(scope, ms, durationMs);
  }

  Duration? restore(CinemaContentAnchor? anchor) {
    if (anchor == null ||
        anchor.scope != scope ||
        anchor.durationMs != durationMs ||
        anchor.positionMs < 0 ||
        anchor.positionMs > durationMs)
      return null;
    var position = Duration(milliseconds: anchor.positionMs);
    for (final ad in breaks) {
      if (position < ad.start) break;
      position += ad.end - ad.start;
    }
    return position;
  }

  static CinemaPlaybackCut? fromManifest(String text, Uri base) {
    if (text.length > 1048576 ||
        RegExp(
          r'^#EXT-X-(?:KEY|MAP|BYTERANGE|DATERANGE|GAP|PART|DEFINE|DISCONTINUITY-SEQUENCE|STREAM-INF|SKIP|I-FRAMES-ONLY)(?::|$)',
          multiLine: true,
        ).hasMatch(text))
      return null;
    final lines = text.split('\n').map((e) => e.trim()).toList();
    if (lines.first != '#EXTM3U' || !lines.contains('#EXT-X-ENDLIST'))
      return null;
    final breaks = cinemaHlsAdBreaks(text);
    if (lines
                .where(
                  (line) =>
                      line == '#EXT-X-CUE-OUT' ||
                      line.startsWith('#EXT-X-CUE-OUT:'),
                )
                .length !=
            breaks.length ||
        lines.where((line) => line == '#EXT-X-CUE-IN').length != breaks.length)
      return null;
    final ordered = StringBuffer();
    double start = 0;
    double? seconds;
    int range = 0;
    for (final line in lines) {
      if (line.startsWith('#EXTINF:')) {
        if (seconds != null) return null;
        seconds = double.tryParse(line.substring(8).split(',').first);
        if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        if (seconds == null) return null;
        final end = start + seconds;
        while (range < breaks.length &&
            breaks[range].end.inMicroseconds <= start * 1e6 + 1) {
          range++;
        }
        if (!(range < breaks.length &&
            start * 1e6 >= breaks[range].start.inMicroseconds - 1 &&
            end * 1e6 <= breaks[range].end.inMicroseconds + 1)) {
          final child = Uri.tryParse(line);
          if (child == null) return null;
          final uri = base.resolveUri(child);
          if (!{'http', 'https'}.contains(uri.scheme) ||
              uri.host.isEmpty ||
              uri.userInfo.isNotEmpty)
            return null;
          ordered.write('${(seconds * 1e6).round()}\t$uri\n');
        }
        start = end;
        seconds = null;
      }
    }
    if (seconds != null || ordered.isEmpty) return null;
    final hash = sha256.convert(utf8.encode(ordered.toString()));
    final omitted = breaks.fold<int>(
      0,
      (total, ad) => total + (ad.end - ad.start).inMicroseconds,
    );
    return CinemaPlaybackCut(
      'hls-v1:$hash',
      ((start * 1e6 - omitted) / 1000).round(),
      breaks,
    );
  }
}
