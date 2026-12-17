import 'dart:async';

import 'package:flutter/material.dart';

import 'cinema_original_engine.dart';
import 'cinema_tv_diagnostics.dart';

class CinemaTVOriginalStartupLabel extends StatelessWidget {
  const CinemaTVOriginalStartupLabel({
    super.key,
    required this.phase,
    this.mini = false,
    this.diagnostics,
  });

  final OriginalStartupPhase phase;
  final bool mini;
  final CinemaTVDiagnostics? diagnostics;

  Widget _label(String message) {
    final text = mini ? 'Mac mini · $message' : message;
    return _StageTime(key: ValueKey(text), text: text);
  }

  @override
  Widget build(BuildContext context) {
    final counters = diagnostics;
    if (phase == OriginalStartupPhase.openingVideo && counters != null) {
      return ListenableBuilder(
        listenable: counters,
        builder: (context, _) {
          final text = !counters.decoderActive
              ? '首段已读 · 正在打开视频轨道'
              : counters.queuedVideoInputs == 0
              ? '解码器已就绪 · 等待视频输入'
              : '视频已送入解码器 · 等待首帧';
          return _label(text);
        },
      );
    }
    final text = switch (phase) {
      OriginalStartupPhase.startingEngine =>
        mini ? '正在准备原画' : '正在启动本机原画引擎',
      OriginalStartupPhase.findingNodes => '正在连接节点 · 等待文件清单',
      OriginalStartupPhase.requestingVideo => '已找到本片文件 · 等待视频数据',
      OriginalStartupPhase.readingVideo => '已收到数据 · 正在读取视频首段',
      OriginalStartupPhase.openingVideo => '首段已读 · 正在打开视频轨道',
    };
    return _label(text);
  }
}

/// Only the visible startup label ticks; it neither polls peers nor wakes the
/// player page. Changing stages resets its elapsed time.
class _StageTime extends StatefulWidget {
  const _StageTime({required super.key, required this.text});
  final String text;

  @override
  State<_StageTime> createState() => _StageTimeState();
}

class _StageTimeState extends State<_StageTime> {
  late final Timer _timer;
  int _seconds = 0;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _seconds = timer.tick);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    _seconds < 2 ? widget.text : '${widget.text}  ·  $_seconds 秒',
    textAlign: TextAlign.center,
    style: const TextStyle(fontSize: 21, height: 1.5),
  );
}
