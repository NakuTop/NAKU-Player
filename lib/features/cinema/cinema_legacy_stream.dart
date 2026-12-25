import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// An on-demand, loopback-only VOD bridge for legacy video codecs missing in
/// the bundled decoder. No remote URL or cloud ticket enters the transcoder.
class CinemaLegacyStream {
  CinemaLegacyStream._(
    this._input,
    this._duration,
    this._executable,
    this._cache,
    this._server,
    this.url,
  );

  static const _seconds = 6;
  static const _step = _seconds * Duration.microsecondsPerSecond;
  final Uri _input;
  final Duration _duration;
  final String _executable;
  final Directory _cache;
  final HttpServer _server;
  final Uri url;
  late final int _count = (_duration.inMicroseconds + _step - 1) ~/ _step;
  late final String _manifest = _playlist();
  Future<void> _serial = Future.value();
  Process? _process;
  int _start = 0, _next = 0, _demand = 0, _generation = 0;
  bool _paused = false;
  Timer? _watch;
  Future<void>? _closing;

  // The local optional converter is not present on all installations.
  static String get bundledHelper => File(
    Platform.resolvedExecutable,
  ).parent.parent.uri.resolve('Helpers/ffmpeg').toFilePath();

  static Future<CinemaLegacyStream> open(
    Uri input,
    Duration duration, {
    String? executable,
  }) async {
    if (!Platform.isMacOS ||
        input.scheme != 'http' ||
        input.host != '127.0.0.1' ||
        !input.hasPort ||
        input.port <= 0 ||
        input.port > 65535 ||
        input.userInfo.isNotEmpty ||
        input.hasQuery ||
        input.hasFragment ||
        !RegExp(
          r'^/[A-Za-z0-9_-]{20,64}/video\.(?:rmvb|avi)$',
        ).hasMatch(input.path) ||
        duration <= Duration.zero ||
        duration > const Duration(hours: 24)) {
      throw const FormatException('旧版视频或时间轴无效');
    }
    final helper = executable ?? bundledHelper;
    if (!helper.startsWith('/') || !await File(helper).exists()) {
      throw const FileSystemException('缺少兼容播放组件');
    }
    final cache = await Directory.systemTemp.createTemp('naku-legacy-');
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final random = Random.secure();
      final key = base64Url.encode(
        List.generate(24, (_) => random.nextInt(256)),
      );
      final url = Uri.http('127.0.0.1:${server.port}', '/$key/index.m3u8');
      final session = CinemaLegacyStream._(
        input,
        duration,
        helper,
        cache,
        server,
        url,
      );
      server.listen(session._serve, onError: (Object _) {});
      return session;
    } catch (_) {
      await cache.delete(recursive: true);
      rethrow;
    }
  }

  String _playlist() {
    final out = StringBuffer()
      ..writeln('#EXTM3U')
      ..writeln('#EXT-X-VERSION:3')
      ..writeln('#EXT-X-TARGETDURATION:$_seconds')
      ..writeln('#EXT-X-PLAYLIST-TYPE:VOD')
      ..writeln('#EXT-X-INDEPENDENT-SEGMENTS')
      ..writeln('#EXT-X-MEDIA-SEQUENCE:0');
    for (var i = 0; i < _count; i++) {
      final micros = min(_step, _duration.inMicroseconds - i * _step);
      out.writeln('#EXTINF:${(micros / 1000000).toStringAsFixed(6)},');
      out.writeln('$i.ts');
    }
    return (out..writeln('#EXT-X-ENDLIST')).toString();
  }

  File _file(int index) => File('${_cache.path}/$index.ts');

  Future<void> _stopEncoder() async {
    _watch?.cancel();
    final child = _process;
    _process = null;
    if (child == null) return;
    _paused = false;
    // The private encoder commits by rename. A graceful FFmpeg shutdown
    // publishes a partial last segment under its complete name. On a seek
    // that would poison later rewinds, so discard the in-progress .tmp.
    child.kill(ProcessSignal.sigkill);
    await child.exitCode;
  }

  // All seeks share one encoder. A short rewind can reuse completed segments.
  // Far seeks abandon only the uncommitted fragment, never a served file.
  Future<int> _prepare(int index) {
    final pending = _serial.then((_) async {
      if (_closing != null) throw StateError('已关闭');
      _demand = index;
      if (_file(index).existsSync() ||
          _process != null &&
              index >= _start &&
              index >= _next &&
              index <= _next + 1) {
        _tick();
        return _generation;
      }
      _generation++;
      await _stopEncoder();
      if (_closing != null) throw StateError('已关闭');
      _start = _next = index;
      final offset = index * _seconds;
      final args = <String>[
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        '-nostats',
        '-y',
        '-protocol_whitelist',
        'http,tcp',
        '-format_whitelist',
        'rm,avi',
        '-rw_timeout',
        '12000000',
        '-probesize',
        '2097152',
        '-analyzeduration',
        '1800000',
        '-readrate',
        '2',
        '-readrate_initial_burst',
        '18',
        if (offset > 0) ...['-ss', '$offset'],
        '-i',
        _input.toString(),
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
        '-vf',
        r'scale=w=min(1920\,iw):h=min(1080\,ih):force_original_aspect_ratio=decrease:force_divisible_by=2',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-threads:v',
        '3',
        '-pix_fmt',
        'yuv420p',
        '-crf',
        '19',
        '-maxrate',
        '6M',
        '-bufsize',
        '8M',
        '-sc_threshold',
        '0',
        '-force_key_frames',
        'expr:gte(t,n_forced)',
        '-c:a',
        'aac',
        '-b:a',
        '160k',
        '-ac',
        '2',
        '-ar',
        '48000',
        '-output_ts_offset',
        '$offset',
        '-f',
        'hls',
        '-hls_time',
        '$_seconds',
        '-start_number',
        '$index',
        '-hls_list_size',
        '3',
        '-hls_segment_type',
        'mpegts',
        '-hls_flags',
        'temp_file+independent_segments',
        '-hls_segment_filename',
        '%d.ts',
        'internal.m3u8',
      ];
      late final Process child;
      try {
        child = await Process.start(
          _executable,
          args,
          includeParentEnvironment: false,
          workingDirectory: _cache.path,
        );
      } on ProcessException {
        throw const FileSystemException('兼容播放组件启动失败');
      }
      _process = child;
      unawaited(child.stdout.drain<void>());
      unawaited(child.stderr.drain<void>());
      unawaited(
        child.exitCode.then((_) {
          if (identical(_process, child)) {
            _process = null;
            _watch?.cancel();
            _tick();
          }
        }),
      );
      _watch = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _tick(),
      );
      _tick();
      return _generation;
    });
    _serial = pending.then<void>((_) {}, onError: (Object _) {});
    return pending;
  }

  void _tick() {
    if (_closing != null) return;
    try {
      while (_next < _count && _file(_next).existsSync()) {
        _next++;
      }
      final child = _process;
      if (child != null) {
        if (!_paused && _next - _demand >= 5) {
          _paused = child.kill(ProcessSignal.sigstop);
        } else if (_paused && _next - _demand <= 2) {
          child.kill(ProcessSignal.sigcont);
          _paused = false;
        }
      }
      // The directory is private and contains only files from this session.
      for (final file
          in _cache.listSync(followLinks: false).whereType<File>()) {
        final match = RegExp(
          r'^(\d+)\.ts$',
        ).firstMatch(file.uri.pathSegments.last);
        if (match == null) continue;
        final index = int.parse(match[1]!);
        if (index < _demand - 3 || index > _demand + 6) {
          file.deleteSync();
        }
      }
    } on FileSystemException {
      // A seek / final rename raced this pass. Recheck on the next tick.
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.pathSegments;
      if (_closing != null ||
          request.headers.host != '127.0.0.1' ||
          request.headers.port != _server.port ||
          !const {'GET', 'HEAD'}.contains(request.method) ||
          request.uri.hasQuery ||
          path.length != 2 ||
          path.first != url.pathSegments.first) {
        response.statusCode = 404;
        return;
      }
      response.headers.set('Cache-Control', 'no-store');
      if (path.last == 'index.m3u8') {
        final bytes = utf8.encode(_manifest);
        response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
        response.contentLength = bytes.length;
        if (request.method != 'HEAD') response.add(bytes);
        return;
      }
      final match = RegExp(r'^(0|[1-9]\d{0,4})\.ts$').firstMatch(path.last);
      final index = match == null ? -1 : int.parse(match[1]!);
      if (index < 0 || index >= _count) {
        response.statusCode = 404;
        return;
      }
      final generation = await _prepare(index);
      final file = _file(index);
      final watch = Stopwatch()..start();
      while (_closing == null &&
          generation == _generation &&
          !file.existsSync() &&
          _process != null &&
          watch.elapsed < const Duration(seconds: 18)) {
        await Future<void>.delayed(const Duration(milliseconds: 45));
      }
      if (_closing != null || generation != _generation || !file.existsSync()) {
        response.statusCode = 503;
        return;
      }
      final length = await file.length();
      var start = 0, end = length - 1;
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) {
        final m = RegExp(r'^bytes=(\d{1,12})-(\d{0,12})$').firstMatch(range);
        start = int.tryParse(m?[1] ?? '') ?? -1;
        end = min(end, int.tryParse(m?[2] ?? '') ?? end);
        if (start < 0 || start > end) {
          response.statusCode = 416;
          response.headers.set('Content-Range', 'bytes */$length');
          return;
        }
        response.statusCode = 206;
        response.headers.set('Content-Range', 'bytes $start-$end/$length');
      }
      response.headers.set('Content-Type', 'video/mp2t');
      response.headers.set('Accept-Ranges', 'bytes');
      response.contentLength = end - start + 1;
      if (request.method != 'HEAD') {
        await response.addStream(file.openRead(start, end + 1));
      }
    } catch (_) {
      try {
        response.statusCode = 503;
      } catch (_) {}
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> close() => _closing ??= _dispose();

  Future<void> _dispose() async {
    await _server.close(force: true);
    await _serial;
    await _stopEncoder();
    if (await _cache.exists()) await _cache.delete(recursive: true);
  }
}
