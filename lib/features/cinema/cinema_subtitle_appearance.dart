import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'cinema_subtitle_plain.dart';

/// Flutter renders media-kit text subtitles. Configure that renderer rather
/// than setting mpv font properties which do not affect the Flutter overlay.
class CinemaSubtitleAppearance {
  const CinemaSubtitleAppearance({this.fontSize = 32, this.bottom = 24});
  factory CinemaSubtitleAppearance.from(Object? value) {
    final map = value is Map ? value : const {};
    double number(String key, double fallback, double min, double max) {
      final raw = map[key];
      return raw is num && raw.isFinite
          ? raw.toDouble().clamp(min, max)
          : fallback;
    }

    return CinemaSubtitleAppearance(
      fontSize: number('fontSize', 32, 18, 64),
      bottom: number('bottom', 24, 0, 160),
    );
  }
  static const tvSafeBottomFraction = .08;
  static const tvMaxCueFraction = .32;
  static const tvDefaultTextFraction = .048;
  final double fontSize, bottom;

  double get tvTextSizeFraction => tvDefaultTextFraction * fontSize / 32;

  double tvBottomInset(double height, {double controlsClearance = 0}) {
    final safe = height * tvSafeBottomFraction;
    return math.max(safe + bottom - 24, math.max(safe, controlsClearance));
  }

  // External, live and embedded captions share the same safe band. Move the
  // whole band with the controls so a translated second line is never under
  // a scrolling comment. On very short TVs fit the text above the real HUD.
  double tvCueBottom(double height, {double controlsClearance = 0}) => math
      .max(
        controlsClearance,
        math.min(
          height * .45,
          tvBottomInset(height, controlsClearance: controlsClearance),
        ),
      )
      .clamp(0.0, height);

  double tvCaptionBand(double height, {double controlsClearance = 0}) =>
      math.min(
        height,
        tvCueBottom(height, controlsClearance: controlsClearance) +
            height * tvMaxCueFraction +
            4,
      );

  TextStyle tvTextStyle(double size) => TextStyle(
    fontFamily: 'MI_Sans_Regular',
    fontWeight: FontWeight.w500,
    fontSize: size,
    color: const Color(0xfffaf8f3),
    height: 1.18,
    shadows: const [
      Shadow(color: Color(0xf2000000), blurRadius: 2.5),
      Shadow(color: Color(0xd9000000), blurRadius: 3, offset: Offset(0, 1.4)),
    ],
  );
  Map<String, double> toJson() => {'fontSize': fontSize, 'bottom': bottom};
  SubtitleViewConfiguration get configuration => configurationFor();
  SubtitleViewConfiguration configurationFor({
    bool visible = true,
    bool television = false,
    EdgeInsets? insets,
  }) => SubtitleViewConfiguration(
    visible: visible,
    style: television
        ? tvTextStyle(fontSize)
        : const SubtitleViewConfiguration().style.copyWith(fontSize: fontSize),
    padding: insets ?? EdgeInsets.fromLTRB(16, 0, 16, bottom),
  );
}

/// Text captions drawn by Flutter share the TV's scale and safe area across
/// external subtitle files and the live subtitle overlay.
class CinemaTVSubtitleText extends StatelessWidget {
  const CinemaTVSubtitleText({
    super.key,
    required this.text,
    required this.appearance,
    this.controlsClearance = 0,
  });
  final String text;
  final CinemaSubtitleAppearance appearance;
  final double controlsClearance;

  @override
  Widget build(BuildContext context) {
    final plain = cinemaPlainSubtitleText(text);
    if (plain.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, bounds) {
          final width = bounds.maxWidth * .91;
          final height = bounds.maxHeight;
          final bottom = appearance.tvCueBottom(
            height,
            controlsClearance: controlsClearance,
          );
          return Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottom),
              child: RepaintBoundary(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: width,
                    maxHeight: math.min(
                      height - bottom,
                      height * CinemaSubtitleAppearance.tvMaxCueFraction,
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: width),
                      child: Text(
                        plain,
                        textAlign: TextAlign.center,
                        softWrap: true,
                        style: appearance.tvTextStyle(
                          height * appearance.tvTextSizeFraction,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
