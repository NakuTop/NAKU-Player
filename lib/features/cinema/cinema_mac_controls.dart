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
    this.onEpisodes,
    this.onSources,
    this.tracksLabel = '字幕与音轨',
    required this.onDanmaku,
    required this.onQuality,
    required this.resolution,
  });

  final Stream<double>? volume;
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
      onEpisodes,
      onSources,
      onDanmaku,
      onQuality;
  final String resolution, tracksLabel;
  final int skip;

  Widget _action(
    String text,
    IconData icon,
    VoidCallback? tap, {
    double size = 23,
  }) => SizedBox.square(
    dimension: 44,
    child: IconButton(
      padding: EdgeInsets.zero,
      tooltip: text,
      onPressed: tap,
      icon: Icon(icon, size: size),
    ),
  );

  Widget _jump(bool forward) => SizedBox.square(
    dimension: 44,
    child: IconButton(
      tooltip: '${forward ? "快进" : "后退"} $skip 秒',
      onPressed: forward ? onForward : onBack,
      icon: ExcludeSemantics(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.flip(
              flipX: forward,
              child: const CustomPaint(
                size: Size.square(26),
                painter: _SeekArrow(),
              ),
            ),
            if (skip > 0 && skip < 100)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '$skip',
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    height: 1,
                    color: Colors.white,
                    letterSpacing: -.2,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _sound(double space) => StreamBuilder<double>(
    stream: volume,
    initialData: initialVolume,
    builder: (context, snapshot) {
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
          if (space >= 92)
            SizedBox(
              width: (space - 44).clamp(48.0, 110.0),
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: const Color(0x5affffff),
                  thumbColor: Colors.white,
                  overlayColor: const Color(0x1affffff),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 5,
                    elevation: 0,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 13,
                  ),
                  trackShape: const RoundedRectSliderTrackShape(),
                  trackHeight: 3,
                ),
                child: Slider(
                  key: const ValueKey('cinema-fixed-volume'),
                  value: level,
                  max: 100,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  semanticFormatterCallback: (v) => '音量 ${v.round()}%',
                  onChanged: onVolume,
                ),
              ),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) => IconButtonTheme(
    data: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: const Color(0xf5ffffff),
        disabledForegroundColor: const Color(0x62ffffff),
        hoverColor: const Color(0x22ffffff),
        focusColor: const Color(0x32ffffff),
        highlightColor: const Color(0x40ffffff),
        padding: EdgeInsets.zero,
      ),
    ),
    child: SizedBox(
      height: 44,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final episodes = w >= 340 && (onPrevious != null || onNext != null);
          final skipPair = w >= (episodes ? 490 : 356);
          final gap = w >= 820 ? 5.0 : 0.0;
          final middle =
              44 + ((episodes ? 2 : 0) + (skipPair ? 2 : 0)) * (44 + gap);
          final side = (w - middle) / 2;
          final slot = (side / 4).clamp(22.0, w >= 830 ? 42.0 : 38.0);
          final menus = [
            if (onEpisodes != null)
              ('选集', Icons.view_list_outlined, onEpisodes!),
            if (onSources != null) ('片源', Icons.layers_outlined, onSources!),
          ];
          final labelMenus =
              side >= 5 * slot + 68 * menus.length &&
              MediaQuery.textScalerOf(context).scale(14) <= 17;
          final tools = side - menus.length * (labelMenus ? 68 : slot);
          final showRate = side >= 218;
          final full = _action(
            fullscreen ? '退出全屏' : '全屏',
            fullscreen
                ? Icons.fullscreen_exit_rounded
                : Icons.fullscreen_rounded,
            onFullscreen,
            size: 26,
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
          return Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _sound(side),
                    if (showRate)
                      SizedBox(
                        width: 60,
                        height: 44,
                        child: FittedBox(fit: BoxFit.scaleDown, child: speed),
                      ),
                    if (side >= 310 && resolution.isNotEmpty)
                      SizedBox(
                        width: 92,
                        height: 44,
                        child: TextButton(
                          onPressed: onQuality,
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xdfffffff),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              resolution,
                              maxLines: 1,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                spacing: gap,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (episodes)
                    _action(
                      '上一集',
                      Icons.skip_previous_rounded,
                      onPrevious,
                      size: 28,
                    ),
                  if (skipPair) _jump(false),
                  SizedBox.square(dimension: 44, child: transport),
                  if (skipPair) _jump(true),
                  if (episodes)
                    _action('下一集', Icons.skip_next_rounded, onNext, size: 28),
                ],
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (final (label, icon, action) in menus)
                      if (labelMenus)
                        SizedBox(
                          width: 68,
                          height: 44,
                          child: Tooltip(
                            message: label,
                            excludeFromSemantics: true,
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                minimumSize: Size.zero,
                                iconSize: 19,
                                padding: EdgeInsets.zero,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: action,
                              icon: Icon(icon),
                              label: Text(
                                label,
                                maxLines: 1,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        SizedBox(
                          width: slot,
                          child: _action(label, icon, action, size: 21),
                        ),
                    if (tools >= 3 * slot)
                      SizedBox(
                        width: slot,
                        child: _action(
                          tracksLabel,
                          Icons.subtitles_outlined,
                          onTracks,
                          size: 21,
                        ),
                      ),
                    if (tools >= 4 * slot)
                      SizedBox(
                        width: slot,
                        child: _action(
                          '弹幕',
                          Icons.chat_bubble_outline_rounded,
                          onDanmaku,
                          size: 19,
                        ),
                      ),
                    if (tools >= 5 * slot)
                      SizedBox(
                        width: slot,
                        child: _action(
                          '画中画',
                          Icons.picture_in_picture_alt_outlined,
                          onPip,
                          size: 21,
                        ),
                      ),
                    SizedBox(width: slot, height: 44, child: options),
                    SizedBox(width: slot, child: full),
                  ],
                ),
              ),
            ],
          );
        },
      ),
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

/// Leave space inside the arc for the actual configured jump interval.
class _SeekArrow extends CustomPainter {
  const _SeekArrow();

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = Colors.white;
    canvas.drawArc(
      const Rect.fromLTWH(3.5, 5, 19, 19),
      -1.67,
      5.54,
      false,
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(15, 1.7)
        ..lineTo(11.5, 5)
        ..lineTo(15, 8.2),
      stroke,
    );
  }

  @override
  bool shouldRepaint(_SeekArrow oldDelegate) => false;
}

/// A single paint pass. Keep the centre clear even on very large screens.
class CinemaMacEdges extends StatelessWidget {
  const CinemaMacEdges({super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final height = bounds.maxHeight.clamp(1.0, double.infinity);
      final top = (136 / height).clamp(0.0, .42);
      final bottom = (188 / height).clamp(0.0, .53);
      final contrast = MediaQuery.highContrastOf(context);
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0, top * .38, top, 1 - bottom, 1 - bottom * .42, 1],
            colors: [
              contrast ? Colors.black : const Color(0xb8000000),
              contrast ? const Color(0xc0000000) : const Color(0x76000000),
              Colors.transparent,
              Colors.transparent,
              contrast ? const Color(0xc8000000) : const Color(0x8e000000),
              contrast ? Colors.black : const Color(0xd6000000),
            ],
          ),
        ),
      );
    },
  );
}
