import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

/// Touch controls stay in the Flutter player in portrait and landscape.
class CinemaMobileVideoControls extends StatefulWidget {
  const CinemaMobileVideoControls({
    super.key,
    required this.player,
    required this.toggle,
    required this.topBar,
    required this.bottomBar,
    required this.onSeek,
    this.hideAfter = const Duration(seconds: 4),
  });
  final Player player;
  final Listenable toggle;
  final List<Widget> topBar, bottomBar;
  final ValueChanged<Duration> onSeek;
  final Duration hideAfter;

  static const seekTouchHeight = 48.0;

  @override
  CinemaMobileVideoControlsState createState() =>
      CinemaMobileVideoControlsState();
}

class CinemaMobileVideoControlsState extends State<CinemaMobileVideoControls> {
  bool _visible = true;
  bool _controlsMounted = true;
  double? _drag;
  Timer? _timer;
  StreamSubscription<bool>? _playing;
  final _top = GlobalKey();
  final _bottom = GlobalKey();

  /// Block video shortcuts only where visible controls can receive input.
  bool containsControl(Offset point) {
    if (!_visible) return false;
    for (final key in [_top, _bottom]) {
      final box = key.currentContext?.findRenderObject();
      if (box is RenderBox &&
          box.hasSize &&
          (Offset.zero & box.size).contains(box.globalToLocal(point))) {
        return true;
      }
    }
    return false;
  }

  void _observePlayer() {
    _playing?.cancel();
    _playing = widget.player.stream.playing.listen((playing) {
      if (!mounted) return;
      if (playing) {
        _scheduleHide();
      } else {
        _timer?.cancel();
        setState(() => _visible = _controlsMounted = true);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    widget.toggle.addListener(_toggle);
    _observePlayer();
    _scheduleHide();
  }

  @override
  void didUpdateWidget(CinemaMobileVideoControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      _drag = null;
      _visible = _controlsMounted = true;
      _observePlayer();
      _scheduleHide();
    }
    if (oldWidget.toggle != widget.toggle) {
      oldWidget.toggle.removeListener(_toggle);
      widget.toggle.addListener(_toggle);
    }
  }

  void _scheduleHide() {
    _timer?.cancel();
    if (!widget.player.state.playing || !_visible) return;
    _timer = Timer(widget.hideAfter, () {
      if (mounted &&
          _drag == null &&
          ModalRoute.of(context)?.isCurrent != false) {
        setState(() => _visible = false);
      }
    });
  }

  void _toggle() {
    if (_drag != null) return;
    setState(() {
      _visible = !_visible;
      if (_visible) _controlsMounted = true;
    });
    if (_visible) _scheduleHide();
  }

  @override
  void dispose() {
    _playing?.cancel();
    widget.toggle.removeListener(_toggle);
    _timer?.cancel();
    super.dispose();
  }

  Widget _timeline(BuildContext context, Duration position, Duration total) {
    final duration = total.inMilliseconds.toDouble();
    final maximum = duration > 0 ? duration : 1.0;
    final drag = _drag;
    final value = (drag ?? position.inMilliseconds.toDouble()).clamp(
      0.0,
      maximum,
    );
    return SizedBox(
      height: CinemaMobileVideoControls.seekTouchHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
              ),
              child: Slider(
                key: const ValueKey('mobile-video-seek'),
                value: value,
                max: maximum,
                semanticFormatterCallback: _seekTime,
                onChangeStart: duration <= 0
                    ? null
                    : (v) {
                        _timer?.cancel();
                        setState(() => _drag = v);
                      },
                onChanged: duration <= 0
                    ? null
                    : (v) => setState(() => _drag = v),
                onChangeEnd: duration <= 0
                    ? null
                    : (v) {
                        widget.onSeek(Duration(milliseconds: v.round()));
                        setState(() => _drag = null);
                        _scheduleHide();
                      },
              ),
            ),
          ),
          if (drag != null)
            Positioned(
              left: 4,
              right: 4,
              bottom: 34,
              child: IgnorePointer(
                child: Align(
                  alignment: AlignmentDirectional(2 * value / maximum - 1, 0),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xEC171719),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      child: Text(
                        _seekTime(value),
                        key: const ValueKey('mobile-video-seek-preview'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _seekTime(double milliseconds) {
    final seconds = milliseconds ~/ 1000;
    final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
    final remainder = (seconds % 60).toString().padLeft(2, '0');
    if (seconds < 3600) return '$minutes:$remainder';
    return '${seconds ~/ 3600}:$minutes:$remainder';
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !_visible,
    child: AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      onEnd: () {
        if (!_visible && _controlsMounted) {
          setState(() => _controlsMounted = false);
        }
      },
      child: !_controlsMounted
          ? const SizedBox.expand()
          : Listener(
              onPointerDown: (_) {
                _timer?.cancel();
              },
              onPointerUp: (_) => _scheduleHide(),
              onPointerCancel: (_) => _scheduleHide(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      key: _bottom,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x00000000), Color(0xB3000000)],
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StreamBuilder<Duration>(
                            stream: widget.player.stream.duration,
                            initialData: widget.player.state.duration,
                            builder: (context, duration) =>
                                StreamBuilder<Duration>(
                                  stream: widget.player.stream.position,
                                  initialData: widget.player.state.position,
                                  builder: (context, position) => _timeline(
                                    context,
                                    position.data ?? Duration.zero,
                                    duration.data ?? Duration.zero,
                                  ),
                                ),
                          ),
                          Row(children: widget.bottomBar),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: Container(
                      key: _top,
                      height: 44,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x99000000), Color(0x00000000)],
                        ),
                      ),
                      child: Row(children: widget.topBar),
                    ),
                  ),
                ],
              ),
            ),
    ),
  );
}
