import 'dart:async';

import 'cinema_catalog_categories.dart';
import 'cinema_grouping.dart';
import 'cinema_show_calendar.dart';
import 'cinema_models.dart';
import 'cinema_movie_versions.dart';
import 'cinema_repository.dart';
import 'cinema_seasons.dart';
import 'cinema_series_episodes.dart';
import 'cinema_variety_episode.dart';

/// A concrete source, route and episode. Indexes only identify a selection
/// inside this title; they are never used to match episodes across sources.
class CinemaPlaybackCandidate {
  const CinemaPlaybackCandidate({
    required this.title,
    required this.source,
    required this.routeIndex,
    required this.episodeIndex,
  });

  final CinemaTitle title;
  final CinemaSource source;
  final int routeIndex;
  final int episodeIndex;
  CinemaRoute get route => title.routes[routeIndex];
  CinemaEpisode get episode => route.episodes[episodeIndex];
  CinemaShowEpisode get showEpisode =>
      CinemaShowEpisode.forRoute(title, route, episode);
  // A late season projection can give an old index to a different episode.
  // Keep probe/attempt results scoped to media without logging its signed URL.
  String get key =>
      '${title.key}::$routeIndex::$episodeIndex@${episode.url.hashCode}';
}

/// CDN expiry is useful only when the parameter explicitly carries an epoch.
bool cinemaSavedAddressExpired(String address, DateTime now) {
  final uri = Uri.tryParse(address);
  if (uri == null || !{'http', 'https'}.contains(uri.scheme)) return false;
  final query = uri.queryParameters;
  for (final entry in query.entries) {
    final key = entry.key.toLowerCase();
    if (!const {'exp', 'expires', 'expire', 'expiry'}.contains(key)) continue;
    final value = entry.value;
    if (!RegExp(r'^(?:[0-9]{10}|[0-9]{13})$').hasMatch(value)) continue;
    final epoch = int.parse(value) * (value.length == 10 ? 1000 : 1);
    return now.millisecondsSinceEpoch >= epoch;
  }
  return false;
}

/// Refresh only the requested source, edition and uniquely identified episode.
/// Playback failover can relax edition preferences separately after this step.
CinemaPlaybackCandidate? cinemaRefreshedRoute(
  CinemaPlaybackCandidate saved,
  CinemaTitle fresh, {
  bool exactMedia = false,
}) {
  final old = saved.title;
  bool conflict(String a, String b) => a.isNotEmpty && b.isNotEmpty && a != b;
  final oldSeason = cinemaPlaybackSeason(old);
  final newSeason = cinemaPlaybackSeason(fresh);
  if (fresh.key != old.key ||
      conflict(old.year, fresh.year) ||
      conflict(
        parseCinemaDoubanId(old.doubanId),
        parseCinemaDoubanId(fresh.doubanId),
      ) ||
      conflict(
        parseCinemaImdbId(old.imdbId),
        parseCinemaImdbId(fresh.imdbId),
      ) ||
      oldSeason != null && newSeason != null && oldSeason != newSeason) {
    return null;
  }
  final matches = <CinemaPlaybackCandidate>[];
  final urls = <CinemaPlaybackCandidate>[];
  final label = _episodeName(saved.episode.name);
  final show =
      cinemaVarietyCategory(old.category) ||
          cinemaVarietyCategory(fresh.category)
      ? saved.showEpisode
      : null;
  final local = saved.episode.seasonEpisode == null
      ? null
      : cinemaPlaybackEpisodeCoordinate(old, saved.episode);
  for (final (road, route) in fresh.routes.indexed) {
    if (route.name.trim() != saved.route.name.trim()) continue;
    for (final (index, episode) in route.episodes.indexed) {
      if (show != null &&
          !show.compatibleSlot(
            CinemaShowEpisode.forRoute(fresh, route, episode),
          )) {
        continue;
      }
      if (saved.episode.url.isNotEmpty && episode.url == saved.episode.url) {
        urls.add(
          CinemaPlaybackCandidate(
            title: fresh,
            source: saved.source,
            routeIndex: road,
            episodeIndex: index,
          ),
        );
      } else if (!exactMedia &&
          label.isNotEmpty &&
          (_episodeName(episode.name) == label ||
              local != null &&
                  local == cinemaPlaybackEpisodeCoordinate(fresh, episode) &&
                  cinemaPlaybackEpisodePart(saved.episode.name) ==
                      cinemaPlaybackEpisodePart(episode.name))) {
        matches.add(
          CinemaPlaybackCandidate(
            title: fresh,
            source: saved.source,
            routeIndex: road,
            episodeIndex: index,
          ),
        );
      }
    }
  }
  if (urls.isNotEmpty) return urls.singleOrNull;
  return matches.singleOrNull;
}

bool cinemaSamePlaybackWork(CinemaTitle first, CinemaTitle second) =>
    first.key == second.key || groupCinemaTitles([first, second]).length == 1;

final _episodePart = RegExp(r'([上中下])(?:集|部|篇|段|半)?(?:[）)\]】])?\s*$');
final _numberedPart = RegExp(
  r'(?:part|cd|disc)\s*[-._ ]?(\d+)\b',
  caseSensitive: false,
);
final _episodeExtra = RegExp(r'花絮|彩蛋|番外|特别篇|特別篇');

/// Keep split episodes and specials distinct when two sources use different labels.
String cinemaPlaybackEpisodePart(String label) {
  final part = _episodePart.firstMatch(label)?[1];
  if (part != null) return {'上': '1', '中': '2', '下': '3'}[part]!;
  final number = _numberedPart.firstMatch(label)?[1];
  if (number != null) {
    return 'part${int.parse(number).toString().padLeft(3, '0')}';
  }
  return _episodeExtra.firstMatch(label)?.group(0)?.replaceAll('別', '别') ?? '';
}

/// Conservative episode matching, independent of provider ordering. Multiple
/// matches are ambiguous. Explicit full-film editions can match across movie
/// routes; numbered series episodes and film parts retain exact matching.
int? cinemaMatchPlaybackEpisode({
  required CinemaPlaybackCandidate current,
  required CinemaTitle target,
  required int routeIndex,
}) {
  if (!cinemaSamePlaybackWork(current.title, target) ||
      routeIndex < 0 ||
      routeIndex >= target.routes.length) {
    return null;
  }
  final route = target.routes[routeIndex];
  final episodes = route.episodes;
  int? unique(bool Function(CinemaEpisode) matches) {
    final indexes = [
      for (var i = 0; i < episodes.length; i++)
        if (matches(episodes[i])) i,
    ];
    return indexes.length == 1 ? indexes.single : null;
  }

  final show =
      cinemaVarietyCategory(current.title.category) ||
          cinemaVarietyCategory(target.category)
      ? current.showEpisode
      : null;
  bool sameMedia(CinemaEpisode e) =>
      e.url == current.episode.url &&
      (show == null ||
          show.compatibleSlot(CinemaShowEpisode.forRoute(target, route, e)));
  if (current.episode.url.isNotEmpty) {
    final urls = episodes.where(sameMedia).length;
    if (urls > 0) {
      return urls == 1 ? unique(sameMedia) : null;
    }
  }
  if (show != null) {
    if (show.section == CinemaShowSection.other || show.edition == '未标版本')
      return null;
    if (show.official && show.section == CinemaShowSection.main) {
      final explicit = unique((e) {
        final other = CinemaShowEpisode.forRoute(target, route, e);
        return other.official &&
            other.section == show.section &&
            other.issue == show.issue &&
            other.part == show.part &&
            other.day == show.day;
      });
      if (explicit != null) return explicit;
    }
    if (show.section == CinemaShowSection.main &&
        (show.issue.isNotEmpty || show.day.isNotEmpty) &&
        (show.plainBroadcast || show.caption.isEmpty)) {
      // A route may spell 下 as （下） or include the episode title. Never
      // match by provider position, relax half boundaries or guess a duplicate.
      return unique((e) {
        final other = CinemaShowEpisode.forRoute(target, route, e);
        return show.compatibleSlot(other) &&
            show.part == other.part &&
            (other.plainBroadcast || other.caption.isEmpty) &&
            (show.issue.isNotEmpty && show.issue == other.issue ||
                show.day.isNotEmpty && show.day == other.day);
      });
    }
    if (show.section == CinemaShowSection.extra) {
      // Editions can share a date but have different issue numbers. Also
      // require the cut name when two clips belong to one bonus episode.
      return unique((e) {
        final other = CinemaShowEpisode.forRoute(target, route, e);
        if (!show.compatibleSlot(other) ||
            show.part != other.part ||
            show.caption != other.caption) {
          return false;
        }
        return show.issue.isNotEmpty && show.issue == other.issue ||
            show.day.isNotEmpty && show.day == other.day ||
            show.matchingLabel.isNotEmpty &&
                show.matchingLabel == other.matchingLabel;
      });
    }
    if (show.section == CinemaShowSection.pure) {
      return _matchingCuts(current, target, route).firstOrNull;
    }
    final name = show.matchingLabel;
    return name.isEmpty
        ? null
        : unique((e) {
            final other = CinemaShowEpisode.forRoute(target, route, e);
            return show.compatibleSlot(other) && other.matchingLabel == name;
          });
  }
  final number = cinemaPlaybackEpisodeCoordinate(
    current.title,
    current.episode,
  );
  if (number.episode != null && !_movie(current.title) && !_movie(target)) {
    final part = cinemaPlaybackEpisodePart(current.episode.name);
    final currentSeason = number.season;
    final index = unique((e) {
      final other = cinemaPlaybackEpisodeCoordinate(target, e);
      final season = other.season;
      if (currentSeason == null && season != null && season != 1) return false;
      return other.episode == number.episode &&
          part == cinemaPlaybackEpisodePart(e.name) &&
          (season == null || currentSeason == null || season == currentSeason);
    });
    return index;
  }
  final name = _episodeName(current.episode.name);
  if (name.isNotEmpty) {
    final names = episodes.where((e) => _episodeName(e.name) == name).length;
    if (names > 0) {
      return names == 1 ? unique((e) => _episodeName(e.name) == name) : null;
    }
  }
  if (_movie(current.title) &&
      _movie(target) &&
      cinemaHasMovieVersions(current.title, current.routeIndex) &&
      cinemaHasMovieVersions(target, routeIndex)) {
    return cinemaPreferredEpisode(target, routeIndex);
  }
  return null;
}

({Set<String> dates, Set<String> issues}) _broadcastEvidence(
  CinemaShowEpisode selected,
  Iterable<CinemaTitle> titles,
) {
  final explicit = <({String day, String issue})>{};
  final corroborated = <({String day, String issue})>{};
  for (final title in titles) {
    for (final route in title.routes) {
      final labels = route.episodes
          .map((episode) => CinemaShowEpisode.forRoute(title, route, episode))
          .where((item) => item.part == selected.part && item.day.isNotEmpty)
          .toList();
      final dateOnly = {
        for (final item in labels)
          if (item.plainBroadcast && item.issue.isEmpty) item.day,
      };
      for (final item in labels) {
        if (item.issue.isEmpty) continue;
        final coordinate = (day: item.day, issue: item.issue);
        if (item.plainBroadcast) {
          explicit.add(coordinate);
        } else if (item.namedPure &&
            item.part.isNotEmpty &&
            dateOnly.contains(item.day)) {
          // A named cut can corroborate a date-only broadcast on this route.
          corroborated.add(coordinate);
        }
      }
    }
  }
  final explicitDates = explicit.map((item) => item.day).toSet();
  final explicitIssues = explicit.map((item) => item.issue).toSet();
  final coordinates = {
    ...explicit,
    for (final item in corroborated)
      if (!explicitDates.contains(item.day) &&
          !explicitIssues.contains(item.issue))
        item,
  };
  return (
    dates: {
      for (final item in coordinates)
        if (item.issue == selected.issue) item.day,
    },
    issues: {
      for (final item in coordinates)
        if (item.day == selected.day) item.issue,
    },
  );
}

/// An unlabeled half cannot disambiguate two identically named performances.
List<int> _matchingCuts(
  CinemaPlaybackCandidate current,
  CinemaTitle target,
  CinemaRoute route,
) {
  final from = current.showEpisode;
  if (!from.namedPure) return [];
  final episodes = route.episodes;
  final labels = episodes
      .map((episode) => CinemaShowEpisode.forRoute(target, route, episode))
      .toList();
  final compatible = <int, CinemaShowEpisode>{
    for (final (index, to) in labels.indexed)
      if (from.sameClip(to)) index: to,
  };
  if (compatible.isEmpty) return [];
  final parts = <String>{
    for (final item in [
      ...labels,
      for (final ep in current.route.episodes)
        CinemaShowEpisode.forRoute(current.title, current.route, ep),
    ])
      if (item.clip == from.clip &&
          (from.day.isNotEmpty && item.day == from.day ||
              from.issue.isNotEmpty && item.issue == from.issue) &&
          item.part.isNotEmpty)
        item.part,
  };
  return [
    for (final e in compatible.entries)
      if (parts.length <= 1 ||
          (from.part.isNotEmpty && from.part == e.value.part))
        e.key,
  ];
}

String _episodeName(String value) {
  final text = value.replaceAll(RegExp(r'\s+'), '').toLowerCase();
  final number =
      RegExp(r'^(?:第)?([0-9]{1,4})(?:集|话)?$').firstMatch(text) ??
      RegExp(r'^(?:ep|episode)[._-]?([0-9]{1,4})$').firstMatch(text);
  if (number != null) return 'episode:${int.parse(number[1]!)}';
  return text;
}

bool _movie(CinemaTitle title) =>
    !RegExp(
      '动漫|动画|连续剧|电视剧|国产剧|欧美剧|香港剧|韩国剧|日本剧|台湾剧|泰国剧|海外剧|解说|影评|纪录|记录片',
    ).hasMatch(title.category) &&
    RegExp(
      '电影|动作片|喜剧片|爱情片|科幻片|恐怖片|剧情片|战争片|悬疑片|犯罪片|奇幻片|冒险片|惊悚片',
    ).hasMatch(title.category);

/// One episode selection has a finite attempt budget, even if every route
/// times out. Manual retry/episode selection creates a new ledger.
class CinemaFailoverAttempts {
  CinemaFailoverAttempts({this.limit = 8});
  final int limit;
  final Set<String> _attempted = {};
  int get count => _attempted.length;
  bool get exhausted => count >= limit;
  bool contains(CinemaPlaybackCandidate candidate) =>
      _attempted.contains(candidate.key);
  bool claim(CinemaPlaybackCandidate candidate) {
    if (exhausted || contains(candidate)) return false;
    _attempted.add(candidate.key);
    return true;
  }
}

/// The selected detail is available immediately. Other details are fetched
/// lazily, de-duplicated, and bounded; a failure is cached until manual retry.
class CinemaPlaybackCatalogue {
  CinemaPlaybackCatalogue({
    required CinemaTitle title,
    required CinemaSource source,
    required Iterable<CinemaTitle> variants,
    required Iterable<CinemaSource> sources,
    required this.repository,
    this.detailTimeout = const Duration(seconds: 18),
  }) : _anchor = title,
       _sources = {
         for (final item in sources)
           if (item.enabled) item.id: item,
         source.id: source,
       } {
    this.variants = List.unmodifiable(
      orderCinemaVariants(
        groupCinemaTitles([title, ...variants])
            .firstWhere(
              (group) => group.variants.any((item) => item.key == title.key),
            )
            .variants
            .where((item) => _sources.containsKey(item.sourceId)),
        _sources.keys,
      ),
    );
    if (title.routes.isNotEmpty) _loaded[title.key] = title;
    for (final item in this.variants) {
      if (item.routes.isNotEmpty) _loaded[item.key] = item;
    }
    _updateEpisodeWindow();
  }

  final CinemaTitle _anchor;
  final Map<String, CinemaSource> _sources;
  final CinemaRepository repository;
  final Duration detailTimeout;
  late List<CinemaTitle> variants;
  void addVariants(Iterable<CinemaTitle> values) {
    _matchedAnchor = null;
    final expanded = <String, CinemaTitle>{};
    for (final incoming in values) {
      final old = _loaded[incoming.key];
      if (old == null || !cinemaVarietyCategory(incoming.category)) continue;
      final oldEpisodes = {
        for (final route in old.routes)
          for (final ep in route.episodes) (route.name, ep.name),
      };
      final newEpisodes = {
        for (final route in incoming.routes)
          for (final ep in route.episodes) (route.name, ep.name),
      };
      if (newEpisodes.length > oldEpisodes.length &&
          newEpisodes.containsAll(oldEpisodes)) {
        expanded[incoming.key] = incoming;
        _loaded[incoming.key] = incoming;
        _scoped.remove(incoming.key);
      }
    }
    variants = List.unmodifiable(
      orderCinemaVariants(
        groupCinemaTitles([
              for (final item in [_anchor, ...variants, ...values])
                expanded[item.key] ?? item,
            ])
            .firstWhere(
              (group) => group.variants.any((item) => item.key == _anchor.key),
            )
            .variants
            .where((v) => _sources.containsKey(v.sourceId)),
        _sources.keys,
      ),
    );
    for (final item in variants) {
      if (item.routes.isEmpty) continue;
      final old = _loaded[item.key];
      if (old == null) _loaded[item.key] = item;
    }
    _updateEpisodeWindow();
  }

  final Map<String, CinemaTitle> _loaded = {};
  final Map<String, CinemaTitle> _scoped = {};
  CinemaEpisodeWindow? _episodeWindow;
  final Map<String, Future<CinemaTitle>> _pending = {};
  final Map<String, String> errors = {};

  CinemaSource sourceFor(CinemaTitle title) => _sources[title.sourceId]!;
  int _episodeRevision = 0;
  int get episodeRevision => _episodeRevision;

  void _updateEpisodeWindow() {
    _episodeRevision++;
    if (cinemaVarietyCategory(_anchor.category))
      CinemaShowEpisode.classifyUnclearUploads(_loaded.values);
    final next = cinemaEpisodeWindow(_anchor, [
      for (final variant in variants)
        if (_loaded[variant.key] case final title?)
          (
            title: title,
            origin: Uri.tryParse(sourceFor(variant).url)?.host ?? '',
          ),
    ]);
    if (next == _episodeWindow) return;
    _episodeWindow = next;
    _scoped.clear();
    _matchedAnchor = null;
  }

  CinemaTitle? loaded(CinemaTitle title) {
    final raw = _loaded[title.key];
    return raw == null
        ? null
        : _scoped.putIfAbsent(
            title.key,
            () => cinemaScopedPlaybackTitle(raw, window: _episodeWindow),
          );
  }

  /// Preserve a selected episode when evidence shifts indexes. An out-of-scope
  /// episode must not be interpreted as a different local ordinal.
  CinemaPlaybackCandidate? rebased(CinemaPlaybackCandidate candidate) {
    final fresh = loaded(candidate.title);
    if (fresh == null || identical(fresh, candidate.title)) return candidate;
    final newlyScoped =
        _episodeWindow != null &&
        !identical(_loaded[candidate.title.key], fresh) &&
        candidate.episode.seasonEpisode == null;
    return cinemaRefreshedRoute(candidate, fresh, exactMedia: newlyScoped);
  }

  bool isLoading(CinemaTitle title) => _pending.containsKey(title.key);
  void retryFailedDetails() => errors.clear();

  Iterable<CinemaTitle> get unread => variants.where(
    (title) =>
        !_loaded.containsKey(title.key) && !errors.containsKey(title.key),
  );

  Future<CinemaTitle> load(CinemaTitle title, {bool retry = false}) {
    final current = loaded(title);
    if (current != null &&
        (!retry || sourceFor(title).kind != CinemaSourceKind.maccms))
      return Future.value(current);
    if (!retry && errors.containsKey(title.key)) {
      return Future.error(CinemaSourceException(errors[title.key]!));
    }
    errors.remove(title.key);
    return _pending.putIfAbsent(title.key, () {
      return repository
          .detail(sourceFor(title), title)
          .timeout(detailTimeout)
          .then((detail) {
            if (detail.key != title.key ||
                !cinemaSamePlaybackWork(_anchor, detail)) {
              throw const CinemaSourceException('返回的作品与当前影片不一致，请手动核对。');
            }
            _matchedAnchor = null;
            _loaded[title.key] = detail;
            _scoped.remove(title.key);
            _updateEpisodeWindow();
            return loaded(title)!;
          })
          .catchError((Object error) {
            final message = error is TimeoutException
                ? '读取线路超时，可手动重试'
                : '暂未读到线路，可手动重试';
            errors[title.key] = message;
            throw CinemaSourceException(message);
          })
          .whenComplete(() {
            _pending.remove(title.key);
          });
    });
  }

  Future<CinemaTitle> refresh(CinemaTitle title) {
    _matchedAnchor = null;
    _loaded.remove(title.key);
    _scoped.remove(title.key);
    // Keep a proven window while refreshing its individual source.
    return load(title, retry: true);
  }

  Iterable<String> get sourceOrder => _sources.keys;

  /// Load every known edition of a source before advancing to the next source.
  /// Resolving catalogue details is separate from measuring video bandwidth.
  Future<CinemaPlaybackCandidate?> firstMatching(
    CinemaPlaybackCandidate current, {
    bool Function(CinemaPlaybackCandidate)? accept,
    bool Function()? isCurrent,
  }) async {
    for (final source in sourceOrder) {
      if (isCurrent?.call() == false) return null;
      final pending = unread.where((v) => v.sourceId == source).toList();
      for (var i = 0; i < pending.length; i += 3) {
        await Future.wait(
          pending.skip(i).take(3).map((v) async {
            try {
              await load(v);
            } catch (_) {}
          }),
        );
        if (isCurrent?.call() == false) return null;
      }
      final candidate = matching(current)
          .where((c) => c.source.id == source && (accept?.call(c) ?? true))
          .firstOrNull;
      if (candidate != null) return candidate;
    }
    return null;
  }

  CinemaPlaybackCandidate? _matchedAnchor;
  int _matchedRevision = -1;
  List<CinemaPlaybackCandidate> _matchedRows = const [];
  List<CinemaPlaybackCandidate> matching(CinemaPlaybackCandidate current) {
    final mapped = rebased(current);
    if (mapped == null && !cinemaVarietyCategory(current.title.category)) {
      return const [];
    }
    current = mapped ?? current;
    final revision = CinemaShowCalendar.of(current.title)?.revision ?? 0;
    if (_matchedRevision == revision &&
        _matchedAnchor?.key == current.key &&
        identical(_matchedAnchor?.title, current.title)) {
      return List.of(_matchedRows);
    }
    final result = <CinemaPlaybackCandidate>[];
    final clip = cinemaVarietyCategory(current.title.category)
        ? current.showEpisode
        : null;
    final (:dates, :issues) = clip?.plainBroadcast == true
        ? _broadcastEvidence(
            clip!,
            _loaded.values.where(
              (t) =>
                  cinemaVarietyCategory(t.category) &&
                  !cinemaVarietyEdition.hasMatch(t.title) &&
                  cinemaSamePlaybackWork(current.title, t),
            ),
          )
        : (dates: const <String>{}, issues: const <String>{});
    for (final variant in variants) {
      final title = loaded(variant);
      if (title == null) continue;
      for (var route = 0; route < title.routes.length; route++) {
        final editions =
            cinemaSamePlaybackWork(current.title, title) &&
            _movie(current.title) &&
            _movie(title) &&
            cinemaHasMovieVersions(current.title, current.routeIndex) &&
            cinemaHasMovieVersions(title, route);
        var matched = cinemaMatchPlaybackEpisode(
          current: current,
          target: title,
          routeIndex: route,
        );
        if (matched == null &&
            clip?.plainBroadcast == true &&
            !cinemaVarietyEdition.hasMatch(title.title) &&
            cinemaSamePlaybackWork(current.title, title)) {
          final alternatives = [
            for (final (i, e) in title.routes[route].episodes.indexed)
              if (CinemaShowEpisode.forRoute(title, title.routes[route], e)
                  case final to
                  when to.plainBroadcast &&
                      to.part == clip!.part &&
                      (clip.day.isEmpty ||
                          to.day.isEmpty ||
                          clip.day == to.day) &&
                      (clip.issue.isEmpty ||
                          to.issue.isEmpty ||
                          clip.issue == to.issue) &&
                      (to.day.isNotEmpty &&
                              (to.day == clip.day ||
                                  dates.length == 1 &&
                                      dates.contains(to.day)) ||
                          to.issue.isNotEmpty &&
                              (to.issue == clip.issue ||
                                  issues.length == 1 &&
                                      issues.contains(to.issue))))
                i,
          ];
          if (alternatives.length == 1) matched = alternatives.single;
        }
        final moreCuts = matched != null && clip?.namedPure == true;
        final episodes = editions
            ? List.generate(
                title.routes[route].episodes.length,
                (index) => index,
              )
            : [
                ?matched,
                if (clip?.official == true &&
                    clip!.section == CinemaShowSection.main &&
                    cinemaSamePlaybackWork(current.title, title))
                  for (final (i, e) in title.routes[route].episodes.indexed)
                    if (i != matched)
                      if (CinemaShowEpisode.forRoute(
                            title,
                            title.routes[route],
                            e,
                          )
                          case final other
                          when other.official &&
                              other.section == clip.section &&
                              other.issue == clip.issue &&
                              other.day == clip.day &&
                              other.part == clip.part)
                        i,
                if (moreCuts)
                  ..._matchingCuts(
                    current,
                    title,
                    title.routes[route],
                  ).where((i) => i != matched),
              ];

        for (final episode in episodes) {
          result.add(
            CinemaPlaybackCandidate(
              title: title,
              source: sourceFor(title),
              routeIndex: route,
              episodeIndex: episode,
            ),
          );
        }
      }
    }
    _matchedRevision = revision;
    _matchedAnchor = current;
    _matchedRows = orderCinemaCandidates(result, sourceOrder);
    return List.of(_matchedRows);
  }
}

int cinemaCandidateQuality(CinemaPlaybackCandidate candidate) {
  final episode = cinemaVersionQuality(candidate.episode.name);
  if (cinemaHasMovieVersions(candidate.title, candidate.routeIndex) &&
      episode != 0) {
    return episode;
  }
  final route = cinemaVersionQuality(candidate.route.name);
  return route != 0 ? route : cinemaVariantQuality(candidate.title);
}

List<CinemaPlaybackCandidate> orderCinemaCandidates(
  Iterable<CinemaPlaybackCandidate> candidates,
  Iterable<String> sourceOrder,
) {
  final priority = {
    for (final entry in sourceOrder.toList().indexed) entry.$2: entry.$1,
  };
  final sorted = candidates.toList().indexed.toList()
    ..sort((a, b) {
      final source = (priority[a.$2.source.id] ?? priority.length).compareTo(
        priority[b.$2.source.id] ?? priority.length,
      );
      if (source != 0) return source;
      final quality = cinemaCandidateQuality(
        b.$2,
      ).compareTo(cinemaCandidateQuality(a.$2));
      return quality != 0 ? quality : a.$1.compareTo(b.$1);
    });
  return sorted.map((entry) => entry.$2).toList();
}
