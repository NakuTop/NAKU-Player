import 'cinema_media_identity.dart';
import 'cinema_models.dart';
import 'cinema_seasons.dart';

/// A provider's edition label describes a collection. The individual item
/// is more specific: a bonus collection can contain pure cuts and previews.
enum CinemaShowSection {
  main('正片'),
  pure('纯享'),
  extra('加更'),
  special('特辑');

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
  }) : text = cinemaIdentityTypography(raw).trim(),
       _broadcastDate = broadcastDate,
       _routeName = routeName,
       _collectionEdition = collectionEdition,
       _bonus = bonusCollection;

  factory CinemaShowEpisode.forRoute(
    CinemaTitle title,
    CinemaRoute route,
    CinemaEpisode episode,
  ) => CinemaShowEpisode(
    episode.name,
    routeName: cinemaIdentityTypography(route.name),
    collectionEdition:
        cinemaVarietyEdition.stringMatch(
          cinemaIdentityTypography(title.title),
        ) ??
        '',
  );

  final String text;
  final bool _bonus;
  final String _broadcastDate;
  final String _routeName, _collectionEdition;
  static final _date = RegExp(
    r'(?<!\d)(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])(?!\d)',
  );
  static final _issue = RegExp(r'第\s*(\d{1,3})\s*期');
  static final _providerOrdinal = RegExp(
    r'^第\s*\d+\s*集[\s:·._-]*(?=(?:第\s*)?(?:\d{1,3}\s*期|(?:19|20)\d{6}(?!\d)))',
  );
  static final _repeatedIssue = RegExp(r'(第(\d{1,3})期)(?:\s*第\2期)+');
  static final _pure = RegExp('纯享版?|純享版?');
  static final _extra = RegExp(
    r'加更|加长版|加長版|(?:会员|會員|VIP)\s*(?:Plus\s*)?版|沉浸(?:版|[上中下])|[抢搶][鲜鮮]|下饭版|下飯版|精[编編]版',
    caseSensitive: false,
  );
  static final _special = RegExp(
    '先导|先導|花絮|特辑|特輯|幕后|幕後|回顾|回顧|预告|預告|彩蛋|番外|尝鲜|体验篇',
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
  late final day =
      _date.stringMatch(_normalized) ??
      _date.stringMatch(searchText(_broadcastDate)) ??
      '';
  late final issue = _issue.firstMatch(_normalized)?[1] ?? '';
  static CinemaShowSection? _markedSection(String text) {
    if (_pure.hasMatch(text)) return CinemaShowSection.pure;
    if (_special.hasMatch(text)) return CinemaShowSection.special;
    if (_extra.hasMatch(text)) return CinemaShowSection.extra;
    return null;
  }

  late final section =
      _markedSection(text) ??
      _markedSection(_routeName) ??
      _markedSection(_collectionEdition) ??
      (_bonus || _collectionEdition.isNotEmpty
          ? CinemaShowSection.extra
          : CinemaShowSection.main);

  // Different edits of one broadcast can be released on the same date.
  late final edition = switch (section) {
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
    _ => section.label,
  };
  late final _rest = _normalized
      .replaceFirst(_date, '')
      .replaceFirst(_issue, '')
      .replaceAll(_pure, '')
      .trim();
  late final part =
      RegExp(
        r'^[第期\s:：·（）()]*([上中下])(?:半[场場期]|篇|集|部)?(?=$|[\s:：·.（）()_-])',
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
      clip.isEmpty &&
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
