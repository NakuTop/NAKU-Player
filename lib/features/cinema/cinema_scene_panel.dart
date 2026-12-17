import 'package:flutter/material.dart';
import 'cinema_scene_marks.dart';

class CinemaScenePanel extends StatefulWidget {
  const CinemaScenePanel({
    super.key,
    required this.session,
    required this.position,
    required this.active,
    required this.changes,
    required this.label,
    this.skipControls,
  });
  final CinemaSceneScope Function() session;
  final Duration Function() position;
  final bool Function() active;
  final Listenable? changes;
  final Widget? skipControls;
  final String Function(Duration) label;
  @override
  State<CinemaScenePanel> createState() => _CinemaScenePanelState();
}

class _CinemaScenePanelState extends State<CinemaScenePanel> {
  List<CinemaSceneMark> _items = [];
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_check);
    _refresh();
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (mounted && !widget.active()) {
      setState(() {
        _items = [];
      });
    }
  }

  Future<void> _refresh({CinemaSceneMark? add, CinemaSceneMark? remove}) async {
    if (!widget.active() || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = await CinemaSceneMarks.instance.update(
        widget.session(),
        add: add,
        remove: remove,
      );
      if (mounted && widget.active()) _items = items;
    } catch (_) {
      _error = '暂时无法读写本机书签';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _jump(CinemaSceneMark item) {
    if (!widget.active()) return;
    final at = widget.session().replay(item);
    if (at == null) {
      setState(() => _error = '当前剪辑不同，请切回原版本');
    } else {
      Navigator.pop(context, at);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active()) return const ListTile(title: Text('播放或账号已切换'));
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        children: [
          ListTile(
            autofocus: true,
            leading: const Icon(Icons.bookmark_add_outlined),
            title: const Text('记住此刻'),
            onTap: () {
              if (widget.active() && !_busy) {
                _refresh(add: widget.session().mark(widget.position()));
              }
            },
          ),
          ?widget.skipControls,
          if (_error != null) ListTile(title: Text(_error!)),
          for (final item in _items)
            ListTile(
              leading: const Icon(Icons.replay_rounded),
              title: Text(widget.label(item.position)),
              subtitle: widget.session().replay(item) == null
                  ? const Text('其他剪辑')
                  : null,
              onTap: () => _jump(item),
              trailing: IconButton(
                tooltip: '删除书签',
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _refresh(remove: item),
              ),
            ),
        ],
      ),
    );
  }
}
