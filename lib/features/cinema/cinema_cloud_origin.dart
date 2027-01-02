import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:kazumi/services/network/macos_system_proxy.dart';

/// A seekable, byte-for-byte object. The decoder sees only the loopback view.
/// [end] is exclusive, including on retries.
abstract interface class CinemaRangeOrigin {
  Uri get uri;
  int get length;
  HttpClient client();
  Future<HttpClientResponse> range(HttpClient client, int start, int end);
}

bool cloudLoopback(Uri u) =>
    u.host == '127.0.0.1' || u.host == '::1' || u.host == 'localhost';

Uri cloudService(String input) {
  final u = Uri.tryParse(input.trim());
  if (u == null ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      !(u.scheme == 'https' || (u.scheme == 'http' && cloudLoopback(u)))) {
    throw const FormatException('请填写 HTTPS 或本机服务地址');
  }
  return u.replace(path: u.path.replaceFirst(RegExp(r'/+$'), ''));
}

HttpClient cloudClient() => HttpClient()
  ..autoUncompress = false
  ..maxConnectionsPerHost = 5
  ..connectionTimeout = const Duration(seconds: 5)
  ..findProxy = (uri) =>
      cloudLoopback(uri) ? 'DIRECT' : MacOSSystemProxy.findProxy(uri);

// Identify this app and the desktop API revision it understands. The
// provider grants access via the user's own signed-in WebKit session.
const quarkClient =
    'NAKUPlayer/4.3 (macOS; compatible; quark-cloud-drive/3.14.2)';

/// A provider may rotate a download grant but may never substitute a file.
typedef CloudGrant = ({Uri url, String version, int length});
typedef CloudResolve = Future<CloudGrant> Function(HttpClient client);

/// A short-lived handoff from a validated read to the first playback only.
/// Never persisted, shared across files, or counted as network throughput.
class CloudHead {
  CloudHead._(this._version, this._length, this._etag, this._data) {
    _expiry = Timer(const Duration(seconds: 20), () => _data = null);
  }
  static const limit = 384 << 10;
  final String _version, _etag;
  final int _length;
  late final Timer _expiry;
  Uint8List? _data;

  static CloudHead? capture(CloudGrant grant, String? tag, List<int> bytes) {
    if (tag == null ||
        !RegExp(r'^"[^"\x00-\x20\x7f]+"$').hasMatch(tag) ||
        grant.version.isEmpty ||
        bytes.isEmpty ||
        bytes.length > grant.length ||
        bytes.length > limit) {
      return null;
    }
    return CloudHead._(
      grant.version,
      grant.length,
      tag,
      Uint8List.fromList(bytes),
    );
  }
}

class CloudMedia {
  const CloudMedia(
    this.id,
    this.service,
    this.length,
    this.resolve, {
    this.authorization = '',
    this.authorizeFirstHop,
    this.slowAt,
    this.directorySize = '',
    this.verifiedSize = '',
    this.bluRay1080 = false,
    this.supplemental = false,
    this.supplementPart,
    this.manualOnly = false,
    this.segmented = false,
    this.selectionLimitGB,
    this.head,
    this.localChineseSubtitle,
    this.dvProfile,
  });
  final CloudHead? head;
  // These stay attached to a single validated grant, never the catalogue.
  final Future<({String name, String text})?> Function()? localChineseSubtitle;
  final int? dvProfile;
  final String authorization;
  final String directorySize;
  // A parsed video track. Independent from provider metadata and speed.
  final String verifiedSize;
  // A matching disc release with a measured Full HD video track.
  final bool bluRay1080;
  // The supplemental lane can offer any measured resolution, including SD.
  // It must never be merged into the 4K race or inherit its quality label.
  final bool supplemental;

  /// 1 and 2 designate independently validated upper/lower episode files.
  final int? supplementPart;
  // Ambiguous members of a matching directory require a user selection.
  final bool manualOnly;
  // Only opt in for read-only Quark grants that support random byte ranges.
  final bool segmented;
  // Called only at selection and initial open, never while streaming. An
  // index can revoke previously returned choices without stopping playback.
  final int Function()? selectionLimitGB;
  final DateTime? slowAt;
  // A ranking hint only. Distinct grants must never exchange file data.
  bool likelySamePayload(CloudMedia other) =>
      service == other.service &&
      length == other.length &&
      head != null &&
      head!._etag == other.head?._etag;

  bool limitedAt(DateTime now) =>
      slowAt != null && now.difference(slowAt!) < const Duration(minutes: 2);
  final Future<void> Function(HttpClientRequest request, Uri granted)?
  authorizeFirstHop;
  final Uri id, service;
  final int length;
  final CloudResolve resolve;
}

class CloudOrigin implements CinemaRangeOrigin {
  CloudOrigin(this.file);
  final CloudMedia file;
  @override
  Uri get uri => file.id;
  @override
  int get length => file.length;
  @override
  HttpClient client() => cloudClient();

  // Speculative reads require both a stable object version and a strong
  // HTTP validator. Every range still has to pass the same If-Range check.
  bool get canRepairGaps => file.segmented && (_version?.isNotEmpty ?? false) &&
      _etag != null && RegExp(r'^"[^"\x00-\x20\x7f]+"$').hasMatch(_etag!);

  // The current grant and its strong HTTP validator must both be known.
  String? get indexIdentity => indexIdentityFor(file.id);
  String? indexIdentityFor(Uri id) => !canRepairGaps || _current == null ||
          id.hasQuery || id.hasFragment || id.userInfo.isNotEmpty
      ? null
      : jsonEncode([file.service.host, id.toString(), length, _version, _etag]);

  // Repeatedly short bodies may still have valid 206 headers. Replace the
  // delivery URL only, never the expected object version or strong validator.
  // Concurrent slices share one renewal and the provider's back-off.
  final _stallRenewal = Stopwatch();
  bool renewStalledGrant() {
    if (!canRepairGaps || _current == null || _pending != null ||
        retryAfter > Duration.zero ||
        _stallRenewal.isRunning &&
            _stallRenewal.elapsed < const Duration(seconds: 30)) {
      return false;
    }
    _stallRenewal..reset()..start();
    _current = null;
    return true;
  }

  CloudGrant? _current;
  Future<CloudGrant>? _pending;
  String? _version, _etag;

  Future<Uint8List?> takeHead(HttpClient client, int maxBytes) async {
    final head = file.head;
    if (head == null ||
        head._data == null ||
        maxBytes <= 0 ||
        _current != null) {
      return null;
    }
    _checkBackoff();
    final grant = await (_pending ??= _refresh(client));
    final data = head._data;
    if (data == null) return null;
    head._data = null;
    head._expiry.cancel();
    if (grant.version != head._version ||
        grant.length != head._length ||
        (_etag != null && _etag != head._etag)) {
      return null;
    }
    _etag = head._etag;
    return data.length <= maxBytes
        ? data
        : Uint8List.sublistView(data, 0, maxBytes);
  }

  // Share the cool-down with new decoder requests for this same object,
  // including a new CloudOrigin if the player reopens the edition.
  static final _blocked = Expando<DateTime>();
  int _failures = 0;
  void _coolDown(HttpHeaders headers, {bool limited = false}) {
    final retry = headers.value(HttpHeaders.retryAfterHeader);
    final seconds = int.tryParse(retry ?? '');
    final now = DateTime.now();
    var until = now.add(Duration(seconds: limited ? 60 : 5));
    if (seconds != null && seconds >= 0) {
      until = now.add(Duration(seconds: seconds.clamp(1, 86400)));
    } else if (retry != null) {
      try {
        final date = HttpDate.parse(retry);
        if (date.isAfter(now)) until = date;
      } on FormatException {
        // Keep the default backoff.
      }
    }
    final previous = _blocked[file];
    if (previous == null || previous.isBefore(until)) _blocked[file] = until;
  }

  Duration get retryAfter {
    final left = _blocked[file]?.difference(DateTime.now());
    return left == null || left.isNegative ? Duration.zero : left;
  }

  void _checkBackoff() {
    if (retryAfter > Duration.zero) {
      throw const FormatException('网盘暂时限制读取');
    }
  }

  Future<CloudGrant> _refresh(HttpClient client) async {
    try {
      final next = await file
          .resolve(client)
          .timeout(const Duration(seconds: 7));
      if (next.length != length ||
          next.length <= 0 ||
          (_version != null && next.version != _version)) {
        throw const FormatException('网盘文件已变更');
      }
      _version = next.version;
      return _current = next;
    } finally {
      _pending = null;
    }
  }

  // An OpenList server can serve a file itself or sign a separate HTTPS
  // object URL. Never forward the API token or any cookies to that URL.
  bool _allowed(Uri target) {
    if (target.host.isEmpty ||
        target.userInfo.isNotEmpty ||
        target.hasFragment ||
        !['http', 'https'].contains(target.scheme)) {
      return false;
    }
    if (target.origin == file.service.origin) return true;
    if (target.scheme != 'https' ||
        cloudLoopback(target) ||
        target.host.endsWith('.local') ||
        target.host.endsWith('.localhost')) {
      return false;
    }
    final ip = InternetAddress.tryParse(target.host);
    if (ip == null) return true;
    final b = ip.rawAddress;
    return !ip.isLoopback &&
        !ip.isMulticast &&
        !ip.isLinkLocal &&
        (b.length == 4
            ? b.first != 0 &&
                  b.first != 10 &&
                  !(b.first == 172 && b[1] >= 16 && b[1] <= 31) &&
                  !(b.first == 192 && b[1] == 168)
            : b.first & 0xe0 == 0x20);
  }

  @override
  Future<HttpClientResponse> range(
    HttpClient client,
    int start,
    int end,
  ) async {
    if (start < 0 || end <= start || end > length) {
      throw const FormatException('网盘读取范围无效');
    }
    for (var refresh = 0; refresh < 2; refresh++) {
      _checkBackoff();
      final grant = _current ?? await (_pending ??= _refresh(client));
      var target = grant.url;
      for (var hop = 0; hop < 5; hop++) {
        _checkBackoff();
        if (!_allowed(target)) throw const FormatException('网盘地址无效');
        final request = await client.getUrl(target);
        request.followRedirects = false;
        if (hop == 0 && file.authorizeFirstHop != null) {
          try {
            await file.authorizeFirstHop!(request, grant.url);
          } catch (_) {
            request.abort();
            rethrow;
          }
        }
        if (file.authorization.isNotEmpty &&
            target.origin == file.service.origin &&
            target.path.startsWith('${file.service.path}/')) {
          request.headers.set(
            HttpHeaders.authorizationHeader,
            file.authorization,
          );
        }
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-${end - 1}');
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (_etag != null) {
          request.headers.set(HttpHeaders.ifRangeHeader, _etag!);
        }
        final response = await request.close().timeout(
          const Duration(seconds: 8),
          onTimeout: () {
            request.abort();
            throw TimeoutException('网盘分段读取超时');
          },
        );
        final headers = response.headers;
        final etag = headers.value(HttpHeaders.etagHeader);
        if (response.statusCode == 206 &&
            headers.value(HttpHeaders.contentRangeHeader) ==
                'bytes $start-${end - 1}/$length' &&
            (response.contentLength == -1 ||
                response.contentLength == end - start) &&
            (headers.value('content-encoding') ?? 'identity') == 'identity' &&
            (_etag == null || _etag == etag)) {
          if (etag != null && etag.startsWith('"')) _etag = etag;
          _failures = 0;
          return response;
        }
        await response.listen((_) {}).cancel();
        final redirect = headers.value('location');
        if (response.isRedirect && redirect != null) {
          target = target.resolve(redirect);
          continue;
        }
        if (refresh == 0 &&
            const {401, 403, 404, 410, 412}.contains(response.statusCode)) {
          if (identical(_current, grant)) _current = null;
          break;
        }
        if (response.statusCode == 429 ||
            response.statusCode >= 500 &&
                headers.value(HttpHeaders.retryAfterHeader) != null) {
          _coolDown(headers, limited: true);
          throw const FormatException('网盘暂时限制读取');
        }
        if (response.statusCode >= 500 && ++_failures >= 3) {
          _coolDown(headers);
          throw const FormatException('网盘暂时无法响应');
        }
        if (response.statusCode >= 500) throw const HttpException('网盘暂时无法响应');
        throw const FormatException('网盘分段或文件版本不一致');
      }
    }
    throw const FormatException('网盘链接不可用');
  }
}
