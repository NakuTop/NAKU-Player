import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart'
    show AEADParameters, AESEngine, KeyParameter, GCMBlockCipher;
import '../cinema_android_nas.dart';
import '../cinema_original_match.dart';
import '../cinema_original_search.dart' show originalPairedEdition;
import '../cinema_variety_episode.dart';

typedef MiniMap = Map<String, dynamic>;
final _rng = Random.secure();
Uint8List _random(int n) =>
    Uint8List.fromList(List.generate(n, (_) => _rng.nextInt(256)));
String miniId() =>
    _random(16).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
bool miniValidId(Object? id) =>
    id is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(id);
int get miniNow => DateTime.now().millisecondsSinceEpoch;
bool miniLan(String ip) => CinemaAndroidNAS.privateIPv4(ip);
HttpClient miniHttp() => HttpClient()
  ..findProxy = ((_) => 'DIRECT')
  ..autoUncompress = false
  ..connectionTimeout = const Duration(seconds: 3)
  ..idleTimeout = const Duration(seconds: 12);

class MiniReplyError extends HttpException {
  const MiniReplyError(this.status) : super('设备暂时无法连接');
  final int status;
}

/// Derive a separate key from the NAS ticket. No account name or ticket in NSD.
class MiniAuth {
  MiniAuth(this.id, this.namespace, String secret) {
    if (!miniValidId(id) || namespace.isEmpty || !miniValidId(secret)) {
      throw const FormatException();
    }
    _key = KeyParameter(
      Uint8List.fromList(
        Hmac(
          sha256,
          utf8.encode(secret),
        ).convert(utf8.encode('naku-mini/1/$namespace/$id')).bytes,
      ),
    );
  }
  final String id, namespace;
  late final KeyParameter _key;
  final _used = <String, int>{};
  GCMBlockCipher _cipher(String path, Uint8List iv, bool encrypt) =>
      GCMBlockCipher(AESEngine())..init(
        encrypt,
        AEADParameters(
          _key,
          128,
          iv,
          Uint8List.fromList(utf8.encode('v1/$path')),
        ),
      );
  String seal(String path, MiniMap data) {
    final iv = _random(12);
    final bytes = Uint8List.fromList(
      utf8.encode(jsonEncode({...data, 'ts': miniNow})),
    );
    return base64Url.encode([...iv, ..._cipher(path, iv, true).process(bytes)]);
  }

  MiniMap read(String path, String text) {
    if (text.length > 65536) throw const FormatException();
    final packet = base64Url.decode(text);
    if (packet.length < 29) throw const FormatException();
    final iv = Uint8List.sublistView(packet, 0, 12);
    final msg =
        jsonDecode(
              utf8.decode(
                _cipher(
                  path,
                  iv,
                  false,
                ).process(Uint8List.sublistView(packet, 12)),
              ),
            )
            as MiniMap;
    final now = miniNow, nonce = base64Url.encode(iv);
    _used.removeWhere((_, expires) => expires <= now);
    final ts = msg['ts'];
    if (ts is! int ||
        (ts - now).abs() > 90000 ||
        _used.length >= 8192 ||
        _used.containsKey(nonce)) {
      throw const FormatException();
    }
    _used[nonce] = now + 181000;
    return msg;
  }

  Future<MiniMap> send(
    HttpClient client,
    Uri base,
    String path,
    MiniMap message,
  ) async {
    final nonce = miniId();
    final req = await client.postUrl(base.resolve(path));
    req.followRedirects = false;
    req.headers.set('X-Naku-TV', id);
    req.write(seal(path, {...message, 'nonce': nonce}));
    final res = await req.close();
    if (res.statusCode != 200) {
      // Drain a small error so a refused lease cannot block later probes on
      // this HTTP client. Never follow redirects or use the body as a reply.
      try { await miniText(res).timeout(const Duration(milliseconds: 250)); }
      catch (_) {}
      throw MiniReplyError(res.statusCode);
    }
    final reply = read('$path/ack', await miniText(res));
    if (reply['nonce'] != nonce) throw const FormatException();
    return reply;
  }

  void reply(HttpRequest request, MiniMap msg, MiniMap response) {
    request.response.write(
      seal('${request.uri.path}/ack', {...response, 'nonce': msg['nonce']}),
    );
  }
}

Future<String> miniText(Stream<List<int>> stream) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream.timeout(const Duration(seconds: 5))) {
    if (bytes.length + chunk.length > 65536) throw const FormatException();
    bytes.add(chunk);
  }
  return ascii.decode(bytes.takeBytes());
}

// Keep TV and Mini searches aligned when catalogue metadata contains many
// romanizations. Send only actual aliases, never generated search terms.
List<String> _wireNames(OriginalWork w) {
  final names = w.names.where((n) => n.trim().isNotEmpty && n.length <= 256).toSet();
  if (names.length <= 16) return names.toList();
  final keep = <String>{names.first};
  for (final script in [
    RegExp(r'[\u3040-\u30ff]'),
    RegExp(r'[\uac00-\ud7af]'),
    RegExp(r'^(?!.*[\u3040-\u30ff\uac00-\ud7af]).*[\u3400-\u9fff]'),
    RegExp('[a-zA-Z]'),
  ]) {
    final alias = names.where(script.hasMatch).firstOrNull;
    if (alias != null) keep.add(alias);
  }
  keep.addAll(names.take(16));
  final selected = keep.take(16).toSet();
  return names.where(selected.contains).toList();
}

MiniMap miniWork(OriginalWork w) {
  return {
    'names': _wireNames(w),
    'years': w.years.toList(),
    if (w.actors.isNotEmpty && w.actors.length <= 512 &&
        !w.actors.contains('://') && !RegExp(r'[\x00-\x1f]').hasMatch(w.actors))
      'actors': w.actors,
    'season': w.season,
    'episode': w.episode,
    'count': w.episodeCount,
    'show': w.show?.text,
    'broadcast': w.show == null
        ? null
        : [
            w.show!.day,
            w.show!.issue,
            w.show!.section.name,
            w.show!.edition,
            w.show!.part,
          ],
    'imdb': w.imdbId,
    'douban': w.doubanId,
  };
}

MiniMap miniSelection(OriginalSelection selection) {
  final e = selection.edition;
  return {
    ...miniWork(selection.matches.work),
    if (e.transport == OriginalTransport.archive)
      'archiveId': e.online!.uri.pathSegments[1],
    'hash': e.hash,
    'name': e.name,
    'size': e.size,
    'seeds': e.seeds,
    'pack': e.pack,
  };
}

/// Only identity fields cross the wire. The TV cannot supply an endpoint,
/// path, arbitrary tracker or ffmpeg arguments.
OriginalWork miniReadWork(MiniMap v) {
  final names = (v['names'] as List).cast<String>(),
      years = (v['years'] as List).cast<String>();
  if (names.isEmpty ||
      names.length > 16 ||
      names.any((n) => n.trim().isEmpty || n.length > 256) ||
      years.length > 24 ||
      v['actors'] != null && (v['actors'] is! String ||
          (v['actors'] as String).length > 512 ||
          RegExp(r'://|[\x00-\x1f]').hasMatch(v['actors'])) ||
      years.any((s) => !RegExp(r'^[0-9]{4}$').hasMatch(s)) ||
      v['show'] != null && (v['show'] as String).length > 512) {
    throw const FormatException();
  }
  final show = v['show'] == null ? null : CinemaShowEpisode(v['show']);
  if (show != null &&
      jsonEncode([
            show.day,
            show.issue,
            show.section.name,
            show.edition,
            show.part,
          ]) !=
          jsonEncode(v['broadcast'])) {
    throw const FormatException();
  }
  return OriginalWork(
    names: names,
    years: years.toSet(),
    actors: v['actors'] ?? '',
    season: v['season'],
    episode: v['episode'],
    episodeCount: v['count'],
    show: show,
    imdbId: v['imdb'],
    doubanId: v['douban'],
  );
}

OriginalSelection miniReadSelection(MiniMap v) {
  final work = miniReadWork(v);
  final id = v['archiveId'];
  if (id != null) {
    final hash = v['hash'], size = v['size'];
    if (id is! String ||
        !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,99}$').hasMatch(id) ||
        hash is! String ||
        !RegExp(r'^web-[a-f0-9]{64}$').hasMatch(hash) ||
        size is! int ||
        size < 64 << 20 ||
        v['pack'] != false) {
      throw const FormatException();
    }
    final pending = OriginalEdition(
      hash: hash,
      name: '',
      size: size,
      pack: false,
      seeds: 0,
      magnet: '',
      online: OriginalOnline(
        OriginalTransport.archive,
        Uri.https('archive.org', '/details/$id'),
      ),
    );
    return (matches: OriginalMatches(work, [pending]), edition: pending);
  }
  final edition = originalPairedEdition(
    work,
    name: v['name'],
    infoHash: v['hash'],
    size: v['size'],
    seeds: v['seeds'],
  );
  if (edition == null || edition.pack != v['pack']) {
    throw const FormatException('未匹配到相同版本');
  }
  return (matches: OriginalMatches(work, [edition]), edition: edition);
}

bool miniAsset(String name) =>
    RegExp(r'^(source|index\.m3u8|init\.mp4|seg-[0-9]+\.m4s)$').hasMatch(name);
String miniRange(HttpRequest request) {
  final range = request.headers.value('range') ?? '';
  if (range.isNotEmpty &&
      !RegExp(r'^bytes=(?:\d{1,17}-\d{0,17}|-\d{1,17})$').hasMatch(range)) {
    throw const FormatException();
  }
  return range;
}

Future<void> miniPipe(
  HttpRequest request,
  HttpClientRequest upstream, {
  void Function(int)? onBytes,
  Future<HttpClientRequest> Function()? reopen,
  int? expectedLength,
  void Function(int attempt, String reason)? onRetry,
  Duration idle = const Duration(seconds: 24),
}) async {
  upstream.followRedirects = false;
  final range = miniRange(request);
  if (range.isNotEmpty) upstream.headers.set('Range', range);
  final target = request.response..bufferOutput = false;
  // A seek can supersede the old range before it has received headers.
  // Abort only that request, never the client's other concurrent ranges.
  // Once headers arrive, addStream forwards socket pause and cancel itself.
  HttpClientRequest? pending;
  var closed = false;
  void abortPending() {
    closed = true;
    pending?.abort();
  }

  unawaited(
    target.done.then<void>(
      (_) => abortPending(),
      onError: (Object _, StackTrace _) => abortPending(),
    ),
  );
  Future<HttpClientResponse> send(HttpClientRequest next) async {
    if (closed) {
      next.abort();
      throw const HttpException('播放器已断开');
    }
    pending = next;
    try {
      return await next.close().timeout(
        idle,
        onTimeout: () {
          final error = TimeoutException('影音服务器响应超时', idle);
          next.abort(error);
          throw error;
        },
      );
    } finally {
      pending = null;
    }
  }

  final uri = upstream.uri;
  final resumable =
      reopen != null &&
      request.method == 'GET' &&
      upstream.method == 'GET' &&
      uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.hasPort;
  // Only the Mini knows the size of the decoder's immutable loopback
  // object. A LAN relay, HLS, and unknown-length streams never replay a GET.
  final verified = resumable && expectedLength != null && expectedLength > 0;
  var repairs = 0;
  var retriedEmpty = false;
  _MiniReadFailure failure() => _MiniReadFailure(exhausted: verified);

  Future<HttpClientRequest> resume(
    String interval,
    String reason, {
    required bool empty,
  }) async {
    if (closed ||
        repairs >= 2 ||
        reopen == null ||
        (empty && (!verified || retriedEmpty))) {
      throw failure();
    }
    retriedEmpty = empty;
    repairs++;
    onRetry?.call(repairs, reason);
    if (empty) {
      // Let the failed source unwind instead of creating another lane at
      // once. Recheck the lease *after* the delay, including after a seek.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (closed) throw failure();
    }
    final next = await reopen();
    if (next.method != 'GET' || next.uri != uri || closed) {
      next.abort();
      throw failure();
    }
    next.followRedirects = false;
    if (interval.isNotEmpty) next.headers.set('Range', interval);
    return next;
  }

  Future<HttpClientResponse> receive(
    HttpClientRequest next,
    String interval,
  ) async {
    while (true) {
      String reason;
      try {
        final reply = await send(next);
        final status = reply.statusCode;
        if (!verified ||
            (status != 502 && status != 504) ||
            reply.headers.value(HttpHeaders.retryAfterHeader) != null) {
          return reply;
        }
        await reply.listen((_) {}).cancel();
        reason = 'status-$status';
      } on IOException {
        if (!verified) rethrow;
        reason = 'headers';
      } on TimeoutException {
        // Both the downstream HTTP watchdog and the TV decoder are waiting.
        // A full idle interval has already elapsed. Don't double the wait.
        if (!verified) rethrow;
        throw failure();
      }
      next = await resume(interval, reason, empty: true);
    }
  }

  final result = await receive(upstream, range);
  final span = resumable ? _mediaSpan(result, range) : null;
  if (verified &&
      result.statusCode >= 200 &&
      result.statusCode < 300 &&
      span?.total != expectedLength) {
    // Even a complete 200 response must not satisfy a nonzero Range.
    await result.listen((_) {}).cancel();
    throw failure();
  }
  target.statusCode = result.statusCode;
  for (final header in [
    'content-type',
    'content-range',
    'content-length',
    'accept-ranges',
  ]) {
    final value = result.headers.value(header);
    if (value != null) target.headers.set(header, value);
  }
  if ((result.statusCode == 502 || result.statusCode == 504) &&
      result.headers.value('X-Naku-Recovery') == 'exhausted') {
    target.headers.set('X-Naku-Recovery', 'exhausted');
  }
  if (const {429, 502, 503, 504}.contains(result.statusCode)) {
    // The cloud reader sends a bounded delay, never forward arbitrary
    // provider metadata, signed links or cookie headers to the television.
    final seconds = int.tryParse(
      result.headers.value(HttpHeaders.retryAfterHeader) ?? '',
    );
    if (seconds != null && seconds > 0 && seconds <= 86400) {
      target.headers.set(HttpHeaders.retryAfterHeader, seconds);
    }
  }
  target.headers.set('Cache-Control', 'no-store');
  if (span == null || reopen == null) {
    await target.addStream(_mediaBody(result, idle, onBytes));
    return;
  }

  // Recovery is confined to this lease's immutable local object. Never retry
  // the TV's signed request, forward a credential or follow a redirect.
  Stream<List<int>> body() async* {
    var source = result;
    var offset = span.start;
    var tag = result.headers.value('etag');
    while (true) {
      final before = offset;
      try {
        await for (final part in _mediaBody(source, idle, null)) {
          if (closed) return;
          if (offset + part.length > span.end) throw const _MiniReadFailure();
          offset += part.length;
          onBytes?.call(part.length);
          yield part;
        }
      } on IOException {
        // A truncated fixed-length response can arrive as an IO error or EOF.
      } on TimeoutException {
        // One full watchdog interval without a first byte already consumes
        // most of the TV read deadline. Don't spend it all over again.
        if (verified && offset == before) throw failure();
      }
      if (closed || offset == span.end) return;
      final empty = offset == before;
      final remaining = 'bytes=$offset-${span.end - 1}';
      final next = await resume(
        remaining,
        empty ? 'empty' : 'partial',
        empty: empty,
      );
      source = await receive(next, remaining);
      tag ??= source.headers.value('etag');
      if (source.statusCode != HttpStatus.partialContent ||
          _mediaSpan(source, remaining) !=
              (start: offset, end: span.end, total: span.total) ||
          (tag != null && source.headers.value('etag') != tag)) {
        await source.listen((_) {}).cancel();
        throw failure();
      }
    }
  }

  // addStream commits the response even when its very first event is an
  // error. Hold back headers until one valid byte arrives, so an empty read
  // can still be reported as 502 instead of an unexplained socket reset.
  final packets = StreamIterator(body());
  Stream<List<int>> rest() async* {
    while (await packets.moveNext()) {
      yield packets.current;
    }
  }

  try {
    if (!await packets.moveNext()) return;
    target.add(packets.current);
    await target.addStream(rest());
  } finally {
    await packets.cancel();
  }
}

class _MiniReadFailure implements Exception {
  const _MiniReadFailure({this.exhausted = false});
  final bool exhausted;
}

// end is exclusive. The original request and the response must agree on
// the complete object size and the precise interval, including suffix reads.
({int start, int end, int total})? _mediaSpan(
  HttpClientResponse response,
  String range,
) {
  final size = response.contentLength;
  if (size <= 0 ||
      (response.headers.value('content-encoding') ?? 'identity') != 'identity') {
    return null;
  }
  final content = response.headers.value('content-range');
  if (range.isEmpty &&
      response.statusCode == HttpStatus.ok &&
      content == null) {
    return (start: 0, end: size, total: size);
  }
  if (range.isEmpty || response.statusCode != HttpStatus.partialContent) {
    return null;
  }
  final match = RegExp(
    r'^bytes (\d{1,17})-(\d{1,17})/(\d{1,17})$',
  ).firstMatch(content ?? '');
  if (match == null) return null;
  final total = int.parse(match[3]!);
  final parts = range.substring(6).split('-');
  final start = parts.first.isEmpty
      ? max(0, total - int.parse(parts.last))
      : int.parse(parts.first);
  final end = parts.first.isEmpty || parts.last.isEmpty
      ? total
      : min(total, int.parse(parts.last) + 1);
  if (end - start != size ||
      int.parse(match[1]!) != start ||
      int.parse(match[2]!) != end - 1) {
    return null;
  }
  return (start: start, end: end, total: total);
}

// A long 4K stream passes through this relay twice. Stream.timeout allocates
// a new timer for every packet and every socket resume. Keep one deadline per
// response instead. Pauses are downstream backpressure, not upstream stalls.
Stream<List<int>> _mediaBody(
  HttpClientResponse result,
  Duration idle,
  void Function(int)? onBytes,
) {
  final out = StreamController<List<int>>(sync: true);
  final watch = Stopwatch();
  late final StreamSubscription<List<int>> reader;
  Timer? deadline;
  void check() {
    deadline = null;
    if (out.isPaused || !out.hasListener || out.isClosed) return;
    final remaining = idle - watch.elapsed;
    if (remaining > Duration.zero) {
      deadline = Timer(remaining, check);
      return;
    }
    out.addError(TimeoutException('影音服务器读取超时', idle));
    unawaited(out.close());
  }

  out.onListen = () {
    watch.start();
    deadline = Timer(idle, check);
    reader = result.listen(
      (bytes) {
        watch.reset();
        onBytes?.call(bytes.length);
        out.add(bytes);
      },
      onError: out.addError,
      onDone: () {
        deadline?.cancel();
        unawaited(out.close());
      },
      cancelOnError: true,
    );
  };
  out.onPause = () => reader.pause();
  out.onResume = () {
    watch.reset();
    deadline ??= Timer(idle, check);
    reader.resume();
  };
  out.onCancel = () {
    deadline?.cancel();
    return reader.cancel();
  };
  return out.stream;
}

Future<void> miniServe(HttpRequest request, Future<void> Function() f) async {
  try {
    await f();
  } catch (error) {
    try {
      // Authentication rejects invalid proofs with FormatException. A dead
      // media socket on either relay is a gateway failure, never a bad proof.
      final transport =
          error is _MiniReadFailure ||
          ((request.method == 'GET' || request.method == 'HEAD') &&
              (error is IOException || error is TimeoutException));
      final output = request.response;
      output.statusCode = transport
          ? HttpStatus.badGateway
          : HttpStatus.forbidden;
      if (transport) {
        if (error is _MiniReadFailure && error.exhausted) {
          output.headers.set('X-Naku-Recovery', 'exhausted');
        }
        output.headers.removeAll(HttpHeaders.contentRangeHeader);
        output.contentLength = 0;
      }
    } catch (_) {
      try {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
      } catch (_) {}
    }
  } finally {
    try {
      await request.response.close();
    } catch (_) {}
  }
}
