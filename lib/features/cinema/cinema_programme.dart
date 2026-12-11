import 'package:dio/dio.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_models.dart';
import 'cinema_variety_episode.dart';

class CinemaProgramme {
  CinemaProgramme._();
  static final instance = CinemaProgramme._();
  final _client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 8),
    ),
  );
  final _cache =
      <(String, String), ({DateTime fetched, CinemaShowEpisode? latest})>{};
  final _pending = <(String, String), Future<CinemaShowEpisode?>>{};

  bool accepts(CinemaTitle title) =>
      cinemaVarietyCategory(title.category) &&
      (title.sourceId.startsWith('maccms-') ||
          title.sourceId == 'douban-discovery');
  CinemaShowEpisode? cached(CinemaTitle title) {
    final row = _cache[(title.title, title.year)];
    return row != null &&
            DateTime.now().difference(row.fetched) < const Duration(minutes: 10)
        ? row.latest
        : null;
  }

  String? badge(CinemaTitle title) {
    final info = cached(title);
    return info == null ? null : '正片至第${info.issue}期${info.part}';
  }

  Future<CinemaShowEpisode?> read(CinemaTitle title) async {
    if (!accepts(title)) return null;
    final key = (title.title, title.year);
    final recent = _cache[key];
    if (recent != null &&
        DateTime.now().difference(recent.fetched) < const Duration(minutes: 5))
      return recent.latest;
    return _pending.putIfAbsent(key, () async {
      try {
        final response = await _client.getUri<Object?>(
          Uri.https('naku-mobile.pages.dev', '/api/programme', {
            'q': title.title,
            'year': title.year,
          }),
        );
        final result = response.data;
        if (result is! Map || result['rows'] is! List) return null;
        final raw = result['latest'];
        CinemaShowEpisode? latest;
        if (raw is Map &&
            raw['edition'] == '正片' &&
            raw['issue'] is int &&
            (raw['issue'] as int) > 0 &&
            const {'', '上', '中', '下'}.contains(raw['half'])) {
          latest = CinemaShowEpisode(
            '第${raw['issue']}期${raw['half']}',
            broadcastDate: textValue(raw['date']),
          );
        }
        if (_cache.length >= 128) _cache.remove(_cache.keys.first);
        _cache[key] = (fetched: DateTime.now(), latest: latest);
        return latest;
      } on DioException {
        return null;
      } finally {
        _pending.remove(key);
      }
    });
  }
}
