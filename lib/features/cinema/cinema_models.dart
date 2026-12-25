import 'package:html/parser.dart' as html;
import 'cinema_media_identity.dart';
import 'cinema_playback_cut.dart';
import 'cinema_playback_preferences.dart';

enum CinemaSourceKind { maccms, kazumi, direct }

/// A local library entry, never a searchable catalogue or web resolver.
const cinemaDirectSource = CinemaSource(
  id: 'direct-media',
  name: '高清直链',
  kind: CinemaSourceKind.direct,
  url: 'https://direct.invalid/',
);

/// Sorting is limited to the supplied, already loaded catalogue items.
enum CinemaCatalogSort { latest, popular, rating }

/// Independent source identity; it never shares Bangumi subject IDs.
class CinemaSource {
  const CinemaSource({
    required this.id,
    required this.name,
    required this.kind,
    required this.url,
    this.enabled = true,
    this.searchable = true,
    this.quickSearch = true,
    this.changeable = true,
    this.rule,
    this.description = '',
    this.requestHeaders = const {},
  });

  final String id;
  final String name;
  final CinemaSourceKind kind;
  final String url;
  final bool enabled;
  final bool searchable, quickSearch, changeable;
  final Map<String, dynamic>? rule;
  final String description;
  final Map<String, String> requestHeaders;

  Map<String, String> get headers => {
    ...requestHeaders,
    if ((rule?['userAgent']?.toString() ?? '').isNotEmpty)
      'User-Agent': rule!['userAgent'].toString(),
    if ((rule?['referer']?.toString() ?? '').isNotEmpty)
      'Referer': rule!['referer'].toString(),
  };

  CinemaSource copyWith({
    String? id,
    String? name,
    CinemaSourceKind? kind,
    String? url,
    bool? enabled,
    Map<String, dynamic>? rule,
    String? description,
    Map<String, String>? requestHeaders,
  }) => CinemaSource(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    url: url ?? this.url,
    enabled: enabled ?? this.enabled,
    searchable: searchable,
    quickSearch: quickSearch,
    changeable: changeable,
    rule: rule ?? this.rule,
    description: description ?? this.description,
    requestHeaders: requestHeaders ?? this.requestHeaders,
  );

  void validate() {
    if (id.trim().isEmpty || name.trim().isEmpty) {
      throw const FormatException('片源名称和 ID 不能为空');
    }
    requireHttpUrl(url);
    for (final entry in headers.entries) {
      if (entry.key.contains(RegExp(r'[\r\n:]')) ||
          entry.value.contains(RegExp(r'[\r\n]'))) {
        throw const FormatException('请求头格式无效');
      }
    }
    if (kind == CinemaSourceKind.kazumi) {
      final config = rule;
      if (config == null) throw const FormatException('动漫源缺少 Kazumi 规则');
      for (final field in ['searchMode', 'chapterMode']) {
        if (config[field] != null && config[field] != 'xpath') {
          throw const FormatException('个人影院目前仅支持 XPath 动漫规则');
        }
      }
      final anti = config['antiCrawlerConfig'];
      if (anti is Map &&
          (anti['enabled'] == true ||
              (anti['captchaScript']?.toString().isNotEmpty ?? false))) {
        throw const FormatException('个人影院不执行验证码脚本，请使用普通 XPath 规则');
      }
      requireHttpUrl(config['baseURL']?.toString() ?? url);
      requireHttpUrl(config['searchURL']?.toString() ?? '');
      for (final field in [
        'searchList',
        'searchName',
        'searchResult',
        'chapterRoads',
        'chapterResult',
      ]) {
        if ((config[field]?.toString() ?? '').isEmpty) {
          throw FormatException('动漫规则缺少 $field');
        }
      }
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'url': url,
    'enabled': enabled,
    if (!searchable) 'searchable': false,
    if (!quickSearch) 'quickSearch': false,
    if (!changeable) 'changeable': false,
    'description': description,
    if (rule != null) 'rule': rule,
    if (requestHeaders.isNotEmpty) 'headers': requestHeaders,
  };

  factory CinemaSource.fromJson(Map<String, dynamic> json) {
    final kindName = json['kind']?.toString();
    final kind = CinemaSourceKind.values
        .where((item) => item.name == kindName)
        .firstOrNull;
    if (kind == null) throw FormatException('不支持的片源类型: $kindName');
    final source = CinemaSource(
      id: textValue(json['id']),
      name: textValue(json['name']),
      kind: kind,
      url: textValue(json['url']),
      enabled: json['enabled'] != false,
      searchable: json['searchable'] != false,
      quickSearch: json['quickSearch'] != false,
      changeable: json['changeable'] != false,
      description: textValue(json['description']),
      rule: json['rule'] is Map
          ? Map<String, dynamic>.from(json['rule'])
          : null,
      requestHeaders: json['headers'] is Map
          ? (json['headers'] as Map).map(
              (key, value) => MapEntry(key.toString(), value.toString()),
            )
          : const {},
    );
    source.validate();
    return source;
  }
}

class CinemaEpisode {
  const CinemaEpisode({
    required this.name,
    required this.url,
    this.seasonEpisode,
  });
  final String name;
  final String url;

  /// Season-local coordinate for a provider label using series-wide numbering.
  final int? seasonEpisode;
  bool get isDirect => RegExp(
    r'\.(m3u8|mp4|webm|mkv|mov|m4v|mpd)$',
    caseSensitive: false,
  ).hasMatch(Uri.tryParse(url)?.path ?? '');
  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    if (seasonEpisode != null) 'seasonEpisode': seasonEpisode,
  };
  factory CinemaEpisode.fromJson(Map<String, dynamic> json) => CinemaEpisode(
    name: textValue(json['name']),
    url: requireHttpUrl(textValue(json['url'])).toString(),
    seasonEpisode: switch (json['seasonEpisode']) {
      final int number when number > 0 && number <= 9999 => number,
      _ => null,
    },
  );
}

class CinemaRoute {
  const CinemaRoute({required this.name, required this.episodes});
  final String name;
  final List<CinemaEpisode> episodes;
  Map<String, dynamic> toJson() => {
    'name': name,
    'episodes': episodes.map((e) => e.toJson()).toList(),
  };
  factory CinemaRoute.fromJson(Map<String, dynamic> json) => CinemaRoute(
    name: textValue(json['name']),
    episodes: jsonMaps(json['episodes']).map(CinemaEpisode.fromJson).toList(),
  );
}

class CinemaOriginalReference {
  const CinemaOriginalReference({
    this.imdbId = '',
    this.premiere = '',
    this.season,
    this.episode,
    this.hash = '',
  });
  final String imdbId, premiere, hash;
  final int? season, episode;
  Map<String, dynamic> toJson() => {
    if (imdbId.isNotEmpty) 'imdb': imdbId,
    if (premiere.isNotEmpty) 'year': premiere,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (hash.isNotEmpty) 'hash': hash,
  };
  static CinemaOriginalReference? fromJson(Object? value) {
    if (value is! Map) return null;
    final season = value['season'], episode = value['episode'];
    if (season != null && (season is! int || season < 1 || season > 99) ||
        episode != null && (episode is! int || episode < 1 || episode > 9999) ||
        (season == null) != (episode == null)) {
      return null;
    }
    final hash = textValue(value['hash']).toLowerCase();
    final year = textValue(value['year']);
    return CinemaOriginalReference(
      imdbId: parseCinemaImdbId(value['imdb']),
      premiere: RegExp(r'^(?:19|20)\d{2}$').hasMatch(year) ? year : '',
      season: season,
      episode: episode,
      hash: RegExp(r'^[a-f0-9]{40}$').hasMatch(hash) ? hash : '',
    );
  }
}

class CinemaTitle {
  const CinemaTitle({
    required this.id,
    required this.sourceId,
    required this.title,
    this.poster = '',
    this.landscapePoster = '',
    this.description = '',
    this.category = '',
    this.categoryId = '',
    this.year = '',
    this.remarks = '',
    this.actors = '',
    this.director = '',
    this.area = '',
    this.language = '',
    this.genres = '',
    this.durationText = '',
    this.aliases = '',
    this.sourceHits,
    this.sourceUpdatedAt,
    this.releaseDateText = '',
    this.doubanId = '',
    this.sourceDoubanScore,
    this.imdbId = '',
    this.originalReference,
    this.rottenTomatoesId = '',
    this.routes = const [],
  });
  final String id;
  final String sourceId;
  final String title;
  final String poster;
  final String landscapePoster;
  final String description;
  final String category;
  final String categoryId;
  final String year;
  final String remarks;
  final String actors;
  final String director;
  final String area;
  final String language;
  final String genres;
  final String durationText;
  final String aliases;

  /// Provider-supplied metadata, not independently verified viewing or ratings.
  final int? sourceHits;
  final DateTime? sourceUpdatedAt;
  final String releaseDateText;
  final String doubanId;

  /// The source's transcription of a Douban score, never the source's own score.
  final double? sourceDoubanScore;
  final String imdbId;
  final CinemaOriginalReference? originalReference;
  String get subtitleImdbId {
    final seriesId = parseCinemaImdbId(originalReference?.imdbId);
    return seriesId.isNotEmpty ? seriesId : parseCinemaImdbId(imdbId);
  }

  final String rottenTomatoesId;
  final List<CinemaRoute> routes;
  String get key => '$sourceId::$id';
  bool get isDirectMedia => sourceId == cinemaDirectSource.id;

  /// A provider often returns fewer credits and IDs for the same item in a
  /// detail response than it did in search. Never inherit URLs, episode order
  /// or playback state, even when the provider ID matches.
  CinemaTitle withKnownIdentity(CinemaTitle? prior) {
    if (prior == null ||
        identical(this, prior) ||
        id.isEmpty ||
        prior.key != key ||
        sourceId.isEmpty ||
        title.isEmpty) {
      return this;
    }
    bool missing(String now, String old) => now.isEmpty && old.isNotEmpty;
    if (!missing(actors, prior.actors) &&
        !missing(director, prior.director) &&
        !missing(aliases, prior.aliases) &&
        !missing(imdbId, prior.imdbId) &&
        !missing(doubanId, prior.doubanId)) {
      return this;
    }
    bool conflict(String a, String b) => a.isNotEmpty && b.isNotEmpty && a != b;
    if (conflict(year, prior.year) ||
        conflict(imdbId, prior.imdbId) ||
        conflict(doubanId, prior.doubanId) ||
        conflict(rottenTomatoesId, prior.rottenTomatoesId) ||
        conflict(category, prior.category) ||
        cinemaWorkTitleKey(title, year) !=
            cinemaWorkTitleKey(prior.title, prior.year)) {
      return this;
    }
    final confirmed =
        (imdbId.isNotEmpty && imdbId == prior.imdbId) ||
        (doubanId.isNotEmpty && doubanId == prior.doubanId) ||
        (cinemaCatalogYear(year).isNotEmpty && year == prior.year);
    if (!confirmed) return this;
    return copyWith(
      actors: actors.isEmpty ? prior.actors : actors,
      director: director.isEmpty ? prior.director : director,
      aliases: aliases.isEmpty ? prior.aliases : aliases,
      imdbId: imdbId.isEmpty ? prior.imdbId : imdbId,
      doubanId: doubanId.isEmpty ? prior.doubanId : doubanId,
    );
  }

  CinemaTitle copyWith({
    String? id,
    String? sourceId,
    String? landscapePoster,
    String? poster,
    String? year,
    String? remarks,
    String? category,
    String? aliases,
    String? actors,
    String? director,
    String? durationText,
    List<CinemaRoute>? routes,
    String? doubanId,
    String? imdbId,
    CinemaOriginalReference? originalReference,
    String? rottenTomatoesId,
    double? sourceDoubanScore,
  }) => CinemaTitle(
    id: id ?? this.id,
    sourceId: sourceId ?? this.sourceId,
    title: title,
    poster: poster ?? this.poster,
    landscapePoster: landscapePoster ?? this.landscapePoster,
    description: description,
    category: category ?? this.category,
    categoryId: categoryId,
    year: year ?? this.year,
    remarks: remarks ?? this.remarks,
    actors: actors ?? this.actors,
    director: director ?? this.director,
    area: area,
    language: language,
    genres: genres,
    durationText: durationText ?? this.durationText,
    aliases: aliases ?? this.aliases,
    sourceHits: sourceHits,
    sourceUpdatedAt: sourceUpdatedAt,
    releaseDateText: releaseDateText,
    doubanId: doubanId ?? this.doubanId,
    sourceDoubanScore: sourceDoubanScore ?? this.sourceDoubanScore,
    imdbId: imdbId ?? this.imdbId,
    originalReference: originalReference ?? this.originalReference,
    rottenTomatoesId: rottenTomatoesId ?? this.rottenTomatoesId,
    routes: routes ?? this.routes,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceId': sourceId,
    'title': title,
    'poster': poster,
    'landscapePoster': landscapePoster,
    'description': description,
    'category': category,
    'categoryId': categoryId,
    'year': year,
    'remarks': remarks,
    'actors': actors,
    'director': director,
    'area': area,
    'language': language,
    'genres': genres,
    'durationText': durationText,
    'aliases': aliases,
    'sourceHits': sourceHits,
    'sourceUpdatedAt': sourceUpdatedAt?.toIso8601String(),
    'releaseDateText': releaseDateText,
    'doubanId': doubanId,
    'sourceDoubanScore': sourceDoubanScore,
    'imdbId': imdbId,
    if (originalReference != null)
      'originalReference': originalReference!.toJson(),
    'rottenTomatoesId': rottenTomatoesId,
    'routes': routes.map((route) => route.toJson()).toList(),
  };
  factory CinemaTitle.fromJson(Map<String, dynamic> json) => CinemaTitle(
    id: textValue(json['id']),
    sourceId: textValue(json['sourceId']),
    title: textValue(json['title']),
    poster: textValue(json['poster']),
    landscapePoster: textValue(json['landscapePoster']),
    description: textValue(json['description']),
    category: textValue(json['category']),
    categoryId: textValue(json['categoryId']),
    year: cinemaCatalogYear(textValue(json['year'])),
    remarks: textValue(json['remarks']),
    actors: textValue(json['actors']),
    director: textValue(json['director']),
    area: textValue(json['area']),
    language: textValue(json['language']),
    genres: textValue(json['genres']),
    durationText: textValue(json['durationText']),
    aliases: textValue(json['aliases']),
    sourceHits: parseCinemaSourceHits(json['sourceHits']),
    sourceUpdatedAt: parseCinemaSourceUpdatedAt(json['sourceUpdatedAt']),
    releaseDateText: textValue(json['releaseDateText']),
    doubanId: parseCinemaDoubanId(json['doubanId']),
    sourceDoubanScore: parseCinemaSourceDoubanScore(json['sourceDoubanScore']),
    imdbId: parseCinemaImdbId(json['imdbId']),
    originalReference: CinemaOriginalReference.fromJson(
      json['originalReference'],
    ),
    rottenTomatoesId: parseCinemaRottenTomatoesId(json['rottenTomatoesId']),
    routes: jsonMaps(json['routes']).map(CinemaRoute.fromJson).toList(),
  );
}

/// A stable copy: missing values go last and equal values retain source order.
/// This does not create a source-wide chart or compare external rating ranks.
List<CinemaTitle> sortCinemaTitles(
  Iterable<CinemaTitle> items,
  CinemaCatalogSort sort, {
  double? Function(CinemaTitle title)? scoreOf,
}) {
  double? score(CinemaTitle title) {
    final value = scoreOf == null ? title.sourceDoubanScore : scoreOf(title);
    return value != null &&
            value.isFinite &&
            value >= 0 &&
            value <= (scoreOf == null ? 10 : 100)
        ? value
        : null;
  }

  final indexed = items.indexed.toList();
  indexed.sort((a, b) {
    final comparison = switch (sort) {
      CinemaCatalogSort.latest => _compareNullableDescending(
        a.$2.sourceUpdatedAt,
        b.$2.sourceUpdatedAt,
        (a, b) => b.compareTo(a),
      ),
      CinemaCatalogSort.popular => _compareNullableDescending(
        a.$2.sourceHits,
        b.$2.sourceHits,
        (a, b) => b.compareTo(a),
      ),
      CinemaCatalogSort.rating => _compareNullableDescending(
        score(a.$2),
        score(b.$2),
        (a, b) => b.compareTo(a),
      ),
    };
    return comparison == 0 ? a.$1.compareTo(b.$1) : comparison;
  });
  return indexed.map((entry) => entry.$2).toList();
}

int _compareNullableDescending<T>(T? a, T? b, int Function(T, T) compare) {
  if (a == null) return b == null ? 0 : 1;
  if (b == null) return -1;
  return compare(a, b);
}

int? parseCinemaSourceHits(Object? value) {
  if (value is int) return value >= 0 ? value : null;
  // Do not truncate fractional counts or silently clamp large floating values.
  if (value is double) {
    return value.isFinite &&
            value >= 0 &&
            value <= 9007199254740991 &&
            value == value.roundToDouble()
        ? value.toInt()
        : null;
  }
  if (value is! String || !RegExp(r'^[0-9]+$').hasMatch(value.trim())) {
    return null;
  }
  return int.tryParse(value.trim());
}

DateTime? parseCinemaSourceUpdatedAt(Object? value) {
  final seconds = parseCinemaSourceHits(value);
  if (seconds != null) {
    // Only Unix seconds; do not interpret millisecond inputs as far-future dates.
    if (seconds > 253402300799) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }
  if (value is! String) return null;
  final text = value.trim();
  final parts = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[Tt ](\d{2}):(\d{2})(?::(\d{2})(?:[.,]\d{1,6})?)?(?: ?[zZ]| ?[+-]\d{2}(?::?\d{2})?)?)?$',
  ).firstMatch(text);
  if (parts == null) return null;
  final year = int.parse(parts[1]!);
  final month = int.parse(parts[2]!);
  final day = int.parse(parts[3]!);
  final calendarDate = DateTime.utc(year, month, day);
  if (year < 1 ||
      calendarDate.year != year ||
      calendarDate.month != month ||
      calendarDate.day != day ||
      int.parse(parts[4] ?? '0') > 23 ||
      int.parse(parts[5] ?? '0') > 59 ||
      int.parse(parts[6] ?? '0') > 59) {
    return null;
  }
  return DateTime.tryParse(text);
}

String parseCinemaDoubanId(Object? value) {
  final id = value is String || value is int ? value.toString().trim() : '';
  // Some MacCMS feeds use 1 to mean the record has no linked Douban subject.
  if (id == '1') return '';
  return RegExp(r'^[1-9][0-9]*$').hasMatch(id) ? id : '';
}

double? parseCinemaSourceDoubanScore(Object? value) {
  final score = value is num
      ? value.toDouble()
      : value is String
      ? double.tryParse(value.trim())
      : null;
  return score != null && score.isFinite && score > 0 && score <= 10
      ? score
      : null;
}

String parseCinemaImdbId(Object? value) {
  final id = value is String ? value.trim() : '';
  return RegExp(r'^tt[0-9]{7,10}$').hasMatch(id) ? id : '';
}

String parseCinemaRottenTomatoesId(Object? value) {
  final id = value is String ? value.trim() : '';
  return RegExp(
        r'^(?:m/[a-z0-9][a-z0-9_-]*|tv/[a-z0-9][a-z0-9_-]*(?:/s[0-9]{2})?)$',
      ).hasMatch(id)
      ? id
      : '';
}

class CinemaCategory {
  const CinemaCategory({
    required this.id,
    required this.name,
    this.parentId = '',
  });
  final String id;
  final String name;
  final String parentId;
}

class CinemaPage {
  const CinemaPage({
    required this.items,
    this.categories = const [],
    this.page = 1,
    this.pageCount = 1,
    this.total = 0,
  });
  final List<CinemaTitle> items;
  final List<CinemaCategory> categories;
  final int page;
  final int pageCount;
  final int total;
  bool get hasMore => page < pageCount;
}

class CinemaHistory {
  const CinemaHistory({
    required this.title,
    required this.routeIndex,
    required this.episodeIndex,
    required this.positionSeconds,
    this.durationSeconds = 0,
    this.contentAnchor,
    this.playbackPreferences,
    this.playedOriginal,
    this.variants = const [],
    required this.updatedAt,
  });
  final CinemaTitle title;
  final int routeIndex;
  final int episodeIndex;
  final int positionSeconds;
  final int durationSeconds;
  final CinemaContentAnchor? contentAnchor;
  final CinemaPlaybackPreferences? playbackPreferences;
  // Only the stream which rendered is recorded. A catalogue may have
  // original metadata even when its ordinary route was the one that played.
  final bool? playedOriginal;
  final List<CinemaTitle> variants;
  final DateTime updatedAt;
  Map<String, dynamic> toJson() => {
    'title': title.toJson(),
    if (variants.isNotEmpty)
      'variants': [
        for (final v in variants)
          {
            'sourceId': v.sourceId,
            'id': v.id,
            'title': v.title,
            'year': v.year,
            'category': v.category,
            'doubanId': v.doubanId,
            if (v.imdbId.isNotEmpty) 'imdbId': v.imdbId,
            if (v.rottenTomatoesId.isNotEmpty)
              'rottenTomatoesId': v.rottenTomatoesId,
          },
      ],
    'routeIndex': routeIndex,
    'episodeIndex': episodeIndex,
    'positionSeconds': positionSeconds,
    'durationSeconds': durationSeconds,
    if (playedOriginal != null) 'playedOriginal': playedOriginal,
    if (contentAnchor != null) 'contentAnchor': contentAnchor!.toJson(),
    if (playbackPreferences != null)
      'playbackPreferences': playbackPreferences!.toJson(),
    'updatedAt': updatedAt.toIso8601String(),
  };
  factory CinemaHistory.fromJson(
    Map<String, dynamic> json, {
    Iterable<CinemaTitle> recoveredVariants = const [],
  }) {
    final title = CinemaTitle.fromJson(
      Map<String, dynamic>.from(json['title'] as Map),
    );
    final variants = <String, CinemaTitle>{};
    if (json['variants'] case final List rows) {
      for (final row in rows.whereType<Map>().take(32)) {
        if (row['sourceId'] is String &&
            row['id'] is String &&
            row['title'] is String) {
          final variant = CinemaTitle.fromJson(Map<String, dynamic>.from(row));
          variants.putIfAbsent(variant.key, () => variant);
        }
      }
    }
    for (final variant in recoveredVariants) {
      variants.putIfAbsent(variant.key, () => variant);
    }
    variants.remove(title.key);
    return CinemaHistory(
      title: title,
      variants: variants.values.take(32).toList(),
      routeIndex: intValue(json['routeIndex']),
      episodeIndex: intValue(json['episodeIndex']),
      positionSeconds: intValue(json['positionSeconds']),
      durationSeconds: intValue(json['durationSeconds']),
      playedOriginal: json['playedOriginal'] is bool
          ? json['playedOriginal'] as bool
          : null,
      contentAnchor: CinemaContentAnchor.parse(json['contentAnchor']),
      playbackPreferences: CinemaPlaybackPreferences.parse(
        json['playbackPreferences'],
      ),
      updatedAt:
          DateTime.tryParse(textValue(json['updatedAt'])) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

Uri requireHttpUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('地址必须是完整的 HTTP 或 HTTPS URL，不能包含账号密码');
  }
  return uri;
}

String textValue(Object? value) => value?.toString() ?? '';
int intValue(Object? value, [int fallback = 0]) =>
    int.tryParse(textValue(value)) ?? fallback;
List<Map<String, dynamic>> jsonMaps(Object? value) => value is List
    ? value
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList()
    : [];
final _cinemaPlainText = RegExp(r'^[^<&\x00]*$');
final _cinemaWhitespace = RegExp(r'\s+');

String cleanCinemaText(Object? value) {
  final text = textValue(value);
  // Most provider fields and media addresses contain plain text. Keep HTML
  // sanitizing and entity decoding for fields that can exercise either.
  if (_cinemaPlainText.hasMatch(text)) {
    return text.replaceAll(_cinemaWhitespace, ' ').trim();
  }
  final fragment = html.parseFragment(
    text.replaceAll(
      RegExp(
        r'</?(p|div|br|li|h[1-6]|tr|td)(\s[^>]*)?/?>',
        caseSensitive: false,
      ),
      ' ',
    ),
  );
  for (final node in fragment.querySelectorAll('script,style')) {
    node.remove();
  }
  return (fragment.text ?? '').replaceAll(_cinemaWhitespace, ' ').trim();
}
