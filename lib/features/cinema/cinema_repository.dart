import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'cinema_catalog_categories.dart';

import 'package:dio/dio.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/plugins/plugins.dart';

import 'cinema_models.dart';
import 'cinema_media_identity.dart';
import 'cinema_source_health.dart';
import 'cinema_seasons.dart';
import 'cinema_series_episodes.dart';

class CinemaSourceException implements Exception {
  const CinemaSourceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// MacCMS is a catalogue of its own. No Bangumi title matching is involved.
class CinemaRepository {
  CinemaRepository({
    Dio? dio,
    DateTime Function()? now,
    this.health,
    bool? hideShortDramas,
  }) : hideShortDramas =
           hideShortDramas ?? (Platform.isAndroid || Platform.isMacOS),
       _dio = dio ?? _createDefaultDio(),
       _categories = _CatalogueCache(
         lifetime: const Duration(minutes: 30),
         capacity: 24,
         now: now ?? DateTime.now,
       ),
       _pages = _CatalogueCache(
         lifetime: const Duration(minutes: 5),
         capacity: 48,
         now: now ?? DateTime.now,
       ),
       _searches = _CatalogueCache(
         lifetime: const Duration(minutes: 3),
         capacity: 96,
         now: now ?? DateTime.now,
       );

  final bool hideShortDramas;

  static Dio _createDefaultDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 12),
        responseType: ResponseType.plain,
        headers: {
          'User-Agent': 'NAKUPlayer/1.5.0',
          'Accept': 'application/json',
        },
      ),
    );
    dio.httpClientAdapter = const NetworkConfig().createAdapter();
    return dio;
  }

  final _posterGrants = _CatalogueCache<(String, String), String>(
    lifetime: const Duration(hours: 12),
    capacity: 240,
    now: DateTime.now,
  );

  Future<String>? fallbackPoster(CinemaTitle title) {
    if (!const {
          'maccms-jisu',
          'maccms-juliang',
          'maccms-guangsu',
          'maccms-haohua',
          'maccms-zuid',
          'maccms-ruyi',
          'maccms-dytt',
        }.contains(title.sourceId) ||
        !RegExp(r'^\d{1,20}$').hasMatch(title.id)) {
      return null;
    }
    final uri = Uri.https('naku-mobile.pages.dev', '/api/poster/resolve', {
      'source': title.sourceId,
      'id': title.id,
    });
    return _posterGrants.load((title.key, title.poster), () async {
      final response = await _dio.getUri(
        uri,
        options: Options(responseType: ResponseType.json),
      );
      final row = response.data;
      if (row is! Map ||
          (title.poster.isNotEmpty && row['poster'] != title.poster)) {
        return '';
      }
      final path = Uri.tryParse(row['posterProxy']?.toString() ?? '');
      if (path == null ||
          path.hasScheme ||
          path.hasAuthority ||
          path.path != '/api/poster') {
        return '';
      }
      return uri.resolveUri(path).toString();
    });
  }

  final Dio _dio;
  final _pendingDetailResponses =
      <(String, String, String), Future<Map<String, dynamic>>>{};
  final CinemaSourceHealth? health;
  final _CatalogueCache<(String, String), List<CinemaCategory>> _categories;
  final _CatalogueCache<(String, String, String, int), CinemaPage> _pages;
  final _CatalogueCache<(String, String, String, int), CinemaPage> _searches;

  /// A manual refresh also detaches earlier requests, so a response that was
  /// already loading cannot overwrite the refreshed catalogue in the cache.
  void invalidateBrowseCache({CinemaSource? source}) {
    _categories.invalidate((key) => source == null || key.$1 == source.id);
    _pages.invalidate((key) => source == null || key.$1 == source.id);
    invalidateSearchCache(source: source);
  }

  /// Shared by card lookup, source discovery and explicit searches. Source
  /// settings also form part of each key, including headers and nested rules.
  void invalidateSearchCache({CinemaSource? source}) =>
      _searches.invalidate((key) => source == null || key.$1 == source.id);

  static String _sourceIdentity(CinemaSource source) =>
      jsonEncode(_canonicalConfig(source.toJson()));

  Future<CinemaPage> browse(
    CinemaSource source, {
    String? categoryId,
    int page = 1,
  }) async {
    source.validate();
    if (source.kind != CinemaSourceKind.maccms) {
      return const CinemaPage(items: []);
    }
    final key = (source.id, _sourceIdentity(source), categoryId ?? '', page);
    return _pages.load(key, () async {
      final categoriesFuture = categories(source);
      final bodyFuture = _request(source, {
        'ac': 'detail',
        'pg': '$page',
        if (categoryId != null && categoryId.isNotEmpty) 't': categoryId,
      });
      // Register both futures immediately so either error remains observable.
      final responses = await Future.wait<Object>([
        categoriesFuture,
        bodyFuture,
      ]);
      return parseMacCmsPage(
        source,
        responses[1] as Map<String, dynamic>,
        categories: responses[0] as List<CinemaCategory>,
        hideShortDramas: hideShortDramas,
      );
    });
  }

  /// Bypass the catalogue cache for a user-initiated connection test.
  Future<CinemaPage> probeCatalogue(
    CinemaSource source,
    CancelToken cancel,
  ) async {
    source.validate();
    final body = await _request(
      source,
      {'ac': 'detail', 'pg': '1'},
      cancel: cancel,
      recordHealth: false,
    );
    return parseMacCmsPage(source, body);
  }

  Future<List<CinemaCategory>> categories(CinemaSource source) async {
    source.validate();
    if (source.kind != CinemaSourceKind.maccms) return [];
    final key = (source.id, _sourceIdentity(source));
    return _categories.load(key, () async {
      final body = await _request(source, {'ac': 'list', 'pg': '1'});
      return jsonMaps(body['class'])
          .map(
            (entry) => CinemaCategory(
              id: textValue(entry['type_id']),
              name: cleanCinemaText(entry['type_name']),
              parentId: textValue(entry['type_pid']),
            ),
          )
          .where((entry) => entry.id.isNotEmpty && entry.name.isNotEmpty)
          .toList();
    });
  }

  /// Some MacCMS providers support [year], while others silently ignore it.
  /// Callers must validate returned metadata before presenting a filtered page.
  /// Kept separate from browse so existing ordinary catalogue adapters retain
  /// their interface and the filtered cache never aliases an unfiltered page.
  Future<CinemaPage> browseFiltered(
    CinemaSource source, {
    String? categoryId,
    String year = '',
    int page = 1,
  }) async {
    if (year.isEmpty) return browse(source, categoryId: categoryId, page: page);
    if (!RegExp(r'^\d{4}$').hasMatch(year)) {
      throw const CinemaSourceException('片源年份筛选参数无效');
    }
    source.validate();
    if (source.kind != CinemaSourceKind.maccms) {
      return const CinemaPage(items: []);
    }
    final key = (
      source.id,
      _sourceIdentity(source),
      jsonEncode({'category': categoryId, 'year': year}),
      page,
    );
    return _pages.load(key, () async {
      final results = await Future.wait<Object>([
        categories(source),
        _request(source, {
          'ac': 'detail',
          'pg': '$page',
          'year': year,
          if (categoryId != null && categoryId.isNotEmpty) 't': categoryId,
        }),
      ]);
      return parseMacCmsPage(
        source,
        results[1] as Map<String, dynamic>,
        categories: results[0] as List<CinemaCategory>,
        hideShortDramas: hideShortDramas,
      );
    });
  }

  Future<CinemaPage> search(
    CinemaSource source,
    String keyword, {
    int page = 1,
  }) async {
    source.validate();
    final query = cinemaSourceQuery(keyword);
    if (source.kind == CinemaSourceKind.direct ||
        query.isEmpty ||
        (source.kind == CinemaSourceKind.kazumi && page > 1)) {
      return const CinemaPage(items: []);
    }
    final season = cinemaSeasonName(query);
    if (source.kind == CinemaSourceKind.maccms && season != null) {
      final key = (
        source.id,
        _sourceIdentity(source),
        cinemaSeasonQueries(season).first,
        page,
      );
      return _searches.load(key, () => _searchSeason(source, season, page));
    }
    // Keep case and interior whitespace for general provider searches.
    final key = (source.id, _sourceIdentity(source), query, page);
    return _searches.load(
      key,
      () => source.kind == CinemaSourceKind.maccms
          ? _searchEquivalent(source, query, page)
          : _search(source, query, page),
    );
  }

  Future<CinemaPage> _searchEquivalent(
    CinemaSource source,
    String query,
    int page,
  ) async {
    final short = cinemaShortVarietySeason(query);
    final queries = {
      ...cinemaWorkSearchQueries(query),
      if (short != null) short.work,
    }.toList();
    Object? failure;
    final results = await Future.wait(
      queries.map((q) async {
        try {
          return await _search(source, q, page);
        } catch (error) {
          failure ??= error;
          return null;
        }
      }),
    );
    final pages = results.whereType<CinemaPage>().toList();
    bool exact(CinemaTitle title) => cinemaMatchesWorkQuery(title, query);
    bool film(CinemaTitle t) =>
        exact(t) &&
        (t.category.endsWith('片') ||
            const {'电影', '電影', '电影片', '電影片'}.contains(t.category)) &&
        !const {'短片', '预告片', '預告片'}.contains(t.category);

    final items = <String, CinemaTitle>{};
    var pageCount = 1;
    for (final (index, result) in results.indexed) {
      if (result == null) continue;
      if (result.pageCount > pageCount) pageCount = result.pageCount;
      for (final title in result.items) {
        if (index > 0 &&
            !exact(title) &&
            !(short != null &&
                cinemaVarietyCategory(title.category) &&
                cinemaMatchesSeasonQuery(title, short))) {
          continue;
        }
        items.putIfAbsent(title.key, () => title);
      }
    }
    // Broad searches can have dozens of pages of recent shorts before an older
    // exact film, even when a series with the same name appears on page one.
    if (page == 1 &&
        pageCount > 1 &&
        hideShortDramas &&
        !items.values.any(film)) {
      final classes = await categories(source)
          .timeout(
            const Duration(seconds: 3),
            onTimeout: () => const <CinemaCategory>[],
          )
          .catchError((Object _) => const <CinemaCategory>[]);
      final hidden = cinemaShortDramaIds(classes);
      final ids = <String>{};
      for (final name in const [
        '剧情片',
        '劇情片',
        '电影片',
        '电影',
        '電影',
        '国产剧',
        '内地剧',
        '连续剧',
        '动漫',
      ]) {
        final category = classes
            .where((c) => c.name == name && !hidden.contains(c.id))
            .firstOrNull;
        if (category != null) ids.add(category.id);
        if (ids.length == 4) break;
      }
      await Future.wait(
        ids.map((id) async {
          try {
            final scoped = await _search(
              source,
              query,
              1,
              categoryId: id,
            ).timeout(const Duration(seconds: 3));
            for (final title in scoped.items.where(exact)) {
              items.putIfAbsent(title.key, () => title);
            }
          } on Exception {
            // Some providers implement keyword search only in the full catalogue.
          }
        }),
      );
      if (!items.values.any(film)) {
        // The oldest entries are frequently at the end of date-sorted feeds.
        // Read a single extra page when the category index is slow or incomplete.
        try {
          final tail = await _search(
            source,
            query,
            pageCount,
          ).timeout(const Duration(seconds: 3));
          for (final t in tail.items.where(exact)) {
            items.putIfAbsent(t.key, () => t);
          }
        } on Exception {
          /* Earlier pages remain useful. */
        }
      }
    }
    final fragmentPage = page == 1 && !items.values.any(exact)
        ? await _searchFragments(source, query, exact)
        : null;
    for (final title in fragmentPage?.items ?? const <CinemaTitle>[]) {
      items.putIfAbsent(title.key, () => title);
    }
    if (pages.isEmpty && fragmentPage == null) throw failure!;
    if (pages.length == 1 &&
        queries.length == 1 &&
        items.length == pages.single.items.length &&
        pages.single.items.map((t) => t.key).toSet().length == items.length) {
      return pages.single;
    }
    return CinemaPage(
      items: items.values.toList(),
      categories: (pages.firstOrNull ?? fragmentPage!).categories,
      page: page,
      pageCount: pageCount,
      total: items.length,
    );
  }

  Future<CinemaPage> _searchSeason(
    CinemaSource source,
    CinemaSeasonName season,
    int page,
  ) async {
    Object? failure;
    final results = await Future.wait(
      cinemaSeasonQueries(season).map((query) async {
        try {
          return await _search(source, query, page);
        } catch (error) {
          failure ??= error;
          return null;
        }
      }),
    );
    final pages = results.whereType<CinemaPage>().toList();
    final items = <String, CinemaTitle>{};
    var pageCount = 1;
    for (final result in pages) {
      if (result.pageCount > pageCount) pageCount = result.pageCount;
      for (final title in result.items) {
        if (cinemaMatchesSeasonQuery(title, season)) {
          items.putIfAbsent(title.key, () => title);
        }
      }
    }
    final fragmentPage = page == 1 && items.isEmpty
        ? await _searchFragments(source, season.work, (title) {
            if (cinemaMatchesSeasonQuery(title, season)) return true;
            final found = cinemaSeasonName(title.title);
            return found != null &&
                found.number == season.number &&
                cinemaSameSearchTitle(found.work, season.work, title.year);
          })
        : null;
    if (pages.isEmpty && fragmentPage == null) throw failure!;
    for (final title in fragmentPage?.items ?? const <CinemaTitle>[]) {
      items.putIfAbsent(title.key, () => title);
    }
    return CinemaPage(
      items: items.values.toList(),
      categories: (pages.firstOrNull ?? fragmentPage!).categories,
      page: page,
      pageCount: pageCount,
      total: items.length,
    );
  }

  Future<CinemaPage?> _searchFragments(
    CinemaSource source,
    String query,
    bool Function(CinemaTitle) exact,
  ) async {
    for (final fragment in cinemaWorkSearchFragments(query)) {
      try {
        final page = await _search(source, fragment, 1);
        final matches = page.items.where(exact).toList();
        if (matches.isNotEmpty) {
          return CinemaPage(
            items: matches,
            categories: page.categories,
            total: matches.length,
          );
        }
      } on Exception {
        // The other fragment may still retrieve the exact work.
      }
    }
    return null;
  }

  Future<CinemaPage> _search(
    CinemaSource source,
    String keyword,
    int page, {
    String? categoryId,
  }) async {
    if (source.kind == CinemaSourceKind.maccms) {
      final key = (source.id, _sourceIdentity(source));
      final cached = _categories.peek(key);
      final taxonomy = cached != null || !hideShortDramas
          ? Future.value(cached ?? const <CinemaCategory>[])
          : categories(source)
                .timeout(const Duration(seconds: 2))
                .catchError((Object _) => const <CinemaCategory>[]);
      final body = await _request(source, {
        'ac': 'detail',
        'wd': keyword,
        'pg': '$page',
        't': ?categoryId,
      });
      return parseMacCmsPage(
        source,
        body,
        categories: await taxonomy,
        hideShortDramas: hideShortDramas,
        searchQuery: keyword,
      );
    }
    final plugin = Plugin.fromJson(source.rule!);
    final cancelToken = CancelToken();
    try {
      final response = await plugin
          .queryBangumi(keyword, shouldRethrow: true, cancelToken: cancelToken)
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () {
              cancelToken.cancel('动漫源搜索超时');
              throw CinemaSourceException('${source.name}搜索超时，请重试或换源');
            },
          );
      final items = response.data
          .map(
            (item) => CinemaTitle(
              id: requireHttpUrl(plugin.buildFullUrl(item.src)).toString(),
              sourceId: source.id,
              title: cleanCinemaText(item.name),
              category: '动漫',
            ),
          )
          .toList();
      return CinemaPage(items: items, total: items.length);
    } on NoResultException {
      return const CinemaPage(items: []);
    } on CaptchaRequiredException {
      throw CinemaSourceException('${source.name}需要网页验证码，请换源或在原动漫页面验证');
    } on SearchErrorException catch (error) {
      throw CinemaSourceException('${source.name}搜索失败：${error.cause ?? error}');
    }
  }

  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async {
    source.validate();
    if (title.sourceId != source.id) {
      throw const CinemaSourceException('影片与当前片源不匹配');
    }
    if (source.kind == CinemaSourceKind.direct) return title;
    if (source.kind == CinemaSourceKind.maccms) {
      // Multiple season projections and foreground/background lookups can share
      // the raw response. Each caller still resolves its own season and IDs.
      final id = cinemaCatalogId(title.id);
      final key = (source.id, _sourceIdentity(source), id);
      final body = await _pendingDetailResponses.putIfAbsent(
        key,
        () => _request(source, {'ac': 'detail', 'ids': id}).whenComplete(() {
          _pendingDetailResponses.remove(key);
        }),
      );
      final items = parseMacCmsPage(
        source,
        body,
        splitSeasons: cinemaIsSeasonProjection(title),
      ).items;
      final match = items.where((item) => item.id == title.id).firstOrNull;
      if (match == null) throw const CinemaSourceException('片源未返回此影片详情，可能已下架');
      if (match.category == '伦理片' &&
          title.category == '电影' &&
          title.doubanId.isNotEmpty &&
          title.year == match.year &&
          (match.doubanId.isEmpty || match.doubanId == title.doubanId) &&
          cinemaSameSearchTitle(match.title, title.title, title.year)) {
        return match.copyWith(
          category: title.category,
          doubanId: title.doubanId,
          aliases: title.aliases,
        );
      }
      if (!cinemaIsSeasonProjection(title) &&
          cinemaVarietyCategory(match.category)) {
        final seasons = cinemaSplitSeasons(match);
        if (seasons.first.id != match.id) {
          final number = cinemaSeasonName(
            title.title.replaceFirst(cinemaVarietyEdition, ''),
          )?.number;
          if (number != null) {
            return seasons.firstWhere(
              (s) => s.id == '${match.id}~s$number',
              orElse: () => throw const CinemaSourceException('未找到此季'),
            );
          }
          return cinemaVarietyEdition.hasMatch(title.title)
              ? seasons.last
              : seasons.first;
        }
      }
      return match;
    }
    final plugin = Plugin.fromJson(source.rule!);
    requireHttpUrl(title.id);
    final cancelToken = CancelToken();
    try {
      final roads = await plugin
          .queryChapterRoads(title.id, cancelToken: cancelToken)
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () {
              cancelToken.cancel('动漫源详情超时');
              throw CinemaSourceException('${source.name}详情超时，请重试或换源');
            },
          );
      return title.copyWith(
        routes: roads
            .map(
              (road) => CinemaRoute(
                name: cleanCinemaText(road.name),
                episodes: List.generate(
                  road.data.length,
                  (index) => CinemaEpisode(
                    name:
                        index < road.identifier.length &&
                            road.identifier[index].isNotEmpty
                        ? cleanCinemaText(road.identifier[index])
                        : '第 ${index + 1} 集',
                    url: requireHttpUrl(
                      plugin.buildFullUrl(road.data[index]),
                    ).toString(),
                  ),
                ),
              ),
            )
            .where((road) => road.episodes.isNotEmpty)
            .toList(),
      );
    } on ChapterErrorException catch (error) {
      throw CinemaSourceException(
        '${source.name}详情加载失败：${error.cause ?? error}',
      );
    }
  }

  Future<Map<String, dynamic>> _request(
    CinemaSource source,
    Map<String, String> query, {
    CancelToken? cancel,
    bool recordHealth = true,
  }) async {
    final health = recordHealth ? this.health : null;
    final uri = requireHttpUrl(source.url);
    final target = uri.replace(
      queryParameters: {...uri.queryParameters, ...query},
    );
    final token = CancelToken();
    if (cancel?.isCancelled == true) throw cancel!.cancelError!;
    if (cancel != null) {
      unawaited(cancel.whenCancel.then((reason) => token.cancel(reason)));
    }
    final watch = Stopwatch()..start();
    try {
      final response = await _dio
          .get<Object?>(
            target.toString(),
            options: Options(
              responseType: ResponseType.plain,
              headers: source.headers,
              receiveTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 12),
            ),
            cancelToken: token,
          )
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () {
              token.cancel('片源请求超时');
              throw CinemaSourceException('${source.name}请求超时，请重试或换源');
            },
          );
      Object? decoded = response.data;
      if (decoded is String) {
        decoded = jsonDecode(decoded.replaceFirst('\uFEFF', ''));
      }
      if (decoded is! Map) throw const FormatException('顶层数据不是 JSON 对象');
      final data = Map<String, dynamic>.from(decoded);
      if (data['code'] != null && textValue(data['code']) != '1') {
        throw CinemaSourceException(
          '${source.name}返回错误：${cleanCinemaText(data['msg'])}',
        );
      }
      if (data['list'] is! List) {
        throw const FormatException('缺少 MacCMS list 数组');
      }
      health?.observe(source, ok: true, latencyMs: watch.elapsedMilliseconds);
      return data;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      final status = error.response?.statusCode;
      health?.observe(
        source,
        ok: false,
        reason: status == null ? '连接失败' : 'HTTP $status',
      );
      throw CinemaSourceException(
        status == null
            ? '${source.name}直连或网络回退未成功，请重试或换源（${error.type.name}）'
            : '${source.name}返回 HTTP $status',
      );
    } on FormatException catch (error) {
      health?.observe(source, ok: false, reason: '接口格式不兼容');
      throw CinemaSourceException('${source.name}接口格式不兼容：${error.message}');
    } on CinemaSourceException {
      health?.observe(source, ok: false, reason: '接口请求失败');
      rethrow;
    }
  }

  static CinemaPage parseMacCmsPage(
    CinemaSource source,
    Map<String, dynamic> data, {
    List<CinemaCategory> categories = const [],
    bool splitSeasons = true,
    bool hideShortDramas = false,
    String searchQuery = '',
  }) {
    if (data['list'] is! List) throw const FormatException('缺少 MacCMS list 数组');
    if ((data['list'] as List).any((entry) => entry is! Map)) {
      throw const FormatException('MacCMS 影片条目不是 JSON 对象');
    }
    final hidden = hideShortDramas
        ? cinemaShortDramaIds(categories, onlyAi: true)
        : const <String>{};
    final filterLooseShorts = hideShortDramas && searchQuery.isNotEmpty;
    final shortIds = filterLooseShorts
        ? cinemaShortDramaIds(categories)
        : const <String>{};
    final items = jsonMaps(data['list'])
        .map((entry) {
          if (textValue(entry['vod_id']).isEmpty ||
              cleanCinemaText(entry['vod_name']).isEmpty) {
            throw const FormatException('MacCMS 影片缺少 vod_id 或 vod_name');
          }
          final base = requireHttpUrl(source.url);
          Iterable<Uri> artwork(List<String> fields) => fields
              .map((key) => textValue(entry[key]).trim())
              .where((s) => s.isNotEmpty)
              .map(Uri.tryParse)
              .whereType<Uri>()
              .map(base.resolveUri)
              .where(
                (u) =>
                    u.host.isNotEmpty &&
                    (u.scheme == 'https' || u.scheme == 'http'),
              );
          return CinemaTitle(
            id: textValue(entry['vod_id']),
            sourceId: source.id,
            title: cleanCinemaText(entry['vod_name']),
            poster: artwork(['vod_pic', 'vod_pic_thumb', 'vod_pic_slide']).firstOrNull?.toString() ?? '',
            landscapePoster: artwork(['vod_pic_slide']).firstOrNull?.toString() ?? '',
            description: cleanCinemaText(
              entry['vod_content'] ?? entry['vod_blurb'],
            ),
            category: cleanCinemaText(entry['type_name']),
            categoryId: textValue(entry['type_id']),
            year: cinemaCatalogYear(cleanCinemaText(entry['vod_year'])),
            remarks: cleanCinemaText(entry['vod_remarks']),
            actors: cleanCinemaText(entry['vod_actor']),
            director: cleanCinemaText(entry['vod_director']),
            area: cleanCinemaText(entry['vod_area']),
            language: cleanCinemaText(entry['vod_lang']),
            aliases: cleanCinemaText(entry['vod_sub']),
            durationText: cleanCinemaText(entry['vod_duration']),
            genres: cleanCinemaText(entry['vod_class']),
            sourceHits: parseCinemaSourceHits(entry['vod_hits']),
            sourceUpdatedAt: parseCinemaSourceUpdatedAt(entry['vod_time']),
            releaseDateText: textValue(entry['vod_pubdate']),
            doubanId: parseCinemaDoubanId(entry['vod_douban_id']),
            sourceDoubanScore: parseCinemaSourceDoubanScore(
              entry['vod_douban_score'],
            ),
            // These optional IDs require an explicitly named provider field.
            // Never infer them from a title, description, score or arbitrary URL.
            imdbId: parseCinemaImdbId(entry['vod_imdb_id'] ?? entry['imdb_id']),
            rottenTomatoesId: parseCinemaRottenTomatoesId(
              entry['vod_rotten_tomatoes_id'] ?? entry['rotten_tomatoes_id'],
            ),
            routes: parseMacCmsRoutes(
              textValue(entry['vod_play_from']),
              textValue(entry['vod_play_url']),
            ),
          );
        })
        .where((t) => !hideShortDramas || !cinemaIsAiDrama(t, hidden))
        .where(
          (t) =>
              !filterLooseShorts ||
              !cinemaIsShortDrama(t, shortIds) ||
              cinemaMatchesWorkQuery(t, searchQuery),
        )
        .toList();
    return CinemaPage(
      items: (splitSeasons ? items.expand(cinemaSplitSeasons) : items)
          .map(cinemaScopedPlaybackTitle)
          .toList(),
      categories: hideShortDramas
          ? categories.where((c) => !hidden.contains(c.id)).toList()
          : categories,
      page: intValue(data['page'], 1),
      pageCount: intValue(data['pagecount'], 1),
      total: intValue(data['total'], items.length),
    );
  }

  static List<CinemaRoute> parseMacCmsRoutes(String names, String playUrls) {
    if (playUrls.trim().isEmpty) return [];
    final routeNames = names.split(r'$$$');
    final routeUrls = playUrls.split(r'$$$');
    final routes = <CinemaRoute>[];
    for (var routeIndex = 0; routeIndex < routeUrls.length; routeIndex++) {
      final episodes = <CinemaEpisode>[];
      for (final entry in routeUrls[routeIndex].split('#')) {
        final separator = entry.indexOf(r'$');
        final rawUrl = separator < 0
            ? entry.trim()
            : entry.substring(separator + 1).trim();
        // Decode HTML entities but do not turn a non-web scheme into a request.
        final url = cleanCinemaText(rawUrl);
        final uri = Uri.tryParse(url);
        if (uri == null ||
            !['http', 'https'].contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          continue;
        }
        final name = separator < 0
            ? ''
            : cleanCinemaText(entry.substring(0, separator));
        episodes.add(
          CinemaEpisode(
            name: name.isEmpty ? '正片 ${episodes.length + 1}' : name,
            url: uri.toString(),
          ),
        );
      }
      if (episodes.isNotEmpty) {
        routes.add(
          CinemaRoute(
            name:
                routeIndex < routeNames.length &&
                    routeNames[routeIndex].isNotEmpty
                ? cleanCinemaText(routeNames[routeIndex])
                : '线路 ${routeIndex + 1}',
            episodes: episodes,
          ),
        );
      }
    }
    // Prefer directly playable links while retaining each original route label.
    return [
      ...routes.where((route) => route.episodes.first.isDirect),
      ...routes.where((route) => !route.episodes.first.isDirect),
    ];
  }
}

/// Map ordering must not turn equivalent source settings into different keys.
Object? _canonicalConfig(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonicalConfig(value[key])};
  }
  if (value is List) return value.map(_canonicalConfig).toList();
  return value;
}

class _CatalogueCache<K, V> {
  _CatalogueCache({
    required this.lifetime,
    required this.capacity,
    required this.now,
  });

  final Duration lifetime;
  final int capacity;
  final DateTime Function() now;
  final _values = <K, ({V value, DateTime expires})>{};
  final _pending = <K, Future<V>>{};

  V? peek(K key) {
    final entry = _values.remove(key);
    if (entry == null || !entry.expires.isAfter(now())) return null;
    _values[key] = entry;
    return entry.value;
  }

  Future<V> load(K key, Future<V> Function() request) {
    final cached = peek(key);
    if (cached != null) return Future.value(cached);
    final pending = _pending[key];
    if (pending != null) return pending;
    late final Future<V> future;
    future = Future<V>.sync(request).then(
      (value) {
        if (identical(_pending[key], future)) {
          _pending.remove(key);
          _values[key] = (value: value, expires: now().add(lifetime));
          while (_values.length > capacity) {
            _values.remove(_values.keys.first);
          }
        }
        return value;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_pending[key], future)) _pending.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
    _pending[key] = future;
    return future;
  }

  void invalidate(bool Function(K) matches) {
    _values.removeWhere((key, _) => matches(key));
    _pending.removeWhere((key, _) => matches(key));
  }
}
