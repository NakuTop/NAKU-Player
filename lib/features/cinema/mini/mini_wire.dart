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
    if (res.statusCode != 200) throw const HttpException('设备暂时无法连接');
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

MiniMap miniSelection(OriginalSelection selection) {
  final w = selection.matches.work, e = selection.edition;
  return {
    'names': w.names
        .where((n) => n.isNotEmpty && n.length <= 256)
        .take(16)
        .toList(),
    'years': w.years.toList(),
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
OriginalSelection miniReadSelection(MiniMap v) {
  final names = (v['names'] as List).cast<String>(),
      years = (v['years'] as List).cast<String>();
  if (names.isEmpty ||
      names.length > 16 ||
      names.any((n) => n.trim().isEmpty || n.length > 256) ||
      years.length > 24 ||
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
  final work = OriginalWork(
    names: names,
    years: years.toSet(),
    season: v['season'],
    episode: v['episode'],
    episodeCount: v['count'],
    show: show,
    imdbId: v['imdb'],
    doubanId: v['douban'],
  );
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
}) async {
  upstream.followRedirects = false;
  final range = miniRange(request);
  if (range.isNotEmpty) upstream.headers.set('Range', range);
  final target = request.response..bufferOutput = false;
  // A seek can supersede the old range before it has received headers.
  // Abort only that request, never the client's other concurrent ranges.
  // Once headers arrive, addStream forwards socket pause and cancel itself.
  const idle = Duration(seconds: 24);
  var awaitingHeaders = true;
  void abortPending() {
    if (awaitingHeaders) upstream.abort();
  }

  unawaited(
    target.done.then<void>(
      (_) => abortPending(),
      onError: (Object _, StackTrace _) => abortPending(),
    ),
  );
  final HttpClientResponse result;
  try {
    result = await upstream.close().timeout(
      idle,
      onTimeout: () {
        final error = TimeoutException('影音服务器响应超时', idle);
        upstream.abort(error);
        throw error;
      },
    );
  } finally {
    awaitingHeaders = false;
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
  target.headers.set('Cache-Control', 'no-store');
  final body = result.timeout(idle);
  await target.addStream(
    onBytes == null
        ? body
        : body.map((data) {
            onBytes(data.length);
            return data;
          }),
  );
}

Future<void> miniServe(HttpRequest request, Future<void> Function() f) async {
  try {
    await f();
  } catch (_) {
    try {
      request.response.statusCode = 403;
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
