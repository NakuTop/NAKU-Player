import 'cinema_bluray.dart';
import 'cinema_cloud_origin.dart';
import 'dart:math' as math;
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'cinema_media_identity.dart';
import 'cinema_variety_episode.dart';

String originalNameKey(String s) => cinemaIdentityTypography(
  s,
).toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

final _quality = RegExp(
  r'(?:^|[^a-z0-9])(?:2160[ ._-]*p|4[ ._-]*k|uhd|(?:3840|4096)\s*[x×]\s*\d{3,4})(?![a-z0-9])|超高清',
  caseSensitive: false,
);
final _unsuitable = RegExp(
  r'(?:^|[^a-z0-9])(?:sample|trailer|featurettes?|extras?|up[ ._-]?scal(?:e[d]?|ing)|hdcam|camrip|telesync)(?![a-z0-9])|花絮|预告|預告|升频|升頻',
  caseSensitive: false,
);
// "UHD BluRay 1080p" describes the disc used for a lower-resolution encode.
final _lowerResolution = RegExp(
  r'(?:^|[^a-z0-9])(?:(?:360|480|540|576|720|1080|1440)[pi]|(?:1280x720|1920x1080|2560x1440))(?![a-z0-9])',
  caseSensitive: false,
);
final _year = RegExp(r'(?<!\d)((?:18|19|20)\d{2})(?!\d)');
final _filmQualifier = RegExp(
  r'(?:[\s._\[\]【】()-]+(?:digitally[\s._-]+)?(?:remastered|restored|remaster|restoration|(?:the[\s._-]+)?final[\s._-]+cut|director(?:[\x27’]?s)?[\s._-]+cut|theatrical[\s._-]+cut|extended[\s._-]+(?:cut|edition)|修复版|修復版|重制版|重製版)[\s._\[\]【】()-]*)$',
  caseSensitive: false,
);
const _digits = r'[0-9零一二两兩三四五六七八九十百]+';
final _scope = RegExp(
  r'(?<![a-z0-9])(?:s(?:eason[ ._-]*)?(\d{1,2})(?:[ ._-]*e(?:pisode[ ._-]*)?(\d{1,4}))?|(\d{1,2})x(\d{1,4}))(?![a-z0-9])|第\s*(' +
      _digits +
      r')\s*季(?:[ ._-]*第\s*(' +
      _digits +
      r')\s*[集话話])?',
  caseSensitive: false,
);
final _episodeOnly = RegExp(
  r'(?:第\s*(' +
      _digits +
      r')\s*[集话話]|(?<![a-z0-9])(?:ep(?:isode)?|e)[ ._-]*(\d{1,4})(?![a-z0-9]))',
  caseSensitive: false,
);
final _completeSeries = RegExp(r'全\s*(' + _digits + r')\s*[集话話]');
final _multiple = RegExp(
  r'(?:e\d{1,4}|第\s*\d+\s*集)\s*(?:[-~至到]\s*(?:e|第)?\d|e\d)|s\d{1,2}\s*[-~]\s*s?\d',
  caseSensitive: false,
);
final _seasonRange = RegExp(
  r'(?<![a-z0-9])s(\d{1,2})\s*[-~–]\s*s(\d{1,2})(?![a-z0-9])',
  caseSensitive: false,
);
final _video = RegExp(
  r'\.(?:mkv|mp4|m4v|mov|webm|ts|m2ts)$',
  caseSensitive: false,
);

final _releaseGroup = RegExp(r'^\s*[\[【][^\[\]【】\r\n]{1,64}[\]】]\s*');
final _numberedFileEpisode = RegExp(
  r'(?:\[(\d{2,3})(?:v\d+)?\]|\s+[-–]\s+(\d{2,3})(?:v\d+)?)(?=\s*\[|\s*$|\.(?:mkv|mp4|m4v)$)',
  caseSensitive: false,
);
RegExpMatch? _groupedEpisode(String name) {
  if (!_releaseGroup.hasMatch(name)) return null;
  final found = _numberedFileEpisode.allMatches(name);
  return found.length == 1 ? found.first : null;
}

// Some encoders append "(2160p x265 10bit S95 Group)" to an episode. Its
// A season directory can carry the same encoder tag as its episode files.
final _encoderBlock = RegExp(r'[\[(][^\])\r\n]{1,160}[\])]');
final _encoderSetting = RegExp(
  r'((?:8|10|12)[ ._-]*bit[ ._-]+)s[5-9]\d(?=[ ._-]+[a-z])(?![ ._-]+(?:e(?:pisode|p)?|s(?:eason)?)[ ._-]*\d)',
  caseSensitive: false,
);
// "E01 - 2160p" is a rendition, while "E01-02" names two episodes.
// A second spelling of the same episode is not a range either.
final _technicalSeparator = RegExp(
  r'[-–—]\s*(?=(?:2160p|1080p|4k|(?:3840|4096)\s*[x×]\s*\d{3,4}|(?:8|10|12)[ .-]*bit)(?![a-z0-9]))',
  caseSensitive: false,
);
final _translatedEpisode = RegExp(
  r'(e(\d{1,4}))\s*[-–—]\s*(第\s*(\d+)\s*[集话話])',
  caseSensitive: false,
);
String _episodeIdentity(String text) {
  if (text.contains('-') || text.contains('–') || text.contains('—')) {
    text = text.replaceAll(_technicalSeparator, ' ').replaceAllMapped(
      _translatedEpisode,
      (m) => originalNumber(m[2]) == originalNumber(m[4])
          ? '${m[1]} ${m[3]}'
          : m[0]!,
    );
  }
  if (!text.contains('(') && !text.contains('[')) return text;
  return text.replaceAllMapped(_encoderBlock, (block) {
    final tag = block[0]!;
    if (!_quality.hasMatch(tag) ||
        !_encoderSetting.hasMatch(tag) ||
        !_scope.hasMatch(text.substring(0, block.start))) {
      return tag;
    }
    return tag.replaceAllMapped(_encoderSetting, (m) => m[1]!);
  });
}

bool originalVideoFilename(String name) => _video.hasMatch(name);
bool originalExcludedRelease(String name) => _unsuitable.hasMatch(name);
bool originalLowerResolution(String name) => _lowerResolution.hasMatch(name);
bool originalQualityLabel(String name) => _quality.hasMatch(name);

int? originalNumber(String? s) {
  if (s == null || s.isEmpty) return null;
  final plain = int.tryParse(s);
  if (plain != null) return plain;
  const digits = '零一二三四五六七八九';
  int total = 0, digit = 0;
  for (final c in s.replaceAll('两', '二').replaceAll('兩', '二').split('')) {
    if (c == '百' || c == '十') {
      total += math.max(digit, 1) * (c == '百' ? 100 : 10);
      digit = 0;
    } else {
      digit = digits.indexOf(c);
      if (digit < 0) return null;
    }
  }
  return total + digit;
}

({int season, int? episode}) _numbers(RegExpMatch m) => (
  season: originalNumber(m[1] ?? m[3] ?? m[5])!,
  episode: originalNumber(m[2] ?? m[4] ?? m[6]),
);

({int? season, int? episode}) originalEpisode(String text) {
  text = _episodeIdentity(cinemaIdentityTypography(text.trim()));
  if (_multiple.hasMatch(text) || _unsuitable.hasMatch(text)) {
    return (season: null, episode: null);
  }
  final matches = _scope.allMatches(text).toList();
  if (matches.length > 1) return (season: null, episode: null);
  final s = matches.isEmpty ? null : _numbers(matches.single);
  final e = _episodeOnly.firstMatch(text) ?? _groupedEpisode(text);
  return (
    season: s?.season,
    episode: s?.episode ?? originalNumber(e?[1] ?? e?[2]) ?? int.tryParse(text),
  );
}

class OriginalWork {
  OriginalWork({
    required this.names,
    required this.years,
    this.actors = '',
    this.doubanId = '',
    this.imdbId = '',
    this.episodeCount = 0,
    this.show,
    this.season,
    this.episode,
  }) : keys = names.map(originalNameKey).where((s) => s.isNotEmpty).toSet();
  final List<String> names;
  final String actors;
  final String doubanId, imdbId;
  final Set<String> keys, years;
  final int? season, episode;
  final int episodeCount;
  final CinemaShowEpisode? show;
  bool get series => season != null;
  String get key {
    final base =
        '${(keys.toList()..sort()).join('|')}/${(years.toList()..sort()).join(',')}/$season/$episode';
    final broadcast = show;
    return broadcast == null
        ? base
        : [
            base,
            broadcast.day,
            broadcast.issue,
            broadcast.section.name,
            broadcast.edition,
            broadcast.part,
          ].join('/');
  }

  bool matchesBroadcast(String text) {
    final target = show;
    if (target == null) return false;
    final mark = RegExp(
      r'(?:19|20)\d{6}|第\s*[零〇一二两兩三四五六七八九十百\d]+\s*期',
    ).firstMatch(CinemaShowEpisode.searchText(text));
    if (mark == null) return false;
    final label = CinemaShowEpisode(
      CinemaShowEpisode.searchText(
        text,
      ).substring(mark.start).replaceAll(RegExp(r'[._]'), ' '),
    );
    if (target.section != label.section ||
        target.edition != label.edition ||
        target.part != label.part) {
      return false;
    }
    if (target.day.isNotEmpty &&
            label.day.isNotEmpty &&
            target.day != label.day ||
        target.issue.isNotEmpty &&
            label.issue.isNotEmpty &&
            target.issue != label.issue) {
      return false;
    }
    return target.day.isNotEmpty && target.day == label.day ||
        target.issue.isNotEmpty && target.issue == label.issue;
  }

  bool _matchesPrefix(String prefix) {
    var name = originalNameKey(prefix);
    if (keys.contains(name)) return true;
    final group = _releaseGroup.firstMatch(prefix);
    if (group != null) {
      name = originalNameKey(prefix.substring(group.end));
      if (keys.contains(name)) return true;
    }
    // Bilingual releases commonly put both complete names before the year.
    for (final alias in keys) {
      if (!name.startsWith(alias)) continue;
      final other = name.substring(alias.length);
      if (other != alias && keys.contains(other)) return true;
    }
    return false;
  }

  // Some release names omit articles from long English titles. Only use this
  // comparison when the index also identifies the same IMDb movie.
  bool _matchesVerifiedFilmPrefix(String value) {
    List<String> words(String text) => RegExp(r'[a-z0-9]+')
        .allMatches(text.toLowerCase())
        .map((m) => m[0]!)
        .where((word) => !const {'a', 'an', 'the'}.contains(word))
        .toList();
    if (RegExp(r'[^\x00-\x7F]').hasMatch(value)) return false;
    final tokens = words(value);
    if (tokens.length < 3) return false;
    final key = tokens.join(' ');
    return names.any(
      (name) =>
          !RegExp(r'[^\x00-\x7F]').hasMatch(name) &&
          words(name).join(' ') == key,
    );
  }

  bool _matchesDatedTitle(String prefix) {
    final year = _year.allMatches(prefix).lastOrNull;
    return year != null &&
        years.contains(year[1]) &&
        _matchesPrefix(prefix.substring(0, year.start)) &&
        originalNameKey(prefix.substring(year.end)).isEmpty;
  }

  /// Torrent indexes must carry their own disc provenance. A file reader
  /// checks the track again before handing it off for playback.
  bool? matchOriginalRelease(
    String name, {
    bool verifiedIdentity = false,
    bool tagged4K = false,
  }) {
    final disc = cinemaBluRay1080Label(name);
    final identity = disc ? cinemaBluRayIdentity(name) : name;
    final match = matchRelease(
      identity,
      verifiedIdentity: verifiedIdentity,
      tagged4K: disc || tagged4K,
    );
    if (match != null || !disc || !verifiedIdentity || series ||
        _year.hasMatch(identity) || _scope.hasMatch(identity) ||
        _unsuitable.hasMatch(name) || _multiple.hasMatch(name) ||
        !originalVideoFilename(name)) {
      return match;
    }
    // A verified film file can omit the year and have codec tags after
    // the rendition. Require an exact title before that rendition.
    final boundary = _lowerResolution.firstMatch(name);
    if (boundary == null) return null;
    final prefix = cinemaBluRayIdentity(name.substring(0, boundary.start));
    return _matchesPrefix(prefix) ? false : null;
  }

  /// Match work identity before ranking. A season pack still needs a unique
  /// member from its real manifest before it can be played.
  bool? matchRelease(
    String name, {
    bool verifiedIdentity = false,
    bool tagged4K = false,
  }) {
    name = _episodeIdentity(cinemaIdentityTypography(name));
    final range = _seasonRange.firstMatch(name);
    if (range != null) {
      if (!series ||
          season! < int.parse(range[1]!) ||
          season! > int.parse(range[2]!) ||
          _episodeOnly.hasMatch(name)) {
        return null;
      }
      name = name.replaceRange(range.start, range.end, 'S$season');
    }
    if (!(tagged4K || _quality.hasMatch(name)) ||
        _lowerResolution.hasMatch(name) ||
        _unsuitable.hasMatch(name) ||
        _multiple.hasMatch(name) ||
        RegExp(
          r'\.(?:exe|app|dmg|zip|rar|lnk|scr)(?:$|\s)',
          caseSensitive: false,
        ).hasMatch(name)) {
      return null;
    }
    if (show != null) {
      final normalized = CinemaShowEpisode.searchText(name);
      final mark = RegExp(r'(?:19|20)\d{6}|第\s*\d+\s*期').firstMatch(normalized);
      if (mark == null || !matchesBroadcast(normalized)) return null;
      final prefix = normalized.substring(0, mark.start);
      final statedSeason = _scope.firstMatch(prefix);
      if (statedSeason != null && _numbers(statedSeason).season != season) {
        return null;
      }
      if (!_matchesPrefix(
        statedSeason == null ? prefix : prefix.substring(0, statedSeason.start),
      )) {
        return null;
      }
      if (season != 1 && statedSeason == null && show!.day.isEmpty) return null;
      return false;
    }
    final scopes = _scope.allMatches(name).toList();
    if (!series) {
      if (scopes.isNotEmpty) return null;
      String beforeQualifier(String prefix) =>
          prefix.replaceFirst(_filmQualifier, '');
      for (final y in _year.allMatches(name)) {
        final prefix = beforeQualifier(name.substring(0, y.start));
        if ((years.contains(y[1]) || verifiedIdentity && years.isEmpty) &&
            (_matchesPrefix(prefix) ||
                verifiedIdentity && _matchesVerifiedFilmPrefix(prefix))) {
          return false;
        }
      }
      if (!verifiedIdentity) return null;
      final quality = _quality.firstMatch(name);
      final prefix = beforeQualifier(
        name
            .substring(0, quality?.start ?? name.length)
            .replaceFirst(_video, ''),
      );
      if (_matchesPrefix(prefix)) return false;
      return null;
    }
    if (scopes.isEmpty && season == 1) {
      // A dated first-run series may be published without a season number.
      // Require a unique episode marker or an independently known pack size.
      final single = _episodeOnly.allMatches(name).singleOrNull;
      final complete = _completeSeries.allMatches(name).singleOrNull;
      if (single != null &&
          !_completeSeries.hasMatch(name) &&
          originalNumber(single[1] ?? single[2]) == episode &&
          _matchesDatedTitle(name.substring(0, single.start))) {
        return false;
      }
      if (complete != null &&
          !_episodeOnly.hasMatch(name) &&
          episode != null &&
          episode! <= episodeCount &&
          originalNumber(complete[1]) == episodeCount &&
          _matchesDatedTitle(name.substring(0, complete.start))) {
        return true;
      }
      final tag = _groupedEpisode(name);
      if (tag != null &&
          originalNumber(tag[1] ?? tag[2]) == episode &&
          originalVideoFilename(name) &&
          _matchesPrefix(name.substring(0, tag.start))) {
        return false;
      }
    }
    if (scopes.length != 1) return null;
    final m = scopes.single, n = _numbers(m);
    if (n.season != season || n.episode != null && n.episode != episode) {
      return null;
    }
    var prefix = name.substring(0, m.start);
    // A release may use the show's premiere year or the season's air year.
    if (!_matchesPrefix(prefix)) {
      final y = _year.allMatches(prefix).lastOrNull;
      if (y == null ||
          !years.contains(y[1]) ||
          originalNameKey(prefix.substring(y.end)).isNotEmpty) {
        return null;
      }
      prefix = prefix.substring(0, y.start);
    }
    if (!_matchesPrefix(prefix)) return null;
    final e = _episodeOnly.firstMatch(name.substring(m.end));
    if (e != null && originalNumber(e[1] ?? e[2]) != episode) return null;
    return n.episode == null && e == null;
  }
}

final _chineseSubtitles = RegExp(
  r'中[英日韓韩]双[语語字]|中[英日韓韩]雙[語语字]|中英(?:文)?(?:字幕|双字|雙字)|简繁(?:英|中|字幕)|簡繁(?:英|中|字幕)|'
  r'(?:中文|简体|簡體|繁体|繁體)(?:[中双雙]文?)?字幕|(?:内封|內封|内嵌|內嵌|外挂|外掛|国配|國配)?中字|'
  r'(?<![a-z0-9])(?:chs|cht|zh[-_]han[st])(?:subs?)?(?![a-z0-9])|'
  r'(?<![a-z])(?:chinese|mandarin|zh)[ ._-]*(?:subtitles?|subs?|cc)(?![a-z])|'
  r'(?:subtitles?|subs?)\s*[:=]\s*(?:traditional |simplified )?(?:chinese|mandarin|zh)\b',
  caseSensitive: false,
);
bool originalChineseSubtitles(String value) {
  final text = value
      .replaceAll(
        RegExp(
          r'(?:audio|dub|音轨|音軌|配音)\s*[:：=][^\n|;；]*?(?=(?:subtitles?|subs|字幕)\s*[:：=]|[\n|;；]|$)',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(
        RegExp(
          r'(?:无|無|不含|不带|不帶)(?:简体|繁体|簡體|繁體)?(?:中文字幕|中字)|(?:no|without)[ ._-]+(?:chinese[ ._-]+sub(?:title)?s?|chs|cht)|(?:chs|cht|zh[-_]han[st])[ ._-]*(?:dub(?:bed)?|audio)',
          caseSensitive: false,
        ),
        ' ',
      );
  if (_chineseSubtitles.hasMatch(text)) return true;
  final list = RegExp(
    r'(?:字幕|subtitles?|subs)\s*[:：=]\s*([^\n;；|]+)',
    caseSensitive: false,
  ).firstMatch(text)?[1];
  return list != null &&
      RegExp(
        r'(?<![a-z])(?:chinese|zh(?:[-_](?:cn|tw|hk|han[st]))?|zho|chi)(?![a-z])|简体|繁体|簡體|繁體|中文',
        caseSensitive: false,
      ).hasMatch(
        list
            .split(
              RegExp(
                r'\b(?:audio|dub)\s*[:=]|音[轨軌]\s*[:：=]',
                caseSensitive: false,
              ),
            )
            .first,
      );
}

enum OriginalTransport { torrent, archive, hls, file, cloud }

/// Exists for the current playback only. Never store signed links in a
/// torrent reference or send a provider's headers to a paired device.
class OriginalOnline {
  const OriginalOnline(
    this.kind,
    this.uri, {
    this.headers = const {},
    this.discCandidate = false,
    this.cloud,
    this.miniTicket,
    this.miniRank = 0,
    this.miniVerified = false,
    this.miniBluRay1080 = false,
    this.miniRequiresConversion = false,
    this.miniResolution = '',
    this.miniSupplemental = false,
    this.miniPart,
    this.miniSubtitle,
    this.miniTranslation,
    this.seconds = 0,
    this.source = '',
  });
  // Direct film releases still require a real track probe before playback.
  final bool discCandidate;
  final CloudMedia? cloud;
  // Opaque and session-local. Not part of identity, sync or history.
  final String? miniTicket;
  final int miniRank;
  // Keep verified/slow flags independent of the hardware negotiation.
  // Among equally healthy grants, start the one the TV can play natively.
  final bool miniRequiresConversion;
  int get miniPlaybackOrder =>
      (miniBluRay1080 ? 8 : 0) + miniRank * 2 + (miniRequiresConversion ? 1 : 0);
  // Trust the paired Mini's track probe, never a release name or rank.
  final bool miniVerified;
  final bool miniBluRay1080;
  final String miniResolution;
  final bool miniSupplemental;
  final int? miniPart;
  bool get supplemental => miniSupplemental || cloud?.supplemental == true;
  String get resolution => cloud?.verifiedSize ?? miniResolution;
  int? get part => cloud?.supplementPart ?? miniPart;
  bool get verifiedMiniAlternative =>
      miniSupplemental && miniTicket != null && miniVerified &&
      kind == OriginalTransport.cloud && uri.scheme == 'mini-media' &&
      miniResolution.isNotEmpty;
  final Future<({String name, String text})?> Function()? miniSubtitle;
  final Future<List<String>?> Function(List<String>)? miniTranslation;
  final OriginalTransport kind;
  final Uri uri;
  final Map<String, String> headers;
  final int seconds;
  final String source;
}

class OriginalEdition {
  const OriginalEdition({
    required this.hash,
    required this.name,
    required this.size,
    required this.seeds,
    required this.pack,
    required this.magnet,
    this.subtitleHint = false,
    this.online,
  });
  factory OriginalEdition.fromOnline(
    String name,
    OriginalOnline online, {
    int size = 0,
  }) {
    final keys = online.headers.keys.toList()..sort();
    final key = jsonEncode([
      online.kind.name,
      online.uri.toString(),
      for (final key in keys) [key, online.headers[key]],
    ]);
    return OriginalEdition(
      hash: 'web-${sha256.convert(utf8.encode(key))}',
      name: name,
      size: size,
      seeds: 0,
      pack: false,
      magnet: '',
      online: online,
    );
  }
  final OriginalOnline? online;
  OriginalTransport get transport => online?.kind ?? OriginalTransport.torrent;
  final String hash, name, magnet;
  final int size, seeds;
  final bool pack;
  final bool subtitleHint;
  bool get chineseSubtitles => subtitleHint || originalChineseSubtitles(name);
  bool get bluRay1080 {
    final media = online;
    if (media == null) return cinemaBluRay1080Label(name);
    if (media.kind != OriginalTransport.cloud) return media.discCandidate;
    if (media.miniTicket != null) {
      return media.miniVerified && media.miniBluRay1080 &&
          !media.miniSupplemental && media.uri.scheme == 'mini-media';
    }
    return (media.cloud?.bluRay1080 == true || media.discCandidate) &&
        media.cloud?.supplemental != true;
  }

  bool acceptsOriginalFrame(int width, int height) =>
      cinemaUhdFrame(width, height) ||
      bluRay1080 && cinemaBluRayFrame(width, height);

  int compareAvailability(OriginalEdition other) {
    if (bluRay1080 != other.bluRay1080) return bluRay1080 ? 1 : -1;
    if (chineseSubtitles != other.chineseSubtitles) {
      return chineseSubtitles ? -1 : 1;
    }
    return other.seeds.compareTo(seeds);
  }

  OriginalEdition mergeIndexEvidence(OriginalEdition other) {
    // Conflicting labels for the same hash cannot promote a disc rip to UHD.
    final labelled = bluRay1080 != other.bluRay1080
        ? (bluRay1080 ? this : other)
        : !chineseSubtitles && other.chineseSubtitles ? other : this;
    final uri = Uri.parse(magnet);
    final existing = uri.queryParametersAll['tr'] ?? const <String>[];
    final trackers = {
      ...existing,
      ...?Uri.parse(other.magnet).queryParametersAll['tr'],
    };
    final count = seeds >= other.seeds ? seeds : other.seeds;
    if (identical(labelled, this) &&
        (chineseSubtitles || !other.chineseSubtitles) &&
        count == seeds &&
        trackers.length == existing.length) {
      return this;
    }
    return OriginalEdition(
      hash: hash,
      name: labelled.name,
      size: labelled.size,
      pack: labelled.pack,
      seeds: count,
      subtitleHint: chineseSubtitles || other.chineseSubtitles,
      magnet: Uri.parse(labelled.magnet)
          .replace(
            queryParameters: {
              ...Uri.parse(labelled.magnet).queryParametersAll,
              'tr': trackers.toList(),
            },
          )
          .toString(),
    );
  }

  String get bluRayLabel {
    final raster = online?.resolution ?? '';
    return raster.isEmpty || raster == '1920×1080' ? '蓝光 1080p' : '蓝光 $raster';
  }

  String get label {
    if (online case final media?) {
      final disc = media.discCandidate ? ' · 蓝光' : '';
      return switch (media.kind) {
        OriginalTransport.cloud => [
          if (media.source.isNotEmpty) media.source,
          if (bluRay1080) bluRayLabel,
          '${(size / 1e9).toStringAsFixed(1)} GB',
        ].join(' · '),
        OriginalTransport.archive =>
          '公开原文件$disc · ${(size / 1e9).toStringAsFixed(1)} GB',
        OriginalTransport.hls => '${media.source}$disc · HLS',
        _ => '${media.source}$disc · 直连',
      };
    }
    final s = name.toLowerCase();
    final format = s.contains('remux')
        ? 'Remux'
        : RegExp(r'blu[ .-]?ray|brrip').hasMatch(s)
        ? '蓝光'
        : s.contains('web')
        ? 'WEB'
        : '原片';
    return [
      if (chineseSubtitles) '中字',
      if (pack) '整季',
      bluRay1080 ? bluRayLabel : format,
      '${(size / (1 << 30)).toStringAsFixed(1)} GB',
    ].join(' · ');
  }
}

typedef OriginalSelection = ({
  OriginalMatches matches,
  OriginalEdition edition,
});

class OriginalMatches {
  const OriginalMatches(this.work, this.editions);
  final OriginalWork work;
  final List<OriginalEdition> editions;
  bool acceptsEpisode(String label) {
    if (!work.series) return true;
    final part = originalEpisode(label);
    return (part.season == null || part.season == work.season) &&
        part.episode == work.episode;
  }
}

class OriginalFile {
  const OriginalFile(this.id, this.path, this.length);
  final int id, length;
  final String path;
}

final _genericFeature = RegExp(
  r'^(?:movie|main(?:feature)?|feature|video|正片|[0-9]{1,5}|[a-f0-9]{20,64})$',
);

OriginalFile? originalMainFile(
  OriginalWork work,
  OriginalEdition edition,
  List<OriginalFile> manifest,
) {
  final disc = edition.bluRay1080;
  bool eligibleVideo(OriginalFile file) {
    if (!disc) return !_lowerResolution.hasMatch(file.path);
    if (!cinemaBluRayMember(file.path, listing: edition.name)) return false;
    final leaf = file.path.replaceAll('\\', '/').split('/').last;
    if (_quality.hasMatch(leaf) && !_lowerResolution.hasMatch(leaf)) return false;
    if (work.show != null) return true;
    if (work.series) {
      // A matching episode number in a file explicitly naming another
      // series is never sufficient, even in an apparently correct pack.
      final marker = _scope.firstMatch(leaf);
      if (marker == null || marker.start == 0) return true;
      return work.matchRelease(cinemaBluRayIdentity(leaf), tagged4K: true) != null;
    }
    // Reject a different feature inside a generic or mixed collection.
    final stem = cinemaBluRayIdentity(leaf).replaceFirst(_video, '');
    if (_year.hasMatch(stem) || _scope.hasMatch(stem)) {
      return work.matchRelease(stem, tagged4K: true) != null;
    }
    if (cinemaBluRay1080Label(leaf)) {
      return work.matchOriginalRelease(leaf, verifiedIdentity: true) != null;
    }
    final boundary = _lowerResolution.firstMatch(leaf);
    final prefix = boundary == null ? stem : leaf.substring(0, boundary.start);
    return work._matchesPrefix(prefix) ||
        _genericFeature.hasMatch(originalNameKey(prefix));
  }
  final videos = manifest
      .where(
        (f) =>
            f.id >= 0 &&
            f.length > 0 &&
            _video.hasMatch(f.path) &&
            eligibleVideo(f) &&
            !_unsuitable.hasMatch(f.path),
      )
      .toList();
  if (work.show != null) {
    final files = videos.where(
      (f) => work.matchesBroadcast(f.path.split('/').last),
    );
    return files.singleOrNull;
  }
  if (!work.series) {
    final main = videos.where((f) => f.length >= 128 * 1024 * 1024);
    return main.length == 1
        ? main.single
        : videos.length == 1
        ? videos.single
        : null;
  }
  final hits = <OriginalFile>[];
  for (final f in videos) {
    final parts = f.path.replaceAll('\\', '/').split('/');
    if (_multiple.hasMatch(_episodeIdentity(parts.last))) continue;
    final scopes = parts
        .expand(
          (part) => _scope.allMatches(
            _episodeIdentity(part).replaceAll(_seasonRange, ' '),
          ),
        )
        .map(_numbers)
        .toList();
    if (_seasonRange.hasMatch(edition.name) &&
        !scopes.any((s) => s.season == work.season)) {
      continue;
    }
    if (scopes.any(
      (p) =>
          p.season != work.season ||
          p.episode != null && p.episode != work.episode,
    )) {
      continue;
    }
    final basename = parts.last.replaceFirst(_video, '');
    final leaf = originalEpisode(basename);
    if (leaf.episode != null && leaf.episode != work.episode) continue;
    // A pack directory gives season context, never the member's episode.
    if (leaf.episode == work.episode &&
        (leaf.season == null || leaf.season == work.season)) {
      hits.add(f);
    } else if (!edition.pack &&
        videos.length == 1 &&
        leaf.episode == null &&
        !RegExp(
          r'(?:^|[^a-z0-9])(?:e|ep)\d|第.+[集话話]',
          caseSensitive: false,
        ).hasMatch(parts.last)) {
      hits.add(f);
    }
  }
  return hits.length == 1 ? hits.single : null;
}
