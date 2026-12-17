import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'cinema_store.dart';

String cinemaSeasonKey({
  required String account,
  required String work,
  required int? season,
  required String edition,
  String? isolated,
}) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          'season-skip-v1',
          account,
          work,
          season,
          edition,
          isolated,
        ]),
      ),
    )
    .toString();

enum CinemaSkipMode { ask, auto, off }

enum CinemaSkipPart { intro, outro }

class CinemaSeasonMarks {
  const CinemaSeasonMarks({
    this.intro = 0,
    this.tail = 0,
    this.duration = 0,
    this.mode = CinemaSkipMode.ask,
  });
  final int intro, tail, duration;
  final CinemaSkipMode mode;
  static const storage = 'localSeasonMarksV1';
  bool get empty => intro <= 0 && tail <= 0;
  static CinemaSeasonMarks read(CinemaStore store, String id) {
    final all = store.extras[storage];
    final row = all is Map ? all[id] : null;
    if (row is! Map) return const CinemaSeasonMarks();
    int number(String field) => row[field] is int ? row[field] : 0;
    return CinemaSeasonMarks(
      intro: number('intro'),
      tail: number('tail'),
      duration: number('duration'),
      mode:
          CinemaSkipMode.values
              .where((v) => v.name == row['mode'])
              .firstOrNull ??
          CinemaSkipMode.ask,
    );
  }

  bool matches(int length) =>
      duration >= 180000 &&
      length >= 180000 &&
      (length - duration).abs() <= duration * .06;
  CinemaSeasonMarks withMode(CinemaSkipMode value) => CinemaSeasonMarks(
    intro: intro,
    tail: tail,
    duration: duration,
    mode: value,
  );
  CinemaSeasonMarks? marked(CinemaSkipPart part, int position, int length) {
    final value = part == CinemaSkipPart.intro ? position : length - position;
    if (length < 180000 ||
        value < 10000 ||
        value > length * .25 ||
        value > 900000) {
      return null;
    }
    return CinemaSeasonMarks(
      duration: length,
      intro: part == CinemaSkipPart.intro
          ? value
          : matches(length)
          ? intro
          : 0,
      tail: part == CinemaSkipPart.outro
          ? value
          : matches(length)
          ? tail
          : 0,
      mode: mode,
    );
  }

  Future<void> save(CinemaStore store, String id) async {
    final old = store.extras[storage];
    final all = <String, dynamic>{
      if (old is Map) ...Map<String, dynamic>.from(old),
    }..remove(id);
    if (!empty) {
      all[id] = {
        'duration': duration,
        'intro': intro,
        'tail': tail,
        'mode': mode.name,
      };
    }
    while (all.length > 300) {
      all.remove(all.keys.first);
    }
    await store.setExtra(storage, all);
  }
}

/// Each edge can be used at most once per episode, even after seeking back.
/// A user-initiated seek into the credits must leave the credits visible.
class CinemaSkipRun {
  CinemaSkipRun(this.marks);
  CinemaSeasonMarks marks;
  final used = <CinemaSkipPart>{};
  int? _last;
  CinemaSkipPart? offer(int position, int length) {
    final previous = _last;
    _last = position;
    if (marks.mode == CinemaSkipMode.off || !marks.matches(length)) return null;
    if (position >= 500 &&
        position + 3000 < marks.intro &&
        marks.intro <= length * .25 &&
        !used.contains(CinemaSkipPart.intro)) {
      if (previous == null && position > 4000) used.add(CinemaSkipPart.intro);
      return used.contains(CinemaSkipPart.intro) ? null : CinemaSkipPart.intro;
    }
    final end = length - marks.tail;
    if (marks.tail >= 10000 &&
        marks.tail <= length * .25 &&
        position >= end &&
        position < length - 8500 &&
        !used.contains(CinemaSkipPart.outro)) {
      if (previous == null ||
          previous >= end && position - end > 4000 ||
          position - previous > 4000) {
        used.add(CinemaSkipPart.outro);
        return null;
      }
      return CinemaSkipPart.outro;
    }
    return null;
  }

  void userSeek(int target, int length) {
    if (target < marks.intro) used.add(CinemaSkipPart.intro);
    if (target >= length - marks.tail) used.add(CinemaSkipPart.outro);
    _last = target;
  }
}

class CinemaSkipEditor extends StatefulWidget {
  const CinemaSkipEditor({
    super.key,
    required this.run,
    required this.single,
    required this.duration,
    required this.position,
    required this.save,
    required this.active,
  });
  final CinemaSkipRun run;
  final bool single;
  final Duration Function() duration, position;
  final Future<void> Function(CinemaSeasonMarks) save;
  final bool Function() active;
  @override
  State<CinemaSkipEditor> createState() => _SkipEditorState();
}

class _SkipEditorState extends State<CinemaSkipEditor> {
  String? error;
  bool busy = false;
  Future<void> apply(CinemaSeasonMarks? next) async {
    if (!widget.active() || busy) return;
    if (next == null) {
      setState(() => error = '请在片头或片尾四分之一内标记，至少留出 10 秒');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save(next);
    } catch (_) {
      error = '未能保存标记';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.run.marks;
    String time(int ms) =>
        '${ms ~/ 60000}:${((ms ~/ 1000) % 60).toString().padLeft(2, '0')}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(),
        for (final part in CinemaSkipPart.values)
          ListTile(
            leading: Icon(
              part == CinemaSkipPart.intro ? Icons.skip_next : Icons.last_page,
            ),
            title: Text(part == CinemaSkipPart.intro ? '此处为片头结束' : '此处为片尾开始'),
            trailing: Text(
              part == CinemaSkipPart.intro
                  ? m.intro > 0
                        ? time(m.intro)
                        : ''
                  : m.tail > 0
                  ? '剩余 ${time(m.tail)}'
                  : '',
            ),
            onTap: () => apply(
              m.marked(
                part,
                widget.position().inMilliseconds,
                widget.duration().inMilliseconds,
              ),
            ),
          ),
        if (!m.empty) ...[
          ListTile(
            leading: const Icon(Icons.repeat),
            title: Text(widget.single ? '本集跳过' : '同季跳过'),
            trailing: Text(switch (m.mode) {
              CinemaSkipMode.ask => '提示跳过',
              CinemaSkipMode.auto => '自动跳过',
              CinemaSkipMode.off => '关闭',
            }),
            onTap: () => apply(
              m.withMode(CinemaSkipMode.values[(m.mode.index + 1) % 3]),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.clear),
            title: const Text('清除片头片尾标记'),
            onTap: () => apply(const CinemaSeasonMarks()),
          ),
        ],
        if (error != null) ListTile(title: Text(error!)),
        const Divider(),
      ],
    );
  }
}
