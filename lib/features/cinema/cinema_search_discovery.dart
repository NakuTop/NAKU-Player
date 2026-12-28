import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'cinema_models.dart';
import 'cinema_grouping.dart' show groupCinemaTitles;
import 'cinema_media_identity.dart';
import 'cinema_rating_lookup.dart' show cinemaImdbSuggestionId;
import 'cinema_douban_access.dart';
import 'cinema_public_films.dart';
import 'cinema_filters.dart' show cinemaSearchKey;
import 'cinema_seasons.dart'
    show cinemaMatchesSeasonQuery, cinemaSeasonLookupKey, cinemaSourceQuery;

String _documentedPremiere(
  Iterable<(String, int)> dates,
  String catalogueYear,
) {
  String? first, dated;
  for (final (year, precision) in dates) {
    if (!RegExp(r'^(?:18|19|20|21)\d{2}$').hasMatch(year)) continue;
    if (first == null || year.compareTo(first) < 0) first = year;
    if (precision >= 10 && (dated == null || year.compareTo(dated) < 0)) {
      dated = year;
    }
  }
  if (first != null &&
      dated != null &&
      dated == catalogueYear &&
      int.parse(dated) == int.parse(first) + 1)
    return dated;
  return first ?? '';
}

String _wikiFilmTitle(String title) => title.replaceFirst(
  RegExp(
    r' \((?:\d{4} )?(?:American |British |animated )?film\)$',
    caseSensitive: false,
  ),
  '',
);

class CinemaDiscoveryTitle {
  const CinemaDiscoveryTitle({
    required this.id,
    required this.title,
    this.originalTitle = '',
    this.imdbId = '',
    this.seriesPremiere = '',
    this.episodeCount = 0,
    this.aliases = '',
    this.year = '',
    this.poster = '',
    this.kind = 'movie',
    this.actors = '',
    this.genres = '',
    this.area = '',
    this.score,
    this.identityVerified = false,
  });
  final String id,
      imdbId,
      title,
      originalTitle,
      aliases,
      year,
      poster,
      kind,
      actors,
      genres,
      area;
  final String seriesPremiere;
  final int episodeCount;
  final double? score;

  /// Exact ID, type and year were supplied by public subject metadata, or by
  /// one unambiguous Wikidata mapping with an explicit film/TV classification.
  final bool identityVerified;
  CinemaTitle get metadata => CinemaTitle(
    id: id,
    sourceId: 'douban-discovery',
    title: title,
    aliases: {originalTitle, aliases}.where((s) => s.isNotEmpty).join(' / '),
    year: year,
    poster: poster,
    actors: actors,
    genres: genres,
    area: area,
    doubanId: parseCinemaDoubanId(id),
    imdbId: imdbId,
    sourceDoubanScore: score,
    category: kind == 'tv' ? '电视剧' : (kind == 'movie' ? '电影' : ''),
  );
  Iterable<String> get names => [
    title,
    originalTitle,
    ...cinemaTitleAliases(aliases),
  ].where((name) => name.isNotEmpty);

  bool named(String query) =>
      names.any((name) => cinemaSameSearchTitle(name, query, year));

  static CinemaDiscoveryTitle? parse(
    Map<String, dynamic> json, {
    bool verifyIdentity = false,
    bool subjectSuggestion = false,
  }) {
    final id = parseCinemaDoubanId(json['id']);
    final title = cleanCinemaText(json['title']);
    if (id.isEmpty || title.isEmpty) return null;
    final rating = json['rating'];
    final value = rating is Map ? double.tryParse('${rating['value']}') : null;
    final pic = json['pic'];
    final poster = textValue(
      json['img'] ??
          json['cover_url'] ??
          (pic is Map ? pic['normal'] ?? pic['large'] : null),
    );
    final subtitle = textValue(json['card_subtitle']).split(' / ');
    final year = textValue(json['year']).isNotEmpty
        ? textValue(json['year'])
        : (subtitle.isNotEmpty && RegExp(r'^\d{4}$').hasMatch(subtitle.first)
              ? subtitle.first
              : '');
    final subtype = textValue(json['subtype']);
    final type = textValue(json['type']);
    final episodes = intValue(
      json['episode'] ?? json['episodes_count'],
      0,
    ).clamp(0, 999);
    // On /subject_suggest, type=movie also covers TV. Explicit subject
    // subtypes take precedence over abbreviated suggestion records.
    final kind = subtype.isNotEmpty
        ? subtype
        : subjectSuggestion && (episodes > 0 || cinemaSeasonName(title) != null)
        ? 'tv'
        : type;
    return CinemaDiscoveryTitle(
      id: id,
      imdbId: parseCinemaImdbId(json['imdb_id'] ?? json['imdbId']),
      title: title,
      originalTitle: textValue(json['sub_title'] ?? json['original_title']),
      episodeCount: episodes,
      aliases: json['aka'] is List
          ? (json['aka'] as List)
                .map(textValue)
                .where((s) => s.isNotEmpty)
                .join(' / ')
          : textValue(json['aliases']),
      year: year,
      identityVerified:
          verifyIdentity &&
          RegExp(r'^(?:18|19|20|21)[0-9]{2}$').hasMatch(year) &&
          ['movie', 'tv'].contains(kind),
      poster:
          Uri.tryParse(poster)?.hasScheme == true &&
              ['http', 'https'].contains(Uri.parse(poster).scheme)
          ? poster
          : '',
      kind: ['movie', 'tv'].contains(kind) ? kind : '',
      actors: jsonMaps(
        json['actors'],
      ).map((a) => textValue(a['name'])).join(' / '),
      genres: json['genres'] is List
          ? (json['genres'] as List).map(textValue).join(' / ')
          : '',
      area: subtitle.length >= 3 ? subtitle[1] : '',
      score:
          value != null &&
              value.isFinite &&
              value > 0 &&
              value <= 10 &&
              (rating['max'] == null ||
                  double.tryParse('${rating['max']}') == 10)
          ? value
          : null,
    );
  }
}

class CinemaDiscoveryPerson {
  const CinemaDiscoveryPerson({
    required this.id,
    required this.name,
    this.originalName = '',
    this.aliases = const [],
    this.wikidataId = '',
  });
  final String id, name, originalName, wikidataId;
  final List<String> aliases;
  bool matches(String keyword) => [
    name,
    originalName,
    ...aliases,
  ].any((name) => cinemaSearchKey(name) == cinemaSearchKey(keyword));
}

class CinemaSearchDiscovery {
  const CinemaSearchDiscovery({
    this.titles = const [],
    this.people = const [],
    this.queries = const [],
    this.celebrityId = '',
    this.celebrityName = '',
    this.nextStart = 0,
    this.hasMore = false,
    this.message = '',
  });
  Iterable<String> _seasonNames(CinemaDiscoveryTitle title, int number) => [
    title.originalTitle,
    title.title,
    ...cinemaTitleAliases(title.aliases),
  ].where((name) => cinemaSeasonName(name)?.number == number);

  /// Discovery suggestions and follow-up queries stay inside the active
  /// season. Rebuild the bounded alternatives from its matching suggestions
  /// so earlier, unrelated suggestions cannot consume the entire query budget.
  CinemaSearchDiscovery forSeason(CinemaSeasonName season) {
    final scoped = titles
        .where((title) => cinemaMatchesSeasonQuery(title.metadata, season))
        .toList();
    final seen = {cinemaSeasonLookupKey(season)};
    return CinemaSearchDiscovery(
      titles: scoped,
      queries: scoped
          .expand((title) => _seasonNames(title, season.number))
          .where(
            (name) => seen.add(cinemaSeasonLookupKey(cinemaSeasonName(name)!)),
          )
          .take(2)
          .toList(),
      people: people,
      celebrityId: celebrityId,
      celebrityName: celebrityName,
      nextStart: nextStart,
      hasMore: hasMore,
      message: message,
    );
  }

  /// Retain a translated result only when the explicit provider season and
  /// the one corresponding metadata suggestion agree. The alias helps search
  /// aggregation without assigning a rating ID from an unverified suggestion.
  CinemaTitle? matchSeasonAlternative(
    CinemaTitle result,
    String alternateQuery,
    CinemaSeasonName requested,
  ) {
    if (cinemaMatchesSeasonQuery(result, requested)) return result;
    final alternate = cinemaSeasonName(alternateQuery);
    if (alternate == null ||
        alternate.number != requested.number ||
        !cinemaMatchesSeasonQuery(result, alternate)) {
      return null;
    }
    final key = cinemaSeasonLookupKey(alternate);
    final matching = titles
        .where(
          (title) =>
              title.kind == 'tv' &&
              (result.year.isNotEmpty && result.year == title.year ||
                  result.doubanId.isNotEmpty && result.doubanId == title.id) &&
              (result.doubanId.isEmpty || result.doubanId == title.id) &&
              _seasonNames(title, requested.number).any(
                (name) => cinemaSeasonLookupKey(cinemaSeasonName(name)!) == key,
              ),
        )
        .take(2)
        .length;
    if (matching != 1) return null;
    final translated = result.copyWith(
      aliases: {
        ...cinemaTitleAliases(result.aliases),
        '${requested.work} 第${requested.number}季',
      }.join(' / '),
    );
    return cinemaMatchesSeasonQuery(translated, requested) ? translated : null;
  }

  // A provider may search the synopsis, ignore the keyword, or return
  // another production with the same translated title. Only the matching
  // work can contribute rows to an exact series alias lookup.
  Iterable<CinemaTitle> matchingAlternatives(
    Iterable<CinemaTitle> rows,
    String keyword,
    String alternate,
  ) {
    final anchors = titles
        .where(
          (t) => t.named(keyword) && t.named(alternate) && t.year.isNotEmpty,
        )
        .toList();
    if (!anchors.any((t) => t.kind == 'tv')) return rows;
    return groupCinemaTitles([
          for (final title in anchors) title.metadata,
          ...rows,
        ], discoverySuggestions: true)
        .where((g) => g.variants.any((v) => v.sourceId == 'douban-discovery'))
        .expand((g) => g.variants)
        .where((v) => v.sourceId != 'douban-discovery');
  }

  final List<CinemaDiscoveryTitle> titles;
  final List<CinemaDiscoveryPerson> people;
  final List<String> queries;
  final String celebrityId, celebrityName, message;
  final int nextStart;
  final bool hasMore;
}

/// Public metadata resolves original names and cast. Media URLs still come only
/// from the user's configured sources. Failures never block ordinary search.
class CinemaSearchDiscoveryRepository {
  CinemaSearchDiscoveryRepository({Dio? dio, DateTime Function()? now})
    : _dio = dio ?? _defaultDio(),
      _now = now ?? DateTime.now;
  final Dio _dio;
  final DateTime Function() _now;
  final _cache = <String, (DateTime, CinemaSearchDiscovery)>{};
  final _workCache = <String, (DateTime, CinemaSearchDiscovery)>{};
  final _identityCache =
      <
        (String, bool, String, String, int),
        (DateTime, CinemaSearchDiscovery)
      >{};
  final _identityPending =
      <(String, bool, String, String, int), Future<CinemaSearchDiscovery>>{};
  final _people = <String, CinemaDiscoveryPerson>{};
  // Actor failures share a short cooldown by verified identity, independently
  // of punctuation-sensitive movie query caching. An explicit actor retry may
  // still call actorWorks directly.
  final _actorFailures = <String, DateTime>{};
  DateTime? _suggestRestrictedUntil;
  static const _wikidataApi = 'https://www.wikidata.org/w/api.php';

  static Dio _defaultDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 8),
        sendTimeout: const Duration(seconds: 6),
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (_) => true,
        headers: {
          'User-Agent':
              'NAKUPlayer/1.5.0 (https://github.com/NakuTop/NAKU-Player)',
        },
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.findProxy = Platform.isMacOS
            ? MacOSSystemProxy.findProxy
            : HttpClient.findProxyFromEnvironment;
        return client;
      },
    );
    return dio;
  }

  void _checkCancellation(CancelToken? token) {
    if (token?.isCancelled == true) throw token!.cancelError!;
  }

  Future<dynamic> _get(
    String url,
    Map<String, dynamic> query,
    CancelToken? cancel, {
    bool allowSubjectRedirect = true,
  }) async {
    _checkCancellation(cancel);
    final uri = Uri.parse(url);
    final response = await _dio.get<Object?>(
      url,
      queryParameters: query,
      cancelToken: cancel,
      options: Options(
        followRedirects: false,
        validateStatus: (_) => true,
        headers: {
          'Accept': 'application/json',
          if (uri.host.endsWith('douban.com'))
            'Referer':
                (uri.path.contains('/movie/') || uri.path.contains('/tv/')) &&
                    uri.pathSegments.length >= 5
                ? 'https://m.douban.com/movie/subject/${uri.pathSegments[4]}/'
                : 'https://m.douban.com/movie/',
        },
      ),
    );
    final status = response.statusCode ?? 0;
    if (allowSubjectRedirect &&
        query.isEmpty &&
        [301, 302, 307, 308].contains(status)) {
      final target = CinemaDoubanAccess.subjectRedirect(
        uri,
        response.headers.value('location'),
      );
      if (target != null) {
        return _get(target.toString(), {}, cancel, allowSubjectRedirect: false);
      }
    }
    final isSubject =
        uri.host == 'm.douban.com' &&
        RegExp(r'^/rexxar/api/v2/(?:movie|tv)/[0-9]+$').hasMatch(uri.path);
    if (isSubject) {
      CinemaDoubanAccess.noteResponse(status, response.data, now: _now());
    }
    if (status != 200) {
      final subjectRateLimited =
          isSubject && !CinemaDoubanAccess.canRequestSubject(now: _now());
      final restricted =
          status >= 300 && status < 400 ||
          [401, 403, 418, 429].contains(status) ||
          subjectRateLimited;
      throw _DiscoveryFailure(
        restricted ? '公开检索暂受限' : '检索服务暂不可用',
        restricted: restricted,
      );
    }
    _checkCancellation(cancel);
    final body = response.data;
    if (body is String && body.length > 2 * 1024 * 1024) {
      throw const FormatException('检索响应超过大小限制');
    }
    try {
      return body is String ? jsonDecode(body) : body;
    } on FormatException {
      throw const FormatException('检索服务未返回有效资料');
    }
  }

  Future<CinemaSearchDiscovery> search(
    String keyword, {
    CancelToken? cancelToken,
  }) async {
    _checkCancellation(cancelToken);
    final input = keyword.trim();
    if (input.isEmpty) return const CinemaSearchDiscovery();
    if (input.length > 120) throw const FormatException('检索关键词过长');
    // Actor aliases normalize punctuation through person.matches below. Keep
    // punctuation in query cache keys: distinct movie names must not alias.
    final key = input.toLowerCase();
    final cached = _cache[key];
    if (cached != null) {
      final ttl = cached.$2.message.contains('暂受限')
          ? const Duration(minutes: 5)
          : cached.$2.message.contains('暂时无法') ||
                (cached.$2.titles.isEmpty && cached.$2.people.isEmpty)
          ? const Duration(seconds: 30)
          : const Duration(minutes: 15);
      if (_now().difference(cached.$1) < ttl) return cached.$2;
    }
    final knownPeople = _people.values.where((p) => p.matches(input)).toList();
    if (knownPeople.length == 1) {
      final result = await _finish(input, const [], knownPeople, cancelToken);
      _checkCancellation(cancelToken);
      return _remember(key, result);
    }
    final titles = <CinemaDiscoveryTitle>[];
    final people = <CinemaDiscoveryPerson>[];
    var useFallback = _suggestRestrictedUntil?.isAfter(_now()) == true;
    if (!useFallback) {
      try {
        final raw = await _get('https://movie.douban.com/j/subject_suggest', {
          'q': input,
        }, cancelToken);
        if (raw is! List) throw const FormatException('作品检索暂时不可用');
        for (final item in jsonMaps(raw)) {
          if (item['type'] == 'movie' || item['type'] == 'tv') {
            final title = CinemaDiscoveryTitle.parse(
              item,
              subjectSuggestion: true,
            );
            if (title != null) titles.add(title);
          } else if (item['type'] == 'celebrity' &&
              RegExp(r'^[1-9][0-9]*$').hasMatch(textValue(item['id']))) {
            people.add(
              CinemaDiscoveryPerson(
                id: textValue(item['id']),
                name: textValue(item['title']),
                originalName: textValue(item['sub_title']),
              ),
            );
          }
        }
        // A successful but empty suggestion list is common for older works.
        // The public search catalogue identifies TV subjects separately.
        if (people.isEmpty &&
            cinemaSeasonName(input) == null &&
            (raw.isEmpty ||
                jsonMaps(raw).any((r) => r.containsKey('episode'))) &&
            !titles.any((t) => t.kind == 'tv' && t.named(input))) {
          final matches = await _seriesSubjects(input, cancelToken);
          final ids = matches.map((t) => t.id).toSet();
          titles.removeWhere((t) => ids.contains(t.id));
          titles.addAll(matches);
        }
        useFallback = titles.isEmpty && people.isEmpty;
      } catch (error) {
        if (error is DioException && CancelToken.isCancel(error)) rethrow;
        if (error is _DiscoveryFailure && error.restricted) {
          _suggestRestrictedUntil = _now().add(const Duration(minutes: 5));
        }
        useFallback = true;
      }
    }
    if (useFallback) {
      final fallback = await _wikidataSearch(input, cancelToken);
      titles.addAll(fallback.$1);
      people.addAll(fallback.$2);
    }
    final result = await _finish(input, titles, people, cancelToken);
    _checkCancellation(cancelToken);
    return _remember(key, result);
  }

  Future<List<CinemaDiscoveryTitle>> _seriesSubjects(
    String query,
    CancelToken? cancel,
  ) async {
    try {
      final response = await _get('https://m.douban.com/rexxar/api/v2/search', {
        'q': query,
        'type': 'movie',
        'count': 5,
      }, cancel).timeout(const Duration(milliseconds: 2500));
      if (response is! Map ||
          response['subjects'] is! Map ||
          textValue(response['banned']).isNotEmpty) {
        return [];
      }
      final subjects = <CinemaDiscoveryTitle>[];
      for (final row in jsonMaps(response['subjects']['items'])) {
        final target = row['target'];
        if (row['target_type'] != 'tv' || target is! Map) continue;
        final year = textValue(target['year']);
        if (!RegExp(r'^(?:18|19|20|21)\d{2}$').hasMatch(year)) continue;
        final subtitle = textValue(target['card_subtitle']);
        final title = CinemaDiscoveryTitle.parse({
          ...Map<String, dynamic>.from(target),
          'type': 'tv',
          if (subtitle.isNotEmpty && !subtitle.startsWith(year))
            'card_subtitle': '$year / $subtitle',
        });
        if (title != null &&
            title.kind == 'tv' &&
            RegExp(r'^[1-9]\d{1,11}$').hasMatch(title.id)) {
          subjects.add(title);
        }
      }
      final exact = subjects.where((t) => t.named(query)).toList();
      if (exact.isNotEmpty || subjects.isEmpty) return exact;
      // A regional name can match a subject without being its display name.
      // Require that alias in the actual subject, never trust a fuzzy hit.
      final candidates = await _hydrate(
        subjects.take(2).toList(),
        cancel,
        exactSeries: true,
      ).timeout(const Duration(milliseconds: 2200), onTimeout: () => []);
      return candidates
          .where((t) => t.identityVerified && t.named(query))
          .toList();
    } on Exception {
      _checkCancellation(cancel);
      return [];
    }
  }

  /// Only an interactive catalogue search expands exact TV suggestions.
  /// Speculative rating lookups continue to use the lightweight search above.
  Future<CinemaSearchDiscovery> searchCatalog(
    String keyword, {
    CancelToken? cancelToken,
    void Function(CinemaSearchDiscovery)? onPreview,
  }) async {
    _checkCancellation(cancelToken);
    final query = keyword.trim();
    if (query.isEmpty || cinemaSeasonName(query) != null) {
      return search(query, cancelToken: cancelToken);
    }
    final chart = <String, CinemaDiscoveryTitle>{};
    for (final row in CinemaDoubanAccess.recentSeries(now: _now())) {
      final title = CinemaDiscoveryTitle.parse(row);
      if (title != null && title.named(query)) chart[title.id] = title;
    }
    if (chart.isNotEmpty) {
      onPreview?.call(CinemaSearchDiscovery(titles: chart.values.toList()));
    }
    CinemaSearchDiscovery result;
    try {
      result = await search(query, cancelToken: cancelToken);
    } on Exception {
      _checkCancellation(cancelToken);
      if (chart.isEmpty) rethrow;
      result = const CinemaSearchDiscovery();
    }
    if (result.celebrityId.isNotEmpty) return result;
    final titles = {for (final t in result.titles) t.id: t};
    for (final entry in chart.entries) {
      final current = titles[entry.key];
      if (current == null ||
          !current.identityVerified &&
              (current.year.isEmpty || current.year == entry.value.year)) {
        titles[entry.key] = entry.value;
      }
    }
    final exact = titles.values
        .where(
          (t) =>
              t.kind == 'tv' &&
              t.named(query) &&
              RegExp(r'^\d{4}$').hasMatch(t.year),
        )
        .toList();
    if (exact.isEmpty) return result;
    CinemaSearchDiscovery build() {
      final seen = {cinemaSearchKey(query)};
      final queries = <String>[
        for (final item in exact)
          for (final name in titles[item.id]!.names)
            if (name.length >= 2 &&
                name.length <= 100 &&
                seen.add(cinemaSearchKey(name)))
              name,
      ].take(3).toList();
      return CinemaSearchDiscovery(
        titles: titles.values.toList(),
        queries: queries,
        people: result.people,
        message: result.message,
      );
    }

    final pending = exact
        .where(
          (t) =>
              !t.identityVerified && RegExp(r'^[1-9]\d{1,11}$').hasMatch(t.id),
        )
        .take(2)
        .toList();
    if (pending.isEmpty || !CinemaDoubanAccess.canRequestSubject(now: _now())) {
      return build();
    }
    onPreview?.call(build());
    final details = await _hydrate(
      pending,
      cancelToken,
      exactSeries: true,
    ).timeout(const Duration(milliseconds: 2200), onTimeout: () => pending);
    _checkCancellation(cancelToken);
    for (final title in details) {
      if (title.identityVerified) titles[title.id] = title;
    }
    final enriched = build();
    if (details.any((t) => t.identityVerified)) {
      _remember(query.toLowerCase(), enriched);
    }
    return enriched;
  }

  /// Identity lookups verify suggestion records against public subject metadata.
  /// Unverified suggestions remain suggestions; a restricted subject endpoint
  /// may use the existing explicit Wikidata identity crosswalk instead.
  Future<CinemaSearchDiscovery> searchForIdentity(String keyword) =>
      _identities(keyword, false);

  /// A release name can use a verified work even without a Douban crosswalk.
  /// These records are private to original matching, never used for ratings.
  Future<List<CinemaDiscoveryTitle>> originalNames(
    String keyword, {
    CinemaTitle? subject,
  }) async => (await _identities(keyword, true, subject: subject)).titles;

  Future<CinemaSearchDiscovery> _identities(
    String keyword,
    bool originalNames, {
    CinemaTitle? subject,
  }) async {
    final subjectId = parseCinemaDoubanId(subject?.doubanId);
    final year = subject?.year ?? '';
    final key = (
      keyword.trim().toLowerCase(),
      originalNames,
      subjectId,
      year,
      originalNames ? MacOSSystemProxy.revision : 0,
    );
    final cached = _identityCache[key];
    if (cached != null) {
      final age = _now().difference(cached.$1);
      final ttl = cached.$2.titles.any((t) => t.identityVerified)
          ? const Duration(minutes: 15)
          : const Duration(seconds: 30);
      if (!age.isNegative && age < ttl) return cached.$2;
    }
    return _identityPending.putIfAbsent(
      key,
      () =>
          (originalNames
                  ? _searchOriginalNames(keyword, subjectId, year)
                  : _searchVerifiedIdentity(keyword))
              .then((result) {
                _identityCache.remove(key);
                _identityCache[key] = (_now(), result);
                while (_identityCache.length > 40) {
                  _identityCache.remove(_identityCache.keys.first);
                }
                return result;
              })
              .whenComplete(() {
                _identityPending.remove(key);
              }),
    );
  }

  Future<CinemaSearchDiscovery> _searchOriginalNames(
    String keyword,
    String subjectId,
    String year,
  ) {
    if (subjectId.isEmpty || cinemaSeasonName(keyword) != null) {
      return _searchOriginalNamesByName(keyword, subjectId, year);
    }
    final film = cinemaPublicFilms[subjectId];
    if (film != null &&
        film.$3.any((name) => cinemaSameSearchTitle(name, keyword, film.$2))) {
      return Future.value(
        CinemaSearchDiscovery(
          titles: [
            CinemaDiscoveryTitle(
              id: subjectId,
              imdbId: film.$1,
              title: keyword,
              year: film.$2,
              originalTitle: film.$3.firstWhere(
                (n) => RegExp(r'[A-Za-z]').hasMatch(n),
                orElse: () => film.$3.first,
              ),
              aliases: film.$3.join(' / '),
              identityVerified: true,
            ),
          ],
        ),
      );
    }
    final direct = _hydrate(
      [CinemaDiscoveryTitle(id: subjectId, title: keyword)],
      null,
      limit: 1,
    );
    final byName = _searchOriginalNamesByName(keyword, subjectId, year, direct);
    // Race exact-ID providers. A fast title-only answer is still useful but
    // must not suppress an outstanding independent IMDb crosswalk.
    final crosswalk = _filmCrosswalk(subjectId, keyword, year);
    return Future.any([
      crosswalk.then(
        (candidate) => candidate == null
            ? byName
            : Future.value(CinemaSearchDiscovery(titles: [candidate])),
      ),
      byName.then((found) async {
        if (found.titles.any((c) => c.identityVerified && c.imdbId.isNotEmpty))
          return found;
        final candidate = await crosswalk;
        return candidate == null
            ? found
            : CinemaSearchDiscovery(titles: [candidate, ...found.titles]);
      }),
      direct.then((titles) async {
        final movie = titles.singleOrNull;
        if (movie != null &&
            movie.identityVerified &&
            movie.kind == 'movie' &&
            movie.id == subjectId &&
            (year.isEmpty ||
                year == movie.year ||
                [
                  movie.title,
                  movie.originalTitle,
                  ...cinemaTitleAliases(movie.aliases),
                ].any((n) => cinemaSameSearchTitle(n, keyword, movie.year))) &&
            movie.imdbId.isNotEmpty) {
          return CinemaSearchDiscovery(titles: titles);
        }
        final immediate = await crosswalk;
        return immediate != null
            ? CinemaSearchDiscovery(titles: [immediate])
            : byName;
      }),
    ]);
  }

  Future<CinemaDiscoveryTitle?> _filmCrosswalk(
    String subjectId,
    String name,
    String catalogueYear,
  ) async {
    if (!RegExp(r'^[1-9][0-9]{3,11}$').hasMatch(subjectId)) return null;
    try {
      final data = await _get('https://query.wikidata.org/sparql', {
        'query':
            '''SELECT DISTINCT ?work ?imdb ?date ?precision ?en ?zh ?regional ?articleTitle ?original WHERE {
          ?work wdt:P4529 "$subjectId"; wdt:P345 ?imdb; p:P577 ?publication; wdt:P31/wdt:P279* wd:Q11424 .
          ?publication a wikibase:BestRank; psv:P577 ?value .
          ?value wikibase:timeValue ?date; wikibase:timePrecision ?precision .
          OPTIONAL { ?work rdfs:label ?regional FILTER(LANG(?regional)="zh-cn") }
          OPTIONAL { ?article schema:about ?work; schema:isPartOf <https://en.wikipedia.org/>; schema:name ?articleTitle }
          OPTIONAL { ?work rdfs:label ?en FILTER(LANG(?en)="en") }
          OPTIONAL { ?work rdfs:label ?zh FILTER(LANG(?zh)="zh-hans" || LANG(?zh)="zh") }
          OPTIONAL { ?work wdt:P1476 ?original }
        } LIMIT 100''',
        'format': 'json',
      }, null).timeout(const Duration(seconds: 6));
      if (data is! Map || data['results'] is! Map) return null;
      final rows = jsonMaps(data['results']['bindings']);
      String value(Map row, String key) =>
          row[key] is Map ? textValue(row[key]['value']) : '';
      final entities = rows.map((r) => value(r, 'work')).toSet();
      final ids = rows.map((r) => parseCinemaImdbId(value(r, 'imdb'))).toSet();
      if (entities.length != 1 || ids.length != 1 || ids.single.isEmpty)
        return null;
      final year = _documentedPremiere(
        rows.map((r) {
          final date = value(r, 'date');
          return (
            RegExp(r'^\+?(\d{4})-').firstMatch(date)?.group(1) ?? '',
            int.tryParse(value(r, 'precision')) ?? 9,
          );
        }),
        catalogueYear,
      );
      if (year.isEmpty) return null;
      final titles = {
        for (final lang in ['articleTitle', 'en', 'original', 'regional', 'zh'])
          for (final r in rows)
            if (value(r, lang).isNotEmpty)
              lang == 'articleTitle'
                  ? _wikiFilmTitle(value(r, lang))
                  : value(r, lang),
      };
      if (!titles.any((alias) => cinemaSameSearchTitle(alias, name, year)))
        return null;
      return CinemaDiscoveryTitle(
        id: subjectId,
        imdbId: ids.single,
        title: name,
        year: year,
        originalTitle: titles.first,
        aliases: titles.join(' / '),
        identityVerified: true,
      );
    } on Exception {
      return null;
    }
  }

  Future<CinemaSearchDiscovery> _searchOriginalNamesByName(
    String keyword,
    String subjectId,
    String year, [
    Future<List<CinemaDiscoveryTitle>>? direct,
  ]) async {
    final season = cinemaSeasonName(keyword);
    if (season != null) {
      try {
        final matches = (await _wikidataSearch(
          season.work,
          null,
          originalNames: true,
          releaseYear: year,
          requestedSeason: season,
        )).$1;
        if (matches.length == 1) return CinemaSearchDiscovery(titles: matches);
      } on Exception {
        // A season can also have its own catalogue entry.
      }
    }
    List<CinemaDiscoveryTitle> publicNames = const [];
    Exception? publicError;
    try {
      publicNames = (await _wikidataSearch(
        cinemaSourceQuery(keyword),
        null,
        originalNames: true,
        releaseYear: year,
        exactSubject: subjectId,
      )).$1;
    } on Exception catch (error) {
      publicError = error;
    }
    bool hasReleaseName(CinemaDiscoveryTitle title) {
      final names = [
        title.title,
        title.originalTitle,
        ...cinemaTitleAliases(title.aliases),
      ];
      return title.identityVerified &&
          (subjectId.isEmpty ||
              title.id == subjectId ||
              title.id.startsWith('wikidata:') &&
                  title.year == year &&
                  title.imdbId.isNotEmpty) &&
          (year.isEmpty || title.year == year || title.id == subjectId) &&
          names.any(
            (name) => cinemaSameSearchTitle(name, keyword, title.year),
          ) &&
          names.any((name) => RegExp(r'[a-zA-Z]').hasMatch(name));
    }

    if (publicNames.any(hasReleaseName)) {
      return CinemaSearchDiscovery(titles: publicNames);
    }
    if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(year)) {
      // Short names often rank myths, people or older adaptations first in
      // label search. Search the year as well, then verify each entity again.
      try {
        final more = (await _wikidataSearch(
          cinemaSourceQuery(keyword),
          null,
          originalNames: true,
          releaseYear: year,
          searchByYear: true,
        )).$1;
        final combined = {
          for (final t in [...publicNames, ...more]) t.id: t,
        };
        publicNames = combined.values.toList();
        if (publicNames.any(hasReleaseName)) {
          return CinemaSearchDiscovery(titles: publicNames);
        }
      } on Exception catch (error) {
        publicError ??= error;
      }
    }
    if (subjectId.isNotEmpty) {
      final known =
          await (direct ??
              _hydrate(
                [CinemaDiscoveryTitle(id: subjectId, title: keyword)],
                null,
                limit: 1,
              ));
      if (known.any(hasReleaseName)) {
        return CinemaSearchDiscovery(titles: known);
      }
    }
    try {
      final listed = await searchForIdentity(keyword);
      final byId = {for (final title in publicNames) title.id: title};
      for (final title in listed.titles) {
        if (title.identityVerified || !byId.containsKey(title.id)) {
          byId[title.id] = title;
        }
      }
      if (byId.isEmpty && publicError != null) throw publicError;
      return CinemaSearchDiscovery(titles: byId.values.toList());
    } on Exception {
      if (publicNames.isEmpty) rethrow;
      return CinemaSearchDiscovery(titles: publicNames);
    }
  }

  Future<CinemaSearchDiscovery> _searchVerifiedIdentity(String keyword) async {
    final result = await search(keyword);
    final updates = await _hydrate(
      result.titles.where((title) => !title.identityVerified).toList(),
      null,
      limit: 2,
    );
    final byId = {for (final title in updates) title.id: title};
    final hydrated = [
      for (final title in result.titles) byId[title.id] ?? title,
    ];
    if (hydrated.any((title) => title.identityVerified)) {
      return CinemaSearchDiscovery(titles: hydrated);
    }
    final fallback = await _wikidataSearch(keyword, null);
    final byID = {for (final title in hydrated) title.id: title};
    for (final title in fallback.$1) {
      if (title.identityVerified || !byID.containsKey(title.id)) {
        byID[title.id] = title;
      }
    }
    return CinemaSearchDiscovery(titles: byID.values.toList());
  }

  CinemaSearchDiscovery _remember(String key, CinemaSearchDiscovery result) {
    _cache.remove(key);
    _cache[key] = (_now(), result);
    while (_cache.length > 40) {
      _cache.remove(_cache.keys.first);
    }
    return result;
  }

  Future<CinemaSearchDiscovery> _finish(
    String keyword,
    List<CinemaDiscoveryTitle> titles,
    List<CinemaDiscoveryPerson> candidates,
    CancelToken? cancel,
  ) async {
    final people = {
      for (final person in candidates) person.id: person,
    }.values.toList();
    for (final person in people) {
      _people[person.id] = person;
    }
    while (_people.length > 80) {
      _people.remove(_people.keys.first);
    }
    final exact = people.where((person) => person.matches(keyword)).toList();
    final queries = {
      for (final t in titles)
        for (final name in [
          t.title,
          t.originalTitle,
          ...cinemaTitleAliases(t.aliases),
        ])
          if (name.isNotEmpty &&
              name.toLowerCase() != keyword.toLowerCase() &&
              (name == t.title ||
                  cinemaSearchKey(name) != cinemaSearchKey(keyword)))
            name,
    }.take(2).toList();
    // A partial or ambiguous name must not silently select the first person.
    if (exact.length != 1) {
      return CinemaSearchDiscovery(
        titles: titles,
        queries: queries,
        people: people,
        message: people.isEmpty
            ? _subjectRestrictionMessage
            : '找到多个或不完全匹配的演员，请选择对应人名。',
      );
    }
    final person = exact.single;
    CinemaSearchDiscovery unavailable() => CinemaSearchDiscovery(
      titles: titles,
      queries: queries,
      people: people,
      message: '演员已找到，但作品暂时无法读取；可选择演员重试。',
    );
    final failedAt = _actorFailures[person.id];
    if (failedAt != null &&
        _now().difference(failedAt) < const Duration(seconds: 30)) {
      return unavailable();
    }
    _actorFailures.remove(person.id);
    try {
      final works = await actorWorks(
        person.id,
        person.name,
        cancelToken: cancel,
      );
      _actorFailures.remove(person.id);
      final seen = <String>{};
      return CinemaSearchDiscovery(
        titles: [
          ...titles,
          ...works.titles,
        ].where((title) => seen.add(title.id)).toList(),
        people: people,
        queries: queries,
        celebrityId: works.celebrityId,
        celebrityName: works.celebrityName,
        nextStart: works.nextStart,
        hasMore: works.hasMore,
        message: works.message,
      );
    } catch (error) {
      if (error is DioException && CancelToken.isCancel(error)) rethrow;
      _actorFailures[person.id] = _now();
      while (_actorFailures.length > 80) {
        _actorFailures.remove(_actorFailures.keys.first);
      }
      return unavailable();
    }
  }

  Future<(List<CinemaDiscoveryTitle>, List<CinemaDiscoveryPerson>)>
  _wikidataSearch(
    String keyword,
    CancelToken? cancel, {
    bool originalNames = false,
    String releaseYear = '',
    bool searchByYear = false,
    String exactSubject = '',
    CinemaSeasonName? requestedSeason,
  }) async {
    final propertySearch = RegExp(r'^[1-9][0-9]{2,14}$').hasMatch(exactSubject);
    final result = await _get(
      _wikidataApi,
      searchByYear || propertySearch
          ? {
              'action': 'query',
              'list': 'search',
              'srsearch': propertySearch
                  ? 'haswbstatement:P4529=$exactSubject'
                  : '$keyword $releaseYear',
              'srlimit': 5,
              'srprop': '',
              'format': 'json',
            }
          : {
              'action': 'wbsearchentities',
              'search': keyword,
              'language': RegExp(r'[\u4e00-\u9fff]').hasMatch(keyword)
                  ? 'zh'
                  : 'en',
              'uselang': 'zh',
              'format': 'json',
              'limit': 5,
            },
      cancel,
    );
    final dataRows = result is! Map
        ? null
        : searchByYear || propertySearch
        ? (result['query'] is Map ? result['query']['search'] : null)
        : result['search'];
    if (dataRows is! List) {
      throw const FormatException('公开资料检索暂时不可用');
    }
    final ids = jsonMaps(dataRows)
        .map(
          (r) => textValue(r[searchByYear || propertySearch ? 'title' : 'id']),
        )
        .where((id) => RegExp(r'^Q[1-9][0-9]*$').hasMatch(id))
        .take(5)
        .toList();
    if (ids.isEmpty) {
      return (<CinemaDiscoveryTitle>[], <CinemaDiscoveryPerson>[]);
    }
    final data = await _get(_wikidataApi, {
      'action': 'wbgetentities',
      'ids': ids.join('|'),
      'props': originalNames
          ? 'labels|aliases|claims|sitelinks'
          : 'labels|aliases|claims',
      if (originalNames) 'sitefilter': 'enwiki|zhwiki',
      'languages': originalNames
          ? 'zh-hans|zh-cn|zh|en|mul|it|fr|de|es|ja|ko'
          : 'zh-hans|zh-cn|zh|en|mul',
      'format': 'json',
    }, cancel);
    if (data is! Map || data['entities'] is! Map) {
      throw const FormatException('公开资料详情暂时不可用');
    }
    if (requestedSeason != null) {
      return (
        await _seriesSeasons(
          data['entities'] as Map,
          requestedSeason,
          releaseYear,
          cancel,
        ),
        <CinemaDiscoveryPerson>[],
      );
    }
    final titles = <CinemaDiscoveryTitle>[];
    final people = <CinemaDiscoveryPerson>[];
    for (final id in ids) {
      final entity = data['entities'][id];
      if (entity is! Map) continue;
      final labels = entity['labels'] is Map
          ? entity['labels'] as Map
          : const {};
      String label(String language) =>
          labels[language] is Map ? textValue(labels[language]['value']) : '';
      final officialTitles = _claims(entity, 'P1476')
          .whereType<Map>()
          .map((claim) => textValue(claim['text']))
          .where((name) => name.isNotEmpty)
          .toList();
      final aliases = <String>{
        for (final value in labels.values.whereType<Map>())
          textValue(value['value']),
        ...officialTitles,
        if (entity['sitelinks'] is Map)
          for (final site
              in (entity['sitelinks'] as Map).values.whereType<Map>())
            _wikiFilmTitle(textValue(site['title'])),
      };
      if (entity['aliases'] is Map) {
        for (final list in (entity['aliases'] as Map).values) {
          aliases.addAll(
            jsonMaps(list).map((alias) => textValue(alias['value'])),
          );
        }
      }
      aliases.remove('');
      final name = [
        label('zh-hans'),
        label('zh-cn'),
        label('zh'),
        label('en'),
        label('mul'),
        ...officialTitles,
      ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
      final instances = _claims(
        entity,
        'P31',
      ).whereType<Map>().map((value) => textValue(value['id'])).toSet();
      final personIds = _claims(entity, 'P5284')
          .map(textValue)
          .where((v) => RegExp(r'^[1-9][0-9]*$').hasMatch(v))
          .toSet();
      if (instances.contains('Q5') && name.isNotEmpty) {
        people.add(
          CinemaDiscoveryPerson(
            id: personIds.length == 1 ? personIds.single : 'wikidata:$id',
            name: label('zh').isNotEmpty ? label('zh') : name,
            originalName: label('en'),
            aliases: aliases.toList(),
            wikidataId: id,
          ),
        );
        continue;
      }
      final subjectIds = _claims(
        entity,
        'P4529',
      ).map(parseCinemaDoubanId).where((s) => s.isNotEmpty).toSet();
      // Conflicting mappings must never assign the first subject's rating.
      if (name.isEmpty ||
          subjectIds.length > 1 ||
          (propertySearch && !subjectIds.contains(exactSubject)) ||
          (subjectIds.isEmpty && !originalNames)) {
        continue;
      }
      final subjectId = subjectIds.singleOrNull ?? 'wikidata:$id';
      final kind = _kindFromInstances(instances);
      // Episode queries need the series ID. A season's own IMDb entry is a
      // different identity even when both entries share the same show name.
      final imdbIds = _claims(
        entity,
        'P345',
      ).map(parseCinemaImdbId).where((id) => id.isNotEmpty).toSet();
      final observations =
          [
            ..._claims(entity, 'P577'),
            if (kind == 'tv') ..._claims(entity, 'P580'),
          ].whereType<Map>().map(
            (d) => (
              RegExp(
                    r'^\+?(\d{4})-',
                  ).firstMatch(textValue(d['time']))?.group(1) ??
                  '',
              int.tryParse('${d['precision']}') ?? 9,
            ),
          );
      final premiere = _documentedPremiere(
        observations,
        kind == 'movie' ? releaseYear : '',
      );
      final dates = [
        if (premiere.isNotEmpty) premiere,
        for (final (year, _) in observations)
          if (year.isNotEmpty && year != premiere) year,
      ];
      final workImdb = kind.isNotEmpty && !instances.contains('Q3464665')
          ? imdbIds.singleOrNull ?? ''
          : '';
      if (originalNames &&
          dates.isEmpty &&
          workImdb.isNotEmpty &&
          RegExp(r'^(?:19|20)\d{2}$').hasMatch(releaseYear) &&
          aliases.any((a) => cinemaSameSearchTitle(a, keyword, releaseYear))) {
        final english = label('en');
        if (english.isNotEmpty && english.length <= 150) {
          try {
            final suggestion = await _get(
              Uri.https(
                'v3.sg.media-imdb.com',
                '/suggestion/x/$english.json',
              ).toString(),
              {},
              cancel,
            );
            if (suggestion is Map<String, dynamic> &&
                cinemaImdbSuggestionId(
                      suggestion,
                      names: aliases,
                      year: releaseYear,
                      kind: kind,
                    ) ==
                    workImdb) {
              dates.add(releaseYear);
            }
          } on Exception {
            _checkCancellation(cancel);
          }
        }
      }
      if (subjectIds.isEmpty && (dates.isEmpty || kind.isEmpty)) continue;
      titles.add(
        CinemaDiscoveryTitle(
          id: subjectId,
          imdbId: workImdb,
          title: name,
          originalTitle: [
            label('en'),
            ...officialTitles,
            label('mul'),
          ].firstWhere((n) => n.isNotEmpty, orElse: () => ''),
          aliases: aliases.join(' / '),
          year: dates.firstOrNull ?? '',
          kind: kind,
          identityVerified: dates.isNotEmpty && kind.isNotEmpty,
        ),
      );
    }
    return (
      originalNames ? titles : await _hydrate(titles, cancel, limit: 2),
      people,
    );
  }

  Future<List<CinemaDiscoveryTitle>> _seriesSeasons(
    Map entities,
    CinemaSeasonName season,
    String year,
    CancelToken? cancel,
  ) async {
    Set<String> names(Map entity) => {
      for (final row
          in (entity['labels'] as Map? ?? {}).values.whereType<Map>())
        textValue(row['value']),
      for (final rows in (entity['aliases'] as Map? ?? {}).values)
        for (final row in jsonMaps(rows)) textValue(row['value']),
    }..remove('');
    String date(Map entity) {
      final dates =
          [..._claims(entity, 'P580'), ..._claims(entity, 'P577')]
              .whereType<Map>()
              .map(
                (r) => RegExp(
                  r'^\+?(\d{4})-',
                ).firstMatch(textValue(r['time']))?[1],
              )
              .nonNulls
              .toList()
            ..sort();
      return dates.firstOrNull ?? '';
    }

    Set<String> linked(Map e, String property) => _claims(
      e,
      property,
    ).whereType<Map>().map((v) => textValue(v['id'])).toSet();
    final roots = entities.values.whereType<Map>().where(
      (e) =>
          linked(e, 'P31').any({'Q5398426', 'Q1259759', 'Q581714'}.contains) &&
          names(e).any((n) => cinemaSameSearchTitle(n, season.work, year)) &&
          (year.isEmpty || date(e).isEmpty || date(e).compareTo(year) <= 0),
    );
    final results = <CinemaDiscoveryTitle>[];
    for (final root in roots) {
      final imdb = _claims(
        root,
        'P345',
      ).map(parseCinemaImdbId).where((s) => s.isNotEmpty).toSet().singleOrNull;
      if (imdb == null) continue;
      final parts = jsonMaps(root['claims']?['P527'])
          .where(
            (r) =>
                r['rank'] != 'deprecated' &&
                jsonMaps(r['qualifiers']?['P1545']).any(
                  (q) =>
                      int.tryParse(textValue(q['datavalue']?['value'])) ==
                      season.number,
                ),
          )
          .map((r) => textValue(r['mainsnak']?['datavalue']?['value']?['id']))
          .where((id) => RegExp(r'^Q[1-9]\d*$').hasMatch(id))
          .toSet();
      if (parts.length > 1) continue;
      final premiere = date(root);
      var release = premiere, count = 0;
      String id = 'wikidata:${root['id']}';
      if (parts.isNotEmpty) {
        final info = await _get(_wikidataApi, {
          'action': 'wbgetentities',
          'ids': parts.single,
          'props': 'claims',
          'format': 'json',
        }, cancel);
        final child = info is Map && info['entities'] is Map
            ? info['entities'][parts.single]
            : null;
        if (child is! Map ||
            !linked(child, 'P31').contains('Q3464665') ||
            !{
              ...linked(child, 'P179'),
              ...linked(child, 'P361'),
            }.contains(root['id'])) {
          continue;
        }
        release = date(child);
        id =
            _claims(child, 'P4529')
                .map(parseCinemaDoubanId)
                .where((v) => v.isNotEmpty)
                .toSet()
                .singleOrNull ??
            'wikidata:${parts.single}';
        count =
            int.tryParse(
              textValue(
                _claims(child, 'P1113').whereType<Map>().firstOrNull?['amount'],
              ),
            ) ??
            0;
        if (count == 0) {
          final positions = jsonMaps(child['claims']?['P527'])
              .where((r) => r['rank'] != 'deprecated')
              .expand((r) => jsonMaps(r['qualifiers']?['P1545']))
              .map((q) => int.tryParse(textValue(q['datavalue']?['value'])))
              .nonNulls
              .toSet();
          if (positions.isNotEmpty &&
              positions.length <= 999 &&
              List.generate(
                positions.length,
                (i) => i + 1,
              ).every(positions.contains)) {
            count = positions.length;
          }
        }
      } else if (season.number != 1 || year.isEmpty || year != premiere) {
        continue;
      }
      if (release.isEmpty || year.isNotEmpty && release != year) continue;
      final english = textValue(root['labels']?['en']?['value']);
      if (english.isEmpty) continue;
      results.add(
        CinemaDiscoveryTitle(
          id: id,
          imdbId: imdb,
          kind: 'tv',
          identityVerified: true,
          title: '${season.work} 第${season.number}季',
          originalTitle: '$english Season ${season.number}',
          aliases: names(root).join(' / '),
          year: release,
          seriesPremiere: premiere,
          episodeCount: count.clamp(0, 999),
        ),
      );
    }
    return results;
  }

  static String _kindFromInstances(Iterable<String> instances) {
    final ids = instances.toSet();
    final movie = ids.contains('Q11424');
    final tv = ids.any(
      {'Q5398426', 'Q15416', 'Q3464665', 'Q1259759', 'Q581714'}.contains,
    );
    return movie == tv ? '' : (tv ? 'tv' : 'movie');
  }

  static List<dynamic> _claims(Map entity, String property) {
    final claims = entity['claims'];
    if (claims is! Map) return const [];
    return jsonMaps(claims[property])
        .where((entry) => entry['rank'] != 'deprecated')
        .map((entry) => entry['mainsnak'])
        .whereType<Map>()
        .map((snak) => snak['datavalue'])
        .whereType<Map>()
        .map((value) => value['value'])
        .where((value) => value != null)
        .toList();
  }

  String get _subjectRestrictionMessage =>
      !CinemaDoubanAccess.canRequestSubject(now: _now())
      ? '豆瓣详情暂受限，已保留公开名称资料；评分将在稍后重试。'
      : '';

  Future<List<CinemaDiscoveryTitle>> _hydrate(
    List<CinemaDiscoveryTitle> titles,
    CancelToken? cancel, {
    int limit = 12,
    bool exactSeries = false,
  }) async {
    final output = List<CinemaDiscoveryTitle>.of(titles);
    var next = 0;
    Future<void> worker() async {
      while (next < output.length && next < limit) {
        _checkCancellation(cancel);
        if (!CinemaDoubanAccess.canRequestSubject(now: _now())) break;
        final index = next++, original = output[index];
        try {
          final data = await _get(
            'https://m.douban.com/rexxar/api/v2/${exactSeries ? 'tv' : 'movie'}/${original.id}',
            {},
            cancel,
          );
          if (data is! Map || parseCinemaDoubanId(data['id']) != original.id) {
            continue;
          }
          final found = CinemaDiscoveryTitle.parse(
            Map<String, dynamic>.from(data),
            verifyIdentity: true,
          );
          if (found == null) continue;
          if (exactSeries &&
              (found.kind != 'tv' ||
                  found.year != original.year ||
                  !found.names.any(original.named))) {
            continue;
          }
          output[index] = CinemaDiscoveryTitle(
            id: found.id,
            imdbId: found.imdbId.isEmpty ? original.imdbId : found.imdbId,
            title: found.title,
            originalTitle: found.originalTitle.isEmpty
                ? original.originalTitle
                : found.originalTitle,
            episodeCount: found.episodeCount > 0
                ? found.episodeCount
                : original.episodeCount,
            aliases: {
              original.title,
              if (original.originalTitle != found.originalTitle &&
                  found.originalTitle.isNotEmpty)
                original.originalTitle,
              original.aliases,
              found.aliases,
            }.where((s) => s.isNotEmpty).join(' / '),
            year: found.year.isEmpty ? original.year : found.year,
            poster: found.poster.isEmpty ? original.poster : found.poster,
            kind: found.kind.isEmpty ? original.kind : found.kind,
            actors: found.actors.isEmpty ? original.actors : found.actors,
            genres: found.genres,
            area: found.area,
            score: found.score ?? original.score,
            identityVerified:
                found.identityVerified ||
                (found.kind.isEmpty && original.identityVerified),
          );
        } catch (error) {
          if (error is DioException && CancelToken.isCancel(error)) rethrow;
        }
      }
    }

    await Future.wait([worker(), worker()]);
    return output;
  }

  Future<CinemaSearchDiscovery> actorWorks(
    String id,
    String name, {
    int start = 0,
    CancelToken? cancelToken,
  }) async {
    _checkCancellation(cancelToken);
    if (start < 0 ||
        start > 10000 ||
        !RegExp(r'^(?:[1-9][0-9]*|wikidata:Q[1-9][0-9]*)$').hasMatch(id)) {
      throw const FormatException('演员或分页参数无效');
    }
    final cacheKey = '$id:$start';
    final cached = _workCache[cacheKey];
    if (cached != null &&
        _now().difference(cached.$1) <
            (cached.$2.message.contains('暂受限')
                ? const Duration(minutes: 5)
                : const Duration(minutes: 15))) {
      return cached.$2;
    }
    CinemaSearchDiscovery result;
    if (id.startsWith('wikidata:')) {
      result = await _wikidataWorks(id.substring(9), name, start, cancelToken);
    } else {
      var needsFallback = false;
      try {
        final data = await _get(
          'https://m.douban.com/rexxar/api/v2/celebrity/$id/works',
          {'start': start, 'count': 12},
          cancelToken,
        );
        if (data is! Map || data['works'] is! List) {
          throw const FormatException('演员作品列表无效');
        }
        final raw = data['works'] as List;
        final titles = <CinemaDiscoveryTitle>[];
        final seen = <String>{};
        for (final item in jsonMaps(raw)) {
          final roles = item['roles'];
          if (roles is! List ||
              !roles.any((r) => r.toString().contains('演员'))) {
            continue;
          }
          if (item['work'] is! Map) continue;
          final title = CinemaDiscoveryTitle.parse(
            Map<String, dynamic>.from(item['work']),
            verifyIdentity: true,
          );
          if (title != null && seen.add(title.id)) titles.add(title);
        }
        final next = start + raw.length;
        result = CinemaSearchDiscovery(
          titles: titles,
          celebrityId: id,
          celebrityName: name,
          nextStart: next,
          hasMore:
              raw.isNotEmpty &&
              (data['total'] == null
                  ? raw.length >= 12
                  : next < intValue(data['total'])),
        );
        if (raw.isEmpty &&
            start == 0 &&
            _people[id]?.wikidataId.isNotEmpty == true) {
          needsFallback = true;
        }
      } catch (error) {
        if (error is DioException && CancelToken.isCancel(error)) rethrow;
        final entityId = _people[id]?.wikidataId ?? '';
        if (entityId.isEmpty || start != 0) rethrow;
        needsFallback = true;
        result = const CinemaSearchDiscovery();
      }
      if (needsFallback) {
        result = await _wikidataWorks(
          _people[id]!.wikidataId,
          name,
          0,
          cancelToken,
        );
      }
    }
    _checkCancellation(cancelToken);
    _actorFailures.remove(id);
    _workCache[cacheKey] = (_now(), result);
    while (_workCache.length > 60) {
      _workCache.remove(_workCache.keys.first);
    }
    return result;
  }

  Future<CinemaSearchDiscovery> _wikidataWorks(
    String entityId,
    String name,
    int start,
    CancelToken? cancel,
  ) async {
    if (!RegExp(r'^Q[1-9][0-9]*$').hasMatch(entityId)) {
      throw const FormatException('演员关联资料无效');
    }
    // Group before paginating: multiple release dates or original-title claims
    // must not duplicate a work or consume the entire next page.
    final query =
        '''SELECT ?work ?douban ?date ?original ?types ?workLabel WHERE {
 { SELECT ?work (SAMPLE(?subject) AS ?douban) (MIN(?released) AS ?date) (SAMPLE(?originalTitle) AS ?original) (GROUP_CONCAT(DISTINCT ?instance; separator="|") AS ?types) WHERE {
   ?work wdt:P161 wd:$entityId; wdt:P4529 ?subject.
   OPTIONAL { ?work (wdt:P577|wdt:P580) ?released } OPTIONAL { ?work wdt:P1476 ?originalTitle } OPTIONAL { ?work wdt:P31 ?instance }
 } GROUP BY ?work HAVING(COUNT(DISTINCT ?subject) = 1) ORDER BY DESC(?date) ?work LIMIT 13 OFFSET $start }
 SERVICE wikibase:label { bd:serviceParam wikibase:language "zh-hans,zh-cn,zh,en". }
} ORDER BY DESC(?date) ?work''';
    final data = await _get('https://query.wikidata.org/sparql', {
      'query': query,
      'format': 'json',
    }, cancel);
    if (data is! Map ||
        data['results'] is! Map ||
        data['results']['bindings'] is! List) {
      throw const FormatException('演员公开作品资料暂时不可用');
    }
    final rows = jsonMaps(data['results']['bindings']);
    String value(Map row, String key) =>
        row[key] is Map ? textValue(row[key]['value']) : '';
    final titles = <CinemaDiscoveryTitle>[];
    final seen = <String>{};
    for (final row in rows.take(12)) {
      final id = parseCinemaDoubanId(value(row, 'douban')),
          title = value(row, 'workLabel');
      if (id.isEmpty ||
          title.isEmpty ||
          RegExp(r'^Q[0-9]+$').hasMatch(title) ||
          !seen.add(id)) {
        continue;
      }
      titles.add(
        CinemaDiscoveryTitle(
          id: id,
          title: title,
          originalTitle: value(row, 'original'),
          year:
              RegExp(
                r'^([0-9]{4})-',
              ).firstMatch(value(row, 'date'))?.group(1) ??
              '',
          actors: name,
          kind: _kindFromInstances(
            value(row, 'types').split('|').map((v) => v.split('/').last),
          ),
        ),
      );
    }
    return CinemaSearchDiscovery(
      titles: await _hydrate(titles, cancel),
      celebrityId: 'wikidata:$entityId',
      celebrityName: name,
      nextStart: start + rows.take(12).length,
      hasMore: rows.length > 12,
      message: '豆瓣演员目录暂未提供作品，已显示 Wikidata 公开参演资料。$_subjectRestrictionMessage',
    );
  }
}

class _DiscoveryFailure implements Exception {
  const _DiscoveryFailure(this.message, {this.restricted = false});
  final String message;
  final bool restricted;
  @override
  String toString() => message;
}
