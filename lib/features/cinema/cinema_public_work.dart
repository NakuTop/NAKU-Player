import 'cinema_media_identity.dart';
import 'cinema_douban_details.dart';
import 'cinema_models.dart';
import 'cinema_public_films.dart';
import 'cinema_nas_media.dart' show cinemaNASSource;

bool cinemaPublicName(String name) =>
    name.isNotEmpty &&
    name.length <= 120 &&
    !RegExp(
      r'[\x00-\x1F/\\@=]|\.(?:mp4|mov|mkv|m3u8|srt|ass|com|local|cn|net|org)\b|(?:cookie|bearer|token|magnet|file|smb|data|https?)\s*:|(?:\d{1,3}\.){3}\d{1,3}|提取码|验证码|[a-z0-9_-]{30,}',
      caseSensitive: false,
    ).hasMatch(name);

/// Treat one in-title slash as typography only on an identified public card.
/// Direct links, private paths and untrusted aliases still use the strict test.
String cinemaPublicQueryTitle(CinemaTitle work) {
  final name = work.title.trim();
  if (work.sourceId == 'douban-discovery' &&
      parseCinemaDoubanId(work.doubanId).isNotEmpty &&
      name.indexOf('/') == name.lastIndexOf('/') &&
      RegExp(r'[\u3400-\u9fff]').hasMatch(name)) {
    return name.replaceFirst(
      RegExp(r'(?<=[\p{L}\p{N}])/(?=[\p{L}\p{N}])', unicode: true),
      ' ',
    );
  }
  return name;
}

// Searching an identified chart card does not require a release year or
// runtime. Keep local files and NAS/private paths out of the public index.
bool cinemaCanListPublicVideos(CinemaTitle work) =>
    !work.isDirectMedia &&
    work.sourceId != cinemaNASSource.id &&
    work.sourceId.isNotEmpty &&
    cinemaPublicName(cinemaPublicQueryTitle(work)) &&
    ((work.sourceId == 'douban-discovery' &&
            parseCinemaDoubanId(work.doubanId).isNotEmpty) ||
        cinemaCanFindArchiveMovie(work) ||
        cinemaCanFindPublicSeries(work));

bool _publicWork(CinemaTitle title) =>
    !title.isDirectMedia &&
    title.sourceId != cinemaNASSource.id &&
    title.sourceId.isNotEmpty &&
    cinemaPublicName(cinemaPublicQueryTitle(title)) &&
    RegExp(r'^(?:18|19|20)\d{2}$').hasMatch(cinemaCatalogYear(title.year));

bool cinemaCanFindArchiveMovie(CinemaTitle title) {
  final kind = title.category.trim();
  return _publicWork(title) &&
      RegExp(
        r'电影|電影|片$|^movie$|^film$|^(?:剧情|爱情|恐怖|动作|悬疑|奇幻|战争|科幻|冒险|喜剧|犯罪|传记|惊悚)$',
        caseSensitive: false,
      ).hasMatch(kind) &&
      !RegExp(r'剧集|连续剧|电视剧|综艺|系列剧|动漫剧|剧版|真人秀').hasMatch(kind) &&
      cinemaSeasonName(title.title) == null;
}

bool cinemaCanFindPublicSeries(CinemaTitle title) =>
    _publicWork(title) &&
    RegExp(
      r'剧集|劇集|连续剧|連續劇|电视剧|電視劇|日剧|日劇|日韓劇|日韩剧|日本剧|日本劇|韩剧|韓劇|韩国剧|欧美剧|美剧|英剧|港台剧|国产剧|港剧|台剧|香港剧|台湾剧|泰剧|海外剧|大陆剧|^TV$|^series$',
      caseSensitive: false,
    ).hasMatch(title.category.trim()) &&
    !RegExp(r'综艺|綜藝|真人秀|电影|電影|解说|短剧|短劇|广告').hasMatch(title.category);

/// A chart's local release date often identifies a reissue. Only use it
/// if there is no dated record for this exact Douban subject.
CinemaTitle cinemaEnrichPublicWork(
  CinemaTitle card,
  DoubanSubjectDetails? data, {
  String releaseYear = '',
}) {
  final subject = card.doubanId.isNotEmpty && data?.doubanId == card.doubanId
      ? data
      : null;
  final indexed = cinemaPublicFilms[card.doubanId];
  final film =
      indexed != null &&
          (subject?.kind != 'tv' && !cinemaCanFindPublicSeries(card)) &&
          indexed.$3.any(
            (name) => cinemaSameSearchTitle(name, card.title, indexed.$2),
          )
      ? indexed
      : null;
  final kind = switch (subject?.kind) {
    'movie' => '电影',
    'tv' => '电视剧',
    _ => film == null ? '' : '电影',
  };
  final year = [subject?.year ?? '', card.year, film?.$2 ?? '', releaseYear]
      .map(cinemaCatalogYear)
      .where((s) => RegExp(r'^(?:18|19|20)\d{2}$').hasMatch(s))
      .firstOrNull;
  String joined(Iterable<String> items) =>
      items.map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().join(' / ');
  return card.copyWith(
    year: year,
    category: card.category.isEmpty ? kind : card.category,
    imdbId: subject?.imdbId.isNotEmpty == true
        ? subject!.imdbId
        : card.imdbId.isNotEmpty
        ? card.imdbId
        : film?.$1 ?? '',
    durationText: subject?.durations.isNotEmpty == true
        ? joined(subject!.durations)
        : card.durationText,
    director: joined([...?subject?.directors, card.director]),
    actors: joined([...?subject?.actors, card.actors]),
    aliases: joined(
      [
        if (subject != null) ...[
          subject.originalTitle,
          subject.title,
          ...subject.aliases,
        ],
        ...cinemaTitleAliases(card.aliases),
        ...?film?.$3,
      ].where((s) => s != card.title),
    ),
  );
}
