import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'cinema_models.dart';
import 'cinema_tv_focus.dart';
import 'cinema_tv_player_controls.dart';
import 'cinema_show_calendar.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_seasons.dart';
import 'cinema_variety_episode.dart';

final _seriesLabel = RegExp(
  r'^(?:第\s*(\d{1,4})\s*[集话話]|(?:ep(?:isode)?)[ ._-]*(\d{1,4})(?!\d))(?=$|[\s:：·_-])(?:[\s:：·_-]+(.+))?$',
  caseSensitive: false,
);

String cinemaEpisodeDisplayName(CinemaEpisode episode) {
  final name = episode.name.trim();
  final match = _seriesLabel.firstMatch(name);
  if (match == null) return name;
  final number = episode.seasonEpisode ?? int.parse(match[1] ?? match[2]!);
  return ['第$number集', ?match[3]].join(' · ');
}

class CinemaShowChoice {
  CinemaShowChoice(this.candidate) : info = candidate.showEpisode;
  final CinemaPlaybackCandidate candidate;
  final CinemaShowEpisode info;
  String label = '';
  String broadcastDay = '';
  String broadcastIssue = '';
  String broadcastPart = '';
  String _alternateCaption = '';
  int? _segment;
  final _alternatives = <String>{};
  final _aliases = <String>{};

  // Keep every provider's concrete identity when choosing a representative.
  // A route's array index is never a programme number.
  void include(CinemaShowChoice other) {
    if (identical(this, other)) return;
    _alternatives.add(other.candidate.key);
    _alternatives.addAll(other._alternatives);
    _aliases.add(other.info.text);
    _aliases.addAll(other._aliases);
    final title = other.caption;
    if (title.isNotEmpty && _alternateCaption.isEmpty) {
      _alternateCaption = title;
    }
  }

  bool contains(CinemaPlaybackCandidate value) =>
      candidate.key == value.key || _alternatives.contains(value.key);

  String get issue => broadcastIssue.isEmpty ? info.issue : broadcastIssue;
  String get day => broadcastDay.isEmpty ? info.day : broadcastDay;
  String get part => broadcastPart.isEmpty ? info.part : broadcastPart;
  String get caption => info.caption.isEmpty ? _alternateCaption : info.caption;
  String get group => info.section == CinemaShowSection.extra
      ? info.edition
      : info.section.label;
  String get dateLabel => day.length == 8
      ? '${day.substring(0, 4)}-${day.substring(4, 6)}-${day.substring(6)}'
      : day;

  /// The picker and the player use the same human-readable episode name.
  /// The source text stays available for matching, searching and downloading.
  String get displayLabel {
    final slot = issue.isNotEmpty
        ? '第$issue期$part'
        : day.isNotEmpty
        ? '$dateLabel$part'
        : '';
    final edition = switch (info.section) {
      CinemaShowSection.extra when caption.contains(info.edition) => '',
      CinemaShowSection.extra =>
        info.edition == '未标版本' || info.edition.endsWith('版')
            ? info.edition
            : '${info.edition}版',
      CinemaShowSection.special when caption.isEmpty => info.edition,
      CinemaShowSection.other => '其他版本',
      CinemaShowSection.pure => '纯享',
      _ => '',
    };
    final text = <String>{
      if (slot.isNotEmpty) slot,
      if (edition.isNotEmpty) edition,
      if (caption.isNotEmpty) caption,
    };
    if (text.isEmpty) {
      text.add(info.normalizedLabel.isEmpty ? '未命名片段' : info.normalizedLabel);
    }
    if (_segment != null) text.add('片段 $_segment');
    return text.join(' · ');
  }

  late final search = CinemaShowEpisode.searchText(
    [displayLabel, label, info.text, group, day, ..._aliases].join(' '),
  ).toLowerCase();
}

/// Prefer the exact media, then a unique confirmed equivalent. In particular,
/// two anonymous cuts of the same issue cannot select the first row by name.
CinemaShowChoice? cinemaPlayingShowRow(
  List<CinemaShowChoice> choices,
  CinemaPlaybackCandidate current,
) {
  final exact = choices.where((row) => row.contains(current)).firstOrNull;
  if (exact != null) return exact;
  final info = current.showEpisode;
  final compatible = choices.where((row) => row.info.compatibleSlot(info));
  final url = current.episode.url;
  if (url.isNotEmpty) {
    final known = compatible
        .where((row) => row.candidate.episode.url == url)
        .singleOrNull;
    if (known != null) return known;
  }
  if (info.section == CinemaShowSection.other || info.edition == '未标版本') {
    return null;
  }
  return compatible.where((row) {
    if (row.part != info.part) return false;
    if (info.section == CinemaShowSection.pure) return row.info.sameClip(info);
    if (info.section == CinemaShowSection.special ||
        info.section == CinemaShowSection.extra &&
            row.caption != info.caption) {
      return info.matchingLabel == row.info.matchingLabel;
    }
    if (row.day.isNotEmpty && info.day.isNotEmpty && row.day != info.day) {
      return false;
    }
    if (row.issue.isNotEmpty &&
        info.issue.isNotEmpty &&
        row.issue != info.issue) {
      return false;
    }
    return row.issue.isNotEmpty && row.issue == info.issue ||
        row.day.isNotEmpty && row.day == info.day;
  }).singleOrNull;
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
      choices.where(
        (row) =>
            row.info.section == selected.info.section &&
            row.group == selected.group,
      ),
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
        cinemaPlayingShowRow(guide, current) ??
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
  CinemaShowChoice get selected => _rows[_index];
  CinemaPlaybackCandidate get current => selected.candidate;
  List<CinemaShowChoice> get rows => _rows;
  int get selectedIndex => _index;
  CinemaShowSection get section => _rows[_index].info.section;

  CinemaShowChoice? mainReplacement(List<CinemaShowChoice> guide) {
    final wanted = _rows[_index];
    if (wanted.info.section != CinemaShowSection.main ||
        wanted.issue.isEmpty && wanted.day.isEmpty)
      return null;
    return guide.where((row) {
      return row.info.section == CinemaShowSection.main &&
          row.part == wanted.part &&
          (wanted.issue.isEmpty || row.issue == wanted.issue) &&
          (wanted.day.isEmpty || row.day == wanted.day);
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
  List<(CinemaShowCalendar?, int)> _revisions = [];
  bool _classified = false;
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
      final label =
          x.section == CinemaShowSection.other ||
              x.edition == '未标版本' ||
              unnamed && x.section == CinemaShowSection.extra
          ? row.candidate.episode.url
          : unnamed || x.section == CinemaShowSection.special
          ? x.matchingLabel
          : x.section == CinemaShowSection.extra
          ? x.caption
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
        if (old != null) row.include(old);
        unique[key] = row;
      } else {
        old.include(row);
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
      for (final title in titles)
        (
          CinemaShowCalendar.of(title),
          CinemaShowCalendar.of(title)?.revision ?? 0,
        ),
    ];
    if (listEquals(_titles, titles) &&
        listEquals(_revisions, revisions) &&
        _road == road &&
        _classified == classify) {
      return _rows;
    }
    if (classify &&
        (!_classified ||
            !listEquals(_titles, titles) ||
            !listEquals(_revisions, revisions))) {
      CinemaShowEpisode.classifyUnclearUploads(titles);
    }
    _classified = classify;
    _revisions = revisions;
    _titles = List.of(titles);
    _road = road;
    final guides = <List<CinemaShowChoice>>[];
    final grouped = <CinemaShowSection, List<List<CinemaShowChoice>>>{};
    for (final t in titles) {
      late final provider = source(t);
      for (final (r, route) in t.routes.indexed) {
        if (road != null && road != r) continue;
        final seen = <String>{};
        final group = <CinemaShowChoice>[
          for (final (i, e) in route.episodes.indexed)
            if (e.url.trim().isNotEmpty && seen.add(e.url))
              CinemaShowChoice(
                CinemaPlaybackCandidate(
                  title: t,
                  source: provider,
                  routeIndex: r,
                  episodeIndex: i,
                ),
              ),
        ];
        guides.add(group);
        final sections = <CinemaShowSection, List<CinemaShowChoice>>{};
        for (final row in group) {
          (sections[row.info.section] ??= []).add(row);
        }
        for (final part in sections.entries) {
          (grouped[part.key] ??= []).add(part.value);
        }
      }
    }
    final result = <CinemaShowChoice>[];
    for (final type in CinemaShowSection.values) {
      final lists = grouped[type];
      if (lists == null) continue;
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
                  !cinemaIsSeasonProjection(e.candidate.title)) {
            if (old != null) e.include(old);
            named[k] = e;
          } else {
            old.include(e);
          }
        }
      }
      final pure = <CinemaShowChoice>[];
      for (final entry in named.entries) {
        final e = entry.value, x = e.info, ns = issues[entry.key];
        final n = ns?.length == 1 ? ns!.single : x.issue;
        final p = parts[x.pureKey];
        final half = x.part.isNotEmpty
            ? x.part
            : p?.length == 1
            ? p!.single
            : '';
        e.broadcastPart = half;
        e.broadcastIssue = n;
        e.broadcastDay = x.day;
        e.label = [
          if (n.isNotEmpty) '第$n期$half',
          if (x.day.isNotEmpty) n.isEmpty ? '${x.day}$half' : x.day,
          x.clip,
        ].join(' · ');
        pure.add(e);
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
        pure.addAll(options);
      }
      // Preserve provider order within each cut, including anonymous clips.
      final ordered = pure.indexed.toList()
        ..sort((a, b) {
          final x = a.$2, y = b.$2;
          final issue = (int.tryParse(x.issue) ?? 10000).compareTo(
            int.tryParse(y.issue) ?? 10000,
          );
          if (issue != 0) return issue;
          if (x.issue.isEmpty && x.day != y.day) return x.day.compareTo(y.day);
          const parts = ['', '上', '中', '下'];
          final part = parts.indexOf(x.part).compareTo(parts.indexOf(y.part));
          return part != 0 ? part : a.$1.compareTo(b.$1);
        });
      result.addAll(ordered.map((e) => e.$2));
    }
    final counts = <String, int>{}, seen = <String, int>{};
    for (final row in result) {
      if (row.label.isEmpty) row.label = row.info.text;
      final key = '${row.info.section}/${row.displayLabel}';
      counts[key] = (counts[key] ?? 0) + 1;
    }
    for (final row in result) {
      final key = '${row.info.section}/${row.displayLabel}';
      if (counts[key]! > 1) {
        final i = (seen[key] ?? 0) + 1;
        seen[key] = i;
        row._segment = i;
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
    this.playingLabel,
    this.televisionPanel = false,
    this.headerBuilder,
    this.initialSection = CinemaShowSection.main,
    this.onSectionChanged,
  });
  final List<CinemaShowChoice> choices;
  final ValueChanged<CinemaShowPlaylist> select;
  final bool reverse;
  final CinemaPlaybackCandidate? current;
  final String? playingLabel;
  final bool televisionPanel;
  final Widget Function(int visibleCount)? headerBuilder;
  final CinemaShowSection initialSection;
  final ValueChanged<CinemaShowSection?>? onSectionChanged;
  @override
  State<CinemaShowPicker> createState() => _CinemaShowPickerState();
}

class _CinemaShowPickerState extends State<CinemaShowPicker> {
  final _tabs = <String, FocusNode>{};
  FocusNode _tabNode(String label) => _tabs.putIfAbsent(
    label,
    () => FocusNode(debugLabel: 'TV programme $label'),
  );
  late CinemaShowSection? _section;
  String? _group;
  bool _locateOnOpen = false;

  CinemaShowChoice? get _playing => widget.current == null
      ? null
      : cinemaPlayingShowRow(widget.choices, widget.current!);

  @override
  void initState() {
    super.initState();
    _followPlayback();
  }

  @override
  void didUpdateWidget(CinemaShowPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.current == null || _query.isNotEmpty) return;
    if (widget.current!.key != oldWidget.current?.key) {
      _followPlayback();
    } else if (!identical(widget.choices, oldWidget.choices)) {
      // A late calendar can classify a provisional entry while the panel
      // stays open. Don't move someone browsing a different tab.
      final old = cinemaPlayingShowRow(oldWidget.choices, widget.current!);
      final next = _playing;
      if (next != null &&
          (_locateOnOpen ||
              old?.info.section == _section &&
                  old?.group == _group &&
                  old?.group != next.group)) {
        _followPlayback();
      }
    }
  }

  void _followPlayback() {
    final current = _playing;
    _section = current?.info.section ?? widget.initialSection;
    _group = current?.group;
    _locateOnOpen = widget.current != null;
  }

  String? get _filterGroup {
    if (_section != CinemaShowSection.extra) return null;
    final editions = widget.choices.where(
      (row) => row.info.section == _section,
    );
    return editions.any((row) => row.group == _group)
        ? _group
        : editions.firstOrNull?.group;
  }

  String _query = '';
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<Key> _visibleKeys = const [];
  (CinemaShowSection?, String?, String, bool, double)? _visibleFilter;
  double _rowHeight = 48;

  // Sources arrive independently. Anchor to a broadcast, not a route URL or
  // a list index, so an earlier issue appearing does not move the TV cursor.
  void _preserveViewport(List<Key> keys, Map<Key, int> positions, String q) {
    final filter = (_section, _filterGroup, q, widget.reverse, _rowHeight);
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
    for (final tab in _tabs.values) {
      tab.dispose();
    }
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _setSection(CinemaShowSection? section, [String? group]) {
    _section = section;
    _group = group;
    _locateOnOpen = false;
    widget.onSectionChanged?.call(section);
  }

  void _locate(CinemaShowChoice row) {
    _input.clear();
    setState(() {
      _query = '';
      _setSection(row.info.section, row.group);
      _locateOnOpen = true;
    });
  }

  void _showSelected(int index) {
    if (index < 0 || !_locateOnOpen) return;
    _locateOnOpen = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final center = (index + .5) * _rowHeight - pos.viewportDimension / 2;
      _scroll.jumpTo(center.clamp(0.0, pos.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final type = _section;
    final group = _filterGroup;
    final current = _playing;
    final editions = <String>{
      for (final row in widget.choices)
        if (row.info.section == CinemaShowSection.extra) row.group,
    };
    final ordered = <String>{
      for (final key in ['加更', '沉浸', '抢鲜'])
        if (editions.contains(key)) key,
      ...editions.where((key) => key != '未标版本'),
      if (editions.contains('未标版本')) '未标版本',
    };
    String label(CinemaShowChoice row) =>
        identical(row, current) && widget.playingLabel != null
        ? widget.playingLabel!
        : row.displayLabel;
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
      if (group != null && c.group != group) return false;
      if (q.isEmpty) return true;
      final haystack = identical(c, current) && widget.playingLabel != null
          ? '${c.search} ${CinemaShowEpisode.searchText(widget.playingLabel!).toLowerCase()}'
          : c.search;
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
          row.displayLabel,
        )),
    ];
    final positions = {for (final (i, key) in keys.indexed) key: i};
    final tv = widget.televisionPanel;
    if (!tv) {
      _preserveViewport(keys, positions, q);
      if (current != null && _locateOnOpen)
        _showSelected(rows.indexOf(current));
    }
    final focusCurrent = tv && _locateOnOpen;
    if (focusCurrent) _locateOnOpen = false;
    Widget tab(CinemaShowSection? section, [String? edition]) {
      final chosen = type == section && group == edition;
      final text = edition ?? section?.label ?? '全部';
      void choose() => setState(() => _setSection(section, edition));
      if (tv) {
        return OutlinedButton(
          focusNode: _tabNode(text),
          style: CinemaTVButtons.style(chosen: chosen).copyWith(
            minimumSize: const WidgetStatePropertyAll(Size(64, 40)),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 12),
            ),
          ),
          onPressed: choose,
          child: Text(text),
        );
      }
      return ChoiceChip(
        label: Text(text),
        selected: chosen,
        onSelected: (_) => choose(),
      );
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.headerBuilder case final header?) ...[
          header(rows.length),
          const SizedBox(height: 20),
        ],
        TextField(
          controller: _input,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: '搜索期数、日期或片段名',
            suffixText: tv ? '${rows.length} 项' : null,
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
            tab(null),
            for (final s in CinemaShowSection.values)
              if (s == CinemaShowSection.extra && ordered.isNotEmpty)
                for (final edition in ordered) tab(s, edition)
              else if (available.contains(s))
                tab(s),
          ],
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              q.isEmpty && type != null ? '暂无${type.label}' : '没有匹配的期数或片段',
            ),
          )
        else if (tv)
          Expanded(
            child: CinemaTVEpisodePicker(
              key: ValueKey((type, group, q)),
              labels: rows.map(label).toList(),
              current: current == null ? -1 : rows.indexOf(current),
              focusOnOpen: focusCurrent,
              onFilters: () =>
                  _tabNode(group ?? type?.label ?? '全部').requestFocus(),
              onSelected: (i) => widget.select(
                CinemaShowPlaylist.select(widget.choices, rows[i]),
              ),
            ),
          )
        else
          SizedBox(
            height: (rows.length * _rowHeight).clamp(_rowHeight, 288.0),
            child: Material(
              type: MaterialType.transparency,
              child: ListView.builder(
                key: ValueKey((type, group, q)),
                controller: _scroll,
                primary: false,
                itemExtent: _rowHeight,
                findChildIndexCallback: (key) => positions[key],
                itemCount: rows.length,
                itemBuilder: (_, i) => ListTile(
                  key: keys[i],
                  selected: identical(rows[i], current),
                  selectedTileColor: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  title: Tooltip(
                    message: [
                      label(rows[i]),
                      if (rows[i].issue.isNotEmpty && rows[i].day.isNotEmpty)
                        rows[i].dateLabel,
                    ].join(' · '),
                    child: Text(
                      label(rows[i]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  trailing: identical(rows[i], current)
                      ? const Icon(
                          Icons.graphic_eq_rounded,
                          size: 18,
                          semanticLabel: '正在播放',
                        )
                      : null,
                  onTap: () => widget.select(
                    CinemaShowPlaylist.select(widget.choices, rows[i]),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    if (tv) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: body,
      );
    }
    return SizedBox(width: double.infinity, child: body);
  }
}
