import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import 'package:flutter/services.dart' show PlatformException;
import 'cinema_media_identity.dart';
import 'cinema_movie_versions.dart';
import 'cinema_models.dart';
import 'cinema_repository.dart' show CinemaRepository;
import 'cinema_store.dart' show bundledCinemaSources;
import 'cinema_nas_media.dart';
import 'cinema_tv_focus.dart';

typedef WebCastTarget = ({
  CinemaTitle title,
  CinemaSource source,
  int road,
  int episode,
  int seconds,
  String namespace,
});

typedef WebCastSearch =
    Future<List<CinemaTitle>> Function(CinemaSource, String);

bool _fullFilmLabel(String value) => RegExp(
  r'^(?:播放|正片|高清|蓝光|超清|完整版|(?:F?HD|BD|SD|DVD|UHD|4K|720P?|1080P?|2160P?)(?:中字|国语|英语|中英双字|高清|版)?)$',
  caseSensitive: false,
).hasMatch(value.replaceAll(RegExp(r'\s+'), ''));

bool _movieRecord(CinemaTitle row) =>
    !RegExp(
      '解说|影评|预告|花絮|片段|速看|短剧|连续剧|电视剧|动漫|综艺|剧集',
    ).hasMatch('${row.title} ${row.category}') &&
    RegExp('电影|電影|片|movie|film', caseSensitive: false).hasMatch(row.category);

bool _castMedia(CinemaEpisode episode) {
  try {
    requireHttpUrl(episode.url);
    return !isNASMediaReference(episode.url);
  } on FormatException {
    return false;
  }
}

Future<List<CinemaTitle>> webCastFilmSearch(
  CinemaRepository repository,
  CinemaSource source,
  String title,
) async {
  final partial = <String, CinemaTitle>{};
  void accept(List<CinemaTitle> rows) {
    for (final row in rows) {
      if (row.sourceId != source.id ||
          !_movieRecord(row) ||
          !cinemaSameSearchTitle(row.title, title, row.year)) {
        continue;
      }
      if (!partial.containsKey(row.id) || row.routes.isNotEmpty) {
        partial[row.id] = row;
      }
    }
  }

  try {
    final page = await repository
        .searchProgressive(source, title, onBatch: accept)
        .timeout(const Duration(milliseconds: 3500));
    accept(page.items);
  } on Exception {
    // An alternate keyword can time out after the primary title already hit.
  }
  return partial.values.toList();
}

/// Resolve only local, enabled providers. The sender cannot supply a URL,
/// playback headers, credentials or an arbitrary local network destination.
Future<WebCastTarget> resolveTVWebCast(
  Map<String, dynamic> input,
  String namespace,
  Iterable<CinemaSource> enabled,
  Future<CinemaTitle> Function(CinemaSource, CinemaTitle) detail, {
  WebCastSearch? search,
  void Function()? onFallback,
}) async {
  String field(String key, int limit, {bool required = true}) {
    final value = input[key] ?? '';
    if (value is! String ||
        value.length > limit ||
        (required && value.trim().isEmpty)) {
      throw const FormatException();
    }
    if (RegExp(
      r'[\x00-\x1f\x7f]|://|(?:^|\s)(?:magnet|data|file|blob):',
      caseSensitive: false,
    ).hasMatch(value)) {
      throw const FormatException();
    }
    return value.trim();
  }

  final id = field('titleId', 32);
  final src = field('sourceId', 64);
  final title = field('title', 256);
  final name = field('episodeName', 256);
  final route = field('routeName', 128, required: false);
  final hash = field('episodeHash', 64, required: false);
  final position = input['position'];
  if (input['namespace'] != namespace ||
      namespace.isEmpty ||
      !RegExp(r'^\d{1,20}(?:~s[1-9]\d{0,3})?$').hasMatch(id) ||
      !RegExp(r'^maccms-[a-z0-9-]+$').hasMatch(src) ||
      hash.isNotEmpty && !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ||
      position is! int ||
      position < 0 ||
      position > 604800) {
    throw const FormatException();
  }
  final providers = enabled
      .where((s) => s.enabled && s.kind == CinemaSourceKind.maccms)
      .toList();
  final source = providers.where((s) => s.id == src).firstOrNull;
  final film = !id.contains('~s') && _fullFilmLabel(name);
  // A phone may have an enabled preset which the TV has turned off. In that
  // case never query it, only look on TV-enabled services for the full movie.
  if (source == null &&
      (!film ||
          search == null ||
          !bundledCinemaSources.any(
            (s) => s.id == src && s.kind == CinemaSourceKind.maccms,
          ))) {
    throw const FormatException('source');
  }
  String normalize(String label) =>
      label.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  WebCastTarget? match(
    CinemaSource provider,
    CinemaTitle actual, {
    bool alternate = false,
  }) {
    if (actual.sourceId != provider.id) return null;
    final hits = <({int road, int episode, int rank})>[];
    for (final (i, road) in actual.routes.indexed) {
      final edition =
          film && _movieRecord(actual) && cinemaHasMovieVersions(actual, i);
      for (final (j, ep) in road.episodes.indexed) {
        if (!_castMedia(ep)) continue;
        final exact =
            !alternate &&
            hash.isNotEmpty &&
            sha256.convert(utf8.encode(ep.url)).toString() == hash;
        final sameLabel = normalize(ep.name) == normalize(name);
        if (alternate ? !edition : !exact && !sameLabel && !edition) continue;
        // Do not reinterpret a series part, preview or commentary as a film.
        if (film &&
            !exact &&
            !edition &&
            (!sameLabel || RegExp('解说|预告|花絮').hasMatch(actual.category))) {
          continue;
        }
        final preferred = edition && j == cinemaPreferredEpisode(actual, i);
        final playable =
            edition &&
            RegExp(
              r'\.m3u8(?:[?#]|$)|\.mp4(?:[?#]|$)',
              caseSensitive: false,
            ).hasMatch(ep.url);
        hits.add((
          road: i,
          episode: j,
          rank:
              (exact ? 64 : 0) +
              (sameLabel ? 32 : 0) +
              (!alternate && route.isNotEmpty && road.name == route ? 16 : 0) +
              (playable ? 8 : 0) +
              (preferred ? 4 : 0),
        ));
      }
    }
    hits.sort((a, b) => b.rank.compareTo(a.rank));
    if (hits.isEmpty || hits.length > 1 && hits[0].rank == hits[1].rank) {
      return null;
    }
    return (
      title: actual,
      source: provider,
      road: hits.first.road,
      episode: hits.first.episode,
      seconds: position,
      namespace: namespace,
    );
  }

  final original = CinemaTitle(id: id, sourceId: src, title: title);
  CinemaTitle? record;
  try {
    if (source != null) {
      record = await detail(
        source,
        original,
      ).timeout(const Duration(seconds: 5));
    }
  } on Exception {
    if (!film || search == null) rethrow;
  }
  if (record != null && source != null) {
    if (record.id != id || record.sourceId != src) {
      throw const FormatException('identity');
    }
    if (film &&
        !cinemaSameSearchTitle(record.title, title, record.year) &&
        !cinemaTitleAliases(
          record.aliases,
        ).any((alias) => cinemaSameSearchTitle(alias, title, record!.year))) {
      throw const FormatException('identity');
    }
    final hit = match(source, record);
    if (hit != null) return hit;
  }
  if (!film || search == null) throw const FormatException('episode');
  onFallback?.call();

  // Legacy PWA requests do not contain a year. Only recover a full movie
  // when the TV catalogues agree; require confirmation with the year shown.
  final year = cinemaCatalogYear(record?.year ?? '');
  final options = await Future.wait(
    providers.map((provider) async {
      try {
        final found = await search(
          provider,
          title,
        ).timeout(const Duration(seconds: 4));
        return found
            .where(
              (item) =>
                  item.sourceId == provider.id &&
                  RegExp(r'^\d{1,20}$').hasMatch(item.id) &&
                  _movieRecord(item) &&
                  cinemaSameSearchTitle(item.title, title, item.year) &&
                  RegExp(
                    r'^(19|20)\d\d$',
                  ).hasMatch(cinemaCatalogYear(item.year)) &&
                  (year.isEmpty || cinemaCatalogYear(item.year) == year),
            )
            .map((item) => (provider, item))
            .toList();
      } on Exception {
        return <(CinemaSource, CinemaTitle)>[];
      }
    }),
  );
  final candidates = options.expand((rows) => rows).toList();
  if (candidates.isEmpty) throw const FormatException('missing');
  bool conflicts(String Function(CinemaTitle) key) =>
      [
        ?record,
        ...candidates.map((e) => e.$2),
      ].map(key).where((s) => s.isNotEmpty).toSet().length >
      1;
  if (conflicts((t) => cinemaCatalogYear(t.year)) ||
      conflicts((t) => t.imdbId) ||
      conflicts((t) => t.doubanId)) {
    throw const FormatException('ambiguous');
  }
  // MacCMS search uses ac=detail. Reuse that independently verified response,
  // even if a second request by ID would fail. Prefer another host after an
  // outage, but keep an exact same-source record as a last resort.
  final ordered = [
    ...candidates.where((entry) => entry.$1.id != src),
    ...candidates.where((entry) => entry.$1.id == src),
  ];
  for (final (provider, row) in ordered) {
    final found = match(provider, row, alternate: true);
    if (found != null) return found;
  }
  final results = await Future.wait(
    ordered.take(8).map((pair) async {
      final (provider, row) = pair;
      try {
        final full = await detail(
          provider,
          row,
        ).timeout(const Duration(seconds: 4));
        if (full.id != row.id ||
            !cinemaSameSearchTitle(full.title, title, row.year) ||
            cinemaCatalogYear(full.year) != cinemaCatalogYear(row.year)) {
          return null;
        }
        return match(provider, full, alternate: true);
      } on Exception {
        return null;
      }
    }),
  );
  final backup = results.whereType<WebCastTarget>().firstOrNull;
  if (backup == null) throw const FormatException('missing');
  return backup;
}

class CinemaTVWebCast extends StatefulWidget {
  const CinemaTVWebCast({
    super.key,
    required this.client,
    required this.sources,
    required this.detail,
    this.search,
  });
  final CinemaNASClient client;
  final Iterable<CinemaSource> Function() sources;
  final Future<CinemaTitle> Function(CinemaSource, CinemaTitle) detail;
  final WebCastSearch? search;

  @override
  State<CinemaTVWebCast> createState() => _CinemaTVWebCastState();
}

class _CinemaTVWebCastState extends State<CinemaTVWebCast> {
  WebCastTarget? _target;
  String _window = '', _code = '', _status = '正在获取投屏码…';
  bool _retry = false, _checking = false;
  Timer? _timer;
  int _readFailures = 0;
  final _action = FocusNode();
  bool get _visible => mounted && ModalRoute.of(context)?.isCurrent == true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_visible) unawaited(_start());
    });
  }

  Future<void> _close(String id) async {
    if (id.isEmpty) return;
    try {
      await widget.client.call('webCastClose', {'id': id});
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_close(_window));
    _action.dispose();
    super.dispose();
  }

  void _message(String text) {
    if (!mounted) return;
    _timer?.cancel();
    setState(() {
      _code = '';
      _status = text;
      _retry = true;
      _target = null;
      _checking = false;
    });
    _focus();
  }

  void _focus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_visible && _action.canRequestFocus) _action.requestFocus();
    });
  }

  Future<void> _start() async {
    setState(() {
      _status = '正在获取投屏码…';
      _retry = false;
      _readFailures = 0;
      _target = null;
      _code = '';
    });
    final client = widget.client;
    try {
      final session = await client.call('currentSession');
      if (!mounted) return;
      final ns = session['namespace'];
      if (ns is! String || ns.isEmpty) {
        _message('请先在电视和手机登录同一个 NAS 账号');
        return;
      }
      final ready = await client.call('webCastOpen', {'namespace': ns});
      final id = ready['id'] as String;
      if (!mounted) {
        await client.call('webCastClose', {'id': id});
        return;
      }
      _window = id;
      setState(() {
        _code = ready['code'] as String;
        _status = '在手机 NAKU 中点「投屏」，输入上方号码 · 2 分钟内有效';
      });
      _poll(id, ns, ready['expires'] as int);
    } catch (_) {
      _message('无法生成投屏码，请检查 NAS 连接');
    }
  }

  void _poll(String id, String ns, int expires) {
    _timer = Timer(const Duration(seconds: 2), () async {
      if (!mounted || _window != id) return;
      if (DateTime.now().millisecondsSinceEpoch >= expires) {
        _message('投屏码已过期');
        return;
      }
      if (!_visible ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        _poll(id, ns, expires);
        return;
      }
      try {
        final result = await widget.client.call('webCastPoll', {'id': id});
        _readFailures = 0;
        if (!mounted || _window != id) return;
        if (result['expired'] == true) {
          _message('投屏码已过期');
          return;
        }
        final request = result['request'];
        if (request == null) {
          _poll(id, ns, expires);
          return;
        }
        setState(() {
          _code = '';
          _status = '正在匹配同一集…';
        });
        final target = await resolveTVWebCast(
          Map<String, dynamic>.from(request as Map),
          ns,
          widget.sources(),
          widget.detail,
          search: widget.search,
          onFallback: () {
            if (mounted && _window == id) {
              setState(() => _status = '正在查找同一部电影的其他片源…');
            }
          },
        ).timeout(const Duration(seconds: 15));
        if (!mounted || _window != id) return;
        setState(() {
          _target = target;
        });
        _focus();
      } catch (error) {
        if (!mounted || _window != id) return;
        final reading = _code.isNotEmpty;
        if (reading &&
            error is PlatformException &&
            const {'nas_expired', 'nas_forbidden'}.contains(error.code)) {
          _message('电视无法读取 NAS 投屏请求，请检查登录和目录权限');
        } else if (reading &&
            error is! FormatException &&
            ++_readFailures <= 3) {
          _poll(id, ns, expires);
        } else if (reading) {
          _message('未能读取投屏请求，请重新获取投屏码');
        } else if (error is FormatException) {
          _message(switch (error.message) {
            'source' => '电视未启用手机选中的片源',
            'identity' || 'ambiguous' => '存在不同版本，无法确认同一部影片',
            'missing' => '电视暂时找不到这部电影的可用正片',
            'episode' => '片源没有唯一匹配的集数，请换一条线路',
            _ => '投屏信息不完整，请重新投屏',
          });
        } else {
          _message('电视未能读取片源，请换一条线路再投屏');
        }
      }
    });
  }

  Future<void> _confirm(WebCastTarget target) async {
    if (_checking) return;
    _checking = true;
    try {
      final account = await widget.client.call('currentSession');
      if (!_visible) return;
      if (account['namespace'] != target.namespace ||
          !widget.sources().any((s) => s.enabled && s.id == target.source.id)) {
        _message('账号或片源已更改，请重新投屏');
        return;
      }
      if (mounted) Navigator.pop(context, target);
    } catch (_) {
      _message('请检查 NAS 连接后重试');
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final primary = target != null || _retry;
    return AlertDialog(
      backgroundColor: const Color(0xff191a1d),
      title: Text(
        target == null ? '手机投屏' : target.title.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_code.length == 6)
            Text(
              '${_code.substring(0, 3)} ${_code.substring(3)}',
              style: const TextStyle(
                fontSize: 48,
                fontWeight: FontWeight.bold,
                letterSpacing: 4,
              ),
            ),
          Text(
            target == null
                ? _status
                : [
                    if (target.title.year.isNotEmpty) target.title.year,
                    target
                        .title
                        .routes[target.road]
                        .episodes[target.episode]
                        .name,
                    target.source.name,
                    if (target.seconds > 0)
                      '从 ${target.seconds ~/ 60}:${(target.seconds % 60).toString().padLeft(2, "0")} 继续',
                  ].join(' · '),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, color: Color(0xffdedee3)),
          ),
        ],
      ),
      actions: [
        FilledButton(
          autofocus: !primary,
          style: CinemaTVButtons.style(),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (primary)
          FilledButton(
            focusNode: _action,
            style: CinemaTVButtons.style(primary: true),
            onPressed: target == null ? _start : () => _confirm(target),
            child: Text(target == null ? '重新获取' : '播放'),
          ),
      ],
    );
  }
}
