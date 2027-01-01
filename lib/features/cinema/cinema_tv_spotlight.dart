import 'dart:async';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/services/network/proxy_aware_image_cache_manager.dart';

import 'cinema_detail_artwork.dart';
import 'cinema_featured_artwork.dart';
import 'cinema_models.dart';
import 'cinema_ratings.dart';
import 'cinema_tv_motion.dart';

/// A selection is a row + work, not an index. A history tile and the
/// catalogue can legitimately point at the same work with different actions.
typedef TVSpotlightSelection = ({String work, bool resume});

class CinemaTVSpotlight extends StatefulWidget {
  const CinemaTVSpotlight({
    super.key,
    required this.title,
    required this.gutter,
    required this.history,
    required this.identity,
    required this.online,
    required this.poster,
    required this.repository,
    this.extra,
  });
  final CinemaTitle title;
  final CinemaHistory? history;
  final RatingIdentity identity;
  final double gutter;
  final bool online;
  final Widget Function() poster;
  final CinemaDetailArtworkRepository? repository;
  final CinemaTitle? extra;
  @override
  State<CinemaTVSpotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<CinemaTVSpotlight> {
  late final _art = CinemaFeaturedArtworkWindow(repository: widget.repository);
  Timer? _settle;
  String? _active;
  bool _visible = false;
  String get _key =>
      CinemaDetailArtworkRepository.identityKey(widget.title, widget.identity);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (visible != _visible) {
      _visible = visible;
      _schedule();
    }
  }

  @override
  void didUpdateWidget(CinemaTVSpotlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.online != widget.online ||
        oldWidget.title.key != widget.title.key ||
        CinemaDetailArtworkRepository.identityKey(
              oldWidget.title,
              oldWidget.identity,
            ) !=
            _key) {
      _schedule();
    }
  }

  void _schedule() {
    _settle?.cancel();
    _art.update(const [], 0);
    _active = null;
    if (!_visible || !widget.online) return;
    // Scrolling over the shelf must never start one image search per key.
    _settle = Timer(const Duration(milliseconds: 230), () {
      if (!mounted || !_visible) return;
      setState(() => _active = _key);
      _art.update([widget.title], 0, identityFor: (_) => widget.identity);
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    _art.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.title, h = widget.history;
    final info = widget.extra;
    final summary = cleanCinemaText(
      t.description.isNotEmpty ? t.description : info?.description,
    );
    final credits = cleanCinemaText(
      t.actors.isNotEmpty ? t.actors : info?.actors,
    );
    final description = summary.isNotEmpty
        ? summary
        : credits.isNotEmpty
        ? '主演  $credits'
        : '';
    final details = <String>{
      t.year,
      t.area,
      t.genres.isEmpty ? t.category : t.genres,
      t.durationText,
    }.where((s) => s.trim().isNotEmpty && s != '未知').join('   ·   ');
    final route = h != null && h.routeIndex >= 0
        ? t.routes.elementAtOrNull(h.routeIndex)
        : null;
    final episode =
        route != null && route.episodes.length > 1 && h!.episodeIndex >= 0
        ? route.episodes.elementAtOrNull(h.episodeIndex)?.name
        : null;
    final track = h != null && h.durationSeconds > 0;
    final height = MediaQuery.sizeOf(context).height;
    final base = (height / 540).clamp(.85, 1.48);
    final small =
        MediaQuery.textScalerOf(context).scale(16) > 19 || height < 510;
    final ink = Theme.of(context).scaffoldBackgroundColor;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: ListenableBuilder(
              listenable: _art,
              builder: (context, _) {
                final art = _art.artworkFor(t, identity: widget.identity);
                final direct =
                    widget.online &&
                    _active == _key &&
                    t.landscapePoster.isNotEmpty &&
                    t.landscapePoster != t.poster;
                final url = art.usableLandscape
                    ? art.url
                    : direct
                    ? t.landscapePoster
                    : '';
                Widget portrait() => Align(
                  alignment: const Alignment(.76, 0),
                  child: FractionallySizedBox(
                    heightFactor: .94,
                    child: AspectRatio(
                      aspectRatio: 2 / 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: widget.poster(),
                      ),
                    ),
                  ),
                );
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(.64, -.3),
                          radius: 1.15,
                          colors: [const Color(0xff29333c), ink],
                        ),
                      ),
                    ),
                    if (url.isEmpty)
                      portrait()
                    else
                      Positioned.fill(
                        left: MediaQuery.sizeOf(context).width * .17,
                        child: CachedNetworkImage(
                          key: ValueKey(url),
                          cacheManager:
                              ProxyAwareImageCacheManager.cinemaInstance,
                          imageUrl: url,
                          httpHeaders: CinemaDetailArtwork(url: url).headers,
                          memCacheWidth: math.min(
                            1536,
                            (MediaQuery.sizeOf(context).width *
                                    MediaQuery.devicePixelRatioOf(context))
                                .ceil(),
                          ),
                          fit: BoxFit.cover,
                          alignment: const Alignment(.38, -.28),
                          fadeInDuration: CinemaTVMotion.duration(
                            context,
                            const Duration(milliseconds: 180),
                          ),
                          fadeOutDuration: Duration.zero,
                          placeholder: (_, _) => portrait(),
                          errorWidget: (_, _, _) => portrait(),
                        ),
                      ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            ink,
                            ink.withValues(alpha: .95),
                            ink.withValues(alpha: .62),
                            ink.withValues(alpha: .02),
                          ],
                          stops: const [0, .22, .48, .76],
                        ),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            ink,
                            ink.withValues(alpha: .04),
                            ink.withValues(alpha: .03),
                            ink,
                          ],
                          stops: const [0, .14, .70, 1],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: .585,
              child: Padding(
                padding: EdgeInsets.only(left: widget.gutter, right: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (details.isNotEmpty)
                      Text(
                        details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15 * base,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xffe2d2b7),
                        ),
                      ),
                    const SizedBox(height: 5),
                    Flexible(
                      child: Text(
                        t.title,
                        key: const ValueKey('tv-spotlight-title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: (small ? 29 : 35) * base,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.65,
                          height: 1.18,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (description.isNotEmpty) ...[
                      SizedBox(height: 9 * base),
                      Text(
                        description,
                        key: const ValueKey('tv-spotlight-description'),
                        maxLines: small ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16 * base,
                          height: 1.4,
                          color: const Color(0xffdbdee4),
                        ),
                      ),
                    ],
                    if (track) ...[
                      SizedBox(height: 14 * base),
                      Row(
                        children: [
                          SizedBox(
                            width: 114 * base,
                            child: LinearProgressIndicator(
                              key: const ValueKey('tv-spotlight-progress'),
                              value: (h.positionSeconds / h.durationSeconds)
                                  .clamp(0, 1),
                              color: const Color(0xfff4cf94),
                              backgroundColor: const Color(0x52ffffff),
                              minHeight: 4.5,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              [
                                ?episode,
                                '剩余 ${((h.durationSeconds - h.positionSeconds).clamp(0, h.durationSeconds) / 60).ceil()} 分钟',
                              ].join('  ·  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14 * base,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
