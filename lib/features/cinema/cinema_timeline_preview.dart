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
    this.decode,
    this.createDecoder = _MpvTimelineDecoder.new,
    this.permit,
  });
  final void Function(bool Function()? stillWanted)? permit;

  final Future<CinemaPreviewMedia?> Function(Duration) resolve;
  final Future<Uint8List?> Function(CinemaPreviewMedia)? decode;
  final CinemaPreviewDecoder Function(CinemaPreviewMedia) createDecoder;
  CinemaPreviewDecoder? _decoder;
  _PreviewProfile? _profile;
  Timer? _idle;
  Future<void>? _retiring;
  int _epoch = 0;
  final _frames = <int, Uint8List>{};
  final _retryAfter = <int, DateTime>{};
  Future<Uint8List?>? _pending;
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
    final epoch = _epoch;
    bool wanted() => !_closed && _epoch == epoch && stillInterested();
    while (wanted()) {
      final cachedFrame = cached(time);
      if (cachedFrame != null) return cachedFrame;
      final retryAfter = _retryAfter[key];
      if (retryAfter != null && DateTime.now().isBefore(retryAfter)) {
        return null;
      }
      final pending = _pending;
      if (pending != null) {
        await pending;
        continue;
      }
      final next = _render(time, wanted);
      _pending = next;
      try {
        final result = await next;
        if (!wanted()) return null;
        if (result != null) {
          _frames[key] = result;
          if (_frames.length > _capacity) _frames.remove(_frames.keys.first);
          _retryAfter.remove(key);
        } else {
          if (_retryAfter.length >= 12) {
            _retryAfter.remove(_retryAfter.keys.first);
          }
          _retryAfter[key] = DateTime.now().add(const Duration(seconds: 4));
        }
        return result;
      } finally {
        _pending = null;
      }
    }
    return null;
  }

  Future<Uint8List?> _render(Duration time, bool Function() wanted) async {
    var armed = false;
    try {
      final input = await resolve(time);
      if (input == null || !wanted()) return null;
      final profile = _profileFor(input);
      if (profile == null) return null;

      // Never carry an HTTP whitelist over to a local file or a transport
      // stream. Different HLS segments can share the same output texture.
      _idle?.cancel();
      if (_profile != profile) _retire();
      if (_retiring case final shutdown?) await shutdown;
      if (!wanted()) return null;
      if (input.url.host == '127.0.0.1' && permit != null) {
        armed = true;
        permit!(wanted);
      }
      if (decode case final oneShot?) return await oneShot(input);
      _profile = profile;
      final decoder = _decoder ??= createDecoder(input);
      final bytes = await decoder.render(input, wanted);
      if (bytes == null || !wanted()) {
        _retire();
        return null;
      }
      // Only retain the paused decoder for nearby pointer movement. The
      // bounded JPEG cache remains available after the decoder is released.
      _idle = Timer(const Duration(seconds: 3), _retire);
      return bytes;
    } catch (_) {
      _retire();
      return null;
    } finally {
      if (armed) permit!(null);
    }
  }

  void _retire() {
    _idle?.cancel();
    _idle = null;
    final decoder = _decoder;
    _decoder = null;
    _profile = null;
    if (decoder != null) {
      _retiring = Future<void>.sync(decoder.dispose).catchError((Object _) {});
    }
  }

  // Keep completed thumbnails, but do not retain a second decoder while hidden.
  void suspend() {
    ++_epoch;
    _retire();
  }

  void trim() {
    suspend();
    _frames.clear();
    _retryAfter.clear();
  }

  void close() {
    _closed = true;
    trim();
  }
}

enum _PreviewProfile { file, segment, matroska, mov }

_PreviewProfile? _profileFor(CinemaPreviewMedia source) {
  final uri = source.url;
  if (uri.scheme == 'file' && uri.host.isEmpty) {
    return source.hlsSegment ? _PreviewProfile.segment : _PreviewProfile.file;
  }
  if (!source.hlsSegment &&
      uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.hasPort &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      RegExp(r'^/[A-Za-z0-9_-]{24}/preview[.](mkv|mp4)$').hasMatch(uri.path)) {
    return uri.path.endsWith('.mkv')
        ? _PreviewProfile.matroska
        : _PreviewProfile.mov;
  }
  return null;
}

abstract interface class CinemaPreviewDecoder {
  Future<Uint8List?> render(CinemaPreviewMedia input, bool Function() wanted);
  Future<void> dispose();
}

/// Decode from a local file or a restricted playback-cache endpoint. The
/// preview never opens the upstream stream or reads the main player's pixels.
class _MpvTimelineDecoder implements CinemaPreviewDecoder {
  _MpvTimelineDecoder(CinemaPreviewMedia source)
    : _player = Player(
        configuration: PlayerConfiguration(
          muted: true,
          bufferSize: 1024 * 1024,
          protocolWhitelist: source.url.scheme == 'http'
              ? const ['http', 'tcp']
              : const ['file'],
        ),
      );

  final Player _player;
  Uri? _opened;
  bool _disposed = false;

  Future<void> _configure(
    CinemaPreviewMedia source,
    NativePlayer native,
  ) async {
    final controller = VideoController(
      _player,
      initializeBeforeFrame: true,
      configuration: const VideoControllerConfiguration(
        width: 224,
        height: 126,
        hwdec: 'auto-copy',
        enableHardwareAcceleration: false,
      ),
    );
    await controller.platform.future;
    await native.setProperty('aid', 'no');
    await native.setProperty('sid', 'no');
    await native.setProperty('vd-lavc-threads', '1');
    final cached = source.url.scheme == 'http';
    await native.setProperty('hr-seek', cached ? 'no' : 'yes');
    if (cached) {
      await native.setProperty('http-proxy', '');
      await native.setProperty('cache', 'no');
      await native.setProperty('network-timeout', '1');
      await native.setProperty('demuxer', 'lavf');
      await native.setProperty(
        'demuxer-lavf-format',
        source.url.path.endsWith('.mkv') ? 'matroska' : 'mov',
      );
    }
    if (source.hlsSegment) {
      // Treat remote segment bytes only as transport streams, never playlists.
      await native.setProperty('demuxer', 'lavf');
      await native.setProperty('demuxer-lavf-format', 'mpegts');
    }
  }

  @override
  Future<Uint8List?> render(
    CinemaPreviewMedia source,
    bool Function() wanted,
  ) async {
    final native = _player.platform;
    if (native is! NativePlayer) return null;
    bool active() => !_disposed && wanted();
    if (_opened == null) {
      await _configure(source, native).timeout(const Duration(seconds: 2));
    }
    if (!active()) return null;
    if (source.hlsSegment) {
      await native.setProperty(
        'hr-seek-demuxer-offset',
        '${source.offset.inSeconds + 2}',
      );
    }
    if (!active()) return null;
    if (_opened == source.url) {
      await _player.seek(source.offset).timeout(const Duration(seconds: 1));
    } else {
      await _player
          .open(Media(source.url.toString(), start: source.offset), play: false)
          .timeout(const Duration(seconds: 2));
      _opened = source.url;
    }

    // waitUntilFirstFrameRendered completes once per controller, not once
    // per seek. Wait for a decoded frame at the new position before reading
    // back the texture. The restricted cloud endpoint uses keyframe seeks.
    final deadline = Stopwatch()..start();
    final target = source.offset.inMilliseconds / 1000;
    final keyframe = source.url.scheme == 'http';
    while (active() && deadline.elapsedMilliseconds < 1200) {
      await Future<void>.delayed(const Duration(milliseconds: 24));
      if (!active()) return null;
      if (await native.getProperty('seeking') != 'no') continue;
      if (await native.getProperty('vo-configured') != 'yes' ||
          (await native.getProperty('video-frame-info/picture-type')).isEmpty) {
        continue;
      }
      final pts = double.tryParse(await native.getProperty('time-pos'));
      if (pts == null ||
          !pts.isFinite ||
          pts > target + 0.5 ||
          pts < target - (keyframe ? 12 : 0.5)) {
        continue;
      }
      // Give the small, asynchronous video output one display cycle to
      // publish its new texture. Stop polling as soon as the cursor moves.
      await Future<void>.delayed(const Duration(milliseconds: 24));
      if (!active()) return null;
      final bytes =
          await const MethodChannel('com.alexmercerind/media_kit_video')
              .invokeMethod<Uint8List>(
                'VideoOutputManager.PreviewImage',
                (await _player.handle).toString(),
              )
              .timeout(const Duration(milliseconds: 350));
      if (bytes != null && bytes.isNotEmpty && bytes.length <= 256 * 1024) {
        return bytes;
      }
    }
    return null;
  }

  @override
  Future<void> dispose() {
    _disposed = true;
    return _player.dispose();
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
    _settle = Timer(const Duration(milliseconds: 135), () async {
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
              RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Image.memory(
                    image,
                    width: 180,
                    height: 102,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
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
