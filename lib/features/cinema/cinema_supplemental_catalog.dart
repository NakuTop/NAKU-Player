import 'dart:async';

import 'package:dio/dio.dart';

import 'cinema_catalog_categories.dart';
import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_public_work.dart';
import 'cinema_repository.dart';

// Only these endpoint paths were observed to honor both wd and year. Other
// servers can silently return a full page of today's titles for every search.
const _catalogues = {
  'ffzy5.tv/api.php/provide/vod',
  'api.juliang.live/api/provide/vod',
  'hhzyapi.com/api.php/provide/vod',
  'jszyapi.com/api.php/provide/vod',
  'api.dyttcj.com/api.php/provide/vod',
  'lzzyapi.com/api.php/provide/vod/from/lzm3u8',
  'ikunzyapi.com/api.php/provide/vod/from/ikm3u8/at/json',
};

Uri? _endpoint(CinemaSource source) {
  if (!source.enabled ||
      !source.searchable ||
      source.kind != CinemaSourceKind.maccms) {
    return null;
  }
  final uri = Uri.tryParse(source.url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return _catalogues.contains(
        '${uri.host}${uri.path}'.replaceFirst(RegExp(r'/$'), ''),
      )
      ? uri
      : null;
}

final _extras = RegExp(
  r'解说|解說|影评|影評|片段|花絮|预告|預告|访谈|訪談|剪辑|剪輯|抢先看|音乐视频|'
  r'\b(?:review|trailer|recap|teaser|commentary)\b',
  caseSensitive: false,
);
final _credit = RegExp(r'^[\p{L}][\p{L} .·•-]{1,34}$', unicode: true);
final _han = RegExp(r'[\u3400-\u9fff]');
final _token = RegExp(r'[\p{L}\p{N}]+', unicode: true);

Iterable<String> _credits(String value) => value
    .split(RegExp(r'[,，、;；/|]'))
    .map((name) => name.trim())
    .where(
      (name) =>
          _credit.hasMatch(name) &&
          cinemaPublicName(name) &&
          !const {
            '不详',
            '未知',
            '佚名',
            '无名',
            '暂无',
            'unknown',
            'none',
          }.contains(name.toLowerCase()),
    )
    .take(8);

Iterable<String> _names(CinemaTitle work) sync* {
  yield cinemaProviderWorkTitle(work.title, work.year, work.category);
  if (!cinemaPublicName(work.aliases.replaceAll('/', ' '))) return;
  for (final label in cinemaTitleAliases(work.aliases)) {
    final name = label
        .replaceFirst(RegExp(r'[(（](?:港|台|香港|台湾|大陆|中国大陆|日本|原名)[）)]$'), '')
        .trim();
    if (cinemaPublicName(name)) yield name;
  }
}

// Request a bounded subset of one premiere year. Fragments are retrieval
// hints only; the complete original metadata is checked again on every row.
List<String> _hints(CinemaTitle work) {
  final hints = <String>{};
  final names = _names(work).toList();
  final main = cinemaSeasonName(names.first)?.work ?? names.first;
  final tokens =
      _token
          .allMatches(main)
          .map((m) => m[0]!)
          .where((s) => s.length > 1)
          .toList()
        ..sort((a, b) => b.length.compareTo(a.length));
  // Keep the ordinal for numbered features. A broad prefix often fills
  // the first page with other installments or unrelated short videos.
  if (RegExp(r'[一-龥][0-9]{1,4}$').hasMatch(main)) hints.add(main);
  if (tokens.isNotEmpty) {
    final text = tokens.first;
    if (_han.hasMatch(text) && text.length > 2) {
      hints.add(text.substring(0, text.length > 6 ? 3 : 2));
    } else {
      hints.add(text);
    }
  } else if (main.length == 1 && _han.hasMatch(main)) {
    hints.add(main);
  }
  for (final label in names.skip(1).where(_han.hasMatch)) {
    hints.add(label);
  }
  if (tokens.length > 1) hints.add(tokens[1]);
  if (tokens.isNotEmpty &&
      tokens.first.length >= 4 &&
      _han.hasMatch(tokens.first)) {
    hints.add(tokens.first.substring(tokens.first.length - 2));
  }
  hints.addAll(names.skip(1));
  return hints.where((q) => q.length <= 60 && cinemaPublicName(q)).toList();
}

Set<String> _keys(CinemaTitle work) =>
    {for (final name in _names(work)) cinemaWorkTitleKey(name, work.year)}
      ..remove('');

bool _validRoute(CinemaRoute route) => route.episodes.any((ep) {
  if (!ep.isDirect) return false;
  final uri = Uri.tryParse(ep.url);
  return uri != null &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      const {'https', 'http'}.contains(uri.scheme);
});

class _Identity {
  _Identity(this.work)
    : year = cinemaCatalogYear(work.year),
      names = _keys(work),
      directors = _credits(work.director).map(cinemaPunctuationKey).toSet(),
      cast = _credits(work.actors).map(cinemaPunctuationKey).toSet(),
      film = cinemaCanFindArchiveMovie(work),
      subject = parseCinemaDoubanId(work.doubanId),
      imdb = parseCinemaImdbId(work.imdbId);
  final CinemaTitle work;
  final String year, subject, imdb;
  final Set<String> names, directors, cast;
  final bool film;

  CinemaTitle? match(CinemaTitle item) {
    if (item.id.isEmpty ||
        year != cinemaCatalogYear(item.year) ||
        _extras.hasMatch('${item.title} ${item.category} ${item.remarks}') ||
        cinemaIsShortDrama(item, const {}) ||
        !(film
            ? cinemaCanFindArchiveMovie(item)
            : cinemaCanFindPublicSeries(item)) ||
        !item.routes.any(_validRoute)) {
      return null;
    }
    final otherSubject = parseCinemaDoubanId(item.doubanId);
    final otherImdb = parseCinemaImdbId(item.imdbId);
    if (subject.isNotEmpty &&
            otherSubject.isNotEmpty &&
            subject != otherSubject ||
        imdb.isNotEmpty && otherImdb.isNotEmpty && imdb != otherImdb) {
      return null;
    }
    final season = cinemaSeasonName(work.title)?.number;
    final otherSeason = cinemaSeasonName(item.title)?.number;
    if ((season ?? 1) != (otherSeason ?? 1)) return null;
    final sameSubject = subject.isNotEmpty && subject == otherSubject;
    final sameId = sameSubject || film && imdb.isNotEmpty && imdb == otherImdb;
    final exactName = names.intersection(_keys(item)).isNotEmpty;
    if (!sameId && !exactName) return null;
    final otherDirectors = _credits(
      item.director,
    ).map(cinemaPunctuationKey).toSet();
    final agreedDirector = directors.any(otherDirectors.contains);
    final sharedCast = _credits(
      item.actors,
    ).map(cinemaPunctuationKey).toSet().intersection(cast);
    if (!sameId &&
        directors.isNotEmpty &&
        otherDirectors.isNotEmpty &&
        !agreedDirector &&
        sharedCast.isEmpty) {
      return null;
    }
    // A common subject can also belong to a bonus edition or an anthology.
    if (!exactName && !(sameId && (agreedDirector || sharedCast.length >= 2))) {
      return null;
    }
    if (cinemaSamePlaybackWork(work, item)) return item;
    // Feed back the confirmed alternative name, preserving the provider's
    // actual title, source, episode list and stream addresses.
    if (!sameId && !agreedDirector && sharedCast.length < 2) return null;
    final linked = item.copyWith(
      aliases: [
        work.title,
        if (item.aliases.isNotEmpty) item.aliases,
      ].join(' / '),
    );
    return cinemaSamePlaybackWork(work, linked) ? linked : null;
  }
}

/// One instance belongs to one detail page. Never queries beyond the user's
/// enabled native providers. Closing the page aborts outstanding requests.
class CinemaSupplementalCatalog {
  CinemaSupplementalCatalog({
    required Iterable<CinemaSource> sources,
    required this.repository,
    this.timeout = const Duration(seconds: 8),
  }) : _sources = List.of(sources);

  final List<CinemaSource> _sources;
  final CinemaRepository repository;
  final Duration timeout;
  final _pending = <CancelToken>{};
  bool _closed = false;

  void close() {
    _closed = true;
    for (final token in _pending.toList()) {
      token.cancel();
    }
  }

  Future<List<CinemaTitle>> search(
    CinemaTitle work, {
    bool Function()? cancelled,
    void Function(List<CinemaTitle>)? onBatch,
    Iterable<CinemaTitle> known = const [],
  }) async {
    bool active() => !_closed && cancelled?.call() != true;
    if (!active() ||
        !(cinemaCanFindArchiveMovie(work) || cinemaCanFindPublicSeries(work))) {
      return [];
    }
    final providers = <String, CinemaSource>{};
    for (final source in _sources) {
      final uri = _endpoint(source);
      if (uri != null) providers.putIfAbsent(uri.host, () => source);
    }
    if (providers.isEmpty ||
        (work.sourceId != 'douban-discovery' &&
            !providers.values.any((s) => s.id == work.sourceId))) {
      return [];
    }
    final match = _Identity(work);
    final hints = _hints(work);
    if (hints.isEmpty) return [];
    final seen = {work.key, ...known.map((value) => value.key)};
    final found = <CinemaTitle>[];
    final watch = Stopwatch()..start();
    final queue = <(CinemaSource, String)>[];
    final fallback = <(CinemaSource, String)>[];
    for (final entry in providers.entries) {
      final source = entry.value;
      if (entry.key == 'lzzyapi.com') {
        // This directory supports searching credits as well as title.
        final person = [
          ..._credits(work.director),
          ..._credits(work.actors),
        ].firstOrNull;
        if (person != null) {
          queue.insert(0, (source, person));
          fallback.add((source, hints.first));
          continue;
        }
      }
      queue.add((source, hints.first));
      if (hints.length > 1) fallback.add((source, hints[1]));
    }
    var requests = 0;
    Future<void> run(List<(CinemaSource, String)> jobs) async {
      int next = 0;
      Future<void> worker() async {
        while (active() &&
            next < jobs.length &&
            requests < 10 &&
            found.length < 3) {
          final remaining = timeout - watch.elapsed;
          if (remaining <= Duration.zero) return;
          final (source, query) = jobs[next++];
          final token = CancelToken();
          _pending.add(token);
          final uri = Uri.parse(
            source.url,
          ).replace(queryParameters: {'wd': query, 'year': match.year});
          final limit = remaining < const Duration(milliseconds: 3200)
              ? remaining
              : const Duration(milliseconds: 3200);
          final batch = <CinemaTitle>[];
          requests++;
          try {
            // Use the one-page cancellable reader; search() would recursively
            // expand our short retrieval clue into unrelated aliases/pages.
            final result = await repository
                .probeCatalogue(source.copyWith(url: uri.toString()), token)
                .timeout(limit);
            if (!active() || watch.elapsed >= timeout) return;
            for (final item in result.items.take(50)) {
              if (item.sourceId != source.id || seen.contains(item.key)) {
                continue;
              }
              final accepted = match.match(item);
              if (accepted == null) continue;
              seen.add(item.key);
              batch.add(accepted);
              if (batch.length >= 2) break;
            }
          } on Exception {
            // A failed directory must not invalidate results from other ones.
          } finally {
            token.cancel();
            _pending.remove(token);
          }
          if (active() && batch.isNotEmpty) {
            found.addAll(batch);
            onBatch?.call(List.unmodifiable(batch));
          }
        }
      }

      await Future.wait(
        List.generate(jobs.length.clamp(0, 3), (_) => worker()),
      );
    }

    await run(queue);
    if (active() && found.isEmpty) await run(fallback);
    return active() ? found : [];
  }
}
