import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'cinema_models.dart';

/// A comparison key only. The actual URI (including its query order) is untouched.
String cinemaSourceUrlKey(String value) {
  final uri = requireHttpUrl(value);
  final params = uri.queryParametersAll;
  final names =
      params.keys
          .where((k) => !{'ac', 'pg', 'wd', 'ids', 't'}.contains(k))
          .toList()
        ..sort();
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path.replaceFirst(RegExp(r'/+$'), ''),
    queryParameters: names.isEmpty
        ? null
        : {for (final k in names) k: params[k]},
  ).toString();
}

class CinemaSourceImport {
  const CinemaSourceImport(
    this.sources,
    this.skipped, {
    this.reasons = const {},
    this.parts = const {},
    this.failed = const {},
  });
  final List<CinemaSource> sources;
  final int skipped;
  final Map<String, int> reasons;
  final Map<String, List<CinemaSource>> parts;
  final Set<String> failed;
}

/// Strip comments and trailing commas outside JSON strings. Never evaluate a script.
Object? _decode(String raw) {
  if (utf8.encode(raw).length > 2097152) {
    throw const FormatException('单份清单不能超过 2 MB');
  }
  final text = raw.replaceFirst(RegExp('^\ufeff'), '');
  try {
    return jsonDecode(text);
  } on FormatException {
    final out = StringBuffer();
    var quoted = false, escaped = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (quoted) {
        out.write(ch);
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == '"') {
          quoted = false;
        }
        continue;
      }
      if (ch == '"') quoted = true;
      if (ch == '/' && text.startsWith('//', i)) {
        while (i < text.length && !'\n\r'.contains(text[i])) {
          i++;
        }
        out.write(' ');
        continue;
      }
      if (ch == '/' && text.startsWith('/*', i)) {
        final j = text.indexOf('*/', i + 2);
        if (j < 0) throw const FormatException('清单注释不完整');
        i = j + 1;
        out.write(' ');
        continue;
      }
      out.write(ch);
    }
    final cleaned = out.toString().replaceAllMapped(
      RegExp(r'"(?:[^"\\]|\\.)*"|,(\s*[}\]])'),
      (m) => m[1] ?? m[0]!,
    );
    return jsonDecode(cleaned);
  }
}

bool _flag(Object? value) =>
    !const {'0', 'false'}.contains(value?.toString().trim().toLowerCase());

bool _local(String host) {
  final h = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (!h.contains('.') && !h.contains(':') ||
      h == 'localhost' ||
      h.endsWith('.local') ||
      h.endsWith('.localhost')) {
    return true;
  }
  final ip = InternetAddress.tryParse(h);
  if (ip == null) return false;
  if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return true;
  final b = ip.rawAddress;
  if (b.length == 16) return (b[0] & 0xe0) != 0x20;
  return b[0] == 0 ||
      b[0] == 10 ||
      b[0] == 127 ||
      b[0] >= 224 ||
      b[0] == 172 && b[1] >= 16 && b[1] <= 31 ||
      b[0] == 192 && b[1] == 168 ||
      b[0] == 100 && b[1] >= 64 && b[1] <= 127 ||
      b[0] == 198 && (b[1] == 18 || b[1] == 19);
}

Uri _public(String value) {
  final uri = requireHttpUrl(value);
  if (uri.userInfo.isNotEmpty || _local(uri.host) || uri.hasFragment) {
    throw const FormatException('请检查订阅地址');
  }
  return uri;
}

CinemaSourceImport parseCinemaSourceImport(String text) =>
    _parse(_decode(text));

CinemaSourceImport _parse(Object? raw, {bool allowUnsupported = false}) {
  Object? entries = raw;
  if (raw is Map) entries = raw['sources'] ?? raw['sites'] ?? raw['vod'];
  if (entries is Map) {
    entries = entries.entries
        .map(
          (e) => e.value is Map
              ? {'name': e.key, ...Map<String, dynamic>.from(e.value as Map)}
              : {'name': e.key, 'url': e.value},
        )
        .toList();
  }
  if (entries is! List || entries.length > 500) {
    throw const FormatException('需要 sources 或 sites 列表，单份最多 500 条');
  }
  final parsed = <CinemaSource>[], urls = <String>{}, reasons = <String, int>{};
  void skip(String s) => reasons[s] = (reasons[s] ?? 0) + 1;
  for (final e in entries) {
    try {
      if (e is! Map) {
        skip('格式错误');
        continue;
      }
      final type = e['type']?.toString().trim();
      final address = textValue(e['url'] ?? e['api'] ?? e['baseUrl']).trim();
      if ((e['kind'] != null && e['kind'] != 'maccms') ||
          type == '3' ||
          address.startsWith('csp_') ||
          RegExp(
            r'\.(jar|dex|js|py)(?:[?#]|$)',
            caseSensitive: false,
          ).hasMatch(address)) {
        skip('需插件');
        continue;
      }
      if (!const {null, '0', '1', '4'}.contains(type)) {
        skip('不支持的类型');
        continue;
      }
      final uri = _public(address);
      if (RegExp(
            r'(?:/at/xml(?:/|$)|\.xml$)',
            caseSensitive: false,
          ).hasMatch(uri.path) ||
          uri.queryParameters['at']?.toLowerCase() == 'xml') {
        skip('XML');
        continue;
      }
      if (!RegExp(
            r'/api(?:\.php)?/|/provide/vod',
            caseSensitive: false,
          ).hasMatch(uri.path) ||
          type == '4' && !uri.path.contains('/provide/vod')) {
        skip('非直连接口');
        continue;
      }
      final key = cinemaSourceUrlKey(address);
      if (urls.contains(key)) {
        skip('重复');
        continue;
      }
      final hdr = e['headers'] ?? e['header'];
      final headers = <String, String>{};
      if (hdr is Map) {
        for (final pair in hdr.entries) {
          final name = pair.key.toString(), value = pair.value.toString();
          if (!{
                'user-agent',
                'referer',
                'origin',
                'accept',
                'accept-language',
              }.contains(name.toLowerCase()) ||
              value.length > 1024) {
            continue;
          }
          headers[name] = value;
        }
      }
      final source = CinemaSource(
        id: 'import-${sha256.convert(utf8.encode(key)).toString().substring(0, 16)}',
        name: textValue(e['name'] ?? e['key'] ?? uri.host).trim(),
        kind: CinemaSourceKind.maccms,
        url: address,
        enabled: _flag(e['enabled']),
        searchable: _flag(e['searchable']),
        quickSearch: _flag(e['quickSearch']),
        changeable: _flag(e['changeable']),
        requestHeaders: headers,
      );
      source.validate();
      parsed.add(source);
      urls.add(key);
    } catch (_) {
      skip('地址或格式无效');
    }
  }
  if (parsed.isEmpty && !allowUnsupported) {
    throw FormatException(
      '无可用直连接口。${reasons.entries.map((e) => '${e.key} ${e.value}').join('、')}',
    );
  }
  return CinemaSourceImport(
    parsed,
    entries.length - parsed.length,
    reasons: reasons,
  );
}

/// Fetch subscription data only. No cookies, auth forwarding, private destinations
/// or cross-origin redirect following, even after name resolution.
Future<String> readCinemaSubscription(Uri uri) async {
  _public(uri.toString());
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, _, _) async {
    final ips = await InternetAddress.lookup(
      uri.host,
    ).timeout(const Duration(seconds: 4));
    if (ips.isEmpty || ips.any((a) => _local(a.address))) {
      throw const FormatException('订阅目标不可用');
    }
    final task = await Socket.startConnect(
      ips.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => ips.first,
      ),
      uri.port,
    );
    if (uri.scheme == 'http') return task;
    // A custom connection factory owns TLS. Keep the verified address pinned,
    // but authenticate the original hostname and send it in SNI.
    Socket? pending;
    var cancelled = false;
    final ready = task.socket.then<Socket>((socket) async {
      pending = socket;
      try {
        if (cancelled) throw const SocketException('Connection cancelled');
        return await SecureSocket.secure(
          socket,
          host: uri.host,
        ).timeout(const Duration(seconds: 5));
      } catch (_) {
        socket.destroy();
        rethrow;
      }
    });
    return ConnectionTask.fromSocket(ready, () {
      cancelled = true;
      task.cancel();
      pending?.destroy();
    });
  };
  Future<String> read() async {
    var target = uri;
    for (var i = 0; i < 3; i++) {
      final req = await client.getUrl(target)
        ..followRedirects = false;
      final res = await req.close();
      if (res.isRedirect) {
        final loc = res.headers.value(HttpHeaders.locationHeader);
        if (loc == null) break;
        target = _public(target.resolve(loc).toString());
        if (target.origin != uri.origin) {
          throw const FormatException('订阅已跳到其他网站，请核对新地址');
        }
        await res.drain<void>();
        continue;
      }
      if (res.statusCode != 200) throw const FormatException('清单读取失败，请检查订阅地址');
      final bytes = BytesBuilder(copy: false);
      await for (final part in res) {
        if (bytes.length + part.length > 2097152) {
          throw const FormatException('清单过大');
        }
        bytes.add(part);
      }
      return utf8.decode(bytes.takeBytes());
    }
    throw const FormatException('重定向次数过多');
  }

  try {
    return await read().timeout(const Duration(seconds: 10));
  } finally {
    client.close(force: true);
  }
}

typedef CinemaSubscriptionReader = Future<String> Function(Uri uri);

/// Bounded breadth first traversal. An incomplete update never retires missing sources.
Future<CinemaSourceImport> readCinemaWarehouse(
  String input, {
  Uri? root,
  CinemaSubscriptionReader fetch = readCinemaSubscription,
}) async {
  final queue = <({Uri? address, String? body, int depth})>[
    (address: root, body: input, depth: 0),
  ];
  final seen = <String>{if (root != null) root.toString()}, failed = <String>{};
  final reasons = <String, int>{},
      parts = <String, List<CinemaSource>>{},
      merged = <String, CinemaSource>{};
  var bytes = 0;
  void count(String key, [int n = 1]) => reasons[key] = (reasons[key] ?? 0) + n;
  final until = DateTime.now().add(const Duration(seconds: 32));
  while (queue.isNotEmpty) {
    final batch = queue.take(4).toList();
    queue.removeRange(0, batch.length);
    final texts = await Future.wait(
      batch.map((job) async {
        if (job.body != null) return job.body;
        final remaining = until.difference(DateTime.now());
        if (remaining <= Duration.zero) return null;
        try {
          return await fetch(job.address!).timeout(remaining);
        } catch (_) {
          return null;
        }
      }),
    );
    for (var i = 0; i < batch.length; i++) {
      final job = batch[i],
          text = texts[i],
          loc = job.address?.toString() ?? 'local';
      if (text == null) {
        failed.add(loc);
        count('未响应');
        continue;
      }
      bytes += utf8.encode(text).length;
      if (bytes > 8388608) throw const FormatException('多仓清单总量超过 8 MB');
      try {
        final obj = _decode(text);
        if (obj is Map && obj['urls'] is List) {
          if (job.depth >= 3) throw const FormatException('仓库嵌套过深');
          final children = obj['urls'] as List;
          if (children.length > 32) throw const FormatException('子清单过多');
          for (final child in children) {
            try {
              final path = textValue(
                child is Map ? child['url'] : child,
              ).trim();
              if (path.isEmpty) throw const FormatException();
              final uri = _public(
                job.address?.resolve(path).toString() ?? path,
              );
              if (!seen.add(uri.toString())) {
                count('重复仓库');
                continue;
              }
              if (seen.length > 32) throw const FormatException();
              queue.add((address: uri, body: null, depth: job.depth + 1));
            } catch (_) {
              failed.add(loc);
              count('无效仓库');
            }
          }
          if (obj['sites'] == null &&
              obj['sources'] == null &&
              obj['vod'] == null) {
            continue;
          }
        }
        final parsed = _parse(obj, allowUnsupported: true);
        if (parsed.sources.isEmpty &&
            (parsed.reasons.containsKey('地址或格式无效') ||
                parsed.reasons.containsKey('格式错误'))) {
          failed.add(loc);
        }
        parts[loc] = parsed.sources;
        parsed.reasons.forEach((k, n) => count(k, n));
        for (final s in parsed.sources) {
          if (merged.containsKey(s.id)) {
            count('跨仓重复');
          } else {
            merged[s.id] = s;
          }
        }
      } on FormatException {
        if (job.depth == 0) rethrow;
        failed.add(loc);
        count('无效仓库');
      }
    }
  }
  if (merged.isEmpty || merged.length > 500) {
    throw const FormatException('未找到直连片源或去重后超过 500 条，请检查清单');
  }
  return CinemaSourceImport(
    merged.values.toList(),
    reasons.values.fold<int>(0, (a, b) => a + b),
    reasons: reasons,
    parts: parts,
    failed: failed,
  );
}
