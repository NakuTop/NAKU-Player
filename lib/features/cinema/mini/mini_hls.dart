import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'mini_output.dart';

/// One authenticated TV session owns one helper and one private directory.
/// The caller checks the TV token before dispatching requests to [serve].
/// [position] is the requested movie time. A copied video can begin at an
/// earlier keyframe, so the EVENT timeline starts at [windowStart].
class MiniHlsSession {
  MiniHlsSession._(
    this._process,
    this._cache,
    this.position,
    this._budget,
    this._standby,
    bool measureStart,
  ) : _firstVideo = measureStart ? Completer<Duration?>() : null;

  final Process _process;
  final Directory _cache;
  final Duration position;
  final Completer<Duration?>? _firstVideo;
  Duration? _windowStart;
  Duration get windowStart => _windowStart ?? position;
  Duration? _inputDuration;
  Duration? get inputDuration => _inputDuration;

  // Before HLS rebases the timeline, FFmpeg reports the copied packet's
  // presentation time relative to -ss. Decode order, the first audio packet
  // and the source container's start time do not identify the video keyframe.
  static final _packet = RegExp(
    r'^\[vost#0:0/copy @ 0x[0-9a-fA-F]+\] muxer <- (?:pts:\S+ pts_time:(\S+) )?',
  );
  static final _frameDuration = RegExp(r' duration_time:(\S+)');

  Duration? _packetStart(String line, RegExpMatch match) {
    final seconds = double.tryParse(match[1] ?? '');
    if (seconds == null || !seconds.isFinite) return null;
    // Audio priming can put the first video frame a few ms after -ss or
    // slightly before movie zero. Bound this by one packet and 50 ms.
    final frame = double.tryParse(_frameDuration.firstMatch(line)?[1] ?? '');
    final tolerance = frame != null && frame.isFinite && frame > 0
        ? frame.clamp(0.0, 0.050)
        : 0.010;
    final start = position.inMilliseconds / 1000 + seconds;
    if (seconds > tolerance || start < -tolerance) return null;
    return start < 0
        ? Duration.zero
        : Duration(milliseconds: (start * 1000).round());
  }

  // This is a private Process pipe, never the user's terminal or a TV input.
  // FFmpeg's '-' command lowers INFO to below the per-packet timestamp logs.
  // Close immediately after this single constant byte, even on short inputs.
  Future<void> _silenceTimestamps() async {
    try {
      _process.stdin.write('-');
      await _process.stdin.close();
    } on IOException {
      // A short input may have already finished.
    } on StateError {
      // The session was cancelled while the first fragment was being built.
    }
  }

  // Read the input demuxer's duration from the same process. Never retain or
  // print diagnostic lines: they can include the private loopback ticket.
  Future<void> _readInputClock() async {
    final header = RegExp(
      r'^  Duration: (\d{2}):([0-5]\d):([0-5]\d)\.(\d{2}), (?:start|bitrate):',
    );
    var input = false;
    var consumed = false;
    var output = false;
    final first = _firstVideo;
    try {
      await for (final line
          in _process.stderr
              // Drain the pipe, skipping all further text decoding once the
              // first timestamp has been read.
              .where((_) => !consumed || first?.isCompleted == false)
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
        if (first != null && !first.isCompleted) {
          if (line.startsWith('Output #0, hls,')) output = true;
          if (output && line.startsWith('[vost#0:0/copy ')) {
            final match = _packet.firstMatch(line);
            if (match != null) {
              unawaited(_silenceTimestamps());
              // A malformed first packet cannot be replaced by a later PTS.
              first.complete(_packetStart(line, match));
            }
          }
        }
        if (consumed) continue;
        if (line.startsWith('Input #0,')) input = true;
        if (line.startsWith('Output #') || line.startsWith('Stream mapping:')) {
          consumed = true;
        }
        if (!input || consumed || !line.startsWith('  Duration: ')) continue;
        consumed = true;
        final match = header.firstMatch(line);
        if (match == null) continue;
        final time = Duration(
          hours: int.parse(match[1]!),
          minutes: int.parse(match[2]!),
          seconds: int.parse(match[3]!),
          milliseconds: int.parse(match[4]!) * 10,
        );
        if (time > position && time <= const Duration(days: 1)) {
          _inputDuration = time;
        }
      }
    } on IOException {
      // Cancelling a startup race can close the pipe while we are draining it.
    } finally {
      if (first != null && !first.isCompleted) first.complete(null);
    }
  }

  final int _budget;
  final bool _standby;
  final _sizes = Queue<int>();
  static final _segment = RegExp(r'^seg-([0-9]{6})\.m4s$');
  static final _range = RegExp(r'^bytes=(\d*)-(\d*)$');
  int _bytes = 0;
  int _first = 0;
  int _next = 0;
  int _requested = -1;
  bool _paused = false;
  bool _finished = false;
  bool _failed = false;
  Timer? _timer;
  Future<void>? _closing;
  (int, DateTime, int)? _playlistVersion;
  List<int>? _playlistBytes;

  static Future<MiniHlsSession> start({
    required Uri origin,
    required Directory directory,
    required String mode,
    MiniEncodePlan plan = const MiniEncodePlan(),
    Duration position = Duration.zero,
    String? executable,
    bool standby = false,
    bool Function()? isCancelled,
    Duration startupTimeout = const Duration(seconds: 24),
    bool Function()? seekProgressing,
    Duration? seekBudget,
    Duration? coverThrough,
    int cacheBytes = 2 * 1024 * 1024 * 1024,
  }) async {
    if (origin.scheme != 'http' ||
        origin.host != '127.0.0.1' ||
        origin.userInfo.isNotEmpty ||
        !origin.hasPort ||
        origin.port < 1 ||
        origin.port > 65535 ||
        origin.hasFragment) {
      throw ArgumentError('原画输入必须来自本机服务');
    }
    if (!const {'remux', 'hevc', 'hd'}.contains(mode) ||
        position.isNegative ||
        startupTimeout <= Duration.zero ||
        cacheBytes < 1) {
      throw ArgumentError('无效的分片参数');
    }
    if (isCancelled?.call() ?? false) throw StateError('已取消');
    // A seek may repeatedly stall on one particular cue. Try the same
    // file once from an earlier keyframe, then publish only a window that
    // reaches the original target. The TV skips the pre-roll via offset.
    final watch = Stopwatch()..start();
    const lead = Duration(seconds: 10);
    final recover =
        !standby &&
        position >= lead &&
        seekBudget != null &&
        seekBudget > startupTimeout &&
        (mode == 'hevc' || mode == 'remux');
    final helper =
        executable ??
        File(
          Platform.resolvedExecutable,
        ).parent.parent.uri.resolve('Helpers/ffmpeg').toFilePath();
    await directory.create(recursive: true);
    final cache = await directory.createTemp('mini-hls-');
    late final Process process;
    try {
      process = await Process.start(
        helper,
        _arguments(origin, mode, position, standby, plan),
        workingDirectory: cache.path,
        includeParentEnvironment: false,
      );
    } on ProcessException {
      await cache.delete(recursive: true);
      // ProcessException includes every argument, including the origin ticket.
      throw const FileSystemException('无法启动分片组件');
    }
    final session = MiniHlsSession._(
      process,
      cache,
      position,
      cacheBytes,
      standby,
      mode == 'remux' && position > Duration.zero,
    );
    unawaited(process.stdout.drain<void>());
    unawaited(session._readInputClock());
    unawaited(
      process.exitCode.then((code) {
        session._failed = code != 0;
        session._finished = true;
      }),
    );
    try {
      await session._waitForFirstSegment(
        startupTimeout,
        isCancelled,
        coverThrough ?? position,
        position > Duration.zero && !standby
            ? () =>
                  (!recover ||
                      watch.elapsed <
                          startupTimeout + const Duration(seconds: 2)) &&
                  (seekProgressing?.call() ?? false)
            : null,
      );
      session._schedule();
      return session;
    } on TimeoutException {
      await session.close();
      if (!recover || (isCancelled?.call() ?? false)) rethrow;
      final remaining = seekBudget - watch.elapsed;
      if (remaining < const Duration(seconds: 6)) rethrow;
      return start(
        origin: origin,
        directory: directory,
        mode: mode,
        plan: plan,
        position: position - lead,
        executable: helper,
        isCancelled: isCancelled,
        startupTimeout: remaining,
        cacheBytes: cacheBytes,
        coverThrough: position,
      );
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  static List<String> _arguments(
    Uri origin,
    String mode,
    Duration position,
    bool standby,
    MiniEncodePlan plan,
  ) => [
    '-hide_banner',
    if (mode == 'remux' && position > Duration.zero) '-stdin' else '-nostdin',
    '-loglevel',
    'info',
    if (mode == 'remux' && position > Duration.zero) '-debug_ts',
    '-nostats',
    '-y',
    '-protocol_whitelist',
    'http,tcp',
    '-format_whitelist',
    'matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,mpegts',
    '-rw_timeout',
    '16000000',
    '-analyzeduration',
    '2500000',
    '-probesize',
    '4194304',
    '-readrate',
    '1.6',
    '-readrate_initial_burst',
    // A standby shares the direct stream's input. Don't consume a 24-second
    // burst on a speculative remux which may never reach the decoder.
    standby ? '7' : '24',
    if (mode != 'remux') ...['-hwaccel', 'auto'],
    if (position > Duration.zero) ...[
      '-ss',
      (position.inMilliseconds / 1000).toStringAsFixed(3),
    ],
    '-i',
    origin.toString(),
    '-map',
    '0:v:0',
    '-map',
    '0:a:${plan.audio}?',
    '-sn',
    '-dn',
    '-map_metadata',
    '-1',
    '-map_chapters',
    '-1',
    if (mode == 'remux') ...[
      '-c:v',
      'copy',
    ] else ...[
      ...plan.filters(mode),
      if (mode == 'hd') ...[
        '-c:v',
        'h264_videotoolbox',
        '-b:v',
        '6M',
      ] else ...[
        '-c:v',
        'hevc_videotoolbox',
        '-tag:v',
        'hvc1',
        '-b:v',
        '16M',
      ],
      '-pix_fmt',
      plan.tenBit ? 'p010le' : 'nv12',
      if (plan.tenBit) ...['-profile:v', 'main10'],
      '-allow_sw',
      '0',
      '-realtime',
      '1',
      '-g',
      '${plan.gop}',
    ],
    '-c:a',
    if (plan.copyAudio)
      'copy'
    else ...[
      'aac',
      '-b:a',
      plan.channels == 6 ? '384k' : '192k',
      '-ac',
      '${plan.channels}',
      '-ar',
      '48000',
    ],
    '-f',
    'hls',
    '-hls_time',
    '2',
    '-hls_playlist_type',
    'event',
    '-hls_list_size',
    '0',
    '-hls_segment_type',
    'fmp4',
    '-hls_fmp4_init_filename',
    'init.mp4',
    '-hls_flags',
    'temp_file+independent_segments',
    '-hls_segment_filename',
    'seg-%06d.m4s',
    'index.m3u8',
  ];

  File _file(String name) => File.fromUri(_cache.uri.resolve(name));
  File _part(int index) => _file('seg-${index.toString().padLeft(6, '0')}.m4s');

  Future<void> _waitForFirstSegment(
    Duration timeout,
    bool Function()? isCancelled,
    Duration target,
    bool Function()? seekProgressing,
  ) async {
    final elapsed = Stopwatch()..start();
    // A high-bitrate keyframe may still be arriving at the normal limit.
    // Do not restart a live range mid-read. No grace for stalled reads,
    // speculative jobs or zero-position starts. Keep a hard upper bound.
    final hardStop = timeout + const Duration(seconds: 15);
    while (elapsed.elapsed < timeout ||
        (elapsed.elapsed < hardStop && (seekProgressing?.call() ?? false))) {
      if (isCancelled?.call() ?? false) throw StateError('已取消');
      final finished = _finished;
      final playlist = _file('index.m3u8');
      final manifest = !_failed && await playlist.exists()
          ? await playlist.readAsString()
          : '';
      if (manifest.contains('seg-000000.m4s') &&
          await _file('init.mp4').length() > 0 &&
          await _part(0).length() > 0) {
        final first = _firstVideo;
        if (first == null && target <= position) return;
        // A completed segment already passed the muxer. Allow pending pipe
        // events to arrive, and reject an unknown clock as an output failure.
        _windowStart ??= first == null
            ? position
            : await first.future.timeout(
                const Duration(milliseconds: 300),
                onTimeout: () => null,
              );
        if (_windowStart == null) {
          throw const FormatException('无法确认转封装起点');
        }
        // Media3 clamps a seek to the currently advertised EVENT window.
        // Publish the lease only once the target is inside that window.
        final skip = target - windowStart;
        if (skip <= Duration.zero) return;
        var available = 0.0;
        for (final line in const LineSplitter().convert(manifest)) {
          if (!line.startsWith('#EXTINF:')) continue;
          final seconds = double.tryParse(line.substring(8).split(',').first);
          if (seconds == null || !seconds.isFinite || seconds <= 0) {
            throw const FormatException('无效分片时长');
          }
          available += seconds;
        }
        if (available * 1000 > skip.inMilliseconds) return;
        if (manifest.contains('#EXT-X-ENDLIST')) {
          throw const FormatException('转封装未覆盖目标位置');
        }
      }
      if (finished) throw const FormatException('视频未能生成首个可用分片');
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    throw TimeoutException('生成首个分片超时', timeout);
  }

  // Atomic segment renames let us count only complete fragments. Stop the
  // encoder when the client pauses, even while the playlist is being polled.
  void _schedule() {
    if (_closing != null || _timer != null) return;
    _timer = Timer(const Duration(milliseconds: 250), () async {
      final finished = _finished;
      try {
        while (_closing == null) {
          final stat = await _part(_next).stat();
          if (stat.type != FileSystemEntityType.file) break;
          _sizes.addLast(stat.size);
          _bytes += stat.size;
          _next++;
        }
        if (_closing != null) return;
        // Keep standby work small. Refill an actively consumed stream faster
        // than real time so a short upstream stall doesn't drain every client.
        final high = _standby && _requested < 0
            ? 3
            : _requested < 1
            ? 8
            : 14;
        if (!_finished && !_paused && _next - _requested > high) {
          _paused = _process.kill(ProcessSignal.sigstop);
        }
        while (_bytes > _budget &&
            _first < _requested - 1 &&
            _closing == null) {
          await _part(_first).delete();
          _bytes -= _sizes.removeFirst();
          _first++;
        }
      } on FileSystemException {
        if (_closing == null) await close();
      } finally {
        _timer = null;
        // A paused encoder and a completed input cannot produce new files.
        // If protected segments occupy the budget, wait for the next GET
        // to advance the eviction window rather than polling indefinitely.
        if ((!finished && !_paused) ||
            (_bytes > _budget && _first < _requested - 1)) {
          _schedule();
        }
      }
    });
  }

  Future<List<int>> _playlist(File file) async {
    // The helper atomically replaces its EVENT list. Players poll the
    // same manifest repeatedly, especially while paused. Cache just the last
    // validated rewrite and also invalidate when segment eviction moves.
    final stat = await file.stat();
    final cached = _playlistBytes;
    if (cached != null &&
        _playlistVersion == (stat.size, stat.modified, _first)) {
      return cached;
    }
    final manifest = await file.readAsString();
    final out = StringBuffer();
    for (final line in const LineSplitter().convert(manifest)) {
      if (line.isNotEmpty && !line.startsWith('#')) {
        final match = _segment.firstMatch(line);
        if (match == null) throw const FormatException('无效分片');
        // Preserve the time origin and duration of reclaimed fragments.
        if (int.parse(match[1]!) < _first) out.writeln('#EXT-X-GAP');
      } else if (line.contains('URI=') && line != '#EXT-X-MAP:URI="init.mp4"') {
        throw const FormatException('无效分片引用');
      }
      out.writeln(line);
      if (line == '#EXTM3U') {
        out.writeln('#EXT-X-START:TIME-OFFSET=0.0,PRECISE=YES');
      }
    }
    final bytes = utf8.encode(out.toString());
    _playlistVersion = (stat.size, stat.modified, _first);
    return _playlistBytes = bytes;
  }

  Future<void> serve(HttpRequest request, String name) async {
    final response = request.response;
    try {
      final match = _segment.firstMatch(name);
      final index = match == null ? null : int.parse(match[1]!);
      final playlist = name == 'index.m3u8';
      if (_closing != null || (index != null && index < _first)) {
        response.statusCode = HttpStatus.gone;
        return;
      }
      if (!playlist && name != 'init.mp4' && index == null) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
        response.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      final file = _file(name);
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      response.headers.set(HttpHeaders.cacheControlHeader, 'private, no-store');
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        playlist ? 'application/vnd.apple.mpegurl' : 'video/mp4',
      );
      if (playlist) {
        // Fail stalled playlists explicitly so the TV can retry a different
        // decoding path instead of polling the final fragment indefinitely.
        if (_failed) {
          response.statusCode = HttpStatus.badGateway;
          return;
        }
        final data = await _playlist(file);
        response.contentLength = data.length;
        if (request.method == 'GET') response.add(data);
        return;
      }

      final length = await file.length();
      var start = 0;
      var end = length - 1;
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      final ranges = request.headers[HttpHeaders.rangeHeader];
      if (ranges != null) {
        final range = ranges.length == 1
            ? _range.firstMatch(ranges.single)
            : null;
        if (range != null) {
          if (range[1]!.isEmpty) {
            final suffix = int.tryParse(range[2]!) ?? 0;
            start = (length - suffix).clamp(0, length);
          } else {
            start = int.tryParse(range[1]!) ?? -1;
            if (range[2]!.isNotEmpty) {
              end = (int.tryParse(range[2]!) ?? -1).clamp(-1, end);
            }
          }
        }
        if (range == null || start < 0 || start > end) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes */$length',
          );
          return;
        }
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$length',
        );
      }
      response.contentLength = end - start + 1;
      if (request.method == 'HEAD') return;
      if (index != null && index > _requested) {
        // Reading the playlist is only a probe. The first actual segment
        // GET promotes a standby, even if the player starts with segment 0.
        final startingPlayback =
            (_standby && _requested < 0) || (_requested < 1 && index >= 1);
        _requested = index;
        final low = startingPlayback ? 14 : (_requested < 1 ? 5 : 9);
        if (_paused && _next - _requested <= low) {
          _process.kill(ProcessSignal.sigcont);
          _paused = false;
        }
        if ((!_finished && !_paused) || _bytes > _budget) _schedule();
      }
      await response.addStream(file.openRead(start, end + 1));
    } on FormatException {
      response.statusCode = HttpStatus.badGateway;
    } on IOException {
      // A cancelled seek can close the TV socket in the middle of a segment.
    } finally {
      try {
        await response.close();
      } on IOException {
        // Nothing remains to write after a cancelled GET.
      }
    }
  }

  Future<void> close() => _closing ??= _dispose();

  Future<void> _dispose() async {
    _timer?.cancel();
    _playlistBytes = null;
    if (!_finished) {
      if (_paused) _process.kill(ProcessSignal.sigcont);
      _process.kill(ProcessSignal.sigterm);
      await _process.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          _process.kill(ProcessSignal.sigkill);
          return _process.exitCode;
        },
      );
    }
    if (await _cache.exists()) await _cache.delete(recursive: true);
  }
}
