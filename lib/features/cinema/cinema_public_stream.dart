import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'cinema_models.dart';

typedef _Json = Map<String, dynamic>;
typedef CinemaPublicSegment = ({Uri url, int milliseconds});
const _invalid = FormatException('B站暂无完整可播放的视频');
final _cdn = RegExp(r'^(?:[a-z0-9-]+\.)+bilivideo\.com$');

DateTime? _expires(Uri uri) {
  final raw = uri.queryParameters['deadline'];
  if (raw == null) return null;
  final seconds = int.tryParse(raw);
  if (seconds == null || seconds < 1 || seconds > 9999999999) {
    throw _invalid;
  }
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
}

Uri? _mediaUrl(_Json row, DateTime now) {
  final candidate = row['url'] ?? row['baseUrl'] ?? row['base_url'];
  final alternate = row['backup_url'] ?? row['backupUrl'];
  for (final raw in [candidate, if (alternate is List) ...alternate.take(3)]) {
    if (raw is! String ||
        raw.length > 8192 ||
        raw.contains(RegExp(r'[\x00-\x20\\]'))) {
      continue;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.hasFragment ||
        uri.path.isEmpty ||
        !_cdn.hasMatch(uri.host)) {
      continue;
    }
    DateTime? until;
    try {
      until = _expires(uri);
    } on FormatException {
      continue;
    }
    if (until == null || until.isAfter(now.add(const Duration(seconds: 30)))) {
      return uri;
    }
  }
  return null;
}

List<_Json> _records(Object? value) {
  if (value is! List ||
      value.isEmpty ||
      value.length > 32 ||
      !value.every((e) => e is _Json)) {
    throw _invalid;
  }
  return List<_Json>.of(value.cast<_Json>());
}

/// Only public HTTPS files returned for the selected page. The player reads
/// the bytes itself. Nothing from this object belongs in an episode or history.
class CinemaPublicStream {
  // An opaque handle is passed through media_kit, never an EDL or a CDN
  // signature in the catalogue. Media3 needs the two tracks separately.
  static final _plans = <String, CinemaPublicStream>{};
  static CinemaPublicStream? consumeAndroid(Uri handle) => _plans.remove(handle.toString());
  Uri stageAndroid() {
    final random = Random.secure();
    final key = base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
    final handle = Uri.http('127.0.0.1:0', '/bili/$key');
    if (_plans.length >= 8) _plans.remove(_plans.keys.first);
    _plans[handle.toString()] = this;
    Timer(const Duration(minutes: 2), () => _plans.remove(handle.toString()));
    return handle;
  }

  List<Map<String, Object>> get androidParts {
    if (video.isEmpty || (audio.isNotEmpty && audio.length != video.length)) throw _invalid;
    return [for (var i=0;i<video.length;i++) {
      'video':video[i].url.toString(),
      'duration':video[i].milliseconds,
      if(audio.isNotEmpty) 'audio':audio[i].url.toString(),
    }];
  }

  CinemaPublicStream._(this.video, this.audio, [this._alternates = const []]);
  final List<Uri> _alternates;
  // Taken from the selected representation, never from accept_quality,
  // which also advertises video tiers unavailable to the current viewer.
  int _width = 0, _height = 0;
  int get height => _height;
  String? get dimensions =>
      _width > 0 && _height > 0 ? '$_width × $_height' : null;
  ({Uint8List head, int total})? _index;
  Uri? _selected;
  bool _largeIndex = false;
  bool get largeIndex => _largeIndex;
  final List<CinemaPublicSegment> video, audio;
  Iterable<Uri> get urls => [...video, ...audio].map((s) => s.url);
  Iterable<Uri> get initialMirrors =>
      direct ? List<Uri>.unmodifiable(_alternates) : const <Uri>[];

  bool get direct => video.length == 1 && audio.isEmpty;

  /// A page may be split into ordered MP4 files or returned as two separate
  /// DASH tracks. Never treat a single silent track or the first part as VOD.
  static CinemaPublicStream parse(
    Map<String, dynamic> play, {
    required int seconds,
    int? maxHeight,
    bool Function(Map<String, dynamic>)? acceptsVideo,
    required bool Function(Map<String, dynamic>) blocked,
    required DateTime now,
  }) {
    final ms = intValue(play['timelength']);
    if (blocked(play) ||
        seconds < 60 ||
        ms <= 0 ||
        (seconds * 1000 - ms).abs() > 10000) {
      throw _invalid;
    }
    final dash = play['dash'];
    if (dash != null) {
      if (dash is! _Json ||
          blocked(dash) ||
          play['durl'] != null ||
          (intValue(dash['duration']) * 1000 - ms).abs() > 10000) {
        throw _invalid;
      }
      int height = 0, width = 0;
      Uri track(String kind) {
        final rows = _records(dash[kind])
          ..sort((a, b) {
            final size = intValue(b['height']).compareTo(intValue(a['height']));
            if (kind == 'video' && size != 0) return size;
            if (kind == 'video') {
              final widthOrder = intValue(
                b['width'],
              ).compareTo(intValue(a['width']));
              if (widthOrder != 0) return widthOrder;
            }
            return intValue(b['bandwidth']).compareTo(intValue(a['bandwidth']));
          });
        for (final r in rows) {
          if (blocked(r) ||
              r['drm_info'] != null ||
              (r['mimeType'] ?? r['mime_type']) != '$kind/mp4') {
            continue;
          }
          if (kind == 'video' && acceptsVideo != null && !acceptsVideo(r)) continue;
          if (kind == 'video' &&
              maxHeight != null &&
              (intValue(r['height']) <= 0 ||
                  intValue(r['height']) > maxHeight)) {
            continue;
          }
          final url = _mediaUrl(r, now);
          if (url == null) continue;
          if (kind == 'video') {
            height = intValue(r['height']);
            width = intValue(r['width']);
          }
          return url;
        }
        throw _invalid;
      }

      final video = track('video'), audio = track('audio');
      if (video == audio) throw _invalid;
      return CinemaPublicStream._(
          [(url: video, milliseconds: ms)],
          [(url: audio, milliseconds: ms)],
        )
        .._width = width
        .._height = height;
    }

    if (!textValue(play['format']).startsWith('mp4')) throw _invalid;
    final files = _records(play['durl']);
    if (files.length > 8) throw _invalid;
    final seen = <Uri>{};
    final parts = <CinemaPublicSegment>[];
    int total = 0;
    for (final (i, row) in files.indexed) {
      final uri = _mediaUrl(row, now);
      final length = intValue(row['length'], files.length == 1 ? ms : 0);
      if (blocked(row) ||
          uri == null ||
          !seen.add(uri) ||
          length <= 0 ||
          (files.length > 1 && intValue(row['order']) != i + 1)) {
        throw _invalid;
      }
      parts.add((url: uri, milliseconds: length));
      total += length;
    }
    if ((total - ms).abs() > 2000) throw _invalid;
    final backups = files.first['backup_url'] ?? files.first['backupUrl'];
    final mirrors = <Uri>{};
    if (parts.length == 1 && backups is List) {
      for (final value in backups.take(3)) {
        final url = _mediaUrl({'url': value}, now);
        if (url != null && url != parts.single.url) mirrors.add(url);
      }
    }
    return CinemaPublicStream._(parts, [], mirrors.take(2).toList());
  }

  static CinemaPublicStream join(List<CinemaPublicStream> pages) {
    if (pages.isEmpty ||
        pages.length > 3 ||
        pages.any((p) => p.audio.isEmpty != pages.first.audio.isEmpty)) {
      throw _invalid;
    }
    if (pages.length == 1) return pages.single;
    return CinemaPublicStream._(
        [for (final p in pages) ...p.video],
        [for (final p in pages) ...p.audio],
      )
      .._width = pages.map((e) => e._width).reduce(min)
      .._height = pages.map((e) => e.height).reduce(min);
  }

  DateTime cacheUntil(DateTime now) {
    var until = now.add(const Duration(minutes: 2));
    for (final url in [...urls, ..._alternates]) {
      final expires = _expires(url)?.subtract(const Duration(seconds: 30));
      if (expires != null && expires.isBefore(until)) until = expires;
    }
    return until;
  }

  /// Follow only a public CDN relocation. The redirect is never reused as
  /// the episode identifier and all other redirects remain disabled.
  static Uri? redirect(Uri current, String? location) {
    if (location == null ||
        location.isEmpty ||
        location.length > 8192 ||
        location.contains(RegExp(r'[\x00-\x20\\]'))) {
      return null;
    }
    final relative = Uri.tryParse(location);
    if (relative == null) return null;
    final next = current.resolveUri(relative);
    if (RegExp(
      r'(?:^|/)(login|auth|passport|oauth|captcha|verification)(?:/|$)',
      caseSensitive: false,
    ).hasMatch(next.path)) {
      return null;
    }
    return _mediaUrl({'url': next.toString()}, DateTime.now());
  }

  void useCheckedUrl(Uri initial, Uri finalUrl) {
    if (initial == finalUrl) return;
    if (direct && _alternates.isNotEmpty) _alternates.remove(finalUrl);
    for (final track in [video, audio]) {
      for (final (i, part) in track.indexed) {
        if (part.url == initial) {
          track[i] = (url: finalUrl, milliseconds: part.milliseconds);
        }
      }
    }
  }

  // Some public encodes have several MB of sample tables before the
  // first video frame. A 4 KiB probe alone says little about delivery speed.
  void observeHeader(Uint8List head, String? range) {
    if (!direct || head.length < 16) return;
    final match = RegExp(r'^bytes 0-\d+/(\d+)$').firstMatch(range ?? '');
    final total = int.tryParse(match?.group(1) ?? '') ?? 0;
    final view = ByteData.sublistView(head);
    int pos = 0;
    while (pos + 8 <= head.length) {
      final size = view.getUint32(pos);
      if (size < 8 || pos + size > total) return;
      if (view.getUint32(pos + 4) == 0x6d6f6f76) {
        // moov
        _largeIndex = size >= 8 * 1024 * 1024;
        if (_alternates.isNotEmpty && size >= 3 * 1024 * 1024) {
          _index = (
            head: Uint8List.fromList(head.take(512).toList()),
            total: total,
          );
        }
        return;
      }
      pos += size;
    }
  }

  /// Compare only mirrors advertised for the very same MP4 when opening it.
  /// Discovery and downloads never pay this cost. No extra catalogue calls.
  Future<Uri> bestDelivery(
    http.Client client,
    Map<String, String> headers,
  ) async {
    final primary = video.single.url;
    final sample = _index;
    if (sample == null || _selected != null) return _selected ?? primary;
    final done = Completer<Uri>();
    final abort = Completer<void>();
    Future<void> measure(Uri uri) async {
      const size = 256 * 1024;
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..headers.addAll(headers)
            ..headers['Range'] = 'bytes=0-${size - 1}';
      try {
        final response = await client.send(request);
        if (response.statusCode != 206 ||
            response.headers['content-range'] !=
                'bytes 0-${size - 1}/${sample.total}') {
          await response.stream.listen(null).cancel();
          if (const {401, 403, 412, 429}.contains(response.statusCode) &&
              !done.isCompleted) {
            done.complete(primary);
          }
          return;
        }
        var read = 0;
        await for (final chunk in response.stream) {
          if (done.isCompleted || read + chunk.length > size) return;
          for (
            var i = 0;
            i < chunk.length && read + i < sample.head.length;
            i++
          ) {
            if (chunk[i] != sample.head[read + i]) return;
          }
          read += chunk.length;
        }
        if (read == size && !done.isCompleted) done.complete(uri);
      } on Exception {
        // A stale or slower mirror must not discard the original tested file.
      }
    }

    final all = Future.wait([
      for (final url in [primary, ..._alternates]) measure(url),
    ]);
    unawaited(
      all.then((_) {
        if (!done.isCompleted) done.complete(primary);
      }),
    );
    try {
      return _selected = await done.future.timeout(
        const Duration(milliseconds: 1200),
        onTimeout: () => primary,
      );
    } finally {
      abort.complete();
    }
  }

  /// mpv EDL v0. Quoting by UTF-8 byte length prevents URL parameters from
  /// adding commands or segments. Parallel tracks share one seek timeline.
  String get edl {
    final out = StringBuffer('# mpv EDL v0\n');
    void add(List<CinemaPublicSegment> track) {
      for (final part in track) {
        final url = part.url.toString();
        out.writeln(
          '%${utf8.encode(url).length}%$url,0,${part.milliseconds / 1000}',
        );
      }
    }

    add(video);
    if (audio.isNotEmpty) {
      out.writeln('!new_stream');
      add(audio);
    }
    return out.toString();
  }

  Future<Uri> open({bool forDownload = false}) async {
    if (direct) return video.single.url;
    if (!forDownload && Platform.isAndroid) return stageAndroid();
    if (forDownload || !Platform.isMacOS) throw _invalid;
    final bytes = utf8.encode(edl);
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = Uri.http('127.0.0.1:${server.port}', '/$token/episode.edl');
    // The EDL is read once at open. mpv fetches and seeks the HTTPS media
    // independently afterwards. Never serve user-supplied paths or redirects.
    server.autoCompress = false;
    server.idleTimeout = const Duration(seconds: 4);
    Timer(const Duration(seconds: 90), () => server.close(force: true));
    server.listen(
      (request) async {
        final response = request.response;
        try {
          if (request.headers.value('host') != url.authority ||
              request.uri.path != url.path ||
              request.uri.hasQuery ||
              !const {'GET', 'HEAD'}.contains(request.method)) {
            response.statusCode = HttpStatus.notFound;
          } else {
            response.headers.set('cache-control', 'no-store');
            response.headers.contentType = ContentType(
              'application',
              'octet-stream',
            );
            response.contentLength = bytes.length;
            if (request.method == 'GET') response.add(bytes);
          }
          await response.close();
        } on Exception {
          // The player can abandon this request when the selection changes.
          try {
            await response.close();
          } catch (_) {}
        }
      },
      onError: (Object _) {
        unawaited(server.close(force: true));
      },
    );
    return url;
  }
}
