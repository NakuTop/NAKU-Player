import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../services/network/macos_system_proxy.dart';
import 'cinema_archive_media.dart';
import 'cinema_media_identity.dart';
import 'cinema_original_match.dart';

/// A public catalogue file with verified byte access. Dimensions are metadata,
/// not a decoded resolution. Keep the canonical URL, never the CDN redirect.
typedef CinemaArchiveFilm = ({
  String identifier,
  String title,
  String year,
  String fileName,
  Uri videoUrl,
  Uri detailsUrl,
  int width,
  int height,
  int bytes,
});

const _licenses = {
  'http://creativecommons.org/publicdomain/mark/1.0/',
  'https://creativecommons.org/publicdomain/mark/1.0/',
  'http://creativecommons.org/publicdomain/zero/1.0/',
  'https://creativecommons.org/publicdomain/zero/1.0/',
};

// Archive sometimes serializes singleton metadata as a one-element list.
// Mixed licence lists and look-alike URLs must not pass the allowlist.
bool _publicDomain(Object? value) {
  if (value is List && value.length == 1) value = value.single;
  if (value is! String) return false;
  return _licenses.contains(value.endsWith('/') ? value : '$value/');
}

final _omit = RegExp(
  r'(?<![a-z])(?:teaser|scene|clip|review|soundtrack|interview|bonus|excerpt|featurette|compilation|promo)(?![a-z])|解说|預告|片段|混剪|剪辑|访谈|幕后',
  caseSensitive: false,
);
bool _extra(String s) => originalExcludedRelease(s) || _omit.hasMatch(s);
final _technical = RegExp(
  r'(?:[ ._\-()\[\]]+(?:[0-9]{3,4}[pi]|[0-9]{3,4}[x×][0-9]{3,4}|f?hd|bdrip|[xh]\.?26[45]|hevc|avc|av1|web[ .-]?dl|bluray|dvd(?:rip)?|(?:digitally[ ._-])?(?:restored|remastered)|修复版))+[)\]]*$',
  caseSensitive: false,
);
final _yearSuffix = RegExp(r'[ ._()\[\]-]+((?:18|19|20)\d{2})[)\]]*$');

final _yearPrefix = RegExp(
  r'^(?:\(((?:18|19|20)\d{2})\)|\[((?:18|19|20)\d{2})\])[ ._-]*',
);
final _altTitle = RegExp(
  r'\s+(?:/|\||-|—|aka|a\.k\.a\.)\s+|\s*[（(]',
  caseSensitive: false,
);

String _cleanName(String text, String year) {
  final clean = cinemaIdentityTypography(
    text,
  ).trim().replaceFirst(_technical, '');
  final suffix = _yearSuffix.firstMatch(clean);
  final start = _yearPrefix.firstMatch(clean);
  final from = start != null && (start[1] ?? start[2]) == year ? start.end : 0;
  final to = suffix != null && suffix[1] == year ? suffix.start : clean.length;
  return from < to ? clean.substring(from, to) : clean;
}

class _Movie {
  _Movie(this.year, this.imdb, this.names);
  final String year;
  final String imdb;
  final List<String> names;
  late final keys = names
      .map((name) => cinemaPunctuationKey(_cleanName(name, year)))
      .toSet();

  bool _matchesName(String text) {
    final clean = _cleanName(text, year);
    if (keys.contains(cinemaPunctuationKey(clean))) return true;
    // Accept the original name alongside a translation only if both are
    // recognized whole names. A label such as "title (sequel)" still fails.
    for (final split in _altTitle.allMatches(clean)) {
      final a = cinemaPunctuationKey(clean.substring(0, split.start));
      final b = cinemaPunctuationKey(clean.substring(split.end));
      if (a != b &&
          a.length >= 2 &&
          b.length >= 2 &&
          keys.contains(a) &&
          keys.contains(b)) {
        return true;
      }
    }
    return false;
  }

  Uri get searchUri {
    final titles = names
        .map((n) {
          final text = n
              .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
              .trim();
          return 'title:"$text"';
        })
        .join(' OR ');
    final permissions = _licenses
        .map((url) => 'licenseurl:"$url"')
        .join(' OR ');
    return Uri.https('archive.org', '/advancedsearch.php', {
      'q': 'mediatype:movies AND ($titles) AND year:$year AND ($permissions)',
      'fl[]': ['identifier', 'title', 'year', 'date', 'licenseurl'],
      'rows': '24',
      'sort[]': 'downloads desc',
      'output': 'json',
    });
  }

  // Archive search indexes a year for some dated originals whose item
  // metadata has only "date". Never substitute the date of upload.
  bool _sameYear(Map row) {
    if (row['year'] != null) return row['year'].toString() == year;
    final date = row['date'];
    if (date is! String ||
        !date.startsWith('$year-') ||
        !RegExp(
          r'^\d{4}-\d{2}-\d{2}(?:T\d{2}:\d{2}:\d{2}Z)?$',
        ).hasMatch(date)) {
      return false;
    }
    return DateTime.tryParse(
          date,
        )?.toIso8601String().startsWith(date.substring(0, 10)) ??
        false;
  }

  bool matches(Map row) {
    final title = row['title'];
    return title is String &&
        title.length <= 240 &&
        !_extra(title) &&
        _sameYear(row) &&
        _publicDomain(row['licenseurl']) &&
        _matchesName(title);
  }

  Iterable<String> ids(Object? result) sync* {
    if (result is! Map || result['response'] is! Map) return;
    final rows = result['response']['docs'];
    if (rows is! List) return;
    final seen = <String>{};
    for (final row in rows.take(24).whereType<Map>()) {
      final id = row['identifier'];
      if (id is String &&
          RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,99}$').hasMatch(id) &&
          !_extra(id) &&
          matches(row) &&
          seen.add(id)) {
        yield id;
      }
    }
  }

  CinemaArchiveFilm? file(String id, Object? data) {
    if (data is! Map || data['metadata'] is! Map) return null;
    final meta = data['metadata'] as Map;
    if (!matches(meta)) return null;
    if (imdb.isNotEmpty) {
      final claimed = [
        meta['imdb'],
        meta['imdb-id'],
        meta['imdb_id'],
      ].join(' ');
      if (RegExp(
        r'\btt\d{6,10}\b',
      ).allMatches(claimed).any((m) => m[0] != imdb)) {
        return null;
      }
    }
    // Shared parser enforces item identity, visibility, original files and
    // escaped Archive-only paths. A directory title never vouches for a file.
    for (final v in cinemaArchiveVideos((id: id, file: null), data)) {
      if (v.width < 240 ||
          v.height < 160 ||
          v.width >= 3840 ||
          v.height >= 2160 ||
          v.size < 8 << 20 ||
          v.seconds < 600 ||
          v.seconds > 8 * 3600 ||
          _extra(v.file) ||
          originalQualityLabel(v.file)) {
        continue;
      }
      final file = v.file.split('/').last;
      if (!_matchesName(file.substring(0, file.lastIndexOf('.')))) {
        continue;
      }
      return (
        identifier: id,
        title: meta['title'] as String,
        year: year,
        fileName: v.file,
        videoUrl: Uri.parse(v.title.routes.single.episodes.single.url),
        detailsUrl: Uri.https('archive.org', '/details/$id'),
        width: v.width,
        height: v.height,
        bytes: v.size,
      );
    }
    return null;
  }
}

bool _isVideo(String file, Uint8List head) {
  final ext = file.split('.').last.toLowerCase();
  if (ext == 'mkv' || ext == 'webm') {
    return ByteData.sublistView(head).getUint32(0) == 0x1a45dfa3;
  }
  return String.fromCharCodes(head, 4, 8) == 'ftyp';
}

// Reuse only a successfully probed redirect. Store canonical URLs in the
// library so a temporary CDN location cannot outlive a playback session.
final _locations = <Uri, ({Uri location, DateTime until, int revision})>{};

void _rememberLocation(Uri canonical, Uri location) {
  if (_locations.length >= 16) _locations.remove(_locations.keys.first);
  _locations[canonical] = (
    location: location,
    until: DateTime.now().add(const Duration(minutes: 3)),
    revision: MacOSSystemProxy.revision,
  );
}

Future<Uri> cinemaArchivePlaybackLocation(Uri canonical) async {
  final entry = _locations[canonical];
  if (entry != null &&
      entry.revision == MacOSSystemProxy.revision &&
      entry.until.isAfter(DateTime.now())) {
    return entry.location;
  }
  final item = cinemaArchiveItem(canonical.toString());
  if (item == null ||
      item.file == null ||
      !canonical.path.startsWith('/download/')) {
    throw const FormatException('公开片库文件地址无效');
  }
  // Reopen the same item, not the first result for a possibly ambiguous name.
  final data = await loadCinemaArchiveJson(
    Uri.https('archive.org', '/metadata/${item.id}'),
  );
  if (data is! Map ||
      data['metadata'] is! Map ||
      !_publicDomain(data['metadata']['licenseurl'])) {
    throw const FormatException('公开片库版本不可用');
  }
  final video = cinemaArchiveVideos(item, data).firstOrNull;
  if (video == null || video.size < 64) {
    throw const FormatException('公开片库文件已变更');
  }
  final origin = CinemaArchiveOrigin(canonical, video.size);
  final client = origin.client();
  try {
    final bytes = BytesBuilder(copy: false);
    final response = await origin.range(client, 0, 64);
    await for (final chunk in response.timeout(const Duration(seconds: 6))) {
      if (bytes.length + chunk.length > 64) {
        throw const FormatException('视频响应无效');
      }
      bytes.add(chunk);
    }
    if (bytes.length != 64 || !_isVideo(video.file, bytes.takeBytes())) {
      throw const FormatException('视频文件头无效');
    }
    final location = origin.verifiedLocation!;
    _rememberLocation(canonical, location);
    return location;
  } finally {
    client.close(force: true);
  }
}

/// Fallback only for identified movies. One catalogue query, at most four
/// item lookups, two probes concurrently. UHD uses CinemaArchiveIndex.
class CinemaArchiveFilms {
  CinemaArchiveFilms({
    this.fetch = loadCinemaArchiveJson,
    this.createClient,
    this.timeout = const Duration(seconds: 28),
  });

  final Future<Object?> Function(Uri) fetch;
  final HttpClient Function()? createClient;
  final Duration timeout;
  final _cancel = <void Function()>{};
  bool _closed = false;

  void close() {
    _closed = true;
    for (final stop in _cancel.toList()) {
      stop();
    }
  }

  Future<List<CinemaArchiveFilm>> search({
    required String title,
    required String year,
    Iterable<String> aliases = const [],
    String imdbId = '',
    bool Function()? cancelled,
  }) async {
    if (_closed ||
        cancelled?.call() == true ||
        title.trim().isEmpty ||
        !RegExp(r'^(?:18|19|20)\d{2}$').hasMatch(year) ||
        int.parse(year) > DateTime.now().year) {
      return const [];
    }
    final names = [title, ...aliases.take(12)]
        .map((n) => n.trim())
        .where(
          (n) =>
              n.length <= 120 &&
              !n.contains('://') &&
              !RegExp(r'[\x00-\x1f]').hasMatch(n) &&
              !_extra(n) &&
              RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(n),
        )
        .toSet()
        .take(5)
        .toList();
    if (names.isEmpty || names.first != title.trim()) return const [];

    final movie = _Movie(year, imdbId, names);
    final clients = <HttpClient>{};
    final results = <CinemaArchiveFilm>[];
    final done = Completer<void>();
    void stop() {
      if (!done.isCompleted) done.complete();
    }

    bool active() => !done.isCompleted && !_closed && cancelled?.call() != true;
    _cancel.add(stop);
    final limit = Timer(timeout, stop);
    Timer? grace;

    Future<Object?> read(Uri uri) async {
      try {
        return await fetch(uri);
      } on IOException {
        if (!active()) return null;
      } on TimeoutException {
        if (!active()) return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 320));
      return active() ? fetch(uri) : null;
    }

    Future<void> inspect(String id) async {
      try {
        final data = await read(Uri.https('archive.org', '/metadata/$id'));
        if (!active()) return;
        final file = movie.file(id, data);
        if (file == null) return;
        final origin = CinemaArchiveOrigin(file.videoUrl, file.bytes);
        final client = createClient?.call() ?? origin.client();
        clients.add(client);
        try {
          // Reject soft HTML errors, truncated responses and non-seekable
          // servers even when the catalogue advertises a video.
          for (final start in [0, file.bytes ~/ 2]) {
            if (!active()) return;
            final response = await origin.range(client, start, start + 64);
            final mime = response.headers.contentType?.mimeType;
            if (mime != null &&
                !mime.startsWith('video/') &&
                mime != 'application/octet-stream' &&
                mime != 'application/x-matroska') {
              return;
            }
            final bytes = BytesBuilder(copy: false);
            await for (final chunk in response) {
              if (bytes.length + chunk.length > 64) return;
              bytes.add(chunk);
            }
            if (bytes.length != 64 ||
                start == 0 && !_isVideo(file.fileName, bytes.takeBytes())) {
              return;
            }
          }
          if (!active()) return;
          final location = origin.verifiedLocation;
          if (location != null) _rememberLocation(file.videoUrl, location);
          results.add(file);
          grace ??= Timer(const Duration(milliseconds: 450), stop);
        } finally {
          if (clients.remove(client)) client.close(force: true);
        }
      } on Exception {
        // A stale Archive item must not hide the next verified match.
      } on StateError {
        // An in-flight redirect can outlive the owning player's HTTP client.
        if (active()) rethrow;
      }
    }

    Future<void> run() async {
      try {
        final response = await read(movie.searchUri);
        if (!active()) return;
        final ids = movie.ids(response).take(4).iterator;
        Future<void> work() async {
          while (active() && results.isEmpty && ids.moveNext()) {
            await inspect(ids.current);
          }
        }

        await Future.wait([work(), work()]);
      } on Exception {
        // Leave the existing catalogue unchanged when Archive is unavailable.
      }
    }

    try {
      // Keep the loser observed when the deadline or a new title wins.
      await Future.any([run(), done.future]);
      if (_closed || cancelled?.call() == true) return const [];
      results.sort(
        (a, b) => (b.width * b.height).compareTo(a.width * a.height),
      );
      return List.unmodifiable(results);
    } finally {
      stop();
      limit.cancel();
      grace?.cancel();
      _cancel.remove(stop);
      for (final client in clients) {
        client.close(force: true);
      }
      clients.clear();
    }
  }
}
