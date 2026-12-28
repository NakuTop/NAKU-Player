import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals, setEquals;

import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_seasons.dart';

typedef CinemaBroadcastSlot = ({
  String day,
  String issue,
  String part,
  String edition,
  double seconds,
});
typedef CinemaBroadcastMatch = ({
  CinemaBroadcastSlot? slot,
  String section,
  bool needsDuration,
});

/// A programme calendar is shared by the picker, playback and failover. Only
/// evidence for the same work, season and year is eligible.
class CinemaShowCalendar {
  CinemaShowCalendar._(
    this.slots,
    this.latest,
    this.partial,
    this.completeDays,
  );
  final List<CinemaBroadcastSlot> slots;
  final int latest;
  final bool partial;
  final Set<String> completeDays;
  CinemaBroadcastSlot? get latestMain =>
      slots.where((s) => s.edition == '正片').firstOrNull;

  // Keep the public programme, never signed playback URLs or account state.
  Map<String, dynamic> toJson() => {
    'version': 1,
    'partial': partial,
    'completeDays': completeDays.toList(),
    'rows': [
      for (final slot in slots)
        {
          'issue': int.parse(slot.issue),
          'date': slot.day,
          'half': slot.part,
          'edition': slot.edition,
          'seconds': slot.seconds,
        },
    ],
  };

  int revision = 0;
  static int _generation = 0;
  static final _updates = StreamController<CinemaShowCalendar>.broadcast();
  static Stream<CinemaShowCalendar> get updates => _updates.stream;
  static final _calendars = <(String, String), CinemaShowCalendar>{};
  static final _durations = <String, double>{};
  // Title metadata is immutable. A long programme guide can consult this
  // key thousands of times while ranking the same set of sources.
  static final _keys = Expando<(String, String)>();
  static (String, String) key(CinemaTitle title) => _keys[title] ??= (
    cinemaWorkTitleKey(
      title.title.replaceFirst(cinemaVarietyEdition, ''),
      title.year,
    ),
    title.year,
  );
  static CinemaShowCalendar? of(CinemaTitle title) => _calendars[key(title)];
  static void register(CinemaTitle title, Map data) {
    final raw = data['rows'];
    if (raw is! List || raw.isEmpty) return;
    final k = key(title), old = _calendars[k];
    final partial = data['partial'] == true;
    final slots = <(String, String, String, String), CinemaBroadcastSlot>{
      if (partial && old != null)
        for (final s in old.slots) (s.issue, s.day, s.part, s.edition): s,
    };
    final completeDays = <String>{
      if (partial && old != null) ...old.completeDays,
    };
    final archived = data['completeDays'];
    final savedDays =
        partial && old == null && data['version'] == 1 && archived is List
        ? archived.whereType<String>().toSet()
        : const <String>{};
    for (final row in raw.whereType<Map>()) {
      final issue = row['issue'],
          day = textValue(row['date']).replaceAll('-', ''),
          part = textValue(row['half']),
          edition = textValue(row['edition']);
      if (issue is! int ||
          issue <= 0 ||
          edition.isEmpty ||
          edition.length > 32 ||
          row['half'] is! String ||
          !RegExp(
            r'^20\d\d(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])$',
          ).hasMatch(day) ||
          !const {'', '上', '中', '下'}.contains(part))
        continue;
      final id = ('$issue', day, part, edition);
      if (!partial || savedDays.contains(day)) completeDays.add(day);
      final seconds = double.tryParse(row['seconds'].toString()) ?? 0;
      slots[id] = (
        day: day,
        issue: '$issue',
        part: part,
        edition: edition,
        seconds: seconds.isFinite && seconds > 0
            ? seconds
            : slots[id]?.seconds ?? 0,
      );
    }
    if (slots.isEmpty) return;
    int part(String value) => const ['', '上', '中', '下'].indexOf(value);
    final ordered = slots.values.toList()
      ..sort((a, b) {
        final day = b.day.compareTo(a.day);
        if (day != 0) return day;
        final issue = int.parse(b.issue).compareTo(int.parse(a.issue));
        if (issue != 0) return issue;
        final half = part(b.part).compareTo(part(a.part));
        return half != 0 ? half : a.edition.compareTo(b.edition);
      });
    if (old != null &&
        partial == old.partial &&
        setEquals(old.completeDays, completeDays) &&
        listEquals(old.slots, ordered))
      return;
    final latest = ordered.where((s) => s.edition == '正片').firstOrNull;
    if (_calendars.length >= 96 && old == null)
      _calendars.remove(_calendars.keys.first);
    _calendars[k] = CinemaShowCalendar._(
      ordered,
      latest == null ? 0 : int.parse(latest.issue),
      partial,
      completeDays,
    )..revision = ++_generation;
    _updates.add(_calendars[k]!);
  }

  void recordDuration(String url, double seconds) {
    if (seconds <= 0 || !seconds.isFinite || _durations[url] == seconds) return;
    if (_durations.length >= 2048) _durations.remove(_durations.keys.first);
    _durations[url] = seconds;
    revision = ++_generation;
    _updates.add(this);
  }

  /// Editions have independent issue numbers. On the same day the main
  /// programme, its extended version and a bonus can all refer to different
  /// issues. Only an unambiguous match in the requested edition supplies data.
  CinemaBroadcastMatch? resolveEdition(
    String edition,
    String day,
    String issue,
    String part,
  ) {
    if (day.isEmpty && issue.isEmpty) return null;
    final slot = slots
        .where(
          (s) =>
              (s.edition == edition || s.edition == '$edition版') &&
              s.part == part &&
              (day.isEmpty || s.day == day) &&
              (issue.isEmpty || s.issue == issue),
        )
        .singleOrNull;
    return slot == null
        ? null
        : (slot: slot, section: edition, needsDuration: false);
  }

  CinemaBroadcastMatch? resolve(
    String day,
    String issue,
    String part,
    int ordinal,
    String url,
    bool duplicate, {
    bool corroborated = false,
  }) {
    if (day.isEmpty && issue.isEmpty) return null;
    final aligned = slots
        .where(
          (s) =>
              (day.isEmpty || s.day == day) &&
              (issue.isEmpty || s.issue == issue),
        )
        .toList();
    List<CinemaBroadcastSlot> unique(Iterable<CinemaBroadcastSlot> rows) => {
      for (final s in rows) (s.day, s.issue, s.part, s.edition): s,
    }.values.toList();
    final main = unique(aligned.where((s) => s.edition == '正片'));
    final possible = unique(
      aligned.where((s) => part.isEmpty || s.part.isEmpty || part == s.part),
    );
    CinemaBroadcastSlot? timed() {
      final seconds = _durations[url];
      if (seconds == null ||
          possible.isEmpty ||
          possible.any((s) => s.seconds <= 0))
        return null;
      double delta(CinemaBroadcastSlot s) => (s.seconds - seconds).abs();
      possible.sort((a, b) => delta(a).compareTo(delta(b)));
      if (delta(possible.first) > (seconds * .025).clamp(6, 90) ||
          possible.length > 1 && delta(possible[1]) - delta(possible[0]) < 45)
        return null;
      return possible.first;
    }

    CinemaBroadcastMatch verified(CinemaBroadcastSlot s) =>
        (slot: s, section: s.edition, needsDuration: false);
    CinemaBroadcastMatch unresolved(String section) => (
      slot: null,
      section: section,
      needsDuration: possible.any((s) => s.seconds > 0),
    );
    // A side programme may restart numbering on a later date. Independently
    // corroborated whole episodes can retain their number, never a guessed
    // date. Split episodes and duplicates still need disambiguation.
    if (!duplicate &&
        corroborated &&
        day.isEmpty &&
        issue.isNotEmpty &&
        part.isEmpty &&
        main.length > 1 &&
        main.every((s) => s.part.isEmpty)) {
      final hit = timed();
      return hit == null ? null : verified(hit);
    }
    if (duplicate ||
        main.isNotEmpty &&
            part.isNotEmpty &&
            !main.any((s) => s.part == part) ||
        main.length > 1 && part.isEmpty && ordinal == 0) {
      final hit = timed();
      return hit == null ? unresolved('其他版本') : verified(hit);
    }
    if (ordinal > 0 && day.isNotEmpty) {
      int half(String s) => const ['', '上', '中', '下'].indexOf(s);
      main.sort((a, b) {
        final byIssue = int.parse(a.issue).compareTo(int.parse(b.issue));
        return byIssue != 0 ? byIssue : half(a.part).compareTo(half(b.part));
      });
      if (main.length > 1 && ordinal <= main.length)
        return verified(main[ordinal - 1]);
      return (slot: null, section: '其他版本', needsDuration: false);
    }
    final exact = main.where((s) => s.part == part).singleOrNull;
    if (exact != null) return verified(exact);
    if (day.isNotEmpty && main.isEmpty && slots.any((s) => s.day == day)) {
      if (slots.any((s) => s.day == day && s.edition == '正片'))
        return unresolved('其他版本');
      final hit = timed();
      if (hit == null && partial && !completeDays.contains(day))
        return unresolved('其他版本');
      return hit == null ? unresolved('未标版本') : verified(hit);
    }
    if (!corroborated && latest > 0 && (int.tryParse(issue) ?? 0) > latest)
      return (slot: null, section: '其他版本', needsDuration: false);
    return null;
  }
}
