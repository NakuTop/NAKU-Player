import 'dart:async';
import 'cinema_subtitle_plain.dart';
import 'cinema_tv_frame_captions.dart';
import 'cinema_public_stream.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'cinema_subtitle_appearance.dart';
import 'cinema_subtitle_clock.dart';
import 'cinema_tv_diagnostics.dart';

/// Cumulative for one open(). Counters exclude startup, seeks and pauses.
/// Media rate includes muxed audio and container overhead, whereas network
/// delivery excludes disk hits, prepared prefixes and reused probe sockets.
@immutable
class CinemaTVRouteMetrics {
  const CinemaTVRouteMetrics({
    this.playedMs = 0,
    this.rebufferMs = 0,
    this.rebufferCount = 0,
    this.mediaBitrateBps = 0,
    this.networkMbps = 0,
    this.networkBytes = 0,
    this.mediaBytes = 0,
    this.mediaReadMs = 0,
  });

  final int playedMs, rebufferMs, rebufferCount, mediaBitrateBps;
  final int networkBytes, mediaBytes, mediaReadMs;
  final double networkMbps;

  factory CinemaTVRouteMetrics._read(Map<dynamic, dynamic> values) {
    num read(String key) {
      final value = values[key];
      return value is num && value.isFinite && value > 0 ? value : 0;
    }

    return CinemaTVRouteMetrics(
      playedMs: read('playedMs').toInt(),
      rebufferMs: read('rebufferMs').toInt(),
      rebufferCount: read('rebufferCount').toInt(),
      mediaBitrateBps: read('mediaBitrateBps').toInt(),
      networkMbps: read('networkMbps').toDouble(),
      networkBytes: read('networkBytes').toInt(),
      mediaBytes: read('mediaBytes').toInt(),
      mediaReadMs: read('mediaReadMs').toInt(),
    );
  }
}

/// TV uses Android's MediaCodec/AudioTrack pipeline and a real SurfaceView.
/// Implementing Player avoids constructing a libmpv player or GPU texture.
class CinemaTVNativePlayer extends PlatformPlayer
    implements Player, CinemaSubtitlePlaybackClock {
  CinemaTVNativePlayer({
    super.configuration = const PlayerConfiguration(),
    double? miniDirectMbps,
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting Stream<dynamic>? events,
  }) : id = _nextId++,
       _channel = channel ?? const MethodChannel('naku/tv-player') {
    _subscription = (events ?? _nativeEvents).listen(
      _event,
      onError: (_) {
        if (!_disposed) errorController.add('Android TV 视频桥接连接中断');
      },
    );
    _creation = _channel.invokeMethod<void>('create', {
      'id': id,
      if (miniDirectMbps != null && miniDirectMbps.isFinite && miniDirectMbps > 0)
        'miniDirectMbps': miniDirectMbps,
    }).then((_) {
      if (!completer.isCompleted) completer.complete();
    });
  }

  static int _nextId = 1;
  static final Stream<dynamic> _nativeEvents = const EventChannel(
    'naku/tv-player/events',
  ).receiveBroadcastStream().asBroadcastStream();
  final int id;
  final diagnostics = CinemaTVDiagnostics();
  CinemaTVRouteMetrics _routeMetrics = const CinemaTVRouteMetrics();
  CinemaTVRouteMetrics get routeMetrics => _routeMetrics;
  void Function(CinemaTVRouteMetrics)? onRouteMetrics;
  String? mediaMimeType;
  bool originalPlayback = false;
  bool miniDirect = false;
  bool miniRemux = false;
  bool measuredSlowMini = false;

  /// Set before open for a server HLS window. Public clocks stay on the
  /// original film timeline while Media3 sees time since the first segment.
  Duration? miniOffset;
  Duration? miniDuration;
  Duration _windowStart = Duration.zero;
  Duration? _filmLength;
  bool _miniWindow = false;
  Duration _miniBehind = Duration.zero;
  bool _indexedOriginal = false;
  Duration _windowEnd = Duration.zero;
  Duration? _originalStart;

  // duration is the entire film. Only a buffered range is safe to seek
  // inside a growing playlist, whose old segments may have been evicted.
  bool canSeekMiniLocally(Duration target) {
    if (target < _windowStart) return false;
    if (miniDirect && !_miniWindow && _indexedOriginal && originalPlayback &&
        _firstFrame.isCompleted && target < state.duration) {
      return true;
    }
    if (target == state.position) return true;
    if (target < state.position) {
      return state.position - target <=
          (_miniWindow ? _miniBehind : const Duration(seconds: 15));
    }
    return target + const Duration(milliseconds: 500) <= state.buffer;
  }

  /// A growing playlist can be used for positioning, never for completion.
  Duration get seekableEnd => _miniWindow && _filmLength == null
      ? _windowEnd
      : state.duration;

  String? preferredAudioLanguage;
  Uri? httpProxy;
  final MethodChannel _channel;
  late final Future<void> _creation;
  late final StreamSubscription<dynamic> _subscription;
  Completer<void> _firstFrame = Completer<void>();
  int _mediaEpoch = 0;
  late final frameCaptions = CinemaTVFrameCaptions(
    read: () => _channel.invokeMapMethod<String, dynamic>('captionProbe',
        {'id': id, 'mediaEpoch': _mediaEpoch}),
    mask: (hidden) {
      if (_disposed || _stopped) return;
      unawaited(_call('captionMask', {'mediaEpoch': _mediaEpoch, 'hidden': hidden})
          .catchError((Object _) {}));
    },
  );
  bool _stopped = false;
  bool _routeFailed = false;
  bool _disposed = false;
  double _captionBottomFraction = CinemaSubtitleAppearance.tvSafeBottomFraction;
  double _captionTextFraction = CinemaSubtitleAppearance.tvDefaultTextFraction;
  double _captionRightFraction = 0;
  List<Map<Object?, Object?>>? _lastTrackRows;
  Set<String> _unsupportedAudioIds = const {};

  bool supportsAudioTrack(AudioTrack track) =>
      !_unsupportedAudioIds.contains(track.id);

  bool supportsSubtitleTrack(SubtitleTrack track) =>
      _trackRow('subtitle', track.id)?['supported'] != false;

  Map<Object?, Object?>? _trackRow(String type, String id) => _lastTrackRows
      ?.where((row) => row['type'] == type && row['id'] == id)
      .firstOrNull;

  String? trackRole(String type, String id) =>
      _trackRow(type, id)?['role'] as String?;

  Future<void> setPreferredAudioLanguage(String? language) async {
    preferredAudioLanguage = language;
    await _call('audioPreference', {'language': language});
  }

  Future<void> get waitUntilFirstFrameRendered => _firstFrame.future;
  @override
  PlatformPlayer get platform => this;
  @override
  set platform(PlatformPlayer? value) {
    if (!identical(value, this)) {
      throw UnsupportedError('Android TV owns its native Media3 player');
    }
  }

  @override
  PlayerStream get streams => stream;
  @override
  Future<int> get handle async => id;

  Future<void> _call(
    String method, [
    Map<String, dynamic> args = const {},
  ]) async {
    await _creation;
    if (_disposed) return;
    await _channel.invokeMethod<void>(method, {'id': id, ...args});
  }

  /// Updates the native text overlay without reopening video output.
  Future<void> setSubtitleBottomFraction(
    double fraction, {
    double? textSizeFraction,
    double rightInsetFraction = 0,
  }) async {
    const safe = CinemaSubtitleAppearance.tvSafeBottomFraction;
    final bottom = fraction.isFinite
        ? fraction.clamp(safe, .45).toDouble()
        : safe;
    final textSize = textSizeFraction == null || !textSizeFraction.isFinite
        ? _captionTextFraction
        : textSizeFraction.clamp(.027, .096).toDouble();
    final right = rightInsetFraction.isFinite
        ? rightInsetFraction.clamp(0.0, .9).toDouble()
        : 0.0;
    if (_captionBottomFraction == bottom &&
        _captionTextFraction == textSize &&
        _captionRightFraction == right) {
      return;
    }
    _captionBottomFraction = bottom;
    _captionTextFraction = textSize;
    _captionRightFraction = right;
    await _call('captionInset', {
      'fraction': bottom,
      'textSizeFraction': textSize,
      'rightInsetFraction': right,
    });
  }

  void _event(dynamic raw) {
    if (_disposed || _stopped || raw is! Map || raw['id'] != id) return;
    if (raw['mediaEpoch'] != null && raw['mediaEpoch'] != _mediaEpoch) return;
    if (raw['indexedOriginal'] case final bool indexed) _indexedOriginal = indexed;
    if (raw['error'] is String) _routeFailed = true;
    if (raw['tvDiagnostics'] case final Map sample) {
      diagnostics.sample(sample);
      if (raw['mediaEpoch'] == _mediaEpoch && !_routeFailed &&
          sample['route'] is Map && _mediaEpoch > 0) {
        _routeMetrics = CinemaTVRouteMetrics._read(sample['route'] as Map);
        onRouteMetrics?.call(_routeMetrics);
      }
    }
    if (raw['firstFrame'] == true && !_firstFrame.isCompleted) {
      _firstFrame.complete();
    }
    if (raw['error'] is String) {
      errorController.add(raw['error'] as String);
    }
    final before = state;
    Duration durationValue(String key, Duration previous) {
      final value = raw[key];
      if (value is! num) return previous;
      final ms = value.toInt() + _windowStart.inMilliseconds;
      return ms == previous.inMilliseconds
          ? previous
          : Duration(milliseconds: ms);
    }

    var position = durationValue('positionMs', before.position);
    final requested = _originalStart;
    if (requested != null && raw['positionMs'] is num) {
      // A placeholder at file start must not replace the resume point used
      // for history and a subsequent index/decoder compatibility retry.
      if (position == _windowStart ||
          position + const Duration(seconds: 2) < requested) {
        position = before.position;
      } else if (_firstFrame.isCompleted) {
        // A seek acknowledgement before rendering can still be followed
        // by a failed index lookup and a reset to the beginning.
        _originalStart = null;
      }
    }
    if (_miniWindow) {
      // Native retention is relative, unlike position and bufferMs which
      // include the movie offset. Never carry it over to a replacement.
      if (raw['miniBehindMs'] is num || raw['positionMs'] is num) {
        final behind = raw['miniBehindMs'];
        _miniBehind = behind is num && behind.isFinite && behind > 0
            ? Duration(milliseconds: behind.toInt().clamp(0, 16000))
            : Duration.zero;
      }
      _windowEnd = durationValue('durationMs', _windowEnd);
      // A finished HLS playlist has an ENDLIST. Until then durationMs
      // only covers the fragments generated so far, including on pause.
      if (_filmLength == null && raw['finalWindowMs'] is num &&
          (raw['finalWindowMs'] as num) > 0) {
        _filmLength = durationValue('finalWindowMs', Duration.zero);
      }
    }
    final duration = _miniWindow
        ? _filmLength ?? Duration.zero
        : durationValue('durationMs', before.duration);
    final buffer = durationValue('bufferMs', before.buffer);
    final playing = raw['playing'] is bool
        ? raw['playing'] as bool
        : before.playing;
    final buffering = raw['buffering'] is bool
        ? raw['buffering'] as bool
        : before.buffering;
    final completed = raw['completed'] is bool
        ? raw['completed'] as bool
        : before.completed;
    final width = raw['width'] is num
        ? (raw['width'] as num).toInt()
        : before.width;
    final height = raw['height'] is num
        ? (raw['height'] as num).toInt()
        : before.height;
    var subtitle = before.subtitle;
    if (raw['cues'] case final List cues) {
      if (!listEquals(cues, subtitle)) {
        final plain = cues.whereType<String>()
            .map(cinemaPlainSubtitleText)
            .where((line) => line.isNotEmpty)
            .toList();
        if (!listEquals(plain, subtitle)) subtitle = plain;
      }
    }
    Tracks? nextTracks;
    Track? nextTrack;
    var tracksChanged = false;
    if (raw['tracks'] case final List rows) {
      if (!_sameTrackRows(rows)) {
        final video = <VideoTrack>[VideoTrack.auto(), VideoTrack.no()];
        final audio = <AudioTrack>[AudioTrack.auto(), AudioTrack.no()];
        final subtitle = <SubtitleTrack>[
          SubtitleTrack.auto(),
          SubtitleTrack.no(),
        ];
        // Media3 sends a *complete* snapshot. No selected text row means
        // the old group was lost, even when its numeric id will be reused.
        final old = before.track.subtitle;
        final outside = old.data || old.uri || old.id == 'no';
        var selected = before.track.copyWith(
          audio: AudioTrack.auto(),
          subtitle: outside ? old : SubtitleTrack.auto(),
        );
        final unsupportedAudio = <String>{};
        for (final row in rows.whereType<Map>()) {
          final trackId = '${row['id']}';
          final label = row['label']?.toString();
          final language = row['language']?.toString();
          switch (row['type']) {
            case 'video':
              final track = VideoTrack(
                trackId,
                label,
                language,
                codec: row['codec']?.toString(),
                w: row['width'] as int?,
                h: row['height'] as int?,
              );
              video.add(track);
              if (row['selected'] == true) {
                selected = selected.copyWith(video: track);
              }
            case 'audio':
              final track = AudioTrack(
                trackId,
                label,
                language,
                codec: row['codec']?.toString(),
                channelscount: row['channels'] as int?,
              );
              audio.add(track);
              if (row['supported'] == false) unsupportedAudio.add(trackId);
              if (row['selected'] == true) {
                selected = selected.copyWith(audio: track);
              }
            case 'subtitle':
              final track = SubtitleTrack(trackId, label, language,
                  codec: row['codec']?.toString());
              subtitle.add(track);
              if (row['selected'] == true && !outside) {
                selected = selected.copyWith(subtitle: track);
              }
          }
        }
        nextTracks = Tracks(video: video, audio: audio, subtitle: subtitle);
        nextTrack = selected;
        _unsupportedAudioIds = unsupportedAudio;
        tracksChanged = true;
        _lastTrackRows = [
          for (final row in rows.whereType<Map>())
            Map<Object?, Object?>.of(row),
        ];
      }
    }
    if (position == before.position &&
        duration == before.duration &&
        buffer == before.buffer &&
        playing == before.playing &&
        buffering == before.buffering &&
        completed == before.completed &&
        width == before.width &&
        height == before.height &&
        identical(subtitle, before.subtitle) &&
        !tracksChanged) {
      return;
    }

    // One coherent state allocation per changed packet. Every listener sees
    // the complete snapshot, even when Media3 reports several changes at once.
    state = before.copyWith(
      position: position,
      duration: duration,
      buffer: buffer,
      playing: playing,
      buffering: buffering,
      completed: completed,
      width: width,
      height: height,
      subtitle: subtitle,
      tracks: nextTracks,
      track: nextTrack,
    );
    if (position != before.position) positionController.add(position);
    if (duration != before.duration) durationController.add(duration);
    if (buffer != before.buffer) bufferController.add(buffer);
    if (playing != before.playing) playingController.add(playing);
    if (buffering != before.buffering) bufferingController.add(buffering);
    if (completed != before.completed) completedController.add(completed);
    if (width != before.width) widthController.add(width);
    if (height != before.height) heightController.add(height);
    if (!identical(subtitle, before.subtitle)) subtitleController.add(subtitle);
    if (tracksChanged) tracksController.add(nextTracks!);
    if (nextTrack != null && nextTrack != before.track) {
      trackController.add(nextTrack);
    }
  }

  bool _sameTrackRows(List<dynamic> rows) {
    final previous = _lastTrackRows;
    if (previous == null || previous.length != rows.length) return false;
    for (var index = 0; index < previous.length; index++) {
      final row = rows[index];
      if (row is! Map || !mapEquals(previous[index], row)) return false;
    }
    return true;
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    _lastTrackRows = null;
    _unsupportedAudioIds = const {};
    final queue = playable is Playlist
        ? playable
        : Playlist([playable as Media]);
    if (queue.medias.isEmpty) return stop();
    // The widget may already be awaiting the first open. Preserve that future,
    // but never let a previous open's frame or error finish a retry.
    if (_mediaEpoch > 0) _firstFrame = Completer<void>();
    if (_mediaEpoch > 0) frameCaptions.reset();
    _mediaEpoch++;
    _routeFailed = false;
    _routeMetrics = const CinemaTVRouteMetrics();
    _stopped = false;
    _lastTrackRows = null;
    _unsupportedAudioIds = const {};
    _captionChange++;
    final index = queue.index.clamp(0, queue.medias.length - 1);
    final media = queue.medias[index];
    // Capture the mapping per media epoch, so preparing a retry cannot
    // reinterpret still-in-flight packets from the previous stream.
    _windowStart = miniOffset ?? Duration.zero;
    _miniWindow = miniOffset != null;
    _miniBehind = Duration.zero;
    _indexedOriginal = false;
    _windowEnd = _windowStart;
    _filmLength = _miniWindow && (miniDuration ?? Duration.zero) > _windowStart
        ? miniDuration
        : null;
    final nativeStart = _nativeTime(media.start ?? Duration.zero);
    _originalStart = originalPlayback && nativeStart > 0
        ? _windowStart + Duration(milliseconds: nativeStart)
        : null;
    state = state.copyWith(
      playlist: queue,
      tracks: const Tracks(),
      track: const Track(),
      subtitle: const [],
      width: 0,
      height: 0,
      duration: _filmLength ?? Duration.zero,
      buffer: _windowStart,
      completed: false,
      position: miniOffset == null
          ? media.start ?? Duration.zero
          : _windowStart + Duration(milliseconds: nativeStart),
      buffering: true,
      playing: play,
    );
    playlistController.add(queue);
    // The first native packet may already equal this requested seek. Publish
    // it now so delta coalescing cannot leave the page's resume clock at zero.
    positionController.add(state.position);
    if (_miniWindow) durationController.add(state.duration);
    if (miniOffset != null) bufferController.add(state.buffer);
    completedController.add(false);
    bufferingController.add(true);
    playingController.add(play);
    // media_kit normalizes file URIs to absolute paths for mpv. Media3
    // receives a URI, including for local downloads with #, spaces or %.
    final url = media.uri.startsWith('/')
        ? Uri.file(media.uri).toString()
        : media.uri;
    final handle = Uri.parse(url);
    final stream = CinemaPublicStream.consumeAndroid(handle);
    if (handle.host == '127.0.0.1' && handle.port == 0 && stream == null) {
      throw const FormatException('播放信息已过期，请重试');
    }
    final uri = stream?.video.first.url ?? handle;
    await _call('open', {
      if (stream != null) 'biliParts': stream.androidParts,
      'mediaEpoch': _mediaEpoch,
      'originalPlayback': originalPlayback &&
          uri.scheme == 'http' &&
          uri.host == '127.0.0.1',
      if (miniDirect && !_miniWindow) 'indexedMini': true,
      if (miniRemux && _miniWindow) 'miniRemux': true,
      if (miniDirect && !_miniWindow && measuredSlowMini) 'measuredSlowMini': true,
      'url': uri.toString(),
      'mimeType': mediaMimeType,
      'audioLanguage': preferredAudioLanguage,
      'proxy': cinemaTVNativeProxyArguments(uri, httpProxy),
      'headers': media.httpHeaders ?? const <String, String>{},
      'positionMs': miniOffset == null
          ? media.start?.inMilliseconds ?? 0
          : nativeStart,
      'play': play,
    });
  }

  @override
  Future<void> play() => _call('play');
  Future<void> deferBlockedIndex() =>
      _call('deferBlockedIndex', {'mediaEpoch': _mediaEpoch});
  @override
  Future<void> pause() => _call('pause');
  @override
  Future<void> playOrPause() => state.playing ? pause() : play();
  @override
  Future<void> stop() {
    _event({'id': id, 'playing': false, 'buffering': false});
    _stopped = true;
    return _call('stop');
  }

  int _nativeTime(Duration time) =>
      (time - _windowStart).inMilliseconds.clamp(0, 1 << 53);

  @override
  Future<void> seek(Duration duration) {
    _originalStart = null;
    return _call('seek', {'positionMs': _nativeTime(duration)});
  }
  @override
  Future<void> setVolume(double volume) async {
    final value = volume.clamp(0, 100).toDouble();
    state = state.copyWith(volume: value);
    volumeController.add(value);
    await _call('volume', {'value': value / 100});
  }

  @override
  Future<void> setRate(double rate) async {
    final value = rate.clamp(.25, 3).toDouble();
    state = state.copyWith(rate: value);
    rateController.add(value);
    await _call('rate', {'value': value});
  }

  int _captionChange = 0;

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    final change = ++_captionChange;
    // External text is drawn above the SurfaceView. Announce the new track
    // only after the native selector accepts it.
    await _call('track', {
      'type': 'subtitle',
      'track': track.data || track.uri ? 'no' : track.id,
    });
    if (_disposed || change != _captionChange || _stopped) return;
    final selected = state.track.copyWith(subtitle: track);
    state = state.copyWith(track: selected);
    trackController.add(selected);
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) =>
      _call('track', {'type': 'audio', 'track': track.id});
  @override
  Future<void> setVideoTrack(VideoTrack track) =>
      _call('track', {'type': 'video', 'track': track.id});
  @override
  Future<void> setAudioDevice(AudioDevice audioDevice) async {}
  @override
  Future<void> setPitch(double pitch) async {}
  @override
  Future<void> setShuffle(bool shuffle) async {}
  @override
  Future<void> setPlaylistMode(PlaylistMode playlistMode) async {
    state = state.copyWith(playlistMode: playlistMode);
    playlistModeController.add(playlistMode);
  }

  @override
  Future<void> add(Media media) async {
    state = state.copyWith(
      playlist: state.playlist.copyWith(
        medias: [...state.playlist.medias, media],
      ),
    );
    playlistController.add(state.playlist);
  }

  @override
  Future<void> remove(int index) async {
    final media = [...state.playlist.medias];
    if (index < 0 || index >= media.length) return;
    media.removeAt(index);
    state = state.copyWith(playlist: Playlist(media));
    playlistController.add(state.playlist);
  }

  @override
  Future<void> jump(int index) async {
    if (index < 0 || index >= state.playlist.medias.length) return;
    await open(state.playlist.copyWith(index: index));
  }

  @override
  Future<void> next() => jump(state.playlist.index + 1);
  @override
  Future<void> previous() => jump(state.playlist.index - 1);
  @override
  Future<void> move(int from, int to) async {
    final media = [...state.playlist.medias];
    if (from < 0 || from >= media.length || to < 0 || to >= media.length) {
      return;
    }
    media.insert(to, media.removeAt(from));
    state = state.copyWith(playlist: Playlist(media));
    playlistController.add(state.playlist);
  }

  @override
  Future<Uint8List?> screenshot({
    String? format = 'image/jpeg',
    bool includeLibassSubtitles = false,
  }) async {
    await _creation;
    if (_disposed) return null;
    return _channel.invokeMethod<Uint8List>('screenshot', {
      'id': id,
      'format': format ?? 'image/jpeg',
    });
  }

  @override
  Future<Uint8List?> safeScreenshot({
    String? format = 'image/jpeg',
    bool includeLibassSubtitles = false,
  }) async {
    try {
      return await screenshot(format: format);
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await _creation;
    _disposed = true;
    onRouteMetrics = null;
    await _subscription.cancel();
    try {
      await _channel.invokeMethod<void>('dispose', {'id': id});
    } finally {
      frameCaptions.dispose();
      diagnostics.dispose();
      await super.dispose();
    }
  }
}

/// Expensive Android view explicitly selects hybrid composition. A normal
/// AndroidView may use a virtual display and lose HDR/output frame timing.
class CinemaTVNativeVideo extends StatelessWidget {
  const CinemaTVNativeVideo({
    super.key,
    required this.player,
    this.subtitleBottomInset = 0,
    this.subtitleRightInset = 0,
    this.subtitleAppearance = const CinemaSubtitleAppearance(),
  });
  final CinemaTVNativePlayer player;
  final double subtitleBottomInset;
  final double subtitleRightInset;
  final CinemaSubtitleAppearance subtitleAppearance;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      const safe = CinemaSubtitleAppearance.tvSafeBottomFraction;
      final height = bounds.maxHeight;
      final fraction = height > 0 && height.isFinite
          ? (subtitleAppearance.tvBottomInset(
                      height,
                      controlsClearance: subtitleBottomInset,
                    ) /
                    height)
                .clamp(safe, .45)
                .toDouble()
          : safe;
      final textSize = subtitleAppearance.tvTextSizeFraction;
      final width = bounds.maxWidth;
      final right = width > 0 && width.isFinite
          ? (subtitleRightInset / width).clamp(0.0, .9).toDouble()
          : 0.0;
      if (player._captionBottomFraction != fraction ||
          player._captionTextFraction != textSize ||
          player._captionRightFraction != right) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            unawaited(
              player
                  .setSubtitleBottomFraction(
                    fraction,
                    textSizeFraction: textSize,
                    rightInsetFraction: right,
                  )
                  .catchError((Object _) {}),
            );
          }
        });
      }
      return PlatformViewLink(
        viewType: 'naku/tv-video',
        surfaceFactory: (context, controller) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        ),
        onCreatePlatformView: (params) =>
            PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: 'naku/tv-video',
                layoutDirection: TextDirection.ltr,
                creationParams: {'playerId': player.id},
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params.onFocusChanged(true),
              )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..create(),
      );
    },
  );
}

/// Local streams never leave the home network, including cache loopback URLs.
@visibleForTesting
bool cinemaTVNativeBypassesProxy(Uri uri) {
  var host = uri.host.toLowerCase().replaceAll('[', '').replaceAll(']', '');
  if (host.startsWith('::ffff:')) host = host.substring(7);
  if (host.isEmpty ||
      !host.contains('.') && !host.contains(':') ||
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.lan') ||
      host == '::1' ||
      host == '::' ||
      host.startsWith('fc') && host.contains(':') ||
      host.startsWith('fd') && host.contains(':') ||
      RegExp(r'^fe[89ab]', caseSensitive: false).hasMatch(host) &&
          host.contains(':')) {
    return true;
  }
  final bytes = host.split('.').map(int.tryParse).toList();
  if (bytes.length != 4 || bytes.any((v) => v == null || v < 0 || v > 255)) {
    return false;
  }
  final first = bytes[0]!, second = bytes[1]!;
  return first == 0 ||
      first == 10 ||
      first == 127 ||
      first == 169 && second == 254 ||
      first == 172 && second >= 16 && second <= 31 ||
      first == 192 && second == 168 ||
      first == 100 && second >= 64 && second <= 127;
}

@visibleForTesting
Map<String, Object>? cinemaTVNativeProxyArguments(Uri media, Uri? proxy) {
  if (proxy == null || cinemaTVNativeBypassesProxy(media)) return null;
  if (!{'http', 'socks', 'socks5'}.contains(proxy.scheme) ||
      proxy.host.isEmpty ||
      proxy.port <= 0 ||
      proxy.port > 65535 ||
      proxy.userInfo.isNotEmpty ||
      proxy.path.isNotEmpty && proxy.path != '/' ||
      proxy.hasQuery ||
      proxy.hasFragment) {
    throw const FormatException('电视播放器不支持当前代理，请使用无认证的 HTTP 或 SOCKS5 代理');
  }
  return {'scheme': proxy.scheme, 'host': proxy.host, 'port': proxy.port};
}
