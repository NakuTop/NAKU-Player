part of 'cinema_cloud_index.dart';

/// Only a public catalogue lead survives the process. Reopening always
/// lists the share again and checks the new episode, track and read grant.
class CloudSeasonLibrary {
  CloudSeasonLibrary(this._location);
  final Future<File> Function() _location;
  static Future<File> localFile() async => File(
    '${(await getApplicationSupportDirectory()).path}/naku_quark_seasons_v1.json',
  );
  Future<void> _tail = Future.value();
  static const _ttl = Duration(days: 14);
  static const _maxEntries = 48;
  static final _identifier = RegExp(r'^[\w-]{5,64}$');
  static final _unsafe = RegExp(
    r'[\x00-\x1f/@?#=&\\]|https?:|提取码|密码|访问码|口令|验证码|cookie|password|token|passcode|(?:[a-z0-9_-]{32,})',
    caseSensitive: false,
  );

  bool _eligible(OriginalWork w) =>
      w.show == null &&
      (w.season ?? 0) > 0 &&
      (w.episode ?? 0) > 0 &&
      w.keys.isNotEmpty &&
      (w.years.isNotEmpty || w.doubanId.isNotEmpty || w.imdbId.isNotEmpty);

  // Serialise partial results from simultaneous searches. Never delay a
  // successful playback on a disk write or let a bad cache break discovery.
  Future<void> _run(Future<void> Function(File) operation) {
    return _tail = _tail.then((_) async {
      try {
        await operation(await _location());
      } catch (_) {
        // A read-only or absent cache leaves live catalogue search intact.
      }
    });
  }

  Future<void> clear() => _run((file) async {
    if (await file.exists()) await file.delete();
  });

  Future<List<Map>> _read(File file, DateTime now) async {
    if (!await file.exists() || await file.length() > 512 * 1024) return [];
    try {
      final rows = jsonDecode(await file.readAsString());
      if (rows is! List) return [];
      return rows
          .whereType<Map>()
          .where((r) {
            final stamp = r['at'];
            return stamp is int &&
                stamp <= now.millisecondsSinceEpoch &&
                stamp > now.subtract(_ttl).millisecondsSinceEpoch;
          })
          .take(_maxEntries)
          .toList();
    } on FormatException {
      return [];
    }
  }

  static bool _safeText(String value) =>
      value.isNotEmpty && value.length <= 200 && !_unsafe.hasMatch(value);

  Future<void> remember(OriginalWork work, CloudShare hit, DateTime now) async {
    final link = hit.link;
    if (!_eligible(work) ||
        hit.code.isNotEmpty ||
        link.hasQuery ||
        link.hasFragment ||
        link.userInfo.isNotEmpty ||
        link.scheme != 'https' ||
        link.host != 'pan.quark.cn' ||
        link.port != 443 ||
        link.pathSegments.length != 2 ||
        link.pathSegments.first != 's' ||
        !_identifier.hasMatch(link.pathSegments.last) ||
        !_safeText(hit.title) ||
        !hit.files.any(
          (f) =>
              f.resolve != null && !f.manualOnly && f.verifiedSize.isNotEmpty,
        )) {
      return;
    }
    final scope = hit.localWork ?? work;
    final pack =
        hit.seasonEpisodes.length > 1 &&
        hit.seasonEpisodes.contains(work.episode);
    if (!pack && !cloudSeasonDirectory(scope, hit.title)) return;
    // Enriched metadata often arrives after a cold Chinese-only query.
    // Preserve the other title when the same listing explicitly spells it
    // out. The first cold open must not depend on metadata arriving again.
    final names = scope.names.where(
      (n) =>
          n.isNotEmpty &&
          _safeText(n) &&
          hit.title.toLowerCase().contains(n.toLowerCase()) &&
          RegExp(r'[a-zA-Z]').hasMatch(n),
    );
    final ids =
        hit.seasonEpisodes.where((e) => e >= 1 && e <= 9999).take(512).toList()
          ..sort();
    final entry = {
      'at': now.millisecondsSinceEpoch,
      'directory': link.pathSegments.last,
      'season': work.season,
      'episodes': ids,
      'title': hit.title,
      'titles': work.keys.take(16).map(_hash).toList(),
      if (names.isNotEmpty) 'alias': names.first,
      'years': work.years.take(6).toList(),
      if (work.doubanId.isNotEmpty) 'db': _hash(work.doubanId),
      if (work.imdbId.isNotEmpty) 'im': _hash(work.imdbId),
    };
    await _run((file) async {
      final rows = await _read(file, now);
      rows.removeWhere(
        (r) =>
            r['directory'] == entry['directory'] && r['season'] == work.season,
      );
      rows.insert(0, entry);
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.$pid.tmp');
      await tmp.writeAsString(
        jsonEncode(rows.take(_maxEntries).toList()),
        flush: true,
      );
      await tmp.rename(file.path);
    });
  }

  Future<List<CloudShare>> recall(OriginalWork work, DateTime now) async {
    if (!_eligible(work)) return [];
    final keys = work.keys.map(_hash).toSet();
    final result = <CloudShare>[];
    await _run((file) async {
      for (final r in await _read(file, now)) {
        final id = r['directory'], title = r['title'], alias = r['alias'];
        if (r['season'] != work.season ||
            id is! String ||
            !_identifier.hasMatch(id) ||
            title is! String ||
            !_safeText(title) ||
            r['episodes'] is! List ||
            r['titles'] is! List ||
            r['years'] is! List ||
            !(r['titles'] as List).any(keys.contains)) {
          continue;
        }
        bool conflict(String key, String value) =>
            r[key] != null && value.isNotEmpty && r[key] != _hash(value);
        if (conflict('db', work.doubanId) || conflict('im', work.imdbId)) {
          continue;
        }
        final years = (r['years'] as List).whereType<String>().toSet();
        final sharedId =
            (work.doubanId.isNotEmpty && r['db'] == _hash(work.doubanId)) ||
            (work.imdbId.isNotEmpty && r['im'] == _hash(work.imdbId));
        if (!sharedId && !years.any(work.years.contains)) continue;
        if (work.years.isNotEmpty &&
            years.isNotEmpty &&
            !years.any(work.years.contains)) {
          continue;
        }
        final scope = OriginalWork(
          names: [
            ...work.names,
            if (alias is String &&
                _safeText(alias) &&
                !work.keys.contains(originalNameKey(alias)))
              alias,
          ],
          years: work.years,
          season: work.season,
          episode: work.episode,
          episodeCount: work.episodeCount,
          doubanId: work.doubanId,
          imdbId: work.imdbId,
        );
        final hint = cloudFilmHint(scope, {'note': title}, quark: true);
        if (hint == null || originalEpisode(title).episode != null) continue;
        final known = (r['episodes'] as List)
            .whereType<int>()
            .where((n) => n > 0 && n < 10000)
            .toSet();
        final rank = (known.contains(work.episode) ? 10000 : 0) + known.length;
        result.add(
          CloudShare(
            '夸克',
            title,
            Uri.https('pan.quark.cn', '/s/$id'),
            '',
            level: hint.level,
            rank: rank,
            localWork: scope,
          ),
        );
      }
    });
    result.sort((a, b) => b.rank.compareTo(a.rank));
    return result.take(2).toList();
  }
}
