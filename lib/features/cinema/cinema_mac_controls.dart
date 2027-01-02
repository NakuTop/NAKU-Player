import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Keep transport centred and the two most-used corners stable. Never put a
/// horizontally scrollable surface underneath mouse volume/seek gestures.
class CinemaMacControls extends StatelessWidget {
  const CinemaMacControls({
    super.key,
    required this.volume,
    required this.initialVolume,
    required this.onVolume,
    required this.unmuted,
    required this.transport,
    required this.options,
    required this.speed,
    required this.fullscreen,
    required this.onFullscreen,
    required this.onPip,
    required this.skip,
    required this.onBack,
    required this.onForward,
    required this.onPrevious,
    required this.onNext,
    required this.onTracks,
    this.tracksLabel = '字幕与音轨',
    this.playing,
    required this.onDanmaku,
    required this.onQuality,
    required this.resolution,
  });

  final Stream<double>? volume;
  final Stream<bool>? playing;
  final double initialVolume, unmuted;
  final ValueChanged<double>? onVolume;
  final Widget transport, options, speed;
  final bool fullscreen;
  final VoidCallback onFullscreen, onPip;
  final VoidCallback? onBack,
      onForward,
      onPrevious,
      onNext,
      onTracks,
      onDanmaku,
      onQuality;
  final String resolution, tracksLabel;
  final int skip;

  Widget _action(String text, IconData icon, VoidCallback? tap) =>
      SizedBox.square(
        dimension: 44,
        child: IconButton(
          padding: EdgeInsets.zero,
          tooltip: text,
          onPressed: tap,
          icon: Icon(icon, size: 22),
        ),
      );

  Widget _sound(double space) => StreamBuilder<double>(
    stream: volume,
    initialData: initialVolume,
    builder: (_, snapshot) {
      final level = (snapshot.data ?? initialVolume).clamp(0.0, 100.0);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _action(
            level > 0 ? '静音' : '取消静音',
            level == 0
                ? Icons.volume_off_rounded
                : level < 50
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded,
            onVolume == null ? null : () => onVolume!(level > 0 ? 0 : unmuted),
          ),
          if (space >= 104)
            SizedBox(
              width: (space - 44).clamp(60.0, 120.0),
              child: Slider(
                key: const ValueKey('cinema-fixed-volume'),
                value: level,
                max: 100,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                semanticFormatterCallback: (v) => '音量 ${v.round()}%',
                onChanged: onVolume,
              ),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) =>
      _TransportSurface(playing: playing, child: _buttons(context));

  Widget _buttons(BuildContext context) => SizedBox(
    height: 44,
    child: LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final episodes = w >= 340 && (onPrevious != null || onNext != null);
        final skipPair = w >= (episodes ? 456 : 340);
        final middle = 44 + (episodes ? 88 : 0) + (skipPair ? 88 : 0);
        final inset = w >= 520 ? 12.0 : 0.0;
        final side = (w - middle) / 2 - inset;
        final full = _action(
          fullscreen ? '退出全屏' : '全屏',
          fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
          onFullscreen,
        );
        if (w < 220) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              if (w >= 44) SizedBox.square(dimension: 44, child: transport),
              if (w >= 88) SizedBox.square(dimension: 44, child: options),
              if (w >= 132) full,
            ],
          );
        }
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _sound(side),
                    if (side >= 260 && resolution.isNotEmpty)
                      SizedBox(
                        width: 92,
                        height: 44,
                        child: TextButton(
                          onPressed: onQuality,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(resolution, maxLines: 1),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (episodes)
                _action('上一集', Icons.skip_previous_rounded, onPrevious),
              if (skipPair)
                _action(
                  '后退 $skip 秒',
                  skip == 10 ? Icons.replay_10_rounded : Icons.replay_rounded,
                  onBack,
                ),
              SizedBox.square(
                dimension: 44,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Color(0x20ffffff),
                    shape: BoxShape.circle,
                  ),
                  child: transport,
                ),
              ),
              if (skipPair)
                _action(
                  '快进 $skip 秒',
                  skip == 10 ? Icons.forward_10_rounded : Icons.forward_rounded,
                  onForward,
                ),
              if (episodes) _action('下一集', Icons.skip_next_rounded, onNext),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (side >= 304)
                      SizedBox(
                        width: 82,
                        height: 44,
                        child: FittedBox(fit: BoxFit.scaleDown, child: speed),
                      ),
                    if (side >= 132)
                      _action(tracksLabel, Icons.subtitles_outlined, onTracks),
                    if (side >= 176)
                      _action('弹幕', Icons.comment_outlined, onDanmaku),
                    if (side >= 220)
                      _action(
                        '画中画',
                        Icons.picture_in_picture_alt_outlined,
                        onPip,
                      ),
                    SizedBox.square(dimension: 44, child: options),
                    full,
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Map<String, List<String>> macCinemaBindings(
  Map<String, List<String>> existing,
) {
  final reserved = existing.values.expand((v) => v).toSet();
  return {
    ...existing,
    for (final entry in const {
      'mac-options': 'O',
      'mac-source': 'R',
      'mac-tracks': 'T',
      'mac-comments': 'D',
    }.entries)
      if (!existing.containsKey(entry.key) && !reserved.contains(entry.value))
        entry.key: [entry.value],
  };
}

/// Blur only a stationary frame. An actively playing 4K texture should
/// never need a second GPU pass across the width of the player.
class _TransportSurface extends StatelessWidget {
  const _TransportSurface({required this.playing, required this.child});
  final Stream<bool>? playing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(22));
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xbb292b31), Color(0xd4191a1e)],
        ),
        border: Border.all(color: const Color(0x27ffffff)),
      ),
      child: child,
    );
    return StreamBuilder<bool>(
      stream: playing,
      initialData: true,
      builder: (context, snapshot) => ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          enabled:
              snapshot.data == false && !MediaQuery.highContrastOf(context),
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: surface,
        ),
      ),
    );
  }
}
