import 'cinema_original_match.dart';

final _text = RegExp(r'\.(?:srt|ass|ssa|vtt)$', caseSensitive: false);
final _translation = RegExp(
  r'(?:^|[. _\-\[(])(?:zh(?:[-_](?:hans|hant|cn|tw|hk))?|chs|cht|ch[is]|zho|chinese|sc|tc)(?:$|[. _\-\])])|简体|簡體|繁體|繁体|中文|双语|中英|简英|英中',
  caseSensitive: false,
);

bool isCloudSubtitleEntry(Map row) {
  final name = row['file_name'];
  if (name is! String ||
      name.length > 255 ||
      name.contains(RegExp(r'[/\\\x00-\x1f]')) ||
      row['fid'] is! String)
    return false;
  if (row['dir'] == true) {
    return RegExp(
      r'^(?:字幕|中文字幕|外挂字幕|subs?|subtitles?)$',
      caseSensitive: false,
    ).hasMatch(name);
  }
  final size = row['size'];
  return size is int && size > 0 && size <= 2 << 20 && _text.hasMatch(name);
}

/// Only choose a companion of the selected release or an independently
/// matching, dated work. A language tag alone cannot establish identity.
List<Map> cloudSubtitleCandidates(
  OriginalWork work,
  String movie,
  Iterable<Map> rows,
) {
  if (work.show != null) return [];
  String stem(String name) =>
      name.substring(0, name.lastIndexOf('.')).toLowerCase();
  if (!movie.contains('.')) return [];
  final base = stem(movie);
  final result = <({int rank, Map row})>[];
  for (final row in rows) {
    if (!isCloudSubtitleEntry(row) || row['dir'] == true) continue;
    final name = row['file_name'] as String;
    final title = stem(name);
    if (RegExp(
      r'强制|強制|片段|预告|花絮|注释|\b(?:commentary|forced|trailer|signs)\b',
      caseSensitive: false,
    ).hasMatch(title))
      continue;
    final ep = originalEpisode(title);
    if (work.series
        ? ep.episode != work.episode ||
              ep.season != null && ep.season != work.season
        : ep.episode != null || ep.season != null)
      continue;
    final same =
        title == base ||
        title.startsWith('$base.') ||
        title.startsWith('$base ') ||
        title.startsWith('$base[');
    if (!same) {
      final dated = RegExp(r'(?<!\d)((?:19|20)\d{2})(?!\d)').firstMatch(title);
      if (dated == null ||
          !work.years.contains(dated[1]) ||
          !work.keys.contains(originalNameKey(title.substring(0, dated.start))))
        continue;
    }
    final zh = _translation.hasMatch(title);
    if (!zh &&
        RegExp(
          r'(?:^|[. _-])(?:eng?|english|jpn|ja|fra|de|it|es|ko)$',
        ).hasMatch(title))
      continue;
    result.add((
      rank: (same ? 4 : 0) + (zh ? 2 : 0) + (name.endsWith('.srt') ? 1 : 0),
      row: row,
    ));
  }
  result.sort((a, b) => b.rank.compareTo(a.rank));
  return result.map((item) => item.row).toList();
}
