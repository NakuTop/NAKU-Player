import 'cinema_catalog_categories.dart';
import 'cinema_models.dart';

int cinemaVersionQuality(String label) {
  final text = label.toUpperCase();
  if (RegExp(
    r'(^|[^A-Z])(TC|TS|TD|CAM|HDCAM)([^A-Z]|$)|枪版|抢先',
  ).hasMatch(text)) {
    return -10;
  }
  if (RegExp(r'4320|8K').hasMatch(text)) return 5;
  if (RegExp(r'2160|4K|UHD|蓝光原盘').hasMatch(text)) return 4;
  if (RegExp(r'1080|FHD|蓝光|BLURAY').hasMatch(text)) return 3;
  if (RegExp(r'720|HD|BD|高清').hasMatch(text)) return 2;
  if (RegExp(r'480|DVD|SD').hasMatch(text)) return 1;
  return 0;
}

// Some providers number alternative dubs as episodes even on a single film.
// Only relabel when the film's own language summary accounts for every entry.
// Keep the URLs, ordering and indices intact for playback, history and downloads.
final _filmLanguages = RegExp(
  r'^(?:(?:UHD|FHD|HD|BD|DVD|4K|1080P|2160P)\s*)?(中字|中英双字|国语|普通话|粤语|英语|日语|韩语|原声)(?:版)?$',
  caseSensitive: false,
);
final _numberedEdition = RegExp(r'^(?:第\s*0*(\d+)\s*集|正片\s*0*(\d+)|0*(\d+))$');

CinemaTitle cinemaNormalizeMovieDubs(CinemaTitle title) {
  if (title.routes.isEmpty ||
      !title.remarks.contains(RegExp(r'[|｜/、]')) ||
      !RegExp(
        r'电影|電影|^(?:动画|動畫|动作|喜剧|科幻|爱情|恐怖|剧情)片$',
      ).hasMatch(title.category) ||
      RegExp(
        r'第\s*[0-9一二三四五六七八九十]+\s*[季集期话話]|上集|下集|[上中下]篇',
      ).hasMatch(title.title)) {
    return title;
  }
  final labels = title.remarks
      .split(RegExp(r'[|｜/、]'))
      .map((e) => e.trim())
      .toList();
  if (labels.length < 2 || labels.length > 6) return title;
  final languages = labels
      .map((s) => _filmLanguages.firstMatch(s)?.group(1))
      .toSet();
  if (languages.contains(null) || languages.length != labels.length)
    return title;
  bool changed = false;
  final routes = title.routes.map((r) {
    if (r.episodes.length != labels.length) return r;
    for (final (i, e) in r.episodes.indexed) {
      final m = _numberedEdition.firstMatch(e.name.trim());
      if (e.seasonEpisode != null ||
          m == null ||
          int.tryParse(m[1] ?? m[2] ?? m[3]!) != i + 1)
        return r;
    }
    changed = true;
    return CinemaRoute(
      name: r.name,
      episodes: [
        for (final (i, e) in r.episodes.indexed)
          CinemaEpisode(name: labels[i], url: e.url),
      ],
    );
  }).toList();
  return changed ? title.copyWith(routes: routes) : title;
}

bool cinemaHasMovieVersions(CinemaTitle title, int route) {
  if (route < 0 || route >= title.routes.length) return false;
  if (!title.category.contains('动漫电影') &&
      RegExp(
        '连续剧|电视剧|国产剧|欧美剧|香港剧|韩国剧|日本剧|台湾剧|泰国剧|海外剧|动漫|综艺|解说|影评',
      ).hasMatch(title.category)) {
    return false;
  }
  final episodes = title.routes[route].episodes;
  // Only explicit full-film edition labels; never numbered episodes or parts.
  return episodes.isNotEmpty &&
      episodes.every(
        (episode) =>
            _filmLanguages.hasMatch(episode.name.trim()) &&
                RegExp(
                  r'电影|電影|^(?:动画|動畫|动作|喜剧|科幻|爱情|恐怖|剧情)片$',
                ).hasMatch(title.category) ||
            RegExp(
              r'^(?:(?:TC|TS|TD|CAM|HDCAM|HD|BD|SD|DVD|FHD|UHD|4K|720P?|1080P?|2160P?)(?:中字|国语|英语|中英双字|高清|版)?|播放|正片|高清|蓝光|超清|抢先版|枪版)$',
              caseSensitive: false,
            ).hasMatch(episode.name.trim()),
      );
}

int cinemaPreferredEpisode(CinemaTitle title, int route) {
  if (route < 0 || route >= title.routes.length) return 0;
  if (cinemaVarietyCategory(title.category)) {
    final first = title.routes[route].episodes.indexWhere(
      (episode) =>
          RegExp(r'^第\s*0*1\s*期\s*(?:上|[:：]|$)').hasMatch(episode.name.trim()),
    );
    if (first >= 0) return first;
  }
  if (!cinemaHasMovieVersions(title, route)) return 0;
  final episodes = title.routes[route].episodes;
  var best = 0;
  for (var i = 1; i < episodes.length; i++) {
    if (cinemaVersionQuality(episodes[i].name) >
        cinemaVersionQuality(episodes[best].name)) {
      best = i;
    }
  }
  return best;
}

int cinemaPreferredRoute(CinemaTitle title) {
  var best = -1, bestScore = -100;
  for (var i = 0; i < title.routes.length; i++) {
    final route = title.routes[i];
    if (route.episodes.isEmpty) continue;
    final score = cinemaHasMovieVersions(title, i)
        ? cinemaVersionQuality(
            route.episodes[cinemaPreferredEpisode(title, i)].name,
          )
        : cinemaVersionQuality(route.name);
    if (best < 0 || score > bestScore) {
      best = i;
      bestScore = score;
    }
  }
  return best;
}
