import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_seasons.dart';
import 'cinema_show_calendar.dart';

/// A provider's edition label describes a collection. The individual item
/// is more specific: a bonus collection can contain pure cuts and previews.
enum CinemaShowSection {
  main('正片'),
  pure('纯享'),
  extra('加更'),
  special('特辑'),
  other('其他版本');

  const CinemaShowSection(this.label);
  final String label;
}

class CinemaShowEpisode {
  CinemaShowEpisode(
    String raw, {
    bool bonusCollection = false,
    String broadcastDate = '',
    String routeName = '',
    String collectionEdition = '',
    CinemaShowCalendar? calendar,
    String address = '',
    bool duplicate = false,
    bool unclear = false,
    bool corroborated = false,
  }) : text = cinemaIdentityTypography(raw).trim(),
       _broadcastDate = broadcastDate,
       _routeName = routeName,
       _collectionEdition = collectionEdition,
       _bonus = bonusCollection,
       _calendar = calendar,
       _address = address,
       _duplicate = duplicate,
       _unclear = unclear,
       _corroborated = corroborated;

  factory CinemaShowEpisode.forRoute(
    CinemaTitle title,
    CinemaRoute route,
    CinemaEpisode episode,
  ) => CinemaShowEpisode(
    episode.name,
    calendar: CinemaShowCalendar.of(title),
    address: episode.url,
    duplicate: _duplicateNames(route).contains(episode.name),
    unclear: _unclearUploads[episode] ?? false,
    corroborated: _corroboratedUploads[episode] ?? false,
    routeName: cinemaIdentityTypography(route.name),
    collectionEdition:
        cinemaVarietyEdition.stringMatch(
          cinemaIdentityTypography(title.title),
        ) ??
        '',
  );

  final String text;
  final bool _bonus, _duplicate, _unclear, _corroborated;
  final CinemaShowCalendar? _calendar;
  final String _address;
  static final _unclearUploads = Expando<bool>(),
      _corroboratedUploads = Expando<bool>();
  static void classifyUnclearUploads(Iterable<CinemaTitle> titles) {
    final groups = <int, List<(String, CinemaEpisode, CinemaShowEpisode)>>{};
    for (final title in titles) {
      final group = groups.putIfAbsent(
        cinemaTitleSeason(title)?.number ?? 0,
        () => [],
      );
      for (final route in title.routes) {
        for (final ep in route.episodes) {
          group.add((
            title.sourceId,
            ep,
            CinemaShowEpisode.forRoute(title, route, ep),
          ));
        }
      }
    }
    for (final group in groups.values) {
      final datedEdits = <String>{},
          splitDays = <String>{},
          splitIssues = <String>{},
          wholeDays = <String>{};
      var lastNumber = 0, lastDatedNumber = 0, lastKnownDay = '';
      final issueDays = <(String, String), Set<String>>{},
          dateIssues = <String, Set<String>>{};
      final sources = <(String, String), Set<String>>{},
          media = <(String, String), Set<String>>{};
      final perSource = <(String, String), Map<String, Set<String>>>{};
      for (final (source, ep, x) in group) {
        _unclearUploads[ep] = null;
        _corroboratedUploads[ep] = null;
        if (x._rawDay.isNotEmpty &&
            x._rawIssue.isNotEmpty &&
            x._rawPart.isNotEmpty &&
            (x._rawSection == CinemaShowSection.main ||
                x._rawSection == CinemaShowSection.pure && x.clip.isNotEmpty)) {
          (issueDays[(x._rawIssue, x._rawPart)] ??= {}).add(x._rawDay);
          (dateIssues[x._rawDay] ??= {}).add(x._rawIssue);
        }
        if (x._rawSection != CinemaShowSection.main) {
          if (x._rawDay.isNotEmpty) datedEdits.add(x._rawDay);
          continue;
        }
        if (x._rawIssue.isNotEmpty) {
          final n = int.parse(x._rawIssue);
          if (x._rawPart.isNotEmpty && ep.url.isNotEmpty) {
            ((perSource[(x._rawIssue, x._rawPart)] ??= {})[source] ??= {}).add(
              ep.url.split('?').first,
            );
          }
          if (n > lastNumber) lastNumber = n;
          if (x._rawDay.isNotEmpty && n >= lastDatedNumber) {
            if (n > lastDatedNumber || x._rawDay.compareTo(lastKnownDay) > 0) {
              lastKnownDay = x._rawDay;
            }
            lastDatedNumber = n;
          }
          if (!x._duplicate && ep.url.isNotEmpty) {
            final key = (x._rawIssue, x._rawPart);
            (sources[key] ??= {}).add(source);
            (media[key] ??= {}).add(ep.url.split('?').first);
          }
        }
        if (x._rawPart.isNotEmpty) {
          if (x._rawDay.isNotEmpty) splitDays.add(x._rawDay);
          if (x._rawIssue.isNotEmpty) splitIssues.add(x._rawIssue);
        } else if (x._rawIssue.isNotEmpty && x._rawDay.isNotEmpty) {
          wholeDays.add(x._rawDay);
        }
      }
      if (lastNumber == 0) continue;
      for (final (source, ep, x) in group) {
        final key = (x._rawIssue, x._rawPart);
        if (x._rawSection == CinemaShowSection.main &&
            !x._duplicate &&
            (sources[key]?.length ?? 0) >= 2 &&
            (media[key]?.length ?? 0) >= 2)
          _corroboratedUploads[ep] = true;
        if (x._rawSection != CinemaShowSection.main) continue;
        // Keep unknown dates available without duplicating a whole run of
        // numbered halves. An official slot always supersedes this heuristic.
        final newer =
            lastDatedNumber == lastNumber &&
            x._rawDay.compareTo(lastKnownDay) > 0;
        if (x._rawIssue.isEmpty &&
            x._rawDay.isNotEmpty &&
            splitIssues.length >= 2 &&
            !newer &&
            !dateIssues.containsKey(x._rawDay) &&
            (!wholeDays.contains(x._rawDay) ||
                x._ordinal != 0 ||
                x._rawPart.isNotEmpty)) {
          _unclearUploads[ep] = true;
          continue;
        }
        // A sibling with duplicate cuts on the previous issue can indicate an
        // isolated feed numbering editions as episodes. Keep it selectable.
        if (x._rawPart.isNotEmpty &&
            x._rawDay.isEmpty &&
            RegExp(r'^第\d+期[上中下]$').hasMatch(x._normalized) &&
            perSource[key]?.length == 1) {
          final prior =
              perSource[((int.parse(x._rawIssue) - 1).toString(), x._rawPart)];
          if (prior != null &&
              prior.containsKey(source) &&
              prior.entries.any((e) => e.key != source && e.value.length > 1)) {
            _unclearUploads[ep] = true;
            continue;
          }
        }
        if (x._ordinal != 0) continue;
        if (x._rawPart.isNotEmpty) {
          final issue = dateIssues[x._rawDay]?.singleOrNull;
          final known = issue != null && x._rawIssue.isEmpty
              ? issueDays[(issue, x._rawPart)]
              : null;
          if (known?.length == 1)
            _unclearUploads[ep] = !known!.contains(x._rawDay);
          continue;
        }
        final uncertain = x._rawIssue.isNotEmpty
            ? x._rawDay.isEmpty && splitIssues.contains(x._rawIssue)
            : x._rawDay.isNotEmpty
            ? !wholeDays.contains(x._rawDay) &&
                  (splitDays.contains(x._rawDay) ||
                      datedEdits.contains(x._rawDay))
            : RegExp(r'^第?\d+集$').hasMatch(x._normalized);
        if (uncertain || wholeDays.contains(x._rawDay))
          _unclearUploads[ep] = uncertain;
      }
    }
  }

  static final _duplicates = Expando<Set<String>>();
  static Set<String> _duplicateNames(CinemaRoute route) {
    final cached = _duplicates[route];
    if (cached != null) return cached;
    final groups = <(String, String, String, int), List<CinemaEpisode>>{};
    for (final e in route.episodes) {
      final raw = CinemaShowEpisode(e.name);
      if (raw._rawSection != CinemaShowSection.main ||
          raw._rawDay.isEmpty && raw._rawIssue.isEmpty)
        continue;
      (groups[(raw._rawDay, raw._rawIssue, raw._rawPart, raw._ordinal)] ??= [])
          .add(e);
    }
    return _duplicates[route] = {
      for (final group in groups.values)
        if (group.map((e) => e.url).toSet().length > 1)
          for (final e in group) e.name,
    };
  }

  late final _resolved = _rawSection == CinemaShowSection.main
      ? _calendar?.resolve(
          _rawDay,
          _rawIssue,
          _rawPart,
          _ordinal,
          _address,
          _duplicate,
          corroborated: _corroborated,
        )
      : null;
  bool get needsDuration => _resolved?.needsDuration == true;
  bool get official => _resolved?.slot != null;
  double get broadcastSeconds => _resolved?.slot?.seconds ?? 0;
  String get day => _resolved?.slot?.day ?? _rawDay;
  String get part => _resolved?.slot?.part ?? _rawPart;
  String get issue => _resolved?.slot?.issue ?? _rawIssue;
  CinemaShowSection get section {
    final value = _resolved?.section;
    if (value == null)
      return (_duplicate || _unclear) && _rawSection == CinemaShowSection.main
          ? CinemaShowSection.other
          : _rawSection;
    if (value == '其他版本') return CinemaShowSection.other;
    if (value == '未标版本') return CinemaShowSection.extra;
    return _markedSection(value) ??
        (value == '正片' ? CinemaShowSection.main : CinemaShowSection.extra);
  }

  String get edition => _resolved?.section ?? _rawEdition;
  final String _broadcastDate;
  final String _routeName, _collectionEdition;
  static final _date = RegExp(
    r'(?<!\d)(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])(?!\d)',
  );
  static final _issue = RegExp(r'第\s*(\d{1,3})\s*期');
  static final _providerOrdinal = RegExp(
    r'^第\s*[零〇一二两兩三四五六七八九十百\d]+\s*集[\s:·._-]*(?=(?:第\s*)?(?:\d{1,3}\s*期|(?:19|20)\d{6}(?!\d)))',
  );
  static final _repeatedIssue = RegExp(r'(第(\d{1,3})期)(?:\s*第\2期)+');
  static final _pure = RegExp('纯享版?|純享版?');
  static final _extra = RegExp(
    r'加更|加长版|加長版|(?:会员|會員|VIP)\s*(?:Plus\s*)?版|沉浸(?:版|[上中下])|[抢搶][鲜鮮]|下饭版|下飯版|精[编編]版',
    caseSensitive: false,
  );
  static final _special = RegExp(
    '先导|先導|花絮|特辑|特輯|幕后|幕後|回顾|回顧|预告|預告|彩蛋|番外|尝鲜|体验篇|直播[回重]放|[导導]片',
  );
  static String searchText(String raw) => cinemaIdentityTypography(raw)
      .replaceAllMapped(RegExp(r'第\s*([零〇一二两兩三四五六七八九十\d]+)\s*期'), (m) {
        final n = int.tryParse(m[1]!) ?? cinemaSeasonNumber(m[1]!);
        return n == null ? m[0]! : '第$n期';
      })
      .replaceAllMapped(
        RegExp(r'((?:19|20)\d{2})[-./年](\d{1,2})[-./月](\d{1,2})日?'),
        (m) => '${m[1]}${m[2]!.padLeft(2, '0')}${m[3]!.padLeft(2, '0')}',
      );
  late final _normalized = searchText(text)
      .replaceFirst(_providerOrdinal, '')
      .replaceAllMapped(_repeatedIssue, (m) => m[1]!);
  late final matchingLabel = _normalized
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceFirstMapped(RegExp(r'^(第\d+期[上中下]?)[:：].+$'), (m) => m[1]!);
  late final _rawDay =
      _date.stringMatch(_normalized) ??
      _date.stringMatch(searchText(_broadcastDate)) ??
      '';
  late final _rawIssue =
      (int.tryParse(_issue.firstMatch(_normalized)?[1] ?? '') ?? '').toString();
  late final _ordinal =
      int.tryParse(
        RegExp(
              r'^(?:第)?(?:19|20)\d{6}(?:期)?[-_.](\d{1,2})$',
            ).firstMatch(_normalized)?[1] ??
            '',
      ) ??
      0;
  static CinemaShowSection? _markedSection(String text) {
    if (_pure.hasMatch(text)) return CinemaShowSection.pure;
    if (_special.hasMatch(text)) return CinemaShowSection.special;
    if (_extra.hasMatch(text)) return CinemaShowSection.extra;
    return null;
  }

  late final _rawSection =
      _markedSection(text) ??
      _markedSection(_routeName) ??
      _markedSection(_collectionEdition) ??
      (_bonus || _collectionEdition.isNotEmpty
          ? CinemaShowSection.extra
          : CinemaShowSection.main);

  // Different edits of one broadcast can be released on the same date.
  late final _rawEdition = switch (_rawSection) {
    CinemaShowSection.extra =>
      RegExp(r'沉浸|[抢搶][鲜鮮]|下[饭飯]|精[编編]|加[长長]')
              .firstMatch('$_normalized $_routeName $_collectionEdition')?[0]
              ?.replaceAll('搶', '抢')
              .replaceAll('鮮', '鲜')
              .replaceAll('飯', '饭')
              .replaceAll('編', '编')
              .replaceAll('長', '长') ??
          '加更',
    CinemaShowSection.special => _special.stringMatch(_normalized) ?? '特辑',
    _ => _rawSection.label,
  };
  late final _rest = _normalized
      .replaceFirst(_date, '')
      .replaceFirst(_issue, '')
      .replaceAll(_pure, '')
      .trim();
  late final _rawPart =
      RegExp(
        r'^[第期\s:：·（）()_-]*([上中下])(?:半[场場期]|篇|集|部)?(?=$|[\s:：·.（）()_-])',
      ).firstMatch(_rest)?[1] ??
      RegExp(
        r'(?:沉浸|[抢搶][鲜鮮]|加更|纯享|純享)(?:版)?[（(\s]*([上中下])(?:[)）\s]|$)',
      ).firstMatch(_rest)?[1] ??
      '';
  late final clip = _rest
      .replaceFirst(RegExp(r'^(?:第期|期)'), '')
      .replaceFirst(
        part.isEmpty
            ? RegExp(r'(?!)')
            : RegExp('^[\\s:：·（）()]*$part(?:半[场場期]|篇|集|部)?'),
        '',
      )
      .replaceAll(RegExp(r'^[\s:：·.（）()_-]+|[\s:：·.（）()_-]+$'), '')
      .trim();
  String get dateSlot => day.isEmpty ? '' : 'day:$day/$part';
  String get slot => issue.isEmpty ? '' : '$issue/$part';
  bool get namedPure =>
      section == CinemaShowSection.pure &&
      clip.isNotEmpty &&
      (day.isNotEmpty || issue.isNotEmpty);
  bool get plainBroadcast =>
      section == CinemaShowSection.main &&
      (official ||
          clip.isEmpty ||
          _issue.hasMatch(_normalized) &&
              RegExp(r'[:：]').hasMatch(_normalized)) &&
      (day.isNotEmpty || issue.isNotEmpty);
  String get pureKey => '${day.isEmpty ? '期$issue' : day}/$clip';
  bool compatibleSlot(CinemaShowEpisode other) =>
      section == other.section &&
      edition == other.edition &&
      (issue.isEmpty || other.issue.isEmpty || issue == other.issue) &&
      (day.isEmpty || other.day.isEmpty || day == other.day) &&
      (part.isEmpty || other.part.isEmpty || part == other.part) &&
      (!namedPure || !other.namedPure || clip == other.clip);

  bool sameClip(CinemaShowEpisode other) {
    if (!namedPure || !other.namedPure || !compatibleSlot(other)) return false;
    if (day.isNotEmpty && other.day.isNotEmpty) return day == other.day;
    return slot.isNotEmpty && slot == other.slot;
  }
}
