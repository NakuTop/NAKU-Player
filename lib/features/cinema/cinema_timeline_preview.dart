import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

typedef CinemaPreviewMedia = ({Uri url, Duration offset, bool hlsSegment});

/// Small, per-playback memory cache. Moving across the seek bar never creates
/// more than one outstanding decoder or requests a frame at pointer frequency.
class CinemaTimelineFrames {
  CinemaTimelineFrames(
    this.resolve, {
    this.decode = decodeCinemaPreview,
    this.permit,
  });
  final void Function(bool Function()? stillWanted)? permit;

  final Future<CinemaPreviewMedia?> Function(Duration) resolve;
  final Future<Uint8List?> Function(CinemaPreviewMedia) decode;
  final _frames = <int, Uint8List>{};
  final _retryAfter = <int, DateTime>{};
  Future<Uint8List?>? _pending;
  int? _pendingBucket;
  bool _closed = false;
  int _capacity = 12;
  void limit(int count) {
    _capacity = count.clamp(1, 12);
    while (_frames.length > _capacity) {
      _frames.remove(_frames.keys.first);
    }
  }

  static int bucket(Duration time) => time.inSeconds ~/ 2;
  Uint8List? cached(Duration time) {
    final key = bucket(time);
    final result = _frames.remove(key);
    if (result != null) _frames[key] = result;
    return result;
  }

  Future<Uint8List?> frame(
    Duration time, {
    required bool Function() stillInterested,
  }) async {
    final key = bucket(time);
    while (!_closed && stillInterested()) {
      final cachedFrame = cached(time);
      if (cachedFrame != null) return cachedFrame;
      final retryAfter = _retryAfter[key];
      if (retryAfter != null && DateTime.now().isBefore(retryAfter)) {
        return null;
      }
      final pending = _pending;
      if (pending != null) {
        if (_pendingBucket == key) {
          final result = await pending;
          if (result != null || !stillInterested()) return result;
        } else {
          await pending;
        }
        continue;
      }
      _pendingBucket = key;
      final next = _render(time, stillInterested);
      _pending = next;
      try {
        final result = await next;
        if (_closed) return null;
        if (result != null) {
          _frames[key] = result;
          if (_frames.length > _capacity) _frames.remove(_frames.keys.first);
          _retryAfter.remove(key);
        } else if (stillInterested()) {
          if (_retryAfter.length >= 12) {
            _retryAfter.remove(_retryAfter.keys.first);
          }
          _retryAfter[key] = DateTime.now().add(const Duration(seconds: 4));
        }
        return result;
      } finally {
        _pending = null;
        _pendingBucket = null;
      }
    }
    return null;
  }

  Future<Uint8List?> _render(
    Duration time,
    bool Function() stillInterested,
  ) async {
    try {
      final input = await resolve(time);
      if (_closed || !stillInterested() || input == null) return null;
      if (input.url.host != '127.0.0.1' || input.hlsSegment || permit == null) {
        return await decode(input);
      }
      permit!(() => !_closed && stillInterested());
      try {
        return await decode(input);
      } finally {
        permit!(null);
      }
    } catch (_) {
      return null;
    }
  }

  void trim() {
    _frames.clear();
    _retryAfter.clear();
  }

  void close() {
    _closed = true;
    trim();
  }
}

/// Decode from a local file or one HLS fragment already handled by the
/// playback cache. Keep this player isolated from main playback and audio.
Future<Uint8List?> decodeCinemaPreview(CinemaPreviewMedia source) async {
  final uri = source.url;
  final cached =
      uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.hasPort &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      RegExp(r'^/[A-Za-z0-9_-]{24}/preview[.](mkv|mp4)$').hasMatch(uri.path);
  if (uri.scheme != 'file' && !cached) return null;
  final player = Player(
    configuration: PlayerConfiguration(
      muted: true,
      bufferSize: 1024 * 1024,
      protocolWhitelist: cached ? const ['http', 'tcp'] : const ['file'],
    ),
  );
  try {
    final controller = VideoController(
      player,
      initializeBeforeFrame: true,
      configuration: const VideoControllerConfiguration(
        width: 224,
        height: 126,
        hwdec: 'auto-copy',
        enableHardwareAcceleration: false,
      ),
    );
    await controller.platform.future;
    if (player.platform case final NativePlayer native) {
      await native.setProperty('aid', 'no');
      await native.setProperty('sid', 'no');
      await native.setProperty('vd-lavc-threads', '1');
      await native.setProperty('hr-seek', 'yes');
      if (cached) {
        await native.setProperty('http-proxy', '');
        await native.setProperty('cache', 'no');
        await native.setProperty('network-timeout', '1');
        await native.setProperty('demuxer', 'lavf');
        await native.setProperty(
          'demuxer-lavf-format',
          uri.path.endsWith('.mkv') ? 'matroska' : 'mov',
        );
        await native.setProperty('hr-seek', 'no');
      }
      if (source.hlsSegment) {
        // A remote fragment is data, never a local playlist or a container
        // with indirections. Decode it only as a standalone transport stream.
        await native.setProperty('demuxer', 'lavf');
        await native.setProperty('demuxer-lavf-format', 'mpegts');
        await native.setProperty(
          'hr-seek-demuxer-offset',
          '${source.offset.inSeconds + 2}',
        );
      }
    }
    await player
        .open(Media(source.url.toString(), start: source.offset), play: false)
        .timeout(const Duration(seconds: 2));
    await controller.waitUntilFirstFrameRendered.timeout(
      const Duration(milliseconds: 1200),
    );
    // The texture can announce its size just before the frame is available.
    for (var attempt = 0; attempt < 3; attempt++) {
      final bytes =
          await const MethodChannel(
            'com.alexmercerind/media_kit_video',
          ).invokeMethod<Uint8List>(
            'VideoOutputManager.PreviewImage',
            (await player.handle).toString(),
          );
      if (bytes != null && bytes.isNotEmpty && bytes.length <= 256 * 1024) {
        return bytes;
      }
      await Future<void>.delayed(const Duration(milliseconds: 24));
    }
    return null;
  } finally {
    await player.dispose();
  }
}

class CinemaTimelinePreview extends StatefulWidget {
  const CinemaTimelinePreview({
    super.key,
    required this.time,
    required this.label,
    this.frames,
  });

  final Duration time;
  final String label;
  final CinemaTimelineFrames? frames;

  @override
  State<CinemaTimelinePreview> createState() => _CinemaTimelinePreviewState();
}

class _CinemaTimelinePreviewState extends State<CinemaTimelinePreview> {
  Timer? _settle;
  Uint8List? _image;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(CinemaTimelinePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.frames, widget.frames) ||
        CinemaTimelineFrames.bucket(oldWidget.time) !=
            CinemaTimelineFrames.bucket(widget.time)) {
      _refresh();
    }
  }

  void _refresh() {
    _settle?.cancel();
    final revision = ++_revision;
    final frames = widget.frames;
    final time = widget.time;
    _image = frames?.cached(time);
    if (_image != null || frames == null) return;
    _settle = Timer(const Duration(milliseconds: 210), () async {
      bool interested() => mounted && revision == _revision;
      final image = await frames.frame(time, stillInterested: interested);
      if (image != null && interested()) setState(() => _image = image);
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    ++_revision;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xF21B1C20),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x42FFFFFF)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_image case final image?)
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: Image.memory(
                  image,
                  width: 180,
                  height: 102,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                widget.label,
                key: const ValueKey('cinema-seek-preview-time'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
