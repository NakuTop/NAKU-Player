import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'cinema_video_metadata.dart';

typedef OriginalReadActivity = ({
  int requests,
  int bytes,
  int pending,
  Duration idle,
});

/// Seekable loopback view of one immutable torrent file. Startup and recent
/// playback bytes are reused while uncached ranges retain upstream backpressure.
class CinemaOriginalStreamView {
  CinemaOriginalStreamView._(
    this._origin,
    this._length,
    this._layout,
    this._blocks,
    this._server,
    this.url,
    this._contentType,
  );
  final Uri _origin;
  final int _length;
  final CinemaMkvLayout? _layout;
  final Map<int, Uint8List> _blocks;
  final HttpServer _server;
  final Uri url;
  final String _contentType;
  static const _mediaWindow = 768 << 10;
  static const _mediaBudget = 3 << 20;
  final _mediaReads = <int, _OriginalMediaWindow>{};
  int _mediaBytes = 0;
  final _clients = <HttpClient>{};
  final _indexReads = <({int start, int end}), Future<Uint8List?>?>{};
  bool _closed = false;
  Future<void>? _closing;
  static const _upstreamIdle = Duration(seconds: 6);
  final _playbackReads = Stopwatch()..start();
  int _readRequests = 0;
  int _readBytes = 0;
  int _pendingReads = 0;
  Duration _lastReadProgress = Duration.zero;

  OriginalReadActivity get readActivity => (
    requests: _readRequests,
    bytes: _readBytes,
    pending: _pendingReads,
    idle: _playbackReads.elapsed - _lastReadProgress,
  );

  static final _zeros = Uint8List(64 << 10);

  static Future<CinemaOriginalStreamView> open(
    Uri origin,
    int length,
    CinemaMkvLayout? layout,
    Map<int, Uint8List> media, {
    List<({int start, int end})> indexSpans = const [],
    bool mp4 = false,
    bool deferIndexes = false,
  }) async {
    if (origin.scheme != 'http' || origin.host != '127.0.0.1') {
      throw const FormatException('原画本地地址无效');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final extension = mp4 ? 'mp4' : 'mkv';
    final url = Uri.http(
      '127.0.0.1:${server.port}',
      '/$token/video.$extension',
    );
    final view = CinemaOriginalStreamView._(
      origin,
      length,
      layout,
      {
        if (layout != null) ...{
          0: layout.header,
          layout.start: layout.voidHeader,
        },
        ...media,
      },
      server,
      url,
      mp4 ? 'video/mp4' : 'video/x-matroska',
    );
    server.listen(view._serve);
    // A decoder commonly seeks to Cues while opening or scrubbing. Share the
    // same in-flight bytes without delaying delivery of the first Cluster.
    int budget = 2 << 20;
    for (final span in indexSpans.take(4)) {
      final count = span.end - span.start;
      if (span.start < (layout?.end ?? 0) ||
          span.end > length ||
          count <= 0 ||
          count > budget) {
        continue;
      }
      budget -= count;
      view._indexReads[span] = null;
    }
    if (!deferIndexes) view._startIndexReads();
    return view;
  }

  /// Samples contiguous playback bytes after any retained startup blocks.
  /// The fetch can finish for the decoder even after the measurement expires.
  Future<({int bytes, Duration elapsed})?> warmPlayback({
    required int start,
    required int length,
    required Duration timeout,
  }) async {
    if (_closed ||
        start < (_layout?.end ?? 0) ||
        length <= 0 ||
        start >= _length ||
        timeout <= Duration.zero) {
      return null;
    }
    final end = min<int>(_length, start + min<int>(length, _mediaWindow));
    var position = start;
    while (position < end) {
      final cached = _blocks.entries
          .where(
            (block) =>
                block.key <= position &&
                position < block.key + block.value.length,
          )
          .firstOrNull;
      if (cached == null) break;
      position = min(end, cached.key + cached.value.length);
    }
    if (position == end) return null;
    final uncachedEnd = _nextBoundary(position, end);
    final window =
        _windowAt(position) ?? _beginMediaWindow(position, uncachedEnd);
    if (window == null) return null;
    final tail = min(end, window.end);
    final before = max(position, min(tail, window.loadedEnd));
    final clock = Stopwatch()..start();
    await window.waitUntil(tail).timeout(timeout, onTimeout: () {});
    final bytes = max(0, min(tail, window.loadedEnd) - before);
    if (_closed || bytes == 0) return null;
    _startIndexReads();
    return (bytes: bytes, elapsed: clock.elapsed);
  }

  _OriginalMediaWindow? _windowAt(int start) {
    final hits = _mediaReads.values.where(
      (window) =>
          window.start <= start &&
          start < (window.loading ? window.end : window.loadedEnd),
    );
    final window =
        hits.where((window) => start < window.loadedEnd).firstOrNull ??
        hits.firstOrNull;
    if (window == null) return null;
    _mediaReads.remove(window.start);
    _mediaReads[window.start] = window;
    return window;
  }

  int _nextBoundary(int start, int end) {
    for (final offset in [
      ..._blocks.keys,
      ..._mediaReads.keys,
      for (final span in _indexReads.keys) span.start,
    ]) {
      if (offset > start && offset < end) end = offset;
    }
    return end;
  }

  _OriginalMediaWindow? _reserveMediaWindow(
    int start,
    int end, {
    required bool loading,
  }) {
    if (_closed ||
        end <= start ||
        end - start > _mediaWindow ||
        _mediaReads.containsKey(start)) {
      return null;
    }
    final size = end - start;
    while (_mediaBytes + size > _mediaBudget || _mediaReads.length >= 8) {
      final stale = _mediaReads.values
          .where((window) => !window.loading)
          .firstOrNull;
      if (stale == null) return null;
      _mediaReads.remove(stale.start);
      _mediaBytes -= stale.data.length;
    }
    final window = _OriginalMediaWindow(start, end, loading);
    _mediaReads[start] = window;
    _mediaBytes += size;
    return window;
  }

  _OriginalMediaWindow? _beginMediaWindow(int start, int end) {
    final window = _reserveMediaWindow(start, end, loading: true);
    if (window != null) unawaited(_loadMediaWindow(window));
    return window;
  }

  HttpClient _directClient() => HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = (_) => 'DIRECT';

  Future<HttpClientResponse> _requestRange(
    HttpClient client,
    int start,
    int end,
  ) async {
    final request = await client.getUrl(_origin);
    request.followRedirects = false;
    request.headers.set('Range', 'bytes=$start-${end - 1}');
    final response = await request.close().timeout(
      _upstreamIdle,
      onTimeout: () {
        final timeout = TimeoutException('原画分段响应超时', _upstreamIdle);
        request.abort(timeout);
        throw timeout;
      },
    );
    if (response.statusCode != 206 ||
        response.headers.value('content-range') !=
            'bytes $start-${end - 1}/$_length') {
      throw const HttpException('原画分段响应无效');
    }
    return response;
  }

  void _countRead() {
    _readRequests++;
    if (_pendingReads++ == 0) _lastReadProgress = _playbackReads.elapsed;
  }

  void _countBytes(int count) {
    _readBytes += count;
    _lastReadProgress = _playbackReads.elapsed;
  }

  // The loopback URL identifies one immutable torrent file. A cut in the
  // upstream body can resume without exposing a false EOF to the decoder.
  Stream<List<int>> _readPlaybackRange(
    HttpClient client,
    int start,
    int end,
    bool Function() disconnected,
  ) async* {
    var offset = start;
    var retries = 0;
    while (offset < end && !_closed && !disconnected()) {
      final before = offset;
      try {
        final response = await _requestRange(client, offset, end);
        await for (final chunk in response.timeout(_upstreamIdle)) {
          if (chunk.length > end - offset) {
            throw const FormatException('原画分段响应长度无效');
          }
          offset += chunk.length;
          yield chunk;
        }
      } on TimeoutException {
        if (_closed || disconnected()) return;
        if (retries >= 2) rethrow;
      } on IOException {
        if (_closed || disconnected()) return;
        if (offset == before || retries >= 2) rethrow;
      }
      if (offset == end) return;
      if (retries >= 2) throw const HttpException('原画分段读取不完整');
      retries++;
    }
  }

  Future<void> _loadMediaWindow(_OriginalMediaWindow window) async {
    final client = _directClient();
    _clients.add(client);
    var expired = false;
    final timer = Timer(const Duration(seconds: 10), () {
      expired = true;
      client.close(force: true);
    });
    _countRead();
    try {
      final response = await _requestRange(client, window.start, window.end);
      await for (final chunk in response) {
        if (window.used + chunk.length > window.data.length) break;
        window.append(chunk);
        _countBytes(chunk.length);
      }
    } on StateError {
      if (!_closed && !expired) rethrow;
    } on Exception {
      // Validated bytes already present can still serve a decoder's range.
    } finally {
      window.finish();
      if (window.used == 0 && identical(_mediaReads[window.start], window)) {
        _mediaReads.remove(window.start);
        _mediaBytes -= window.data.length;
      }
      _pendingReads--;
      timer.cancel();
      _clients.remove(client);
      client.close(force: true);
    }
  }

  void _startIndexReads() {
    if (_closed) return;
    for (final span in _indexReads.keys.toList()) {
      _indexReads[span] ??= _readIndex(span.start, span.end);
    }
  }

  Future<Uint8List?> _readIndex(int start, int end) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    _clients.add(client);
    var expired = false;
    final timer = Timer(const Duration(seconds: 10), () {
      expired = true;
      client.close(force: true);
    });
    try {
      final req = await client.getUrl(_origin);
      req.followRedirects = false;
      req.headers.set('Range', 'bytes=$start-${end - 1}');
      final res = await req.close();
      if (res.statusCode != 206 ||
          res.headers.value('Content-Range') !=
              'bytes $start-${end - 1}/$_length') {
        return null;
      }
      final data = Uint8List(end - start);
      int used = 0;
      await for (final chunk in res) {
        if (used + chunk.length > data.length) return null;
        data.setAll(used, chunk);
        used += chunk.length;
      }
      if (used != data.length || _closed) return null;
      return data;
    } on StateError {
      if (!_closed && !expired) rethrow;
      return null;
    } on Exception {
      return null;
    } finally {
      timer.cancel();
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    HttpClient? upstream;
    bool finished = false;
    void disconnect() {
      finished = true;
      upstream?.close(force: true);
    }

    unawaited(
      response.done.then<void>(
        (_) => disconnect(),
        onError: (Object _, StackTrace _) => disconnect(),
      ),
    );
    response.bufferOutput = false;
    try {
      if (request.uri.path != url.path ||
          request.headers.value('host') != url.authority) {
        response.statusCode = 404;
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = 405;
        return;
      }
      final layout = _layout;
      final size = _length + (layout == null ? 0 : layout.end - layout.start);
      final range = request.headers.value('range');
      int start = 0, end = size;
      if (range != null) {
        final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
        start = int.tryParse(m?[1] ?? '') ?? -1;
        final last = int.tryParse(m?[2] ?? '');
        if (m != null && m[1]!.isEmpty && last != null && last > 0) {
          start = max(0, size - last);
        } else if (m != null && m[2]!.isNotEmpty) {
          end = last == null ? 0 : min(size, last >= size ? size : last + 1);
        }
        if (m == null || start < 0 || start >= size || end <= start) {
          response.statusCode = 416;
          response.headers.set('Content-Range', 'bytes */$size');
          return;
        }
        response.statusCode = 206;
        response.headers.set('Content-Range', 'bytes $start-${end - 1}/$size');
      }
      response.headers.set('Accept-Ranges', 'bytes');
      response.headers.set('Content-Type', _contentType);
      response.contentLength = end - start;
      if (request.method == 'HEAD') return;
      final blocks = _blocks.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      int pos = start;
      while (pos < end && !finished) {
        final hit = blocks
            .where((b) => b.key <= pos && pos < b.key + b.value.length)
            .firstOrNull;
        if (hit != null) {
          final n = min(end - pos, hit.value.length - (pos - hit.key));
          response.add(
            Uint8List.sublistView(hit.value, pos - hit.key, pos - hit.key + n),
          );
          pos += n;
          await response.flush();
          continue;
        }
        if (layout != null && pos >= layout.start && pos < layout.end) {
          // Void bytes need no peer traffic even for readers that skip by reading.
          final n = min(_zeros.length, min(end, layout.end) - pos);
          response.add(Uint8List.sublistView(_zeros, 0, n));
          pos += n;
          await response.flush();
          continue;
        }
        final index = _indexReads.entries
            .where((i) => i.key.start <= pos && pos < i.key.end)
            .firstOrNull;
        if (index != null) {
          final span = index.key;
          final bytes = await (_indexReads[span] ??= _readIndex(
            span.start,
            span.end,
          ));
          if (finished || _closed) return;
          if (bytes != null) {
            final offset = pos - index.key.start;
            final count = min(end - pos, bytes.length - offset);
            response.add(Uint8List.sublistView(bytes, offset, offset + count));
            pos += count;
            await response.flush();
            continue;
          }
        }
        final next = min(end, pos < _length ? _length : size);
        int until = next;
        for (final offset in [
          ..._blocks.keys,
          for (final span in _indexReads.keys) span.start,
        ]) {
          if (offset > pos && offset < until) until = offset;
        }
        final original = pos < _length ? pos : layout!.start + pos - _length;
        final last = _nextBoundary(original, original + until - pos);
        final shared =
            _windowAt(original) ??
            (last - original <= _mediaWindow
                ? _beginMediaWindow(original, last)
                : null);
        if (shared != null) {
          final before = pos;
          final limit = min(last, shared.end);
          await response.addStream(
            shared.read(original, limit).map((chunk) {
              pos += chunk.length;
              return chunk;
            }),
          );
          if (pos == before) throw const HttpException('原画分段未收到数据');
          await response.flush();
          continue;
        }

        // Large streaming requests still send each upstream packet directly.
        // Keep a few recent windows for a decoder's repeated reads or seeks.
        final client = upstream ??= _directClient();
        _clients.add(client);
        _countRead();
        try {
          final rsp = _readPlaybackRange(
            client,
            original,
            last,
            () => finished,
          );
          var received = 0;
          _OriginalMediaWindow? recent;
          await for (final chunk in rsp) {
            if (finished || _closed) break;
            var copied = 0;
            while (copied < chunk.length) {
              final offset = original + received + copied;
              recent ??= _reserveMediaWindow(
                offset,
                min(last, offset + _mediaWindow),
                loading: false,
              );
              final window = recent;
              if (window == null) break;
              final count = min(
                chunk.length - copied,
                window.data.length - window.used,
              );
              window.append(chunk, from: copied, count: count);
              copied += count;
              if (window.used == window.data.length ||
                  !identical(_mediaReads[window.start], window)) {
                recent = null;
              }
            }
            received += chunk.length;
            _countBytes(chunk.length);
            response.add(chunk);
            await response.flush();
          }
          if (received != last - original) {
            throw const HttpException('原画分段读取不完整');
          }
          pos += received;
        } finally {
          _pendingReads--;
        }
      }
    } catch (_) {
      try {
        response.statusCode = HttpStatus.badGateway;
        response.contentLength = 0;
      } on StateError {
        // A partial response already on the wire must end as a short read.
      } on HttpException {
        // The decoder may have closed its previous range to seek elsewhere.
      }
    } finally {
      if (upstream != null) {
        _clients.remove(upstream);
        upstream.close(force: true);
      }
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    for (final window in _mediaReads.values) {
      window.finish();
    }
    _mediaReads.clear();
    _mediaBytes = 0;
    for (final c in _clients.toList()) {
      c.close(force: true);
    }
    await _server.close(force: true);
  }
}

// Indexed by original file offset rather than a particular decoder request.
// Chunks become visible while the bounded upstream request is still filling.
class _OriginalMediaWindow {
  _OriginalMediaWindow(this.start, this.end, this.loading)
    : data = Uint8List(end - start);

  final int start, end;
  final Uint8List data;
  bool loading;
  int used = 0;
  Completer<void>? _change;
  int get loadedEnd => start + used;

  void append(List<int> chunk, {int from = 0, int? count}) {
    final length = count ?? chunk.length;
    data.setRange(used, used + length, chunk, from);
    used += length;
    _updated();
  }

  void finish() {
    loading = false;
    _updated();
  }

  void _updated() {
    _change?.complete();
    _change = null;
  }

  Future<void> _changed() => (_change ??= Completer<void>()).future;

  Future<void> waitUntil(int position) async {
    while (loading && loadedEnd < position) {
      await _changed();
    }
  }

  Stream<List<int>> read(int position, int limit) async* {
    while (position < limit) {
      final to = min(limit, loadedEnd);
      if (position < to) {
        yield Uint8List.sublistView(data, position - start, to - start);
        position = to;
      } else if (loading) {
        await _changed();
      } else {
        break;
      }
    }
  }
}
