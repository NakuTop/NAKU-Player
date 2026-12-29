import 'cinema_player_inspector.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:isolate';
import 'dart:ffi' as ffi;
import 'package:ffi/ffi.dart';
import 'package:crypto/crypto.dart';
import 'cinema_subtitle_catalogs.dart';
import 'cinema_subtitle_cat.dart';
import 'cinema_macos_subtitles.dart';
import 'cinema_search_discovery.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_models.dart' show CinemaTitle, parseCinemaImdbId;
import 'cinema_subtitle_fallbacks.dart';
import 'cinema_media_identity.dart';
import 'cinema_subtitle_network.dart';
import 'cinema_external_subtitles.dart';
import 'package:dio/dio.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/network/system_proxy_service.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_tv_auxiliary.dart';
import 'cinema_subtitle_archive.dart';

/// Parse locally; never send a NAS path or playback URL to a public catalog.
class CinemaSubtitleQuery {
  const CinemaSubtitleQuery(this.title, this.type, this.season, this.episode);
  final String title, type;
  final int season, episode;

  static int _number(String value) {
    final number = int.tryParse(value);
    if (number != null) return number;
    const digits = '零一二三四五六七八九';
    if (value == '两' || value == '兩') return 2;
    if (value.contains('十')) {
      final parts = value.split('十');
      return (parts.first.isEmpty ? 1 : digits.indexOf(parts.first)) * 10 +
          (parts.last.isEmpty ? 0 : digits.indexOf(parts.last));
    }
    return digits.indexOf(value);
  }

  factory CinemaSubtitleQuery.parse(
    String title, {
    String category = '',
    String episodeName = '',
    int? fallbackEpisode,
  }) {
    final combined = '$title $episodeName';
    final code = RegExp(
      r'(?:^|[^a-z0-9])S(\d{1,2})[ ._-]*E(\d{1,3})(?!\d)',
      caseSensitive: false,
    ).firstMatch(combined);
    final season = RegExp(r'第\s*([零一二两三四五六七八九十\d]+)\s*季').firstMatch(combined);
    final episode = RegExp(
      r'第\s*([零一二两三四五六七八九十\d]+)\s*[集话話]',
    ).firstMatch(episodeName.isEmpty ? title : episodeName);
    final englishEpisode = RegExp(
      cinemaMacSubtitles
          ? r'(?:^|[^a-z0-9])(?:episode|ep?)[ ._-]*(\d{1,4})(?!\d)'
          : r'(?:^|[^a-z0-9])(?:episode\s*|e)(\d{1,4})(?!\d)',
      caseSensitive: false,
    ).firstMatch(episodeName);
    final crossed = RegExp(
      r'(?:^|[^a-z0-9])(\d{1,3})x(\d{1,4})(?!\d)',
      caseSensitive: false,
    ).firstMatch(combined);
    final englishSeason = RegExp(
      r'\b(?:Season\s*|S)(\d{1,2})(?!\d)',
      caseSensitive: false,
    ).firstMatch(combined);
    // Genre labels such as 剧情片/喜剧片 contain 剧, but describe films.
    final movieCategory = RegExp(
      r'电影|電影|片|\bmovie\b|\bfilm\b',
      caseSensitive: false,
    ).hasMatch(category);
    final series =
        code != null ||
        crossed != null ||
        episode != null ||
        season != null ||
        englishSeason != null ||
        (cinemaMacSubtitles && !movieCategory && englishEpisode != null) ||
        cinemaVarietyCategory(category) ||
        (!movieCategory &&
            RegExp(
              '剧|劇|动漫|動畫|series|tv',
              caseSensitive: false,
            ).hasMatch(category));
    final release = RegExp(
      r'[ ._-]+S\d{1,2}[ ._-]*E\d{1,3}(?!\d).*',
      caseSensitive: false,
    );
    final name = release.hasMatch(title)
        ? title.replaceFirst(release, '').replaceAll(RegExp(r'[._]+'), ' ')
        : title;
    final clean = name
        .replaceAll(RegExp(r'第\s*[零一二两三四五六七八九十\d]+\s*[季集话話]'), '')
        .replaceAll(
          RegExp(
            r'\bS\d{1,2}(?:[ ._-]*E\d{1,3})?\b|\bSeason\s*\d+',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return CinemaSubtitleQuery(
      clean,
      series ? 'series' : 'movie',
      code != null
          ? int.parse(code[1]!)
          : crossed != null
          ? int.parse(crossed[1]!)
          : season != null
          ? _number(season[1]!)
          : englishSeason != null
          ? int.parse(englishSeason[1]!)
          : 1,
      code != null
          ? int.parse(code[2]!)
          : crossed != null
          ? int.parse(crossed[2]!)
          : episode != null
          ? _number(episode[1]!)
          : englishEpisode != null
          ? int.parse(englishEpisode[1]!)
          : int.tryParse(episodeName.trim()) ?? fallbackEpisode ?? 1,
    );
  }
}

/// Shared between the automatic resolver and both manual search entry points.
typedef CinemaSubtitlePlayback = ({
  CinemaSubtitleQuery query,
  List<String> names,
  String release,
});

/// The episode actually searched, captured before any asynchronous catalog work.
class CinemaOnlineSubtitleSelection {
  const CinemaOnlineSubtitleSelection({
    required this.query,
    required this.imdbId,
    required this.row,
    required this.applyToSeason,
  });

  final CinemaSubtitleQuery query;
  final String imdbId;
  final Map<String, dynamic> row;
  final bool applyToSeason;
}

bool cinemaSubtitleLanguageMatches(String language, String selected) {
  final lang = language.toLowerCase().replaceAll('_', '-');
  if (cinemaMacSubtitles && selected == 'zh' && cinemaMacChineseLabel(lang)) {
    return true;
  }
  if (selected == 'zh-eng') {
    return cinemaSubtitleLanguageMatches(lang, 'zh') ||
        cinemaSubtitleLanguageMatches(lang, 'eng');
  }
  return selected == 'all' ||
      (selected == 'zh'
          ? [
                  'chi',
                  'zho',
                  'zht',
                  'zhe',
                  'zhs',
                  'zh',
                  'cmn',
                  'chs',
                  'cht',
                ].contains(lang) ||
                lang.startsWith('zh-')
          : selected == 'eng'
          ? ['eng', 'en'].contains(lang)
          : selected == 'jpn'
          ? ['jpn', 'ja'].contains(lang)
          : lang == selected);
}

/// Metadata must not substitute a different episode, even when a catalog returns
/// a complete season pack. Entries with no episode code are checked by their
/// catalog's requested episode; explicit codes must match exactly.
bool cinemaSubtitleEpisodeMatches(String name, int season, int episode) {
  final pair = RegExp(
    r'(?:^|[^a-z0-9])(\d{1,2})x(\d{1,4})(?!\d)',
    caseSensitive: false,
  ).firstMatch(name);
  if (pair != null) {
    return int.parse(pair[1]!) == season && int.parse(pair[2]!) == episode;
  }
  final codes = RegExp(
    r'S(\d{1,2})[ ._-]*E(\d{1,3})(?!\d)',
    caseSensitive: false,
  ).allMatches(name);
  if (codes.isNotEmpty) {
    return codes.any(
      (code) => int.parse(code[1]!) == season && int.parse(code[2]!) == episode,
    );
  }
  final chinese = RegExp(r'第\s*([零一二两三四五六七八九十\d]+)\s*季').firstMatch(name);
  if (chinese != null && CinemaSubtitleQuery._number(chinese[1]!) != season) {
    return false;
  }
  final isolated = RegExp(
    r'第\s*([零一二两兩三四五六七八九十\d]+)\s*[集话話]|(?:^|[^a-z0-9])(?:EP?|episode)[ ._-]*(\d{1,4})(?!\d)',
    caseSensitive: false,
  ).firstMatch(name);
  if (isolated != null &&
      CinemaSubtitleQuery._number(isolated[1] ?? isolated[2]!) != episode) {
    return false;
  }
  final english = RegExp(
    r'(?<![a-z0-9])(?:season[ ._-]*|s)(\d{1,2})(?!\d)',
    caseSensitive: false,
  ).firstMatch(name);
  return english == null || int.parse(english[1]!) == season;
}

/// A season archive is not scoped to one episode the way the ID-based API is.
bool cinemaSubtitleArchiveEpisodeMatches(
  String entry,
  String package,
  int season,
  int episode,
) {
  if (!cinemaSubtitleEpisodeMatches(entry, season, episode)) return false;
  final indexed = RegExp(
    r'S\d{1,2}[ ._-]*E\d{1,4}(?!\d)|(?<![a-z0-9])\d{1,2}x\d{1,4}(?!\d)',
    caseSensitive: false,
  );
  if (indexed.hasMatch(entry)) return true;
  if (!cinemaSubtitleEpisodeMatches(package, season, episode)) return false;
  final episodeTag = RegExp(
    r'第\s*[零一二两兩三四五六七八九十\d]+\s*[集话話]|(?<![a-z0-9])(?:episode|ep?)[ ._-]*\d{1,4}(?!\d)',
    caseSensitive: false,
  );
  final scopedSeason = RegExp(
    r'(?<![a-z0-9])(?:season[ ._-]*|s)\d{1,2}(?!\d)|第\s*[零一二两兩三四五六七八九十\d]+\s*季',
    caseSensitive: false,
  ).hasMatch('$package $entry');
  if (episodeTag.hasMatch(entry)) return scopedSeason;
  final leaf = entry.split(RegExp(r'[/\\]')).last;
  final number = RegExp(
    r'^(\d{1,3})(?:[._ -](?:chs|cht|zh|en|eng|简体|繁体|中英))*\.(?:srt|ass|ssa|vtt)$',
    caseSensitive: false,
  ).firstMatch(leaf);
  if (number != null) return scopedSeason && int.parse(number[1]!) == episode;
  // A generic filename is usable only inside an unambiguously single-episode release.
  if (RegExp(
    r'全集|整季|全\s*\d+\s*集|complete|[Ee]\d+\s*[-–~至]\s*(?:[Ee]|\d)|第?\s*\d+\s*[-–~至]\s*\d+\s*集',
    caseSensitive: false,
  ).hasMatch(package)) {
    return false;
  }
  return (indexed.hasMatch(package) ||
          scopedSeason && episodeTag.hasMatch(package)) &&
      indexed
              .allMatches(package)
              .map((m) => m[0]!.toLowerCase())
              .toSet()
              .length <=
          1;
}

/// Only local release tags are compared; filenames and paths are never sent to
/// public catalogs. Matching a release helps selection but cannot prove sync.
int cinemaSubtitleReleaseScore(String subtitleName, String playbackName) {
  if (playbackName.trim().isEmpty) return 0;
  Set<String> tags(String value) =>
      RegExp(
        r'(?<![A-Z0-9])(?:AMZN|NETFLIX|NF|HULU|DSNP|DSNY|HMAX|MAX|WEB[ ._-]?DL|WEBRIP|BLU[ ._-]?RAY|BDRIP|HDTV|REMUX|FLUX|NTB|NTG|CMRG|TBS|CAKES|GGEZ|GGWP|1080P|2160P|720P)(?![A-Z0-9])',
        caseSensitive: false,
      ).allMatches(value).map((match) {
        final tag = match[0]!.toUpperCase().replaceAll(RegExp(r'[ ._-]'), '');
        return switch (tag) {
          'NETFLIX' => 'NF',
          'DSNY' => 'DSNP',
          'MAX' => 'HMAX',
          _ => tag,
        };
      }).toSet();
  final wanted = tags(playbackName), found = tags(subtitleName);
  if (wanted.isEmpty || found.isEmpty) return 0;
  const format = {'WEBDL', 'WEBRIP', 'BLURAY', 'BDRIP', 'HDTV', 'REMUX'};
  var score = 0;
  for (final tag in wanted.intersection(found)) {
    score += format.contains(tag)
        ? 4
        : tag.endsWith('P')
        ? 1
        : 8;
  }
  if (wanted.intersection(format).isNotEmpty &&
      found.intersection(format).isNotEmpty &&
      wanted.intersection(found).intersection(format).isEmpty) {
    score -= 8;
  }
  return score;
}

String cinemaSubtitleLanguageLabel(Map<String, dynamic> row) {
  if (cinemaSubtitleLanguageMatches('${row['lang']}', 'zh')) {
    final traditional = '${row['subtitleFileName']}'.contains('繁');
    final simplified = '${row['subtitleFileName']}'.contains('简');
    final chinese = cinemaMacSubtitles
        ? cinemaMacChineseVariant('${row['subtitleFileName']} ${row['lang']}')
        : traditional
        ? '繁体中文'
        : simplified
        ? '简体中文'
        : '中文';
    return row['bilingual'] == true ? '$chinese / English 双语' : chinese;
  }
  return cinemaSubtitleLanguageMatches('${row['lang']}', 'eng')
      ? 'English'
      : '${row['lang']}';
}

bool cinemaVerifiedChineseDialogue(String text) =>
    _verifiedDialogueLanguage(text, const {'lang': 'zh'})?['lang'] == 'zh';

Map<String, dynamic>? _verifiedDialogueLanguage(
  String text,
  Map<String, dynamic> row,
) {
  final cues = cinemaSubtitleCues(text);
  final chinese = cues
      .where((cue) => RegExp(r'[\u4e00-\u9fff]').hasMatch(cue.text))
      .length;
  final latin = cues
      .where((cue) => RegExp(r'[A-Za-z]{2,}').hasMatch(cue.text))
      .length;
  final kana = cues
      .where((cue) => RegExp(r'[\u3040-\u30ff]').hasMatch(cue.text))
      .length;
  // Read actual dialogue, not ASS font names or a catalog's language badge.
  if (chinese > 0 && chinese * 10 >= cues.length && kana < chinese / 2) {
    return {
      ...row,
      'lang': 'zh',
      'bilingual': latin >= (chinese / 3).ceil(),
      'chineseCueCount': chinese,
      'cueCount': cues.length,
      'firstCueMilliseconds': cues.first.start,
      'lastCueMilliseconds': cues.last.end,
    };
  }
  if (cinemaSubtitleLanguageMatches('${row['lang']}', 'eng') &&
      latin > 0 &&
      kana == 0) {
    return {
      ...row,
      'lang': 'eng',
      'bilingual': false,
      'cueCount': cues.length,
      'firstCueMilliseconds': cues.first.start,
      'lastCueMilliseconds': cues.last.end,
    };
  }
  return null;
}

/// Public catalogs receive only the query / IMDb ID, never NAS credentials.
/// File parsing/language checks do not establish which work a subtitle belongs
/// to. Automatic loading also needs a matching title or scoped metadata proof.
bool cinemaSubtitleCandidateMatches(
  Map<String, dynamic> row,
  CinemaSubtitleQuery query, {
  String imdbId = '',
  Iterable<String> workNames = const [],
}) {
  final file =
      '${row['archiveEntry'] ?? row['subtitleFileName'] ?? row['movieReleaseName'] ?? ''}';
  if (query.type == 'movie' && cinemaExplicitSubtitleEpisode(file)) {
    return false;
  }
  if (row['identityVerified'] == true &&
      row['matchedQuery'] == cinemaMediaTitleKey(query.title) &&
      row['matchedWorkType'] == query.type) {
    return true;
  }
  final aliases = {
    ...cinemaSubtitleAliases(query.title, imdbId: imdbId),
    ...workNames,
  }.map(cinemaMediaTitleKey).where((v) => v.isNotEmpty).toSet();
  for (final field in [file, '${row['releaseFormat'] ?? ''}']) {
    if (cinemaMacSubtitles &&
        cinemaMacBilingualRelease(
          field,
          aliases,
          package: row['kind'] == 'package' || field == row['releaseFormat'],
        )) {
      return true;
    }
    var name = field
        .split(RegExp(r'[/\\]'))
        .last
        .replaceFirst(RegExp(r'\.(srt|ass|ssa|vtt)$', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^\s*[\[【][^\]】]{1,60}[\]】]\s*'), '');
    final releaseTokens = RegExp(
      r'(?:[ ._/-]+|(?<=\p{Script=Han}))(?=(?:S\d{1,2}(?:[ ._-]*E\d{1,4})?|(?:19|20)\d{2}|\d{3,4}p|BluRay|BDRip|WEB(?:[ ._-]?DL|Rip)?|HDTV|DVDRip)(?![a-z0-9]))',
      caseSensitive: false,
      unicode: true,
    );
    // A number inside a title (e.g. "1900") can precede the real release year.
    if (releaseTokens
        .allMatches(name)
        .any(
          (m) =>
              aliases.contains(cinemaMediaTitleKey(name.substring(0, m.start))),
        )) {
      return true;
    }
    name = name
        .split(
          RegExp(
            r'(?:[ ._-]+|(?<=\p{Script=Han}))(?:S\d{1,2}[ ._-]*E\d{1,4}|(?:19|20)\d{2}|\d{3,4}p|2160|1080|720|BluRay|BDRip|WEB(?:[ ._-]?DL|Rip)?|HDTV|DVDRip)(?:\b|[ ._-])|第\s*[零一二两三四五六七八九十百\d]+\s*[季集话話]',
            caseSensitive: false,
            unicode: true,
          ),
        )
        .first;
    if (aliases.contains(cinemaMediaTitleKey(name))) return true;
  }
  return false;
}

/// Catalogue minutes are only a display estimate. Never use them to detect EOF.
Duration? cinemaMovieRuntime(String text) {
  final clock = RegExp(
    r'^(\d{1,2}):([0-5]\d):([0-5]\d)$',
  ).firstMatch(text.trim());
  if (clock != null) {
    final value = Duration(
      hours: int.parse(clock[1]!),
      minutes: int.parse(clock[2]!),
      seconds: int.parse(clock[3]!),
    );
    return value.inMinutes >= 1 && value.inHours < 24 ? value : null;
  }
  final minutes = RegExp(
    r'^(\d{1,3})\s*(?:min(?:ute)?s?\.?|分钟|分鐘|分)?$',
    caseSensitive: false,
  ).firstMatch(text.trim());
  final n = int.tryParse(minutes?[1] ?? '') ?? 0;
  return n > 0 ? Duration(minutes: n) : null;
}

class CinemaOnlineSubtitles {
  CinemaOnlineSubtitles({Dio? dio, this.useFallbackCatalog = true})
    : _dio = dio ?? _createDio();
  final bool useFallbackCatalog;
  static Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        headers: {
          'User-Agent': 'NAKUPlayer/2.8.0',
          'Accept': 'application/json',
        },
      ),
    );
    NetworkConfig config;
    try {
      config = NetworkConfig.fromSettings();
    } catch (_) {
      config = const NetworkConfig();
    }
    final adapter = config
        .copyWith(allowBadCertificates: false)
        .createAdapter();
    dio.httpClientAdapter =
        Platform.isWindows && config.followSystemProxy && !config.hasProxy
        ? CinemaSubtitleNetworkAdapter(
            primary: adapter,
            systemProxy: SystemProxyService.findProxy,
          )
        : adapter;
    return dio;
  }

  final Dio _dio;
  late final _identities = CinemaSearchDiscoveryRepository(dio: _dio);
  late final _catalogs = CinemaSubtitleCatalogs(_dio);
  final _verified = <String, String>{};
  final _archives = <String, Future<List<int>>>{};

  /// A selected season archive is a better source for its other episodes than
  /// a fresh web search. List only; never extract archive paths onto disk.
  Future<List<Map<String, dynamic>>> seasonFiles(
    Map<String, dynamic> selected,
  ) async {
    if (selected['archiveEntry'] is! String) return const [];
    final url = selected['url'];
    if (url is! String) return const [];
    final bytes = await _archives.putIfAbsent(url, () => _downloadBytes(url));
    final names = await listArchiveSubtitles(bytes);
    return [
      for (final name in names)
        {
          ...selected,
          'archiveEntry': name,
          'subtitleFileName': name,
          'verified': false,
        },
    ];
  }

  Future<Map<String, dynamic>?> verifyFile(
    Map<String, dynamic> row, {
    required String language,
  }) async {
    final text = await download(
      '${row['url']}',
      archiveEntry: row['archiveEntry'] as String?,
    );
    final identified = _verifiedDialogueLanguage(text, row);
    if (identified == null ||
        !cinemaSubtitleLanguageMatches('${identified['lang']}', language)) {
      return null;
    }
    return {...identified, 'verified': true};
  }

  static Future<List<String>> listArchiveSubtitles(List<int> bytes) async {
    if (Platform.isAndroid ||
        Platform.isMacOS && CinemaSubtitleArchive.isZip(bytes)) {
      return CinemaSubtitleArchive.list(bytes);
    }
    if ((!Platform.isMacOS && !Platform.isWindows) ||
        bytes.length > 8 * 1024 * 1024) {
      throw const FormatException('该字幕压缩格式暂不可读取');
    }
    final folder = await Directory.systemTemp.createTemp('naku-subtitle-');
    Process? process;
    Timer? timer;
    try {
      final file = File('${folder.path}/subtitle.archive');
      await file.writeAsBytes(bytes, flush: true);
      process = await Process.start(
        Platform.isMacOS
            ? '/usr/bin/tar'
            : '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\tar.exe',
        ['-tf', file.path],
      );
      timer = Timer(const Duration(seconds: 15), () => process?.kill());
      final errors = process.stderr.drain<void>();
      final output = BytesBuilder(copy: false);
      await for (final part in process.stdout) {
        if (output.length + part.length > 256 * 1024) {
          throw const FormatException('字幕包文件目录过大');
        }
        output.add(part);
      }
      await errors;
      if (await process.exitCode != 0) throw const FormatException('字幕包目录无法读取');
      return utf8
          .decode(output.takeBytes())
          .split('\n')
          .map((s) => s.trim())
          .where(
            (name) =>
                name.isNotEmpty &&
                name.length <= 1024 &&
                !name.startsWith('/') &&
                !name.contains('..') &&
                !name.contains(':') &&
                !name.contains('\u0000') &&
                RegExp(
                  r'\.(srt|ass|ssa|vtt)$',
                  caseSensitive: false,
                ).hasMatch(name),
          )
          .take(1000)
          .toList();
    } finally {
      timer?.cancel();
      process?.kill();
      await folder.delete(recursive: true);
    }
  }

  List<String> _originalTitles = const [];

  void useOriginalTitles(Iterable<String> names) {
    _originalTitles = names
        .map((s) => s.trim())
        .where(
          (s) =>
              s.isNotEmpty &&
              s.length <= 160 &&
              !RegExp(
                r'[/\\?&=]|(?:magnet|https?|file):|\.(?:mkv|mp4|mov|m3u8)\b|[\x00-\x1f]',
                caseSensitive: false,
              ).hasMatch(s),
        )
        .take(8)
        .toList(growable: false);
  }

  // The selected original often already has an international title that
  // the regular source lacks. Keep this identity scoped to one player.
  Future<String> resolveOriginal({
    required String type,
    required String year,
    required String imdbId,
    required Iterable<String> names,
  }) async {
    final known = parseCinemaImdbId(imdbId);
    if (known.isNotEmpty) return known;
    final release = cinemaCatalogYear(year);
    if (type != 'movie' || !RegExp(r'^(19|20)\d\d$').hasMatch(release)) {
      return '';
    }
    useOriginalTitles(names);
    final latin = _originalTitles
        .where((s) => RegExp(r'[a-zA-Z]').hasMatch(s))
        .firstOrNull;
    if (latin == null) return '';
    try {
      final list = await search(
        latin,
        type,
      ).timeout(const Duration(seconds: 4));
      final ids = <String>{};
      for (final hit in list) {
        final id = parseCinemaImdbId(hit['id']);
        if (id.isEmpty ||
            (hit['type'] != null && hit['type'] != type) ||
            cinemaCatalogYear('${hit['year'] ?? hit['releaseInfo'] ?? ''}') !=
                release) {
          continue;
        }
        if ([hit['name'], hit['original_name'], hit['originalTitle']]
            .whereType<String>()
            .any((n) => cinemaSameSearchTitle(n, latin, release))) {
          ids.add(id);
        }
      }
      return ids.length == 1 ? ids.single : '';
    } catch (_) {
      return '';
    }
  }

  final _movieDetails = <String, Future<Map<String, dynamic>?>>{};
  Future<Map<String, dynamic>?> _meta(String type, String id) async {
    final data = (await _dio.getUri<dynamic>(
      Uri.https('v3-cinemeta.strem.io', '/meta/$type/$id.json'),
    )).data;
    if (data is! Map || data['meta'] is! Map) return null;
    return Map<String, dynamic>.from(data['meta']);
  }

  Future<Map<String, dynamic>?> _movie(String id) =>
      _movieDetails.putIfAbsent(id, () => _meta('movie', id));

  Future<Duration?> originalMovieRuntime(String id) async {
    if (!RegExp(r'^tt\d+$').hasMatch(id)) return null;
    try {
      final meta = await _movie(id).timeout(const Duration(seconds: 6));
      if (meta == null ||
          meta['id'] != id ||
          (meta['type'] != null && meta['type'] != 'movie')) {
        return null;
      }
      return cinemaMovieRuntime('${meta["runtime"] ?? ""}');
    } catch (_) {
      return null;
    }
  }

  Future<CinemaSubtitleCatalogResult> aggregate(
    String query,
    String type, {
    String imdbId = '',
    String year = '',
    int season = 1,
    int episode = 1,
    String language = 'zh-eng',
    String mediaRelease = '',
    void Function(List<Map<String, dynamic>> rows)? onVerified,
  }) async {
    final fallbackNames = cinemaSubtitleAliases(query, imdbId: imdbId);
    final mac = cinemaMacSubtitles;
    final searchNames = {
      ...fallbackNames,
      if (mac)
        ...cinemaMacSubtitleAliases(
          _originalTitles,
          season: type == 'series' ? season : null,
        )
      else
        ..._originalTitles,
      CinemaSubtitleQuery.parse(query).title,
    }..removeWhere((name) => name.isEmpty || RegExp(r'^tt\d+$').hasMatch(name));
    var resolvedType = fallbackNames.contains('American Horror Story')
        ? 'series'
        : type;
    final status = <String, String>{};
    final candidates = useFallbackCatalog
        ? cinemaSubtitleFallbacks(
            title: CinemaSubtitleQuery.parse(query).title,
            imdbId: imdbId,
            type: resolvedType,
            season: season,
            episode: episode,
          )
        : <Map<String, dynamic>>[];
    final rows = <Map<String, dynamic>>[];
    final fingerprints = <String>{};
    bool chineseHint(Map<String, dynamic> row) =>
        cinemaSubtitleLanguageMatches('${row['lang']}', 'zh') ||
        mac && cinemaMacChineseLabel('${row['subtitleFileName'] ?? ''}');
    bool eligible(Map<String, dynamic> row) {
      final lang = '${row['lang']}';
      if (!cinemaSubtitleLanguageMatches(lang, language) &&
          !(mac && language == 'zh' && chineseHint(row)) &&
          !['all', '', 'null', 'und'].contains(lang)) {
        return false;
      }
      if (!cinemaSubtitleCandidateMatches(
        row,
        CinemaSubtitleQuery(query, resolvedType, season, episode),
        imdbId: imdbId,
        workNames: searchNames,
      )) {
        return false;
      }
      if (resolvedType != 'series') {
        return !mac ||
            row['identityVerified'] == true ||
            cinemaMacMovieYearMatches('${row['subtitleFileName'] ?? ''}', year);
      }
      final entry = row['archiveEntry'];
      if (entry is String && row['identityVerified'] != true) {
        return cinemaSubtitleArchiveEpisodeMatches(
          entry,
          '${row['releaseFormat'] ?? ''}',
          season,
          episode,
        );
      }
      return cinemaSubtitleEpisodeMatches(
        '${row['archiveEntry'] ?? row['subtitleFileName'] ?? row['movieReleaseName'] ?? ''}',
        season,
        episode,
      );
    }

    int compare(Map<String, dynamic> a, Map<String, dynamic> b) {
      final chineseA = cinemaSubtitleLanguageMatches('${a['lang']}', 'zh')
          ? 1
          : 0;
      final chineseB = cinemaSubtitleLanguageMatches('${b['lang']}', 'zh')
          ? 1
          : 0;
      final languageOrder = chineseB.compareTo(chineseA);
      if (languageOrder != 0) return languageOrder;
      final releaseOrder = (b['releaseScore'] as int? ?? 0).compareTo(
        a['releaseScore'] as int? ?? 0,
      );
      if (releaseOrder != 0) return releaseOrder;
      return '${a['subtitleFileName'] ?? a['movieReleaseName'] ?? ''}'
          .compareTo('${b['subtitleFileName'] ?? b['movieReleaseName'] ?? ''}');
    }

    void sortResults() => rows.sort(compare);

    Future<void> verify(Map<String, dynamic> row) async {
      if (!eligible(row)) return;
      try {
        final text = await download(
          '${row['url']}',
          archiveEntry: row['archiveEntry'] as String?,
        );
        final identified = _verifiedDialogueLanguage(text, row);
        if (identified == null ||
            !cinemaSubtitleLanguageMatches('${identified['lang']}', language)) {
          return;
        }
        if (row['machineTranslated'] == true) {
          final chinese = identified['chineseCueCount'] as int? ?? 0;
          final total = identified['cueCount'] as int? ?? 0;
          if (chinese < 100 ||
              chinese * 2 < total ||
              (identified['lastCueMilliseconds'] as int? ?? 0) < 1200000) {
            return;
          }
        }
        if (!fingerprints.add(sha256.convert(utf8.encode(text)).toString())) {
          return;
        }
        rows.add({
          ...identified,
          if (mac &&
              (row['archiveEntry'] != null ||
                  row['machineTranslated'] == true)) ...{
            // Preserve the title match established with resolved original names.
            // The exact episode and dialogue were both checked above.
            'identityVerified': true,
            'matchedQuery': cinemaMediaTitleKey(query),
            'matchedWorkType': resolvedType,
          },
          'verified': true,
          'releaseScore': cinemaSubtitleReleaseScore(
            '${row['archiveEntry'] ?? row['subtitleFileName'] ?? row['movieReleaseName'] ?? ''} ${row['releaseFormat'] ?? ''}',
            mediaRelease,
          ),
        });
        sortResults();
        // Multiple machine translations may correspond to different cuts.
        // Wait for their release scores instead of pinning the first response.
        if (row['machineTranslated'] != true) {
          onVerified?.call(List.of(rows));
        }
      } catch (error) {
        status['${row['provider'] ?? '字幕'}资源验证'] = cinemaSubtitleFailureMessage(
          error,
        );
      }
    }

    Future<void> verifyDirect(List<Map<String, dynamic>> providerRows) async {
      final directCandidates = providerRows
          .where((row) => row['kind'] != 'package')
          .where(eligible)
          .toList();
      directCandidates.sort(
        (a, b) =>
            cinemaSubtitleReleaseScore(
              '${b['subtitleFileName'] ?? b['movieReleaseName'] ?? ''}',
              mediaRelease,
            ).compareTo(
              cinemaSubtitleReleaseScore(
                '${a['subtitleFileName'] ?? a['movieReleaseName'] ?? ''}',
                mediaRelease,
              ),
            ),
      );
      if (mac) {
        // Process Chinese first even when the provider sends pages of English.
        final prioritized = directCandidates.where(chineseHint).toList();
        directCandidates.removeWhere(chineseHint);
        directCandidates.insertAll(0, prioritized);
      }
      final direct = <Map<String, dynamic>>[];
      final languageCount = <String, int>{};
      final directSeen = <String>{};
      for (final row in directCandidates) {
        final lang = chineseHint(row) ? 'zh' : 'eng';
        final key = '${row['url']}:${row['archiveEntry'] ?? ''}';
        if ((languageCount[lang] ?? 0) >= 12 || !directSeen.add(key)) continue;
        languageCount[lang] = (languageCount[lang] ?? 0) + 1;
        direct.add(row);
      }
      for (var offset = 0; offset < direct.length; offset += 3) {
        await Future.wait(direct.skip(offset).take(3).map(verify));
      }
    }

    Future<void> readOpenSubtitles(String id) async {
      if (id.isEmpty) {
        status['OpenSubtitles'] = '未匹配作品编号';
        return;
      }
      try {
        final found = await subtitles(
          id,
          resolvedType,
          season: season,
          episode: episode,
        );
        status['OpenSubtitles'] = '${found.length} 条候选';
        await verifyDirect([
          for (final row in found)
            {
              ...row,
              'provider': 'OpenSubtitles',
              'identityVerified': true,
              'matchedQuery': cinemaMediaTitleKey(query),
              'matchedWorkType': resolvedType,
              'matchedWorkId': id,
            },
        ]);
      } catch (error) {
        status['OpenSubtitles'] = cinemaSubtitleFailureMessage(error);
      }
    }

    final explicitId = RegExp(r'^tt\d+$').hasMatch(imdbId)
        ? imdbId
        : RegExp(r'^tt\d+$').hasMatch(query)
        ? query
        : '';
    var directVerification = explicitId.isEmpty
        ? null
        : readOpenSubtitles(explicitId);
    final seedVerification = Future.wait(candidates.map(verify));
    // Public title searches do not depend on the metadata service. Start
    // them in parallel so an unavailable IMDb lookup cannot stall the Chinese catalog.
    final searches = <String, Future<CinemaSubtitleCatalogResult>>{};
    Future<CinemaSubtitleCatalogResult> catalog(String name, String source) =>
        searches.putIfAbsent(
          '$source:$name',
          () => _catalogs.search(
            name,
            resolvedType,
            season: season,
            episode: episode,
            source: source,
          ),
        );
    if (mac) {
      for (final name in cinemaMacSubtitleSearchNames(searchNames)) {
        unawaited(catalog(name, 'assrt'));
        unawaited(catalog(name, 'subhd'));
      }
    }
    var works = <Map<String, dynamic>>[];
    try {
      final metadataId = RegExp(r'^tt\d+$').hasMatch(imdbId) ? imdbId : query;
      if (RegExp(r'^tt\d+$').hasMatch(metadataId)) {
        final request =
            resolvedType == 'movie' && _movieDetails.containsKey(metadataId)
            ? _movie(metadataId)
            : _meta(resolvedType, metadataId);
        final entry = await (mac
            ? request.timeout(const Duration(seconds: 5))
            : request);
        if (entry != null) works = [entry];
      } else {
        final latin = mac && _originalTitles.isNotEmpty
            ? searchNames
                  .where((name) => RegExp(r'^[a-zA-Z]').hasMatch(name))
                  .firstOrNull
            : null;
        final request = search(latin ?? query, resolvedType);
        works = await (mac
            ? request.timeout(const Duration(seconds: 5))
            : request);
      }
    } catch (_) {
      status['作品匹配'] = '目录暂不可用，继续检索字幕网站';
    }
    final aliases = (mac ? searchNames : fallbackNames)
        .map(cinemaMediaTitleKey)
        .toSet();
    works = works.where((work) {
      if (work['type'] != null && work['type'] != resolvedType) return false;
      final workYear = RegExp(
        r'(?:19|20)\d{2}',
      ).firstMatch('${work['year'] ?? work['releaseInfo'] ?? ''}')?.group(0);
      if (explicitId.isNotEmpty && resolvedType == 'series') {
        return work['id'] == explicitId;
      }
      if (year.isNotEmpty &&
          workYear != (mac ? cinemaCatalogYear(year) : year)) {
        return false;
      }
      if (explicitId.isNotEmpty) return work['id'] == explicitId;
      final names = [
        work['name'],
        work['original_name'],
        work['originalTitle'],
        if (work['aliases'] is List) ...(work['aliases'] as List),
      ];
      return names.whereType<String>().any(
        (name) => aliases.contains(cinemaMediaTitleKey(name)),
      );
    }).toList();
    if (works.map((w) => w['id']).toSet().length > 1) {
      works = []; // An ambiguous same-title remake needs a year or an IMDb ID.
      status['作品匹配'] = '存在同名作品，未自动选择不确定的作品编号';
    }
    if (works.isEmpty &&
        explicitId.isEmpty &&
        status['作品匹配']?.startsWith('存在同名') != true) {
      final base = CinemaSubtitleQuery.parse(query).title;
      final name = resolvedType == 'series' ? '$base 第$season季' : base;
      try {
        final entries = await _identities
            .originalNames(
              name,
              subject: CinemaTitle(
                id: '',
                sourceId: '',
                title: name,
                year: year,
              ),
            )
            .timeout(const Duration(seconds: 5));
        final matches = entries
            .where(
              (e) =>
                  e.identityVerified &&
                  e.kind == (resolvedType == 'series' ? 'tv' : 'movie') &&
                  (year.isEmpty || e.year == year) &&
                  parseCinemaImdbId(e.imdbId).isNotEmpty &&
                  [
                    e.title,
                    e.originalTitle,
                    ...cinemaTitleAliases(e.aliases),
                  ].any(
                    (n) =>
                        cinemaSameSearchTitle(n, name, year) ||
                        (cinemaSeasonName(n)?.number ?? season) == season &&
                            cinemaSameSearchTitle(
                              cinemaSeasonName(n)?.work ?? n,
                              base,
                              year,
                            ),
                  ),
            )
            .toList();
        if (matches.isNotEmpty &&
            matches.map((e) => e.imdbId).toSet().length == 1) {
          final entry = matches.first;
          final english =
              cinemaSeasonName(entry.originalTitle)?.work ??
              entry.originalTitle;
          works = [
            {'id': entry.imdbId, 'name': english, 'type': resolvedType},
          ];
          searchNames.addAll([
            english,
            ...cinemaTitleAliases(
              entry.aliases,
            ).map((v) => cinemaSeasonName(v)?.work ?? v),
          ]);
        }
      } on Exception {
        // Public catalogues can still match a release by its original title.
      }
    }
    if (works.isNotEmpty) {
      searchNames.addAll(
        [
          works.first['name'],
          works.first['original_name'],
          works.first['originalTitle'],
        ].whereType<String>(),
      );
    }
    searchNames.removeWhere(
      (name) => name.isEmpty || RegExp(r'^tt\d+$').hasMatch(name),
    );
    directVerification ??= readOpenSubtitles(
      works.isNotEmpty
          ? '${works.first['id']}'
          : fallbackNames.contains('American Horror Story')
          ? 'tt1844624'
          : '',
    );
    final names = mac
        ? cinemaMacSubtitleSearchNames(searchNames)
        : searchNames.take(3);
    Future<void> collect(String source) async {
      final results = await Future.wait(
        names.map((name) => catalog(name, source)),
      );
      for (final found in results) {
        candidates.addAll(found.rows);
        for (final item in found.status.entries) {
          final count = candidates
              .where((r) => r['provider'] == item.key)
              .map((r) => r['url'])
              .toSet()
              .length;
          status[item.key] = count > 0 ? '$count 条' : item.value;
        }
      }
    }

    bool hasChinese() => rows.any((row) => row['lang'] == 'zh');
    // Search public metadata in parallel, but only fetch a machine-translated
    // subtitle file after all preferred providers failed to supply Chinese.
    Future<List<Map<String, dynamic>>?> translatedMovies() async {
      if (!mac ||
          resolvedType != 'movie' ||
          hasChinese() ||
          !cinemaSubtitleLanguageMatches('zh', language)) {
        return null;
      }
      final title = cinemaMacSubtitleAliases(
        [
          if (works.isNotEmpty && works.first['name'] is String)
            works.first['name'] as String,
          ...searchNames,
        ],
        season: null,
      ).where((name) => RegExp(r'^[a-zA-Z0-9]').hasMatch(name)).firstOrNull;
      final releaseYear = cinemaCatalogYear(year);
      if (title == null || releaseYear.isEmpty) return null;
      try {
        return await CinemaSubtitleCat(_dio).movies(
          title: title,
          year: releaseYear,
          releaseScore: (name) =>
              cinemaSubtitleReleaseScore(name, mediaRelease),
        );
      } on Exception catch (error) {
        if (!hasChinese()) {
          status[CinemaSubtitleCat.provider] = cinemaSubtitleFailureMessage(
            error,
          );
        }
        return null;
      }
    }

    final translationListings = translatedMovies();
    // A web listing can never be applied automatically. Do not make
    // downloadable Chinese packages wait for its network retries.
    final webSearch = mac ? collect('subhd') : null;
    await collect(mac ? 'assrt' : 'all');
    await seedVerification;
    final episodeCode =
        'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';
    List<Map<String, dynamic>> matchingPackages({required bool webOnly}) {
      final seen = <String>{};
      final matches = candidates
          .where(
            (row) =>
                row['kind'] == 'package' &&
                (mac && row['provider'] == 'SubHD') == webOnly &&
                row['imageOnly'] != true &&
                (!webOnly || chineseHint(row)) &&
                eligible(row) &&
                seen.add('${row['url']}'),
          )
          .toList();
      int rank(Map<String, dynamic> row) =>
          '${row['subtitleFileName']}'.toUpperCase().contains(episodeCode)
          ? 1
          : 0;
      matches.sort((a, b) => rank(b).compareTo(rank(a)));
      return matches;
    }

    final packages = matchingPackages(webOnly: false);
    // Limit each provider separately so an unavailable site's candidates cannot
    // occupy the entire download budget ahead of a working Chinese source.
    final providerCount = <String, int>{};
    packages.removeWhere((package) {
      final provider = '${package['provider']}';
      final count = (providerCount[provider] ?? 0) + 1;
      providerCount[provider] = count;
      return count > 6;
    });
    for (var offset = 0; offset < packages.length; offset += 3) {
      await Future.wait(
        packages.skip(offset).take(3).map((package) async {
          try {
            final files = (await _catalogs.files(
              package,
            )).where(eligible).toList();
            files.sort((a, b) {
              final chinese =
                  (cinemaSubtitleLanguageMatches('${b['lang']}', 'zh') ? 1 : 0)
                      .compareTo(
                        cinemaSubtitleLanguageMatches('${a['lang']}', 'zh')
                            ? 1
                            : 0,
                      );
              return chinese != 0
                  ? chinese
                  : cinemaSubtitleReleaseScore(
                      '${b['subtitleFileName']}',
                      mediaRelease,
                    ).compareTo(
                      cinemaSubtitleReleaseScore(
                        '${a['subtitleFileName']}',
                        mediaRelease,
                      ),
                    );
            });
            await Future.wait(files.take(8).map(verify));
          } catch (error) {
            status['${package['provider']}下载'] = cinemaSubtitleFailureMessage(
              error,
            );
          }
        }),
      );
    }
    await directVerification;
    if (!hasChinese()) {
      final files = await translationListings;

      if (files != null) {
        await verifyDirect(files);
        if (hasChinese()) onVerified?.call(List.of(rows));
        status[CinemaSubtitleCat.provider] =
            '${rows.where((row) => row['provider'] == CinemaSubtitleCat.provider).length} 条';
      }
    }
    await webSearch;
    sortResults();
    final chineseCount = rows
        .where((row) => cinemaSubtitleLanguageMatches('${row['lang']}', 'zh'))
        .length;
    final englishCount = rows
        .where((row) => cinemaSubtitleLanguageMatches('${row['lang']}', 'eng'))
        .length;
    status['可用对白'] = '中文 $chineseCount 条，English $englishCount 条（已检查实际对白）';
    final adapter = _dio.httpClientAdapter;
    if (adapter is CinemaSubtitleNetworkAdapter &&
        adapter.recoveredHosts.isNotEmpty) {
      status['字幕源连接'] = '部分源的系统代理连接失败，已自动通过 HTTPS 直连恢复';
    }
    final web = <CinemaSubtitleWebResult>[];
    if (mac && chineseCount == 0 && language != 'eng') {
      for (final package in matchingPackages(webOnly: true)) {
        final page = Uri.tryParse('${package['url']}');
        final name = '${package['subtitleFileName'] ?? ''}'.trim();
        if (page == null ||
            page.scheme != 'https' ||
            page.host != 'www.subhd.tv' ||
            page.userInfo.isNotEmpty ||
            page.port != 443 ||
            page.hasQuery ||
            page.hasFragment ||
            !RegExp(r'^/a/[a-zA-Z0-9]+$').hasMatch(page.path) ||
            name.isEmpty) {
          continue;
        }
        web.add((name: name, page: page));
        if (web.length == 3) break;
      }
    }
    return CinemaSubtitleCatalogResult(rows, status, chineseWeb: web);
  }

  Future<List<Map<String, dynamic>>> _rows(Uri uri, String key) async {
    final data = (await _dio.getUri<dynamic>(uri)).data;
    if (data is! Map || data[key] is! List) {
      throw const FormatException('字幕服务返回无效数据');
    }
    return (data[key] as List)
        .whereType<Map>()
        .map((v) => Map<String, dynamic>.from(v))
        .toList();
  }

  Future<List<Map<String, dynamic>>> search(String query, String type) {
    if (!['movie', 'series'].contains(type)) {
      throw const FormatException('作品类型无效');
    }
    return _rows(
      Uri.parse(
        'https://v3-cinemeta.strem.io/catalog/$type/top/search=${Uri.encodeComponent(CinemaSubtitleQuery.parse(query).title)}.json',
      ),
      'metas',
    );
  }

  Future<List<Map<String, dynamic>>> subtitles(
    String id,
    String type, {
    int season = 1,
    int episode = 1,
  }) async {
    if (!RegExp(r'^tt\d+$').hasMatch(id) ||
        !['movie', 'series'].contains(type) ||
        season < 0 ||
        episode < 1) {
      throw const FormatException('请选择作品及正确的季、集');
    }
    final video = type == 'series' ? '$id:$season:$episode' : id;
    final rows = await _rows(
      Uri.https('opensubtitles-v3.strem.io', '/subtitles/$type/$video.json'),
      'subtitles',
    );
    final seen = <String>{};
    return rows.where((v) {
      final url = Uri.tryParse('${v['url']}');
      return url != null &&
          url.scheme == 'https' &&
          url.host.isNotEmpty &&
          url.userInfo.isEmpty &&
          seen.add(url.toString());
    }).toList();
  }

  Future<String> download(String url, {String? archiveEntry}) async {
    final key = '$url:${archiveEntry ?? ''}';
    if (_verified.containsKey(key)) return _verified[key]!;
    List<int> bytes;
    try {
      bytes = await (archiveEntry == null
          ? _downloadBytes(url)
          : _archives.putIfAbsent(url, () => _downloadBytes(url)));
    } catch (_) {
      // A transient network failure must be retried on the next search.
      _archives.remove(url);
      rethrow;
    }
    if (archiveEntry != null) {
      bytes = await extractSubtitle(bytes, archiveEntry);
    }
    final text = await _decodeDownloadedSubtitle(bytes);
    _verified[key] = text;
    // Season prefetch reuses this client across many episodes. Keep complete
    // season archives reusable without retaining every verified file in RAM.
    while (_archives.length > 2) {
      _archives.remove(_archives.keys.first);
    }
    var characters = _verified.values.fold(
      0,
      (int total, text) => total + text.length,
    );
    while (_verified.length > 16 || characters > 4 * 1024 * 1024) {
      final first = _verified.keys.first;
      characters -= _verified.remove(first)!.length;
    }
    return text;
  }

  static Future<String> _decodeDownloadedSubtitle(List<int> bytes) async {
    if (Platform.isMacOS && bytes.length >= 48 << 10) {
      final buffer = TransferableTypedData.fromList([
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      ]);
      return Isolate.run(
        () => decodeSubtitle(buffer.materialize().asUint8List()),
        debugName: 'NAKU subtitle decode',
      );
    }
    final utf16 =
        bytes.length >= 2 &&
        ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
            (bytes[0] == 0xfe && bytes[1] == 0xff));
    if (Platform.isAndroid && NakuDevice.isTV && bytes.length >= 48 << 10) {
      final buffer = TransferableTypedData.fromList([
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      ]);
      final text = await Isolate.run(() {
        final data = buffer.materialize().asUint8List();
        if (!utf16) {
          try {
            utf8.decode(data);
          } on FormatException {
            return null;
          }
        }
        return decodeSubtitle(data);
      }, debugName: 'NAKU TV subtitle decode');
      // Platform channels must stay on the root isolate for legacy encodings.
      return text ?? decodeSubtitle(
          utf8.encode(await CinemaSubtitleArchive.decodeChinese(bytes)));
    }
    if (Platform.isAndroid && !utf16) {
      try {
        utf8.decode(bytes);
      } on FormatException {
        // Android's strict GB18030 decoder replaces the desktop native FFI;
        // cue/HTML validation is still applied after conversion.
        return decodeSubtitle(
          utf8.encode(await CinemaSubtitleArchive.decodeChinese(bytes)),
        );
      }
    }
    return decodeSubtitle(bytes);
  }

  Future<List<int>> _downloadBytes(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('字幕链接无效');
    }
    const limit = 8 * 1024 * 1024;
    final cancel = CancelToken();
    final translated = uri.host == CinemaSubtitleCat.host;
    final fetch = _dio.getUri<List<int>>(
      uri,
      options: Options(
        responseType: ResponseType.bytes,
        followRedirects: !translated,
      ),
      cancelToken: cancel,
      onReceiveProgress: (count, total) {
        if (count > limit || total > limit) cancel.cancel('字幕文件过大');
      },
    );
    final response = await (translated
        ? fetch.timeout(
            const Duration(seconds: 8),
            onTimeout: () {
              cancel.cancel();
              throw const FormatException('字幕文件连接超时');
            },
          )
        : fetch);
    final bytes = response.data;
    if (bytes == null || bytes.isEmpty || bytes.length > limit) {
      throw const FormatException('字幕文件无效');
    }
    return bytes;
  }

  static Future<List<int>> extractSubtitle(
    List<int> bytes,
    String entry,
  ) async {
    if (Platform.isAndroid ||
        Platform.isMacOS && CinemaSubtitleArchive.isZip(bytes)) {
      return CinemaSubtitleArchive.extract(bytes, entry);
    }
    if ((!Platform.isWindows && !Platform.isMacOS) ||
        entry.startsWith('/') ||
        entry.contains(':') ||
        entry.contains('\u0000') ||
        entry.contains('..') ||
        !RegExp(
          r'\.(srt|ass|ssa|vtt)$',
          caseSensitive: false,
        ).hasMatch(entry)) {
      throw const FormatException('该字幕压缩格式暂不可读取');
    }
    final folder = await Directory.systemTemp.createTemp('naku-subtitle-');
    Process? process;
    Timer? timer;
    try {
      final file = File('${folder.path}/subtitle.archive');
      await file.writeAsBytes(bytes, flush: true);
      final pattern = entry
          .replaceAll('[', '[[]')
          .replaceAll('*', '[*]')
          .replaceAll('?', '[?]');
      process = await Process.start(
        Platform.isMacOS
            ? '/usr/bin/tar'
            : '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\tar.exe',
        ['-xOf', file.path, '--', pattern],
      );
      timer = Timer(const Duration(seconds: 20), () => process?.kill());
      final errors = process.stderr.drain<void>();
      final output = BytesBuilder(copy: false);
      await for (final part in process.stdout) {
        if (output.length + part.length > 8 * 1024 * 1024) {
          process.kill();
          throw const FormatException('字幕解压后过大');
        }
        output.add(part);
      }
      await errors;
      if (await process.exitCode != 0 || output.isEmpty) {
        throw const FormatException('字幕解压失败');
      }
      return output.takeBytes();
    } finally {
      timer?.cancel();
      process?.kill();
      if (folder.parent.absolute.path == Directory.systemTemp.absolute.path &&
          folder.uri.pathSegments
              .where((part) => part.isNotEmpty)
              .last
              .startsWith('naku-subtitle-')) {
        await folder.delete(recursive: true);
      }
    }
  }

  static String _decodeMacChinese(List<int> bytes) {
    final core = ffi.DynamicLibrary.open(
      '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
    );
    final create = core
        .lookupFunction<
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Uint8>,
            ffi.IntPtr,
            ffi.Uint32,
            ffi.Uint8,
          ),
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Uint8>,
            int,
            int,
            int,
          )
        >('CFStringCreateWithBytes');
    final length = core
        .lookupFunction<
          ffi.IntPtr Function(ffi.Pointer<ffi.Void>),
          int Function(ffi.Pointer<ffi.Void>)
        >('CFStringGetLength');
    final character = core
        .lookupFunction<
          ffi.Uint16 Function(ffi.Pointer<ffi.Void>, ffi.IntPtr),
          int Function(ffi.Pointer<ffi.Void>, int)
        >('CFStringGetCharacterAtIndex');
    final release = core
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>),
          void Function(ffi.Pointer<ffi.Void>)
        >('CFRelease');
    final input = calloc<ffi.Uint8>(bytes.length);
    try {
      input.asTypedList(bytes.length).setAll(0, bytes);
      // kCFStringEncodingGB_18030_2000; strict conversion returns NULL for
      // malformed bytes instead of silently replacing subtitle dialogue.
      final value = create(ffi.nullptr, input, bytes.length, 0x80000632, 0);
      if (value == ffi.nullptr) throw const FormatException('字幕编码无法读取');
      try {
        return String.fromCharCodes(
          List.generate(length(value), (index) => character(value, index)),
        );
      } finally {
        release(value);
      }
    } finally {
      calloc.free(input);
    }
  }

  static String _decodeLegacyChinese(List<int> bytes) {
    if (Platform.isMacOS) return _decodeMacChinese(bytes);
    if (!Platform.isWindows) {
      throw const FormatException('字幕编码不是 UTF-8 / UTF-16');
    }
    final convert = ffi.DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          ffi.Int32 Function(
            ffi.Uint32,
            ffi.Uint32,
            ffi.Pointer<ffi.Uint8>,
            ffi.Int32,
            ffi.Pointer<ffi.Uint16>,
            ffi.Int32,
          ),
          int Function(
            int,
            int,
            ffi.Pointer<ffi.Uint8>,
            int,
            ffi.Pointer<ffi.Uint16>,
            int,
          )
        >('MultiByteToWideChar');
    final input = calloc<ffi.Uint8>(bytes.length);
    try {
      input.asTypedList(bytes.length).setAll(0, bytes);
      // GB18030 includes GBK; strict conversion rejects invalid byte sequences.
      for (final page in [54936, 936]) {
        final count = convert(page, 8, input, bytes.length, ffi.nullptr, 0);
        if (count == 0) continue;
        final output = calloc<ffi.Uint16>(count);
        try {
          if (convert(page, 8, input, bytes.length, output, count) == count) {
            return String.fromCharCodes(output.asTypedList(count));
          }
        } finally {
          calloc.free(output);
        }
      }
      throw const FormatException('字幕编码无法读取');
    } finally {
      calloc.free(input);
    }
  }

  static String decodeSubtitle(List<int> bytes) {
    String text;
    if (bytes.length >= 2 &&
        ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
            (bytes[0] == 0xfe && bytes[1] == 0xff))) {
      if (bytes.length.isOdd) throw const FormatException('字幕编码无效');
      final little = bytes[0] == 0xff;
      text = String.fromCharCodes([
        for (var i = 2; i < bytes.length; i += 2)
          little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
      ]);
    } else {
      try {
        text = utf8.decode(bytes).replaceFirst('\uFEFF', '');
      } on FormatException {
        text = _decodeLegacyChinese(bytes);
      }
    }
    if (RegExp(
      r'<(?:!doctype|html|head|body)\b',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw const FormatException('字幕服务返回网页，请换一条字幕重试');
    }
    if (cinemaSubtitleCues(text).isEmpty) {
      throw const FormatException('未返回可用字幕');
    }
    return text;
  }

  void close() => _dio.close(force: true);
}

Future<void> showCinemaOnlineSubtitles(
  BuildContext context,
  Player player, {
  String title = '',
  CinemaSubtitlePlayback? playback,
  String imdbId = '',
  String year = '',
  String category = '',
  String episodeName = '',
  int? episodeNumber,
  Future<void> Function(CinemaOnlineSubtitleSelection selection)? onApplied,
  Future<void> Function()? beforeApply,
}) async {
  try {
    await player.pause();
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('无法暂停播放，请手动暂停后重试：$error')));
    }
    return;
  }
  if (!context.mounted) return;
  if (NakuDevice.isTV) {
    await showCinemaTVPanel<void>(
      context,
      title: '在线搜索字幕',
      width: 760,
      builder: (_) => CinemaOnlineSubtitlesPanel(
        player: player,
        title: title,
        imdbId: imdbId,
        year: year,
        category: category,
        episodeName: episodeName,
        episodeNumber: episodeNumber,
        onApplied: onApplied,
        beforeApply: beforeApply,
      ),
    );
    return;
  }
  await showCinemaPlayerPanel<void>(
    context: context,
    title: '在线字幕',
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (ctx) {
      final media = MediaQuery.of(ctx);
      return Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SizedBox(
          height: (media.size.height - media.viewInsets.bottom) * .85,
          child: SafeArea(
            child: CinemaOnlineSubtitlesPanel(
              player: player,
              title: title,
              playback: playback,
              imdbId: imdbId,
              year: year,
              category: category,
              episodeName: episodeName,
              episodeNumber: episodeNumber,
              onApplied: onApplied,
              beforeApply: beforeApply,
            ),
          ),
        ),
      );
    },
  );
}

class CinemaOnlineSubtitlesPanel extends StatefulWidget {
  const CinemaOnlineSubtitlesPanel({
    super.key,
    required this.player,
    this.title = '',
    this.playback,
    this.imdbId = '',
    this.year = '',
    this.client,
    this.category = '',
    this.episodeName = '',
    this.episodeNumber,
    this.onApplied,
    this.beforeApply,
  });
  final Player player;
  final String title, imdbId, year;
  final CinemaSubtitlePlayback? playback;
  final String category, episodeName;
  final int? episodeNumber;
  final CinemaOnlineSubtitles? client;
  final Future<void> Function(CinemaOnlineSubtitleSelection selection)?
  onApplied;
  final Future<void> Function()? beforeApply;
  @override
  State<CinemaOnlineSubtitlesPanel> createState() =>
      _CinemaOnlineSubtitlesPanelState();
}

class _CinemaOnlineSubtitlesPanelState
    extends State<CinemaOnlineSubtitlesPanel> {
  late final _client = widget.client ?? CinemaOnlineSubtitles();
  late final _initial =
      widget.playback?.query ??
      CinemaSubtitleQuery.parse(
        widget.title,
        category: widget.category,
        episodeName: widget.episodeName,
        fallbackEpisode: widget.episodeNumber,
      );
  late final _query = TextEditingController(text: _initial.title);
  late final _season = TextEditingController(text: '${_initial.season}'),
      _episode = TextEditingController(text: '${_initial.episode}');
  late String _type = _initial.type;
  String _language = 'zh-eng';
  bool _busy = false, _applying = false;
  bool _applyToSeason = true;
  int _searchGeneration = 0;
  final _tvSearchFocus = FocusNode(debugLabel: 'tv-subtitle-search');
  final _tvResultFocus = FocusNode(debugLabel: 'tv-subtitle-result');
  late final Future<bool> _openingPause;
  CinemaSubtitleQuery? _resultQuery;
  String _resultImdbId = '';
  String? _error, _selected;
  List<Map<String, dynamic>> _subtitles = [];
  Map<String, String> _sourceStatus = {};
  @override
  void initState() {
    super.initState();
    _openingPause = _pausePlayback();
  }

  Future<bool> _pausePlayback() async {
    try {
      await widget.player.pause();
      return mounted;
    } catch (error) {
      if (mounted) {
        setState(() => _error = '无法暂停播放，搜索尚未开始：$error');
      }
      return false;
    }
  }

  bool _currentSearch(int generation) =>
      mounted && generation == _searchGeneration && !_applying;

  @override
  void dispose() {
    ++_searchGeneration;
    _tvSearchFocus.dispose();
    _tvResultFocus.dispose();
    if (widget.client == null) _client.close();
    _query.dispose();
    _season.dispose();
    _episode.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(int generation) action) async {
    if (_busy || _applying) return;
    final generation = ++_searchGeneration;
    setState(() {
      _busy = true;
      _error = null;
      _subtitles = [];
      _sourceStatus = {};
      _selected = null;
      _resultQuery = null;
      _resultImdbId = '';
    });
    try {
      await _openingPause;
      if (!_currentSearch(generation) || !await _pausePlayback()) return;
      if (!_currentSearch(generation)) return;
      await action(generation);
    } on DioException catch (error) {
      if (_currentSearch(generation)) {
        setState(
          () => _error = error.response?.statusCode == 429
              ? '字幕服务请求过多，请稍后重试。'
              : '无法连接字幕服务，请检查网络和应用代理设置后重试。',
        );
      }
    } on FormatException catch (error) {
      if (_currentSearch(generation)) {
        setState(() => _error = error.message.toString());
      }
    } catch (_) {
      if (_currentSearch(generation)) {
        setState(() => _error = '字幕加载失败，请换一条字幕重试。');
      }
    } finally {
      if (_currentSearch(generation)) setState(() => _busy = false);
    }
  }

  Future<void> _search() => _run((generation) async {
    final query = _query.text.trim();
    if (query.isEmpty) {
      setState(() => _error = '请输入片名或 IMDb ID');
      return;
    }
    final parsed = CinemaSubtitleQuery.parse(query, category: _type);
    if (parsed.type == 'series') {
      setState(() {
        _type = 'series';
        if (RegExp(
          r'第.*季|\bS\d+|\bSeason\s*\d+',
          caseSensitive: false,
        ).hasMatch(query)) {
          _season.text = '${parsed.season}';
        }
        if (RegExp(r'第.*[集话話]|E\d+', caseSensitive: false).hasMatch(query)) {
          _episode.text = '${parsed.episode}';
        }
      });
    }
    final season = int.tryParse(_season.text),
        episode = int.tryParse(_episode.text);
    if (_type == 'series' &&
        (season == null || season < 0 || episode == null || episode < 1)) {
      setState(() => _error = '请输入正确的季、集数');
      return;
    }
    final snapshot = CinemaSubtitleQuery(
      parsed.title,
      _type,
      season ?? 1,
      episode ?? 1,
    );
    final sameWork =
        snapshot.type == _initial.type &&
        (parsed.title == _initial.title || query == widget.imdbId);
    final playback = sameWork ? widget.playback : null;
    if (cinemaMacSubtitles && widget.playback != null) {
      _client.useOriginalTitles(playback?.names ?? const []);
    }
    final imdbId = RegExp(r'^tt\d+$').hasMatch(query)
        ? query
        : (cinemaMacSubtitles ? sameWork : parsed.title == _initial.title)
        ? widget.imdbId
        : '';
    final result = await _client.aggregate(
      query,
      snapshot.type,
      imdbId: imdbId,
      year: parsed.title == _initial.title && snapshot.type == _initial.type
          ? widget.year
          : '',
      season: snapshot.season,
      episode: snapshot.episode,
      language: _language,
      mediaRelease: playback?.release ?? widget.episodeName,
      onVerified: (rows) {
        if (_currentSearch(generation)) {
          setState(() {
            _selected = 'aggregate';
            _subtitles = rows;
            _resultQuery = snapshot;
            _resultImdbId = imdbId;
          });
          _focusTVResult(generation);
        }
      },
    );
    if (_currentSearch(generation)) {
      setState(() {
        _selected = 'aggregate';
        _subtitles = result.rows;
        _resultQuery = snapshot;
        _resultImdbId = imdbId;
        _sourceStatus = {
          for (final entry in result.status.entries)
            if (!cinemaMacSubtitles || entry.key != 'SubHD')
              entry.key: entry.value,
        };
        if (result.rows.isEmpty) {
          _error = '未找到可直接加载的字幕';
        }
      });
      _focusTVResult(generation);
    }
  });
  bool _matches(Map<String, dynamic> row) {
    final lang = row['lang']?.toString() ?? '';
    return cinemaSubtitleLanguageMatches(lang, _language);
  }

  void _clearResults(String _) => setState(() {
    ++_searchGeneration;
    _selected = null;
    _subtitles = [];
    _error = null;
    _resultQuery = null;
    _resultImdbId = '';
    _sourceStatus = {};
  });

  void _focusTVResult(int generation) {
    if (!NakuDevice.isTV || !_tvSearchFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_currentSearch(generation) &&
          _tvSearchFocus.hasFocus &&
          _subtitles.any(_matches)) {
        _tvResultFocus.requestFocus();
      }
    });
  }

  Future<void> _applyRow(Map<String, dynamic> row) async {
    final snapshot = _resultQuery;
    if (snapshot == null || _applying) return;
    final selection = CinemaOnlineSubtitleSelection(
      query: snapshot,
      imdbId: _resultImdbId,
      row: Map<String, dynamic>.unmodifiable(row),
      applyToSeason: snapshot.type == 'series' && _applyToSeason,
    );
    ++_searchGeneration;
    setState(() {
      _applying = true;
      _busy = false;
      _error = null;
    });
    var applied = false;
    try {
      if (!await _pausePlayback()) return;
      final text = await _client.download(
        '${row['url']}',
        archiveEntry: row['archiveEntry'] as String?,
      );
      if (!mounted) return;
      await widget.beforeApply?.call();
      if (!mounted) return;
      await applyCinemaExternalSubtitle(
        widget.player,
        text,
        title: '${row['subtitleFileName'] ?? '在线字幕'}',
        language: '${row['lang']}',
        isCurrent: () => mounted,
      );
      applied = true;
      if (!mounted) return;
      await widget.onApplied?.call(selection);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = applied
              ? '字幕已加载，但后续同季设置保存失败：$error'
              : error is FormatException
              ? '字幕加载失败：${error.message}'
              : '播放器未能接收字幕：$error',
        );
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  void _tvStep(TextEditingController controller, int delta, {int minimum = 1}) {
    controller.text = ((int.tryParse(controller.text) ?? minimum) + delta)
        .clamp(minimum, 999)
        .toString();
    _clearResults('');
  }

  Widget _tvBuild(List<Map<String, dynamic>> rows) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
    children: [
      Text(
        _type == 'series'
            ? '当前：第 ${_season.text} 季 · 第 ${_episode.text} 集'
            : '当前：电影',
        style: const TextStyle(fontSize: 18),
      ),
      const SizedBox(height: 8),
      const Text('搜索期间保持暂停，结束后按播放键继续。', style: TextStyle(fontSize: 16)),
      const SizedBox(height: 16),
      TextField(
        key: const ValueKey('tv-subtitle-query'),
        controller: _query,
        enabled: !_busy && !_applying,
        style: const TextStyle(fontSize: 21),
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          labelText: '片名或 IMDb ID',
          hintText: '自动带入当前影片，可用系统键盘修改',
        ),
        onChanged: _clearResults,
        onSubmitted: (_) {
          _tvSearchFocus.requestFocus();
          unawaited(_search());
        },
      ),
      const SizedBox(height: 12),
      CinemaTVAuxiliaryAction(
        key: const ValueKey('tv-subtitle-search'),
        label: _busy ? '搜索中…' : '搜索字幕',
        autofocus: true,
        focusNode: _tvSearchFocus,
        onPressed: _applying
            ? null
            : () {
                if (!_busy) unawaited(_search());
              },
      ),
      CinemaTVAuxiliaryAction(
        label:
            '语言：${_language == 'zh'
                ? '中文'
                : _language == 'eng'
                ? 'English'
                : '中文 + English'}',
        onPressed: _busy || _applying
            ? null
            : () {
                setState(
                  () => _language = switch (_language) {
                    'zh-eng' => 'zh',
                    'zh' => 'eng',
                    _ => 'zh-eng',
                  },
                );
                _clearResults('');
              },
      ),
      CinemaTVAuxiliaryAction(
        label: '作品类型：${_type == 'series' ? '剧集' : '电影'}',
        onPressed: _busy || _applying
            ? null
            : () {
                setState(() => _type = _type == 'series' ? 'movie' : 'series');
                _clearResults('');
              },
      ),
      if (_type == 'series') ...[
        Row(
          children: [
            Expanded(
              child: CinemaTVAuxiliaryAction(
                label: '上一季',
                onPressed: _busy || _applying
                    ? null
                    : () => _tvStep(_season, -1, minimum: 0),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CinemaTVAuxiliaryAction(
                label: '下一季',
                onPressed: _busy || _applying
                    ? null
                    : () => _tvStep(_season, 1, minimum: 0),
              ),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: CinemaTVAuxiliaryAction(
                label: '上一集',
                onPressed: _busy || _applying
                    ? null
                    : () => _tvStep(_episode, -1),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CinemaTVAuxiliaryAction(
                label: '下一集',
                onPressed: _busy || _applying
                    ? null
                    : () => _tvStep(_episode, 1),
              ),
            ),
          ],
        ),
        if (widget.onApplied != null)
          CinemaTVAuxiliaryAction(
            label: '本季字幕续载：${_applyToSeason ? '开启' : '关闭'}',
            selected: _applyToSeason,
            onPressed: _applying
                ? null
                : () => setState(() => _applyToSeason = !_applyToSeason),
          ),
      ],
      if (_busy || _applying) const LinearProgressIndicator(),
      if (_error != null)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _error!,
              style: TextStyle(
                fontSize: 18,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ),
      if (_selected != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Text(
            '${rows.length} 条字幕 · 选择结果加载',
            style: const TextStyle(fontSize: 19),
          ),
        ),
      for (var i = 0; i < rows.length; i++)
        CinemaTVAuxiliaryAction(
          key: ValueKey(
            'tv-subtitle-result-${rows[i]['url']}-${rows[i]['archiveEntry']}',
          ),
          focusNode: i == 0 ? _tvResultFocus : null,
          label:
              '${rows[i]['subtitleFileName'] ?? rows[i]['movieReleaseName'] ?? '在线字幕'}',
          subtitle:
              '${rows[i]['provider'] ?? '在线字幕'} · ${cinemaSubtitleLanguageLabel(rows[i])}\n${(rows[i]['releaseScore'] as int? ?? 0) > 0 ? '含当前发行版本标记 · ' : ''}已校验对白与格式，时间轴仍需匹配片源',
          onPressed: _applying ? null : () => _applyRow(rows[i]),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final rows = _subtitles.where(_matches).toList();
    if (NakuDevice.isTV) return _tvBuild(rows);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('在线搜索字幕', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('一键聚合中英文字幕，中文优先。自动匹配作品、季集并检查实际对白；时间轴仍需匹配片源版本。仅发送片名和作品编号。'),
        const Text('搜索期间保持暂停；选择字幕或关闭面板后，由你手动继续播放。'),
        TextField(
          controller: _query,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: '片名或 IMDb ID',
            hintText: '可尝试英文片名',
          ),
          onChanged: _clearResults,
          onSubmitted: (_) => _search(),
        ),
        if (widget.imdbId.isNotEmpty)
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    _query.text = widget.imdbId;
                    _search();
                  },
            child: Text('使用本片编号 ${widget.imdbId}'),
          ),
        DropdownButtonFormField<String>(
          key: ValueKey('subtitle-type-$_type'),
          initialValue: _type,
          decoration: const InputDecoration(labelText: '作品类型'),
          items: const [
            DropdownMenuItem(value: 'movie', child: Text('电影')),
            DropdownMenuItem(value: 'series', child: Text('剧集 / 动漫')),
          ],
          onChanged: _busy
              ? null
              : (v) => setState(() {
                  _type = v!;
                  _sourceStatus = {};
                  _subtitles = [];
                  _selected = null;
                }),
        ),
        if (_type == 'series')
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _season,
                  onChanged: _clearResults,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '季（特别篇为 0）'),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: _episode,
                  onChanged: _clearResults,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '集'),
                ),
              ),
            ],
          ),
        if (_type == 'series' && widget.onApplied != null)
          CheckboxListTile(
            key: const ValueKey('subtitle-apply-to-season'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _applyToSeason,
            onChanged: _applying
                ? null
                : (value) => setState(() => _applyToSeason = value ?? true),
            title: const Text('后台下载本季字幕，后续剧集自动加载并沿用匹配的对齐设置'),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy || _applying ? null : _search,
          icon: const Icon(Icons.search),
          label: const Text('聚合搜索字幕'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(_error!),
          ),
        for (final item in _sourceStatus.entries)
          Text(
            '${item.key}：${item.value}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const Divider(),
        DropdownButtonFormField<String>(
          key: ValueKey('subtitle-language-$_language'),
          initialValue: _language,
          decoration: const InputDecoration(labelText: '字幕语言'),
          items: const [
            DropdownMenuItem(value: 'zh-eng', child: Text('中文 + English（默认）')),
            DropdownMenuItem(value: 'zh', child: Text('中文（简体 / 繁体）')),
            DropdownMenuItem(value: 'eng', child: Text('English')),
          ],
          onChanged: _busy
              ? null
              : (v) {
                  setState(() => _language = v!);
                  if (_selected != null) unawaited(_search());
                },
        ),
        if (_selected != null)
          Text(
            '中文字幕 ${_subtitles.where((row) => cinemaSubtitleLanguageMatches('${row['lang']}', 'zh')).length} 条 · English ${_subtitles.where((row) => cinemaSubtitleLanguageMatches('${row['lang']}', 'eng')).length} 条',
          ),
        if (_selected != null && rows.isEmpty && !_busy)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Text(
                  _subtitles.isEmpty
                      ? '此季集暂无可用字幕。'
                      : '当前语言暂无字幕；已找到 ${_subtitles.length} 条其他语言字幕。',
                ),
                if (_subtitles.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _language = 'zh-eng'),
                    child: const Text('显示中英文字幕'),
                  ),
              ],
            ),
          ),
        for (final row in rows)
          ListTile(
            leading: const Icon(Icons.subtitles_outlined),
            title: Text(
              '${row['subtitleFileName'] ?? row['movieReleaseName'] ?? '字幕 ${row['id']}'}',
            ),
            subtitle: Text(
              '${row['provider'] ?? ''} · ${cinemaSubtitleLanguageLabel(row)} · 已校验实际对白与格式\n'
              '${(row['releaseScore'] as int? ?? 0) > 0 ? '含当前片源版本标记 · ' : ''}时间轴需匹配片源；不同发行版请使用字幕校准',
            ),
            trailing: const Icon(Icons.download_done),
            onTap: _applying ? null : () => _applyRow(row),
          ),
      ],
    );
  }
}
