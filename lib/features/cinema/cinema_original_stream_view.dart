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

/// Seekable loopback view of one immutable file. Only the startup blocks are
/// held in memory. Reads outside them go to the original engine by byte range.
class CinemaOriginalStreamView {
  CinemaOriginalStreamView._(
    this._origin,
    this._length,
    this._layout,
    this._blocks,
    this._server,
    this.url,
  );
  final Uri _origin;
  final int _length;
  final CinemaMkvLayout? _layout;
  final Map<int, Uint8List> _blocks;
  final HttpServer _server;
  final Uri url;
  final _clients = <HttpClient>{};
  final _indexReads = <({int start, int end}), Future<Uint8List?>>{};
  bool _closed = false;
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
  }) async {
    if (origin.scheme != 'http' || origin.host != '127.0.0.1') {
      throw const FormatException('原画本地地址无效');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final url = Uri.parse('http://127.0.0.1:${server.port}/$token/video.mkv');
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
      view._indexReads[span] = view._readIndex(span.start, span.end);
    }
    return view;
  }

  Future<Uint8List?> _readIndex(int start, int end) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    _clients.add(client);
    final timer = Timer(
      const Duration(seconds: 10),
      () => client.close(force: true),
    );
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
      response.headers.set('Content-Type', 'video/x-matroska');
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
          final bytes = await index.value;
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
        var next = blocks.where((b) => b.key > pos).firstOrNull?.key ?? end;
        for (final span in _indexReads.keys) {
          if (span.start > pos && span.start < next) next = span.start;
        }
        final until = min(end, min(next, pos < _length ? _length : size));
        final original = pos < _length ? pos : layout!.start + pos - _length;
        final client = upstream ??= (HttpClient()
          ..autoUncompress = false
          ..connectionTimeout = const Duration(seconds: 5)
          ..findProxy = (_) => 'DIRECT');
        _clients.add(client);
        final req = await client.getUrl(_origin);
        req.followRedirects = false;
        req.headers.set(
          'Range',
          'bytes=$original-${original + until - pos - 1}',
        );
        _readRequests++;
        if (_pendingReads++ == 0) {
          _lastReadProgress = _playbackReads.elapsed;
        }
        try {
          final rsp = await req.close();
          if (rsp.statusCode != 206 ||
              rsp.headers.value('content-range') !=
                  'bytes $original-${original + until - pos - 1}/$_length') {
            throw const HttpException('原画分段响应无效');
          }
          await response.addStream(
            rsp.map((chunk) {
              _readBytes += chunk.length;
              _lastReadProgress = _playbackReads.elapsed;
              return chunk;
            }),
          );
        } finally {
          _pendingReads--;
        }
        pos = until;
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

  Future<void> close() async {
    _closed = true;
    for (final c in _clients) {
      c.close(force: true);
    }
    await _server.close(force: true);
  }
}
