import 'dart:io';

import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_media_identity.dart';

bool get cinemaMacSubtitles => Platform.isMacOS && !NakuDevice.isTV;

// Language tags in MKVs and public catalogs can be ISO, BCP-47, script names
// or bilingual release labels. They are hints only, never proof of dialogue.
final _chinese = RegExp(
  r'中文|汉语|漢語|简体|簡體|繁体|繁體|简中|簡中|繁中|简英|簡英|繁英|中字|中英|英中|国语|國語|普通话|普通話|粤语|粵語|'
  r'(?<![a-z])(?:chinese|mandarin|cantonese|yue|cmn|zh(?:o|t|s|e|cn|tw|hans|hant)?|chi|chs|cht|hans|hant)(?:eng?|jpn|spa|kor)?(?![a-z])',
  caseSensitive: false,
);
final _simplified = RegExp(
  r'简体|簡體|简中|簡中|简英|簡英|simplified|(?<![a-z])(?:chs|zhs|hans|zh[ ._-]?cn)(?:eng?)?(?![a-z])',
  caseSensitive: false,
);
final _traditional = RegExp(
  r'繁体|繁體|繁中|繁英|traditional|(?<![a-z])(?:cht|zht|hant|zh[ ._-]?(?:tw|hk))(?:eng?)?(?![a-z])',
  caseSensitive: false,
);
final _partial = RegExp(
  r'forced|signs(?: and songs)?|commentary|强制|強制|仅标识|僅標識|评论|評論|仅特效|僅特效|仅招牌|僅招牌|仅标牌|僅標牌|仅台标|僅台標|招牌字幕|特效字幕专用|songs? only|lyrics only|foreign parts only',
  caseSensitive: false,
);

bool cinemaMacChineseLabel(String label) => _chinese.hasMatch(label);

int cinemaMacChineseTrackRank(String language, String title) {
  final label = '$language $title';
  if (!_chinese.hasMatch(label) || _partial.hasMatch(label)) return 0;
  if (_simplified.hasMatch(label)) return 3;
  return _traditional.hasMatch(label) ? 1 : 2;
}

String cinemaMacChineseVariant(String name) {
  if (_simplified.hasMatch(name)) return '简体中文';
  if (_traditional.hasMatch(name)) return '繁体中文';
  return '中文';
}

/// Only reuse aliases for this work and season. Keep media locations and
/// release filenames out of catalog requests, even for an imported library.
List<String> cinemaMacSubtitleAliases(
  Iterable<String> names, {
  required int? season,
}) {
  final selected = <String>{};
  for (final raw in names) {
    if (raw.length > 160 ||
        RegExp(
          r'[/\\?&=]|(?:magnet|https?|file):|\.(?:mkv|mp4|mov|m3u8|srt|ass|ssa|vtt)\b|[\x00-\x1f]',
          caseSensitive: false,
        ).hasMatch(raw)) {
      continue;
    }
    final scope = cinemaSeasonName(raw);
    if (scope != null && scope.number != season) continue;
    final name = (scope?.work ?? raw)
        .replaceFirst(RegExp(r'\s*[（(](?:台|臺|港|大陆|中国大陆)[）)]$'), '')
        .trim();
    if (name.isNotEmpty) selected.add(name);
    if (selected.length >= 8) break;
  }
  return selected.toList(growable: false);
}

/// Leave space for both scripts when providers list many regional aliases.
List<String> cinemaMacSubtitleSearchNames(Iterable<String> names) {
  final byKey = <String, String>{};
  for (final name in names) {
    final key = cinemaMediaTitleKey(name);
    if (key.isNotEmpty) byKey.putIfAbsent(key, () => name);
  }
  final all = byKey.values;
  final han = all.where((name) => RegExp(r'[\u3400-\u9fff]').hasMatch(name));
  final latin = all.where((name) => RegExp(r'^[a-zA-Z0-9]').hasMatch(name));
  return {...han.take(1), ...latin.take(1), ...all}.take(3).toList();
}

/// An exact slash-separated alternate title, or two complete names joined
/// before a release tag, can identify a bilingual package. Substrings cannot.
bool cinemaMacBilingualRelease(
  String label,
  Set<String> titles, {
  required bool package,
}) {
  final alternate = package
      ? label.split('/')
      : [label.split(RegExp(r'[/\\]')).last];
  for (final part in alternate) {
    final name = part
        .replaceFirst(RegExp(r'^(?:\s*[【\[][^】\]]{1,60}[】\]])+\s*'), '')
        .split(
          RegExp(
            r'(?:[ ._(-]+|(?<=[\u3400-\u9fff]))(?=(?:19|20)\d\d(?!\d)|s\d{1,2}(?:e\d+)?\b|\d{3,4}p\b|第\s*[\d一二三四五六七八九十]+\s*季)',
            caseSensitive: false,
          ),
        )
        .first;
    for (final title in name.split(
      RegExp(r'[ ._-]+a[ ._-]*k[ ._-]*a[ ._-]+', caseSensitive: false),
    )) {
      final key = cinemaMediaTitleKey(title);
      if (titles.contains(key)) return true;
      for (final prefix in titles) {
        if (key.startsWith(prefix) &&
            titles.contains(key.substring(prefix.length))) {
          return true;
        }
      }
    }
  }
  return false;
}

/// A movie remake must not inherit another year's subtitles merely because
/// its translated title is identical. Ignore numbers at the start of a title.
bool cinemaMacMovieYearMatches(String release, String year) {
  final expected = cinemaCatalogYear(year);
  if (!RegExp(r'^(?:19|20)\d{2}$').hasMatch(expected)) return true;
  final years = RegExp(r'(?<!\d)((?:19|20)\d{2})(?!\d)')
      .allMatches(release)
      .where(
        (match) => RegExp(
          r'[a-zA-Z\u3400-\u9fff]',
        ).hasMatch(release.substring(0, match.start)),
      );
  return years.isEmpty || years.any((match) => match[1] == expected);
}
