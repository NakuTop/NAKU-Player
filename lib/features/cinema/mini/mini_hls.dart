import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

/// One authenticated TV session owns one helper and one private directory.
/// The caller checks the TV token before dispatching requests to [serve].
/// The EVENT timeline starts at [position]. Reopen at the requested movie
/// position to seek outside the generated window (remux seeks to a keyframe).
class MiniHlsSession {
  MiniHlsSession._(this._process, this._cache, this.position, this._budget);

  final Process _process;
  final Directory _cache;
  final Duration position;
  Duration? _inputDuration;
  Duration? get inputDuration => _inputDuration;

  // Read the input demuxer's duration from the same process. Never retain or
  // print diagnostic lines: they can include the private loopback ticket.
  Future<void> _readInputClock() async {
    final header = RegExp(
      r'^  Duration: (\d{2}):([0-5]\d):([0-5]\d)\.(\d{2}), (?:start|bitrate):',
    );
    var input = false;
    var consumed = false;
    try {
      await for (final line
          in _process.stderr
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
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
    }
  }

  final int _budget;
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

  static Future<MiniHlsSession> start({
    required Uri origin,
    required Directory directory,
    required String mode,
    Duration position = Duration.zero,
    String? executable,
    bool Function()? isCancelled,
    Duration startupTimeout = const Duration(seconds: 24),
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
        _arguments(origin, mode, position),
        workingDirectory: cache.path,
        includeParentEnvironment: false,
      );
    } on ProcessException {
      await cache.delete(recursive: true);
      // ProcessException includes every argument, including the origin ticket.
      throw const FileSystemException('无法启动分片组件');
    }
    final session = MiniHlsSession._(process, cache, position, cacheBytes);
    unawaited(process.stdout.drain<void>());
    unawaited(session._readInputClock());
    unawaited(
      process.exitCode.then((code) {
        session._failed = code != 0;
        session._finished = true;
      }),
    );
    try {
      await session._waitForFirstSegment(startupTimeout, isCancelled);
      session._schedule();
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  static List<String> _arguments(
    Uri origin,
    String mode,
    Duration position,
  ) => [
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'info',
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
    '24',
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
    '0:a:0?',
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
      if (mode == 'hd') ...[
        '-vf',
        'scale=w=min(1920\\,iw):h=min(1080\\,ih):force_original_aspect_ratio=decrease:force_divisible_by=2',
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
      'nv12',
      '-allow_sw',
      '0',
      '-realtime',
      '1',
      '-g',
      '48',
    ],
    '-c:a',
    'aac',
    '-b:a',
    '192k',
    '-ac',
    '2',
    '-ar',
    '48000',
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
  ) async {
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsed < timeout) {
      if (isCancelled?.call() ?? false) throw StateError('已取消');
      final finished = _finished;
      final playlist = _file('index.m3u8');
      if (!_failed &&
          await playlist.exists() &&
          (await playlist.readAsString()).contains('seg-000000.m4s') &&
          await _file('init.mp4').length() > 0 &&
          await _part(0).length() > 0) {
        return;
      }
      if (finished) throw const FormatException('视频未能生成首个可用分片');
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    throw TimeoutException('生成首个分片超时', timeout);
  }

  // Atomic segment renames let us count only complete fragments. Stop the
  // encoder when the client pauses, even while the playlist is being polled.
  void _schedule() {
    if (_closing != null) return;
    _timer = Timer(const Duration(milliseconds: 250), () async {
      try {
        final finished = _finished;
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
        final high = _requested < 1 ? 8 : 14;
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
        if (!finished || _bytes > _budget) _schedule();
      } on FileSystemException {
        if (_closing == null) await close();
      }
    });
  }

  Future<List<int>> _playlist(File file) async {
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
    return utf8.encode(out.toString());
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
        final startingPlayback = _requested < 1 && index >= 1;
        _requested = index;
        final low = startingPlayback ? 14 : (_requested < 1 ? 5 : 9);
        if (_paused && _next - _requested <= low) {
          _process.kill(ProcessSignal.sigcont);
          _paused = false;
        }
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
