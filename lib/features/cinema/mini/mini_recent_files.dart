import '../cinema_original_match.dart';

/// One instance per authenticated Mini connection. Tickets never leave memory.
/// The host owns playback permission and still authorizes every open. Its idle
/// lease lasts 15 minutes; stop advertising an old response well before that.
class MiniRecentFiles {
  MiniRecentFiles({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;
  final _entries =
      <({OriginalWork work, OriginalEdition file, DateTime until})>[];

  static bool same(OriginalWork a, OriginalWork b) {
    if (a.keys.isEmpty ||
        b.keys.isEmpty ||
        a.names.isEmpty ||
        b.names.isEmpty ||
        a.season != b.season ||
        a.episode != b.episode ||
        a.imdbId.isNotEmpty && b.imdbId.isNotEmpty && a.imdbId != b.imdbId ||
        a.doubanId.isNotEmpty &&
            b.doubanId.isNotEmpty &&
            a.doubanId != b.doubanId ||
        a.years.isNotEmpty &&
            b.years.isNotEmpty &&
            !a.years.any(b.years.contains)) {
      return false;
    }
    if (a.show != null || b.show != null) return a.key == b.key;
    final corroborated =
        a.doubanId.isNotEmpty && a.doubanId == b.doubanId ||
        a.imdbId.isNotEmpty && a.imdbId == b.imdbId;
    if (a.series && (a.episode == null || a.episode! < 1)) return false;
    if (corroborated && a.keys.any(b.keys.contains)) return true;
    if (a.years.isEmpty || b.years.isEmpty) return false;
    if (a.series)
      return a.key == b.key && a.imdbId == b.imdbId && a.doubanId == b.doubanId;
    // The same feature can be represented by one localized name on the
    // first visit and many aliases on the next. Never join on a stray alias.
    final key = originalNameKey(a.names.first);
    return key.runes.length >= 2 &&
        key == originalNameKey(b.names.first) &&
        a.years.length == 1 &&
        b.years.length == 1 &&
        a.years.single == b.years.single;
  }

  void clear() => _entries.clear();

  void discard(String? ticket) {
    _entries.removeWhere((r) => r.file.online?.miniTicket == ticket);
  }

  void remember(
    OriginalWork work,
    OriginalEdition file, {
    bool played = false,
  }) {
    final online = file.online;
    if (online == null ||
        online.miniTicket == null ||
        online.miniSupplemental ||
        !played && !online.miniVerified ||
        !same(work, work)) {
      return;
    }
    _entries.removeWhere((r) => same(work, r.work) && file.hash == r.file.hash);
    _entries.insert(0, (
      work: work,
      file: file,
      until: _clock().add(const Duration(minutes: 10)),
    ));
    if (_entries.length > 24) _entries.removeLast();
  }

  List<OriginalEdition> recall(OriginalWork work) {
    final now = _clock();
    _entries.removeWhere((r) => !r.until.isAfter(now));
    final files = matching(work, _entries, (r) => r.work).map((r) => r.file);
    // Blu-ray fallbacks arrive last. A reverse-insertion snapshot must
    // not hide a verified UHD ticket for the very same episode.
    return [
      ...files.where((file) => !file.bluRay1080),
      ...files.where((file) => file.bluRay1080),
    ].take(3).toList();
  }

  static List<T> matching<T>(
    OriginalWork work,
    Iterable<T> entries,
    OriginalWork Function(T) scope,
  ) {
    final matches = entries.where((r) => same(work, scope(r))).toList();
    // A sparse card must not bridge conflicting same-year remakes.
    for (final field in <String Function(OriginalWork)>[
      (w) => w.imdbId,
      (w) => w.doubanId,
    ]) {
      if (matches
              .map((r) => field(scope(r)))
              .where((s) => s.isNotEmpty)
              .toSet()
              .length >
          1) {
        return <T>[];
      }
    }
    return matches;
  }
}
