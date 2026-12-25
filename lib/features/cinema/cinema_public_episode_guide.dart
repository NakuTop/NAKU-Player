import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_public_work.dart';

// Keep the boundaries: "The Bridge" must not match "The Bridges".
final _separators = RegExp(r'[\p{P}\p{Z}\s]+', unicode: true);
String _words(String name) => cinemaIdentityTypography(
  name,
).toLowerCase().replaceAll(_separators, ' ').trim();

typedef _Series = ({
  String imdb,
  String original,
  String year,
  int season,
  Set<String> names,
});

_Series? _identify(CinemaTitle work) {
  if (parseCinemaDoubanId(work.doubanId).isEmpty ||
      !cinemaCanFindPublicSeries(work)) {
    return null;
  }
  final year = cinemaCatalogYear(work.year);
  final name = cinemaCleanWorkTitle(cinemaPublicQueryTitle(work), year);
  final label = cinemaSeasonName(name);
  final stored = work.originalReference?.season;
  if (stored != null && label != null && stored != label.number) return null;
  final season = label?.number ?? stored ?? 1;
  if (season < 1 || season > 99) return null;

  // The enriched Douban card puts the original title first. Never search
  // arbitrary aliases or send the full title record to the directory.
  final alias = work.aliases.split(RegExp(r'\s+[/／]\s+')).first.trim();
  final original = alias.isEmpty ? name : alias;
  final originalSeason = cinemaSeasonName(original);
  if (originalSeason != null && originalSeason.number != season) return null;
  final query = originalSeason?.work ?? original;
  final imdb = work.subtitleImdbId;
  final canSearch =
      cinemaPublicName(original) &&
      cinemaPublicName(query) &&
      _words(query).length >= 2;
  if (imdb.isEmpty && !canSearch) return null;
  return (
    imdb: imdb,
    original: canSearch ? query : '',
    year: year,
    season: season,
    names: {_words(label?.work ?? name), if (canSearch) _words(query)}
      ..removeWhere((s) => s.length < 2),
  );
}

final _season = RegExp(
  r'^(?:第\s*([一二三四五六七八九十两0-9]+)\s*季|(?:s|season)\s*(\d{1,2}))(?= |e\d)',
);
final _number = RegExp(r'^(?:第\s*(\d+)\s*[集话回]|(?:e|ep|episode)\s*(\d+)) ');
final _extra = RegExp(
  r'预告|花絮|混剪|解说|剪辑|影评|插曲|原声|主题曲|片段|片头|片尾|讲解|游戏|音乐|合集|全集|(?:^| )(?:ost|review|reaction|trailer|clip|remix|recap)(?: |$)',
);

Iterable<({String episode, int? number, bool tagged})> _parts(
  _Series series,
  String title,
) sync* {
  if (title.length > 300) return;
  final words = _words(title);
  if (_extra.hasMatch(words)) return;
  for (final name in series.names) {
    if (!words.startsWith('$name ')) continue;
    var rest = words.substring(name.length).trim();
    final season = _season.firstMatch(rest);
    if (season != null) {
      if (cinemaSeasonNumber(season[1] ?? season[2]!) != series.season) {
        continue;
      }
      rest = rest.substring(season.end).trim();
    }
    final tag = _number.firstMatch(rest);
    final number = tag == null ? null : int.tryParse(tag[1] ?? tag[2]!);
    if (tag != null) rest = rest.substring(tag.end).trim();
    if (rest.length < 2 || !RegExp(r'\p{L}', unicode: true).hasMatch(rest)) {
      continue;
    }
    yield (episode: rest, number: number, tagged: season != null);
  }
}

bool cinemaMayHavePublicEpisode(CinemaTitle work, String title) {
  final series = _identify(work);
  return series != null && _parts(series, title).isNotEmpty;
}

typedef _Episode = ({int season, int number});
typedef _Json = Map<String, dynamic>;

/// TVmaze (https://www.tvmaze.com/api, CC BY-SA). Match a single upload
/// only to a real, uniquely named episode. No fabricated missing episodes.
class CinemaPublicEpisodeGuide {
  CinemaPublicEpisodeGuide._(this._series, this._byName);
  final _Series _series;
  final Map<String, List<_Episode>> _byName;

  int? match({required String title}) {
    final matches = <int>{};
    for (final part in _parts(_series, title)) {
      final candidates = _byName[part.episode];
      if (candidates == null || (!part.tagged && candidates.length != 1)) {
        continue;
      }
      final item = candidates
          .where((e) => e.season == _series.season)
          .singleOrNull;
      if (item == null || (part.number != null && item.number != part.number)) {
        continue;
      }
      matches.add(item.number);
    }
    return matches.singleOrNull;
  }

  static Future<CinemaPublicEpisodeGuide?> lookup(
    CinemaTitle work, {
    required http.Client client,
    bool Function()? cancelled,
    Future<void>? abortTrigger,
  }) async {
    final series = _identify(work);
    if (series == null || cancelled?.call() == true) return null;
    final stop = Completer<void>();
    void abort() {
      if (!stop.isCompleted) stop.complete();
    }

    abortTrigger?.then((_) => abort());
    final api = _TVMaze(client, stop, cancelled);
    try {
      final guide = await api.find(series).timeout(const Duration(seconds: 6));
      return api.stopped ? null : guide;
    } on Exception {
      // Missing, throttled, malformed or timed out: keep other sources.
      return null;
    } finally {
      abort();
    }
  }
}

// TVmaze permits at least 20 calls per 10 seconds. Limit the whole isolate
// below that threshold, never queuing an extra request in the playback path.
final _requests = <DateTime>[];
DateTime? _pauseUntil;

class _TVMaze {
  _TVMaze(this.client, this.stop, this.cancelled);
  final http.Client client;
  final Completer<void> stop;
  final bool Function()? cancelled;
  bool get stopped => stop.isCompleted || cancelled?.call() == true;
  static const _host = 'api.tvmaze.com';
  static const _missingId = Object();

  Future<Object?> _get(String path, [Map<String, String>? query]) async {
    final now = DateTime.now();
    _requests.removeWhere((t) => now.difference(t).inSeconds >= 10);
    if (stopped ||
        _requests.length >= 16 ||
        _pauseUntil?.isAfter(now) == true) {
      throw const FormatException();
    }
    _requests.add(now);
    final req =
        http.AbortableRequest(
            'GET',
            Uri.https(_host, path, query),
            abortTrigger: stop.future,
          )
          ..followRedirects = false
          ..headers['User-Agent'] = 'NAKUPlayer';
    final res = await client.send(req);
    if (res.statusCode != 200) {
      await res.stream.listen(null).cancel();
      if (res.statusCode == 404 && path == '/lookup/shows') {
        return _missingId;
      }
      if (res.statusCode == 429) {
        final delay = int.tryParse(res.headers['retry-after'] ?? '') ?? 30;
        _pauseUntil = DateTime.now().add(
          Duration(seconds: delay.clamp(30, 86400)),
        );
      }
      if (res.statusCode == 301 && path == '/lookup/shows') {
        final target = Uri.tryParse(res.headers['location'] ?? '');
        if (target != null &&
            target.scheme == 'https' &&
            target.host == _host &&
            target.userInfo.isEmpty &&
            target.port == 443 &&
            !target.hasQuery &&
            !target.hasFragment &&
            RegExp(r'^/shows/[1-9]\d{0,8}$').hasMatch(target.path)) {
          return _get(target.path, {'embed': 'episodes'});
        }
      }
      throw const FormatException();
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in res.stream) {
      if (stopped || data.length + chunk.length > 3 * 1024 * 1024) {
        throw const FormatException();
      }
      data.add(chunk);
    }
    return jsonDecode(utf8.decode(data.takeBytes()));
  }

  Future<CinemaPublicEpisodeGuide?> find(_Series series) async {
    _Json? show;
    if (series.imdb.isNotEmpty) {
      final row = await _get('/lookup/shows', {'imdb': series.imdb});
      if (row != _missingId) {
        if (row is! _Json) return null;
        final ids = row['externals'];
        if (ids is! _Json || ids['imdb'] != series.imdb) return null;
        show = row;
      }
    }
    // Only an explicit 404 can fall through from IMDb to title matching.
    if (show == null) {
      if (series.original.isEmpty) return null;
      final rows = await _get('/search/shows', {'q': series.original});
      if (rows is! List) return null;
      show = rows
          .whereType<_Json>()
          .map((row) => row['show'])
          .whereType<_Json>()
          .where(
            (s) =>
                _words(textValue(s['name'])) == _words(series.original) &&
                (series.season > 1 || _year(s['premiered']) == series.year),
          )
          .singleOrNull;
      if (show == null) return null;
      final ids = show['externals'];
      if (series.imdb.isNotEmpty &&
          ids is _Json &&
          ids['imdb'] != null &&
          ids['imdb'] != series.imdb) {
        return null;
      }
    }
    final id = intValue(show['id']);
    final premiere = _year(show['premiered']);
    if (id < 1 ||
        premiere == null ||
        premiere.compareTo(series.year) > 0 ||
        (series.season == 1 && premiere != series.year)) {
      return null;
    }
    final embedded = show['_embedded'];
    final episodes = embedded is _Json && embedded['episodes'] is List
        ? embedded['episodes']
        : await _get('/shows/$id/episodes');
    if (episodes is! List) return null;
    final byName = <String, List<_Episode>>{};
    final numbers = <int>{};
    String? firstYear;
    for (final row in episodes.whereType<_Json>()) {
      if (row['type'] != 'regular') continue;
      final season = intValue(row['season']);
      final number = intValue(row['number']);
      if (season < 1 || number < 1) continue;
      if (season == series.season) {
        if (!numbers.add(number)) return null;
        if (number == 1) firstYear = _year(row['airdate']);
      }
      final name = _words(textValue(row['name']));
      if (name.isEmpty || RegExp(r'^(?:tba|tbd|episode \d+)$').hasMatch(name)) {
        continue;
      }
      (byName[name] ??= []).add((season: season, number: number));
    }
    if (firstYear != series.year || byName.isEmpty) return null;
    return CinemaPublicEpisodeGuide._(series, byName);
  }
}

String? _year(Object? date) => date is String
    ? RegExp(r'^(\d{4})-\d{2}-\d{2}$').firstMatch(date)?.group(1)
    : null;
