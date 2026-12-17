import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'cinema_models.dart';
import 'cinema_show_calendar.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_seasons.dart';
import 'cinema_variety_episode.dart';

class CinemaShowChoice {
  CinemaShowChoice(this.candidate) : info = candidate.showEpisode;
  final CinemaPlaybackCandidate candidate;
  final CinemaShowEpisode info;
  String label = '';
  String broadcastDay = '';
  String broadcastIssue = '';
}

String? cinemaLatestSourceMain(List<CinemaShowChoice> rows) {
  CinemaShowChoice? numbered, dated;
  int half(CinemaShowChoice item) =>
      const ['', '上', '中', '下'].indexOf(item.info.part);
  for (final row in rows) {
    if (row.info.section != CinemaShowSection.main) continue;
    final day = row.broadcastDay, issue = int.tryParse(row.broadcastIssue);
    if (day.isNotEmpty &&
        (dated == null ||
            day.compareTo(dated.broadcastDay) > 0 ||
            day == dated.broadcastDay && half(row) > half(dated))) {
      dated = row;
    }
    if (issue != null &&
        (numbered == null ||
            issue > int.parse(numbered.broadcastIssue) ||
            issue == int.parse(numbered.broadcastIssue) &&
                half(row) > half(numbered))) {
      numbered = row;
    }
  }
  if (numbered != null &&
      (numbered.broadcastDay.isEmpty ||
          dated == null ||
          dated.broadcastIssue.isNotEmpty ||
          dated.broadcastDay.compareTo(numbered.broadcastDay) <= 0)) {
    return numbered.label;
  }
  return dated == null ? null : dated.broadcastDay + dated.info.part;
}

/// The selected section in guide order, independent of the active media route.
class CinemaShowPlaylist {
  const CinemaShowPlaylist._(this._rows, this._index);

  factory CinemaShowPlaylist.select(
    Iterable<CinemaShowChoice> choices,
    CinemaShowChoice selected,
  ) {
    final section = List<CinemaShowChoice>.unmodifiable(
      choices.where((row) => row.info.section == selected.info.section),
    );
    return CinemaShowPlaylist._(section, section.indexOf(selected));
  }

  factory CinemaShowPlaylist.forPlayback(
    CinemaPlaybackCandidate current,
    List<CinemaShowChoice> guide,
  ) {
    final selected = CinemaShowChoice(current);
    final matches = <(String, int), int?>{};
    final row =
        guide
            .where(
              (row) =>
                  row.candidate.key == current.key &&
                  row.info.compatibleSlot(selected.info),
            )
            .firstOrNull ??
        guide.where((row) {
          if (row.info.section != selected.info.section) return false;
          final c = row.candidate;
          return matches.putIfAbsent(
                (c.title.key, c.routeIndex),
                () => cinemaMatchPlaybackEpisode(
                  current: current,
                  target: c.title,
                  routeIndex: c.routeIndex,
                ),
              ) ==
              c.episodeIndex;
        }).singleOrNull;
    if (row != null) return CinemaShowPlaylist.select(guide, row);

    // Resuming an episode that the merged guide doesn't represent still uses
    // the correct section on its own route.
    final seen = {current.episode.url};
    final local = [
      for (final (index, episode) in current.route.episodes.indexed)
        if (index == current.episodeIndex)
          selected
        else if (episode.url.isNotEmpty && seen.add(episode.url))
          CinemaShowChoice(
            CinemaPlaybackCandidate(
              title: current.title,
              source: current.source,
              routeIndex: current.routeIndex,
              episodeIndex: index,
            ),
          ),
    ];
    return CinemaShowPlaylist.select(local, selected);
  }

  final List<CinemaShowChoice> _rows;
  final int _index;
  CinemaPlaybackCandidate get current => _rows[_index].candidate;
  List<CinemaShowChoice> get rows => _rows;
  int get selectedIndex => _index;
  CinemaShowSection get section => _rows[_index].info.section;

  CinemaShowChoice? mainReplacement(List<CinemaShowChoice> guide) {
    final wanted = _rows[_index].info;
    if (wanted.section != CinemaShowSection.main ||
        wanted.issue.isEmpty && wanted.day.isEmpty)
      return null;
    return guide.where((row) {
      final cut = row.info;
      return cut.section == CinemaShowSection.main &&
          cut.part == wanted.part &&
          (wanted.issue.isEmpty || cut.issue == wanted.issue) &&
          (wanted.day.isEmpty || cut.day == wanted.day);
    }).singleOrNull;
  }

  CinemaShowPlaylist? step(int offset) {
    final index = _index + offset;
    return index < 0 || index >= _rows.length
        ? null
        : CinemaShowPlaylist._(_rows, index);
  }
}

class CinemaShowGuide {
  List<CinemaTitle> _titles = [];
  int? _road;
  List<int> _revisions = [];
  List<CinemaShowChoice> _rows = [];
  List<CinemaShowChoice> _broadcasts(
    List<List<CinemaShowChoice>> lists,
    List<List<CinemaShowChoice>> guides,
  ) {
    final rows = lists.expand((list) => list).toList();
    final seasons = <CinemaTitle, int?>{};
    int? season(CinemaTitle t) =>
        seasons.putIfAbsent(t, () => cinemaTitleSeason(t)?.number);
    final days = <(int?, String, String, String), Set<String>>{};
    final issues = <(int?, String, String, String), Set<String>>{};
    final clipDays = <(int?, String, String, String), Set<String>>{};
    final clipIssues = <(int?, String, String, String), Set<String>>{};
    (int?, String, String, String) coordinate(
      CinemaShowChoice row,
      String value,
    ) => (season(row.candidate.title), row.info.edition, row.info.part, value);
    for (final row in rows) {
      final x = row.info;
      if (x.day.isEmpty || x.issue.isEmpty) continue;
      (days[coordinate(row, x.issue)] ??= {}).add(x.day);
      (issues[coordinate(row, x.day)] ??= {}).add(x.issue);
    }
    if (rows.first.info.section == CinemaShowSection.main) {
      for (final guide in guides) {
        final broadcasts = {
          for (final row in guide)
            if (row.info.plainBroadcast &&
                row.info.issue.isEmpty &&
                row.info.day.isNotEmpty)
              (row.info.day, row.info.part): row,
        };
        for (final cut in guide.where((r) => r.info.namedPure)) {
          final x = cut.info, main = broadcasts[(x.day, x.part)];
          if (main == null || x.issue.isEmpty || x.part.isEmpty) continue;
          final a = coordinate(main, x.issue), b = coordinate(main, x.day);
          if (days[a] != null || issues[b] != null) continue;
          (clipDays[a] ??= {}).add(x.day);
          (clipIssues[b] ??= {}).add(x.issue);
        }
      }
    }
    final unique =
        <(String, String, String, String, String, int?), CinemaShowChoice>{};
    for (final row in rows) {
      final x = row.info;
      var day = x.day, issue = x.issue;
      if (day.isEmpty) {
        final inferred =
            (days[coordinate(row, issue)] ?? clipDays[coordinate(row, issue)])
                ?.singleOrNull;
        if (inferred != null &&
            (x.section == CinemaShowSection.main &&
                    days[coordinate(row, issue)]?.length == 1 ||
                (issues[coordinate(row, inferred)] ??
                            clipIssues[coordinate(row, inferred)])
                        ?.singleOrNull ==
                    issue))
          day = inferred;
      } else if (issue.isEmpty) {
        final inferred =
            (issues[coordinate(row, day)] ?? clipIssues[coordinate(row, day)])
                ?.singleOrNull;
        if (inferred != null &&
            (days[coordinate(row, inferred)] ??
                        clipDays[coordinate(row, inferred)])
                    ?.singleOrNull ==
                day)
          issue = inferred;
      }
      row.broadcastIssue = issue;
      row.broadcastDay = day;
      final unnamed = day.isEmpty && issue.isEmpty;
      final label = x.section == CinemaShowSection.other || x.edition == '未标版本'
          ? row.candidate.episode.url
          : unnamed || x.section == CinemaShowSection.special
          ? x.matchingLabel
          : '';
      final key = (
        x.edition,
        day,
        issue,
        x.part,
        label,
        season(row.candidate.title),
      );
      final old = unique[key];
      if (old == null ||
          (cinemaIsSeasonProjection(old.candidate.title) &&
              !cinemaIsSeasonProjection(row.candidate.title)) ||
          (old.info.day.isEmpty && x.day.isNotEmpty && x.issue.isNotEmpty)) {
        if (x.section == CinemaShowSection.main && issue.isNotEmpty)
          row.label = '第$issue期${x.part}';
        unique[key] = row;
      }
    }
    int half(String part) => const ['', '上', '中', '下'].indexOf(part);
    final ordered = unique.entries.indexed.toList()
      ..sort((left, right) {
        final a = left.$2.key, b = right.$2.key;
        // Incomparable calendars remain in distinct, stable groups.
        final kindA = a.$3.isNotEmpty
            ? 0
            : a.$2.isNotEmpty
            ? 1
            : 2;
        final kindB = b.$3.isNotEmpty
            ? 0
            : b.$2.isNotEmpty
            ? 1
            : 2;
        if (kindA != kindB) return kindA.compareTo(kindB);
        final date = kindA == 0
            ? int.parse(a.$3).compareTo(int.parse(b.$3))
            : a.$2.compareTo(b.$2);
        if (date != 0) return date;
        final segment = half(a.$4).compareTo(half(b.$4));
        return segment != 0 ? segment : left.$1.compareTo(right.$1);
      });
    return ordered.map((entry) => entry.$2.value).toList();
  }

  List<CinemaShowChoice> build(
    List<CinemaTitle> titles,
    CinemaSource Function(CinemaTitle) source, {
    int? road,
    bool classify = true,
  }) {
    final revisions = [
      for (final title in titles) CinemaShowCalendar.of(title)?.revision ?? 0,
    ];
    if (listEquals(_titles, titles) &&
        listEquals(_revisions, revisions) &&
        _road == road)
      return _rows;
    if (classify && !listEquals(_titles, titles))
      CinemaShowEpisode.classifyUnclearUploads(titles);
    _revisions = revisions;
    _titles = List.of(titles);
    _road = road;
    final guides = <List<CinemaShowChoice>>[];
    for (final t in titles) {
      for (final (r, route) in t.routes.indexed) {
        if (road != null && road != r) continue;
        final seen = <String>{};
        guides.add([
          for (final (i, e) in route.episodes.indexed)
            if (e.url.isNotEmpty && seen.add(e.url))
              CinemaShowChoice(
                CinemaPlaybackCandidate(
                  title: t,
                  source: source(t),
                  routeIndex: r,
                  episodeIndex: i,
                ),
              ),
        ]);
      }
    }
    final result = <CinemaShowChoice>[];
    for (final type in CinemaShowSection.values) {
      final lists = guides
          .map((g) => g.where((e) => e.info.section == type).toList())
          .where((g) => g.isNotEmpty)
          .toList();
      if (lists.isEmpty) continue;
      if (type != CinemaShowSection.pure) {
        result.addAll(_broadcasts(lists, guides));
        continue;
      }
      final named = <String, CinemaShowChoice>{};
      final slots = <String, Set<String>>{};
      final issues = <String, Set<String>>{};
      final parts = <String, Set<String>>{};
      for (final g in lists) {
        for (final e in g.where((e) => e.info.namedPure)) {
          final x = e.info;
          if (x.part.isNotEmpty) (parts[x.pureKey] ??= {}).add(x.part);
        }
      }
      String key(CinemaShowEpisode x) =>
          parts[x.pureKey] != null && parts[x.pureKey]!.length > 1
          ? '${x.pureKey}/${x.part}'
          : x.pureKey;
      for (final g in lists) {
        for (final e in g.where((e) => e.info.namedPure)) {
          final x = e.info, k = key(x);
          for (final slot in [x.slot, x.dateSlot]) {
            if (slot.isNotEmpty) (slots[slot] ??= {}).add(k);
          }
          if (x.issue.isNotEmpty) (issues[k] ??= {}).add(x.issue);
          final old = named[k];
          if (old == null ||
              cinemaIsSeasonProjection(old.candidate.title) &&
                  !cinemaIsSeasonProjection(e.candidate.title))
            named[k] = e;
        }
      }
      final ordered = named.entries.toList()
        ..sort((a, b) => a.value.info.day.compareTo(b.value.info.day));
      for (final entry in ordered) {
        final e = entry.value, x = e.info, ns = issues[entry.key];
        final n = ns?.length == 1 ? ns!.single : x.issue;
        final p = parts[x.pureKey];
        final half = x.part.isNotEmpty
            ? x.part
            : p?.length == 1
            ? p!.single
            : '';
        e.label = [
          if (n.isNotEmpty) '第$n期$half',
          if (x.day.isNotEmpty) n.isEmpty ? '${x.day}$half' : x.day,
          x.clip,
        ].join(' · ');
        result.add(e);
      }
      final anonymous = <String, List<CinemaShowChoice>>{};
      for (final g in lists) {
        final local = <String, List<CinemaShowChoice>>{};
        for (final e in g.where((e) => !e.info.namedPure)) {
          (local[e.info.text] ??= []).add(e);
        }
        for (final entry in local.entries) {
          final x = entry.value.first.info;
          if (x.clip.isEmpty &&
              [x.slot, x.dateSlot].any(
                (slot) =>
                    slot.isNotEmpty &&
                    (slots[slot]?.length ?? 0) >= entry.value.length,
              ))
            continue;
          if (entry.value.length > (anonymous[entry.key]?.length ?? 0))
            anonymous[entry.key] = entry.value;
        }
      }
      for (final options in anonymous.values) {
        result.addAll(options);
      }
    }
    final counts = <String, int>{}, seen = <String, int>{};
    for (final row in result) {
      if (row.label.isEmpty) row.label = row.info.text;
      final key = '${row.info.section}/${row.label}';
      counts[key] = (counts[key] ?? 0) + 1;
    }
    for (final row in result) {
      final key = '${row.info.section}/${row.label}';
      if (counts[key]! > 1) {
        final i = (seen[key] ?? 0) + 1;
        seen[key] = i;
        row.label += ' · 片段 $i';
      }
    }
    return _rows = result;
  }
}

class CinemaShowPicker extends StatefulWidget {
  const CinemaShowPicker({
    super.key,
    required this.choices,
    required this.select,
    this.reverse = false,
    this.current,
    this.initialSection = CinemaShowSection.main,
    this.onSectionChanged,
  });
  final List<CinemaShowChoice> choices;
  final ValueChanged<CinemaShowPlaylist> select;
  final bool reverse;
  final CinemaPlaybackCandidate? current;
  final CinemaShowSection initialSection;
  final ValueChanged<CinemaShowSection?>? onSectionChanged;
  @override
  State<CinemaShowPicker> createState() => _CinemaShowPickerState();
}

class _CinemaShowPickerState extends State<CinemaShowPicker> {
  late CinemaShowSection? _section = widget.initialSection;
  String _query = '';
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<Key> _visibleKeys = const [];
  (CinemaShowSection?, String, bool, double)? _visibleFilter;
  double _rowHeight = 48;

  // Sources arrive independently. Anchor to a broadcast, not a route URL or
  // a list index, so an earlier issue appearing does not move the TV cursor.
  void _preserveViewport(List<Key> keys, Map<Key, int> positions, String q) {
    final filter = (_section, q, widget.reverse, _rowHeight);
    final previous = _visibleKeys;
    final unchanged = filter == _visibleFilter;
    _visibleFilter = filter;
    if (unchanged && listEquals(previous, keys)) return;
    _visibleKeys = keys;
    if (!unchanged || previous.isEmpty || !_scroll.hasClients) return;
    final offset = _scroll.offset;
    if (offset <= 0 || _scroll.position.isScrollingNotifier.value) return;
    final index = (offset / _rowHeight).floor();
    if (index >= previous.length) return;
    final next = positions[previous[index]];
    if (next == null || next == index) return;
    final wanted = offset + (next - index) * _rowHeight;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          !identical(keys, _visibleKeys) ||
          _scroll.offset != offset ||
          _scroll.position.isScrollingNotifier.value)
        return;
      _scroll.jumpTo(wanted.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _isCurrent(CinemaShowChoice row) {
    final c = widget.current;
    if (c == null) return false;
    final selected = c.showEpisode;
    return row.info.compatibleSlot(selected) &&
        (row.candidate.key == c.key ||
            row.candidate.episode.url == c.episode.url ||
            row.info.sameClip(selected));
  }

  void _setSection(CinemaShowSection? section) {
    _section = section;
    widget.onSectionChanged?.call(section);
  }

  void _locate(CinemaShowChoice row) {
    _input.clear();
    setState(() {
      _query = '';
      _setSection(row.info.section);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final group = widget.choices
          .where((c) => c.info.section == row.info.section)
          .toList();
      final i = group.indexOf(row);
      if (i < 0) return;
      _scroll.jumpTo(
        ((widget.reverse ? group.length - 1 - i : i) * _rowHeight).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        ),
      );
      Scrollable.ensureVisible(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final type = _section;
    final available = {
      widget.initialSection,
      ?type,
      ...widget.choices.map((c) => c.info.section),
    };
    final q = CinemaShowEpisode.searchText(_query).trim().toLowerCase();
    final terms = q.split(RegExp(r"\s+"));
    // Typing searches every section, including clips outside the current tab.
    final matches = widget.choices.where((c) {
      if (type != null && c.info.section != type) return false;
      if (q.isEmpty) return true;
      final haystack = CinemaShowEpisode.searchText(
        '${c.label} ${c.info.text} ${c.info.section.label}',
      ).toLowerCase();
      return terms.every(haystack.contains);
    });
    final rows = (widget.reverse ? matches.toList().reversed : matches)
        .toList();
    _rowHeight = (MediaQuery.textScalerOf(context).scale(16) * 2 + 16).clamp(
      48.0,
      124.0,
    );
    final keys = <Key>[
      for (final row in rows)
        ValueKey((
          row.info.section,
          row.info.edition,
          row.info.part,
          row.label,
        )),
    ];
    final positions = {for (final (i, key) in keys.indexed) key: i};
    _preserveViewport(keys, positions, q);
    final current = widget.current == null
        ? null
        : widget.choices.where(_isCurrent).firstOrNull;
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _input,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: '搜索期数、日期或片段名',
              suffixIcon: current == null
                  ? null
                  : IconButton(
                      tooltip: '定位当前集',
                      icon: const Icon(Icons.my_location),
                      onPressed: () => _locate(current),
                    ),
            ),
            onChanged: (v) => setState(() {
              if (_query.isEmpty && v.isNotEmpty) _setSection(null);
              _query = v;
            }),
          ),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('全部'),
                selected: type == null,
                onSelected: (_) => setState(() => _setSection(null)),
              ),
              for (final s in CinemaShowSection.values)
                if (available.contains(s))
                  ChoiceChip(
                    label: Text(s.label),
                    selected: type == s,
                    onSelected: (_) => setState(() => _setSection(s)),
                  ),
            ],
          ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                q.isEmpty && type != null ? '暂无${type.label}' : '没有匹配的期数或片段',
              ),
            )
          else
            SizedBox(
              height: (rows.length * _rowHeight).clamp(_rowHeight, 288.0),
              child: Material(
                type: MaterialType.transparency,
                child: ListView.builder(
                  key: ValueKey((type, q)),
                  controller: _scroll,
                  primary: false,
                  itemExtent: _rowHeight,
                  findChildIndexCallback: (key) => positions[key],
                  itemCount: rows.length,
                  itemBuilder: (_, i) => ListTile(
                    key: keys[i],
                    selected: identical(rows[i], current),
                    title: Text(
                      rows[i].label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => widget.select(
                      CinemaShowPlaylist.select(widget.choices, rows[i]),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
