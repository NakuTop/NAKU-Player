import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:kazumi/services/network/macos_system_proxy.dart';

/// Keep at most one idle client for the fixed public catalogue. A lookup
/// checks it out exclusively, so cancellation cannot kill a parallel lookup.
/// No share requests, credentials or private media pass through this slot.
class CatalogueIdleConnection {
  CatalogueIdleConnection({this.ttl = const Duration(seconds: 25)});
  final Duration ttl;
  Timer? _expiry;
  ({HttpClient client, String origin, int revision})? _idle;

  HttpClient? take(Uri url, int revision) {
    final idle = _idle;
    if (idle == null) return null;
    if (idle.revision != revision || idle.origin != url.origin) {
      close();
      return null;
    }
    _idle = null;
    _expiry?.cancel();
    _expiry = null;
    return idle.client;
  }

  void save(HttpClient client, Uri url, int revision) {
    close();
    _idle = (client: client, origin: url.origin, revision: revision);
    _expiry = Timer(ttl, close);
  }

  void close() {
    _expiry?.cancel();
    _expiry = null;
    _idle?.client.close(force: true);
    _idle = null;
  }
}

/// The bundled MIT-licensed worker runs only while a search is in progress.
/// No listening port or persistent search daemon.
class CinemaPanSearch {
  const CinemaPanSearch({this.binary});
  final String? binary;
  String get path =>
      binary ??
      File(
        Platform.resolvedExecutable,
      ).parent.parent.uri.resolve('Helpers/NakuPanSearch').toFilePath();
  bool get available => Platform.isMacOS && File(path).existsSync();

  // Each catalogue respects its own exception in the macOS proxy settings.
  // The child inherits no ambient HTTP_PROXY, credentials or user-wide bypasses.
  static Map<String, String> workerProxyEnvironment() {
    const hosts = [
      't.me',
      'www.aipan.me',
      'squark.cc.cd',
      'woog.nxog.eu.org',
      'quark4k.com',
      'apis.451024.xyz',
      'wpys.cc',
      'www.panso.vip',
      'www.melost.cn',
      'api.naspt.vip',
    ];
    Uri? proxy;
    final direct = <String>[];
    for (final host in hosts) {
      final route = MacOSSystemProxy.proxyFor(Uri.https(host, '/'));
      if (route == null) {
        direct.add(host);
      } else {
        proxy = route;
      }
    }
    if (proxy == null) return const {};
    return {
      'HTTPS_PROXY': proxy.toString(),
      if (direct.isNotEmpty) 'NO_PROXY': direct.join(','),
    };
  }

  static final _health = PanSearchHealth();
  static final _idle = CatalogueIdleConnection();

  // The optional public directory is fixed at build time. No URL is
  // accepted from a movie, a share, an account or a remotely synced setting.
  static const _directory = String.fromEnvironment(
    'NAKU_PUBLIC_CATALOGUE',
    defaultValue: 'https://naku-public-catalogue.pages.dev/v1/catalogue',
  );

  Future<void> search(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    if (!current() || names.isEmpty) return;
    final revision = MacOSSystemProxy.revision;
    final direct = MacOSSystemProxy.proxyFor(Uri.https('t.me', '/')) == null;
    // A standalone helper (tests, CLI exports) must not send unrelated
    // user queries to the production directory.
    final url = direct && binary == null
        ? publicCatalogueUri(_directory)
        : null;
    if (url == null) return _local(names, result, current);
    bool live() => current() && revision == MacOSSystemProxy.revision;
    var usable = false;
    IOException? localError;
    void deliver(Map batch) {
      if (!live()) return;
      if (batch['merged_by_type'] != null) usable = true;
      result(batch);
    }

    await Future.wait<void>([
      _local(names, deliver, live).catchError((Object error) {
        if (error is! IOException) throw error;
        localError = error;
      }),
      _directoryLookup(url, names, deliver, live),
    ]);
    if (!usable && live() && localError != null) throw localError!;
  }

  // A local channel timeout is independent of the public directory. Give an
  // alternative title one bounded request, with no second helper process.
  Future<void> retryCatalogue(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    final revision = MacOSSystemProxy.revision;
    final url = publicCatalogueUri(_directory);
    if (url == null ||
        binary != null ||
        !current() ||
        MacOSSystemProxy.proxyFor(Uri.https('t.me', '/')) != null) {
      return;
    }
    await _directoryLookup(
      url,
      names,
      result,
      () => current() && revision == MacOSSystemProxy.revision,
    );
  }

  Future<void> _directoryLookup(
    Uri url,
    List<String> names,
    void Function(Map) deliver,
    bool Function() current,
  ) async {
    final requestNames = publicCatalogueNames(names);
    if (requestNames.isEmpty || !current()) return;
    final bytes = utf8.encode(jsonEncode({'names': requestNames}));
    if (bytes.length > 1024) return;
    final revision = MacOSSystemProxy.revision;
    final direct = MacOSSystemProxy.proxyFor(url) == null;
    HttpClient newClient() {
      final client = HttpClient()
        ..findProxy = MacOSSystemProxy.findProxy
        ..idleTimeout = _idle.ttl
        ..connectionTimeout = const Duration(seconds: 4);
      // If a TLS connection hangs, open one staggered alternative. Only the
      // winning connection sends a query. Never change an explicit proxy route.
      if (direct) {
        client.connectionFactory = (target, proxy, _) async {
          if (proxy != null ||
              target.origin != url.origin ||
              MacOSSystemProxy.proxyFor(target) != null ||
              revision != MacOSSystemProxy.revision) {
            throw const SocketException('Directory route changed');
          }
          return catalogueConnection(target);
        };
      }
      return client;
    }

    final cached = direct ? _idle.take(url, revision) : null;
    var client = cached ?? newClient();
    var reusable = false;
    final elapsed = Stopwatch()..start();
    var mayRetry = true;
    var done = false;
    bool live() => !done && current() && elapsed.elapsedMilliseconds < 8200;
    final stop = Timer.periodic(const Duration(milliseconds: 150), (timer) {
      if (!live()) {
        done = true;
        timer.cancel();
        client.close(force: true);
      }
    });
    Future<HttpClientResponse> lookup() async {
      final req = await client.postUrl(url);
      if (!live()) throw const SocketException('Directory cancelled');
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.headers.set(HttpHeaders.acceptHeader, 'application/x-ndjson');
      req.contentLength = bytes.length;
      req.add(bytes);
      return req.close();
    }

    try {
      HttpClientResponse response;
      try {
        response = await lookup();
      } on IOException catch (error) {
        // An idle connection may have just been closed by the server. Retry
        // this read-only query once, never a TLS error or an HTTP response.
        if (cached == null || error is TlsException || !live()) rethrow;
        client.close(force: true);
        client = newClient();
        response = await lookup();
      }
      mayRetry = response.statusCode == 200 || response.statusCode >= 500;
      if (response.statusCode != 200 || !live()) return;
      final mime = response.headers.contentType?.mimeType;
      if (mime != 'application/json' && mime != 'application/x-ndjson') return;
      await for (final rows in catalogueBatches(
        response,
        streaming: mime == 'application/x-ndjson',
      )) {
        if (!live()) return;
        deliver({
          'merged_by_type': {'quark': rows},
        });
      }
      reusable = direct && response.persistentConnection && live();
    } on TlsException {
      mayRetry = false;
    } on Exception {
      // All local paths stay independent of this optional lookup.
    } finally {
      done = true;
      stop.cancel();
      if (reusable && current() && revision == MacOSSystemProxy.revision) {
        _idle.save(client, url, revision);
      } else {
        client.close(force: true);
      }
      if (current()) deliver({'catalogue_retry_allowed': mayRetry});
    }
  }

  Future<void> _local(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    if (!current() || names.isEmpty) return;
    if (!available) throw const HttpException('未安装本机 PanSou');
    final revision = MacOSSystemProxy.revision;
    final pauses = _health.environment(revision, DateTime.now());
    final child = await Process.start(
      path,
      const [],
      includeParentEnvironment: false,
      environment: {
        'GOMAXPROCS': '2',
        'GOMEMLIMIT': '80MiB',
        'HOME': Directory.systemTemp.path,
        'TMPDIR': Directory.systemTemp.path,
        ...workerProxyEnvironment(),
        ...pauses,
      },
      workingDirectory: File(path).parent.path,
    );
    final watch = Stopwatch()..start();
    final stop = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      if (!current() || watch.elapsed.inSeconds >= 10) {
        child.kill();
        timer.cancel();
      }
    });
    try {
      var hasRows = false;
      unawaited(child.stderr.drain<void>());
      child.stdin.add(utf8.encode(jsonEncode(names.take(6).toList())));
      await child.stdin.close();
      await for (final row
          in child.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (!current()) return;
        if (row.isEmpty || row.length > 2 << 20) continue;
        // One malformed response must not discard later catalogue results.
        final Object? data;
        try {
          data = jsonDecode(row);
        } on FormatException {
          continue;
        }
        if (data is! Map) continue;
        if (data['catalogue_retry_seconds'] case final int seconds) {
          _health.rateLimited(seconds, DateTime.now());
          continue;
        }
        if (data['channels_unreachable'] == true) {
          if (!pauses.containsKey('NAKU_CHANNEL_PAUSE') &&
              revision == MacOSSystemProxy.revision) {
            _health.channelsFailed(revision, DateTime.now());
          }
          result(const {'channels_unreachable': true});
          continue;
        }
        final groups = data['merged_by_type'];
        if (groups is! Map) continue;
        final quark = groups['quark'];
        if (quark is List && quark.isNotEmpty) {
          hasRows = true;
          result({
            'merged_by_type': {'quark': quark},
          });
        }
      }
      if (await child.exitCode != 0 && current()) {
        throw const HttpException('PanSou 暂不可用');
      }
      // Distinguish a completed zero-hit local search from a dead helper.
      if (!hasRows && current()) {
        result(const {'merged_by_type': {'quark': []}});
      }
    } finally {
      stop.cancel();
      child.kill();
    }
  }
}

/// Only host availability is retained. No queries, URLs, proxy details or
/// drive sessions are stored. A transport failure belongs to one route;
/// a server's Retry-After applies even when the network changes.
class PanSearchHealth {
  int? _failedRevision;
  DateTime? _channelUntil, _mediaUntil;

  void channelsFailed(int revision, DateTime now) {
    _failedRevision = revision;
    _channelUntil = now.add(const Duration(seconds: 60));
  }

  void rateLimited(int seconds, DateTime now) {
    final until = now.add(Duration(seconds: seconds.clamp(30, 86400)));
    if (_mediaUntil == null || until.isAfter(_mediaUntil!)) {
      _mediaUntil = until;
    }
  }

  Map<String, String> environment(int revision, DateTime now) => {
    if (revision == _failedRevision && _channelUntil?.isAfter(now) == true)
      'NAKU_CHANNEL_PAUSE': '1',
    if (_mediaUntil?.isAfter(now) == true) 'NAKU_MEDIA_PAUSE': '1',
  };
}

List<String> publicCatalogueNames(List<String> names) {
  final allowed = <String>{};
  for (final name in names) {
    final text = name.trim();
    if (text.length <= 100 &&
        !text.contains(
          RegExp(
            r'://|[\x00-\x1f]|提取码|口令|密码|访问码|cookie\b|token\b',
            caseSensitive: false,
          ),
        ) &&
        text
                .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '')
                .runes
                .length >=
            2) {
      allowed.add(text);
    }
  }
  if (allowed.isEmpty) return const [];
  final choices = allowed.take(2).toSet();
  // On a follow-up, reserve a literal single-episode lookup. Season packs
  // remain eligible and the provider's coordinates still have to match.
  final member = RegExp(r' S\d{2}E\d{2,4}$', caseSensitive: false);
  choices.addAll(allowed.where(member.hasMatch).take(1));
  final first = allowed.first;
  if (first.runes.length <= 3) {
    final scope = RegExp(
      r'^' + RegExp.escape(first) + r' (?:4K|(?:18|19|20)\d\d|S\d{2})$',
      caseSensitive: false,
    );
    choices.addAll(allowed.where(scope.hasMatch).take(2));
  }
  // Include the explicit season even for longer shows. Whole-series and
  // unqualified aliases remain first, and the episode is verified locally.
  final code = RegExp(r' S[0-9]{2}$', caseSensitive: false);
  final season = allowed.where(code.hasMatch).firstOrNull;
  if (season != null) {
    choices.add(season);
    final base = season.substring(0, season.length - 4);
    final localized = RegExp(
      '^${RegExp.escape(base)}'
      r'第[一二三四五六七八九十百0-9]+季$',
    );
    choices.addAll(allowed.where(localized.hasMatch).take(1));
  }
  // Retry terms are already chosen by cloudRetryNames. Previously the
  // two-title limit silently threw out the pack and UHD aliases on retry.
  final variants = RegExp(r' (?:全集|全[0-9]+季|2160p|UHD)$', caseSensitive: false);
  choices.addAll(allowed.where(variants.hasMatch).take(2));
  // Use remaining slots for spelling variants, native names and subtitles
  // already vetted as search terms. Fragments are never file aliases.
  final technical = RegExp(
    r' (?:4K|1080p|S[0-9]{2}|(?:18|19|20)[0-9]{2})$',
    caseSensitive: false,
  );
  if (season == null) {
    choices.addAll(allowed.where((s) => !technical.hasMatch(s)));
  }
  // A retry may include the disc-specific query. Only fill a spare slot.
  choices.addAll(allowed.where((s) => s.endsWith(' BluRay 1080p')));
  return choices.take(4).toList();
}

Uri? publicCatalogueUri(String value) {
  if (value.isEmpty) return null;
  final u = Uri.tryParse(value);
  if (u == null ||
      u.scheme != 'https' ||
      u.host.isEmpty ||
      u.port != 443 ||
      u.userInfo.isNotEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      u.path != '/v1/catalogue') {
    return null;
  }
  return u;
}

List<Map<String, String>> publicCatalogueRows(Object? body) {
  if (body is! Map || body['hits'] is! List) return const [];
  final validId = RegExp(r'^[a-zA-Z0-9_-]{5,64}$');
  final unsafe = RegExp(
    r'[\x00-\x1f]|://|密码|口令|提取码|访问码|token\b|cookie\b',
    caseSensitive: false,
  );
  final rows = <Map<String, String>>[];
  for (final row in (body['hits'] as List).take(100)) {
    if (row is! Map || row.length != 2) continue;
    final id = row['id'], title = row['title'];
    if (id is! String ||
        !validId.hasMatch(id) ||
        title is! String ||
        title.trim().isEmpty ||
        title.length > 200 ||
        unsafe.hasMatch(title)) {
      continue;
    }
    rows.add({
      'note': title.trim(),
      'source': 'nakuCatalogue',
      'url': Uri.https('pan.quark.cn', '/s/$id').toString(),
    });
  }
  return rows;
}

/// Two TLS handshakes at most, even if DNS returns many addresses. Handshake
/// errors do not disable certificate verification or open a cleartext path.
ConnectionTask<Socket> catalogueConnection(Uri target) {
  final ready = Completer<Socket>();
  final pending = <ConnectionTask<SecureSocket>>{};
  Timer? next;
  var started = 0, failed = 0;
  void cancelOther() {
    next?.cancel();
    for (final task in pending.toList()) {
      task.cancel();
    }
    pending.clear();
  }

  Future<void> start() async {
    if (ready.isCompleted || started >= 2) return;
    started++;
    ConnectionTask<SecureSocket>? task;
    try {
      task = await SecureSocket.startConnect(target.host, target.port);
      pending.add(task);
      if (ready.isCompleted) task.cancel();
      final socket = await task.socket;
      pending.remove(task);
      if (ready.isCompleted) {
        socket.destroy();
        return;
      }
      ready.complete(socket);
      cancelOther();
    } catch (error, stack) {
      pending.remove(task);
      if (ready.isCompleted) return;
      if (++failed >= 2 || error is TlsException) {
        ready.completeError(error, stack);
        cancelOther();
      } else if (started < 2) {
        next?.cancel();
        unawaited(start());
      }
    }
  }

  next = Timer(const Duration(milliseconds: 720), start);
  unawaited(start());
  return ConnectionTask.fromSocket(ready.future, () {
    if (ready.isCompleted) return;
    ready.completeError(const SocketException('Directory request cancelled'));
    cancelOther();
  });
}

/// Deliver verified records as early as possible. A truncated tail cannot
/// revoke a complete earlier batch. A legacy or cached reply is plain JSON.
Stream<List<Map<String, String>>> catalogueBatches(
  Stream<List<int>> input, {
  required bool streaming,
}) async* {
  var received = 0;
  final seen = <(String, String)>{};
  Stream<List<int>> bounded() async* {
    await for (final part in input) {
      received += part.length;
      if (received > 128 * 1024) throw const FormatException('Catalogue size');
      yield part;
    }
  }

  final text = bounded().transform(utf8.decoder);
  final messages = streaming
      ? text.transform(const LineSplitter())
      : Stream.value(await text.join());
  await for (final line in messages) {
    if (line.trim().isEmpty) continue;
    try {
      final rows = publicCatalogueRows(jsonDecode(line))
          .where((row) => seen.add((row['url']!, row['note']!)))
          .take(100 - seen.length)
          .toList();
      if (rows.isNotEmpty) yield rows;
      if (seen.length >= 100) return;
    } on FormatException {
      // An invalid frame never becomes a file candidate.
    }
  }
}
