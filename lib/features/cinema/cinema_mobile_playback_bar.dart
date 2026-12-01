import 'package:flutter/material.dart';

/// Fixed touch targets keep essential controls visible on a portrait phone.
class CinemaMobilePlaybackBar extends StatelessWidget {
  const CinemaMobilePlaybackBar({
    super.key,
    required this.playing,
    required this.fullscreen,
    required this.position,
    required this.duration,
    this.resolution = '',
    this.onBackward,
    this.onPlay,
    this.onForward,
    this.onQuality,
    this.onTracks,
    this.onFullscreen,
  });
  final bool playing, fullscreen;
  final String position, duration, resolution;
  final VoidCallback? onBackward,
      onPlay,
      onForward,
      onQuality,
      onTracks,
      onFullscreen;
  Widget _button(String label, IconData icon, VoidCallback? action) =>
      SizedBox.square(
        dimension: 44,
        child: IconButton(
          tooltip: label,
          padding: EdgeInsets.zero,
          onPressed: action,
          icon: Icon(icon, size: 24),
          color: Colors.white,
        ),
      );
  static const _readoutStyle = TextStyle(
    color: Colors.white70,
    fontSize: 11,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  Widget _time(String text, AlignmentGeometry alignment) => Flexible(
    child: FittedBox(
      alignment: alignment,
      fit: BoxFit.scaleDown,
      child: Text(text, style: _readoutStyle),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 6 * 44;
      final actions = [
        ('后退', Icons.replay_10_rounded, onBackward),
        ('快进', Icons.forward_10_rounded, onForward),
        ('清晰度与播放设置', Icons.high_quality_outlined, onQuality),
        ('字幕与音轨', Icons.closed_caption_outlined, onTracks),
      ];
      final quality = resolution.split('×').last.trim();
      final largeReadout =
          constraints.maxWidth *
              11 /
              MediaQuery.textScalerOf(context).scale(11) <
          248;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _time(position, AlignmentDirectional.centerStart),
              if (resolution.isNotEmpty)
                Expanded(
                  flex: 2,
                  child: Text(
                    largeReadout && int.tryParse(quality) != null
                        ? '${quality}p'
                        : resolution,
                    semanticsLabel: resolution,
                    key: const ValueKey('mobile-video-resolution'),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _readoutStyle,
                  ),
                ),
              _time(duration, AlignmentDirectional.centerEnd),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (!compact) _button('后退', Icons.replay_10_rounded, onBackward),
              _button(
                playing ? '暂停' : '播放',
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                onPlay,
              ),
              if (compact)
                PopupMenuButton<VoidCallback>(
                  tooltip: '更多播放操作',
                  icon: const Icon(Icons.more_horiz, color: Colors.white),
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    for (final (label, icon, action) in actions)
                      PopupMenuItem(
                        value: action,
                        enabled: action != null,
                        child: Row(
                          children: [
                            Icon(icon, size: 20),
                            const SizedBox(width: 12),
                            Flexible(child: Text(label)),
                          ],
                        ),
                      ),
                  ],
                )
              else
                for (final (label, icon, action) in actions.skip(1))
                  _button(label, icon, action),
              _button(
                fullscreen ? '退出全屏' : '全屏',
                fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                onFullscreen,
              ),
            ],
          ),
        ],
      );
    },
  );
}
