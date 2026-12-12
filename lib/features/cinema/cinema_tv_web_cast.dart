import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import 'cinema_models.dart';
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

/// Resolve only local, enabled providers. The sender cannot supply a URL,
/// playback headers, credentials or an arbitrary local network destination.
Future<WebCastTarget> resolveTVWebCast(
  Map<String, dynamic> input,
  String namespace,
  Iterable<CinemaSource> enabled,
  Future<CinemaTitle> Function(CinemaSource, CinemaTitle) detail,
) async {
  String field(String key, int limit, {bool required = true}) {
    final value = input[key] ?? '';
    if (value is! String ||
        value.length > limit ||
        (required && value.trim().isEmpty)) {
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
  final source = enabled
      .where(
        (s) => s.enabled && s.id == src && s.kind == CinemaSourceKind.maccms,
      )
      .firstOrNull;
  if (source == null) throw const FormatException();
  final actual = await detail(
    source,
    CinemaTitle(id: id, sourceId: src, title: title),
  );
  if (actual.sourceId != src || actual.id != id) throw const FormatException();

  String normalize(String label) =>
      label.replaceAll(RegExp(r'\s+'), '').toLowerCase();
  final hits = <({int road, int episode, int rank})>[];
  for (final (i, road) in actual.routes.indexed) {
    for (final (j, ep) in road.episodes.indexed) {
      final exact =
          hash.isNotEmpty &&
          sha256.convert(utf8.encode(ep.url)).toString() == hash;
      final sameLabel = normalize(ep.name) == normalize(name);
      if (!exact && !sameLabel) continue;
      hits.add((
        road: i,
        episode: j,
        rank:
            (exact ? 4 : 0) +
            (sameLabel ? 2 : 0) +
            (route.isNotEmpty && road.name == route ? 1 : 0),
      ));
    }
  }
  hits.sort((a, b) => b.rank.compareTo(a.rank));
  if (hits.isEmpty || hits.length > 1 && hits[0].rank == hits[1].rank) {
    throw const FormatException('Episode missing or ambiguous');
  }
  final match = hits.first;
  requireHttpUrl(actual.routes[match.road].episodes[match.episode].url);
  return (
    title: actual,
    source: source,
    road: match.road,
    episode: match.episode,
    seconds: position,
    namespace: namespace,
  );
}

class CinemaTVWebCast extends StatefulWidget {
  const CinemaTVWebCast({
    super.key,
    required this.client,
    required this.sources,
    required this.detail,
  });
  final CinemaNASClient client;
  final Iterable<CinemaSource> Function() sources;
  final Future<CinemaTitle> Function(CinemaSource, CinemaTitle) detail;

  @override
  State<CinemaTVWebCast> createState() => _CinemaTVWebCastState();
}

class _CinemaTVWebCastState extends State<CinemaTVWebCast> {
  WebCastTarget? _target;
  String _window = '', _code = '', _status = '正在获取投屏码…';
  bool _retry = false, _checking = false;
  Timer? _timer;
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
        ).timeout(const Duration(seconds: 15));
        if (!mounted || _window != id) return;
        setState(() {
          _target = target;
        });
        _focus();
      } catch (_) {
        _message('未能匹配本集，请检查账号和片源后重试');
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
                : '${target.title.routes[target.road].episodes[target.episode].name} · ${target.source.name}' +
                      (target.seconds > 0
                          ? ' · 从 ${target.seconds ~/ 60}:${(target.seconds % 60).toString().padLeft(2, "0")} 继续'
                          : ''),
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
