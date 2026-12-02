import 'dart:async';

import 'package:flutter/material.dart';

import 'cinema_original_engine.dart';
import 'cinema_original_stream_view.dart';
import 'cinema_tv_diagnostics.dart';

class CinemaTVOriginalStartupLabel extends StatelessWidget {
  const CinemaTVOriginalStartupLabel({
    super.key,
    required this.phase,
    this.diagnostics,
    this.usingBundledDecoder = false,
    this.readActivity,
  });

  final OriginalStartupPhase phase;
  final bool usingBundledDecoder;
  final CinemaTVDiagnostics? diagnostics;
  final OriginalReadActivity? Function()? readActivity;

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
          return _StageTime(
            key: ValueKey(text),
            text: text,
            readActivity: counters.queuedVideoInputs == 0 ? readActivity : null,
          );
        },
      );
    }
    final text = switch (phase) {
      OriginalStartupPhase.startingEngine => '正在启动本机原画引擎',
      OriginalStartupPhase.findingNodes => '正在连接节点 · 等待文件清单',
      OriginalStartupPhase.requestingVideo => '已找到本片文件 · 等待视频数据',
      OriginalStartupPhase.readingVideo => '已收到数据 · 正在读取视频首段',
      OriginalStartupPhase.openingVideo when usingBundledDecoder =>
        '正在用兼容解码打开这份原画',
      OriginalStartupPhase.openingVideo => '首段已读 · 正在打开视频轨道',
    };
    return _StageTime(
      key: ValueKey(text),
      text: text,
      readActivity: phase == OriginalStartupPhase.openingVideo
          ? readActivity
          : null,
    );
  }
}

/// Only the visible startup label ticks; it neither polls peers nor wakes the
/// player page. Changing stages resets its elapsed time.
class _StageTime extends StatefulWidget {
  const _StageTime({required super.key, required this.text, this.readActivity});
  final String text;
  final OriginalReadActivity? Function()? readActivity;
  String get currentText {
    final read = readActivity?.call();
    return read != null &&
            read.pending > 0 &&
            read.idle >= const Duration(seconds: 3)
        ? '等待节点送来后续视频数据'
        : text;
  }

  @override
  State<_StageTime> createState() => _StageTimeState();
}

class _StageTimeState extends State<_StageTime> {
  late final Timer _timer;
  int _seconds = 0;
  late String _text;
  @override
  void initState() {
    super.initState();
    _text = widget.currentText;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final current = widget.currentText;
      setState(() {
        _seconds = current == _text ? _seconds + 1 : 0;
        _text = current;
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    _seconds < 2 ? _text : '$_text  ·  $_seconds 秒',
    textAlign: TextAlign.center,
    style: const TextStyle(fontSize: 21, height: 1.5),
  );
}
