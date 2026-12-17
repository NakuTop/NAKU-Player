import 'dart:async';
import 'package:flutter/material.dart';
import 'cinema_remote_session.dart';

Future<void> showCinemaPhoneRemote(
  BuildContext context,
  CinemaPhoneRemote remote,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => CinemaPhoneRemotePanel(remote: remote),
);

class CinemaPhoneRemotePanel extends StatefulWidget {
  const CinemaPhoneRemotePanel({super.key, required this.remote});
  final CinemaPhoneRemote remote;
  @override
  State<CinemaPhoneRemotePanel> createState() => _RemotePanel();
}

class _RemotePanel extends State<CinemaPhoneRemotePanel>
    with WidgetsBindingObserver {
  Timer? _timer;
  double? _drag;
  bool _busy = false, _foreground = true, _pending = false;
  RemoteMap _row = {};
  String? _error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _start();
    });
  }

  void _start() {
    _timer?.cancel();
    _send('status');
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (widget.remote.closed) {
        _timer?.cancel();
        return;
      }
      if (mounted &&
          _drag == null &&
          ModalRoute.of(context)?.isCurrent == true) {
        _send('status');
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_foreground && mounted) _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _send(String action, [int? arg, String? media]) async {
    if (!_foreground || !mounted || _pending || action == 'status' && _busy) {
      return;
    }
    final ticket = media ?? _row['media'];
    if (action != 'status') {
      setState(() => _pending = true);
      while (_busy && mounted && _foreground) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      if (!mounted || !_foreground) {
        _pending = false;
        return;
      }
    }
    _busy = true;
    try {
      final row = await widget.remote
          .request(action, arg: arg, media: ticket)
          .timeout(const Duration(seconds: 7));
      if (!mounted || !_foreground) return;
      if (row['stale'] == true || row['busy'] == true) {
        setState(() {
          _error = row['stale'] == true ? '电视已切集，正在刷新' : '电视正在处理操作';
          _row = {};
          _drag = null;
        });
        return;
      }
      setState(() {
        if (row['media'] != _row['media']) _drag = null;
        _row = row;
        _error = null;
      });
    } catch (_) {
      if (mounted && _foreground) {
        setState(() {
          _row = {};
          _drag = null;
          _error = widget.remote.closed ? '本次投屏已结束' : '暂时未连接到电视';
        });
      }
    } finally {
      _busy = false;
      if (mounted) setState(() => _pending = false);
    }
  }

  Future<void> _choose(String kind, String caption) async {
    final items = List<String>.from(_row[kind] ?? const []);
    final media = _row['media'] as String?;
    final index = _row['${kind}Index'];
    final selected = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      builder: (context) => ListView.builder(
        shrinkWrap: true,
        itemCount: items.length + 1,
        itemBuilder: (_, i) => i == 0
            ? ListTile(
                title: Text(
                  caption,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              )
            : ListTile(
                title: Text(items[i - 1]),
                trailing: index == i - 1 ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, i - 1),
              ),
      ),
    );
    if (selected != null && mounted) await _send(kind, selected, media);
  }

  String _time(num value) {
    final s = value ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final duration = (_row['duration'] as num?)?.toDouble() ?? 0;
    final end = (_row['seekEnd'] as num?)?.toDouble() ?? duration;
    final pos = (_drag ?? (_row['position'] as num?)?.toDouble() ?? 0).clamp(
      0.0,
      duration,
    );
    final active = _row['ready'] == true && !_pending;
    final playing = _row['playing'] == true;
    Widget button(String action, IconData icon, String hint, bool enabled) =>
        IconButton(
          onPressed: enabled && active ? () => _send(action) : null,
          icon: Icon(icon),
          tooltip: hint,
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.connected_tv),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _row['title'] ?? '电视遥控器',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                  tooltip: '收起',
                ),
              ],
            ),
            if (_error != null)
              ListTile(title: Text(_error!))
            else if (_row['ready'] != true)
              const Padding(
                padding: EdgeInsets.all(24),
                child: LinearProgressIndicator(),
              )
            else ...[
              Slider(
                value: pos.toDouble(),
                max: duration > 0 ? duration : 1,
                onChanged: !active || duration <= 0 || end <= 0
                    ? null
                    : (v) => setState(() => _drag = v.clamp(0.0, end)),
                onChangeEnd: (v) {
                  final to = (_drag ?? v).round();
                  setState(() => _drag = null);
                  _send('seek', to);
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(_time(pos)), Text(_time(duration))],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  button(
                    'prev',
                    Icons.skip_previous_rounded,
                    '上一集',
                    _row['prev'] == true,
                  ),
                  IconButton.filled(
                    iconSize: 38,
                    tooltip: playing ? '暂停' : '播放',
                    onPressed: active
                        ? () => _send(playing ? 'pause' : 'play')
                        : null,
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                  ),
                  button(
                    'next',
                    Icons.skip_next_rounded,
                    '下一集',
                    _row['next'] == true,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final entry in const {
                    'episode': '选集',
                    'audio': '音轨',
                    'subtitle': '字幕',
                  }.entries)
                    if ((_row[entry.key] as List?)?.isNotEmpty == true)
                      OutlinedButton(
                        onPressed: active
                            ? () => _choose(entry.key, entry.value)
                            : null,
                        child: Text(entry.value),
                      ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
