part of 'cinema_cloud_index.dart';

/// Only a public catalogue lead survives the process. Reopening always
/// lists the share again and checks the requested file, track and read grant.
class CloudSeasonLibrary {
  CloudSeasonLibrary(this._location);
  final Future<File> Function() _location;
  static Future<File> localFile() async => File(
    '${(await getApplicationSupportDirectory()).path}/naku_quark_seasons_v1.json',
  );
  Future<void> _tail = Future.value();
  static const _ttl = Duration(days: 14);
  static const _maxEntries = 128;
  static const _perWork = 4;
  static const _maxBytes = 512 * 1024;
  static final _identifier = RegExp(r'^[\w-]{5,64}$');
  static final _unsafe = RegExp(
    r'[\x00-\x1f/@?#=&\\]|https?:|提取码|密码|访问码|口令|验证码|cookie|password|token|passcode|(?:[a-z0-9_-]{32,})',
    caseSensitive: false,
  );

  // An edition separator is not a link. Only normalize it between two
  // known video tags, keeping all other separators subject to _unsafe.
  static final _editionSeparator = RegExp(
    r'\b(4k|2160p|uhd|dv|hdr10|hdr|sdr) *[&/] *(?=(?:4k|2160p|uhd|dv|hdr10|hdr|sdr)\b)',
    caseSensitive: false,
  );
  static final _year = RegExp(r'^(?:18|19|20)\d\d$');
  static final _parts = RegExp(
    r'第\s*[一二三四五六七八九十百0-9]+\s*[季集部]|[上下]半?部|特典|特辑|幕后|番外|剧集|电视剧|全\s*\d+\s*集|'
    r'(?<![a-z])(?:bonus|clips?|deleted|behind|interview|making[ ._-]?of|season|episode|part|disc|cd|pt|s\d+e\d+)(?![a-z])',
    caseSensitive: false,
  );

  bool _eligible(OriginalWork w) =>
      w.show == null &&
      (w.series
          ? w.season! > 0 && (w.episode ?? 0) > 0
          : w.episode == null &&
                w.episodeCount <= 1 &&
                w.years.every(_year.hasMatch)) &&
      w.keys.isNotEmpty &&
      (w.years.isNotEmpty ||
          w.doubanId.trim().isNotEmpty ||
          w.imdbId.trim().isNotEmpty);

  static bool _singleFilm(String value) =>
      !cloudNonFeature(value) &&
      !_parts.hasMatch(value) &&
      originalEpisode(value) == (season: null, episode: null);

  // "Part" in a bilingual, dated sequel is part of the official title.
  // Only remove that one token for the split-file check, never a separate
  // part marker or a season/episode suffix. Keep the original media path.
  static bool _movieFile(OriginalWork work, String path) {
    if (_singleFilm(path)) return true;
    final leaf = path.split('/').last;
    final ordinal = RegExp(
      r'\bpart[ ._-]+(?:one|two|three|four|five|six|seven|eight|nine|ten|[ivx]+)\b',
      caseSensitive: false,
    );
    if (!ordinal.hasMatch(leaf) ||
        !cloudBilingualPart(
          work,
          leaf.replaceFirst(
            RegExp(r'^(?:top\s*)?\d{3}[.、]\s*', caseSensitive: false),
            '',
          ),
          tagged: true,
        )) {
      return false;
    }
    return _singleFilm(
      path.substring(0, path.length - leaf.length) +
          leaf.replaceFirst(ordinal, ''),
    );
  }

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
    if (!await file.exists() || await file.length() > _maxBytes) return [];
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

  // The same public collection can hold more than one movie. Use identical
  // evidence when updating a lead and when looking it up after a restart.
  static bool _sameWork(Map row, OriginalWork work, Set<String> keys) {
    if ((row['movie'] == true) == work.series ||
        row['season'] != work.season ||
        row['years'] is! List ||
        row['titles'] is! List ||
        !(row['titles'] as List).any(keys.contains)) {
      return false;
    }
    bool conflict(String key, String value) =>
        row[key] != null && value.isNotEmpty && row[key] != _hash(value);
    if (conflict('db', work.doubanId) || conflict('im', work.imdbId)) {
      return false;
    }
    final years = (row['years'] as List).whereType<String>().toSet();
    if (work.years.isNotEmpty && years.isNotEmpty) {
      return years.any(work.years.contains);
    }
    return (work.doubanId.isNotEmpty && row['db'] == _hash(work.doubanId)) ||
        (work.imdbId.isNotEmpty && row['im'] == _hash(work.imdbId));
  }

  static int _rank(Map row, int? episode) {
    final bucket = row['sizeClass'];
    // Inspected coverage of this episode outranks an unrelated UHD season.
    // Within that scope, try UHD before any faster or previously seen disc.
    final quality = row['bluRay1080'] == true ? 0 : 40000;
    final displayed = row['displayed'] == (episode ?? 0) ? 20000 : 0;
    if (episode == null) {
      final small = bucket is int && bucket >= 0 && bucket < 1000
          ? 1000 - bucket
          : 0;
      return quality + displayed + (row['cropped'] == true ? 0 : 1000) + small;
    }
    final members = row['episodes'];
    if (members is! List) return 0;
    final known = members
        .whereType<int>()
        .where((n) => n > 0 && n < 10000)
        .toSet();
    return (known.contains(episode) ? 100000 : 0) + quality + displayed + known.length;
  }

  // Keep different versions when available. A second mirror of the same
  // encode can have exactly the same slow MP4 tail. Never trade away a
  // known episode just to diversify the backup.
  static List<Map> _ranked(List<Map> rows, int? episode) {
    final ranks = {for (final r in rows) r: _rank(r, episode)};
    final ordered = rows.toList()
      ..sort((a, b) => ranks[b]!.compareTo(ranks[a]!));
    if (ordered.length < 3 || ordered.first['sizeClass'] == null) {
      return ordered;
    }
    final needEpisode = episode != null && ranks[ordered.first]! >= 100000;
    final alternate = ordered.indexWhere(
      (r) =>
          r['sizeClass'] != null &&
          r['sizeClass'] != ordered.first['sizeClass'] &&
          (!needEpisode || ranks[r]! >= 100000),
      1,
    );
    if (alternate > 1) ordered.insert(1, ordered.removeAt(alternate));
    return ordered;
  }

  Future<void> markDisplayed(OriginalWork work, CloudShare hit, DateTime now) {
    if (!hit.fromSeasonLibrary) return remember(work,hit,now,displayed:true);
    // Keep the persisted title, aliases and IDs. A reopened directory may
    // have been found from a weaker, partially populated identity.
    return _run((file) async {
      final rows = await _read(file,now);
      final keys = work.keys.map(_hash).toSet();
      final old = rows.where((row) => row['directory']==hit.link.pathSegments.last &&
          _sameWork(row, work, keys)).firstOrNull;
      if (old == null) return;
      old['displayed'] = work.episode ?? 0;
      old['at'] = now.millisecondsSinceEpoch;
      rows.remove(old);
      rows.insert(0, old);
      await _write(file,rows);
    });
  }

  Future<void> remember(OriginalWork work, CloudShare hit, DateTime now,
      {bool displayed = false}) async {
    final link = hit.link;
    final scope = hit.localWork ?? work;
    // Genre lists often contain '/' and made a verified movie disappear
    // on a cold reopen. Retain no such fields, paths or arbitrary URL text.
    final label = hit.title
        .replaceFirst(
          RegExp(r'(?:【[\u3400-\u9fff]{2,6}(?:/[\u3400-\u9fff]{2,6}){1,5}】)+$'),
          '',
        )
        .replaceAllMapped(_editionSeparator, (m) => '${m[1]} ')
        .trim();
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
        !_safeText(label)) {
      return;
    }
    if (!work.series) {
      // A repeat visit with fewer IDs must not overwrite a stronger identity.
      if (hit.fromSeasonLibrary ||
          hit.seasonEpisodes.isNotEmpty ||
          hit.level == 0 ||
          !_singleFilm(hit.title)) {
        return;
      }
      final hint = cloudFilmHint(work, {'note': label}, quark: true);
      if (hint == null || hint.level == 0) return;
    }
    final verified = hit.files.where((f) {
      if (f.resolve == null || f.manualOnly || f.verifiedSize.isEmpty) {
        return false;
      }
      if (work.series) return true;
      if (f.needsIdentity || !_movieFile(scope, f.path)) return false;
      return f.folderBased ||
          CinemaCloudIndex.matches(scope, f.path, tagged4K: true, listingTitle: hit.title);
    });
    if (verified.isEmpty) return;
    // A coarse bucket makes alternate encodes distinguishable. Do not
    // persist paths, exact sizes, file fingerprints or signed grants.
    final buckets =
        verified
            .where((f) => f.size > 0 && !f.supplemental)
            .map((f) => f.size ~/ 1000000000)
            .toList()
          ..sort();
    final pack =
        hit.seasonEpisodes.length > 1 &&
        hit.seasonEpisodes.contains(work.episode);
    if (work.series && !pack && !cloudSeasonDirectory(scope, hit.title)) return;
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
      if (!work.series) 'movie': true,
      if (buckets.isNotEmpty) 'sizeClass': buckets.first,
      if (verified.every((f) => f.bluRay1080))
        'bluRay1080': true
      else if (!work.series && verified.every((f) => (f.video?.width ?? 0) < 3840))
        'cropped': true,
      'season': work.season,
      'episodes': ids,
      'title': label,
      'titles': work.keys.take(16).map(_hash).toList(),
      if (names.isNotEmpty) 'alias': names.first,
      'years': work.years.take(6).toList(),
      if (work.doubanId.isNotEmpty) 'db': _hash(work.doubanId),
      if (work.imdbId.isNotEmpty) 'im': _hash(work.imdbId),
    };
    await _run((file) async {
      final rows = await _read(file, now);
      final keys = work.keys.map(_hash).toSet();
      bool same(Map row) => _sameWork(row, work, keys);
      final old = rows.where((r) => r['directory'] == entry['directory'] && same(r)).firstOrNull;
      if (displayed) {
        entry['displayed'] = work.episode ?? 0;
      } else if (old?['displayed'] is int) {
        entry['displayed'] = old!['displayed'];
      }
      rows.removeWhere((r) => r['directory'] == entry['directory'] && same(r));
      rows.insert(0, entry);
      final peers = rows.where(same).toList();
      if (peers.length > _perWork) {
        // Reserve room for the best two, then favor recently working mirrors.
        final keep = {
          ..._ranked(peers, work.episode).take(2),
          ...peers,
        }.take(_perWork).toSet();
        rows.removeWhere((r) => same(r) && !keep.contains(r));
      }
      if (rows.length > _maxEntries) rows.length = _maxEntries;
      await _write(file, rows);
    });
  }

  Future<void> _write(File file, List<Map> rows) async {
    // Never generate a file our own reader will reject.
    var bytes = utf8.encode(jsonEncode(rows));
    while (bytes.length > _maxBytes && rows.isNotEmpty) {
      rows.length = rows.length * 3 ~/ 4;
      bytes = utf8.encode(jsonEncode(rows));
    }
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.$pid.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
  }


  Future<List<CloudShare>> recall(OriginalWork work, DateTime now) async {
    if (!_eligible(work)) return [];
    final movie = !work.series;
    final keys = work.keys.map(_hash).toSet();
    final result = <Map, CloudShare>{};
    await _run((file) async {
      for (final r in await _read(file, now)) {
        final id = r['directory'], title = r['title'], alias = r['alias'];
        if (id is! String ||
            !_identifier.hasMatch(id) ||
            title is! String ||
            !_safeText(title) ||
            r['episodes'] is! List ||
            (movie &&
                ((r['episodes'] as List).isNotEmpty || !_singleFilm(title))) ||
            !_sameWork(r, work, keys)) {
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
          actors: work.actors,
          season: work.season,
          episode: work.episode,
          episodeCount: work.episodeCount,
          doubanId: work.doubanId,
          imdbId: work.imdbId,
        );
        final hint = cloudFilmHint(scope, {'note': title}, quark: true);
        if (hint == null ||
            (movie && hint.level == 0) ||
            originalEpisode(title).episode != null) {
          continue;
        }
        result[r] = CloudShare(
          '夸克',
          title,
          Uri.https('pan.quark.cn', '/s/$id'),
          '',
          level: hint.level,
          rank: _rank(r, work.episode),
          localWork: scope,
        )..played = r['displayed'] == (work.episode ?? 0);
      }
    });
    return _ranked(
      result.keys.toList(),
      work.episode,
    ).take(2).map((r) => result[r]!).toList();
  }
}
