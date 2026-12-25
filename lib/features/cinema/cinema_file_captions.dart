import 'dart:io';
import 'package:flutter/foundation.dart';
import 'cinema_macos_subtitles.dart';
import 'cinema_online_subtitles.dart';

String? _verifiedFile(String path) {
  const limit = 2 << 20;
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final input = File(path).openSync();
    try {
      final bytes = input.readSync(limit + 1);
      if (bytes.isEmpty || bytes.length > limit) return null;
      final text = CinemaOnlineSubtitles.decodeSubtitle(bytes);
      return cinemaVerifiedChineseDialogue(text) ? text : null;
    } finally {
      input.closeSync();
    }
  } on Exception {
    return null;
  }
}

/// Read only siblings of this downloaded original, never subtitles from
/// arbitrary neighbouring episodes or links to another directory.
Future<({String name, String text})?> cinemaFileCaptionCompanion(
  String video,
) async {
  final movie = File(video);
  final filename = movie.uri.pathSegments.last;
  final end = filename.lastIndexOf('.');
  if (end <= 0) return null;
  final stem = filename.substring(0, end).toLowerCase();
  final ext = RegExp(r'\.(?:srt|vtt|ass|ssa)$', caseSensitive: false);
  final suffix = RegExp(
    r'^(?:[ ._\[\]()-]|\b(?:zh|zho|chs|cht|chi|chinese|hans|hant|cn|tw|hk|simplified|traditional|eng|en)\b|简体|簡體|繁体|繁體|中英|中文|英中|简中|簡中|繁中|双语|雙語)+$',
    caseSensitive: false,
  );
  final choices = <({String path, String name, int score})>[];
  try {
    await for (final entry in movie.parent.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (!ext.hasMatch(name)) continue;
      final base = name.replaceFirst(ext, '').toLowerCase();
      if (!base.startsWith(stem)) continue;
      final tail = base.substring(stem.length).replaceAll('_', ' ');
      if (tail.isNotEmpty &&
          (!RegExp(r'^[ .\[(-]').hasMatch(tail) || !suffix.hasMatch(tail))) {
        continue;
      }
      final score = tail.isEmpty ? 2 : cinemaMacChineseTrackRank('', tail);
      if (score > 0) choices.add((path: entry.path, name: name, score: score));
    }
  } on FileSystemException {
    return null;
  }
  choices.sort((a, b) => b.score.compareTo(a.score));
  for (final item in choices.take(6)) {
    final text = await compute(_verifiedFile, item.path);
    if (text != null) return (name: item.name, text: text);
  }
  return null;
}
