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
  r'^(?:(?:[\s\p{So}\uFE0F]+)|(?:(?:【标题】\s*[:：]?\s*|(?:标题|资源名称|影片名称|片名|名称|电影)\s*[:：]\s*))|(?:[\[【](?:电影|影视|动画电影|动画|原盘|修复版|剧集|资源|高清|4K|UHD|蓝光|豆瓣\s*TOP\s*\d{1,4})[\]】]))+',
  unicode: true,
  caseSensitive: false,
);

/// A Chinese alias must retain a query slot even when metadata supplies several
/// international titles first. Keep the actual title spelling for the index.
List<String> cloudQueryNames(OriginalWork work, {bool supplemental = false}) {
  final seen = <String>{};
  final choices = <String>[];
  for (final raw in work.names) {
    if (raw.length > 150 || raw.contains('://')) continue;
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
          !s.contains('://') &&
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
  final queries = <String>{
    ?other,
    base,
    if (season != null && work.show == null) ...[
      '$base 全集',
      '$base S${season.toString().padLeft(2, '0')}',
      '$base 全$season季',
    ],
    '$base 2160p',
    if (work.show == null && season == null) '$base UHD',
    ...names.skip(2),
  };
  return queries.where((s) => s.length <= 150).take(6).toList();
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

enum CloudFolderIdentity { none, manual, exact }

// A title in a share description is a discovery lead only. A real directory
// and an opaque video member are both required to inherit an identity.
final _renditionFolder = RegExp(
  r'^(?:4k|2160p|uhd|原盘|原画|正片|蓝光|hdr10?|remux|dovi)(?:[ ._-]+(?:4k|2160p|uhd|hdr10?|hevc|x265|remux|dovi|中字))*$',
  caseSensitive: false,
);
final _opaqueMember = RegExp(
  r'^(?:[a-f0-9]{16,128}|[0-9]{8,32}|[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}|(?=[a-z0-9_-]*[a-z])(?=[a-z0-9_-]*[0-9])[a-z0-9_-]{10,96})$',
  caseSensitive: false,
);
final _extraMember = RegExp(
  r'(?:^|[^a-z])(?:bonus|extras?|featurette|deleted|behind|interview|clips?|making[ ._-]?of|disc[ ._-]?\d+|cd[ ._-]?\d+|part[ ._-]?\d+)(?![a-z])|特典|特辑|制作花絮|幕后|预览|删减片段|上半部|下半部',
  caseSensitive: false,
);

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
  if (parts.length > 1 && _renditionFolder.hasMatch(parts.last)) {
    parts.removeLast();
  }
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
      !work.keys.contains(other)) {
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
      originalLowerResolution(path) ||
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
  return _seasonSpan.hasMatch(title) ||
      _seasonCollection.hasMatch(title) ||
      _bilingualSeason(work, title) ||
      work.matchRelease(title, tagged4K: true) == true;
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
      originalLowerResolution(path) ||
      originalExcludedRelease(path) ||
      _skipListing.hasMatch(path)) {
    return false;
  }
  final parts = cinemaIdentityTypography(
    path,
  ).split('/').where((s) => s.isNotEmpty).toList();
  if (parts.length < 2) return false;
  final file = _numberedMember.firstMatch(parts.removeLast());
  if (file == null ||
      originalNumber(file[2] ?? file[3] ?? file[4] ?? file[5]) != episode ||
      file[1] != null && originalNumber(file[1]) != season) {
    return false;
  }
  // One optional rendition-only directory, never an arbitrary descendant.
  if (parts.length > 1 &&
      RegExp(
        r'^(?:4K|2160p|UHD)$',
        caseSensitive: false,
      ).hasMatch(parts.last)) {
    parts.removeLast();
  }
  var parent = parts.removeLast().trim();
  final folder = _seasonFolder.firstMatch(cinemaMediaBaseTitle(parent));
  if (folder != null) {
    if (parts.isEmpty || originalNumber(folder[1] ?? folder[2]) != season) {
      return false;
    }
    parent = parts.removeLast().trim();
  }
  if (_bilingualSeason(work, parent)) return true;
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

CloudFilmHint? cloudFilmHint(
  OriginalWork work,
  Map row, {
  required bool quark,
}) {
  final raw = (row['note'] ?? '').toString().trim().split('\n').first;
  if (raw.isEmpty || raw.length > 500) return null;
  final title = cinemaIdentityTypography(
    raw,
  ).replaceFirst(_leadingLabel, '').trim();
  if (title.isEmpty) return null;
  final film = !work.series && work.show == null;
  // Index descriptions may list a title inside a director's collection.
  // This is a traversal hint only, never an alias or a release.
  if (film &&
      quark &&
      _collection.hasMatch(title) &&
      !_skipListing.hasMatch(title) &&
      !originalExcludedRelease(title) &&
      (row['listed'] is String &&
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
          RegExp(
            r'全集|全\s*\d+\s*集|\d+\s*集全|\bcomplete\b',
            caseSensitive: false,
          ).hasMatch(title) &&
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
