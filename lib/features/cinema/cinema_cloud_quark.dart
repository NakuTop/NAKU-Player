import 'dart:isolate';
import 'cinema_bluray.dart';
import 'cinema_cloud_read_hints.dart';
import 'cinema_detail_cloud_warmup.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    hide Cookie;
import 'cinema_cloud_origin.dart';
import 'cinema_cloud_match.dart'
    show
        CloudFolderIdentity,
        CloudSeasonMembers,
        cloudLowerRendition,
        cloudNamedEpisodeNumber,
        cloudScopedEpisode,
        cloudListedEpisode,
        cloudFolderIdentity,
        cloudSupplementalFeature,
        cloudSupplementalMember,
        cloudSupplementPart,
        cloudSupplementPairs;
import 'cinema_video_metadata.dart';
import 'cinema_online_subtitles.dart' show CinemaOnlineSubtitles, cinemaVerifiedChineseDialogue;
import 'cinema_cloud_sidecar.dart';
import 'cinema_original_match.dart'
    show OriginalWork, originalEpisode, originalQualityLabel, originalExcludedRelease;

class QuarkRequestError implements Exception {
  const QuarkRequestError(this.code);
  final int code;
}

/// An MP4 with mdat first often stores its video track at the other end.
/// Read the existing bounded range once, as soon as that offset is known.
/// A transient error leaves the resolution unknown. Never reuse a prior
/// resolution, report a guessed track or suppress an authorization failure.
class QuarkMp4Probe {
  QuarkMp4Probe(this.size, this.read, {
    this.budget = const Duration(seconds: 4),
  });

  final int size;
  final Future<Uint8List> Function(int, int) read;
  final Duration budget;
  Future<CinemaVideoMetadata?>? _pending;
  QuarkRequestError? _denied;

  void start(Uint8List bytes) {
    if (_pending != null) return;
    final start = cinemaMp4AfterMedia(bytes, size);
    if (start == null || start < bytes.length) return;
    _pending = _inspect(bytes);
  }

  Future<CinemaVideoMetadata?> _inspect(Uint8List bytes) async {
    try {
      return await inspectOriginalMp4(bytes, size, read).timeout(budget);
    } on QuarkRequestError catch (e) {
      // The prefix may still be in flight. Surface this when joined.
      _denied = e;
      return null;
    } on Exception {
      return null;
    }
  }

  Future<CinemaVideoMetadata?> finish(Uint8List prefix) async {
    final video = await (_pending ??= _inspect(prefix));
    if (_denied case final error?) throw error;
    return video;
  }
}

enum _DirectoryRank {
  exact,
  directed,
  related,
  nextPage,
  rendition,
  generic,
  otherSeason,
}

/// The user opts into the NAKU web view session. No browser profiles, exported
/// cookies, automatic transfers, account changes or account-wide searches.
class CinemaQuarkDrive {
  static final service = Uri.https('drive-pc.quark.cn', '/');
  // Same decimal GB as the picker. Only individual video members count.
  static const defaultLimitGB = 40;
  static const limitsGB = [10, 20, 30, 40, 50, 60, 80, 100, 120];
  static bool acceptsSize(int bytes, {int limitGB = defaultLimitGB}) =>
      bytes > 0 && bytes < limitGB * 1000000000;

  static bool acceptsMedia(CloudMedia media) => acceptsSize(
    media.length,
    limitGB: media.selectionLimitGB?.call() ?? defaultLimitGB,
  );
  static const view = 'https://pan.quark.cn/';
  static const _prefix = '/1/clouddrive/';
  static bool servesFile(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      uri.host.endsWith('.quark.cn');
  static final _renewals = Expando<List<Cookie>>();
  // Share only a concurrent WebKit lookup for this exact grant. Never retain
  // a completed session lookup across requests, sign-outs or grant changes.
  static final _sessions = Expando<Future<List<Cookie>>>();
  static Future<List<Cookie>> _activeSession(Uri granted) {
    return _sessions[granted] ??= _session(granted)
        .timeout(const Duration(seconds: 2))
        .whenComplete(() => _sessions[granted] = null);
  }

  static Future<void> authorizeDownload(
    HttpClientRequest request,
    Uri granted,
  ) async {
    if (granted != request.uri) return;
    if (!servesFile(request.uri)) return;
    request.headers.set(HttpHeaders.userAgentHeader, quarkClient);
    request.headers.set('Referer', view);
    request.headers.set('Origin', 'https://pan.quark.cn');
    request.headers.set('Accept', '*/*');
    final cookies = await _activeSession(granted);
    if (cookies.isEmpty) throw const QuarkRequestError(401);
    request.cookies.addAll(
      {
        for (final cookie in [...cookies, ...?_renewals[granted]])
          cookie.name: cookie,
      }.values,
    );
  }

  static Future<List<Cookie>> _session([Uri? download]) async {
    if (InAppWebViewPlatform.instance == null) return [];
    final manager = PlatformCookieManager(
      const PlatformCookieManagerCreationParams(),
    );
    final values = await manager.getCookies(
      url: WebUri('${download?.origin ?? service.origin}/'),
    );
    return [
      for (final value in values)
        if ({
              'quark.cn',
              download?.host ?? service.host,
            }.contains(value.domain?.replaceFirst(RegExp(r'^\.'), '')) &&
            (value.path ?? '/') == '/' &&
            value.value is String)
          Cookie(value.name, value.value),
    ];
  }

  static Future<Object?> _api(
    HttpClient client,
    String path, {
    Map<String, String>? query,
    Map<String, Object>? data,
    List<Cookie>? renewed,
    required bool connected,
  }) async {
    Future<Object?> once() => _request(client, path, query: query, data: data,
        renewed: renewed, connected: connected);
    // Read-only directory calls can fail before an HTTP response arrives.
    // Never repeat an account error, rate-limit or download authorization.
    if (!path.startsWith('share/sharepage/')) return once();
    try {
      return await once();
    } catch (error) {
      if (error is! TimeoutException && error is! SocketException &&
          error is! HttpException &&
          !(error is QuarkRequestError && const {502,504}.contains(error.code))) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 160));
      return once();
    }
  }

  static Future<Object?> _request(
    HttpClient client,
    String path, {
    Map<String, String>? query,
    Map<String, Object>? data,
    List<Cookie>? renewed,
    required bool connected,
  }) async {
    final url = Uri.https(service.host, '$_prefix$path', {
      'pr': 'ucpro',
      'fr': 'pc',
      ...?query,
    });
    final cookies = connected ? await _session() : <Cookie>[];
    if (connected && cookies.isEmpty) throw const QuarkRequestError(401);
    final req = await client.openUrl(data == null ? 'GET' : 'POST', url);
    req.followRedirects = false;
    req.headers.set(
      'user-agent',
      connected && cookies.isNotEmpty ? quarkClient : 'NAKUPlayer/4.3 (macOS)',
    );
    req.headers.set('origin', 'https://pan.quark.cn');
    req.headers.set('accept-encoding', 'identity');
    req.headers.set('referer', view);
    req.cookies.addAll(cookies);
    if (data != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(data)));
    }
    final res = await req.close().timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        req.abort();
        throw const HttpException('网盘超时');
      },
    );
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 5))) {
      if (bytes.length + chunk.length > 2 << 20) {
        throw const FormatException('分享目录过大');
      }
      bytes.addAll(chunk);
    }
    if (res.statusCode == 502 || res.statusCode == 504) {
      throw QuarkRequestError(res.statusCode);
    }
    final body = bytes.length >= 64 << 10
        ? await _parseDirectory(Uint8List.fromList(bytes))
        : jsonDecode(utf8.decode(bytes));
    if (res.statusCode != 200 || body is! Map || body['code'] != 0) {
      throw QuarkRequestError(
        body is Map && body['code'] is int
            ? body['code'] as int
            : res.statusCode,
      );
    }
    if (renewed != null && connected) {
      for (final c in res.cookies) {
        if (c.domain?.replaceFirst(RegExp(r'^\.'), '') == 'quark.cn' &&
            (c.path ?? '/') == '/' &&
            c.value.isNotEmpty &&
            (c.maxAge ?? 1) > 0) {
          renewed.add(c);
        }
      }
    }
    return body['data'];
  }

  static Future<bool> signedIn() async => await sessionStatus() == true;

  // null means no authoritative response. A network error is not a logout.
  static Future<bool?> sessionStatus() async {
    final client = cloudClient();
    try {
      final data = await _api(
        client,
        'member',
        connected: true,
      ).timeout(const Duration(seconds: 7));
      return data is Map && data.isNotEmpty ? true : null;
    } on QuarkRequestError catch (e) {
      return e.code == 401 || e.code == 31001 ? false : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _token(
    HttpClient client,
    String id,
    String pass,
    bool connected,
  ) async {
    final data = await _api(
      client,
      'share/sharepage/token',
      data: {'pwd_id': id, 'passcode': pass},
      connected: connected,
    );
    if (data is! Map || data['stoken'] is! String || data['stoken'].isEmpty) {
      throw const FormatException('分享已失效');
    }
    return data['stoken'];
  }

  static Future<List<Map>> _list(
    HttpClient client,
    String id,
    String token,
    String parent,
    bool connected, {
    int page = 1,
  }) async {
    final data = await _api(
      client,
      'share/sharepage/detail',
      query: {
        'pwd_id': id,
        'stoken': token,
        'pdir_fid': parent,
        'force': '0',
        '_page': '$page',
        '_size': '100',
        'ver': '2',
      },
      connected: connected,
    );
    if (data is! Map || data['list'] is! List) {
      throw const FormatException('网盘目录为空');
    }
    return (data['list'] as List).whereType<Map>().toList();
  }

  // Re-list the directory using a current session on demand. Never reuse a
  // movie URL for another file. Only read bounded text, never extract archives.
  static Future<({String name, String text})?> _readChinese(
    String id, String pass, String parent, int page, String movieId,
    String movieName, int length, OriginalWork work,
  ) async {
    final client = cloudClient();
    try {
      Future<({String name, String text})?> read() async {
        final token = await _token(client, id, pass, true);
        final rows = await _list(client, id, token, parent, true, page: page);
        if (!rows.any(
          (row) =>
              row['fid'] == movieId &&
              row['file_name'] == movieName &&
              row['size'] == length,
        )) {
          return null;
        }
        final files = rows.where((e) => e['dir'] != true).toList();
        final folder = rows.where((e) => e['dir'] == true && e['fid'] is String &&
            RegExp(r'^(?:字幕|中文字幕|外挂字幕|subs?|subtitles?)$',caseSensitive:false)
                .hasMatch('${e['file_name']}')).firstOrNull;
        if (folder != null) {
          files.addAll(await _list(client,id,token,folder['fid'] as String,true));
        }
        for (final row in cloudSubtitleCandidates(work,movieName,files).take(2)) {
          try {
            final grant = await _grant(client,id,token,row,true);
            final source = CloudOrigin(CloudMedia(Uri.parse('naku-cloud:subtitle'),
                service,grant.length,(_) async => grant,
                authorizeFirstHop:authorizeDownload));
            final response = await source.range(client,0,grant.length);
            final bytes = BytesBuilder(copy:false);
            await for (final part in response.timeout(const Duration(seconds: 2))) {
              if (bytes.length + part.length > grant.length) return null;
              bytes.add(part);
            }
            if (bytes.length != grant.length) continue;
            final text = CinemaOnlineSubtitles.decodeSubtitle(bytes.takeBytes());
            if (cinemaVerifiedChineseDialogue(text)) {
              return (name:row['file_name'] as String,text:text);
            }
          } on QuarkRequestError {
            return null;
          } on FormatException {
            continue;
          }
        }
        return null;
      }
      return await read().timeout(const Duration(seconds:6));
    } on Exception {
      return null;
    } finally {
      client.close(force:true);
    }
  }

  static Future<CloudGrant> _grant(
    HttpClient client,
    String id,
    String token,
    Map entry,
    bool connected,
  ) async {
    final fid = entry['fid'];
    final updates = <Cookie>[];
    final result = await _api(
      client,
      'file/download',
      renewed: updates,
      query: {'entry': 'ft'},
      connected: connected,
      data: {
        'pwd_id': id,
        'stoken': token,
        'fids': [fid],
        'fids_token': [entry['share_fid_token']],
      },
    );
    final rows = result is Map
        ? result['list'] ?? result['files'] ?? [result]
        : result;
    if (rows is! List) throw const FormatException('未获原文件读取授权');
    final row = rows
        .whereType<Map>()
        .where((e) => e['fid'] == fid)
        .singleOrNull;
    final url = Uri.tryParse(row?['download_url']?.toString() ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        url.port != 443 ||
        !servesFile(url) ||
        row?['size'] != null && row?['size'] != entry['size']) {
      throw const FormatException('原文件已变更');
    }
    if (updates.isNotEmpty && servesFile(url)) _renewals[url] = updates;
    return (
      url: url,
      length: entry['size'] as int,
      version: jsonEncode([id, fid, entry['updated_at'], entry['md5']]),
    );
  }

  /// Prove that the granted object really supports seeking. Do not offer
  /// redirects to login, anti-hotlink HTML or an expired grant as a movie.
  static bool mediaHeader(List<int> bytes) {
    if (bytes.length < 12) return false;
    if (bytes[0] == 0x1a &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xdf &&
        bytes[3] == 0xa3) {
      return true;
    }
    return const {
      'ftyp',
      'moov',
      'wide',
      'free',
      'mdat',
      'skip',
    }.contains(String.fromCharCodes(bytes, 4, 8));
  }

  static bool _supplementHeader(List<int> bytes) =>
      bytes.length >= 12 &&
      (String.fromCharCodes(bytes, 0, 4) == '.RMF' ||
          String.fromCharCodes(bytes, 0, 4) == 'RIFF' &&
              String.fromCharCodes(bytes, 8, 12) == 'AVI ');

  static CinemaVideoMetadata? supplementMetadata(Uint8List bytes) {
    if (!_supplementHeader(bytes)) return cinemaVideoMetadata(bytes);
    final data = ByteData.sublistView(bytes);
    String tag(int pos) => String.fromCharCodes(bytes, pos, pos + 4);
    // Read a RealVideo MDPR, walking bounded, size-prefixed RM objects and
    // both length-prefixed strings. Do not match VIDO in comments or audio.
    if (tag(0) == '.RMF') {
      var at = 0;
      for (var i = 0; i < 128 && at + 10 <= bytes.length; i++) {
        final n = data.getUint32(at + 4), end = at + n;
        if (n < 10 || end > bytes.length || tag(at) == 'DATA') return null;
        if (tag(at) == 'MDPR' && n >= 62 && data.getUint16(at + 8) == 0) {
          var p = at + 40;
          p += bytes[p] + 1;
          if (p >= end) return null;
          p += bytes[p] + 1;
          if (p + 20 > end) return null;
          final len = data.getUint32(p);
          p += 4;
          if (len >= 16 &&
              p + len <= end &&
              tag(p + 4) == 'VIDO' &&
              const {'RV10', 'RV20', 'RV30', 'RV40'}.contains(tag(p + 8))) {
            final w = data.getUint16(p + 12), h = data.getUint16(p + 14);
            if (w > 0 && h > 0) return CinemaVideoMetadata(w, h, tag(p + 8));
          }
        }
        at = end;
      }
      return null;
    }
    // AVI stream dimensions must come from BITMAPINFOHEADER in a video
    // stream list. RIFF sizes are little-endian and chunks are word-aligned.
    int le(int p) => data.getUint32(p, Endian.little);
    CinemaVideoMetadata? walk(int at, int limit, int level) {
      var video = false;
      for (var i = 0; i < 256 && at + 8 <= limit; i++) {
        final type = tag(at);
        final n = le(at + 4), start = at + 8, end = start + n;
        if (end > limit) return null;
        if (type == 'LIST' &&
            n >= 4 &&
            level < 2 &&
            tag(start) == (level == 0 ? 'hdrl' : 'strl')) {
          final found = walk(start + 4, end, level + 1);
          if (found != null) return found;
        } else if (level == 2 && type == 'strh') {
          video = n >= 48 && tag(start) == 'vids';
        } else if (level == 2 &&
            video &&
            type == 'strf' &&
            n >= 40 &&
            le(start) >= 40 &&
            le(start) <= n &&
            data.getUint16(start + 12, Endian.little) == 1) {
          final w = data.getInt32(start + 4, Endian.little);
          final h = data.getInt32(start + 8, Endian.little).abs();
          if (w > 0 && h > 0) return CinemaVideoMetadata(w, h, tag(start + 16));
        }
        at = end + (n & 1);
      }
      return null;
    }

    return walk(12, (le(4) + 8).clamp(0, bytes.length), 0);
  }

  static Future<bool> _probe(
    HttpClient client,
    CloudGrant grant,
    QuarkFile file, {
    required bool reopening,
  }) async {
    final detail = Platform.isMacOS &&
        !const bool.fromEnvironment('NAKU_MINI') && !file.supplemental;
    ({int offset, Uint8List data})? tail;
    final origin = CloudOrigin(
      CloudMedia(
        Uri.parse('naku-cloud:sample'),
        service,
        grant.length,
        (_) async => grant,
        authorizeFirstHop: authorizeDownload,
        segmented: detail,
      ),
    );
    // Match the first playback lane. A fast initial burst is not a sustained rate.
    const span = 1 << 20;
    final n = grant.length < span ? grant.length : span;
    final response = await origin.range(client, 0, n);
    final tag = response.headers.value(HttpHeaders.etagHeader);
    Future<Uint8List> read(int start, int end) async {
      final bytes = BytesBuilder(copy: false);
      final part = await origin.range(client, start, end);
      await for (final chunk in part.timeout(const Duration(seconds: 4))) {
        if (chunk.length > end - start - bytes.length) {
          throw const FormatException('视频分段越界');
        }
        bytes.add(chunk);
      }
      final data = bytes.takeBytes();
      if (detail && data.length == end-start &&
          data.length <= 96 << 10 && start > CloudHead.limit) {
        tail = (offset: start, data: data);
      }
      return data;
    }

    final head = BytesBuilder();
    // The range request can take up to eight seconds. On a previously
    // verified lead let the single in-flight MP4 tail range finish instead
    // of discarding its result halfway through the transport deadline.
    final index = file.supplemental
        ? null
        : QuarkMp4Probe(
            file.size,
            read,
            budget: Duration(seconds: reopening ? 8 : 4),
          );
    var started = false;
    final slow = await slowStream(
      response.map((chunk) {
        final left = CloudHead.limit - head.length;
        if (left > 0) {
          head.add(chunk.length <= left ? chunk : chunk.sublist(0, left));
          if (index != null && !started && head.length >= 64) {
            started = true;
            // Only the container header is needed to locate a tail index.
            final bytes = head.toBytes();
            index.start(bytes.length <= 4096
                ? bytes
                : Uint8List.sublistView(bytes, 0, 4096));
          }
        }
        return chunk;
      }),
      n,
      // Once the track is known, a slow range can start preparing the
      // decoder immediately. Unknown headers keep the full probe window.
      supplemental: file.supplemental,
      hasTrack: () {
        file.checkVideo(head.toBytes());
        return file.video != null;
      },
    );
    final prefix = head.takeBytes();
    file.checkVideo(prefix);
    if (index == null) {
      await file.verifySupplement(prefix, read);
    } else {
      file.video ??= await index.finish(prefix);
    }
    file.head = CloudHead.capture(grant, tag, prefix);
    if (detail && !slow && file.head != null && file.verifiedSize.isNotEmpty) {
      CinemaDetailCloudWarmup.register(file.head!, origin, prefix, mp4: tail);
    }
    return slow;
  }

  /// The first-byte delay can come from a cold connection. Measure only
  /// subsequent payload; never promote a fast header to stable 4K.
  static Future<bool> slowStream(
    Stream<List<int>> stream,
    int length, {
    Duration budget = const Duration(milliseconds: 1300),
    bool Function()? hasTrack,
    bool supplemental = false,
  }) async {
    final watch = Stopwatch();
    final header = <int>[];
    var bytes = 0, initial = 0;
    await for (final chunk in stream.timeout(const Duration(seconds: 4))) {
      if (bytes + chunk.length > length) {
        throw const FormatException('分段过大');
      }
      bytes += chunk.length;
      if (!watch.isRunning) {
        header.addAll(chunk.take(12 - header.length));
        if (header.length < 12) continue;
        if (!mediaHeader(header) &&
            !(supplemental && _supplementHeader(header))) {
          throw const FormatException('未读到视频文件');
        }
        initial = bytes;
        watch.start();
      } else if (watch.elapsed >= budget ||
          watch.elapsedMilliseconds >= 350 &&
              (bytes - initial) * 8 < 4 * watch.elapsedMicroseconds &&
              hasTrack?.call() == true) {
        return true;
      }
      if (bytes >= 512 << 10) {
        // Conservative slow signal only. A fast sample is not a guarantee.
        return initial < 128 << 10 &&
            (bytes - initial) * 8 < 12 * watch.elapsedMicroseconds;
      }
    }
    if (bytes != length || !watch.isRunning) {
      throw const FormatException('视频分段不完整');
    }
    return false;
  }

  static final _episodeExtras = RegExp(
    r'特别篇|特別篇|番外|彩蛋|附录|附錄|特辑|特輯|幕后|幕後|花絮|预览|解说|解說|评论音轨|片段|精彩集锦|剪辑|抢先看|'
    r'(?<![a-z])(?:specials?|sp|bonus|clips?|behind[ ._-]the[ ._-]scenes|interviews?|deleted[ ._-]scenes?|making[ ._-]of|teasers?|recaps?|previews?)(?![a-z])',
    caseSensitive: false,
  );
  static final _memberExt = RegExp(
    r'\.(?:mkv|mov|mp4|m4v)$',
    caseSensitive: false,
  );
  static final _bareNumber = RegExp(r'^\[?(\d{1,3})\]?(?=[ ._-])');

  /// Folder coverage is a ranking hint only. Read the current listing once,
  /// without opening or requesting any other episode. A different episode
  /// will need its own identity, media probe and current grant on playback.
  static Set<int> _seasonCoverage(
    OriginalWork work,
    List<Map> rows,
    String folder,
    String listing,
    int limitGB,
    Set<String> visited, {
    CloudSeasonMembers? completePage,
  }) {
    final episodes = <int>{};
    if (work.names.isEmpty ||
        _episodeExtras.hasMatch(folder) ||
        originalExcludedRelease(folder) ||
        cloudLowerRendition(folder, directory: true) &&
            !cinemaBluRayMember(folder, listing: listing)) {
      return episodes;
    }
    final scope = originalEpisode(folder.split('/').last).season;
    if (scope != null && scope != work.season) return episodes;
    final seen = <String>{};
    final siblings = <String>[];
    final candidates = <String>[];
    for (final row in rows) {
      final fid = row['fid'], name = row['file_name'], size = row['size'];
      if (row['dir'] == true ||
          fid is! String ||
          fid.isEmpty ||
          visited.contains(fid) ||
          !seen.add(fid) ||
          name is! String ||
          name.length > 512 ||
          name.contains(RegExp(r'[/\\\x00-\x1f]')) ||
          !_memberExt.hasMatch(name) ||
          _episodeExtras.hasMatch(name) ||
          originalExcludedRelease(name)) {
        continue;
      }
      siblings.add(name);
      if (size is! int || !acceptsSize(size, limitGB: limitGB)) continue;
      final file = QuarkFile(
        '$folder/$name',
        size,
        int.tryParse('${row['video_width']}') ?? 0,
        int.tryParse('${row['video_height']}') ?? 0,
        limitGB: limitGB,
        listingTitle: listing,
      );
      // An unverified share label alone cannot establish UHD coverage.
      if (file.eligible(tagged: false)) candidates.add(name);
    }
    final members = completePage?.subset(siblings);
    for (final name in candidates) {
      final coordinate = originalEpisode(name);
      final number =
          coordinate.episode ??
          cloudNamedEpisodeNumber(work,name) ??
          int.tryParse(_bareNumber.firstMatch(name)?[1] ?? '');
      if (number == null ||
          number < 1 ||
          work.episodeCount > 0 && number > work.episodeCount ||
          coordinate.season != null && coordinate.season != work.season ||
          episodes.contains(number)) {
        continue;
      }
      final target = OriginalWork(
        names: work.names,
        years: work.years,
        season: work.season,
        episode: number,
        episodeCount: work.episodeCount,
      );
      final raw = '$folder/$name';
      final path = cinemaBluRayMember(raw, listing: listing)
          ? cinemaBluRayIdentity(raw) : raw;
      if (target.matchRelease(path.split('/').last, tagged4K: true) == false ||
          cloudScopedEpisode(target, path, tagged: true) ||
          cloudFolderIdentity(target, path, listing: listing) ==
              CloudFolderIdentity.exact ||
          members != null &&
              cloudListedEpisode(
                target,
                path,
                listing: listing,
                siblings: members,
              )) {
        episodes.add(number);
      }
    }
    return episodes;
  }

  // A collection may group titles into years and decades. Such labels only
  // guide traversal; the individual film still has to match independently.
  static final _yearShelf = RegExp(
    r'^(?:电影[ ._-]*)?((?:18|19|20)\d\d)\s*(年代|年|s)?$',
    caseSensitive: false,
  );

  static bool _onShelf(String name, OriginalWork? work) {
    if (work == null || work.years.isEmpty) return false;
    final shelf = _yearShelf.firstMatch(name.trim());
    if (shelf == null) return false;
    final year = shelf[1]!;
    if (shelf[2] == null || shelf[2] == '年') return work.years.contains(year);
    return year.endsWith('0') &&
        work.years.any((y) => y.startsWith(year.substring(0, 3)));
  }

  // A page can contain more labelled editions than the grant budget. Give
  // concrete UHD dimensions the first chance, without trusting them for
  // playback or changing the relative order within either group.
  static Iterable<Map> _probeOrder(List<Map> rows) {
    final wide = <Map>[], namedUhd = <Map>[], remaining = <Map>[];
    final seen = <String>{};
    for (final row in rows) {
      final fid = row['fid'];
      if (fid is String && seen.add(fid) && row['dir'] != true &&
          QuarkFile.isOriginalFrame(
            int.tryParse('${row['video_width']}') ?? 0,
            int.tryParse('${row['video_height']}') ?? 0,
          )) {
        wide.add(row);
      } else if (row['dir'] != true && row['file_name'] is String &&
          originalQualityLabel(row['file_name'] as String)) {
        namedUhd.add(row);
      } else {
        remaining.add(row);
      }
    }
    return wide.followedBy(namedUhd).followedBy(remaining);
  }

  /// A public listing is not a grant. A file may be shown in the share
  /// panel before login, but cannot enter the 4K race without a download URL.
  static Future<void> inspect(
    HttpClient client,
    Uri link,
    String pass, {
    required bool connected,
    bool supplemental = false,
    bool reopening = false,
    bool played = false,
    int limitGB = defaultLimitGB,
    void Function(int bytes)? sizeSkipped,
    required bool Function(String path) matches,
    CloudFolderIdentity Function(String path)? folderIdentity,
    bool Function(String path, Iterable<String> siblings)? listedEpisode,
    required bool Function(String path) plausible,
    required bool tagged,
    required bool Function(String name) related,
    int? season,
    OriginalWork? requestedWork,
    String listingTitle = '',
    void Function(Set<int> episodes)? seasonEpisodes,
    required bool collection,
    required void Function(QuarkFile) lower,
    required bool Function() live,
    required void Function(QuarkFile) found,
    bool Function(String digest, int length)? alreadyChecked,
    void Function(String digest, int length)? markReadable,
  }) async {
    if (supplemental && (!connected || requestedWork == null)) return;
    if (link.host != 'pan.quark.cn' ||
        link.pathSegments.length < 2 ||
        link.pathSegments.first != 's') {
      return;
    }
    final id = link.pathSegments[1];
    if (!RegExp(r'^[\w-]{5,64}$').hasMatch(id) || pass.length > 64) return;
    final code = pass.isNotEmpty ? pass : link.queryParameters['pwd'] ?? '';
    final token = await _token(client, id, code, connected);
    final queue = <({String key, String path, int page, _DirectoryRank rank})>[
      (key: '0', path: '', page: 1, rank: _DirectoryRank.exact),
    ];
    // Only reorder folders reached via a fresh parent listing. Never reuse
    // old path metadata, an expired token or the previous episode's grant.
    final scopeKey = jsonEncode([id,season,supplemental,requestedWork?.imdbId,
      requestedWork?.doubanId, requestedWork?.keys.toList()?..sort()]);
    final preferred = CloudReadHints.instance.lookupDirectory(scopeKey,DateTime.now());
    final suspects = <QuarkFile>[];
    final fileIds = <String>{};
    final reportedEpisodes = <int>{};
    final visited = <String>{};
    int count = 0, attempts = 0, discs = 0;
    while (live() &&
        queue.isNotEmpty &&
        visited.length < 12 &&
        count < 3 &&
        attempts < 6) {
      final preferredIndex = preferred == null ? -1 : queue.indexWhere(
          (entry) => entry.key == preferred.folder && entry.page <= preferred.page);
      // Compare all pending branches, not only siblings on the latest page.
      // Within a tier the provider's original order is preserved.
      var next = preferredIndex;
      if (next < 0) {
        next = 0;
        for (var i = 1; i < queue.length; i++) {
          if (queue[i].rank.index < queue[next].rank.index) next = i;
        }
      }
      final folder = queue.removeAt(next);
      if (!visited.add('${folder.key}/${folder.page}')) continue;
      final rows = await _list(
        client,
        id,
        token,
        folder.key,
        connected,
        page: folder.page,
      );
      if (!live()) return;
      final completePage = folder.page == 1 && rows.length < 100;
      late final members = CloudSeasonMembers(rows.where((e) => e['dir'] != true)
          .map((e) => e['file_name']).whereType<String>());
      if (seasonEpisodes != null &&
          requestedWork != null &&
          season != null &&
          requestedWork.season == season &&
          requestedWork.show == null) {
        final episodes = _seasonCoverage(
          requestedWork,
          rows,
          folder.path,
          listingTitle,
          limitGB,
          fileIds,
          completePage: completePage ? members : null,
        );
        episodes.removeAll(reportedEpisodes);
        if (episodes.isNotEmpty) {
          reportedEpisodes.addAll(episodes);
          seasonEpisodes(Set.unmodifiable(episodes));
        }
      }
      if (rows.length >= 100 && folder.page < 4) {
        queue.add((
          key: folder.key,
          path: folder.path,
          page: folder.page + 1,
          rank: _DirectoryRank.nextPage,
        ));
      }
      late final oneMember = completePage &&
          rows.where((entry) => entry['dir'] != true &&
              RegExp(r'\.(?:mkv|mp4|m4v|mov|avi|wmv|m2ts|ts|iso|webm)$', caseSensitive: false)
                  .hasMatch('${entry['file_name']}')).take(2).length == 1;
      final splitFiles = <String, QuarkFile>{};
      late final splitPairs = cloudSupplementPairs(members);
      final parentRelated = folder.path.isNotEmpty && related(folder.path);
      for (final row in supplemental ? rows : _probeOrder(rows)) {
        if (!live() || count >= 3 || attempts >= 6) return;
        final fid = row['fid'], name = row['file_name'], size = row['size'];
        if (fid is! String ||
            !fileIds.add(fid) ||
            name is! String ||
            name.contains(RegExp(r'[/\\\x00-\x1f]')) ||
            name == '.' ||
            name == '..') {
          continue;
        }
        final path = '${folder.path}/$name';
        if (row['dir'] == true) {
          if ((supplemental || !cloudLowerRendition(name, directory: true) ||
                  cinemaBluRayMember(path, listing: listingTitle)) &&
              !RegExp(
                r'花絮|预告|^(?:字幕|subs?|subtitles?|extras?|samples?)$',
                caseSensitive: false,
              ).hasMatch(name)) {
            final relevant = related(name);
            final scope = season == null ? null : originalEpisode(name).season;
            final desired = scope != null && scope == season;
            final shelf = collection && _onShelf(name, requestedWork);
            if (collection && rows.length > 4 &&
                !relevant && !parentRelated && !desired && !shelf) {
              continue;
            }
            final uhd = originalQualityLabel(name);
            final _DirectoryRank rank;
            if (scope != null && !desired) {
              rank = _DirectoryRank.otherSeason;
            } else if (desired && (relevant || parentRelated) ||
                relevant && season == null &&
                    requestedWork?.matchRelease(name, tagged4K: true) == false) {
              rank = _DirectoryRank.exact;
            } else if (desired || relevant && uhd) {
              rank = _DirectoryRank.directed;
            } else if (relevant || shelf || parentRelated && uhd) {
              rank = _DirectoryRank.related;
            } else {
              rank = uhd || parentRelated
                  ? _DirectoryRank.rendition
                  : _DirectoryRank.generic;
            }
            queue.add((key: fid, path: path, page: 1, rank: rank));
          }
          continue;
        }
        // Directory totals do not constrain episodes. Never request a grant
        // or spend a probe slot on a member above the chosen limit.
        if (size is! int ||
            !acceptsSize(size, limitGB: limitsGB.last) ||
            !(supplemental
                ? cloudSupplementalMember(name)
                : _memberExt.hasMatch(name)) ||
            originalExcludedRelease(name)) {
          continue;
        }
        if (supplemental && !cloudSupplementalFeature(requestedWork!, path)) {
          continue;
        }
        final split = supplemental ? cloudSupplementPart(name) : null;
        if (split != null &&
            (!completePage || !splitPairs.contains(split.pair))) {
          continue;
        }
        final width = row['video_width'], height = row['video_height'];
        final info = QuarkFile(
          path,
          size,
          int.tryParse('$width') ?? 0,
          int.tryParse('$height') ?? 0,
          limitGB: limitGB,
          supplemental: supplemental,
          supplementPart: split?.number,
          listingTitle: collection ? '' : listingTitle,
        );
        // Some exact, dated releases have neither a quality label nor directory
        // dimensions. They are probe candidates only, never inferred as UHD.
        final exact = matches(path);
        if (!exact &&
            folderIdentity != null &&
            size >= (supplemental ? 64 << 20 : 1000000000)) {
          final folderMatch = folderIdentity(path);
          if (folderMatch != CloudFolderIdentity.none) {
            info.matchFolder(folderMatch, oneMember: oneMember);
          } else if (listedEpisode != null && completePage) {
            if (listedEpisode(path, members)) {
              // A season pack normally has many files. Count only the
              // requested coordinate, still requiring an actual UHD track.
              final unique = members.uniqueEpisode(name);
              info.matchFolder(CloudFolderIdentity.exact, oneMember: unique);
            }
          }
        }
        final identified = exact || info.folderBased;
        if (supplemental && (!identified || !info.supplementCandidate)) {
          continue;
        }
        if (!acceptsSize(size, limitGB: limitGB)) {
          if (identified &&
              (supplemental || info._resolutionCandidate(tagged: tagged))) {
            sizeSkipped?.call(size);
          }
          continue;
        }
        final blind =
            !supplemental &&
            connected &&
            info.canInspectUnlabelled &&
            identified;
        if (!supplemental && !info.eligible(tagged: tagged) && !blind) {
          if (width is int &&
              width > 0 &&
              width < 3840 &&
              height is int &&
              height > 0 &&
              height < 2160) {
            lower(info);
          }
          continue;
        }
        if (!identified) {
          if (!collection &&
              info.wide &&
              size >= 1000000000 &&
              plausible(path)) {
            suspects.add(info..needsIdentity = true);
          }
          continue;
        }
        final raw = row['md5'];
        final digest =
            raw is String && RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(raw)
            ? raw.toLowerCase()
            : '';
        if (digest.isNotEmpty && alreadyChecked?.call(digest, size) == true) {
          continue;
        }
        // Leave room for a later UHD rendition in a sibling directory.
        final disc = info.discSource && !info.wide && !originalQualityLabel(name);
        if (disc && discs >= 2) continue;
        if (disc) discs++;
        attempts++;
        if (connected) {
          try {
            final initial = await _grant(client, id, token, row, true);
            if (!live()) return;
            try {
              info.slow = await _probe(client, initial, info, reopening: reopening);
            } on Exception catch (e) {
              // Only a previously displayed directory gets a second chance
              // on a dropped read. Never repeat grants or override a denial.
              if (!played || !live() || (e is! SocketException &&
                  e is! TimeoutException && e is! HttpException)) {
                rethrow;
              }
              info.slow = await _probe(client, initial, info, reopening: true);
            }
            if (!live()) return;
            if (supplemental) {
              if (!info.verifiedSupplement || info.manualOnly) continue;
            } else if (info.video == null && info.width < 3840 && info.height == 2160) {
              // A cropped directory entry must prove the track before use.
              continue;
            } else if (info.video == null && info.discSource && !info.wide) {
              // A directory label or width cannot establish Blu-ray playback.
              continue;
            } else if (info.belowUhd && !info.bluRay1080) {
              lower(
                QuarkFile(path, size, info.video!.width, info.video!.height),
              );
              continue;
            }
            if (blind && info.video == null && !info.eligible(tagged: tagged)) {
              continue;
            }
            if (digest.isNotEmpty) markReadable?.call(digest, size);
            if (Platform.isMacOS && !const bool.fromEnvironment('NAKU_MINI') &&
                requestedWork != null && requestedWork.show == null &&
                !info.manualOnly && rows.any(isCloudSubtitleEntry)) {
              final parent = folder.key;
              final page = folder.page;
              info.localChineseSubtitle = () => _readChinese(
                  id,code,parent,page,fid,name,size,requestedWork);
            }
            CloudGrant? grant = initial;
            info.resolve = (http) async {
              final first = grant;
              grant = null;
              if (first != null) return first;
              final renewed = await _token(http, id, code, true);
              final files = await _list(
                http,
                id,
                renewed,
                folder.key,
                true,
                page: folder.page,
              );
              final same = files
                  .where(
                    (e) =>
                        e['fid'] == fid &&
                        e['size'] == size &&
                        e['file_name'] == name,
                  )
                  .singleOrNull;
              if (same == null) throw const FormatException('分享文件已变更');
              return _grant(http, id, renewed, same, true);
            };
          } on QuarkRequestError catch (e) {
            info.blocked = e.code;
          } on Exception {
            info.blocked = -1;
          }
        }
        if (live() && info.resolve != null && info.video != null && split == null) {
          CloudReadHints.instance.rememberDirectory(scopeKey,folder.key,folder.page,DateTime.now());
        }
        if (split != null && info.resolve != null) {
          final other = splitFiles.remove(split.pair);
          if (other == null) {
            splitFiles[split.pair] = info;
            continue;
          }
          if (other.supplementPart == info.supplementPart || !live()) continue;
          found(other.supplementPart == 1 ? other : info);
          found(other.supplementPart == 2 ? other : info);
          count += 2;
          continue;
        }
        if (!connected || info.resolve != null) count++;
        if (live() &&
            (!blind || info.video != null || info.eligible(tagged: tagged))) {
          found(info);
        }
      }
    }
    if (live() && count == 0 && suspects.length == 1 && queue.isEmpty) {
      found(suspects.single);
    }
  }
}

class QuarkFile {
  QuarkFile(
    this.path,
    this.size,
    this.width,
    this.height, {
    this.limitGB = CinemaQuarkDrive.defaultLimitGB,
    this.supplemental = false,
    this.supplementPart,
    this.listingTitle = '',
  });
  final String listingTitle;
  late final bool discSource = !supplemental &&
      cinemaBluRayMember(path, listing: listingTitle);
  bool get bluRay1080 {
    final track = video;
    return discSource && track != null && track.dvProfile != 5 &&
        cinemaBluRayFrame(track.width, track.height);
  }
  final int limitGB;
  final bool supplemental;
  final int? supplementPart;
  final String path;
  final int size, width, height;
  CloudHead? head;
  CinemaVideoMetadata? video;
  void checkVideo(Uint8List bytes) {
    _rangeChecked = false;
    video = supplemental
        ? CinemaQuarkDrive.supplementMetadata(bytes)
        : cinemaVideoMetadata(bytes);
  }
  // Academy-ratio transfers are often cropped to the active image area.
  // Keep the true dimensions. A portrait file or a 1440p rip does not qualify.
  static bool isOriginalFrame(int w, int h) =>
      cinemaUhdFrame(w, h);
  bool get belowUhd =>
      video != null && !isOriginalFrame(video!.width, video!.height);
  bool _rangeChecked = false;
  bool get supplementCandidate =>
      supplemental &&
      !_manual &&
      size >= 1 << 20 &&
      !originalExcludedRelease(path);
  bool get _supplementTrack =>
      video != null &&
      video!.width >= 240 &&
      video!.width <= 8192 &&
      video!.height >= 144 &&
      video!.height <= 4320 &&
      video!.dvProfile != 5;
  bool get verifiedSupplement =>
      supplementCandidate && _rangeChecked && _supplementTrack;
  String get verifiedSize =>
      video == null || (supplemental ? !verifiedSupplement : belowUhd && !bluRay1080)
      ? ''
      : '${video!.width}×${video!.height}';

  /// Require a real, supported video track and a byte range away from the
  /// prefix. The provider's directory dimensions and a 200 response are not
  /// enough. This proves random reads, not decoded frames or seek latency.
  Future<void> verifySupplement(
    Uint8List prefix,
    Future<Uint8List> Function(int start, int end) read,
  ) async {
    _rangeChecked = false;
    if (!supplementCandidate ||
        !CinemaQuarkDrive.acceptsSize(size, limitGB: limitGB) ||
        !CinemaQuarkDrive.mediaHeader(prefix) &&
            !CinemaQuarkDrive._supplementHeader(prefix)) {
      return;
    }
    checkVideo(prefix);
    Future<Uint8List> exact(int start, int end) async {
      final bytes = await read(start, end);
      if (bytes.length != end - start) {
        throw const FormatException('视频分段不完整');
      }
      return bytes;
    }

    // Older MP4 encodes often have a large or trailing moov. Follow declared
    // top-level box offsets. Never fetch the intervening media to locate it.
    if (video == null &&
        ByteData.sublistView(prefix).getUint32(4) == 0x66747970) {
      var offset = 0, extraReads = 0, mediaEnd = -1;
      for (var i = 0; i < 24 && offset <= size - 8; i++) {
        final inPrefix = offset + 16 <= prefix.length;
        // Only follow a header outside the prefix after a real mdat box.
        if (!inPrefix && (mediaEnd < 0 || ++extraReads > 2)) break;
        final header = inPrefix
            ? prefix
            : await exact(offset, (offset + (32 << 10)).clamp(offset, size));
        final at = inPrefix ? offset : 0;
        final box = cinemaMp4Box(header, at, size - offset);
        if (box == null) break;
        if (box.type == 0x6d6f6f76) {
          if (box.size > 8 << 20) break;
          final bytes = BytesBuilder(copy: false);
          final end = (at + box.size).clamp(at, header.length);
          bytes.add(Uint8List.sublistView(header, at, end));
          if (bytes.length < box.size) {
            bytes.add(await exact(offset + bytes.length, offset + box.size));
          }
          checkVideo(bytes.takeBytes());
          break;
        }
        offset += box.size;
        if (box.type == 0x6d646174) mediaEnd = offset;
      }
    }
    if (!_supplementTrack) return;
    final middle = size ~/ 2;
    await exact(middle, middle + 4096);
    _rangeChecked = true;
  }
  bool get canInspectUnlabelled =>
      !supplemental &&
      CinemaQuarkDrive.acceptsSize(size, limitGB: limitGB) &&
      width == 0 &&
      height == 0 &&
      size >= 1000000000 &&
      !cloudLowerRendition(path) &&
      !originalExcludedRelease(path);
  CloudResolve? resolve;
  Future<({String name, String text})?> Function()? localChineseSubtitle;
  int? blocked;
  bool needsIdentity = false, slow = false;
  bool folderBased = false, _manual = false;
  bool get manualOnly => _manual || (folderBased && verifiedSize.isEmpty);
  void matchFolder(CloudFolderIdentity identity, {required bool oneMember}) {
    folderBased = identity != CloudFolderIdentity.none;
    _manual = folderBased && (!oneMember || identity != CloudFolderIdentity.exact);
  }
  bool get wide => height == 0 ? width >= 3840 : isOriginalFrame(width, height);
  bool eligible({required bool tagged}) =>
      !supplemental &&
      CinemaQuarkDrive.acceptsSize(size, limitGB: limitGB) &&
      _resolutionCandidate(tagged: tagged);
  bool _resolutionCandidate({required bool tagged}) {
    if (originalExcludedRelease(path)) return false;
    if (discSource && (cinemaBluRayFrame(width, height) ||
        width == 0 && height == 0 ||
        width == 1920 && height == 0 ||
        width == 0 && height == 1080)) {
      return true;
    }
    if (cloudLowerRendition(path)) {
      return false;
    }
    if (width > 0) return wide;
    if (height > 0 && height < 1440) return false;
    return tagged || originalQualityLabel(path);
  }

  String get status => needsIdentity
      ? '片名待核对'
      : switch (blocked) {
          23018 => '未获免转存权限',
          401 || 31001 => '请重新登录',
          null => resolve == null ? '需读取授权' : '',
          _ => '暂不可读取',
        };
}

Future<Object?> _parseDirectory(Uint8List bytes) {
  final transfer = TransferableTypedData.fromList([bytes]);
  return Isolate.run(() => jsonDecode(utf8.decode(transfer.materialize().asUint8List())));
}
