import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'cinema_original_engine.dart';
import 'cinema_original_match.dart';
import 'cinema_tv_diagnostics.dart';
import 'cinema_tv_poster.dart';

/// This surface owns the small poster only until a frame is on screen. In
/// particular it does not keep an offstage full-screen image alive during 4K.
class CinemaTVLoadView extends StatelessWidget {
  const CinemaTVLoadView({
    super.key,
    required this.title,
    required this.poster,
    required this.route,
    required this.status,
    required this.actions,
    this.error = false,
  });

  final String title, poster, route;
  final Widget status, actions;
  final bool error;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xff0c0d10),
    child: SafeArea(
      child: LayoutBuilder(
        builder: (context, size) {
          final artwork =
              poster.isNotEmpty &&
              size.maxWidth >= 790 &&
              size.maxHeight >= 390 &&
              MediaQuery.textScalerOf(context).scale(20) <= 26;
          final width = (size.maxWidth * .19).clamp(144.0, 224.0);
          return Center(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: artwork ? 886 : 640),
                child: Row(
                  children: [
                    if (artwork) ...[
                      RepaintBoundary(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            width: width,
                            height: width * 1.5,
                            child: CachedNetworkImage(
                              imageUrl: poster,
                              memCacheWidth: cinemaTVPosterDecodeWidth(
                                width,
                                MediaQuery.devicePixelRatioOf(context),
                              ),
                              fit: BoxFit.cover,
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                              errorWidget: (_, _, _) => const ColoredBox(
                                color: Color(0xff181a1e),
                                child: Icon(
                                  Icons.movie_outlined,
                                  size: 46,
                                  color: Colors.white38,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 40),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(
                                error
                                    ? Icons.error_outline_rounded
                                    : Icons.hourglass_top_rounded,
                                color: error
                                    ? const Color(0xffffb3a7)
                                    : const Color(0xffb6d7ee),
                                size: 19,
                              ),
                              const SizedBox(width: 9),
                              Flexible(
                                child: Text(
                                  error ? '播放遇到问题' : route,
                                  key: const ValueKey('tv-load-route'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    color: Color(0xffc5ccd6),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (title.isNotEmpty) ...[
                            const SizedBox(height: 9),
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                height: 1.25,
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          status,
                          const SizedBox(height: 25),
                          actions,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

enum _Milestone { connecting, reading, decoding }

/// The winning attempt may be different from the first one started, and the
/// TV decoder can still be waiting for input after a Mini has read the file.
class CinemaTVOriginalStartupLabel extends StatelessWidget {
  const CinemaTVOriginalStartupLabel({
    super.key,
    required OriginalStartupPhase this.phase,
    this.mini = false,
    this.transport = OriginalTransport.torrent,
    this.diagnostics,
  }) : regular = null,
       matching = false,
       opening = false,
       awaitingFrame = false;

  const CinemaTVOriginalStartupLabel.regular({
    super.key,
    required String status,
    this.matching = false,
    required this.opening,
    required this.awaitingFrame,
    this.diagnostics,
  }) : regular = status,
       phase = null,
       mini = false,
       transport = null;

  final OriginalStartupPhase? phase;
  final OriginalTransport? transport;
  final bool mini, matching, opening, awaitingFrame;
  final String? regular;
  final CinemaTVDiagnostics? diagnostics;

  @override
  Widget build(BuildContext context) {
    final counters = diagnostics;
    if (counters != null &&
        (phase == OriginalStartupPhase.openingVideo ||
            awaitingFrame ||
            opening)) {
      return ListenableBuilder(
        listenable: counters,
        builder: (context, _) => _status(counters),
      );
    }
    return _status(null);
  }

  Widget _status(CinemaTVDiagnostics? counters) {
    final cloud = transport == OriginalTransport.cloud;
    final torrent = transport == OriginalTransport.torrent;
    final decoder = counters?.decoderActive == true;
    final queued = decoder && counters!.queuedVideoInputs > 0;
    final message = switch (phase) {
      _ when queued => '视频已送入解码器 · 等待首帧',
      _ when decoder => '解码器已就绪 · 等待视频输入',
      OriginalStartupPhase.startingEngine =>
        cloud
            ? '正在打开原文件'
            : mini
            ? '正在准备原画'
            : torrent
            ? '正在启动本机原画引擎'
            : '正在连接原画线路',
      OriginalStartupPhase.findingNodes =>
        torrent
            ? '正在连接节点 · 等待文件清单'
            : cloud
            ? '正在获取原文件地址'
            : '正在确认播放地址',
      OriginalStartupPhase.requestingVideo => '已找到本片文件 · 等待视频数据',
      OriginalStartupPhase.readingVideo =>
        cloud ? '正在读取原画首段' : '已收到数据 · 正在读取视频首段',
      OriginalStartupPhase.openingVideo => '首段已读 · 正在打开视频轨道',
      null => awaitingFrame ? '等待首帧' : regular!,
    };
    final step = switch (phase) {
      _ when queued => _Milestone.decoding,
      _ when decoder => _Milestone.reading,
      OriginalStartupPhase.requestingVideo ||
      OriginalStartupPhase.readingVideo ||
      OriginalStartupPhase.openingVideo => _Milestone.reading,
      null when opening || awaitingFrame => _Milestone.reading,
      _ => _Milestone.connecting,
    };
    final text = mini && !decoder ? 'Mac mini · $message' : message;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Steps(active: step, matching: matching),
        const SizedBox(height: 14),
        RepaintBoundary(
          child: _StageTime(key: ValueKey(text), text: text),
        ),
      ],
    );
  }
}

/// Discrete milestones only. A read has no known progress percentage, and a
/// decoder being allocated does not imply it has received a single input yet.
class _Steps extends StatelessWidget {
  const _Steps({required this.active, required this.matching});
  final bool matching;
  final _Milestone active;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final stage in _Milestone.values) ...[
        if (stage != _Milestone.connecting)
          const Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Divider(color: Color(0xff393d44), height: 1),
            ),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              stage.index < active.index
                  ? Icons.check_rounded
                  : stage == active
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              size: 17,
              color: stage.index <= active.index
                  ? const Color(0xffb6d7ee)
                  : Colors.white38,
            ),
            const SizedBox(width: 6),
            Text(
              [matching ? '匹配' : '连接', '读取', '解码'][stage.index],
              key: stage == active
                  ? const ValueKey('tv-current-milestone')
                  : null,
              style: TextStyle(
                fontSize: 16,
                color: stage == active ? Colors.white : Colors.white60,
              ),
            ),
          ],
        ),
      ],
    ],
  );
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
      if (timer.tick >= 2) setState(() => _seconds = timer.tick);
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
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(
      fontSize: 20,
      color: Color(0xffdce1e8),
      height: 1.45,
    ),
  );
}

/// Listen to the existing Media3 samples, not position ticks. A quick seek or
/// short buffer dip should not flash an overlay over an already visible film.
class CinemaTVRebufferNotice extends StatefulWidget {
  const CinemaTVRebufferNotice({super.key, required this.diagnostics});
  final CinemaTVDiagnostics diagnostics;

  @override
  State<CinemaTVRebufferNotice> createState() => _CinemaTVRebufferNoticeState();
}

class _CinemaTVRebufferNoticeState extends State<CinemaTVRebufferNotice> {
  Timer? _delay;
  String? _message;

  @override
  void initState() {
    super.initState();
    widget.diagnostics.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(CinemaTVRebufferNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.diagnostics == widget.diagnostics) return;
    oldWidget.diagnostics.removeListener(_sync);
    _delay?.cancel();
    _delay = null;
    _message = null;
    widget.diagnostics.addListener(_sync);
    _sync();
  }

  void _sync() {
    final sample = widget.diagnostics;
    if (!sample.waitingForPlayback) {
      _delay?.cancel();
      _delay = null;
      if (_message != null) setState(() => _message = null);
      return;
    }
    if (_message == null && _delay == null) {
      _delay = Timer(const Duration(milliseconds: 800), _show);
    } else if (_message != null) {
      _show();
    }
  }

  void _show() {
    _delay = null;
    final sample = widget.diagnostics;
    if (!mounted || !sample.waitingForPlayback) return;
    final ahead = sample.aheadMs;
    final text = sample.positioning
        ? '正在定位画面'
        : sample.refillTargetMs > 0 && ahead != null && ahead > 0
        ? '原画预读 · ${(ahead / 1000).toStringAsFixed(1)} / ${(sample.refillTargetMs / 1000).toStringAsFixed(1)} 秒'
        : ahead != null && ahead > 0
        ? '正在缓冲 · 已预读 ${(ahead / 1000).toStringAsFixed(1)} 秒'
        : '正在缓冲';
    if (_message != text) setState(() => _message = text);
  }

  @override
  void dispose() {
    _delay?.cancel();
    widget.diagnostics.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _message == null
      ? const SizedBox.shrink()
      : IgnorePointer(
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                color: const Color(0xd3131417),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child: Text(
                  _message!,
                  style: const TextStyle(color: Colors.white, fontSize: 17),
                ),
              ),
            ),
          ),
        );
}
