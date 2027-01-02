import 'cinema_catalog_categories.dart';
import 'cinema_models.dart';

// Strictly edition-only: keep numbered episodes, split films and extras separate.
final _discEdition = RegExp(
  r'^(?:正片)?(?:(?:1080p|2160p|4k|UHD)[ ._-]*)?'
  r'(?:blu[ ._-]?ray(?:[ ._-]?(?:remux|rip))?|bd[ ._-]?(?:remux|rip)|brrip|[蓝藍]光(?:原[盘盤])?|bd(?=[ ._-]*1080p))'
  r'(?:[ ._-]*(?:1080p|2160p|4k|UHD))?(?:版|中字|国语|英语|中英双字)?$',
  caseSensitive: false,
);

int cinemaVersionQuality(String label) {
  final text = label.toUpperCase();
  if (RegExp(
    r'(^|[^A-Z])(TC|TS|TD|CAM|HDCAM)([^A-Z]|$)|枪版|抢先',
  ).hasMatch(text)) {
    return -10;
  }
  if (RegExp(r'4320|8K').hasMatch(text)) return 5;
  if (RegExp(r'2160|4K|UHD').hasMatch(text)) return 4;
  if (RegExp(r'1080|FHD|蓝光|藍光|BLU[ ._-]?RAY|BD[ ._-]?(?:RIP|REMUX)|BRRIP').hasMatch(text)) return 3;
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

final _nonFilmCategory = RegExp(
  '连续剧|电视剧|国产剧|欧美剧|香港剧|韩国剧|日本剧|台湾剧|泰国剧|海外剧|动漫|综艺|解说|影评',
);
final _filmCategory = RegExp(
  '电影|電影|动画片|動畫片|动作片|喜剧片|爱情片|科幻片|恐怖片|剧情片|战争片|悬疑片|犯罪片|奇幻片|冒险片|惊悚片',
);
final _singleEdition = RegExp(
  r'^(?:(?:TC|TS|TD|CAM|HDCAM|HD|BD|SD|DVD|FHD|UHD|4K|720P?|1080P?|2160P?)(?:中字|国语|英语|中英双字|高清|版)?|播放|正片|高清|蓝光|超清|抢先版|枪版)$',
  caseSensitive: false,
);

// A provider may concatenate the format, resolution, audio and subtitle
// labels. Match the entire name, retaining every episode number and cut.
final _editionSeparators = RegExp(r'[\s.·_()（）【】\[\]-]+');
final _splitNumber = RegExp(r'\d[\s.·_()（）【】\[\]-]+\d');
final _fullFilm = RegExp(
  r'^(?:正片|(?:正片)?(?:(?:FHD|HD|BD|DVD|SD|UHD|蓝光|超清|高清)(?:720P?|1080P?|2160P?|4K|高清)?|720P?|1080P?|2160P?|4K))'
  r'版?(?:(?:国语|粤语|英语|日语|韩语|原声|国粤双语)版?)?'
  r'(?:中字|中文字幕|中英双字|中英字幕|简体中字|繁体中字|双语字幕)?$',
  caseSensitive: false,
);
final _specialRoute = RegExp(
  r'预告|花絮|彩蛋|特辑|解说|剪辑|加长|删减|[上中下][集部篇]|第[一二三四五六七八九十0-9]+[集部话]'
  r'|(?:part|disc|cd|episode|ep)[\s._-]*[0-9]|trailer|deleted scenes|extended cut',
  caseSensitive: false,
);

bool cinemaHasMovieVersions(CinemaTitle title, int route) {
  if (route < 0 || route >= title.routes.length) return false;
  if (!title.category.contains('动漫电影') &&
      _nonFilmCategory.hasMatch(title.category)) {
    return false;
  }
  final road = title.routes[route];
  if (road.episodes.isEmpty || _specialRoute.hasMatch(road.name)) return false;
  final film = _filmCategory.hasMatch(title.category);
  return road.episodes.every((episode) {
    final label = episode.name.trim();
    return _singleEdition.hasMatch(label) ||
        _discEdition.hasMatch(label) ||
        film &&
            (_filmLanguages.hasMatch(label) ||
                !_splitNumber.hasMatch(label) &&
                    _fullFilm.hasMatch(
                      label.replaceAll(_editionSeparators, ''),
                    ));
  });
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
