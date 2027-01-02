import 'cinema_bluray.dart';
import 'cinema_original_match.dart';
import 'cinema_media_identity.dart';

final _han = RegExp(r'[\u3400-\u9fff]');
final _kana = RegExp(r'[\u3040-\u30ff]');
final _native = RegExp(r'[\u3040-\u30ff\uac00-\ud7af]');
final _latin = RegExp('[a-zA-Z]');
final _nonFilm = RegExp(
  r'花絮|预告|預告|剧评|解说|影评|专辑|演唱会|原声|原聲|配乐|音乐集|广播剧|有声书|純音樂|纯音乐|插曲|片段|写真|合集|合辑|三部曲|全集|全系列|系列电影|(?:^|[^a-z])(?:music video|m4a|ost|soundtrack|mp3|epub|audiobook|trilogy|collection|sample|trailer|teaser)(?![a-z])',
  caseSensitive: false,
);
final _filmYear = RegExp(r'(?<!\d)((?:18|19|20)\d\d)(?!\d)');
final _collection = RegExp(
  r'系列电影|系列電影|合集|合辑|合輯|全集|全系列|[二三四五六七八九十\d]部曲|\b(?:collection|trilogy|box[ ._-]?set)\b',
  caseSensitive: false,
);
final _seasonSpan = RegExp(
  r'(?:第\s*)?([0-9一二三四五六七八九十两兩]{1,3})\s*(?:季\s*)?[-–—~至到]\s*(?:第\s*)?([0-9一二三四五六七八九十两兩]{1,3})\s*季',
);
final _skipListing = RegExp(
  r'音频|原声带|原聲帶|音乐|专辑|全集解说|有声书|演唱会|解说|花絮|影评|\b(?:ost|soundtrack|audiobook|teaser|trailer)\b',
  caseSensitive: false,
);
final _leadingLabel = RegExp(
  r'^(?:(?:[\s\p{So}\uFE0F]+)|(?:(?:【标题】\s*[:：]?\s*|(?:标题|资源名称|影片名称|片名|名称|电影)\s*[:：]\s*))|(?:[\[【](?:电影|影视|动画电影|动画|原盘|修复版|剧集|资源|夸克网盘|夸克|高清|4K|UHD|蓝光|豆瓣\s*TOP\s*\d{1,4})[\]】]))+',
  unicode: true,
  caseSensitive: false,
);

// Only title text may leave the app, including on the local helper's
// second pass. Check the raw value before normalizing control characters.
final _privateListingText = RegExp(
  r'://|[\x00-\x1f]|提取码|口令|密码|访问码|\b(?:cookie|token)\s*[:=]',
  caseSensitive: false,
);
bool _queryTitle(String text) =>
    text.length <= 150 && !_privateListingText.hasMatch(text);

/// A Chinese alias must retain a query slot even when metadata supplies several
/// international titles first. Keep the actual title spelling for the index.
List<String> cloudQueryNames(OriginalWork work, {bool supplemental = false}) {
  final seen = <String>{};
  final choices = <String>[];
  for (final raw in work.names) {
    if (!_queryTitle(raw)) continue;
    final clean = cinemaIdentityTypography(
      raw,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (originalNameKey(clean).isNotEmpty &&
        seen.add(cinemaPunctuationKey(clean))) {
      choices.add(clean);
    }
  }
  if (choices.isEmpty) return [];

  // The bundled worker gives the first queries the widest catalogue coverage.
  // Preserve unsuffixed names for season packs, and reserve a slot per script.
  final chinese = choices.where(
    (s) => _han.hasMatch(s) && !_native.hasMatch(s),
  );
  final latin = choices
      .where(
        (s) => _latin.hasMatch(s) && !_han.hasMatch(s) && !_native.hasMatch(s),
      )
      .firstOrNull;
  final native = choices.where(_native.hasMatch).firstOrNull;
  final ordered = <String>{
    if (supplemental) choices.first,
    if (supplemental && choices.length > 1) choices[1],
    ?chinese.firstOrNull,
    if (supplemental) ?native,
    ?latin,
    ?native,
  };
  if (ordered.isEmpty) ordered.add(choices.first);
  final primary = ordered.first;
  // Only broaden literal searches. Do not introduce fragments as work aliases
  // or join digits across punctuation (e.g. "11.2" and "112").
  final punctuation = RegExp(
    r'(?<=\d)([\s\p{P}]+)(?=\d)|[\s\p{P}]+',
    unicode: true,
  );
  String plain(String title) {
    final space = _han.hasMatch(title) && !_latin.hasMatch(title) ? '' : ' ';
    return title.replaceAllMapped(punctuation, (m) => m[1] ?? space).trim();
  }

  final base = plain(primary);
  ordered.add(base);
  final season = work.season;
  if (season != null) {
    if (supplemental) {
      // Include the bare series for multi-season packs; keep the episode
      // and season on OriginalWork for the actual file checks.
      final stem = choices
          .where(
            (s) =>
                originalNameKey(s).length >= 2 &&
                '${originalNameKey(s)}$season' == originalNameKey(primary),
          )
          .firstOrNull;
      if (stem != null) {
        ordered.add(stem);
        if (season >= 1 && season <= 99) {
          ordered.add('$stem第${cinemaChineseSeasonNumber(season)}季');
          ordered.add('$stem S${season.toString().padLeft(2, '0')}');
        }
        return ordered.take(6).toList();
      }
    }
    final code = 'S${season.toString().padLeft(2, '0')}';
    if (base.length < 140) ordered.add('$base $code');
    final localized =
        chinese.isNotEmpty && base.length < 140 && season >= 1 && season <= 99;
    if (localized) ordered.add('$base第${cinemaChineseSeasonNumber(season)}季');
    if (latin != null && latin.length < 140) {
      ordered.add('${plain(latin)} $code');
    }
    ordered.addAll(chinese.skip(1).take(1));
    if (localized) ordered.add('$base第$season季');
  } else {
    ordered.addAll(chinese.skip(1).take(1));
    if (base.length < 140 && !originalQualityLabel(base)) {
      if (supplemental) {
        final premiere = work.years.singleOrNull;
        if (premiere != null && !base.contains(premiere)) {
          ordered.add('$base $premiere');
        }
      } else {
        ordered.add('$base 4K');
      }
    }
    if (latin != null) ordered.add(plain(latin));
  }
  if (!supplemental && !work.series && work.show == null) {
    ordered.addAll(_discoveryParts(primary));
  }
  ordered.addAll(choices);
  // Short film names often fill the result page with unrelated titles. Use a
  // spare slot for the verified premiere only, never a series or reissue year.
  final year = work.years.singleOrNull;
  if (ordered.length < 6 &&
      !work.series &&
      work.show == null &&
      year != null &&
      year.length == 4 &&
      _filmYear.hasMatch(year) &&
      base.runes.length <= 4 &&
      !base.contains(year)) {
    ordered.add('$base $year');
  }
  return ordered.take(6).toList();
}

// Only discovery uses a shortened franchise name or a subtitle. Neither
// enters OriginalWork.keys or proves the identity of a playable member.
final _plainSequel = RegExp(r'^(.{2,47}[\u3400-\u9fff])\s*([2-9]|[1-9]\d)$');
final _numberedFilm = RegExp(r'^(.{2,48}?)([1-9]\d?)\s*[:：]\s*(.{2,64})$');
final _chapterOnly = RegExp(
  r'^第?[零一二三四五六七八九十百0-9]+[部季集篇章]$|^(?:剧场版|特别篇|最终章|大结局)$',
);

List<String> _discoveryParts(String raw) {
  final title = cinemaIdentityTypography(raw);
  if (!_han.hasMatch(title) || title.length > 120 || title.contains('://')) {
    return const [];
  }
  final split = title.lastIndexOf(':');
  if (split < 2) {
    final stem = _plainSequel.firstMatch(title)?[1];
    return stem == null ? const [] : [stem];
  }
  final episode = _numberedFilm.firstMatch(title);
  final subtitle = title.substring(split + 1).trim();
  final parent = (episode?[1] ?? title.substring(0, split)).trim();
  return [
    if (originalNameKey(subtitle).length >= 3 &&
        !_chapterOnly.hasMatch(subtitle))
      subtitle,
    if (originalNameKey(parent).length >= 3 && _han.hasMatch(parent)) parent,
  ];
}

// Give season-pack and UHD terminology a second pass only after
// directory inspection produced no usable episode. These are discovery
// queries and never relax OriginalWork matching.
List<String> cloudRetryNames(
  OriginalWork work,
  List<String> names, {
  bool supplemental = false,
}) {
  if (names.isEmpty) return const [];
  final base = names.first;
  final season = work.season;
  final other = names
      .skip(1)
      .where((s) => !originalQualityLabel(s))
      .firstOrNull;
  if (supplemental) {
    // Query an untried translation and the parent series for catalogue
    // collections. A retrieval fragment is never added as a playback alias.
    final untried = work.names.where(
      (s) =>
          s.length >= 2 &&
          s.length <= 120 &&
          _queryTitle(s) &&
          !names.contains(cinemaIdentityTypography(s).trim()),
    );
    final native = names.where(_native.hasMatch).firstOrNull;
    final local = base
        .split(
          RegExp(
            r'[:：丨|·]|\s+(?:特别篇|特別篇|特別編|SP\b)|第\s*[一二三四五六七八九十两0-9]+\s*季',
            caseSensitive: false,
          ),
        )
        .first
        .trim();
    final candidates = <String>{
      // Give the original spelling the largest search budget on retry.
      // A parent used here is never itself file-identity evidence.
      if (local != base && local.runes.length >= 3) local,
      ...untried.take(1),
      ?native,
      ?other,
      ...untried.skip(1),
      if (season != null) '$base 全集',
      ...names.skip(2).where((s) => !s.contains(RegExp(r'\bS\d+\b'))),
      base,
      // An optional, separate query if there is space. No quality constraint
      // is ever added to the original literal names.
      if (season == null) '$base 1080p',
    };
    return candidates.where((s) => s.length <= 150).take(6).toList();
  }
  final split = !work.series && work.show == null
      ? _discoveryParts(base)
      : const <String>[];
  // Leading terms reach more independent catalogues. Rotate in a real
  // translated title that did not get a slot, then a low-coverage spelling.
  // These terms never change the set used to identify a playable file.
  final aliases = <String, String>{};
  final first = names.map(cinemaPunctuationKey).toList();
  for (final raw in work.names) {
    if (!_queryTitle(raw)) continue;
    final name = cinemaIdentityTypography(
      raw,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    final key = cinemaPunctuationKey(name);
    if (key.runes.length < 2 ||
        originalQualityLabel(name) ||
        first.take(2).contains(key)) {
      continue;
    }
    aliases.putIfAbsent(key, () => name);
  }
  final untried = aliases.keys.where((k) => !first.contains(k));
  final alternatives = <String>{
    for (final key in untried)
      if (_han.hasMatch(aliases[key]!)) aliases[key]!,
    for (final key in untried) aliases[key]!,
    for (final key in first.skip(4).followedBy(first.skip(2)))
      if (aliases.containsKey(key)) aliases[key]!,
  };
  final episode = work.episode;
  final series = season != null && work.show == null;
  final code = series ? 'S${season.toString().padLeft(2, '0')}' : '';
  final queries = <String>{
    ...alternatives.take(1),
    ...split,
    ?other,
    if (series) ...[
      '$base 全集',
      if (episode != null && episode > 0 && episode <= 9999)
        '$base ${code}E${episode.toString().padLeft(2, '0')}',
      '$base $code',
    ],
    if (!series) ...alternatives.skip(1).take(1),
    '$base 2160p',
    if (work.show == null && !series) '$base UHD',
    if (work.show == null && base.length < 128) '$base BluRay 1080p',
    base,
    if (series) '$base 全$season季',
    ...alternatives,
    ...names.skip(2),
  };
  final used = <String>{};
  return queries
      .where((s) => _queryTitle(s) && used.add(s.toLowerCase()))
      .take(6)
      .toList();
}

// Descriptive resolution tokens are not proof of picture size. For the
// supplemental lane only, compare identity after removing those tokens,
// keeping dates, season numbers, part labels and all unrelated text intact.
final _supplementalResolution = RegExp(
  r'(?<![a-z0-9])(?:(?:240|288|320|360|480|540|576|720|1080|1440)[pi]|(?:320|512|640|704|720|768|854|960|1024|1280|1366|1440|1920|2048|2560)\s*[x×]\s*\d{3,4}|FHD)(?![a-z0-9])',
  caseSensitive: false,
);
String cloudSupplementalIdentity(String path) {
  final parts = cinemaIdentityTypography(path).split('/');
  final result = <String>[];
  for (final (i, part) in parts.indexed) {
    if (!_supplementalResolution.hasMatch(part)) {
      result.add(part);
      continue;
    }
    final extension = cloudSupplementalMember(part)
        ? part.substring(part.lastIndexOf('.'))
        : '';
    final stem = part
        .substring(0, part.length - extension.length)
        .replaceAll(_supplementalResolution, ' ')
        .replaceAll(RegExp(r'[\[【(]\s*[\]】)]'), ' ')
        .replaceFirst(RegExp(r'[ ._-]+$'), '')
        .trim();
    // A quality-only folder can be omitted. Never discard a file or
    // substitute a different movie name for an unnamed member.
    if (stem.isNotEmpty || i == parts.length - 1) result.add('$stem$extension');
  }
  return result.join('/');
}

final _supplementMember = RegExp(
  r'\.(?:mp4|m4v|mov|mkv|webm|rmvb|rm|avi)$',
  caseSensitive: false,
);
bool cloudSupplementalMember(String name) => _supplementMember.hasMatch(name);

final _partName = RegExp(
  r'^((?:第\s*[0-9零一二三四五六七八九十百两兩]+\s*[集话話]|(?:s\d{1,2})?ep?\d{1,4}|\d{1,3})[ ._-]*[（(【\[]?)([上下])([)）】\]]?(?:半集|篇)?\.(?:mp4|m4v|mov|mkv|webm|rmvb|rm|avi))$',
  caseSensitive: false,
);
({int number, String pair})? cloudSupplementPart(String name) {
  if (!name.contains('上') && !name.contains('下')) return null;
  final normalized = cloudSupplementalIdentity(name);
  final m = _partName.firstMatch(normalized);
  if (m == null) return null;
  // Inspect without the rendition tag but retain it in the pair key. Do not
  // let an isolated 720p upper half inherit a different encode's lower half.
  return (
    number: m[2] == '上' ? 1 : 2,
    pair: name.replaceFirst(m[2]!, '').toLowerCase(),
  );
}

/// A complete page needs one upper and one lower file of the exact same
/// episode, naming scheme and container. Neither part can stand alone.
Set<String> cloudSupplementPairs(Iterable<String> files) {
  final counts = <String, List<int>>{};
  for (final name in files) {
    final split = cloudSupplementPart(name);
    if (split != null) {
      (counts[split.pair] ??= [0, 0])[split.number - 1]++;
    }
  }
  return {
    for (final entry in counts.entries)
      if (entry.value[0] == 1 && entry.value[1] == 1) entry.key,
  };
}

final _yearFirst = RegExp(r'^[【(\[]?((?:18|19|20)\d\d)[】)\]]?[ ._-]+(.+)$');
final _minutes = RegExp(
  r'[ ._-]+[1-9]\d{0,2}\s*(?:分钟|分鐘|min(?:utes?)?)$',
  caseSensitive: false,
);

/// Anthology files are often named "YYYY.Title_Alternate.N分钟". Accept only
/// a known release year followed by a complete alias. An unrecognised second
/// title is allowed only for a single timed film, never a sequel or episode.
bool cloudYearFirstFilm(OriginalWork work, String name) {
  if (work.series || work.show != null || !cloudSupplementalMember(name)) {
    return false;
  }
  final stem = name
      .substring(0, name.lastIndexOf('.'))
      .replaceFirst(_videoSuffix, '');
  if (_namedSpecial(work, stem)) return true;
  final match = _yearFirst.firstMatch(stem);
  if (match == null || !work.years.contains(match[1])) return false;
  final timed = _minutes.hasMatch(match[2]!);
  final title = cinemaMediaBaseTitle(match[2]!.replaceFirst(_minutes, ''));
  if (work.keys.contains(originalNameKey(title))) return true;
  final aliases = title.split('_');
  if (aliases.length != 2 ||
      !work.keys.contains(originalNameKey(aliases.first))) {
    return false;
  }
  final alternate = aliases.last.trim();
  if (work.keys.contains(originalNameKey(alternate))) return true;
  return timed &&
      RegExp(r'^[\u3400-\u9fff]{2,28}$').hasMatch(alternate) &&
      !RegExp(
        r'续|續|后传|後傳|前传|外传|特别|特別|第|部曲|片段|预告|解说|剪辑|版本|重制|花絮|^[一二三四五六七八九十]+$',
      ).hasMatch(alternate);
}

bool cloudSupplementalFeature(OriginalWork work, String path) {
  if (path.length > 1600 ||
      originalExcludedRelease(path) ||
      _extraMember.hasMatch(path) ||
      _skipListing.hasMatch(path)) {
    return false;
  }
  final file = path.split('/').last;
  if (!cloudSupplementalMember(file)) return false;
  final normalized = cloudSupplementalIdentity(file);
  if (work.series) {
    return !_extraEpisode.hasMatch(path) &&
        (work.years.isEmpty ||
            !_filmYear
                .allMatches(normalized)
                .any(
                  (m) =>
                      !work.years.contains(m[1]) &&
                      !work.names.any((n) => n.contains(m[1]!)),
                ));
  }
  if (cloudNonFeature(normalized)) {
    return false;
  }
  // An explicit year in a member must not be overruled by a search result.
  // Ignore the numbers that are part of a verified movie title itself.
  final bare = normalized
      .substring(0, normalized.lastIndexOf('.'))
      .replaceFirst(_videoSuffix, '');
  if (_namedSpecial(work, bare)) return true;
  if (originalEpisode(normalized) != (season: null, episode: null)) {
    return false;
  }
  if (work.keys.contains(originalNameKey(bare))) return true;
  return !_filmYear
      .allMatches(normalized)
      .any(
        (m) =>
            !work.years.contains(m[1]) &&
            !work.names.any((n) => n.contains(m[1]!)),
      );
}

final _completePack = RegExp(
  r'^(?:全\s*([1-9]\d{0,3})\s*集|([1-9]\d{0,3})\s*集全|全集|complete)(?=$|[ +.丨|【])',
  caseSensitive: false,
);

/// Older single-season releases often name their directory using a premiere
/// and "全12集" and the actual file simply "03.mp4". Both the pack and the
/// episode coordinate must match. Do not borrow the listing from another
/// programme, a conflicting parent, a special or a second season.
bool cloudSupplementalPack(OriginalWork work, String path, String listing) {
  if (work.show != null ||
      work.season != 1 ||
      work.episode == null ||
      work.episode! < 1 ||
      work.years.isEmpty ||
      work.episodeCount > 0 && work.episode! > work.episodeCount) {
    return false;
  }
  final parts = path.split('/').where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return false;
  final leaf = parts.removeLast();
  if (!cloudSupplementalMember(leaf)) return false;
  final split = _partName.firstMatch(leaf);
  // Parse the coordinate alone; the source extension and part remain intact.
  final stem = split != null
      ? split[1]!.replaceFirst(RegExp(r'[ ._（(【\[-]+$'), '')
      : leaf.substring(0, leaf.lastIndexOf('.'));
  final member = _numberedMember.firstMatch('$stem.mp4');
  if (member == null ||
      member[1] != null && originalNumber(member[1]) != 1 ||
      originalNumber(member[2] ?? member[3] ?? member[4] ?? member[5]) !=
          work.episode) {
    return false;
  }
  if (parts.any(
    (part) => _extraEpisode.hasMatch(part) || _seasonLabel.hasMatch(part),
  )) {
    return false;
  }
  final folder = parts.isEmpty
      ? ''
      : cinemaMediaBaseTitle(parts.last)
            .replaceFirst(RegExp(r'^[A-Za-z][-_.]'), '')
            .replaceFirst(RegExp(r'[【\[]\d{4}-\d{2}-\d{2}[】\]]$'), '');
  final folderYear = _filmYear.allMatches(folder).singleOrNull;
  final datedFolder =
      folderYear != null &&
      work.years.contains(folderYear[1]) &&
      work.keys.contains(
        originalNameKey(folder.substring(0, folderYear.start)),
      ) &&
      originalNameKey(folder.substring(folderYear.end)).isEmpty;
  var label =
      folder.isEmpty ||
          datedFolder ||
          work.keys.contains(originalNameKey(folder))
      ? cloudSupplementalIdentity(listing)
      : folder;
  final first = _yearFirst.firstMatch(label);
  if (first != null) {
    final pack = RegExp(
      r'[ ._-]+(?:全\s*\d+\s*集|\d+\s*集全|全集|complete)$',
      caseSensitive: false,
    ).firstMatch(first[2]!);
    if (pack == null) return false;
    final title = first[2]!.substring(0, pack.start);
    label = '$title (${first[1]}) ${pack[0]}';
  }
  final dated = _filmYear.allMatches(label).singleOrNull;
  if (dated == null ||
      !work.years.contains(dated[1]) ||
      _skipListing.hasMatch(label) ||
      _extraEpisode.hasMatch(label) ||
      _seasonLabel.hasMatch(label) ||
      _seasonSpan.hasMatch(label)) {
    return false;
  }
  final title = label.substring(0, dated.start);
  if (work.matchRelease('$title S01E${work.episode}', tagged4K: true) !=
      false) {
    return false;
  }
  final pack = _completePack.firstMatch(
    label.substring(dated.end).replaceFirst(RegExp(r'^[ ._()【】\[\]-]+'), ''),
  );
  if (pack == null) return false;
  final total = int.tryParse(pack[1] ?? pack[2] ?? '') ?? work.episodeCount;
  return total >= work.episode! &&
      (work.episodeCount <= 0 || total == work.episodeCount);
}

bool cloudNonFeature(String name) =>
    _nonFilm.hasMatch(name) ||
    originalExcludedRelease(name) ||
    // FLAC is a common soundtrack codec in a video release.
    RegExp(r'(?:^|[^a-z])flac(?![a-z])', caseSensitive: false).hasMatch(name) &&
        !originalVideoFilename(name) &&
        !originalQualityLabel(name);

/// Exact title and year for reporting directory metadata only. A collection
/// date or a bare file inside an unrelated folder must never stand in for it.
bool cloudDirectoryMatch(OriginalWork work, String path) {
  final parts = path.split('/');
  final name = parts.last;
  if (cloudNonFeature(name) ||
      !originalVideoFilename(name) ||
      work.series ||
      work.show != null) {
    return false;
  }
  final identity = name.replaceAll(
    RegExp(
      r'(?<![a-z0-9])(?:[3-9]\d\dp|1080[pi]|1440p|1920[x×]1080|1280[x×]720)(?![a-z0-9])',
      caseSensitive: false,
    ),
    ' ',
  );
  if (work.matchRelease(identity, tagged4K: true) == false) return true;
  final label = RegExp(r'^\[([^\]]+)\]').firstMatch(name)?[1];
  return label != null &&
      parts.length >= 2 &&
      work.keys.contains(originalNameKey(label)) &&
      work.keys.contains(originalNameKey(parts[parts.length - 2])) &&
      cloudFeatureYear(work, name);
}

bool cloudFeatureYear(OriginalWork work, String name) {
  return _filmYear.allMatches(name).any((e) => work.years.contains(e[1]));
}

final _videoSuffix = RegExp(
  r'(?:[ ._-]+(?:4k|2160p|uhd|3840[x×]\d{4}|4096[x×]\d{4}|hdr10\+?|hdr|sdr|dv|dovi|dolby[ ._-]*vision|blu[ ._-]*ray|remux|web[ ._-]*dl|webrip|bdrip|(?:x|h)[ ._-]*26[45]|hevc|av1|avc|(?:8|10|12)bit|dts(?:-hd)?|ma|flac|truehd|atmos|aac|e?ac3|ddp?|[257]\.1|中字|国语|粤语|中英双字|国粤双语|简繁中字))+$',
  caseSensitive: false,
);

/// A dated, single-film directory can supply the missing year for a named
/// file. Only remove known release tags. A sequel, a different year and an
/// arbitrary name such as "movie.mkv" are not inherited from a directory.
bool cloudScopedFilm(
  OriginalWork work,
  String path, {
  required bool tagged,
  bool supplemental = false,
}) {
  if (work.series || work.show != null || work.years.isEmpty) return false;
  final parts = cinemaIdentityTypography(path).split('/');
  if (parts.length < 2) return false;
  final file = parts.removeLast();
  if (parts.last.isEmpty || cloudLowerRendition(path)) return false;
  _skipTechnicalFolders(parts);
  final directory = parts.last;
  if ((!tagged &&
          !originalQualityLabel(file) &&
          !originalQualityLabel(directory)) ||
      !(supplemental
          ? cloudSupplementalMember(file)
          : originalVideoFilename(file)) ||
      originalLowerResolution(file) ||
      originalLowerResolution(directory) ||
      cloudNonFeature(file) ||
      cloudNonFeature(directory) ||
      work.matchRelease(directory, tagged4K: true) != false) {
    return false;
  }
  final stripped = file
      .substring(0, file.lastIndexOf('.'))
      .replaceFirst(_videoSuffix, '');
  return work.keys.contains(originalNameKey(stripped));
}

// A mixed folder is a lead, not an assertion about all the files inside.
// A 1080p filename or a dedicated 1080p subfolder always wins over its parent.
bool cloudLowerRendition(String path, {bool directory = false}) {
  if (!originalLowerResolution(path)) return false;
  final parts = path.split('/');
  if (!directory && originalLowerResolution(parts.removeLast())) return true;
  return parts.any(
    (part) => originalLowerResolution(part) && !originalQualityLabel(part),
  );
}

final _rangePack = RegExp(
  r'(?<![a-z0-9])s(\d{1,2})\s*[-~–—至到]\s*s?(\d{1,2})(?![a-z0-9])',
  caseSensitive: false,
);
final _includedSeasons = RegExp(
  r'(?:附带?|含|包含|含有)\s*前\s*([一二三四五六七八九十两兩0-9]{1,3})\s*季',
);
final _fileIndex = RegExp(
  r'^(?:[a-z][ ._-]+(?=[\u3400-\u9fff])|(?:top\s*)?\d{3}[.、]\s*)',
  caseSensitive: false,
);
final _noisePrefix = RegExp(
  r'^(?:(?:美剧|韩剧|日剧|英剧|国产剧|纪录片|动画|电影)\s*[:：]\s*|【(?:收藏版|超清|纪录片|美剧|经典电影)】\s*)',
);

// Some catalogues advertise a season range alongside a pack of specials,
// or attach earlier seasons to a new release. Never apply this to a
// filename or use the attached extras as an episode coordinate.
bool _bonusPackDirectory(OriginalWork work, String title) {
  final season = work.season;
  if (season == null ||
      season <= 0 ||
      work.show != null ||
      _skipListing.hasMatch(title) ||
      originalExcludedRelease(title) ||
      originalLowerResolution(title)) {
    return false;
  }
  final span = _seasonSpan.firstMatch(title) ?? _rangePack.firstMatch(title);
  if (span == null) return false;
  final lo = cinemaSeasonNumber(span[1]!);
  final hi = cinemaSeasonNumber(span[2]!);
  if (lo == null || hi == null || lo < 1 || lo > season || hi < season) {
    return false;
  }
  final head = title.substring(0, span.start);
  if (RegExp(
    r'(?:[+、&]|附带?|含)\s*(?:特别篇|特別篇|番外|特辑)',
  ).hasMatch(title.substring(span.end))) {
    return _sameListingNames(work, head.replaceFirst(RegExp(r'全$'), ''));
  }
  if (!RegExp(r'(?:附带?|含)\s*$').hasMatch(head)) return false;
  final marker = _seasonLabel.firstMatch(head);
  if (marker == null ||
      !_sameListingNames(work, head.substring(0, marker.start))) {
    return false;
  }
  final current = originalNumber(marker[1] ?? marker[2]);
  return current != null && current > hi;
}

// A season range is not an individual episode coordinate.
bool _containsSeason(OriginalWork work, String raw, {bool directory = false}) {
  final n = work.season;
  if (n == null ||
      work.show != null ||
      n < 1 ||
      raw.length > 500 ||
      _skipListing.hasMatch(raw) ||
      _extraEpisode.hasMatch(raw) ||
      originalExcludedRelease(raw) ||
      originalLowerResolution(raw) && !originalQualityLabel(raw)) {
    return false;
  }
  final title = cinemaIdentityTypography(raw)
      .replaceFirst(_leadingLabel, '')
      .replaceFirst(_noisePrefix, '')
      .replaceFirst(_fileIndex, '')
      .trim();
  bool namesMatch(String prefix) {
    if (_sameListingNames(work, prefix)) return true;
    final y = _filmYear.allMatches(prefix).lastOrNull;
    return y != null &&
        work.years.contains(y[1]) &&
        originalNameKey(prefix.substring(y.end)).isEmpty &&
        _sameListingNames(work, prefix.substring(0, y.start));
  }

  final span = _seasonSpan.firstMatch(title) ?? _rangePack.firstMatch(title);
  if (span != null && namesMatch(title.substring(0, span.start))) {
    final lo = cinemaSeasonNumber(span[1]!);
    final hi = cinemaSeasonNumber(span[2]!);
    return lo != null &&
        hi != null &&
        lo > 0 &&
        lo <= n &&
        n <= hi &&
        (!directory || originalEpisode(title).episode == null);
  }
  final pack = _seasonCollection.firstMatch(title);
  if (pack != null && namesMatch(title.substring(0, pack.start))) {
    return (cinemaSeasonNumber(pack[1] ?? pack[2]!) ?? 0) >= n &&
        (!directory || originalEpisode(title).episode == null);
  }
  if (directory) return false;
  final attached = _includedSeasons.firstMatch(title);
  if (attached == null) return false;
  final count = cinemaSeasonNumber(attached[1]!);
  if (count == null || n > count) return false;
  final before = title.substring(0, attached.start);
  final season =
      _seasonLabel.firstMatch(before) ??
      RegExp(r'\bS(\d{1,2})E\d+', caseSensitive: false).firstMatch(before);
  if (season == null || !namesMatch(before.substring(0, season.start))) {
    return false;
  }
  final current = originalNumber(
    season[1] ?? (season.groupCount >= 2 ? season[2] : null),
  );
  return current != null && current > count;
}

enum CloudFolderIdentity { none, manual, exact }

// A title in a share description is a discovery lead only. A real directory
// and an opaque video member are both required to inherit an identity.
final _renditionFolder = RegExp(
  r'^(?:4k|2160p|uhd|原盘|原画|正片|蓝光|hdr(?:10\+?)?|remux|dovi|dv|sdr|hevc|[xh][ ._-]?265|web[ ._-]?dl)(?:[ ._-]+(?:4k|2160p|uhd|hdr(?:10\+?)?|hevc|[xh][ ._-]?265|remux|dovi|dv|sdr|web[ ._-]?dl|中字))*$',
  caseSensitive: false,
);

// Only cross technical wrappers. Never skip another title, a season or a
// directory that could signal a sequel, extras or a different resolution.
void _skipTechnicalFolders(List<String> parts) {
  while (parts.length > 1 && _renditionFolder.hasMatch(parts.last.trim())) {
    parts.removeLast();
  }
}

final _opaqueMember = RegExp(
  r'^(?:[a-f0-9]{16,128}|[0-9]{8,32}|[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}|(?=[a-z0-9_-]*[a-z])(?=[a-z0-9_-]*[0-9])[a-z0-9_-]{10,96})$',
  caseSensitive: false,
);
final _extraMember = RegExp(
  r'(?:^|[^a-z])(?:bonus|extras?|featurette|deleted|behind|interview|clips?|making[ ._-]?of|disc[ ._-]?\d+|cd[ ._-]?\d+|part[ ._-]?\d+)(?![a-z])|特典|特辑|制作花絮|幕后|预览|删减片段|上半部|下半部',
  caseSensitive: false,
);

// Some catalogues mask a title but repeat the same structured name on
// both the directory and the feature. Never use the share title alone.
final _catalogueFolder = RegExp(
  r'^([^_/]{2,50})_((?:19|20)\d{2})_([\u3400-\u9fff]{2,20})_([^_/]{2,40})_([a-z0-9]{4,8})$',
  caseSensitive: false,
);
final _castDelimiter = RegExp(r'[,，、/|;；\n]');
final _sequelToken = RegExp(
  r'(?:^|[^a-z])(?:ii+|iv|v|vi+|ix|x|part|chapter|episode|sequel|vol|return|trilogy)(?:$|[^a-z])',
  caseSensitive: false,
);

// A numbered subtitle or a dotted abbreviation must have a real, matching
// parent and a second identity signal. Never expand an acronym globally.
bool _shortenedFilm(
  OriginalWork work,
  String folder,
  String leaf,
  String listing,
) {
  final year = work.years.singleOrNull;
  if (year == null ||
      work.series ||
      work.show != null ||
      !work.keys.contains(originalNameKey(folder)) ||
      !originalVideoFilename(leaf) ||
      cloudNonFeature(leaf) ||
      cloudNonFeature(listing) ||
      originalExcludedRelease(folder) ||
      originalEpisode(leaf) != (season: null, episode: null)) {
    return false;
  }
  final stem = leaf.replaceFirst(_chartVideo, '');
  final part = _numberedFilm.firstMatch(folder);
  if (part != null &&
      (work.matchRelease(listing, tagged4K: true) == false ||
          work.keys.contains(originalNameKey(listing)))) {
    final numbered = RegExp(
      r'^(\d{1,2})[ ._-]+(.+?)(?:[ ._-]+(?:\d{2,3}fps|2160p|4k|uhd))*$',
      caseSensitive: false,
    ).firstMatch(stem);
    if (numbered != null &&
        int.parse(numbered[1]!) == int.parse(part[2]!) &&
        originalNameKey(part[3]!).length >= 3 &&
        originalNameKey(numbered[2]!) == originalNameKey(part[3]!)) {
      return true;
    }
  }
  final compact = RegExp(
    r'^([A-Z](?:\.[A-Z]){1,6})\.((?:19|20)\d{2})\.(?:2160[pP]|4[Kk]|UHD)(?:\.|$)',
  ).firstMatch(stem);
  if (compact == null ||
      compact[2] != year ||
      _filmYear.allMatches(stem).length != 1 ||
      (!work.keys.contains(originalNameKey(listing)) &&
          work.matchRelease(listing, tagged4K: true) != false)) {
    return false;
  }
  for (final title in work.names) {
    if (!RegExp(r'^[a-zA-Z :.-]+$').hasMatch(title)) continue;
    final tokens = title
        .toUpperCase()
        .split(RegExp('[ .:-]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    if (tokens.length < 2) continue;
    if (tokens.map((s) => s[0]).join('.') == compact[1]) return true;
    // The title's numbered local name must independently agree with an
    // abbreviated "Part Two" in the official international name.
    final ordinal = RegExp(r'\d+$').firstMatch(folder);
    if (tokens.length >= 3 &&
        tokens[tokens.length - 2] == 'PART' &&
        ordinal != null) {
      final index = int.tryParse(ordinal[0]!) ?? 0;
      if (index > 0 &&
          index <= _parts.length &&
          _parts[index - 1].contains(tokens.last.toLowerCase()) &&
          tokens.take(tokens.length - 1).map((s) => s[0]).join('.') ==
              compact[1]) {
        return true;
      }
    }
  }
  return false;
}

CloudFolderIdentity _catalogueFeature(
  OriginalWork work,
  List<String> parents,
  String leaf,
  String listing,
) {
  const none = CloudFolderIdentity.none;
  final year = work.years.singleOrNull;
  if (work.series ||
      work.episode != null ||
      work.episodeCount > 1 ||
      year == null ||
      parents.length != 1 ||
      !originalQualityLabel(leaf) ||
      cloudNonFeature(listing) ||
      originalEpisode(listing).episode != null) {
    return none;
  }
  final folder = parents.single;
  if (cloudNonFeature(folder) || _collection.hasMatch(folder)) return none;
  final release = _filmYear.allMatches(leaf).toList();
  if (release.isEmpty || release.any((m) => m[1] != year)) return none;

  final fields = _catalogueFolder.firstMatch(folder);
  if (fields != null) {
    if (fields[2] != year ||
        !leaf.startsWith('$folder.$year.') ||
        !_han.hasMatch(fields[1]!) ||
        !_latin.hasMatch(fields[1]!) ||
        RegExp(r'\d').hasMatch(fields[1]!) ||
        !(work.keys.contains(originalNameKey(listing)) ||
            work.matchRelease(listing, tagged4K: true) == false)) {
      return none;
    }
    final actor = originalNameKey(fields[4]!);
    if (actor.length < 2) return none;
    final known = work.actors
        .split(_castDelimiter)
        .map(originalNameKey)
        .where((key) => key.length >= 2)
        .toSet();
    if (known.isEmpty) return CloudFolderIdentity.manual;
    // A number of sources supply a whitespace-separated cast. Check only
    // complete East Asian names; never compare a fragment of a Latin name.
    if (known.contains(actor)) return CloudFolderIdentity.exact;
    final word = RegExp(r'^[\u3400-\u9fff]{2,8}$');
    if (word.hasMatch(actor) &&
        work.actors.split(_castDelimiter).any((group) {
          final names = group.trim().split(RegExp(r'\s+'));
          return names.length > 1 &&
              names.every(word.hasMatch) &&
              names.contains(actor);
        })) {
      return CloudFolderIdentity.exact;
    }
    return none;
  }

  // A dated local directory may wrap an international title followed by
  // a secondary title. Reject partial words, numbering and sequel markers.
  if (release.length != 1 ||
      work.matchRelease(folder, tagged4K: true) != false ||
      !_han.hasMatch(folder) ||
      !_filmYear.hasMatch(folder) ||
      !work.years.contains(_filmYear.firstMatch(folder)?[1])) {
    return none;
  }
  final stem = leaf
      .substring(0, release.single.start)
      .toLowerCase()
      .replaceAll(RegExp(r'[ ._-]+'), ' ')
      .trim();
  for (final name in work.names) {
    final base = name.toLowerCase().replaceAll(RegExp(r'[ ._-]+'), ' ').trim();
    if (_han.hasMatch(base) ||
        originalNameKey(base).length < 4 ||
        !stem.startsWith('$base ')) {
      continue;
    }
    final extra = stem.substring(base.length + 1);
    if (RegExp(r'^(?:a|an|the) [a-z]+(?: [a-z]+){1,8}$').hasMatch(extra) &&
        !_sequelToken.hasMatch(extra)) {
      return CloudFolderIdentity.exact;
    }
  }
  return none;
}

CloudFolderIdentity cloudFolderIdentity(
  OriginalWork work,
  String path, {
  required String listing,
}) {
  const none = CloudFolderIdentity.none;
  if (work.show != null || path.length > 1600) return none;
  final parts = cinemaIdentityTypography(
    path,
  ).split('/').where((p) => p.isNotEmpty).toList();
  if (parts.length < 2 ||
      parts.any(
        (s) =>
            originalLowerResolution(s) ||
            originalExcludedRelease(s) ||
            _skipListing.hasMatch(s) ||
            _extraMember.hasMatch(s),
      )) {
    return none;
  }
  final leaf = parts.removeLast();
  if (!originalVideoFilename(leaf) || cloudNonFeature(leaf)) return none;
  if (parts.length == 1 && _shortenedFilm(work, parts.single, leaf, listing)) {
    return CloudFolderIdentity.exact;
  }
  final catalogue = _catalogueFeature(work, parts, leaf, listing);
  if (catalogue != none) return catalogue;
  var stem = leaf
      .substring(0, leaf.lastIndexOf('.'))
      .trim()
      .replaceFirst(_videoSuffix, '')
      .trim();
  final ep = RegExp(
    r'^(S\d{1,2}E\d{1,4}|EP?\d{1,4}|第\d{1,4}集)[ ._-]+',
    caseSensitive: false,
  ).firstMatch(stem);
  if (ep != null) {
    if (!work.series) return none;
    stem = stem.substring(ep.end);
  }
  if (_filmYear.hasMatch(stem) ||
      RegExp(
        r'(?:s\d{1,2}e\d+|第\d+[集季])',
        caseSensitive: false,
      ).hasMatch(stem)) {
    return none;
  }
  final broken = RegExp(
    r'[\uFFFD锟烫屯]{2,}|(?:Ã.|Â.|â€|æ.|å.|ç.|ä.|ðŸ){2,}|\?{3,}',
  ).hasMatch(stem);
  // Do not interpret a recognisable sequel such as Interstellar2 as a
  // random token just because it contains both letters and digits.
  if ((!broken && !_opaqueMember.hasMatch(stem)) ||
      RegExp(r'^[a-zA-Z]{4,}[-_]?\d{1,3}$').hasMatch(stem)) {
    return none;
  }
  _skipTechnicalFolders(parts);
  final folder = parts.last.replaceFirst(_leadingLabel, '').trim();
  if (work.series) {
    if (ep != null) {
      final normalized = [...parts, '${ep[1]}.mkv'].join('/');
      return cloudScopedEpisode(work, normalized, tagged: true)
          ? CloudFolderIdentity.exact
          : none;
    }
    final match = work.matchRelease(folder, tagged4K: true);
    if (match == false) return CloudFolderIdentity.exact;
    // Never map an unnumbered file in a season pack to episode one.
    return match == true ? CloudFolderIdentity.manual : none;
  }
  if (work.years.isEmpty ||
      cloudNonFeature(folder) ||
      _collection.hasMatch(folder) ||
      _filmYear.allMatches(folder).any((m) => !work.years.contains(m[1]))) {
    return none;
  }
  if (work.matchRelease(folder, tagged4K: true) == false) {
    return CloudFolderIdentity.exact;
  }
  final base = folder.replaceFirst(_videoSuffix, '');
  if (!work.keys.contains(originalNameKey(base))) return none;
  if (!cloudNonFeature(listing) &&
      work.matchRelease(listing, tagged4K: true) == false) {
    return CloudFolderIdentity.exact;
  }
  return CloudFolderIdentity.manual;
}

final _numberedMember = RegExp(
  r'^(?:s(\d{1,2})[ ._-]*e(\d{1,4})|(?:ep?|episode)[ ._-]*(\d{1,4})|第\s*([0-9零一二三四五六七八九十百两兩]+)\s*[集话話]|\[?(\d{1,3})\]?)(?:[ ._-]+(?:2160p|4k|uhd|hdr10\+?|hdr|hevc|x265|h265|中字|中英双字))*\.(?:mkv|mp4|m4v|mov)$',
  caseSensitive: false,
);
final _seasonFolder = RegExp(
  r'^(?:s(?:eason)?[ ._-]*(\d{1,2})|第\s*([0-9零一二三四五六七八九十两兩]+)\s*季)$',
  caseSensitive: false,
);

final _seasonLabel = RegExp(
  r'第\s*([0-9零一二三四五六七八九十两兩]+)\s*季|(?<![a-z0-9])s(?:eason)?[ ._-]*(\d{1,2})(?![a-z0-9])',
  caseSensitive: false,
);

// A Roman numeral can name a season in an international title. It is
// equivalent only inside a bilingual listing which explicitly repeats
// that season next to both the original title and the translation.
bool _translatedSeason(OriginalWork work, String key) {
  if (work.keys.contains(key)) return true;
  final season = work.season!;
  if (season < 2 || season > _parts.length || key.length < 4) return false;
  final roman = _parts[season - 1][1].toUpperCase();
  for (final alias in work.names) {
    final words = alias.trim().split(RegExp(r'\s+'));
    if (words.length < 2 || words.last.toUpperCase() != roman) continue;
    if (originalNameKey(words.take(words.length - 1).join(' ')) == key) {
      return true;
    }
  }
  return false;
}

/// A bilingual catalogue may repeat the season after each translation.
/// Both title aliases AND both season values must independently agree.
bool _bilingualSeason(OriginalWork work, String title) {
  if (work.season == null || work.show != null || work.keys.length < 2) {
    return false;
  }
  final labels = _seasonLabel.allMatches(title).toList();
  if (labels.length != 2 ||
      labels.any((m) => originalNumber(m[1] ?? m[2]) != work.season)) {
    return false;
  }
  final first = originalNameKey(title.substring(0, labels.first.start));
  final other = originalNameKey(
    title.substring(labels.first.end, labels.last.start),
  );
  if (first == other ||
      !work.keys.contains(first) ||
      !_translatedSeason(work, other)) {
    return false;
  }
  final suffix = title.substring(labels.last.end).trim();
  final year = RegExp(r'^\(?((?:18|19|20)\d{2})\)?(?:\s|$)').firstMatch(suffix);
  if (year != null && work.years.isNotEmpty && !work.years.contains(year[1])) {
    return false;
  }
  final extra = originalNameKey(suffix.substring(year?.end ?? 0));
  return const {'', '4k', 'uhd', '2160p', '全集'}.contains(extra);
}

final _seasonCollection = RegExp(
  r'(?:全\s*([0-9一二三四五六七八九十两兩]{1,3})\s*季|([0-9一二三四五六七八九十两兩]{1,3})\s*季\s*(?:合集|全集|合辑|全(?=$|[\s.+丨|【()\[\]])))',
);
final _extraEpisode = RegExp(
  r'特别篇|特別篇|番外|特辑|花絮|试播|(?<![a-z])(?:specials?|extras?|bonus|clips?)(?![a-z])',
  caseSensitive: false,
);
final _scopedSeason = RegExp(
  r'^(?:第\s*([0-9零一二三四五六七八九十两兩]+)\s*季|s(?:eason)?[ ._-]*(\d{1,2}))(?=$|[ ._-]+(?:2160p|uhd|4k|hdr|web-dl|dv))',
  caseSensitive: false,
);
final _bareRelease = RegExp(
  r'^s(\d{1,2})[ ._-]*e(\d{1,4})(?:[ ._-]+第\s*(\d+)\s*集)?(?:[ ._]+((?:19|20)\d\d))?[ ._-]+(?:2160p|4k|uhd)(?=[ ._-])',
  caseSensitive: false,
);

/// One immutable directory page. Only its own files can corroborate stripped
/// names. Exact playback examines every sibling, while coverage may use the
/// filtered subset after size, path and metadata validation.
class CloudSeasonMembers extends Iterable<String> {
  CloudSeasonMembers(Iterable<String> names)
    : _files = List.unmodifiable(names);
  final List<String> _files;
  @override
  Iterator<String> get iterator => _files.iterator;
  @override
  int get length => _files.length;

  _SeasonEvidence? _index;
  _SeasonEvidence _for(OriginalWork work) {
    final cached = _index;
    if (cached != null &&
        cached.work.season == work.season &&
        cached.work.episodeCount == work.episodeCount &&
        identical(cached.work.names, work.names) &&
        identical(cached.work.years, work.years)) {
      return cached;
    }
    return _index = _SeasonEvidence(work, this);
  }

  // Share the index only if no filename was removed. The stricter list
  // must not hide a conflicting title or duplicate at playback time.
  CloudSeasonMembers subset(List<String> filtered) {
    if (_files.length == filtered.length) {
      for (var i = 0; i < filtered.length; i++) {
        if (_files[i] != filtered[i]) return CloudSeasonMembers(filtered);
      }
      return this;
    }
    return CloudSeasonMembers(filtered);
  }

  late final _counts = _coordinateCounts();
  Map<({int? season, int? episode}), int> _coordinateCounts() {
    final counts = <({int? season, int? episode}), int>{};
    for (final name in _files) {
      if (originalVideoFilename(name)) {
        counts.update(originalEpisode(name), (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  bool uniqueEpisode(String name) => _counts[originalEpisode(name)] == 1;
}

class _SeasonEvidence {
  final OriginalWork work;
  final named = <int>{}, bare = <int>{}, conflicts = <int>{};

  _SeasonEvidence(this.work, Iterable<String> siblings) {
    for (final other in siblings) {
      if (!originalVideoFilename(other) || _extraEpisode.hasMatch(other)) {
        continue;
      }
      final member = originalEpisode(other);
      final number = member.episode;
      if (member.season != work.season ||
          number == null ||
          number < 1 ||
          work.episodeCount > 0 && number > work.episodeCount) {
        continue;
      }
      final target = OriginalWork(
        names: work.names,
        years: work.years,
        season: work.season,
        episode: number,
      );
      if (target.matchRelease(other) == false) {
        named.add(number);
      } else {
        final release = _bareRelease.firstMatch(other);
        if (release == null ||
            release[4] != null && !work.years.contains(release[4]) ||
            target.matchRelease('${work.names.first} $other') != false) {
          conflicts.add(number);
        } else {
          bare.add(number);
        }
      }
    }
  }

  static int excluding(Set<int> episodes, int current) =>
      episodes.length - (episodes.contains(current) ? 1 : 0);
}

/// A named sibling can identify a season directory with an abbreviated root.
/// If all members are anonymised, require both catalogue titles, the season,
/// a dated member or an explicit complete pack, and an initialled root.
/// Only the one requested episode can inherit these clues. The actual track
/// must still be inspected before automatic playback.
bool cloudListedEpisode(
  OriginalWork work,
  String path, {
  required String listing,
  required Iterable<String> siblings,
}) {
  final season = work.season, episode = work.episode;
  if (season == null ||
      work.names.isEmpty ||
      work.show != null ||
      episode == null ||
      episode < 1 ||
      work.episodeCount > 0 && episode > work.episodeCount ||
      path.length > 1600 ||
      _extraEpisode.hasMatch(path) ||
      originalExcludedRelease(path) ||
      cloudLowerRendition(path) ||
      _skipListing.hasMatch(path)) {
    return false;
  }
  final parts = cinemaIdentityTypography(
    path,
  ).split('/').where((s) => s.isNotEmpty).toList();
  if (parts.length < 2) return false;
  final name = parts.removeLast();
  final file = _bareRelease.firstMatch(name);
  if (file == null ||
      !originalVideoFilename(name) ||
      int.parse(file[1]!) != season ||
      int.parse(file[2]!) != episode ||
      file[3] != null && int.parse(file[3]!) != episode ||
      file[4] != null && !work.years.contains(file[4]) ||
      originalEpisode(name) != (season: season, episode: episode) ||
      work.matchRelease('${work.names.first} $name', tagged4K: true) != false) {
    return false;
  }
  final folder = parts.removeLast().trim();
  final scope = _scopedSeason.firstMatch(folder);
  if (scope == null ||
      originalNumber(scope[1] ?? scope[2]) != season ||
      originalEpisode(folder) != (season: season, episode: null)) {
    return false;
  }
  // A real parent title takes precedence over any catalogue description.
  if (parts.isNotEmpty && work.keys.contains(originalNameKey(parts.last))) {
    return true;
  }
  // Do not borrow a title from an unrelated programme, even if one
  // matching file was accidentally placed next to a different series.
  if (parts.length != 1 ||
      cloudFilmHint(work, {'note': listing}, quark: true) == null) {
    return false;
  }
  final root = parts.single.trim();
  final initials = RegExp(r'^(?:[A-Z][._-]){1,9}[A-Z](?=\s)').firstMatch(root);
  if (initials == null && !RegExp(r'^[A-Z]{2,48}$').hasMatch(root)) {
    return false;
  }
  final evidence = siblings is CloudSeasonMembers
      ? siblings._for(work)
      : _SeasonEvidence(work, siblings);
  // All variants of this coordinate are excluded, even a conflicting one.
  // Duplicate files cannot raise the number of corroborating episodes.
  if (_SeasonEvidence.excluding(evidence.conflicts, episode) > 0) return false;
  if (_SeasonEvidence.excluding(evidence.named, episode) >= 2) return true;
  if (_SeasonEvidence.excluding(evidence.bare, episode) < 2 ||
      !_bilingualSeason(work, listing) ||
      work.years.isEmpty) {
    return false;
  }
  final pack = _seasonCollection.firstMatch(root);
  if (initials == null ||
      pack == null ||
      !originalQualityLabel(root) ||
      (cinemaSeasonNumber(pack[1] ?? pack[2]!) ?? 0) < season) {
    return false;
  }
  // An initialism is only admissible for a Chinese name of the same length.
  final letters = originalNameKey(initials[0]!);
  return work.keys.any((k) => _han.hasMatch(k) && k.length == letters.length);
}

/// Directory hints may span episodes only when a season pack is explicit.
/// A single-episode post, special or broadcast remains scoped to its lookup.
bool cloudSeasonDirectory(OriginalWork work, String title) {
  if (!work.series ||
      work.show != null ||
      work.episode == null ||
      _extraEpisode.hasMatch(title) ||
      originalEpisode(title).episode != null ||
      cloudFilmHint(work, {'note': title}, quark: true) == null) {
    return false;
  }
  return _containsSeason(work, title, directory: true) ||
      _seasonSpan.hasMatch(title) ||
      _seasonCollection.hasMatch(title) ||
      _bilingualSeason(work, title) ||
      work.matchRelease(title, tagged4K: true) == true;
}

// Chinese episode names can place an unprefixed, zero-padded episode
// number between the season and a chapter name. Require both an exact
// show name and the season on the file itself. Never infer an episode
// from a release date, file size, season count or quality label.
final _namedMember = RegExp(
  r'^(.{2,100}?)(?:第\s*([一二三四五六七八九十两兩0-9]+)\s*季|s(\d{1,2}))[ ._]+(\d{2,3})[ ._]+([\u3400-\u9fff]{1,48})(?:2160p|4k|uhd)?(?:[ ._-]+(?:2160p|uhd|4k|hdr|国语|中字|中英双字))*\.(?:mp4|mkv|m4v|mov)$',
  caseSensitive: false,
);

// SE01 is sometimes used as a local episode number without a season.
// Accept that convention only for a premiere-year first season with the
// exact title, a rendition tag and a matching parent. Never guess S1 from
// a bare SE token, a catalogue description or the number of siblings.
const _seTag =
    r'(?:2160p|4k|uhd|netflix|nf|hdr(?:10)?|dv|english|ch[st]|aac|hevc|web|dl|[hx]265|10bit)';
final _seMember = RegExp(
  r'^(.{2,110}?)[ ._-]+((?:19|20)\d{2})[ ._-]+('
  '$_seTag(?:[ ._-]+$_seTag)*'
  r')[ ._-]+se(\d{2,3})(?:[ ._]+[\u3400-\u9fff]{1,48})?\.(?:mkv|mp4|mov|m4v)$',
  caseSensitive: false,
);

int? _datedSE(OriginalWork work, String file) {
  if (work.season != 1 ||
      work.show != null ||
      work.years.length != 1 ||
      file.length > 240 ||
      !file.toLowerCase().contains('se') ||
      !originalQualityLabel(file) ||
      _extraEpisode.hasMatch(file) ||
      _skipListing.hasMatch(file) ||
      originalExcludedRelease(file) ||
      RegExp(r'第.+[集季]|合集|连播|幕后|彩蛋').hasMatch(file)) {
    return null;
  }
  final match = _seMember.firstMatch(file);
  if (match == null ||
      !work.years.contains(match[2]) ||
      !_sameListingNames(work, match[1]!)) {
    return null;
  }
  final number = int.parse(match[4]!);
  return number > 0 && (work.episodeCount <= 0 || number <= work.episodeCount)
      ? number
      : null;
}

int? cloudNamedEpisodeNumber(OriginalWork work, String file) {
  if (work.season == null || work.show != null || file.length > 240) {
    return null;
  }
  final compact = _datedSE(work, file);
  if (compact != null) return compact;
  final m = _namedMember.firstMatch(file);
  if (m == null ||
      originalNumber(m[2] ?? m[3]) != work.season ||
      !work.keys.contains(originalNameKey(m[1]!)) ||
      _extraEpisode.hasMatch(file) ||
      _skipListing.hasMatch(file) ||
      originalExcludedRelease(file) ||
      RegExp(r'^集|全集|集全|合集|彩蛋|解说|第.+[集季]|精华|幕后').hasMatch(m[5]!)) {
    return null;
  }
  final number = int.parse(m[4]!);
  return number > 0 && (work.episodeCount <= 0 || number <= work.episodeCount)
      ? number
      : null;
}

// A release may spell out the season only on the bilingual directory,
// then give each video the original title, EP number and release year.
final _datedMember = RegExp(
  r'^(.{2,100}?)[ ._-]+ep?(\d{1,3})[ ._]+((?:19|20)\d\d)[ ._]+(.{1,150})\.(?:mkv|mp4|mov|m4v)$',
  caseSensitive: false,
);
final _otherCoordinate = RegExp(
  r'(?:^|[^a-z0-9])(?:s\d+|ep?\d+|\d{1,3}(?:$|[ ._-]+(?:ep?|集)))|第.+[季集]|合集|合并|连播',
  caseSensitive: false,
);
bool _datedEpisode(OriginalWork work, String file, String parent) {
  final m = _datedMember.firstMatch(file);
  if (m == null ||
      int.parse(m[2]!) != work.episode ||
      !work.keys.contains(originalNameKey(m[1]!)) ||
      !work.years.contains(m[3]) ||
      _extraEpisode.hasMatch(file) ||
      _otherCoordinate.hasMatch(m[4]!) ||
      _filmYear.hasMatch(m[4]!) ||
      !originalQualityLabel(file)) {
    return false;
  }
  if (_bilingualSeason(work, parent)) return true;
  final scope = originalEpisode(parent);
  return scope.season == work.season &&
      scope.episode == null &&
      !_extraEpisode.hasMatch(parent) &&
      work.matchRelease(parent, tagged4K: true) == true;
}

/// Bare filenames are safe only within an explicitly identified season.
/// Do not turn an unrelated parent, episode count, or listing into a match.
bool cloudScopedEpisode(
  OriginalWork work,
  String path, {
  required bool tagged,
}) {
  final season = work.season, episode = work.episode;
  if (work.show != null ||
      season == null ||
      episode == null ||
      episode < 1 ||
      (work.episodeCount > 0 && episode > work.episodeCount) ||
      (!tagged && !originalQualityLabel(path)) ||
      cloudLowerRendition(path) ||
      originalExcludedRelease(path) ||
      _skipListing.hasMatch(path)) {
    return false;
  }
  final parts = cinemaIdentityTypography(
    path,
  ).split('/').where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return false;
  if (_datedSE(work, parts.last) == episode) {
    return parts.length == 2 && _sameListingNames(work, parts.first);
  }
  if (cloudNamedEpisodeNumber(work, parts.last) == episode) {
    if (parts.length == 1) return true;
    final parent = parts[parts.length - 2];
    final scope = originalEpisode(parent).season;
    return scope == null ||
        scope == season ||
        _containsSeason(work, parent, directory: true);
  }
  if (parts.length < 2) return false;
  if (_datedEpisode(work, parts.last, parts[parts.length - 2])) return true;
  final leaf = parts.removeLast();
  final dot = leaf.lastIndexOf('.');
  if (dot <= 0) return false;
  final file = _numberedMember.firstMatch(
    leaf.substring(0, dot).replaceFirst(_videoSuffix, '') + leaf.substring(dot),
  );
  if (file == null ||
      originalNumber(file[2] ?? file[3] ?? file[4] ?? file[5]) != episode ||
      file[1] != null && originalNumber(file[1]) != season) {
    return false;
  }
  _skipTechnicalFolders(parts);
  var parent = parts.removeLast().trim();
  final folder = _seasonFolder.firstMatch(
    cinemaMediaBaseTitle(parent.replaceFirst(_videoSuffix, '')),
  );
  if (folder != null) {
    if (parts.isEmpty || originalNumber(folder[1] ?? folder[2]) != season) {
      return false;
    }
    _skipTechnicalFolders(parts);
    parent = parts.removeLast().trim();
  }
  if (_bilingualSeason(work, parent)) return true;
  if ((folder != null || file[1] != null) &&
      _containsSeason(work, parent, directory: true)) {
    return true;
  }
  if (_seasonSpan.hasMatch(parent) || originalEpisode(parent).episode != null) {
    return false;
  }
  final explicit = originalEpisode(parent).season;
  if (explicit != null) {
    return explicit == season &&
        work.matchRelease(parent, tagged4K: true) == true;
  }
  if (folder == null && file[1] == null) return false;
  // Reuse the ordinary matcher so a year, when present, still has to agree.
  return work.matchRelease(
        '${cinemaMediaBaseTitle(parent)} S${season}E$episode',
        tagged4K: true,
      ) ==
      false;
}

class CloudFilmHint {
  const CloudFilmHint(this.title, this.level, {this.catalogueTitle});
  final String title;
  final String? catalogueTitle;

  /// 3 explicit UHD release, 2 dated entry, 1 title-only, 0 collection.
  final int level;
}

Iterable<String> _catalogueAliases(Map row) sync* {
  final aka = row['aka'];
  if (aka is! String || aka.length > 1024) return;
  for (final piece in aka.split('|').first.split(RegExp(r'[/／、;；]')).take(8)) {
    final title = piece
        .trim()
        .replaceFirst(RegExp(r'[(（](港|台|臺|大陆|中国大陆)[)）]$'), '')
        .trim();
    if (title.length >= 3 &&
        title.length < 120 &&
        !title.contains(RegExp(r'[:：]//')) &&
        !cloudNonFeature(title) &&
        originalNameKey(title).length >= 3) {
      yield title;
    }
  }
}

// A special can have its own catalogue card, even when only the parent
// collection is indexed. Only accept an explicitly complete series covering
// that season as a directory to inspect, never as an alias for the file.
final _specialCard = RegExp(
  r'^(.{3,80}?)\s*第\s*([0-9一二三四五六七八九十两兩]{1,3})\s*季\s*(?:特别篇|特別篇|特別編|SP\b)\s*(.{2,64})$',
  caseSensitive: false,
);

bool _namedSpecial(OriginalWork work, String stem) {
  if (work.series ||
      work.show != null ||
      work.names.isEmpty ||
      !_specialCard.hasMatch(work.names.first)) {
    return false;
  }
  // Only a fully named, exact special, never a numbered episode in the
  // parent pack. A date that is present must also identify this title.
  final key = originalNameKey(stem);
  final expected = originalNameKey(work.names.first);
  return key == expected ||
      work.years.any((y) => key == '$expected$y' || key == '$y$expected');
}

bool _specialPack(OriginalWork work, String title) {
  if (work.series || work.names.isEmpty) return false;
  final requested = _specialCard.firstMatch(work.names.first);
  if (requested == null) return false;
  final season = cinemaSeasonNumber(requested[2]!);
  final span = _seasonSpan.firstMatch(title);
  final complete = _seasonCollection.firstMatch(title);
  final marker = span ?? complete;
  if (marker == null ||
      season == null ||
      originalNameKey(title.substring(0, marker.start)) !=
          originalNameKey(requested[1]!)) {
    return false;
  }
  final first = span == null ? 1 : cinemaSeasonNumber(span[1]!);
  final last = cinemaSeasonNumber(marker[2] ?? marker[1]!);
  return first != null && last != null && first <= season && season <= last;
}

/// This is only a lead into a Quark directory. Never infer a file, season
/// coordinate or playable resolution from search-result prose.
CloudFilmHint? cloudSupplementalHint(OriginalWork work, Map row) {
  final title = cinemaIdentityTypography(
    (row['note'] ?? '').toString(),
  ).replaceFirst(_leadingLabel, '').trim();
  if (title.isEmpty ||
      title.length > 500 ||
      work.show != null ||
      originalExcludedRelease(title) ||
      _skipListing.hasMatch(title) ||
      _extraEpisode.hasMatch(title) && !_namedSpecial(work, title)) {
    return null;
  }
  final year = row['year']?.toString() ?? '';
  final dated = _filmYear.hasMatch(year) && year.length == 4;
  final wrongYear =
      work.years.isNotEmpty &&
      (dated && !work.years.contains(year) ||
          _filmYear
              .allMatches(title)
              .any(
                (m) =>
                    !work.years.contains(m[1]) &&
                    !work.names.any((s) => s.contains(m[1]!)),
              ));
  if (!wrongYear && _namedSpecial(work, title)) return CloudFilmHint(title, 1);
  if (!wrongYear && _specialPack(work, title)) return CloudFilmHint(title, 0);
  final quoted = RegExp(
    r'《([^《》]{2,120})》|【([^【】]{2,120})】|「([^「」]{2,120})」',
  ).allMatches(title).map((m) => m[1] ?? m[2] ?? m[3]!).toList();
  bool exact(String value) {
    final key = originalNameKey(cinemaMediaBaseTitle(value));
    return key.length > 1 && work.keys.contains(key);
  }

  final listedAlias =
      row['listed'] is String &&
      exact(row['listed']) &&
      RegExp(r'[\p{L}]', unicode: true).hasMatch(row['listed']);
  if (!wrongYear &&
      _collection.hasMatch(title) &&
      (quoted.any(exact) || listedAlias || _catalogueAliases(row).any(exact))) {
    return CloudFilmHint(title, 0);
  }
  if (wrongYear || !work.series && cloudNonFeature(title)) return null;
  final season = originalEpisode(title);
  if (season.season != null && season.season != work.season ||
      season.episode != null && season.episode != work.episode) {
    return null;
  }
  // Exact quoted aliases and known technical pack suffixes only. A leading
  // substring would also match sequels and remakes.
  final stripped = title
      .replaceFirst(RegExp(r'(?:[丨|⭐★]\s*(?:豆瓣)?\d(?:\.\d)?分?)$'), '')
      .replaceFirst(
        RegExp(
          r'(?:全集合并版|全\s*\d+\s*集|\d+\s*集全|全集|修复版|修復版|数字修复|藍光|DVD(?:Rip)?)$',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  if (exact(stripped) || quoted.any(exact)) {
    return CloudFilmHint(title, dated || cloudFeatureYear(work, title) ? 2 : 1);
  }
  if (dated &&
      work.years.contains(year) &&
      (listedAlias || _catalogueAliases(row).any(exact))) {
    return CloudFilmHint(title, 1);
  }
  return null;
}

// These catalogues can prefix the real title with its chart number, or
// concatenate two titles without a date. Only nominate a directory; the
// listing alone never authenticates a member, a season or a resolution.
// Mixed folders must explicitly offer two renditions. "UHD BluRay 1080p"
// alone describes a downscale; no filename or playback check uses this rule.
final _dualEdition = RegExp(
  r'(?:4k|2160p|uhd)\s*[+/＆&、]\s*1080p|1080p\s*[+/＆&、]\s*(?:4k|2160p|uhd)',
  caseSensitive: false,
);
final _releaseToken = RegExp(
  r'(?<![a-z0-9])(?:4k|2160p|uhd|blu[ ._-]?ray|hdr(?:10\+?)?|remux|hevc|[xh]265|dovi|sdr|hd|web[ ._-]?dl)(?![a-z0-9])|(?:简繁英|簡繁英|中英|国英|國英)(?:字幕|双字|双语|雙語)?|中文字幕|内封|内嵌|內嵌|外挂|中字|蓝光|原盘|杜比视界|高码率?|修复版?|修復版?|珍藏版?|完整版|超清',
  caseSensitive: false,
);
// A bracketed upload date after the edition label is not a premiere.
// Require a full date and an independent, correct year in the title.
final _postedOn = RegExp(
  r'[\[【](?:19|20)\d\d[-.](?:0[1-9]|1[0-2])[-.](?:0[1-9]|[12]\d|3[01])[\]】]\s*$',
);
final _catalogueIndex = RegExp(
  r'^(?:[a-z](?:[丨|]|-(?=\[))|(?:top\s*)?\d{1,3}[.、_]|\d{5,8}(?:_|-\[))\s*',
  caseSensitive: false,
);

// Only nominate a directory if removing known technical tags leaves the
// complete title(s). Keep every number, especially sequel and remake years.
bool _decoratedMovie(OriginalWork work, String raw) {
  if (work.years.length != 1 ||
      originalExcludedRelease(raw) ||
      _extraEpisode.hasMatch(raw) ||
      originalEpisode(raw) != (season: null, episode: null)) {
    return false;
  }
  if (originalLowerResolution(raw) && !_dualEdition.hasMatch(raw)) {
    return false;
  }
  final title = raw
      .replaceFirst(_fileIndex, '')
      .replaceFirst(_catalogueIndex, '')
      .replaceFirst(_chartVideo, '')
      .replaceFirst(
        RegExp(r'\d+(?:\.\d+)?\s*(?:Gi?B|G)[\]】)]?$', caseSensitive: false),
        '',
      )
      .replaceFirst(_dualEdition, ' 4K ');
  // Separate the metadata tail. Real titles can contain a technical word.
  final token = _releaseToken.firstMatch(title);
  if (token == null || token.start < 2) return false;
  final name =
      title.substring(0, token.start) +
      title.substring(token.start).replaceAll(_releaseToken, ' ');
  if (_sameListingNames(work, name)) return true;
  for (final match in _filmYear.allMatches(name)) {
    if (work.years.contains(match[1]) &&
        _sameListingNames(
          work,
          name.replaceRange(match.start, match.end, ' '),
        )) {
      return true;
    }
  }
  return false;
}

final _chartVideo = RegExp(r'\.(?:mp4|mkv|mov|m4v)$', caseSensitive: false);

bool _sameListingNames(OriginalWork work, String title) {
  final key = originalNameKey(title);
  if (work.keys.contains(key)) return true;
  for (final first in work.keys) {
    if (first.length < 2 || !key.startsWith(first)) continue;
    final other = key.substring(first.length);
    if (other.length >= 2 && other != first && work.keys.contains(other)) {
      return true;
    }
  }
  return false;
}

// Strip presentation metadata only if an exact title remains. A number
// such as 2049 or 1900 in a title cannot supply the release year.
final _displaySize = RegExp(
  r'\s+\d+(?:\.\d+)?\s*(?:GB|GiB|G)$',
  caseSensitive: false,
);
final _releaseLabels = RegExp(
  r'(?:[\s.\[\]【】_-]+(?:内嵌|内封|外挂)?(?:中英双字|中英字幕|中文字幕|中字|国英双语|简繁中字|2160p|4k|uhd|hdr|remux|bluray|蓝光|原盘))+\s*$',
  caseSensitive: false,
);
CloudFilmHint? _catalogueMovie(OriginalWork work, String title, bool uhd) {
  if (work.series ||
      work.show != null ||
      work.years.length != 1 ||
      originalLowerResolution(title) ||
      originalExcludedRelease(title) ||
      _skipListing.hasMatch(title) ||
      _collection.hasMatch(title) ||
      originalEpisode(title) != (season: null, episode: null)) {
    return null;
  }
  final clean = title
      .replaceFirst(_chartVideo, '')
      .replaceFirst(_fileIndex, '')
      .replaceFirst(_displaySize, '');
  if ((clean != title || !work.keys.contains(originalNameKey(clean))) &&
      _sameListingNames(work, clean)) {
    return CloudFilmHint(clean, 1);
  }
  for (final marker in _filmYear.allMatches(clean)) {
    if (!work.years.contains(marker[1])) continue;
    final prefix = clean
        .substring(0, marker.start)
        .replaceFirst(RegExp(r'[\s(【\[]+$'), '');
    final name = prefix.replaceFirst(_releaseLabels, '').trim();
    if (clean == title && prefix == name) continue;
    if (!_sameListingNames(work, name) ||
        _filmYear
            .allMatches(clean.substring(marker.end))
            .any((m) => !work.years.contains(m[1]))) {
      continue;
    }
    final year = marker[1];
    return CloudFilmHint(
      uhd ? '$name ($year) 4K' : '$name ($year)',
      uhd ? 3 : 2,
    );
  }
  return null;
}

bool cloudRankedMovie(OriginalWork work, String file, {required bool tagged}) {
  if (work.series ||
      work.show != null ||
      work.years.length != 1 ||
      !_fileIndex.hasMatch(file) ||
      !originalVideoFilename(file) ||
      cloudNonFeature(file) ||
      originalLowerResolution(file) ||
      !tagged && !originalQualityLabel(file)) {
    return false;
  }
  final cleaned = file.replaceFirst(_fileIndex, '');
  return work.matchRelease(cleaned, tagged4K: true) == false &&
      _catalogueMovie(work, file, originalQualityLabel(file)) != null;
}

// A catalogue record for a series of films is useful even when no
// individual titles are listed. Only traverse the matching franchise.
// Multi-film directories often omit every individual sequel title.
final _filmSpan = RegExp(
  r'(?:系列)?[\s（(【\[]*(?:第\s*)?(\d{1,2})\s*[-~–—至到]\s*(\d{1,2})\s*(?:[两兩二三四五六七八九十])?部',
);
bool _includesFilm(OriginalWork work, String title) {
  if (originalExcludedRelease(title) ||
      _skipListing.hasMatch(title) ||
      originalLowerResolution(title) && !originalQualityLabel(title)) {
    return false;
  }
  final span = _filmSpan.firstMatch(title);
  if (span == null) return false;
  final parent = originalNameKey(title.substring(0, span.start));
  if (parent.length < 3) return false;
  final low = int.parse(span[1]!);
  final high = int.parse(span[2]!);
  if (low < 1 || high < low) return false;
  for (final name in work.names) {
    final part = _plainSequel.firstMatch(cinemaIdentityTypography(name));
    if (part == null || originalNameKey(part[1]!) != parent) continue;
    final number = int.parse(part[2]!);
    if (low <= number && number <= high) return true;
  }
  return false;
}

bool _franchiseCollection(OriginalWork work, String title) {
  final prefix = title
      .split(_collection)
      .first
      .replaceFirst(RegExp(r'(?:[\s(【\[]*全?[二三四五六七八九十两0-9]{1,2}部)\s*$'), '');
  final key = originalNameKey(prefix);
  if (key.length < 2) return false;
  return work.keys.contains(key) ||
      work.names
          .expand(_discoveryParts)
          .any((part) => key == originalNameKey(part));
}

CloudFilmHint? cloudFilmHint(
  OriginalWork work,
  Map row, {
  required bool quark,
}) {
  final raw = (row['note'] ?? '').toString().trim().split('\n').first;
  if (raw.isEmpty || raw.length > 500) return null;
  var title = cinemaIdentityTypography(
    raw,
  ).replaceFirst(_leadingLabel, '').trim();
  if (title.isEmpty) return null;
  final film = !work.series && work.show == null;
  if (quark && film && _postedOn.hasMatch(title)) {
    final before = title.replaceFirst(_postedOn, '').trim();
    if (originalQualityLabel(before) &&
        _filmYear.allMatches(before).any((m) => work.years.contains(m[1]))) {
      title = before;
    }
  }
  // Index descriptions may list a title inside a director's collection.
  // This is a traversal hint only, never an alias or a release.
  if (film && quark && _includesFilm(work, title)) {
    return CloudFilmHint(title, 0);
  }
  if (film &&
      quark &&
      _collection.hasMatch(title) &&
      !_skipListing.hasMatch(title) &&
      !originalExcludedRelease(title) &&
      (_franchiseCollection(work, title) ||
          row['listed'] is String &&
              work.keys.contains(originalNameKey(row['listed'] as String)) ||
          title
              .split(RegExp(r'[《》【】+、|/]'))
              .any((part) => work.keys.contains(originalNameKey(part))))) {
    return CloudFilmHint(title, 0);
  }
  if (film ? cloudNonFeature(title) : _skipListing.hasMatch(title)) return null;
  final year = (row['year'] ?? '').toString();
  final dated = RegExp(r'^(18|19|20)\d\d$').hasMatch(year);
  if (film && dated && work.years.isNotEmpty && !work.years.contains(year)) {
    return null;
  }
  final uhd = originalQualityLabel(raw);
  if (quark && !uhd && cinemaBluRay1080Label(title)) {
    // Qualify the identity separately. Never promote the directory to UHD,
    // and keep the release evidence for opaque names inside the directory.
    final clean = cinemaBluRayIdentity(title);
    if (clean.isEmpty || clean == title) return null;
    final identity = cloudFilmHint(work, {...row, 'note': clean}, quark: true);
    if (identity == null) return null;
    return CloudFilmHint(title, identity.level == 0 ? 0 : 2,
        catalogueTitle: identity.catalogueTitle);
  }
  if (quark && film && uhd) {
    final marker = _releaseToken.firstMatch(title);
    if (marker != null &&
        work.years.isNotEmpty &&
        _filmYear
            .allMatches(title, marker.end)
            .any(
              (m) =>
                  !work.years.contains(m[1]) &&
                  !work.names.any((s) => s.contains(m[1]!)) &&
                  !RegExp(
                    r'^\s*[x×]\s*\d{3,4}',
                    caseSensitive: false,
                  ).hasMatch(title.substring(m.end)),
            )) {
      return null;
    }
    if (marker != null &&
        marker.start > 0 &&
        RegExp(
          r'第\s*[一二三四五六七八九十0-9]+\s*[部季集]|外传|外傳|前传|前傳|续集|續集',
        ).hasMatch(title.substring(marker.end))) {
      return null;
    }
  }
  if (quark && !film && work.show == null && work.season != null) {
    final clean = title.replaceFirst(_catalogueIndex, '');
    if (_bonusPackDirectory(work, clean)) {
      return CloudFilmHint(title, uhd ? 3 : 2);
    }
    if (_extraEpisode.hasMatch(title) &&
        !work.names.any(_extraEpisode.hasMatch)) {
      return null;
    }
    if (clean != title && work.matchRelease(clean, tagged4K: true) != null) {
      return CloudFilmHint(title, uhd ? 3 : 2);
    }
  }
  if (quark && !film && _containsSeason(work, title)) {
    return CloudFilmHint(title, uhd ? 3 : 2);
  }
  if (quark && film) {
    if (uhd && _decoratedMovie(work, title)) return CloudFilmHint(title, 3);
    final candidate = _catalogueMovie(work, title, uhd);
    if (candidate != null) {
      // A separate, matching catalogue year must retain its priority even
      // when the title was normalized from a chart or a bilingual listing.
      if (candidate.level == 1 && dated && work.years.contains(year)) {
        return CloudFilmHint(candidate.title, 2);
      }
      return candidate;
    }
  }
  // A dated alternate title separated by a slash is only a lead. Do not
  // add it as an alias: the independent member check remains mandatory.
  if (film &&
      quark &&
      !originalLowerResolution(title) &&
      !originalExcludedRelease(title) &&
      work.years.isNotEmpty) {
    final names = RegExp(
      r'^([^/【】()]+(?:/[^/【】()]+){1,2})\s*\(((?:19|20)\d{2})\)(?:\s*【[^】]+】)*$',
    ).firstMatch(title);
    if (names != null && work.years.contains(names[2])) {
      final alternatives = names[1]!.split('/').map((s) => s.trim());
      if (!alternatives.any(
        (s) =>
            s.length < 2 ||
            s.length > 80 ||
            originalEpisode(s).episode != null ||
            RegExp(r'续集|外传|第.+[部季]|https?:|[:?#@=]').hasMatch(s),
      )) {
        for (final alias in alternatives) {
          if (work.keys.contains(originalNameKey(alias))) {
            return CloudFilmHint(
              '$alias (${names[2]})${uhd ? " 4K" : ""}',
              uhd ? 3 : 2,
            );
          }
        }
      }
    }
  }
  if (work.matchRelease(title, tagged4K: uhd) != null) {
    return CloudFilmHint(title, 3);
  }
  if (!quark ||
      originalLowerResolution(title) ||
      originalExcludedRelease(title)) {
    return null;
  }
  if (!film) {
    if (work.matchRelease(title, tagged4K: true) != null) {
      return CloudFilmHint(title, 2);
    }
    // A generic season pack is a directory lead only. Its members will
    // separately have to identify the requested show, season and episode.
    if (work.show != null || work.season == null) return null;
    if (_bilingualSeason(work, title)) {
      if (dated && work.years.isNotEmpty && !work.years.contains(year)) {
        return null;
      }
      return CloudFilmHint(title, uhd ? 3 : 2);
    }
    // A local title can arrive before overseas metadata. Accept a translation
    // for this share only if the dated record repeats the same season in both
    // languages and its separate alias field independently repeats the title.
    if (row['source'] == 'aipan' &&
        dated &&
        work.years.contains(year) &&
        !work.names.any((n) => _latin.hasMatch(n) && !_han.hasMatch(n))) {
      final labels = _seasonLabel.allMatches(title).toList();
      if (labels.length == 2 &&
          labels.last.end == title.length &&
          labels.every((m) => originalNumber(m[1] ?? m[2]) == work.season) &&
          work.keys.contains(
            originalNameKey(title.substring(0, labels.first.start)),
          ) &&
          _catalogueAliases(row).any(
            (aka) =>
                originalNameKey(aka) ==
                originalNameKey(title.substring(labels.first.start)),
          )) {
        final translation = title
            .substring(labels.first.end, labels.last.start)
            .trim();
        if (translation.length >= 3 &&
            translation.length <= 100 &&
            _latin.hasMatch(translation) &&
            !_han.hasMatch(translation) &&
            !_extraEpisode.hasMatch(translation) &&
            !_filmYear.hasMatch(translation)) {
          return CloudFilmHint(title, 2, catalogueTitle: translation);
        }
      }
    }
    final collection = _seasonCollection.firstMatch(title);
    if (collection != null &&
        work.keys.contains(
          originalNameKey(title.substring(0, collection.start)),
        ) &&
        (cinemaSeasonNumber(collection[1] ?? collection[2]!) ?? 0) >=
            work.season! &&
        !_extraEpisode.hasMatch(title)) {
      return CloudFilmHint(title, uhd ? 3 : 2);
    }
    final span = _seasonSpan.firstMatch(title);
    if (span != null) {
      final lo = cinemaSeasonNumber(span[1]!),
          hi = cinemaSeasonNumber(span[2]!);
      if (lo == null || hi == null || work.season! < lo || work.season! > hi) {
        return null;
      }
      final scoped = title.replaceRange(
        span.start,
        span.end,
        ' S${work.season} ',
      );
      if (work.matchRelease(scoped, tagged4K: true) != true) return null;
      return CloudFilmHint(title, uhd ? 3 : 2);
    }
    if (dated && work.years.isNotEmpty && !work.years.contains(year)) {
      return null;
    }
    // A limited series is often listed by its two titles or by a year
    // and a complete-pack label, with no explicit season. A directory lead
    // cannot on its own provide either a season or an episode for playback.
    if (work.season == 1) {
      final marker = _filmYear.firstMatch(title);
      final prefix = originalNameKey(title.substring(0, marker?.start));
      final known =
          work.keys.contains(prefix) ||
          work.keys.any(
            (k) =>
                prefix.startsWith(k) &&
                k != prefix.substring(k.length) &&
                work.keys.contains(prefix.substring(k.length)),
          );
      if (known && marker == null && dated) return CloudFilmHint(title, 2);
      if (known &&
          marker != null &&
          work.years.contains(marker[1]) &&
          (originalNameKey(title.substring(marker.end)).isEmpty ||
              RegExp(
                r'全集|全\s*\d+\s*集|\d+\s*集全|\bcomplete\b',
                caseSensitive: false,
              ).hasMatch(title)) &&
          !_seasonLabel.hasMatch(title) &&
          originalEpisode(title).episode == null) {
        return CloudFilmHint(title, uhd ? 3 : 2);
      }
    }
    final base = cinemaMediaBaseTitle(
      title,
    ).replaceFirst(RegExp(r'(?:全系列|全集|合集|全\d+集)$'), '');
    if (work.keys.contains(originalNameKey(base))) {
      return CloudFilmHint(title, uhd ? 3 : 1);
    }
    return null;
  }
  // Do not infer a release, resolution, sequel or episode from a search hit.
  // The directory must still pass the independent file and video checks.
  if (work.matchRelease(title, tagged4K: true) == false) {
    return CloudFilmHint(title, 2);
  }
  final clean = cinemaMediaBaseTitle(
    title.replaceFirst(RegExp(r'(?:网盘资源|网盘分享|夸克网盘)$'), '').trim(),
  );
  final tags = originalNameKey(clean);
  if (work.keys.contains(tags)) {
    return CloudFilmHint(
      title,
      uhd
          ? 3
          : dated
          ? 2
          : 1,
    );
  }
  if (dated && row['source'] == 'aipan') {
    // The query may occur only in the catalogue's AKA column. Allow an
    // exact alias and release year to nominate this single listing.
    if (work.years.contains(year) &&
        tags.length >= 3 &&
        clean.length < 120 &&
        !RegExp(
          r'https?://|第.+[部季集]|续集|外传|前传|后传|\d|\b(?:chapter|part|season|vol|ii|iii|iv|v|vi)\b',
          caseSensitive: false,
        ).hasMatch(clean) &&
        !work.keys.any((key) => tags.startsWith(key) || key.startsWith(tags)) &&
        _catalogueAliases(
          row,
        ).any((name) => work.keys.contains(originalNameKey(name)))) {
      return CloudFilmHint(title, 2, catalogueTitle: clean);
    }
    // Catalogue names can contain an original-language translation separated
    // by whitespace. Require an exact local title and a *different* script.
    for (final name in work.names) {
      if (!_han.hasMatch(name) || !clean.startsWith('$name ')) continue;
      final suffix = clean.substring(name.length).trim();
      // A catalogue may append a traditional or regional title. Only
      // inspect the directory; the suffix is not trusted as an alias.
      if (work.years.contains(year) &&
          RegExp(r'^[\u3400-\u9fff]{2,50}$').hasMatch(suffix) &&
          !RegExp(r'^(?:第|续集|續集|外传|外傳|前传|前傳|后传|後傳)').hasMatch(suffix)) {
        return CloudFilmHint(title, 2);
      }
      if ((_kana.hasMatch(suffix) ||
              _latin.hasMatch(suffix) && !_han.hasMatch(suffix)) &&
          !RegExp(
            r'^(?:\d|part\b|chapter\b|vol\b|season\b|s\d+|ii\b|iii\b)',
            caseSensitive: false,
          ).hasMatch(suffix)) {
        return CloudFilmHint(title, 2);
      }
    }
  }
  return null;
}

/// Use a dated catalogue's translations only for that exact listing.
/// Never let a public alias change BT identity, history or another share.
OriginalWork? cloudLocalAliases(
  OriginalWork work,
  Map row,
  CloudFilmHint hint,
) {
  if (row['source'] != 'aipan' ||
      hint.level == 0 ||
      work.show != null ||
      !work.years.contains(row['year']?.toString())) {
    return null;
  }
  final names = <String>{...work.names, ?hint.catalogueTitle};
  if (work.series) {
    if (hint.catalogueTitle == null || names.length == work.names.length) {
      return null;
    }
    return OriginalWork(
      names: names.toList(),
      years: work.years,
      doubanId: work.doubanId,
      imdbId: work.imdbId,
      season: work.season,
      episode: work.episode,
      episodeCount: work.episodeCount,
    );
  }
  for (final name in work.names) {
    if (hint.title.startsWith('$name ') && _han.hasMatch(name)) {
      final translated = hint.title.substring(name.length).trim();
      if ((_latin.hasMatch(translated) || _kana.hasMatch(translated)) &&
          translated.length <= 118) {
        names.add(translated);
      }
    }
  }
  names.addAll(_catalogueAliases(row));
  // Preserve the full subtitle and part number. "Part II" and "Part Two"
  // can be the same, but never infer a match from just a franchise stem.
  for (final name in names.toList()) {
    final m = _ordinal.firstMatch(name);
    if (m == null) continue;
    for (final group in _parts) {
      if (!group.contains(m[1]!.toLowerCase())) continue;
      for (final token in group) {
        names.add(name.replaceRange(m.start, m.end, 'Part $token'));
      }
    }
  }
  if (names.length == work.names.length) return null;
  return OriginalWork(
    names: names.toList(),
    years: work.years,
    actors: work.actors,
    doubanId: work.doubanId,
    imdbId: work.imdbId,
  );
}

const _parts = [
  ['one', 'i', '1'],
  ['two', 'ii', '2'],
  ['three', 'iii', '3'],
  ['four', 'iv', '4'],
  ['five', 'v', '5'],
  ['six', 'vi', '6'],
  ['seven', 'vii', '7'],
  ['eight', 'viii', '8'],
  ['nine', 'ix', '9'],
  ['ten', 'x', '10'],
];
final _ordinal = RegExp(
  r'\bpart[ ._-]+([a-z]+|\d{1,2})\b',
  caseSensitive: false,
);

/// A complete Chinese title + the same numbered international title + the
/// expected year are sufficient when a file adds a translated chapter name.
/// Never accept a franchise name alone or drop an ordinal.
bool cloudBilingualPart(
  OriginalWork work,
  String file, {
  required bool tagged,
}) {
  if (work.series ||
      work.show != null ||
      work.years.isEmpty ||
      !tagged && !originalQualityLabel(file) ||
      originalLowerResolution(file) ||
      !_han.hasMatch(file) ||
      cloudNonFeature(file)) {
    return false;
  }
  final split = _ordinal.firstMatch(file);
  if (split == null) return false;
  final year = _filmYear.firstMatch(file.substring(split.end));
  if (year == null || !work.years.contains(year[1])) return false;
  final subtitle = file.substring(split.end, split.end + year.start);
  if (subtitle.length > 72 ||
      !RegExp(r"^[ .:_'A-Za-z-]*$").hasMatch(subtitle) ||
      RegExp(
        r'\b(part|volume|chapter|season|episode|sequel|vs|ii|iii|iv|vi)\b',
        caseSensitive: false,
      ).hasMatch(subtitle)) {
    return false;
  }
  final number = _parts
      .where((g) => g.contains(split[1]!.toLowerCase()))
      .firstOrNull;
  if (number == null) return false;
  final prefix = originalNameKey(file.substring(0, split.start));
  for (final alias in work.names) {
    final mark = _ordinal.firstMatch(alias);
    if (mark == null ||
        mark.end != alias.length ||
        !number.contains(mark[1]!.toLowerCase())) {
      continue;
    }
    final stem = originalNameKey(alias.substring(0, mark.start));
    if (stem.length < 4 || !_latin.hasMatch(stem) || !prefix.endsWith(stem)) {
      continue;
    }
    final local = prefix.substring(0, prefix.length - stem.length);
    if (_han.hasMatch(local) && work.keys.contains(local)) return true;
  }
  return false;
}
