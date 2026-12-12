import 'cinema_media_identity.dart';
import 'cinema_models.dart';

/// Personal recall is deliberately separate from public provider searches.
/// Only user-visible fields already in history are searchable. In particular,
/// never scan URLs, credentials, torrent hashes, or external index results.
class CinemaHistoryQuery {
  CinemaHistoryQuery._(this.unfinished, this.kind, this.clues);
  final bool unfinished;
  final String kind;
  final Set<String> clues;

  static final _unfinished = RegExp('没看完|未看完|没有看完|没播完|没追完|还没看完');
  static final _intent = RegExp(
    r'^(?:我们?)?(?:上次|上回)|(?:上次|上回|之前|最近|刚才|刚刚|昨天|昨晚|前几天)(?:我|我们)?(?:那[个部期集]|看|在看|追|播|放|讲|有|关于)|'
    r'历史(?:记录)?(?:里|中|的)|(?:我|我们)看过的|看到哪一?集|看到第几集',
  );
  static final _fillers = RegExp(
    r'我(?:们)?|上次|上回|之前|最近|刚才|刚刚|昨天|昨晚|前几天|历史记录|历史[里中]|'
    r'还没看完|没有看完|没看完|未看完|没播完|没追完|看到哪一?集|看到第几集|看过|看了|看的|'
    r'播放过|播过|追过|放过|在看|那[个部期集]|这[个部期集]|[一哪]部|'
    r'电视剧|电影|剧集|影片|综艺|讲的是|讲述|说的是|关于|帮忙|找一下|帮我找|'
    r'[的里是讲在和有与了那]',
  );
  static final _words = RegExp(r'[\p{L}\p{N}]+', unicode: true);
  static String _kind(String text) {
    if (RegExp('综艺|真人秀|脱口秀').hasMatch(text)) return 'variety';
    if (RegExp('电影|影片|片\$').hasMatch(text)) return 'movie';
    if (RegExp('剧集|剧\$').hasMatch(text)) return 'series';
    return '';
  }

  static CinemaHistoryQuery? parse(String raw) {
    final text = cinemaIdentityTypography(
      raw,
    ).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    final joined = text.replaceAll(' ', '');
    final unfinished = _unfinished.hasMatch(joined);
    if (!unfinished && !_intent.hasMatch(joined)) return null;
    final clues = _words
        .allMatches(text.replaceAll(_fillers, ' '))
        .map((m) => m[0]!)
        .where((term) => term.isNotEmpty)
        .take(12)
        .toSet();
    return CinemaHistoryQuery._(unfinished, _kind(text), clues);
  }

  List<CinemaHistory> matches(Iterable<CinemaHistory> history) {
    final hits = <({CinemaHistory item, int score})>[];
    for (final item in history) {
      if (item.positionSeconds <= 0 ||
          unfinished &&
              item.durationSeconds > 0 &&
              item.positionSeconds >= item.durationSeconds - 8) {
        continue;
      }
      final title = item.title;
      if (kind.isNotEmpty && _kind(title.category) != kind) continue;
      var score = 0;
      if (clues.isNotEmpty) {
        final episode =
            item.episodeIndex >= 0 &&
                item.routeIndex >= 0 &&
                item.routeIndex < title.routes.length
            ? title.routes[item.routeIndex].episodes.elementAtOrNull(
                item.episodeIndex,
              )
            : null;
        final names = [
          title.title,
          title.aliases,
          episode?.name,
          for (final variant in item.variants) variant.title,
        ].whereType<String>().map(cinemaPunctuationKey).toList();
        final summary = [
          title.actors,
          title.director,
          title.genres,
          title.year,
          title.description.substring(
            0,
            title.description.length.clamp(0, 4096),
          ),
        ].map(cinemaPunctuationKey).toList();
        var matched = 0;
        for (final clue in clues) {
          if (names.any((term) => term.contains(clue))) {
            score += 4;
            matched++;
          } else if (clue.length >= 2 &&
              summary.any((term) => term.contains(clue))) {
            score += 2;
            matched++;
          }
        }
        if (matched == 0 ||
            (matched * 2 < clues.length) ||
            (matched * 2 == clues.length && score < 4)) {
          continue;
        }
      }
      hits.add((item: item, score: score));
    }
    hits.sort(
      (a, b) => b.score.compareTo(a.score) != 0
          ? b.score.compareTo(a.score)
          : b.item.updatedAt.compareTo(a.item.updatedAt),
    );
    return hits.map((hit) => hit.item).toList();
  }
}
