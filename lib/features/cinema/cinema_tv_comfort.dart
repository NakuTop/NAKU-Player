import 'package:flutter/material.dart';
import 'cinema_store.dart';
import 'cinema_tv_focus.dart';

class CinemaTVComfort {
  CinemaTVComfort(Map<String, dynamic> extras)
    : _data = extras[storage] is Map
          ? Map<String, dynamic>.from(extras[storage] as Map)
          : {};
  static const storage = 'tvPlaybackControlsV1';
  final Map<String, dynamic> _data;
  int get step =>
      const [5, 10, 15, 30].contains(_data['step']) ? _data['step'] as int : 10;
  int get hide =>
      const [3, 5, 8, 0].contains(_data['hide']) ? _data['hide'] as int : 5;
  bool get confirmToggles => _data['pause'] == true;
  bool get restoreFocus => _data['focus'] != false;
  bool get phone => _data['remote'] != false;
  bool get adaptive => _data['adaptive'] != false;

  Duration preview(
    Duration from,
    Duration limit, {
    required bool forward,
    required bool repeat,
  }) {
    final seconds = (forward ? step : -step) * (repeat ? 3 : 1);
    final target = from + Duration(seconds: seconds);
    return target < Duration.zero
        ? Duration.zero
        : target > limit
        ? limit
        : target;
  }
}

Future<void> showCinemaTVComfort(
  BuildContext context,
  CinemaStore store,
) async {
  final prefs = CinemaTVComfort(store.extras);
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, redraw) {
        Widget row(
          String label,
          String key,
          Object value,
          Map<Object, String> options, {
          bool first = false,
        }) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextButton(
              autofocus: first,
              style: CinemaTVButtons.style(),
              onPressed: () async {
                final keys = options.keys.toList();
                final next = keys[(keys.indexOf(value) + 1) % keys.length];
                redraw(() => prefs._data[key] = next);
                await store.setExtra(
                  CinemaTVComfort.storage,
                  Map.of(prefs._data),
                );
              },
              child: Row(
                children: [
                  Expanded(child: Text(label)),
                  Text(options[value]!),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          );
        }

        const toggle = {true: '开启', false: '关闭'};
        return AlertDialog(
          title: const Text('播放与遥控器'),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  row('确认键', 'pause', prefs.confirmToggles, {
                    false: '显示控制栏',
                    true: '播放或暂停',
                  }, first: true),
                  row('左右快进退', 'step', prefs.step, {
                    for (final s in [5, 10, 15, 30]) s: '$s 秒',
                  }),
                  row('控制栏停留', 'hide', prefs.hide, {
                    for (final s in [3, 5, 8]) s: '$s 秒',
                    0: '手动收起',
                  }),
                  row('记住焦点', 'focus', prefs.restoreFocus, toggle),
                  row('投屏后允许手机遥控', 'remote', prefs.phone, toggle),
                  row('卡顿时自动减负', 'adaptive', prefs.adaptive, toggle),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
