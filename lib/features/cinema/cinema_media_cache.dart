import 'cinema_rolling_reserve.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/services/storage/cinema_disk_cache_files.dart';
import 'cinema_media_routing.dart';
import 'cinema_media_transport.dart';
import 'cinema_hls_ads.dart';
import 'cinema_playback_cut.dart';
import 'cinema_playback_buffer.dart';
import 'cinema_store.dart';

class CinemaCachePreferences {
  const CinemaCachePreferences({
    this.enabled = true,
    this.quotaMB = 2048,
    this.forwardSeconds = 300,
    this.nextSeconds = 90,
    this.pauseEconomy = true,
  });
  final bool enabled, pauseEconomy;
  final int quotaMB, forwardSeconds, nextSeconds;
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'quotaMB': quotaMB,
    'forwardSeconds': forwardSeconds,
    'nextSeconds': nextSeconds,
    'pauseEconomy': pauseEconomy,
  };
  factory CinemaCachePreferences.parse(Map raw) => CinemaCachePreferences(
    enabled: raw['enabled'] != false,
    pauseEconomy: raw['pauseEconomy'] != false,
    quotaMB: (raw['quotaMB'] is int ? raw['quotaMB'] as int : 2048).clamp(
      128,
      8192,
    ),
    forwardSeconds:
        (raw['forwardSeconds'] is int ? raw['forwardSeconds'] as int : 300)
            .clamp(30, 900),
    nextSeconds: (raw['nextSeconds'] is int ? raw['nextSeconds'] as int : 90)
        .clamp(0, 300),
  );
}

class _Resource {
  const _Resource(this.uri, this.manifest, this.persist, this.rendition);
  final Uri uri;
  final bool manifest, persist, rendition;
}

class _Segment {
  const _Segment(this.uri, this.start, this.duration, this.range);
  final Uri uri;
  final double start, duration;
  final String? range;
}

class CinemaCacheSession {
  CinemaCacheSession._(
    this.cache,
    this.id,
    this.headers, {
    required this.routingPolicy,
    this.manifestPolicy,
    this.detectAds = false,
    this.titleKey,
    bool backgroundPrefetchAllowed = true,
  }) : _backgroundPrefetchAllowed = backgroundPrefetchAllowed;
  final CinemaMediaCache cache;
  final String id;
  final String? titleKey;
  final Map<String, String> headers;
  final CinemaMediaRoutingPolicy routingPolicy;
  bool get _isDirectOnly =>
      routingPolicy == CinemaMediaRoutingPolicy.directOnly;
  CinemaMediaTransport get _transport =>
      _isDirectOnly ? cache._direct : cache.transport;
  int? get _networkRevision =>
      _isDirectOnly ? CinemaMediaNetwork.instance.revision : null;

  // On-disk media keeps its existing content key. Active HTTP transfers must
  // belong to the same connection policy and network as their consumers.
  String _pendingKey(String key, int? revision) =>
      revision == null ? key : '$key|direct|$revision';

  final Future<String> Function(String manifest, Uri base)? manifestPolicy;
  final bool detectAds;
  final Map<Uri, List<CinemaHlsAdBreak>> _adTimelines = {};
  List<CinemaHlsAdBreak> adBreaks = const [];
  final Map<Uri, CinemaPlaybackCut?> _cuts = {};
  CinemaPlaybackCut? get playbackCut {
    final cut = _cuts.values.firstOrNull;
    return cut != null &&
            _cuts.values.every((other) => other?.scope == cut.scope)
        ? cut
        : null;
  }

  void _observeAdTimeline(Uri uri, String manifest) {
    if (manifest.contains('#EXT-X-STREAM-INF:')) return;
    _cuts[uri] = CinemaPlaybackCut.fromManifest(manifest, uri);
    if (!detectAds) return;
    _adTimelines[uri] = cinemaHlsAdBreaks(manifest);
    final first = _adTimelines.values.first;
    adBreaks =
        _adTimelines.values.every((timeline) => listEquals(first, timeline))
        ? first
        : const [];
  }

  final Map<String, _Resource> _resources = {};
  final Map<String, String> _ids = {};
  final Map<String, List<_Segment>> _playlists = {};
  final Map<String, List<_Segment>> _previewPlaylists = {};

  /// A standalone video segment for the preview decoder. Share the normal
  /// cache and yield speculative reads to foreground playback.
  Future<({Uri url, Duration offset})?> previewSegment(
    Duration position, {
    required bool allowFetch,
  }) async {
    if (closed || !cache.preferences.enabled) return null;
    final seconds = position.inMilliseconds / 1000;
    _Segment? uncached;
    for (final playlist in _previewPlaylists.values.toList()) {
      var low = 0, high = playlist.length;
      while (low < high) {
        final middle = (low + high) ~/ 2;
        if (playlist[middle].start + playlist[middle].duration <= seconds) {
          low = middle + 1;
        } else {
          high = middle;
        }
      }
      if (low == playlist.length) continue;
      final segment = playlist[low];
      final key = cache._key(segment.uri, headers, segment.range);
      final file = await cache._cached(key, this);
      if (closed) return null;
      if (file != null) return _previewInput(segment, file, seconds);
      uncached ??= segment;
    }
    if (uncached == null || !allowFetch || buffering) return null;
    final file = await cache._fetch(
      this,
      uncached,
      byteLimit: 6 * 1024 * 1024,
      timeout: const Duration(milliseconds: 1250),
    );
    return closed || buffering || file == null
        ? null
        : _previewInput(uncached, file, seconds);
  }

  ({Uri url, Duration offset}) _previewInput(
    _Segment segment,
    File file,
    double seconds,
  ) => (
    url: file.uri,
    offset: Duration(milliseconds: ((seconds - segment.start) * 1000).round()),
  );

  bool closed = false, buffering = false, prefetching = false;
  bool _warmManifestOnly = false;
  bool _backgroundPrefetchAllowed;
  @visibleForTesting
  bool get prefetchHasForegroundWaiter =>
      cache._promoted.containsKey(_fetchKey);
  bool get backgroundPrefetchAllowed => _backgroundPrefetchAllowed;
  set backgroundPrefetchAllowed(bool allowed) {
    if (_backgroundPrefetchAllowed == allowed) return;
    _backgroundPrefetchAllowed = allowed;
    if (!allowed) {
      // A player may already be consuming this exact in-flight segment. Only
      // cancel speculative work, never a promoted foreground response.
      if (!cache._promoted.containsKey(_fetchKey)) {
        _token?.cancel('当前播放优先，暂停后台预取');
      }
    } else if (!closed && !buffering) {
      unawaited(cache._prefetch(this));
    }
  }

  double position = 0;
  int hits = 0, downloadedBytes = 0;
  String networkRoute = '';
  Uri? _rootManifest;
  Uri? _onlyVideoManifest;
  void Function(int status)? onRootManifestRefused;
  Uri? networkMediaUri;
  CancelToken? _token;
  String? _fetchKey;
  final Set<CancelToken> _requests = {};
  Timer? _timer;
  DateTime? _lastPrefetchAt;
  static final _mediaSuffix = RegExp(
    r'\.(?:ts|m2ts|m4s|m4a|m4v|mp4|cmfv|cmfa|aac|ac3|ec3|mp3|vtt|webvtt)$',
  );
  Uri register(
    Uri uri, {
    bool manifest = false,
    bool persist = true,
    bool rendition = false,
  }) => Uri.parse(_localURL(uri, manifest: manifest, persist: persist, rendition: rendition));

  String _localURL(
    Uri uri, {
    bool manifest = false,
    bool persist = true,
    bool rendition = false,
  }) {
    if (!['http', 'https'].contains(uri.scheme) || uri.userInfo.isNotEmpty) {
      throw const FormatException('媒体地址无效');
    }
    final key =
        '${manifest ? 'm' : 's'}:${persist ? 'cache' : 'pass'}:$rendition:$uri';
    var index = _ids[key];
    if (index == null) {
      if (_resources.length >= 20000) throw const FormatException('媒体清单过大');
      index = '${_resources.length}';
      _ids[key] = index;
      _resources[index] = _Resource(uri, manifest, persist, rendition);
      cache._protectionRevision++;
    }
    // Strict HLS demuxers check segment extensions. Keep a known type only,
    // never the upstream filename, query string, or an arbitrary extension.
    final suffix = _mediaSuffix.firstMatch(uri.path.toLowerCase())?[0] ?? '';
    final name = manifest ? 'stream.m3u8' : 'segment$suffix';
    return 'http://127.0.0.1:${cache._server!.port}/${cache._secret}/$id/$index/$name';
  }

  double playbackRate = 1;
  void update(Duration at, {required bool buffering, double rate = 1}) {
    playbackRate = CinemaPlaybackBufferPolicy(rate).rate;
    if ((position - at.inMilliseconds / 1000).abs() > 30) {
      _lastPrefetchAt = null;
      if (NakuDevice.isTV && !cache._promoted.containsKey(_fetchKey)) {
        _token?.cancel('跳转后优先加载当前位置');
      }
    }
    position = at.inMilliseconds / 1000;
    if (buffering && !this.buffering && networkMediaUri != null) {
      _transport.router?.reconsiderAfterStall(networkMediaUri!);
    }
    this.buffering = buffering;
    if (buffering) {
      if (!cache._promoted.containsKey(_fetchKey)) _token?.cancel('播放优先');
    } else if (backgroundPrefetchAllowed && !prefetching && !closed) {
      unawaited(cache._prefetch(this));
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    _timer?.cancel();
    _token?.cancel('播放已结束');
    for (final request in _requests) {
      request.cancel('播放已结束');
    }
    cache._sessions.remove(id);
    cache._protectionRevision++;
    // A speculative manifest miss never registered a segment or touched
    // the disk. A foreground interruption must not trigger a full sweep.
    if (_warmManifestOnly) return;
    // Fragment writes already maintain the running budget. Avoid walking
    // every poster and segment on the critical path of an immediate reopen.
    if (NakuDevice.isTV && cache.diskFiles != null &&
        cache.totalCacheBytes < cache.preferences.quotaMB * 1024 * 1024) {
      cache._queueSweep();
    } else {
      await cache._prune();
    }
  }
}

/// Loopback-only, unguessable-session HLS proxy. The disk cache is keyed by URL,
/// request headers and byte range; AES keys are forwarded but never persisted.
/// Master playlists retain alternate audio/subtitles. Live playlists are never
/// stored or prefetched, and unsupported/oversized segments remain playable.
class CinemaMediaCache extends ChangeNotifier {
  CinemaMediaCache({
    Directory? directory,
    this.diskFiles,
    CinemaMediaTransport? transport,
    this.preferences = const CinemaCachePreferences(),
    Duration? prefetchAdoptionTimeout,
  }) : _adoptionTimeout = prefetchAdoptionTimeout,
       _directory = directory,
       transport = transport ?? CinemaMediaTransport();
  static final instance = CinemaMediaCache(
    diskFiles: Platform.isMacOS || Platform.isAndroid
        ? CinemaDiskCacheFiles.instance
        : null,
  );
  final CinemaDiskCacheFiles? diskFiles;
  final _externalFiles = <String, CinemaCacheFile>{};
  int otherBytes = 0;
  int get totalCacheBytes => bytesUsed + otherBytes + CinemaRollingReserve.allocatedBytes;
  bool get canSetTotalLimit => diskFiles != null && _historyStore != null;
  Future<void> setTotalLimit(int mb) async {
    final store = _historyStore;
    if (store == null) return;
    final next = CinemaCachePreferences.parse({
      ...preferences.toJson(),
      'quotaMB': mb,
    });
    await store.setExtra('mediaCache', next.toJson());
    await configure(next);
  }

  Future<void> refreshTotals() async {
    await initialize();
    if (diskFiles != null) await _prune();
  }

  Timer? _scheduledSweep, _periodicSweep;
  Future<void>? _backgroundSweep;
  void _queueSweep() {
    if (_disposed || _scheduledSweep != null || _backgroundSweep != null) {
      return;
    }
    _scheduledSweep = Timer(const Duration(seconds: 2), () {
      _scheduledSweep = null;
      if (NakuDevice.isTV && _sessions.values.any((session) =>
          !session.closed && !session.backgroundPrefetchAllowed) &&
          totalCacheBytes < preferences.quotaMB * 1024 * 1024) {
        // The periodic sweep retries later. Hard-limit enforcement remains
        // independent of idle poster/history maintenance.
        return;
      }
      _backgroundSweep = _prune()
          .catchError((Object _) {})
          .whenComplete(() => _backgroundSweep = null);
    });
  }

  Directory? _directory;
  final CinemaMediaTransport transport;
  CinemaMediaTransport? _directTransport;
  CinemaMediaTransport get _direct => _directTransport ??=
      CinemaMediaTransport.direct(network: CinemaMediaNetwork.instance);
  CinemaCachePreferences preferences;
  final Duration? _adoptionTimeout;
  Duration get prefetchAdoptionTimeout => _adoptionTimeout ??
      (NakuDevice.isTV ? const Duration(seconds: 3) : const Duration(seconds: 20));
  HttpServer? _server;
  Future<void>? _starting;
  final _secret = List.generate(
    24,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final Map<String, CinemaCacheSession> _sessions = {};
  // Share prefetches and completed bodies being saved. A live foreground relay
  // can stall on its reader's socket when the decoder reopens a segment.
  final Map<String, Future<File?>> _pending = {};
  final Map<String, int> _promoted = {};
  final Map<String, int> _pinned = {};
  int _protectionRevision = 0;

  void _retain(Map<String, int> leases, String key) {
    leases.update(key, (count) => count + 1, ifAbsent: () => 1);
  }

  void _release(Map<String, int> leases, String key) {
    final count = leases[key];
    if (count == null || count <= 1) {
      leases.remove(key);
    } else {
      leases[key] = count - 1;
    }
  }

  int _serial = 0, _foreground = 0, _background = 0;
  int bytesUsed = 0, hits = 0;
  String? error;
  bool _disposed = false;
  CinemaStore? _historyStore;
  Set<String>? _historyKeys;
  final Map<String, Set<String>> _owners = {};
  Future<void> _maintenance = Future.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _maintenance.then((_) => action());
    _maintenance = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  /// Bind only after the library has loaded; an unloaded library is not empty.
  Future<void> bindHistory(CinemaStore store) async {
    await store.load();
    if (store.lastError != null) return;
    _historyStore?.removeListener(_historyChanged);
    _historyStore = store;
    store.addListener(_historyChanged);
    await retainHistory(store.historyCacheKeys);
  }

  void _historyChanged() {
    final store = _historyStore;
    if (store != null && store.lastError == null && !_disposed) {
      unawaited(retainHistory(store.historyCacheKeys));
    }
  }

  Future<void> retainHistory(Set<String> keys) async {
    if (_historyKeys != null && setEquals(_historyKeys, keys)) return;
    _historyKeys = Set.of(keys);
    await initialize();
    await _prune();
  }

  void _rememberOwner(String key, CinemaCacheSession session) {
    final title = session.titleKey;
    if (title != null && (_owners[key] ??= {}).add(title)) {
      _protectionRevision++;
    }
  }

  Future<void> _saveOwners() async {
    final temp = File('${_directory!.path}/owners-v1.json.part');
    await temp.writeAsString(
      jsonEncode({
        for (final entry in _owners.entries) entry.key: entry.value.toList(),
      }),
      flush: true,
    );
    await temp.rename('${_directory!.path}/owners-v1.json');
  }

  Future<void> initialize() => _starting ??= _start();
  Future<void> _start() async {
    _directory ??= Directory(
      '${(await getApplicationCacheDirectory()).path}/naku-video-v2',
    );
    await _directory!.create(recursive: true);
    final index = File('${_directory!.path}/owners-v1.json');
    try {
      final raw = jsonDecode(await index.readAsString());
      if (raw is Map) {
        for (final entry in raw.entries) {
          if (entry.key is String && entry.value is List) {
            _owners[entry.key as String] = (entry.value as List)
                .whereType<String>()
                .toSet();
          }
        }
      }
    } on FileSystemException {
      // Legacy fragments have no reliable title identity; retain under LRU.
    } on FormatException {
      // A damaged index must never classify unknown fragments as orphaned.
    }
    await _prune();
    if (diskFiles != null) {
      diskFiles!.onWrite = _queueSweep;
      _periodicSweep ??= Timer.periodic(
        const Duration(minutes: 1),
        (_) => _queueSweep(),
      );
    }
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) {
      unawaited(_serve(request));
    });
  }

  Future<({String url, CinemaCacheSession session})?> open(
    String url,
    Map<String, String> headers, {
    bool hls = false,
    CinemaMediaRoutingPolicy routingPolicy =
        CinemaMediaRoutingPolicy.configured,
    bool detectAds = false,
    String? titleKey,
    Future<String> Function(String manifest, Uri base)? manifestPolicy,
    bool backgroundPrefetchAllowed = true,
  }) async {
    final uri = Uri.tryParse(url);
    if ((!preferences.enabled &&
            transport.router?.active != true &&
            manifestPolicy == null &&
            !detectAds) ||
        uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        !(hls || uri.path.toLowerCase().endsWith('.m3u8'))) {
      return null;
    }
    await initialize();
    final session = CinemaCacheSession._(
      this,
      '${++_serial}',
      Map.unmodifiable(headers),
      routingPolicy: routingPolicy,
      manifestPolicy: manifestPolicy,
      detectAds: detectAds,
      titleKey: titleKey,
      backgroundPrefetchAllowed: backgroundPrefetchAllowed,
    );
    session._rootManifest = uri;
    _sessions[session.id] = session;
    _protectionRevision++;
    session._timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!session.closed &&
          !session.buffering &&
          session.backgroundPrefetchAllowed) {
        unawaited(_prefetch(session));
      }
    });
    return (
      url: session.register(uri, manifest: true).toString(),
      session: session,
    );
  }

  String _key(Uri uri, Map<String, String> headers, String? range) {
    final keys = headers.keys.toList()..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              uri.toString(),
              {for (final k in keys) k: headers[k]},
              range,
            ]),
          ),
        )
        .toString();
  }

  Future<File?> _cached(String key, CinemaCacheSession session, {bool touch = true}) async {
    final file = File('${_directory!.path}/$key.bin');
    try {
      if (!await file.exists()) return null;
      _rememberOwner(key, session);
      // Touch implements LRU without repeatedly serializing a global index.
      if (touch) await file.setLastModified(DateTime.now());
      return file;
    } on FileSystemException {
      return null;
    }
  }

  bool _cacheable(Uri uri) => !RegExp(
    r'\.(?:key|m3u8|vtt|srt|ass)$',
    caseSensitive: false,
  ).hasMatch(uri.path);
  // Several CDNs return an HTML challenge or a JSON error with HTTP 200.
  // Refuse obvious error documents without demanding any particular binary
  // header (encrypted payloads and byte ranges have no reliable magic).
  bool _errorBody(Uint8List data) {
    final prefix = utf8
        .decode(
          Uint8List.sublistView(data, 0, min(128, data.length)),
          allowMalformed: true,
        )
        .trimLeft()
        .toLowerCase();
    return prefix.startsWith('<!doctype html') ||
        prefix.startsWith('<html') ||
        prefix.startsWith('{"error"') ||
        prefix.startsWith('{"code"');
  }

  Future<File?> _fetch(
    CinemaCacheSession session,
    _Segment segment, {
    int byteLimit = 32 * 1024 * 1024,
    Duration? timeout,
  }) async {
    final key = _key(segment.uri, session.headers, segment.range);
    final cached = await _cached(key, session, touch: !NakuDevice.isTV);
    if (cached != null) return cached;
    if (session.closed || session.buffering) return null;
    final pendingKey = session._pendingKey(key, session._networkRevision);
    // A read can start while the file lookup is suspended. Join the exact
    // segment here, before rejecting a preview on the busy transfer count.
    final pending = _pending[pendingKey];
    if (timeout != null && pending != null) {
      return pending.timeout(
        const Duration(milliseconds: 250),
        onTimeout: () => null,
      );
    }
    if (_background > 0 ||
        _foreground > 0 ||
        !session.backgroundPrefetchAllowed) {
      return null;
    }
    return _pending.putIfAbsent(pendingKey, () async {
      _background++;
      final token = session._token = CancelToken();
      session._fetchKey = pendingKey;
      final deadline = timeout == null
          ? null
          : Timer(timeout, () {
              // The main decoder can adopt preview traffic under the usual
              // cache handoff. Only cap the deadline while it is speculative.
              if (!_promoted.containsKey(pendingKey)) {
                token.cancel('进度预览读取超时');
              }
            });
      try {
        final data = await session._transport.bytes(
          segment.uri,
          session.headers,
          cancel: token,
          range: segment.range,
          limit: byteLimit,
        );
        final bounds = RegExp(
          r'^bytes=(\d+)-(\d+)$',
        ).firstMatch(segment.range ?? '');
        if (session.closed ||
            token.isCancelled ||
            data.isEmpty ||
            _errorBody(data) ||
            (segment.range != null &&
                (bounds == null ||
                    data.length !=
                        int.parse(bounds[2]!) - int.parse(bounds[1]!) + 1))) {
          return null;
        }
        session.networkRoute = session._isDirectOnly
            ? '直连'
            : session._transport.router?.labelFor(segment.uri) ?? '';
        return await _store(key, data, session);
      } catch (_) {
        return null;
      } finally {
        deadline?.cancel();
        _background--;
        _pending.remove(pendingKey);
        if (identical(session._token, token)) session._token = null;
        if (session._fetchKey == pendingKey) session._fetchKey = null;
      }
    });
  }

  Future<File?> _storeReceived(
    String key,
    Uint8List bytes,
    CinemaCacheSession session,
    int? revision,
  ) {
    final pendingKey = session._pendingKey(key, revision);
    final write = _store(key, bytes, session);
    if (_pending.containsKey(pendingKey)) return write;
    _pending[pendingKey] = write;
    return write.whenComplete(() {
      if (identical(_pending[pendingKey], write)) _pending.remove(pendingKey);
    });
  }

  Future<File?> _store(
    String key,
    Uint8List data,
    CinemaCacheSession session,
  ) => _serialized(() => _storeUnlocked(key, data, session));

  Future<File?> _storeUnlocked(
    String key,
    Uint8List data,
    CinemaCacheSession session,
  ) async {
    if (_historyKeys != null && session.titleKey == null) return null;
    if (session.closed) return null;
    if (data.length > preferences.quotaMB * 1024 * 1024 || _disposed) {
      return null;
    }
    final temp = File('${_directory!.path}/$key.${++_serial}.part');
    try {
      await temp.writeAsBytes(data, flush: !NakuDevice.isTV);
      final previous = File('${_directory!.path}/$key.bin');
      final oldBytes = await previous.exists() ? await previous.length() : 0;
      final file = await temp.rename('${_directory!.path}/$key.bin');
      _rememberOwner(key, session);
      bytesUsed += data.length - oldBytes;
      await _saveOwners();
      if (NakuDevice.isTV) {
        _scheduleTVTrim();
        _notify();
      } else if (totalCacheBytes > preferences.quotaMB * 1024 * 1024) {
        await _pruneUnlocked(refreshExternal: false);
      } else {
        _notify();
      }
      return file;
    } on FileSystemException {
      error = '视频缓存写入失败，播放仍可继续';
      return null;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    var counted = false;
    try {
      final parts = request.uri.pathSegments;
      if (!['GET', 'HEAD'].contains(request.method) ||
          parts.length != 4 ||
          parts[0] != _secret) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final session = _sessions[parts[1]],
          resource = _sessions[parts[1]]?._resources[parts[2]];
      if (session == null || session.closed || resource == null) {
        response.statusCode = 410;
        return;
      }
      _foreground++;
      counted = true;
      if (resource.manifest) {
        _yieldBackground();
        final cancel = CancelToken();
        session._requests.add(cancel);
        late final ({String text, Uri uri}) document;
        try {
          document = await session._transport.document(
            resource.uri,
            session.headers,
            cancel: cancel,
            rememberVOD: NakuDevice.isTV && preferences.enabled &&
                session.titleKey != null && !resource.rendition,
          );
        } on DioException catch (error) {
          final status = error.response?.statusCode;
          if (!session.closed &&
              !resource.rendition &&
              (resource.uri == session._rootManifest ||
                  resource.uri == session._onlyVideoManifest) &&
              const {401, 403, 404, 410, 444, 451}.contains(status)) {
            session.onRootManifestRefused?.call(status!);
          }
          rethrow;
        } finally {
          session._requests.remove(cancel);
        }
        final text = document.text;
        if (!text.trimLeft().startsWith('#EXTM3U')) {
          throw const FormatException('媒体清单无效');
        }
        final selected =
            await session.manifestPolicy?.call(text, document.uri) ?? text;
        if (resource.uri == session._rootManifest) {
          session._onlyVideoManifest = selected.contains('#EXT-X-STREAM-INF:')
              ? cinemaHlsVariants(
                  selected,
                  document.uri,
                ).map((v) => v.uri).toSet().singleOrNull
              : null;
        }
        if (session.closed) {
          response.statusCode = 410;
          return;
        }
        if (request.method == 'GET' && !resource.rendition) {
          session._observeAdTimeline(document.uri, selected);
        }
        final rewritten = _rewrite(
          session,
          document.uri,
          selected,
          allowsVideoPreview: !resource.rendition,
        );
        response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
          charset: 'utf-8',
        );
        response.headers.set('Cache-Control', 'no-store');
        if (request.method != 'HEAD') response.write(rewritten);
        if (!session.buffering) unawaited(_prefetch(session));
        return;
      }
      final range = request.headers.value('range');
      final key = _key(resource.uri, session.headers, range);
      final wholeKey = _key(resource.uri, session.headers, null);
      _retain(_pinned, key);
      if (range != null) _retain(_pinned, wholeKey);
      try {
        final cacheable =
            preferences.enabled && resource.persist && _cacheable(resource.uri);
        var completeFile = range == null;
        final canUseWhole =
            range == null || RegExp(r'^bytes=(\d*)-(\d*)$').hasMatch(range);
        final revision = session._networkRevision;
        final exactPending = session._pendingKey(key, revision);
        final wholePending = session._pendingKey(wholeKey, revision);
        final pendingKey = _pending.containsKey(exactPending) || !canUseWhole
            ? exactPending
            : wholePending;
        final pending = cacheable ? _pending[pendingKey] : null;
        // Claim the live request before yielding to disk I/O. Buffering can
        // suspend speculative traffic while the local file lookup is pending.
        File? cached;
        if (pending != null) {
          _retain(_promoted, pendingKey);
          _yieldBackground();
          try {
            cached = await _cached(key, session);
            if (cached == null) {
              cached = await pending.timeout(
                prefetchAdoptionTimeout,
                onTimeout: () => null,
              );
              completeFile = pendingKey == wholePending;
            }
          } finally {
            _release(_promoted, pendingKey);
          }
        } else if (cacheable) {
          cached = await _cached(key, session);
        }
        // FFmpeg commonly sends bytes=0- even for whole HLS segments. A warmed
        // complete segment can answer open, suffix and explicit byte ranges.
        if (cached == null &&
            range != null &&
            preferences.enabled &&
            resource.persist &&
            _cacheable(resource.uri) &&
            RegExp(r'^bytes=(\d*)-(\d*)$').hasMatch(range)) {
          cached = await _cached(
            _key(resource.uri, session.headers, null),
            session,
          );
          completeFile = cached != null;
        }
        if (cached != null) {
          _rememberOwner(
            cached.uri.pathSegments.last.replaceFirst('.bin', ''),
            session,
          );
          session.hits++;
          hits++;
          _notify();
          final length = await cached.length();
          var start = 0, end = length - 1;
          final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range ?? '');
          if (range != null && completeFile) {
            final bounds = _rangeBounds(range, length);
            if (bounds == null) {
              response.statusCode = 416;
              response.headers.set('Content-Range', 'bytes */$length');
              return;
            }
            (start, end) = bounds;
            response.statusCode = 206;
            response.headers.set('Content-Range', 'bytes $start-$end/$length');
          } else if (match != null) {
            response.statusCode = 206;
            response.headers.set(
              'Content-Range',
              'bytes ${match[1]}-${match[2]}/*',
            );
          } else if (range != null) {
            // Open/suffix ranges need upstream size semantics; don't reuse.
            await _relay(request, session, resource, key, cache: false);
            return;
          }
          response.headers.set('Accept-Ranges', 'bytes');
          response.contentLength = end - start + 1;
          if (request.method != 'HEAD') {
            await response.addStream(cached.openRead(start, end + 1));
          }
        } else {
          _yieldBackground();
          await _relay(
            request,
            session,
            resource,
            key,
            cache:
                preferences.enabled &&
                resource.persist &&
                _cacheable(resource.uri),
          );
        }
      } finally {
        _release(_pinned, key);
        if (range != null) _release(_pinned, wholeKey);
        if (NakuDevice.isTV) {
          if (totalCacheBytes > preferences.quotaMB * 1024 * 1024) _scheduleTVTrim();
        } else if (totalCacheBytes > preferences.quotaMB * 1024 * 1024) {
          await _serialized(() => _pruneUnlocked(refreshExternal: false));
        }
      }
    } catch (error) {
      try {
        final status = error is DioException
            ? error.response?.statusCode
            : null;
        response.statusCode = status != null && status >= 400 && status < 500
            ? status
            : 502;
      } catch (_) {}
    } finally {
      if (counted) _foreground = (_foreground - 1).clamp(0, 1000);
      try {
        await response.close();
      } catch (_) {}
    }
  }

  void _yieldBackground() {
    for (final session in _sessions.values) {
      if (!_promoted.containsKey(session._fetchKey)) {
        session._token?.cancel('播放优先');
      }
    }
  }

  (int, int)? _rangeBounds(String range, int length) {
    final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
    if (match == null || length <= 0 || range.length > 200) return null;
    if (match[1]!.isEmpty) {
      final suffix = int.tryParse(match[2]!);
      return suffix == null || suffix <= 0
          ? null
          : ((length - suffix).clamp(0, length - 1), length - 1);
    }
    final start = int.tryParse(match[1]!);
    final end = match[2]!.isEmpty ? length - 1 : int.tryParse(match[2]!);
    if (start == null || end == null || start >= length || end < start) {
      return null;
    }
    return (start, end.clamp(0, length - 1));
  }

  Future<void> _relay(
    HttpRequest request,
    CinemaCacheSession session,
    _Resource resource,
    String key, {
    required bool cache,
  }) async {
    final token = CancelToken();
    session._requests.add(token);
    final deadline = Timer(
      const Duration(seconds: 60),
      () => token.cancel('片段超时'),
    );
    try {
      if (resource.persist) session.networkMediaUri = resource.uri;
      final revision = session._networkRevision;
      final upstream = await session._transport.playbackStream(
        resource.uri,
        session.headers,
        cancel: token,
        range: request.headers.value('range'),
        metadata: !resource.persist,
      );
      if (resource.persist) {
        session.networkRoute = session._isDirectOnly
            ? '直连'
            : upstream.extra['cinemaRoute'] as String? ?? '';
      }
      final response = request.response;
      response.statusCode = upstream.statusCode ?? 200;
      for (final name in ['content-type', 'content-range', 'accept-ranges']) {
        final value = upstream.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      final range = request.headers.value('range');
      var storeKey = key;
      final contentType = upstream.headers.value('content-type')?.toLowerCase();
      if (contentType != null &&
          (contentType.startsWith('text/html') ||
              contentType.startsWith('application/json'))) {
        cache = false;
      }
      if (range == null && upstream.statusCode != 200) cache = false;
      if (range != null) {
        final bounds = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
        final returned = RegExp(
          r'^bytes (\d+)-(\d+)/',
        ).firstMatch(upstream.headers.value('content-range') ?? '');
        final fullRange = RegExp(
          r'^bytes 0-(\d+)/(\d+)$',
        ).firstMatch(upstream.headers.value('content-range') ?? '');
        final wholeResponse =
            range == 'bytes=0-' &&
            (upstream.statusCode == 200 ||
                upstream.statusCode == 206 &&
                    fullRange != null &&
                    int.parse(fullRange[1]!) + 1 == int.parse(fullRange[2]!));
        if (wholeResponse) {
          storeKey = _key(resource.uri, session.headers, null);
        } else if (upstream.statusCode != 206 ||
            bounds == null ||
            returned == null ||
            bounds[1] != returned[1] ||
            bounds[2] != returned[2]) {
          cache = false;
        }
      }
      final length = int.tryParse(
        upstream.headers.value('content-length') ?? '',
      );
      if (length != null) response.contentLength = length;
      var builder = cache ? BytesBuilder(copy: false) : null;
      Future<File?>? writing;
      // Forward the first bytes immediately. Batch subsequent tiny socket
      // writes without allowing an unbounded queue on a slow decoder.
      var unflushed = 64 * 1024;
      await for (final chunk in upstream.data!.stream) {
        if (session.closed) {
          token.cancel();
          break;
        }
        session.downloadedBytes += chunk.length;
        if (builder != null) {
          if (builder.length + chunk.length > 32 * 1024 * 1024) {
            builder = null;
          } else {
            builder.add(chunk);
            if (length != null &&
                builder.length == length &&
                request.method != 'HEAD') {
              writing = _storeReceived(
                storeKey,
                builder.takeBytes(),
                session,
                revision,
              );
              builder = null;
            }
          }
        }
        if (request.method != 'HEAD') {
          response.add(chunk);
          unflushed += chunk.length;
          if (!NakuDevice.isTV || unflushed >= 64 * 1024) {
            await response.flush();
            unflushed = 0;
          }
        } else {
          token.cancel();
          break;
        }
      }
      if (length == null &&
          builder != null &&
          builder.length > 0 &&
          !token.isCancelled) {
        writing = _storeReceived(
          storeKey,
          builder.takeBytes(),
          session,
          revision,
        );
      }
      // End the HTTP body before waiting on the serialized disk queue,
      // including for chunked CDN responses without Content-Length.
      if (NakuDevice.isTV && writing != null) await response.close();
      await writing;
    } finally {
      deadline.cancel();
      token.cancel();
      session._requests.remove(token);
    }
  }

  String _rewrite(
    CinemaCacheSession session,
    Uri base,
    String text, {
    bool allowsVideoPreview = false,
    int? prefixSegments,
  }) {
    final lines = text.split('\n'), out = <String>[], segments = <_Segment>[];
    final uriAttribute = RegExp(r'URI="([^"]+)"');
    double time = 0, duration = 0;
    String? range;
    int lastRangeEnd = 0;
    final master = text.contains('#EXT-X-STREAM-INF:');
    final live = !master && !text.contains('#EXT-X-ENDLIST');
    for (final raw in lines) {
      final line = raw.trim();
      if (line.startsWith('#EXTINF:')) {
        duration = double.tryParse(line.substring(8).split(',').first) ?? 0;
      }
      if (line.startsWith('#EXT-X-BYTERANGE:')) {
        final values = line.substring(17).split('@');
        final length = int.tryParse(values.first) ?? 0;
        final start = values.length == 2
            ? int.tryParse(values[1]) ?? 0
            : lastRangeEnd;
        range = 'bytes=$start-${start + length - 1}';
        lastRangeEnd = start + length;
      }
      if (line.isNotEmpty && !line.startsWith('#')) {
        final uri = base.resolve(line);
        out.add(session._localURL(uri, manifest: master));
        if (!master && !live && duration > 0) {
          segments.add(_Segment(uri, time, duration, range));
          // A speculative reader never serves this rewritten playlist.
          // Avoid creating thousands of local URLs for only two segments.
          if (prefixSegments != null && segments.length >= prefixSegments) {
            break;
          }
        }
        time += duration;
        duration = 0;
        range = null;
      } else {
        out.add(
          !raw.contains('URI="') ? raw : raw.replaceAllMapped(uriAttribute, (match) {
            final uri = base.resolve(match[1]!);
            final manifest =
                line.startsWith('#EXT-X-MEDIA:') ||
                line.startsWith('#EXT-X-I-FRAME-STREAM-INF:');
            final key =
                line.startsWith('#EXT-X-KEY:') ||
                line.startsWith('#EXT-X-SESSION-KEY:');
            return 'URI="${session._localURL(uri, manifest: manifest, persist: !key, rendition: manifest)}"';
          }),
        );
      }
    }
    if (!master && !live) {
      final key = base.toString();
      session._playlists[key] = segments;
      // Encrypted segments and fMP4 segments requiring an init map cannot
      // be opened by themselves. Keep the time preview useful for those.
      if (allowsVideoPreview &&
          !text.contains('#EXT-X-KEY:') &&
          !text.contains('#EXT-X-MAP:')) {
        session._previewPlaylists[key] = segments;
      } else {
        session._previewPlaylists.remove(key);
      }
      _protectionRevision++;
    }
    return out.join('\n');
  }

  Future<File?> _prefetch(
    CinemaCacheSession session, {
    int? seconds,
    int? maxSegments,
    int? byteLimit,
  }) async {
    File? first;
    if (session.prefetching ||
        _background > 0 ||
        session.closed ||
        session.buffering ||
        !session.backgroundPrefetchAllowed ||
        !preferences.enabled) {
      return first;
    }
    if (session._lastPrefetchAt != null &&
        DateTime.now().difference(session._lastPrefetchAt!).inSeconds < 4) {
      return first;
    }
    session._lastPrefetchAt = DateTime.now();
    session.prefetching = true;
    try {
      final startPosition = session.position;
      var segments = 0;
      var remainingBytes = byteLimit;
      for (final playlist in session._playlists.values.toList()) {
        for (final segment in playlist) {
          if (session.closed ||
              session.buffering ||
              !session.backgroundPrefetchAllowed ||
              !preferences.enabled) {
            return first;
          }
          if (segment.start + segment.duration < session.position) continue;
          if (segment.start >
              session.position +
                  (seconds ??
                      CinemaPlaybackBufferPolicy(
                        session.playbackRate,
                      ).prefetchSeconds(preferences.forwardSeconds))) {
            break;
          }
          // One background request at a time; no new traffic while playback
          // has a pending request. Pausing remains eligible for prefetch.
          if (_foreground > 0) return first;
          if (maxSegments != null && !_cacheable(segment.uri)) return first;
          if ((session.position - startPosition).abs() > 30) return first;
          if (maxSegments != null && segments >= maxSegments) return first;
          final remaining = remainingBytes;
          if (remaining != null && remaining <= 0) return first;
          final file = remaining == null
              ? await _fetch(session, segment)
              : await _fetch(session, segment, byteLimit: remaining);
          if (segments == 0) first = file;
          segments++;
          if (remaining != null) {
            if (file == null) return first;
            remainingBytes = remaining - await file.length();
          }
        }
      }
      return first;
    } finally {
      session.prefetching = false;
      _notify();
    }
  }

  Future<void> warmNext(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    String? titleKey,
    ({int width, int height})? playingSize,
    CinemaMediaRoutingPolicy routingPolicy =
        CinemaMediaRoutingPolicy.configured,
  }) async {
    await tryWarmNext(
      url,
      headers,
      cancel: cancel,
      titleKey: titleKey,
      playingSize: playingSize,
      routingPolicy: routingPolicy,
    );
  }

  // Match the active raster, never use the size label as proof of quality.
  // Repeated audio groups can point to one video playlist. For multiple
  // equivalent encodes use the same bandwidth ordering as the player.
  // Distinct codec families or dynamic ranges need foreground negotiation.
  CinemaHlsVariant? _warmVariant(
    List<CinemaHlsVariant> variants,
    ({int width, int height})? size,
  ) {
    if (size == null || size.width <= 0 || size.height <= 0) return null;
    final matching = variants
        .where(
          (v) =>
              v.width == size.width &&
              v.height == size.height &&
              v.uri.userInfo.isEmpty,
        )
        .toList();
    if (matching.isEmpty) return null;
    if (matching.every((v) => v.uri == matching.first.uri)) {
      return matching.first;
    }
    final first = matching.first;
    if (matching.any(
      (v) =>
          v.codec != first.codec ||
          v.videoRange.toUpperCase() != first.videoRange.toUpperCase() ||
          v.codecs.toLowerCase() != first.codecs.toLowerCase(),
    )) {
      return null;
    }
    return cinemaPreferredHlsVariant(matching);
  }

  /// True only when the first media segment can be reused after closing
  /// this speculative session. A manifest alone is not a warm episode.
  Future<bool> tryWarmNext(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    String? titleKey,
    ({int width, int height})? playingSize,
    CinemaMediaRoutingPolicy routingPolicy =
        CinemaMediaRoutingPolicy.configured,
  }) async {
    bool unavailable() =>
        _disposed ||
        cancel?.isCancelled == true ||
        !preferences.enabled ||
        preferences.nextSeconds <= 0 ||
        _foreground > 0 ||
        _background > 0 ||
        (_historyKeys != null && titleKey == null);
    if (unavailable()) return false;
    CinemaCacheSession? warming;
    Timer? deadline;
    final token = cancel ?? CancelToken();
    File? first;
    try {
      final opened = await open(
        url,
        headers,
        titleKey: titleKey,
        routingPolicy: routingPolicy,
      );
      if (opened == null) return false;
      final session = opened.session;
      warming = session;
      session._warmManifestOnly = true;
      session._timer?.cancel();
      unawaited(token.whenCancel.then((_) => session.close()));
      deadline = Timer(
        const Duration(seconds: 6),
        () => token.cancel('下一集预热已到时限'),
      );
      final visited = <Uri>{};
      var uri = Uri.parse(url);
      for (var i = 0; i < 4; i++) {
        if (unavailable() ||
            token.isCancelled ||
            session.closed ||
            !visited.add(uri)) {
          return false;
        }
        // Foreground reads can preempt even the next episode's manifest.
        session._token = token;
        _background++;
        late final ({String text, Uri uri}) document;
        try {
          document = await session._transport.document(
            uri,
            session.headers,
            cancel: token,
            rememberVOD: Platform.isMacOS && titleKey != null,
          );
        } finally {
          _background--;
          if (identical(session._token, token)) session._token = null;
        }
        if (unavailable() || token.isCancelled || session.closed) return false;
        uri = document.uri;
        visited.add(uri);
        final text = document.text;
        if (!text.trimLeft().startsWith('#EXTM3U')) return false;
        if (text.contains('#EXT-X-STREAM-INF:')) {
          final variant = _warmVariant(
            cinemaHlsVariants(text, uri),
            playingSize,
          );
          if (variant == null) return false;
          uri = variant.uri;
          continue;
        }
        if (!text.contains('#EXT-X-ENDLIST')) return false;
        _rewrite(session, uri, text, prefixSegments: 2);
        session._warmManifestOnly = false;
        first = await _prefetch(
          session,
          seconds: preferences.nextSeconds,
          maxSegments: 2,
          byteLimit: 16 * 1024 * 1024,
        );
        break;
      }
    } catch (_) {
      return false;
    } finally {
      deadline?.cancel();
      try {
        await warming?.close();
      } on FileSystemException {
        first = null;
      }
      if (!token.isCancelled && cancel == null) token.cancel();
    }
    // Quota pressure or a history change may have retired the file during
    // session teardown. Leave a later idle interval free to try again.
    if (first == null || cancel?.isCancelled == true) return false;
    final cached = await first.stat();
    return cached.type == FileSystemEntityType.file && cached.size > 0;
  }

  // Start with two maximum-size segments of headroom. One serialized
  // sweep frees a batch, leaving reads independent of directory size.
  Future<void>? _tvTrim;
  void _scheduleTVTrim() {
    final quota = preferences.quotaMB * 1024 * 1024;
    final headroom = min(64 << 20, quota ~/ 16);
    if (_disposed || _tvTrim != null || totalCacheBytes < quota - headroom) return;
    _tvTrim = _serialized(() async {
      if (_disposed || totalCacheBytes < quota - headroom) return;
      await _pruneUnlocked(
        refreshExternal: false,
        targetBytes: quota - 3 * headroom,
      );
    }).catchError((Object _) {}).whenComplete(() => _tvTrim = null);
  }

  Set<String> _tvPlaybackWindow() {
    final keys = <String>{};
    for (final session in _sessions.values) {
      if (session.closed) continue;
      for (final playlist in session._playlists.values) {
        for (final segment in playlist) {
          if (segment.start > session.position + 75) break;
          if (segment.start + segment.duration < session.position - 30) continue;
          keys.add(_key(segment.uri, session.headers, segment.range));
          if (segment.range != null) keys.add(_key(segment.uri, session.headers, null));
        }
      }
    }
    return keys;
  }

  Future<void> _prune() => _serialized(_pruneUnlocked);

  Future<void> _pruneUnlocked({
    Set<String> preserve = const {},
    bool protectActive = false,
    bool refreshExternal = true,
    int? targetBytes,
  }) async {
    if (_directory == null || !await _directory!.exists()) return;
    final files = <CinemaCacheFile>[];
    await for (final entity in _directory!.list(followLinks: false)) {
      if (entity is! File) continue;
      final stat = await entity.stat();
      if (entity.path.endsWith('.bin')) {
        files.add((file: entity, stat: stat));
      } else if (entity.path.endsWith('.part') &&
          DateTime.now().difference(stat.modified).inHours > 1) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
    bytesUsed = files.fold(0, (sum, f) => sum + f.stat.size);
    final videoPaths = {for (final f in files) f.file.path};
    // Artwork writes are coalesced. A video segment can reuse this inventory
    // without walking thousands of posters on its playback path.
    if (refreshExternal && diskFiles != null) {
      final entries = await diskFiles!.entries();
      _externalFiles
        ..clear()
        ..addEntries(entries.map((entry) => MapEntry(entry.file.path, entry)));
    }
    final external = _externalFiles.values;
    otherBytes =
        (diskFiles?.originalBytes ?? 0) +
        external.fold<int>(0, (n, f) => n + f.stat.size);
    DateTime lastUsed(FileStat stat) =>
        stat.accessed.isAfter(stat.modified) ? stat.accessed : stat.modified;
    files.addAll(external);
    files.sort((a, b) => lastUsed(a.stat).compareTo(lastUsed(b.stat)));
    final quota = preferences.quotaMB * 1024 * 1024;
    final target = min(targetBytes ?? quota, quota);
    // Defer eviction of recently played and immediately upcoming segments.
    // This preference never overrides the hard limit or a manual clear.
    final window = NakuDevice.isTV && !protectActive && totalCacheBytes > target
        ? _tvPlaybackWindow()
        : const <String>{};
    bool nearPlayer(CinemaCacheFile f) => videoPaths.contains(f.file.path) &&
        window.contains(f.file.uri.pathSegments.last.replaceFirst('.bin', ''));
    final ordered = window.isEmpty ? files : [
      ...files.where((f) => !nearPlayer(f)),
      ...files.where(nearPlayer),
    ];
    var revision = -1;
    var liveProtection = <String>{};
    for (final item in ordered) {
      if (!videoPaths.contains(item.file.path)) {
        if (totalCacheBytes <= target) continue;
        try {
          if (await FileSystemEntity.type(item.file.path, followLinks: false) !=
              FileSystemEntityType.file) {
            continue;
          }
          final fresh = await item.file.stat();
          if (fresh.changed != item.stat.changed ||
              fresh.size != item.stat.size ||
              lastUsed(fresh).isAfter(lastUsed(item.stat))) {
            continue;
          }
          await item.file.delete();
          _externalFiles.remove(item.file.path);
          otherBytes -= item.stat.size;
        } on FileSystemException {
          /* Another cache user retired or replaced this entry. */
        }
        continue;
      }
      final name = item.file.uri.pathSegments.last.replaceFirst('.bin', '');
      final owners = _owners[name];
      final active = _sessions.values.any(
        (s) =>
            !s.closed &&
            s.titleKey != null &&
            (owners?.contains(s.titleKey) ?? false),
      );
      final orphan =
          _historyKeys != null &&
          owners != null &&
          !owners.any(_historyKeys!.contains);
      if (totalCacheBytes <= target && !orphan) continue;
      if (window.contains(name) && totalCacheBytes <= quota && !orphan) continue;
      if (protectActive && revision != _protectionRevision) {
        liveProtection = _protectedKeys();
        revision = _protectionRevision;
      }
      if (_pinned.containsKey(name) ||
          preserve.contains(name) ||
          liveProtection.contains(name) ||
          (orphan && active && totalCacheBytes <= quota)) {
        continue;
      }
      try {
        await item.file.delete();
        bytesUsed -= item.stat.size;
        _owners.remove(name);
      } catch (_) {}
    }
    final existing = videoPaths
        .map(
          (path) => File(path).uri.pathSegments.last.replaceFirst('.bin', ''),
        )
        .toSet();
    _owners.removeWhere((key, _) => !existing.contains(key));
    await _saveOwners();
    _notify();
  }

  Set<String> _protectedKeys() {
    final result = {..._pinned.keys};
    for (final session in _sessions.values) {
      if (session.closed) continue;
      final title = session.titleKey;
      if (title != null) {
        result.addAll(
          _owners.entries
              .where((entry) => entry.value.contains(title))
              .map((entry) => entry.key),
        );
      }
      for (final resource in session._resources.values) {
        if (!resource.manifest && resource.persist) {
          result.add(_key(resource.uri, session.headers, null));
        }
      }
      for (final playlist in session._playlists.values) {
        for (final segment in playlist) {
          result.add(_key(segment.uri, session.headers, segment.range));
        }
      }
    }
    return result;
  }

  /// Snapshot of temporary video fragments only. Downloads and library data
  /// are outside this directory. Active titles/resources share clear() guards.
  Future<({int totalBytes, int protectedBytes, int clearableBytes})>
  usage() async {
    await initialize();
    return _serialized(() async {
      final protected = _protectedKeys();
      var total = 0, retained = 0;
      await for (final entity in _directory!.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.bin')) continue;
        final stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        total += stat.size;
        final key = entity.uri.pathSegments.last.replaceFirst('.bin', '');
        if (protected.contains(key)) retained += stat.size;
      }
      return (
        totalBytes: total,
        protectedBytes: retained,
        clearableBytes: total - retained,
      );
    });
  }

  Future<void> clear() async {
    await initialize();
    for (final session in _sessions.values) {
      if (!_promoted.containsKey(session._fetchKey)) {
        session._token?.cancel('清理缓存');
      }
    }
    await _serialized(() async {
      var protected = _protectedKeys();
      var revision = _protectionRevision;
      await for (final entity in _directory!.list(followLinks: false)) {
        if (revision != _protectionRevision) {
          protected = _protectedKeys();
          revision = _protectionRevision;
        }
        final key = entity.uri.pathSegments.last.replaceFirst('.bin', '');
        if (entity is File &&
            entity.path.endsWith('.bin') &&
            !_pinned.containsKey(key) &&
            !protected.contains(key)) {
          try {
            await entity.delete();
          } on FileSystemException {
            /* In use. */
          }
        }
      }
      await _pruneUnlocked(preserve: protected, protectActive: true);
    });
  }

  Future<void> configure(CinemaCachePreferences value) async {
    preferences = value;
    if (!value.enabled) {
      for (final session in _sessions.values) {
        session._token?.cancel('缓存已关闭');
      }
    }
    if (_directory != null) await _prune();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> shutdown() async {
    _scheduledSweep?.cancel();
    _periodicSweep?.cancel();
    _scheduledSweep = _periodicSweep = null;
    if (diskFiles?.onWrite == _queueSweep) diskFiles?.onWrite = null;
    for (final session in _sessions.values.toList()) {
      await session.close();
    }
    await _server?.close(force: true);
    await _backgroundSweep;
    await _tvTrim;
    _server = null;
    _starting = null;
  }

  @override
  void dispose() {
    _historyStore?.removeListener(_historyChanged);
    _disposed = true;
    _directTransport?.dio.close(force: true);
    unawaited(shutdown());
    super.dispose();
  }
}
