import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../services/network/macos_system_proxy.dart';
import '../../services/platform/naku_device.dart';
import 'cinema_bili_account.dart';
import 'cinema_tv_media_policy.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_public_episode_guide.dart';
import 'cinema_public_stream.dart';
import 'cinema_public_video_index.dart';
import 'cinema_public_work.dart';

const cinemaPublicMP4RouteName = 'B站 · 原版 MP4';

const cinemaPublicVideoHeaders = <String, String>{
  'User-Agent': 'NAKUPlayer/4.3.9',
  'Referer': 'https://www.bilibili.com/',
};

final _reference = RegExp(
  r'^https://www\.bilibili\.com/video/(BV[a-zA-Z0-9]{10})\?cid=([1-9]\d{0,17}(?:,[1-9]\d{0,17}){0,2})$',
);
bool isCinemaPublicVideo(String reference) {
  final ids = _reference.firstMatch(reference)?[2]?.split(',');
  return ids != null && ids.length == ids.toSet().length;
}

const _unavailable = FormatException('B站暂无可直接播放的公开正片');
final _bv = RegExp(r'^BV[a-zA-Z0-9]{10}$');
final _extra = RegExp(
  r'解说|解說|剪辑|剪輯|混剪|片段|盘点|预告|預告|花絮|片头|片尾|看完|看懂|速看|讲解|讲述|影评|剧情介绍|反应视频|主题曲|番外|reaction|trailer|fan.?edit',
  caseSensitive: false,
);
final _combined = RegExp(r'上中?下(?:两|三)?[集部篇]');
final _standalonePart = RegExp(
  r'\bpart\s*[1-9]\b|[（(【][上中下][）)】]',
  caseSensitive: false,
);
final _notFilm = RegExp(
  r'正序版|反转版|反轉版|插曲|原[声聲](?![ ·-]*(?:中[英日]?字|中文字幕|双语字幕|雙語字幕))|配乐|配樂|纯音乐|音乐集|歌曲|音频|音頻|剧集|电视剧|連續劇|连续剧|合集|全集|特辑|访谈|读书|广播剧|有声|导赏|赏析|解析|幕后|说电影|说片|复盘|剧透|解读|翻唱|'
  r'第\s*[一二三四五六七八九十百零两0-9]+\s*[季集话回部]|[上下][集篇部]|s[0-9]+e[0-9]+|review|commentary|soundtrack|excerpt|\b(?:ost|mv)\b',
  caseSensitive: false,
);
final _years = RegExp(r'(?<!\d)(?:18|19|20)\d\d(?!\d)');
final _numbers = RegExp(
  r'(?<!\d)(?:第\s*)?(\d{1,3})\s*(?:[-—~至～]\s*(\d{1,3}))?\s*(?:集|话|話|回)(?!\d)',
);
final _plainNumbers = RegExp(
  r'^(?:第\s*|[Ee][Pp]?\s*)?(\d{1,3})(?:\s*[-—~至～]\s*(\d{1,3}))?$',
);

// Stop the entire lookup on platform throttling or a verification request.
class _SearchBlocked implements Exception {}

class _RightsDenied implements Exception {}

typedef _Json = Map<String, dynamic>;
typedef _Entry = ({CinemaPublicStream stream, DateTime until, int revision});
final _shortCache = <String, _Entry>{};

String _accountKey(String ref, int epoch, int? cap) =>
    '$ref#account-$epoch-${cap ?? 0}';

String? verifiedBiliDimensions(String ref) {
  final account = CinemaBiliAccount.shared;
  if (!account.signedIn) return null;
  final hit = _shortCache[_accountKey(ref, account.revision, null)];
  if (hit == null ||
      hit.revision != MacOSSystemProxy.revision ||
      !hit.until.isAfter(DateTime.now())) {
    return null;
  }
  return hit.stream.dimensions;
}

/// Per playback session. A fresh selection always starts unrestricted.
class BiliPlaybackQuality {
  int? _limit;
  int? get maxHeight => _limit;
  int _height = 0;
  Duration? _waitingSince;
  Duration? _lastPosition;
  void opened(int height) {
    _height = height;
    _lastPosition = _waitingSince = null;
  }

  bool downgrade() {
    if (_height <= 360) return false;
    _limit = _height - 1;
    opened(0);
    return true;
  }

  // Ignore short buffer bursts and the first sample after a seek. Only a
  // sustained lack of progress while actually waiting triggers a downgrade.
  bool starved({
    required Duration now,
    required Duration position,
    required bool waiting,
  }) {
    if (_height <= 360 || !waiting || _lastPosition != position) {
      _waitingSince = null;
      _lastPosition = position;
      return false;
    }
    _waitingSince ??= now;
    return now - _waitingSince! >= const Duration(seconds: 5);
  }
}

/// Only BV/CID references are serialized. The CDN URL never enters a title,
/// watch history, a database or a diagnostic error.
Future<Uri> resolveCinemaPublicVideo(
  String reference, {
  bool forDownload = false,
  bool preferMP4 = false,
  BiliPlaybackQuality? quality,
}) async {
  final service = CinemaPublicSeries();
  try {
    return await service.resolve(
      reference,
      forDownload: forDownload,
      preferMP4: preferMP4,
      quality: quality,
    );
  } finally {
    service.close();
  }
}

bool _flag(Object? value) =>
    value == true || intValue(value) > 0 || value == 'true';

bool _blocked(_Json row) {
  final rights = row['rights'];
  return intValue(row['state']) != 0 ||
      [
        'is_pay_season',
        'is_chargeable_season',
        'is_blooper',
        'is_preview',
        'is_preview_video',
        'is_pay_video',
        'is_chargeable_video',
        'need_login',
        'area_limit',
        'is_drm',
        'drm',
        'need_vip',
        'need_pay',
        'is_pay',
        'is_course',
        'is_lesson_video',
        'is_stein_gate',
      ].any((key) => _flag(row[key])) ||
      (rights is Map &&
          [
            'pay',
            'ugc_pay',
            'ugc_pay_preview',
            'arc_pay',
            'is_stein_gate',
            'is_drm',
            'no_share',
          ].any((key) => _flag(rights[key])));
}

// Search reports mm:ss (often > 60 minutes), view reports seconds.
int? _listingSeconds(Object? value) {
  final parts = textValue(value).split(':');
  if (parts.length != 2 && parts.length != 3) return null;
  int seconds = 0;
  for (final (index, part) in parts.indexed) {
    final n = int.tryParse(part);
    if (n == null || n < 0 || index > 0 && n >= 60) return null;
    seconds = 60 * seconds + n;
  }
  return seconds > 0 ? seconds : null;
}

final _seasonTag = RegExp(
  r'第\s*([一二三四五六七八九十两0-9]{1,3})\s*季|(?<![a-z])(?:season\s*|S)(\d{1,2})(?!\d)',
  caseSensitive: false,
);
final _released = RegExp(
  r'(?:首映|首播|上映|首演|播出|出品)(?:时间|日期|年份)?[\s:于]*((?:18|19|20)\d{2})|'
  r'(?<!\d)((?:18|19|20)\d{2})\s*年.{0,15}?(?:首映|首播|上映|首演|播出|出品)',
);
final _separator = RegExp(r'[\p{P}\s]+', unicode: true);
final _nameTrim = RegExp(
  r'\s*\((?:港|台|港译|台译|大陆|内地|中国香港|中国台湾|香港|台湾|又名|原名)\)\s*$',
);
final _nonVideo = RegExp(
  r'不能播放|无法播放|不可播放|版权问题|重新上传中|占位|有声书|有声小说|广播剧|听书|讲书|精讲|读书|朗读|解读|歌曲|插曲|配乐|原声音乐|纯音乐|音乐集|音频|助眠|播客|游戏实况|游戏流程|攻略|台词合集|拉片|纪实|幕后|花絮|评论音轨|\.mp3\b|\b(?:ost|mv|podcast|audiobook)\b',
  caseSensitive: false,
);

String _filmYear(CinemaTitle work) {
  final ref = work.originalReference;
  final stored = ref?.premiere ?? '';
  if (work.imdbId.isNotEmpty &&
      work.imdbId == ref?.imdbId &&
      ref?.season == null &&
      RegExp(r'^(?:18|19|20)\d{2}$').hasMatch(stored)) {
    return stored;
  }
  return cinemaCatalogYear(work.year);
}

String _namePattern(String text) {
  final words = text.split(_separator).where((word) => word.isNotEmpty);
  return words.map(RegExp.escape).join(r'[\p{P}\s]{0,4}');
}

final _declaredEpisodes = RegExp(
  r'[（(]\s*(\d{1,3})\s*(?:episodes?|集|话|話)\s*[）)]',
  caseSensitive: false,
);

final _seriesHint = RegExp(
  r'(?:全|共|第)?\s*\d{1,3}\s*[集话話]|全集|合集|第[一二三四五六七八九十两0-9]+季|\bS\d{1,2}E\d+\b',
  caseSensitive: false,
);
final _hanText = RegExp(r'[\u3400-\u9fff]');
final _foreignText = RegExp(
  r'[\p{Script=Latin}\p{Script=Cyrillic}\p{Script=Greek}\p{Script=Hangul}]',
  unicode: true,
);

class _Show {
  _Show(CinemaTitle work, this.film)
    : year = film ? _filmYear(work) : cinemaCatalogYear(work.year),
      shortFilm =
          film && (work.genres.contains('短片') || work.category.contains('短片')),
      episodeCount = film
          ? null
          : int.tryParse(
              _declaredEpisodes.firstMatch(work.durationText)?[1] ?? '',
            ),

      people = '${work.actors},${work.director}'
          .split(RegExp(r'[,，、/|;；]'))
          .map((e) => e.trim())
          .where((e) => e.length >= 3 && e.length < 40)
          .take(15)
          .toList() {
    final main = cinemaCleanWorkTitle(
      cinemaPublicQueryTitle(work),
      work.year,
    ).trim();
    final season = film ? null : cinemaSeasonName(main);
    final volume = film
        ? null
        : RegExp(r'第\s*([一二三四五六七八九十两0-9]{1,3})\s*部$').firstMatch(main);
    // 第N部 is part of the work name, not a freely interchangeable sequel.
    // Its ordinal can support an Sxx page label only on that exact work.
    volumeNumber = volume == null ? null : cinemaSeasonNumber(volume[1]!);
    seasonNumber = season?.number;
    primary = season?.work ?? main;
    final options = <String, String>{cinemaPunctuationKey(primary): primary};
    for (final raw in cinemaTitleAliases(work.aliases)) {
      if (!cinemaPublicName(raw)) continue;
      final clean = cinemaCleanWorkTitle(
        raw,
        work.year,
      ).replaceFirst(_nameTrim, '').trim();
      final label = cinemaSeasonName(clean);
      if (label != null && label.number != seasonNumber) continue;
      final alias = label?.work ?? clean;
      final key = cinemaPunctuationKey(alias);
      if (key.length < 2 ||
          !RegExp(r'\p{L}', unicode: true).hasMatch(key) ||
          RegExp(r'^[a-z0-9]{1,3}$').hasMatch(key) ||
          !cinemaPublicName(alias)) {
        continue;
      }
      options.putIfAbsent(key, () => alias);
    }
    aliases = options.values.skip(1).toList();
    // Some catalogues file individual TV films as “Series” Episode Title.
    // The episode suffix alone is never a search identity, but it can
    // independently confirm the localized title.
    if (film) {
      for (final alias in aliases) {
        final suffix = _episodeAlias.firstMatch(alias)?.group(1);
        if (suffix == null ||
            _foreignText.allMatches(suffix).length < 9 ||
            _hanText.hasMatch(suffix) ||
            _extra.hasMatch(suffix)) {
          continue;
        }
        boundAliases.add(
          RegExp(
            r'(?<![\p{L}\p{N}])' + _namePattern(suffix) + r'(?![\p{L}\p{N}])',
            caseSensitive: false,
            unicode: true,
          ),
        );
      }
    }
    final all = options.values
        .map(_namePattern)
        .where((s) => s.isNotEmpty)
        .toList();
    all.sort((a, b) => b.length.compareTo(a.length));
    final names = all.isEmpty ? '(?!)' : all.join('|');
    final before =
        r'(?<![\p{L}\p{N}])|(?<=丨)|(?<=电影)|(?<=電影)|(?<=电视剧)|(?<=日剧)|(?<=' +
        year +
        r')|(?<=' +
        year +
        r'年)|(?<=' +
        year +
        r'年版)';
    final after =
        r'$|[^\p{L}\p{N}]|丨|第[一二三四五六七八九十两0-9]|全集|全\d|国语|國語|普通话|译制|正片|高清|修复|中字|4K|S\d{1,2}\b|' +
        year +
        r'(?!\d)';
    name = RegExp(
      '(?:$before)(?:$names)(?=$after)',
      unicode: true,
      caseSensitive: false,
    );
  }

  static final _episodeAlias = RegExp(r'^["“][^"”]{5,90}["”]\s+(.{9,90})$');
  final boundAliases = <RegExp>[];
  final bool film, shortFilm;
  final String year;
  final int? episodeCount;
  final List<String> people;
  late final RegExp name;
  late final String primary;
  late final List<String> aliases;
  late final int? seasonNumber, volumeNumber;

  // Anthologies often print the run of the collection alongside an
  // individual short. An enclosing interval is neutral, never a release date.
  static final _spanYears = RegExp(
    r'[\[(]((?:18|19|20)\d\d)\s*[-–—~至]\s*((?:18|19|20)\d\d)[\])]',
  );
  static final _shortNumber = RegExp(r'^第\s*\d{1,3}\s*集$');
  bool ordinalShort(String title) =>
      shortFilm &&
      _hanText.allMatches(primary).length >= 5 &&
      title.endsWith(primary) &&
      _shortNumber.hasMatch(_outsideName(title).trim());

  // Literal title numbers and pixel dimensions are not dates.
  String _outsideName(String label) => label
      .replaceAll(name, ' ')
      .replaceAll(RegExp(r'(?<!\d)\d{3,4}\s*[xX×]\s*\d{3,4}(?!\d)'), ' ')
      .replaceAllMapped(
        _spanYears,
        (m) =>
            shortFilm &&
                m[1]!.compareTo(year) < 0 &&
                m[2]!.compareTo(year) > 0 &&
                _parallelTitles(label)
            ? ' '
            : m[0]!,
      );

  bool conflicts(String label) {
    final rest = _outsideName(label);
    return _extra.hasMatch(rest) ||
        _nonVideo.hasMatch(rest) ||
        _years.allMatches(rest).any((m) => m[0] != year) ||
        _seasonTag
            .allMatches(rest)
            .any(
              (m) =>
                  cinemaSeasonNumber(m[1] ?? m[2]!) !=
                  (seasonNumber ?? volumeNumber ?? 1),
            );
  }

  // The combined matcher returns non-overlapping occurrences. An abbreviated
  // title inside the main name, repeated spelling and case changes cannot
  // provide a second identity. Require independent names in different scripts.
  bool _parallelTitles(String title) {
    if (aliases.isEmpty) return false;
    var han = false, other = false;
    for (final match in name.allMatches(title)) {
      final value = match[0]!;
      if (_hanText.allMatches(value).length >= 3 &&
          !_foreignText.hasMatch(value)) {
        han = true;
      }
      if (!_hanText.hasMatch(value) &&
          _foreignText.allMatches(value).length >= 5) {
        other = true;
      }
    }
    return han &&
        (other ||
            boundAliases.any((r) => r.hasMatch(title.replaceAll(name, ' '))));
  }

  bool _wholeSeason(_Json view) {
    final title = cinemaIdentityTypography(cleanCinemaText(view['title']));
    final pages = jsonMaps(view['pages']);
    final namesAndSeason =
        seasonNumber != null &&
        _parallelTitles(title) &&
        _seasonTag.hasMatch(title) &&
        intValue(view['videos']) == pages.length &&
        pages.every((page) => name.hasMatch(cleanCinemaText(page['part'])));
    final count = episodeCount ?? (namesAndSeason ? pages.length : 0);
    if (count < 3 || cinemaPunctuationKey(primary).length < 3) {
      return false;
    }
    final parts = _parts(view, this);
    return parts.length == count &&
        parts.indexed.every((pair) {
          final part = pair.$2;
          return part.first == pair.$1 + 1 && part.first == part.last;
        });
  }

  // Recheck listings against full metadata. Neither an upload date nor
  // a filename by itself establishes a yearless movie's identity.
  int score(_Json item, {required bool listing}) {
    final title = cinemaIdentityTypography(cleanCinemaText(item['title']));
    if (title.length > 600 || !name.hasMatch(title) || conflicts(title)) {
      return 0;
    }
    final rest = _outsideName(title);
    // Public uploads may have padding, intros or different cuts. Neither
    // listing length nor catalogue runtime is identity or ranking evidence.
    final anthology = ordinalShort(title);
    if (film &&
        !anthology &&
        (_notFilm.hasMatch(rest.replaceAll(_combined, '')) ||
            _standalonePart.hasMatch(rest) ||
            _numbers.hasMatch(rest))) {
      return 0;
    }
    final dated = _years.hasMatch(rest);
    final desc = cinemaIdentityTypography(
      cleanCinemaText(item[listing ? 'description' : 'desc']),
    );
    final release = _released.firstMatch(desc);
    final debut = release == null ? null : release[1] ?? release[2];
    final byCredit = people.any((p) => title.contains(p) || desc.contains(p));
    final secondaryName = film && _parallelTitles(title);
    if (debut != null && debut != year) return 0;
    if (!dated && debut != year && !secondaryName && !anthology && !byCredit) {
      // Inspect a bare film title for missing credits. It cannot become
      // an automatic candidate without evidence in the full metadata.
      if (listing) {
        if (!film && !_seriesHint.hasMatch(rest)) return 0;
      } else {
        final season = item['ugc_season'];
        final collection = season is _Json
            ? cleanCinemaText(season['title'])
            : '';
        if (film ||
            !(_wholeSeason(item) ||
                name.hasMatch(collection) &&
                    !conflicts(collection) &&
                    _years.hasMatch(_outsideName(collection)))) {
          return 0;
        }
      }
    }
    if ((seasonNumber ?? 1) > 1 && !_seasonTag.hasMatch(rest)) return 0;
    return 1 +
        (dated ? 8 : 0) +
        (debut == year ? 3 : 0) +
        (byCredit ? 2 : 0) +
        (secondaryName ? 5 : 0) +
        (!film && _seriesHint.hasMatch(rest) ? 3 : 0) +
        (film && _fullFeature.hasMatch(rest) ? 2 : 0);
  }

  static final _fullFeature = RegExp(r'原版全场|全场版|完整版|正片|全片');

  Iterable<Map<String, String>> queries() sync* {
    final cleaned = cinemaCleanWorkTitle(primary, year);
    if (!cinemaPublicName(cleaned)) return;
    final suffix = seasonNumber == null || seasonNumber == 1
        ? ''
        : ' 第$seasonNumber季';
    // The caller has already sent the literal title. Recover uploads
    // catalogued under a different script without a duration filter.
    final names = <String>{
      '$cleaned$suffix $year',
      for (final alias in aliases.take(2)) '$alias$suffix',
      if (aliases.isNotEmpty) '${aliases.first}$suffix $year',
      '$cleaned$suffix',
    };
    for (final q in names) {
      if (cinemaPublicName(q)) yield {'keyword': q};
    }
  }
}

class _Part {
  _Part(this.bv, this.cid, this.first, this.last, this.duration, this.label);
  final String bv, label;
  final int cid, first, last, duration;

  CinemaEpisode episode(int median) => CinemaEpisode(
    name: first != last
        ? label
        : duration > 2 * median
        ? '第$first集（${duration ~/ 60} 分钟）'
        : '第$first集',
    url: 'https://www.bilibili.com/video/$bv?cid=$cid',
    seasonEpisode: first == last ? first : null,
  );
}

final _episodePrefix = RegExp(
  r'^(?:第\s*|[Ee][Pp]?\s*)?(\d{1,3})(?=[\s.、‧·：:_（(【\u3400-\u9fff])',
);
final _episodeCode = RegExp(
  r'(?<![a-z0-9])(?:s\d{1,2}[ ._-]*)?ep?(\d{1,3})(?!\d)',
  caseSensitive: false,
);
final _rangeCode = RegExp(
  r'(?<![a-z0-9])s(\d{1,2})[ ._-]*ep?(\d{1,3})\s*[-—~至～]\s*(?:ep?)?(\d{1,3})(?!\d)',
  caseSensitive: false,
);
final _seasonDashEpisode = RegExp(r'(\d{1,2})-(\d{1,3})$');
final _chineseEpisode = RegExp(r'第\s*([一二两三四五六七八九十]{1,3})\s*[集话話回]');

(int, int)? _span(String label) {
  final range = _rangeCode.firstMatch(label);
  if (range != null) return (int.parse(range[2]!), int.parse(range[3]!));
  final match = _plainNumbers.firstMatch(label) ?? _numbers.firstMatch(label);
  final first = match != null
      ? int.parse(match[1]!)
      : int.tryParse(
              _episodeCode.firstMatch(label)?[1] ??
                  _episodePrefix.firstMatch(label)?[1] ??
                  '',
            ) ??
            cinemaSeasonNumber(_chineseEpisode.firstMatch(label)?[1] ?? '');
  if (first == null) return null;
  final last = match?[2] == null ? first : int.parse(match![2]!);
  return (first, last);
}

List<_Part> _parts(_Json view, _Show show) {
  final parts = <int, _Part>{};
  final ids = <int>{};
  void add(String bv, _Json page, String label) {
    label = cinemaIdentityTypography(label);
    final cid = intValue(page['cid']);
    final duration = intValue(page['duration']);
    if (!_bv.hasMatch(bv) ||
        cid <= 0 ||
        _blocked(page) ||
        show.conflicts(label) ||
        RegExp(r'全集|全\s*\d+集|合集|精华').hasMatch(label)) {
      return;
    }
    var span = _span(label);
    final suffix = _seasonDashEpisode.firstMatch(label);
    if (span == null &&
        suffix != null &&
        show.seasonNumber != null &&
        show.name.hasMatch(label) &&
        int.tryParse(suffix[1]!) == show.seasonNumber) {
      // “Show Title 1-3” occurs as a season-episode slug. A bare 1-3,
      // or a title without an explicit season, remains a grouped range.
      final episode = int.parse(suffix[2]!);
      span = (episode, episode);
    }
    if (span == null) return;
    final (first, last) = span;
    if (first < 1 || last < first || !ids.add(cid)) return;
    parts.putIfAbsent(
      first,
      () => _Part(bv, cid, first, last, duration, label),
    );
  }

  final pages = jsonMaps(view['pages']);
  final season = view['ugc_season'];
  if (pages.length > 1) {
    for (final page in pages) {
      add(view['bvid'], page, cleanCinemaText(page['part']));
    }
  } else if (season is _Json &&
      !_blocked(season) &&
      !show.conflicts(cleanCinemaText(season['title'])) &&
      show.name.hasMatch(cleanCinemaText(season['title']))) {
    for (final section in jsonMaps(season['sections'])) {
      if (_blocked(section) ||
          show.conflicts(cleanCinemaText(section['title']))) {
        continue;
      }
      for (final item in jsonMaps(section['episodes'])) {
        final arc = item['arc'], page = item['page'];
        if (arc is! _Json ||
            page is! _Json ||
            _blocked(arc) ||
            _blocked(item) ||
            intValue(arc['videos']) > 1 ||
            item['cid'] != page['cid']) {
          continue;
        }
        final title = cleanCinemaText(arc['title']);
        final label = cleanCinemaText(item['title']);
        if (show.conflicts(title) ||
            !(show.name.hasMatch(title) || _plainNumbers.hasMatch(title))) {
          continue;
        }
        // Playlist labels can be episode names while the upload carries the
        // ordinal. Never let contradictory ordinals or excluded labels win.
        final visible = _span(label);
        final upload = _span(title);
        if (show.conflicts(label) ||
            visible != null && upload != null && visible != upload) {
          continue;
        }
        add(textValue(item['bvid']), page, visible != null ? label : title);
      }
    }
  }
  final ordered = parts.values.toList()
    ..sort((a, b) => a.first.compareTo(b.first));
  if (ordered.length < 2) return [];
  for (var i = 1; i < ordered.length; i++) {
    if (ordered[i].first <= ordered[i - 1].last) return [];
  }
  return ordered;
}

// A film split across a single BV is usable only when each page explicitly
// identifies its place, all parts exist and the labels identify one film.
// A pair of related titles or a sequel never forms a movie.
List<CinemaEpisode> _splitFilm(_Json view, List<_Json> pages, _Show show) {
  final count = pages.length;
  if ((count != 2 && count != 3) || intValue(view['videos']) != count) {
    return [];
  }
  final ordinals = count == 2 ? '上下' : '上中下';
  final numbered = RegExp(r'^0?([1-3])[._ -]+');
  String? numberedTitle;
  final ids = <int>{};
  for (final (i, page) in pages.indexed) {
    final cid = intValue(page['cid']);
    final label = cinemaIdentityTypography(cleanCinemaText(page['part']));
    if (cid <= 0 || !ids.add(cid) || _blocked(page) || show.conflicts(label)) {
      return [];
    }
    // Some uploads use the filenames "01.FilmName (year)", "02.FilmName
    // (year)". A page number alone is ambiguous. Require identical filenames,
    // verified film identity and a complete sequence before joining.
    final prefix = numbered.firstMatch(label);
    if (prefix != null) {
      final stem = label.substring(prefix.end).trim();
      if (int.parse(prefix[1]!) != i + 1 ||
          !show.name.hasMatch(stem) ||
          (i > 0 && numberedTitle != stem)) {
        return [];
      }
      final suffix = show
          ._outsideName(stem)
          .replaceAll(_years, '')
          .replaceAll(RegExp(r'[（）()【】\[\]\s:：._-]'), '');
      if (!const {
        '',
        '中文字幕版',
        '中文字幕',
        '中字',
        '国语',
        '国语版',
        '双语字幕',
      }.contains(suffix)) {
        return [];
      }
      numberedTitle = stem;
      continue;
    }
    if (numberedTitle != null) return [];
    final raw = show
        ._outsideName(label)
        .replaceAll(_years, '')
        .replaceAll('正片', '')
        .replaceAll(RegExp(r'[（）()【】\[\]\s:：._-]'), '')
        .toLowerCase();
    final position = ordinals[i];
    if (!{
      position,
      '$position集',
      '$position部',
      '$position篇',
      '$position半部',
      '$position半段',
      'part${i + 1}/$count',
      'part${i + 1}of$count',
    }.contains(raw)) {
      return [];
    }
  }
  return [
    CinemaEpisode(
      name: '正片',
      url:
          'https://www.bilibili.com/video/${view['bvid']}?cid=${ids.join(',')}',
    ),
  ];
}

// A standalone upload with an explicit ordinal can also be a real episode.
// Demand an exact year, episode number and matching named title.
// An unqualified "30集" describes a collection, not its thirtieth episode.
final _singleOrdinal = RegExp(
  r'(?:第\s*(\d{1,3})\s*[集回话話]|\b(?:s\d{1,2})?ep?(\d{1,3})\b)',
  caseSensitive: false,
);
final _looseOrdinal = RegExp(r'\s(\d{2,3})$');
_Part? _numberedPart(_Json view, _Show show) {
  final pages = jsonMaps(view['pages']);
  if (pages.length != 1 || intValue(view['videos'], 1) != 1) {
    return null;
  }
  final title = cinemaIdentityTypography(cleanCinemaText(view['title']));
  final rest = show._outsideName(title);
  if (!_years.hasMatch(rest) ||
      RegExp(r'合集|全集|精华|[上下]集|\bcut\b', caseSensitive: false).hasMatch(rest)) {
    return null;
  }
  final tag = _singleOrdinal.allMatches(rest).singleOrNull;
  final raw =
      tag?.group(1) ??
      tag?.group(2) ??
      (show._parallelTitles(title)
          ? _looseOrdinal.firstMatch(title)?.group(1)
          : null);
  final number = int.tryParse(raw ?? '');
  if (number == null || number < 1 || number > (show.episodeCount ?? 999)) {
    return null;
  }
  final page = pages.single;
  final part = cinemaIdentityTypography(cleanCinemaText(page['part']));
  final span = _span(part);
  final cid = intValue(page['cid']), seconds = intValue(page['duration']);
  if (cid <= 0 ||
      _blocked(page) ||
      show.conflicts(part) ||
      span != null && span != (number, number)) {
    return null;
  }
  return _Part(view['bvid'], cid, number, number, seconds, part);
}

// An upload may lead with a teaser or behind-the-scenes page. Select a lone
// episode only when its own label agrees independently
// with the guide. Never concatenate a teaser to the feature.
final _commentaryNote = RegExp(
  r'\s*\((?:plus|with) audio commentary\)\s*$',
  caseSensitive: false,
);
_Json? _guidedPage(
  _Json view,
  _Show show,
  CinemaPublicEpisodeGuide guide,
  int number,
) {
  final pages = jsonMaps(view['pages']);
  if (pages.isEmpty ||
      pages.length > 12 ||
      intValue(view['videos'], 1) != pages.length) {
    return null;
  }
  final title = cinemaIdentityTypography(cleanCinemaText(view['title']));
  if (show.conflicts(title) || !show.name.hasMatch(title)) return null;
  final page = pages
      .where((p) => !_extra.hasMatch(cleanCinemaText(p['part'])))
      .singleOrNull;
  if (page == null || _blocked(page) || intValue(page['cid']) <= 0) return null;
  final part = cinemaIdentityTypography(
    cleanCinemaText(page['part']),
  ).replaceFirst(_commentaryNote, '');
  final span = _span(part);
  if (show.conflicts(part) ||
      span != null && span != (number, number) ||
      guide.match(title: title) != number) {
    return null;
  }
  if (pages.length > 1 &&
      guide.match(title: part) != number &&
      guide.match(title: '${show.primary} $part') != number) {
    return null;
  }
  return page;
}

List<CinemaEpisode> _filmEpisodes(_Json view, _Show show) {
  final pages = jsonMaps(view['pages']);
  final season = view['ugc_season'];
  if (season is _Json &&
      intValue(season['ep_count']) > 1 &&
      show.name.hasMatch(cleanCinemaText(season['title']))) {
    return [];
  }
  if (pages.length > 1) return _splitFilm(view, pages, show);
  if (_combined.hasMatch(cleanCinemaText(view['title']))) return [];
  if (pages.length != 1 || intValue(view['videos'], 1) != 1) return [];
  final page = pages.single;
  final label = cleanCinemaText(page['part']);
  if (_blocked(page) ||
      show.conflicts(label) ||
      !show.ordinalShort(label) &&
          (_notFilm.hasMatch(label) ||
              _standalonePart.hasMatch(label) ||
              _numbers.hasMatch(label) ||
              _plainNumbers.hasMatch(label))) {
    return [];
  }
  if (intValue(page['cid']) <= 0) return [];
  return [
    CinemaEpisode(
      name: '正片',
      url: 'https://www.bilibili.com/video/${view['bvid']}?cid=${page['cid']}',
    ),
  ];
}

/// This is a search hit, not evidence of a playable or matching feature.
/// Only the stable upload identifier is used to request the selected item.
class CinemaPublicVideo {
  const CinemaPublicVideo({
    required this.bv,
    required this.title,
    required this.rank,
    this.author = '',
    this.seconds,
    this.restricted = false,
  });
  final String bv, title, author;
  final int rank;
  final int? seconds;
  final bool restricted;
}

/// Search is anonymous. Only a user-authorized playback manifest receives
/// the optional account session. Probe the first file of an intact
/// collection, or each candidate in a bounded group of separate uploads.
/// Revalidate the selected video's rights on a later open.
class CinemaPublicSeries {
  CinemaPublicSeries({
    http.Client? client,
    CinemaPublicVideoIndex? index,
    CinemaBiliAccount? account,
    this.searchTimeout = const Duration(seconds: 27),
  }) : _account =
           account ??
           (client == null && (Platform.isMacOS || Platform.isAndroid)
               ? CinemaBiliAccount.shared
               : null),
       _client =
           client ??
           IOClient(HttpClient()..findProxy = MacOSSystemProxy.findProxy),
       _index =
           index ??
           (client == null
               ? CinemaPublicVideoIndex.shared
               : CinemaPublicVideoIndex()),
       _cache = client == null ? _shortCache : {};
  final CinemaBiliAccount? _account;
  final CinemaPublicVideoIndex _index;
  bool get limited => _index.limited;
  Duration get retryIn => _index.retryIn;
  bool unavailable = false;
  final Duration searchTimeout;
  final http.Client _client;
  final Map<String, _Entry> _cache;
  bool _closed = false;
  final _endSearch = Completer<void>();
  Future<List<T>> _bounded<T>(Future<List<T>> rows) => Future.any([
    rows, _endSearch.future.then<List<T>>((_) => <T>[]),
  ]).timeout(searchTimeout);
  void close() {
    if (_closed) return;
    _closed = true;
    _endSearch.complete();
    _client.close();
  }

  Future<http.StreamedResponse> _get(
    Uri uri, {
    bool probe = false,
    int? epoch,
    Completer<void>? stop,
  }) {
    if (_closed || stop?.isCompleted == true) throw _unavailable;
    final request =
        http.AbortableRequest('GET', uri, abortTrigger: stop?.future)
          ..followRedirects = false
          ..headers.addAll(cinemaPublicVideoHeaders);
    if (epoch != null) _account!.authorizePlayback(request, epoch);
    if (probe) request.headers['Range'] = 'bytes=0-4095';
    return _client.send(request).timeout(const Duration(seconds: 6));
  }

  Future<_Json> _api(
    String path,
    Map<String, String> query,
    Completer<void>? stop, {
    int? epoch,
  }) async {
    final response = await _get(
      Uri.https('api.bilibili.com', '/x/$path', query),
      epoch: epoch,
      stop: stop,
    );
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      if (const {403, 412, 429}.contains(response.statusCode)) {
        final value = response.headers['retry-after'];
        if (value != null) {
          final seconds = int.tryParse(value);
          if (seconds != null && seconds >= 0 && seconds < 31536000) {
            _index.pause(Duration(seconds: seconds));
          } else {
            try {
              _index.pause(HttpDate.parse(value).difference(DateTime.now()));
            } catch (_) {}
          }
        }
        throw _SearchBlocked();
      }
      throw _unavailable;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 5),
    )) {
      bytes.add(chunk);
      if (bytes.length > 4 * 1024 * 1024) throw _unavailable;
    }
    final data = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (data is _Json &&
        (const {-352, -412, -509, -799}.contains(data['code']) ||
            (data['data'] is Map && data['data']['v_voucher'] != null))) {
      throw _SearchBlocked();
    }
    if (epoch != null &&
        data is _Json &&
        data['code'] == -101 &&
        _account?.revision == epoch) {
      await _account!.logout(expired: true);
    }
    if (data is! _Json || data['code'] != 0 || data['data'] is! _Json) {
      throw _unavailable;
    }
    return data['data'] as _Json;
  }

  Future<_Json> _view(String bv, Completer<void>? stop) async {
    final view = await _api('web-interface/view', {'bvid': bv}, stop);
    if (view['bvid'] != bv ||
        _blocked(view) ||
        view['redirect_url'] != null ||
        (view['ugc_season'] is _Json && _blocked(view['ugc_season']))) {
      throw _unavailable;
    }
    return view;
  }

  // Keep the original file selectable without persisting expiring playback URLs.
  List<CinemaRoute> _routes(List<CinemaEpisode> episodes) => [
    CinemaRoute(name: 'B站', episodes: episodes),
    if (Platform.isMacOS &&
        episodes.any((e) => _cache[e.url]?.stream.largeIndex == true))
      CinemaRoute(name: cinemaPublicMP4RouteName, episodes: episodes),
  ];

  Future<List<CinemaTitle>> search(
    CinemaTitle work, {
    bool Function()? cancelled,
  }) => _search(work, film: false, cancelled: cancelled);

  Future<List<CinemaTitle>> searchFilm(
    CinemaTitle work, {
    bool Function()? cancelled,
  }) => _search(work, film: true, cancelled: cancelled);

  Future<List<_Json>> _listings(
    Map<String, String> query,
    Completer<void> stop,
    bool Function() stopped,
  ) {
    final params = {'search_type': 'video', ...query};
    return _index.listings(params, () async {
      try {
        final data = await _api('web-interface/wbi/search/type', params, stop);
        final rows = data['result'];
        if (rows != null && rows is! List) throw _unavailable;
        return [
          for (final (i, row) in jsonMaps(rows).take(30).indexed)
            if (_bv.hasMatch(textValue(row['bvid'])) &&
                textValue(row['title']).length <= 1600)
              <String, dynamic>{
                'rank': i + 1,
                'bvid': textValue(row['bvid']),
                'title': textValue(row['title']),
                'author': String.fromCharCodes(
                  textValue(row['author']).runes.take(160),
                ),
                'duration': row['duration'],
                'description': String.fromCharCodes(
                  textValue(row['description']).runes.take(1200),
                ),
                if (_blocked(row)) 'need_login': true,
              },
        ];
      } on _SearchBlocked {
        // Pause before releasing the serial queue, even on cancellation.
        _index.pause();
        rethrow;
      }
    }, cancelled: stopped);
  }

  /// The catalogue, episode matcher and UHD preference never prune this list.
  Future<List<CinemaPublicVideo>> titleVideos(CinemaTitle work) async {
    if (_closed || !cinemaCanListPublicVideos(work)) return const [];
    final stop = Completer<void>();
    try {
      final rows = await _bounded(_listings(
        {'keyword': cinemaPublicQueryTitle(work)},
        stop,
        () => _closed || stop.isCompleted,
      ));
      if (_closed) return const [];
      return [
        for (final row in rows.take(10))
          if (intValue(row['rank']) <= 10)
            CinemaPublicVideo(
              bv: row['bvid'],
              title: cleanCinemaText(row['title']),
              rank: intValue(row['rank']),
              author: cleanCinemaText(row['author']),
              seconds: _listingSeconds(row['duration']),
              restricted: _blocked(row),
            ),
      ];
    } on _SearchBlocked {
      _index.pause();
      return const [];
    } on Exception {
      unavailable = !_closed;
      return const [];
    } finally {
      stop.complete();
    }
  }

  // Manual results have their own identity. Even identically named
  // documentaries, clips and reviews must not replace the film's resume point.
  _Json? _selectedView;
  DateTime? _selectedAt;
  final _selectedCollection = <String>{};

  // A manual upload can be a single part in a multi-upload collection.
  // Only use entries disclosed in its own section, never recommendations.
  // Each BV and CID will be checked again by _readStream before playback.
  List<CinemaEpisode> _collection(_Json view, CinemaEpisode current) {
    final season = view['ugc_season'];
    if (season is! _Json || _blocked(season)) return const [];
    for (final section in jsonMaps(season['sections'])) {
      if (_blocked(section)) continue;
      final unique = <String, CinemaEpisode>{};
      for (final entry in jsonMaps(section['episodes'])) {
        final bv = textValue(entry['bvid']);
        final page = entry['page'], arc = entry['arc'];
        if (!_bv.hasMatch(bv) || page is! _Json || arc is! _Json ||
            _blocked(entry) || _blocked(page) || _blocked(arc) ||
            intValue(arc['videos']) > 1 ||
            (arc['bvid'] != null && arc['bvid'] != bv)) continue;
        final cid = intValue(page['cid']);
        if (cid < 1 || cid.toString().length > 18 || cid != intValue(entry['cid'])) continue;
        final ref = 'https://www.bilibili.com/video/$bv?cid=$cid';
        final name = cleanCinemaText(entry['title'] ?? arc['title']);
        if (name.isEmpty || name.length > 300) continue;
        unique[ref] = CinemaEpisode(name: name, url: ref);
        if (unique.length > 1000) return const [];
      }
      if (unique.length > 1 && unique.containsKey(current.url)) {
        _selectedCollection.addAll(unique.keys);
        return unique.values.toList();
      }
    }
    return const [];
  }
  Future<CinemaTitle> selectedVideo(CinemaPublicVideo hit) async {
    if (_closed || hit.restricted || !_bv.hasMatch(hit.bv)) throw _unavailable;
    try {
      final view = await _view(hit.bv, null);
      final pages = jsonMaps(view['pages']);
      final title = cleanCinemaText(view['title']);
      if (pages.isEmpty || pages.length > 1000 || title.isEmpty || _closed) {
        throw _unavailable;
      }
      final seen = <int>{};
      final episodes = <CinemaEpisode>[];
      for (final (i, p) in pages.indexed) {
        final id = intValue(p['cid']);
        if (_blocked(p) ||
            id <= 0 ||
            id.toString().length > 18 ||
            !seen.add(id)) {
          continue;
        }
        final label = cleanCinemaText(p['part']);
        episodes.add(
          CinemaEpisode(
            name: pages.length == 1
                ? title
                : 'P${i + 1}${label.isEmpty ? '' : ' · $label'}',
            url: 'https://www.bilibili.com/video/${hit.bv}?cid=$id',
          ),
        );
      }
      if (episodes.isEmpty) throw _unavailable;
      _selectedView = view;
      _selectedAt = DateTime.now();
      _selectedCollection.clear();
      if (NakuDevice.isTV && pages.length == 1 && episodes.length == 1) {
        final parts = _collection(view, episodes.single);
        if (parts.isNotEmpty) {
          episodes..clear()..addAll(parts);
        }
      }
      return CinemaTitle(
        id: 'bili-upload-${hit.bv}',
        sourceId: cinemaDirectSource.id,
        title: title,
        category: 'B站',
        routes: _routes(episodes),
      );
    } on _SearchBlocked {
      _index.pause();
      rethrow;
    }
  }

  Future<CinemaTitle> preparePart(CinemaTitle item, int part) async {
    if (_closed || !item.isDirectMedia || item.routes.isEmpty) {
      throw _unavailable;
    }
    final episodes = item.routes.first.episodes;
    if (part < 0 || part >= episodes.length) throw _unavailable;
    final ref = episodes[part].url;
    final match = _reference.firstMatch(ref);
    if (match == null ||
        (item.id != 'bili-upload-${match[1]}' &&
            !(NakuDevice.isTV && _selectedCollection.contains(ref) &&
                item.id == 'bili-upload-${_selectedView?['bvid']}')) ||
        match[2]!.contains(',')) {
      throw _unavailable;
    }
    final stamp = _selectedAt;
    try {
      await _resolve(
        ref,
        knownView:
            stamp != null &&
                DateTime.now().difference(stamp) < const Duration(minutes: 1)
            ? _selectedView
            : null,
      ).timeout(const Duration(seconds: 18));
      return item.copyWith(routes: _routes(episodes));
    } on _SearchBlocked {
      _index.pause();
      rethrow;
    }
  }

  Future<List<CinemaTitle>> _search(
    CinemaTitle work, {
    required bool film,
    bool Function()? cancelled,
  }) async {
    final eligible = film
        ? cinemaCanFindArchiveMovie(work)
        : cinemaCanFindPublicSeries(work);
    if (!eligible || _closed || cancelled?.call() == true) return [];
    final stop = Completer<void>();
    bool stopped() => _closed || stop.isCompleted || cancelled?.call() == true;
    final show = _Show(work, film);

    Future<List<CinemaTitle>> lookup() async {
      final tried = <String>{};
      final firstFiles = <String>{};
      final singles = <String, String>{};
      final inspected = <String, _Json>{};
      final numbered = <int, _Part>{};
      void considerSingle(String bv, _Json item) {
        if (film || singles.length >= 12 || singles.containsKey(bv)) {
          return;
        }
        final title = cinemaIdentityTypography(cleanCinemaText(item['title']));
        if (title.length <= 600 &&
            show.name.hasMatch(title) &&
            !show.conflicts(title) &&
            cinemaMayHavePublicEpisode(work, title)) {
          singles[bv] = title;
        }
      }

      Future<List<CinemaTitle>> check(String bv) async {
        if (stopped() || !tried.add(bv)) return [];
        try {
          final view = await _view(bv, stop);
          if (stopped()) return [];
          considerSingle(bv, view);
          if (singles.containsKey(bv)) inspected[bv] = view;
          if (show.score(view, listing: false) == 0) return [];
          final List<CinemaEpisode> episodes;
          String id = bv;
          if (film) {
            episodes = _filmEpisodes(view, show);
          } else {
            final parts = _parts(view, show).toList();
            if (parts.isEmpty) {
              final one = _numberedPart(view, show);
              if (one != null) {
                numbered.putIfAbsent(one.first, () => one);
                inspected[bv] = view;
              }
              return [];
            }
            id = parts.first.bv;
            final durations = parts.map((p) => p.duration).toList()..sort();
            final median = durations[(durations.length - 1) ~/ 2];
            episodes = parts.map((p) => p.episode(median)).toList();
          }
          if (episodes.isEmpty || !firstFiles.add(episodes.first.url)) {
            return [];
          }
          for (final episode in film ? episodes : episodes.take(1)) {
            await _resolve(episode.url, knownView: view, stop: stop);
            if (stopped()) return [];
          }
          await _index.remember(work, film, bv);
          if (stopped()) return [];
          return [
            work.copyWith(
              id: 'bili-$id',
              sourceId: cinemaDirectSource.id,
              routes: _routes(episodes),
            ),
          ];
        } on _SearchBlocked {
          rethrow;
        } on Exception {
          return [];
        }
      }

      final prior = await _index.lookup(work, film);
      if (prior != null && !stopped()) {
        final previous = await check(prior);
        if (previous.isNotEmpty) return previous;
      }
      if (!film) {
        for (final bv in _index.episodes(work)) {
          if (stopped()) return [];
          final previous = await check(bv);
          if (previous.isNotEmpty) return previous;
        }
      }
      if (stopped() || limited && singles.isEmpty && numbered.isEmpty) {
        return [];
      }
      CinemaPublicEpisodeGuide? guide;
      var checkedGuide = false;
      final choices = <(int, String)>[];
      Future<bool> hasGuidedMatch() async {
        if (singles.isEmpty || stopped()) {
          return false;
        }
        if (!checkedGuide) {
          checkedGuide = true;
          guide = await CinemaPublicEpisodeGuide.lookup(
            work,
            client: _client,
            cancelled: stopped,
            abortTrigger: stop.future,
          );
        }
        final matcher = guide;
        if (matcher == null || stopped()) return false;
        for (final item in singles.entries) {
          final label = item.value;
          final number = matcher.match(title: label);
          if (number != null) choices.add((number, item.key));
        }
        return choices.isNotEmpty;
      }

      final known = numbered.isNotEmpty || await hasGuidedMatch();
      final raw = cinemaPublicQueryTitle(work);
      for (final query in [
        {'keyword': raw},
        ...show.queries().where((q) => q['keyword'] != raw),
      ]) {
        if (known || limited || stopped() || tried.length >= 4) break;
        final listings = await _listings(query, stop, stopped);
        if (limited || stopped()) return [];
        final ranked = <(int, int, String)>[];
        for (final (i, row) in listings.indexed) {
          if (stopped()) return [];
          final bv = textValue(row['bvid']);
          if (!_bv.hasMatch(bv) || _blocked(row) || tried.contains(bv)) {
            continue;
          }
          // Only hold a few public listing labels in memory. No extra
          // metadata calls are made when a complete collection works.
          considerSingle(bv, row);
          final score = show.score(row, listing: true);
          if (score > 0) ranked.add((score, i, bv));
        }
        ranked.sort(
          (a, b) => a.$1 == b.$1 ? a.$2.compareTo(b.$2) : b.$1.compareTo(a.$1),
        );
        for (final (_, _, bv) in ranked.take(3)) {
          if (stopped() || tried.length >= 4) break;
          final candidate = await check(bv);
          if (candidate.isNotEmpty) return candidate;
        }
        if (numbered.isNotEmpty || await hasGuidedMatch()) break;
      }
      final matcher = guide;
      for (final part in numbered.values) {
        choices.add((part.first, part.bv));
      }
      if (choices.isEmpty || stopped()) {
        return [];
      }
      choices.sort((a, b) => a.$1.compareTo(b.$1));
      final found = <int, CinemaEpisode>{};
      String? first;
      var attempts = 0;
      for (final (number, bv) in choices) {
        if (stopped()) return [];
        if (found.containsKey(number) ||
            (tried.contains(bv) && !inspected.containsKey(bv))) {
          continue;
        }
        if (++attempts > 3) break;
        try {
          final view = inspected[bv] ?? await _view(bv, stop);
          if (stopped()) return [];
          final page = numbered[number]?.bv == bv
              ? jsonMaps(view['pages']).single
              : matcher == null
              ? null
              : _guidedPage(view, show, matcher, number);
          if (page == null) continue;
          final url = 'https://www.bilibili.com/video/$bv?cid=${page['cid']}';
          await _resolve(url, knownView: view, stop: stop);
          if (stopped()) return [];
          first ??= bv;
          found[number] = CinemaEpisode(
            name: '第$number集',
            seasonEpisode: number,
            url: url,
          );
        } on _SearchBlocked {
          rethrow;
        } on Exception {
          // A stale single upload need not hide another matching episode.
        }
      }
      if (found.isEmpty || stopped()) return [];
      _index.rememberEpisodes(
        work,
        found.values.map((ep) => Uri.parse(ep.url).pathSegments.last),
      );
      // Keep actual ordinals. A sparse list does not imply the complete run.
      return [
        work.copyWith(
          id: 'bili-$first',
          sourceId: cinemaDirectSource.id,
          routes: _routes(found.values.toList()),
        ),
      ];
    }

    try {
      return await _bounded(lookup());
    } on _SearchBlocked {
      _index.pause();
      return [];
    } on Exception {
      unavailable = !stopped();
      return [];
    } finally {
      stop.complete();
    }
  }

  Future<Uri> resolve(
    String reference, {
    bool forDownload = false,
    bool preferMP4 = false,
    BiliPlaybackQuality? quality,
  }) async {
    try {
      final stream = await _resolve(
        reference,
        useAccount: !forDownload && !preferMP4,
        maxHeight: quality?.maxHeight,
      );
      quality?.opened(stream.height);
      if ((Platform.isMacOS || Platform.isAndroid) && !forDownload && stream.direct) {
        if (!preferMP4 && stream.largeIndex && !limited) {
          final compact = await _compact(reference, stream);
          if (compact != null) return await compact.open();
        }
        return await stream.bestDelivery(_client, cinemaPublicVideoHeaders);
      }
      return await stream.open(forDownload: forDownload);
    } on _SearchBlocked {
      _index.pause();
      throw _unavailable;
    } catch (_) {
      throw _unavailable;
    }
  }

  // Public long-form MP4s can put tens of MB of sample tables before
  // frame one. Ask once for the same page as fragmented MP4, only at play.
  // Never switch to a different CID, request a login, or retry a challenge.
  Future<CinemaPublicStream?> _compact(
    String reference,
    CinemaPublicStream ordinary,
  ) async {
    final match = _reference.firstMatch(reference)!;
    final key = '$reference#dash';
    final cached = _cache[key];
    if (cached != null) return cached.stream;
    final revision = MacOSSystemProxy.revision;
    final stop = Completer<void>();
    Future<CinemaPublicStream> request() async {
      final play = await _api('player/playurl', {
        'bvid': match[1]!,
        'cid': match[2]!,
        'qn': '64',
        'fnval': '16',
      }, stop);
      if (play['dash'] is! _Json || _blocked(play)) throw _unavailable;
      final stream = CinemaPublicStream.parse(
        play,
        seconds: (ordinary.video.single.milliseconds / 1000).round(),
        acceptsVideo: CinemaTVMediaEnvironment.instance.supportsPublicVideo,
        blocked: _blocked,
        now: DateTime.now(),
      );
      for (final uri in stream.urls) {
        await _probe(uri, stop, stream);
      }
      return stream;
    }

    try {
      final stream = await request().timeout(const Duration(seconds: 3));
      if (_closed || revision != MacOSSystemProxy.revision) return null;
      if (_cache.length >= 32) _cache.remove(_cache.keys.first);
      _cache[key] = (
        stream: stream,
        until: stream.cacheUntil(DateTime.now()),
        revision: revision,
      );
      return stream;
    } on _SearchBlocked {
      rethrow;
    } on Exception {
      // The complete public MP4 was independently validated above.
      return null;
    } finally {
      stop.complete();
    }
  }

  Future<CinemaPublicStream> _resolve(
    String reference, {
    _Json? knownView,
    Completer<void>? stop,
    bool useAccount = true,
    int? maxHeight,
  }) async {
    final match = _reference.firstMatch(reference);
    if (match == null || _closed || stop?.isCompleted == true) {
      throw _unavailable;
    }
    final cids = match[2]!.split(',');
    if (cids.toSet().length != cids.length) throw _unavailable;
    final account = useAccount ? _account : null;
    if (account != null) {
      await account.restore();
      if (account.signedIn) {
        unawaited(account.check());
        final epoch = account.revision;
        try {
          return await _readStream(
            reference,
            match,
            cids,
            knownView,
            stop,
            epoch: epoch,
            maxHeight: maxHeight,
          );
        } on _SearchBlocked {
          rethrow;
        } on _RightsDenied {
          throw _unavailable;
        } on Exception {
          if (_closed || stop?.isCompleted == true) throw _unavailable;
          // If DASH is unavailable, only attempt the same public CID.
          // No authenticated headers on the fallback or the media hosts.
        }
      }
    }
    return _readStream(reference, match, cids, knownView, stop);
  }

  Future<CinemaPublicStream> _readStream(
    String reference,
    RegExpMatch match,
    List<String> cids,
    _Json? knownView,
    Completer<void>? stop, {
    int? epoch,
    int? maxHeight,
  }) async {
    final key = epoch == null
        ? reference
        : _accountKey(reference, epoch, maxHeight);
    final revision = MacOSSystemProxy.revision;
    final now = DateTime.now();
    _cache.removeWhere(
      (_, e) => e.revision != revision || !e.until.isAfter(now),
    );
    final hit = _cache[key];
    if (hit != null) return hit.stream;
    final bv = match[1]!;
    final view = knownView?['bvid'] == bv ? knownView! : await _view(bv, stop);
    final pages = jsonMaps(view['pages']);
    final selected = [
      for (final id in cids)
        pages.where((p) => textValue(p['cid']) == id).singleOrNull,
    ];
    if (selected.any((p) => p == null || _blocked(p))) throw _unavailable;
    final streams = <CinemaPublicStream>[];
    for (final page in selected.nonNulls) {
      final play = await _api(
        'player/playurl',
        {
          'bvid': bv,
          'cid': textValue(page['cid']),
          if (epoch != null) ...{
            'qn': '127',
            'fnval': '4048',
            'fourk': '1',
          } else ...{
            'qn': '64',
            'fnval': '0',
          },
        },
        stop,
        epoch: epoch,
      );
      if (epoch != null && _blocked(play)) throw _RightsDenied();
      if (epoch != null && play['dash'] == null && maxHeight != null) {
        throw _unavailable;
      }
      streams.add(
        CinemaPublicStream.parse(
          play,
          seconds: intValue(page['duration']),
          acceptsVideo: CinemaTVMediaEnvironment.instance.supportsPublicVideo,
          maxHeight: maxHeight,
          blocked: _blocked,
          now: DateTime.now(),
        ),
      );
    }
    final stream = CinemaPublicStream.join(streams);
    if (!Platform.isMacOS && !Platform.isAndroid && !stream.direct) throw _unavailable;
    for (final url in stream.urls.toList()) {
      // Only playurl's own MP4 mirrors for this exact CID are eligible.
      // Do not retry a rights denial, challenge or rate limit on another host.
      final candidates = [url, ...stream.initialMirrors];
      for (final candidate in candidates) {
        try {
          await _probe(candidate, stop, stream, original: url);
          break;
        } on _SearchBlocked {
          rethrow;
        } on Exception {
          if (candidate == candidates.last ||
              _closed ||
              stop?.isCompleted == true) {
            rethrow;
          }
        }
      }
    }
    final until = stream.cacheUntil(now);
    if (_closed ||
        stop?.isCompleted == true ||
        revision != MacOSSystemProxy.revision ||
        !until.isAfter(DateTime.now())) {
      throw _unavailable;
    }
    if (_cache.length >= 32) _cache.remove(_cache.keys.first);
    if (epoch != null && _account!.revision != epoch) throw _unavailable;
    _cache[key] = (stream: stream, until: until, revision: revision);
    return stream;
  }

  Future<void> _probe(
    Uri url,
    Completer<void>? stop,
    CinemaPublicStream stream, {
    Uri? original,
  }) async {
    final initial = original ?? url;
    final seen = <Uri>{url};
    var response = await _get(url, probe: true, stop: stop);
    while (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
      await response.stream.listen(null).cancel();
      final next = CinemaPublicStream.redirect(
        url,
        response.headers['location'],
      );
      if (next == null || seen.length >= 3 || !seen.add(next)) {
        throw _unavailable;
      }
      url = next;
      response = await _get(url, probe: true, stop: stop);
    }
    if (const {401, 403, 412, 429}.contains(response.statusCode)) {
      await response.stream.listen(null).cancel();
      throw _SearchBlocked();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 5),
    )) {
      bytes.add(chunk);
      if (bytes.length >= 12) break;
    }
    final head = bytes.takeBytes();
    if ((response.statusCode != 206 && response.statusCode != 200) ||
        head.length < 12 ||
        String.fromCharCodes(head, 4, 8) != 'ftyp') {
      throw _unavailable;
    }
    stream.useCheckedUrl(initial, url);
    if (response.statusCode == 206) {
      stream.observeHeader(head, response.headers['content-range']);
    }
  }
}
