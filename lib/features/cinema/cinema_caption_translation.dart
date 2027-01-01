import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'cinema_subtitle_plain.dart';
import 'cinema_external_subtitles.dart';

/// Translation runs on the playback device or its paired media server.
/// Missing models must not trigger a
/// system download, interrupt playback, or change the user's selected track.
class CinemaCaptionTranslation {
  static const _channel = MethodChannel('naku/subtitle-tools');

  static Future<bool> available() async {
    try {
      return await _channel
              .invokeMethod<bool>('canTranslateEnglishCaptions')
              .timeout(const Duration(seconds: 2)) ==
          true;
    } on Exception {
      return false;
    }
  }

  static Future<List<String>?> translateBatch(List<String> lines) => _channel
      .invokeListMethod<String>('translateEnglishCaptions', lines)
      .timeout(const Duration(seconds: 20));

  static Future<String?> chineseSrt(
    String source, {
    Future<List<String>?> Function(List<String>)? pairedBatch,
    required bool Function() current,
    required void Function(int) progress,
  }) async {
    if (!current() || source.length > 2000000) return null;
    final cues = source.length > 32768
        ? await compute(cinemaSubtitleCues, source)
        : cinemaSubtitleCues(source);
    if (cues.isEmpty || cues.length > 6000 || !current()) return null;
    final unique = cues.map((cue) => cue.text).toSet();
    final translations = <String, String>{};
    final batch = <String>[];
    var size = 0;

    Future<bool> flush() async {
      if (!current()) return false;
      final values = await (pairedBatch ?? translateBatch)(
        List.unmodifiable(batch),
      );
      if (!current() || values == null || values.length != batch.length) {
        return false;
      }
      for (var i = 0; i < values.length; i++) {
        final translated = cinemaPlainSubtitleText(values[i]).replaceAll(RegExp(r'\s+'), ' ').trim();
        if (translated.isEmpty || translated.contains('-->')) return false;
        translations[batch[i]] = translated;
      }
      progress(translations.length * 100 ~/ unique.length);
      batch.clear();
      size = 0;
      return true;
    }

    for (final line in unique) {
      final bytes = utf8.encode(line).length;
      if (bytes > 24576) return null;
      if ((batch.length == 48 || size + bytes > 24576) && !await flush()) {
        return null;
      }
      batch.add(line);
      size += bytes;
    }
    if (!await flush() || !current()) return null;
    return cinemaCuesToSrt([
      for (final cue in cues)
        CinemaSubtitleCue(cue.start, cue.end, translations[cue.text]!),
    ]);
  }
}
