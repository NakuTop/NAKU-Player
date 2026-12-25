import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'cinema_media_identity.dart';
import 'cinema_models.dart';

/// Bounded directory hints. Only a work digest, public upload ID and expiry
/// are kept. A successful lookup must still pass identity and media checks.
class CinemaPublicVideoIndex {
  CinemaPublicVideoIndex([this._location])
    : _schedule = _QuerySchedule(Duration.zero);

  // Public search is shared across windows, even when browsing privately.
  // Private lookups share only timing and cooldown, never catalogue records.
  static final _production = _QuerySchedule(const Duration(milliseconds: 1950));
  CinemaPublicVideoIndex.private() : _location = null, _schedule = _production;
  static final shared = CinemaPublicVideoIndex._productionIndex();
  CinemaPublicVideoIndex._productionIndex()
    : _schedule = _production,
      _location = (() async => File(
        '${(await getApplicationCacheDirectory()).path}/naku-public-video-v1.json',
      ));
  final Future<File> Function()? _location;
  final _records = <String, (String, int)>{};
  Future<void>? _loaded;
  Future<void> _writing = Future.value();
  final _QuerySchedule _schedule;
  bool get limited => _schedule.limited;
  Duration get retryIn => _schedule.retryIn;
  void pause([Duration? delay]) => _schedule.pause(delay);

  // Keep compact public labels in memory only. A hit cannot authorize play:
  // the upload, episode, rights, and actual video are verified downstream.
  final _recent = <String, (DateTime, List<Map<String, dynamic>>)>{};
  Future<List<Map<String, dynamic>>> listings(
    Map<String, String> request,
    Future<List<Map<String, dynamic>>> Function() load, {
    required bool Function() cancelled,
  }) async {
    final key = jsonEncode([
      for (final k in request.keys.toList()..sort()) [k, request[k]],
    ]);
    List<Map<String, dynamic>>? read() {
      final cached = _recent[key];
      if (cached == null || !cached.$1.isAfter(DateTime.now())) return null;
      return cached.$2;
    }

    if (cancelled()) return const [];
    final cached = read();
    if (cached != null) return cached;
    final done = Completer<void>();
    final last = _schedule.tail;
    _schedule.tail = done.future;
    try {
      await last;
      if (cancelled()) return const [];
      // A previous copy may have completed while this request waited.
      final previous = read();
      if (previous != null) return previous;
      if (limited) return const [];
      final delay = _schedule.next.difference(DateTime.now());
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (limited || cancelled()) return const [];
      _schedule.sent(DateTime.now());
      final items = await load();
      if (cancelled() || limited) return const [];
      final ttl = items.isEmpty
          ? const Duration(seconds: 45)
          : const Duration(minutes: 15);
      _recent.remove(key);
      if (_recent.length >= 64) _recent.remove(_recent.keys.first);
      _recent[key] = (DateTime.now().add(ttl), items);
      return items;
    } finally {
      done.complete();
    }
  }

  String _key(CinemaTitle work, bool film) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            film,
            work.doubanId,
            work.imdbId,
            cinemaCatalogYear(work.year),
            cinemaPunctuationKey(work.title),
          ]),
        ),
      )
      .toString();

  // A remembered single upload is never treated as an entire season.
  // Revalidate each upload and episode ordinal before offering it again.
  final _episodes = <String, (DateTime, List<String>)>{};

  List<String> episodes(CinemaTitle work) {
    final row = _episodes[_key(work, false)];
    return row != null && row.$1.isAfter(DateTime.now()) ? row.$2 : const [];
  }

  void rememberEpisodes(CinemaTitle work, Iterable<String> ids) {
    final checked = ids
        .where((s) => RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(s))
        .toSet()
        .take(3)
        .toList();
    if (checked.isEmpty) return;
    final key = _key(work, false);
    _episodes.remove(key);
    if (_episodes.length >= 128) _episodes.remove(_episodes.keys.first);
    _episodes[key] = (
      DateTime.now().add(const Duration(hours: 6)),
      List.unmodifiable(checked),
    );
  }

  Future<void> _load() async {
    if (_location == null) return;
    try {
      final file = await _location();
      if (!await file.exists() || await file.length() > 32768) return;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final entry in data.entries.take(128)) {
        final value = entry.value;
        if (value is! List ||
            value.length != 2 ||
            value.first is! String ||
            value.last is! int ||
            value.last <= now ||
            value.last > now + const Duration(days: 7).inMilliseconds ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(entry.key) ||
            !RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(value.first)) {
          continue;
        }
        _records[entry.key] = (value.first as String, value.last as int);
      }
    } catch (_) {
      // A cache failure never blocks discovery.
    }
  }

  Future<String?> lookup(CinemaTitle work, bool film) async {
    await (_loaded ??= _load());
    final entry = _records[_key(work, film)];
    return entry != null && entry.$2 > DateTime.now().millisecondsSinceEpoch
        ? entry.$1
        : null;
  }

  Future<void> remember(CinemaTitle work, bool film, String upload) async {
    if (!RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(upload)) return;
    await (_loaded ??= _load());
    final key = _key(work, film);
    final existing = _records[key];
    if (existing != null &&
        existing.$1 == upload &&
        existing.$2 > DateTime.now().millisecondsSinceEpoch) {
      return;
    }
    _records.remove(key);
    if (_records.length >= 128) _records.remove(_records.keys.first);
    _records[key] = (
      upload,
      DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch,
    );
    if (_location == null) return;
    await (_writing = _writing.then((_) async {
      try {
        final file = await _location();
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.$pid.tmp');
        await temp.writeAsString(
          jsonEncode(_records.map((k, v) => MapEntry(k, [v.$1, v.$2]))),
        );
        await temp.rename(file.path);
      } catch (_) {
        // Retain only the in-memory copy.
      }
    }));
  }
}

class _QuerySchedule {
  _QuerySchedule(this.interval);
  final Duration interval;
  Future<void> tail = Future.value();
  DateTime next = DateTime.fromMillisecondsSinceEpoch(0);
  final _recentStarts = <DateTime>[];
  void sent(DateTime now) {
    if (interval == Duration.zero) return;
    // A direct match stays fast. Sustained browsing and long alias chains
    // share one budget. Cached results and cancelled cards cost no slots.
    _recentStarts.removeWhere(
      (t) => now.difference(t) >= const Duration(seconds: 45),
    );
    _recentStarts.add(now);
    final sustained = _recentStarts.length >= 5;
    next = now.add(sustained ? const Duration(milliseconds: 6200) : interval);
  }

  DateTime? _blocked;
  Duration get retryIn {
    final delay = _blocked?.difference(DateTime.now()) ?? Duration.zero;
    return delay.isNegative ? Duration.zero : delay;
  }

  bool get limited => retryIn > Duration.zero;
  void pause(Duration? retry) {
    const fallback = Duration(minutes: 5);
    final delay = retry != null && retry > fallback ? retry : fallback;
    if (delay > retryIn) _blocked = DateTime.now().add(delay);
  }
}
