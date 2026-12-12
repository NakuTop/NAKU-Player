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
  CinemaShowCalendar._(this.slots, this.latest, this.partial);
  final List<CinemaBroadcastSlot> slots;
  final int latest;
  final bool partial;
  int revision = 0;
  static final _calendars = <(String, String), CinemaShowCalendar>{};
  static final _durations = <String, double>{};
  static (String, String) key(CinemaTitle title) => (
    cinemaWorkTitleKey(
      title.title.replaceFirst(cinemaVarietyEdition, ''),
      title.year,
    ),
    title.year,
  );
  static CinemaShowCalendar? of(CinemaTitle title) => _calendars[key(title)];
  static void register(CinemaTitle title, Map data) {
    final raw = data['rows'];
    if (raw is! List) return;
    final slots = <CinemaBroadcastSlot>{};
    for (final row in raw.whereType<Map>()) {
      final issue = row['issue'],
          day = textValue(row['date']).replaceAll('-', ''),
          part = textValue(row['half']);
      if (issue is! int ||
          issue <= 0 ||
          !RegExp(r'^20\d{6}$').hasMatch(day) ||
          !const {'', '上', '中', '下'}.contains(part))
        continue;
      slots.add((
        day: day,
        issue: '$issue',
        part: part,
        edition: textValue(row['edition']),
        seconds: double.tryParse('${row['seconds']}') ?? 0,
      ));
    }
    if (slots.isEmpty) return;
    final k = key(title), old = _calendars[k], last = data['latest'];
    if (_calendars.length >= 96 && old == null)
      _calendars.remove(_calendars.keys.first);
    _calendars[k] = CinemaShowCalendar._(
      slots.toList(),
      last is Map ? int.tryParse('${last['issue']}') ?? 0 : 0,
      data['partial'] == true,
    )..revision = (old?.revision ?? 0) + 1;
  }

  void recordDuration(String url, double seconds) {
    if (seconds <= 0 || !seconds.isFinite || _durations[url] == seconds) return;
    if (_durations.length >= 2048) _durations.remove(_durations.keys.first);
    _durations[url] = seconds;
    revision++;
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
    if (!partial &&
        day.isNotEmpty &&
        main.isEmpty &&
        slots.any((s) => s.day == day) &&
        !slots.any((s) => s.day == day && s.edition == '正片')) {
      final hit = timed();
      return hit == null ? unresolved('未标版本') : verified(hit);
    }
    if (!corroborated &&
        !partial &&
        latest > 0 &&
        (int.tryParse(issue) ?? 0) > latest)
      return (slot: null, section: '其他版本', needsDuration: false);
    return null;
  }
}
