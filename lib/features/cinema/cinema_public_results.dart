import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'cinema_bili_account.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_bili_login.dart';
import 'cinema_public_series.dart' show verifiedBiliDimensions;
import 'cinema_classic_sources.dart';
import 'cinema_models.dart';
import 'cinema_playback_candidates.dart';
import 'cinema_theme.dart';
import 'cinema_tv_auxiliary.dart';
import 'cinema_tv_player_controls.dart';

// Both the matched catalogue and the raw Bilibili rows must let the remote
// pick the exact part. Reuse the player's virtualised, focused episode list.
Future<int?> cinemaTVPublicPart(
  BuildContext context,
  List<CinemaEpisode> pages, {
  int current = -1,
}) => showCinemaTVPanel<int>(
  context,
  title: '选集 · ${pages.length}',
  builder: (panel) => CinemaTVEpisodePicker(
    labels: [for (final page in pages) page.name],
    current: current,
    onSelected: (i) => Navigator.pop(panel, i),
  ),
);

Future<CinemaPlaybackCandidate?> cinemaTVPublicRoute(
  BuildContext context,
  CinemaPlaybackCandidate route,
) async {
  if (route.route.episodes.length < 2) return route;
  final part = await cinemaTVPublicPart(
    context, route.route.episodes, current: route.episodeIndex,
  );
  if (part == null) return null;
  return CinemaPlaybackCandidate(
    title: route.title,
    source: route.source,
    routeIndex: route.routeIndex,
    episodeIndex: part,
  );
}

/// This list preserves platform order. It never participates in automatic
/// fallback. Only the selected page needs a playback URL.
class CinemaPublicResults extends StatefulWidget {
  const CinemaPublicResults({
    super.key,
    required this.work,
    required this.create,
    required this.matches,
    required this.onPlay,
  });

  final CinemaTitle work;
  final CinemaClassicSources Function() create;
  final List<CinemaPlaybackCandidate> matches;
  final ValueChanged<CinemaPlaybackCandidate> onPlay;

  @override
  State<CinemaPublicResults> createState() => _ResultsState();
}

class _ResultsState extends State<CinemaPublicResults> {
  Timer? _timer;
  CinemaClassicSources? _listing, _selection;
  List<CinemaPublicVideo>? _rows;
  String? _status, _error;
  int? _active, _part;
  bool _expanded = true, _busy = false;
  CinemaTitle? _upload;

  @override
  void initState() {
    super.initState();
    if ((Platform.isMacOS || Platform.isAndroid)) {
      CinemaBiliAccount.shared.addListener(_accountChanged);
    }
    // Avoid spending a query when quickly stepping through cards.
    _timer = Timer(const Duration(milliseconds: 500), _load);
  }

  void _accountChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if ((Platform.isMacOS || Platform.isAndroid)) {
      CinemaBiliAccount.shared.removeListener(_accountChanged);
    }
    _timer?.cancel();
    _listing?.close();
    _selection?.close();
    super.dispose();
  }

  Future<void> _load({bool retry = true}) async {
    _timer?.cancel();
    _listing?.close();
    final library = _listing = widget.create();
    if (_rows != null) {
      setState(() {
        _rows = null;
        _status = null;
      });
    }
    try {
      final rows = await library.titleVideos(widget.work);
      if (!mounted || _listing != library) return;
      setState(() {
        _rows = rows;
        if (rows.isEmpty) {
          _status = library.limited
              ? 'B 站暂时限流'
              : library.unavailable
              ? '暂时无法连接 B 站'
              : '没有搜索结果';
        }
      });
      if (rows.isEmpty && library.limited) {
        _timer = Timer(library.retryIn + const Duration(seconds: 1), () {
          if (retry && _expanded && ModalRoute.isCurrentOf(context) != false) {
            unawaited(_load(retry: false));
          } else {
            setState(() {});
          }
        });
      }
    } on Exception {
      if (mounted && _listing == library) {
        setState(() {
          _rows = const [];
          _status = '暂时无法连接 B 站';
        });
      }
    } finally {
      library.close();
    }
  }

  void _cancel() {
    _selection?.close();
    _selection = null;
    _busy = false;
    _upload = null;
    _error = null;
    _part = null;
    _active = null;
  }

  Future<void> _select(CinemaPublicVideo row, [int? part]) async {
    if (row.restricted) return;
    if (part == null && _active == row.rank && (_busy || !NakuDevice.isTV && _upload != null)) {
      setState(_cancel);
      return;
    }
    final known = _active == row.rank ? _upload : null;
    // Use the listing we just opened for a part selection. The service
    // revalidates stale metadata. A new tap cancels an older pending probe.
    final existing = !_busy && known != null ? _selection : null;
    if (existing == null) _selection?.close();
    final library = _selection = existing ?? widget.create();
    bool current() => mounted && _selection == library;
    setState(() {
      _active = row.rank;
      _busy = true;
      _part = part;
      _upload = known;
      _error = null;
    });
    try {
      final upload = known ?? await library.selectedVideo(row);
      if (!mounted ||
          _selection != library ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      if (part == null && upload.routes.first.episodes.length > 1) {
        setState(() => _upload = upload);
        if (!NakuDevice.isTV) return;
        part = await cinemaTVPublicPart(context, upload.routes.first.episodes);
        if (part == null || !current() || ModalRoute.isCurrentOf(context) == false) return;
        setState(() => _part = part);
      }
      final ready = await library.preparePart(upload, part ?? 0);
      if (!mounted ||
          _selection != library ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      // Preserve catalogue history only for an independently verified CID.
      final match = widget.matches
          .where(
            (candidate) =>
                candidate.routeIndex == 0 &&
                candidate.episode.url == ready.episode.url,
          )
          .firstOrNull;
      // A matched single episode may share the CID but not the playlist.
      // Keep every part of the upload the viewer actually chose.
      final multipart = NakuDevice.isTV && ready.route.episodes.length > 1;
      widget.onPlay(multipart ? ready : match ?? ready);
    } on Exception {
      if (current()) {
        setState(() => _error = library.limited ? 'B 站暂时限流' : '这条视频暂时无法直接播放');
      }
    } finally {
      if (current()) {
        if (_upload == null || _error != null) {
          library.close();
          _selection = null;
        }
        setState(() => _busy = false);
      } else {
        library.close();
      }
    }
  }

  String _time(int total) {
    String two(int n) => n.toString().padLeft(2, '0');
    final hh = total ~/ 3600;
    return '${hh == 0 ? '' : '$hh:'}${two(total ~/ 60 % 60)}:${two(total % 60)}';
  }

  static final _minor = TextStyle(color: CinemaTheme.muted, fontSize: NakuDevice.isTV ? 15 : 12);
  static const _spinner = SizedBox.square(
    dimension: 16,
    child: CircularProgressIndicator(strokeWidth: 1.6),
  );
  static final _style = TextButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
    alignment: Alignment.centerLeft,
    foregroundColor: CinemaTheme.text,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
  );

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 12, color: Colors.white12),
          LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const ValueKey('bili-toggle'),
                    style: _style,
                    onPressed: () => setState(() {
                      _expanded = !_expanded;
                      if (!_expanded) _cancel();
                    }),
                    child: Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'B 站搜索',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (rows == null)
                          _spinner
                        else if (rows.isNotEmpty)
                          Text('${rows.length}', style: _minor),
                        const SizedBox(width: 8),
                        Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 19,
                        ),
                      ],
                    ),
                  ),
                ),
                if ((Platform.isMacOS || Platform.isAndroid) && constraints.maxWidth < 292)
                  IconButton(
                    key: const ValueKey('bili-account'),
                    tooltip: CinemaBiliAccount.shared.label,
                    onPressed: () => showBiliLogin(context),
                    icon: Icon(
                      CinemaBiliAccount.shared.signedIn
                          ? Icons.account_circle_outlined
                          : Icons.qr_code_rounded,
                      size: 19,
                    ),
                  )
                else if (Platform.isMacOS || Platform.isAndroid)
                  TextButton.icon(
                    key: const ValueKey('bili-account'),
                    onPressed: () => showBiliLogin(context),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      foregroundColor: CinemaTheme.text,
                    ),
                    icon: Icon(
                      CinemaBiliAccount.shared.signedIn
                          ? Icons.account_circle_outlined
                          : Icons.qr_code_rounded,
                      size: 17,
                    ),
                    label: Text(
                      CinemaBiliAccount.shared.label,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                // Leave room for the fixed close button as the sheet scrolls.
                if (Platform.isAndroid && !NakuDevice.isTV) const SizedBox(width: 42),
              ],
            ),
          ),
          if (_expanded && rows != null) ...[
            if (rows.isEmpty)
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(_status ?? '', style: _minor),
                    ),
                  ),
                  TextButton(
                    onPressed: _listing?.limited == true ? null : _load,
                    child: const Text('重试'),
                  ),
                ],
              ),
            for (final row in rows) ...[
              _row(row),
              if (row.rank == _active) ...[
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 36, bottom: 6),
                    child: Text(_error!, style: _minor),
                  ),
                if (_upload != null && !NakuDevice.isTV)
                  _pages(row, _upload!.routes.first.episodes),
              ],
            ],
          ],
        ],
      ),
    );
  }

  Widget _row(CinemaPublicVideo row) {
    final active = row.rank == _active;
    final match = widget.matches
        .where((r) => r.episode.url.contains('/${row.bv}?cid='))
        .firstOrNull;
    final dimensions = match == null
        ? null
        : verifiedBiliDimensions(match.episode.url);
    final summary = [
      if (match != null) '已匹配',
      ?dimensions,
      if (row.restricted) '访问受限',
      if (row.seconds != null) _time(row.seconds!),
      if (row.author.isNotEmpty) row.author,
    ].join(' · ');
    return TextButton(
      key: ValueKey('bili-result-${row.rank}'),
      style: _style.copyWith(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return const Color(0xff344962);
          }
          return active ? Colors.white10 : null;
        }),
        side: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 2)
                : BorderSide.none),
      ),
      onPressed: row.restricted ? null : () => _select(row),
      child: Row(
        children: [
          SizedBox(width: 28, child: Text('${row.rank}', style: _minor)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: row.title,
                  child: Text(
                    row.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: NakuDevice.isTV ? 18 : 13,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (summary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      summary,
                      style: _minor,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (active && _busy && (NakuDevice.isTV ? _upload == null || _part != null : _part == null))
            _spinner
          else
            Icon(
              row.restricted
                  ? Icons.lock_outline_rounded
                  : active && _upload != null
                  ? NakuDevice.isTV ? Icons.video_library_outlined : Icons.expand_less
                  : Icons.play_arrow_rounded,
              size: 18,
            ),
        ],
      ),
    );
  }

  Widget _pages(CinemaPublicVideo row, List<CinemaEpisode> pages) => Padding(
    padding: const EdgeInsets.only(left: 28),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 238),
      child: ListView.builder(
        primary: false,
        shrinkWrap: true,
        itemCount: pages.length,
        itemBuilder: (context, i) => TextButton(
          style: _style,
          key: ValueKey('bili-part-$i'),
          onPressed: _busy && _part == i ? null : () => _select(row, i),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  pages[i].name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_busy && _part == i) _spinner,
            ],
          ),
        ),
      ),
    ),
  );
}
