import 'dart:async';
import 'cinema_archive_media.dart';
import 'cinema_bluray.dart';
import 'cinema_original_match.dart';

final _identifier = RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,99}$');
final _excluded = RegExp(
  r'(?<![a-z])(?:trailer|teaser|sample|scene|clip|review|soundtrack|interview|extras?|bonus|featurette|ai[ ._-]*(?:4k|remaster|enhance|upscale)|upscal\w*)(?![a-z])|预告|解说|花絮|升频|混剪|修复片段',
  caseSensitive: false,
);

/// The search result locates a folder, never a playable file. The folder
/// can contain trailers, different movies and several episodes.
List<OriginalEdition> archiveOriginals(
  OriginalWork work,
  String id,
  Object? json,
) {
  if (!_identifier.hasMatch(id) || json is! Map || json['metadata'] is! Map) {
    return const [];
  }
  final fields = json['metadata'] as Map;
  final claimed = RegExp(
    r'\btt\d{6,10}\b',
  ).firstMatch([fields['imdb'], fields['imdb_id']].join(' '))?[0];
  if (claimed != null && work.imdbId.isNotEmpty && claimed != work.imdbId) {
    return const [];
  }
  final verified = claimed != null && claimed == work.imdbId;
  if (_excluded.hasMatch(fields['title']?.toString() ?? '') ||
      RegExp(
        r'(?:AI|artificial intelligence).{0,20}(?:upscal|enhanc)|upscal.{0,25}\bAI\b',
        caseSensitive: false,
      ).hasMatch((fields['description'] ?? '').toString())) {
    return const [];
  }
  final result = <OriginalEdition>[];
  for (final v in cinemaArchiveVideos((id: id, file: null), json)) {
    final disc =
        cinemaBluRayFrame(v.width, v.height) &&
        cinemaBluRayMember(v.file, listing: fields['title']?.toString() ?? '');
    if (v.seconds < (work.series ? 300 : 2400) ||
        v.size < 64 << 20 ||
        !disc && !cinemaUhdFrame(v.width, v.height) ||
        v.size * 8 / v.seconds > 500000000 ||
        _excluded.hasMatch(v.file) ||
        originalExcludedRelease(v.file)) {
      continue;
    }
    final file = v.file.split('/').last;
    final identity = disc ? cinemaBluRayIdentity(file) : file;
    if (work.matchRelease(
          identity,
          tagged4K: true,
          verifiedIdentity: verified,
        ) !=
        false) {
      continue;
    }
    final link = Uri.parse(v.title.routes.single.episodes.single.url);
    result.add(
      OriginalEdition.fromOnline(
        file,
        OriginalOnline(
          OriginalTransport.archive,
          link,
          seconds: v.seconds,
          discCandidate: disc,
          source: 'Internet Archive',
        ),
        size: v.size,
      ),
    );
  }
  result.sort(
    (a, b) => a.bluRay1080 != b.bluRay1080
        ? (a.bluRay1080 ? 1 : -1)
        : (a.size * b.online!.seconds).compareTo(b.size * a.online!.seconds),
  );
  return result;
}

/// Share search responses across episodes, never a chosen file. All operations
/// are metadata-only and kept outside the torrent completion barrier.
class CinemaArchiveIndex {
  CinemaArchiveIndex({this.fetch = loadCinemaArchiveJson});
  final Future<Object?> Function(Uri uri) fetch;
  static final instance = CinemaArchiveIndex();
  final _requests = <Uri, ({DateTime at, Future<Object?> value})>{};
  final _active = <Future<void>>{};
  Future<Object?> _read(Uri uri) {
    final now = DateTime.now();
    final known = _requests[uri];
    if (known != null &&
        now.difference(known.at) < const Duration(minutes: 4)) {
      return known.value;
    }
    if (_requests.length >= 36) _requests.remove(_requests.keys.first);
    Future<Object?> request() async {
      while (_active.length >= 4) {
        await Future.any(_active);
      }
      final slot = Completer<void>();
      _active.add(slot.future);
      try {
        return await fetch(uri).timeout(const Duration(seconds: 12));
      } catch (_) {
        if (_requests[uri]?.at == now) _requests.remove(uri);
        return null;
      } finally {
        _active.remove(slot.future);
        slot.complete();
      }
    }

    final value = request();
    _requests[uri] = (at: now, value: value);
    return value;
  }

  Future<void> search(
    OriginalWork work,
    void Function(OriginalEdition) onMatch, {
    required bool Function() current,
  }) async {
    if (work.names.isEmpty) return;
    final selected = <String>{};
    final candidates = <String>{};
    final names = <String>{
      ...work.names.where((s) => RegExp('[a-zA-Z]').hasMatch(s)).take(2),
      ...work.names
          .where((s) => RegExp(r'[\u3400-\u9fffぁ-ヿ가-힣]').hasMatch(s))
          .take(1),
      work.names.first,
    };
    await Future.wait([
      for (final name in names.take(3))
        () async {
          final clean = name
              .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
              .trim();
          if (clean.isEmpty || clean.length > 150 || !current()) return;
          final query = Uri.https('archive.org', '/advancedsearch.php', {
            'q':
                'mediatype:movies AND title:"$clean" AND (title:2160p OR title:4K OR title:"4 K" OR subject:2160p OR subject:4K OR title:bluray OR title:"Blu-ray" OR subject:bluray OR title:BDRemux OR title:BDRip)',
            'fl[]': ['title', 'identifier'],
            'sort[]': 'downloads desc',
            'rows': '24',
            'output': 'json',
          });
          final data = await _read(query);
          if (!current() || data is! Map || data['response'] is! Map) return;
          final docs = data['response']['docs'];
          if (docs is! List) return;
          final reads = <Future<void>>[];
          // Preserve original popularity within each tier and the read budget.
          final rows = docs.whereType<Map>();
          bool uhd(Map doc) =>
              originalQualityLabel(doc['title']?.toString() ?? '');
          for (final doc
              in rows.where(uhd).followedBy(rows.where((d) => !uhd(d)))) {
            final id = doc['identifier'], title = doc['title'];
            if (id is! String ||
                title is! String ||
                !_identifier.hasMatch(id) ||
                _excluded.hasMatch(title)) {
              continue;
            }
            if (work.series && work.show == null) {
              final scope = RegExp(
                r'\bS(\d+)\s*E(\d+)\b',
                caseSensitive: false,
              ).firstMatch(title);
              if (scope != null &&
                  (int.tryParse(scope[1]!) != work.season ||
                      int.tryParse(scope[2]!) != work.episode)) {
                continue;
              }
            }
            if (candidates.length >= 6 || reads.length >= 4) break;
            if (!candidates.add(id)) continue;
            reads.add(() async {
              final data = await _read(
                Uri.https('archive.org', '/metadata/$id'),
              );
              if (!current()) return;
              for (final edition in archiveOriginals(work, id, data)) {
                if (selected.length >= 5) return;
                if (selected.add(edition.hash)) onMatch(edition);
              }
            }());
          }
          await Future.wait(reads);
        }(),
    ]);
  }
}
