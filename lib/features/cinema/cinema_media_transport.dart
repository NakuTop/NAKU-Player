import 'dart:async';
import 'dart:io' show Platform;
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, debugDefaultTargetPlatformOverride, kDebugMode, TargetPlatform;
import 'dart:convert';
import 'dart:typed_data';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:pointycastle/api.dart' show KeyParameter, ParametersWithIV;
import 'cinema_hls_probe_sample.dart';
import 'cinema_video_metadata.dart';
import 'cinema_playback_buffer.dart';
import 'cinema_media_routing.dart';
import 'package:dio/dio.dart';
import 'package:kazumi/request/core/network_config.dart';

/// Flutter tests default to Android on any host. Only opt in to the Android
/// transport on Android hardware or when a test explicitly simulates it.
bool get cinemaAndroidMedia =>
    NakuDevice.isTV || Platform.isAndroid ||
    kDebugMode && debugDefaultTargetPlatformOverride == TargetPlatform.android;

// Probe results live only long enough to hand a VOD to its foreground player.
class _PreparedPlayback {
  final openings = <String, _TVOpening>{};
  final documents =
      <String, ({DateTime expires, Uri base, String text, Set<int>? probePositions})>{};
  final segments =
      <
        String,
        ({
          DateTime expires,
          Uint8List prefix,
          int total,
          String etag,
          String type,
        })
      >{};
  static final instances = Expando<_PreparedPlayback>();

  static Duration? lifetime(Headers headers, {int ceiling = 12}) {
    final policy = (headers['cache-control'] ?? const <String>[])
        .join(',')
        .toLowerCase();
    if (RegExp(r'no-store|no-cache|private').hasMatch(policy) ||
        headers['set-cookie'] != null ||
        (headers['vary'] ?? const <String>[])
            .expand((v) => v.toLowerCase().split(','))
            .any((v) => v.trim().isNotEmpty && v.trim() != 'accept-encoding')) {
      return null;
    }
    final maxAge = int.tryParse(
      RegExp(r'max-age\s*=\s*(\d+)').firstMatch(policy)?[1] ?? '',
    );
    final age = int.tryParse(headers.value('age') ?? '') ?? 0;
    final seconds = maxAge == null ? 12 : (maxAge - age).clamp(0, ceiling);
    return seconds > 0 ? Duration(seconds: seconds) : null;
  }
}

/// A single-use transfer of an in-progress response. Keep the HTTP body
/// paused after inspection so losing sources cannot fill the TV's heap.
class _TVOpening {
  _TVOpening(this.prefix, this.tail, this.token, this.response, this.total);
  final Uint8List prefix;
  final StreamIterator<Uint8List> tail;
  final CancelToken token;
  final Response<ResponseBody> response;
  final int total;
  late final Timer expiry;

  // Verify on the existing socket. Keep small segments in full, but read
  // only another bounded prefix for large ones. Media3 takes over the same
  // iterator after consuming these exact bytes.
  Future<Uint8List?>? _remainder;
  Future<({int bytes, double mbps})?> verify(int prefixMicros) async {
    final watch = Stopwatch()..start();
    final bytes = await (_remainder ??= _readAhead());
    if (bytes == null) return null;
    final count = prefix.length + bytes.length;
    final micros = (prefixMicros + watch.elapsedMicroseconds).clamp(1, 100000000);
    return (bytes: count, mbps: count * 8 / micros);
  }

  Future<Uint8List?> _readAhead() async {
    final rest = BytesBuilder(copy: false);
    final goal = total <= 768 * 1024 ? total : 512 * 1024;
    try {
      while (prefix.length + rest.length < goal) {
        if (!await tail.moveNext() ||
            prefix.length + rest.length + tail.current.length > total) {
          return null;
        }
        rest.add(tail.current);
      }
      return rest.takeBytes();
    } catch (_) {
      return null;
    }
  }

  void discard() {
    expiry.cancel();
    token.cancel();
    unawaited(tail.cancel());
  }

  Response<ResponseBody> take(bool ranged, CancelToken? cancel) {
    expiry.cancel();
    if (cancel != null) {
      unawaited(cancel.whenCancel.then((_) => token.cancel()));
    }
    Stream<Uint8List> forward() async* {
      var sent = prefix.length;
      try {
        yield prefix;
        final pending = _remainder;
        if (pending != null) {
          final rest = await pending;
          if (rest == null) throw const FormatException('视频片段传输中断');
          sent += rest.length;
          if (rest.isNotEmpty) yield rest;
        }
        while (sent < total && await tail.moveNext()) {
          sent += tail.current.length;
          if (sent > total) throw const FormatException('视频片段长度异常');
          yield tail.current;
        }
        if (sent != total) throw const FormatException('视频片段传输中断');
      } finally {
        discard();
      }
    }

    final status = ranged ? 206 : 200;
    return Response(
      requestOptions: response.requestOptions,
      statusCode: status,
      extra: response.extra,
      headers: Headers.fromMap({
        'content-type': [response.headers.value('content-type') ?? 'application/octet-stream'],
        'content-length': ['$total'],
        'accept-ranges': ['bytes'],
        if (ranged) 'content-range': ['bytes 0-${total - 1}/$total'],
      }),
      data: ResponseBody(forward(), status),
    );
  }
}

/// Bounded, proxy-aware requests shared by probes and the persistent HLS cache.
class CinemaMediaTransport {
  static const _directConfig = NetworkConfig(
    followSystemProxy: false,
    enableLog: false,
  );

  factory CinemaMediaTransport.direct({CinemaMediaNetwork? network}) {
    return CinemaMediaTransport._direct(
      Dio(
        BaseOptions(
          connectTimeout: _directConfig.connectTimeout,
          receiveTimeout: _directConfig.receiveTimeout,
        ),
      )..httpClientAdapter = _directConfig.createAdapter(),
      network,
    );
  }

  CinemaMediaTransport({Dio? dio, CinemaMediaRouter? router})
    : dio = dio ?? _create(),
      router = router ?? (dio == null ? CinemaMediaRouter.instance : null),
      _network = null;

  CinemaMediaTransport._direct(this.dio, this._network) : router = null;

  final CinemaMediaRouter? router;
  final Dio dio;
  final CinemaMediaNetwork? _network;
  int? _observedNetwork;
  _PreparedPlayback get _prepared {
    final scope = router ?? _network ?? dio;
    return _PreparedPlayback.instances[scope] ??= _PreparedPlayback();
  }

  String _resourceKey(Uri uri, Map<String, String> headers) {
    final keys = headers.keys.toList()..sort();
    return jsonEncode([
      '${router?.networkRevision ?? _network?.revision ?? 0}',
      if (NakuDevice.isTV) CinemaMediaNetwork.instance.revision,
      uri.toString(),
      {for (final key in keys) key: headers[key]},
    ]);
  }

  void _offerOpening(String key, _TVOpening opening, Duration ttl) {
    final pending = _prepared.openings;
    pending.remove(key)?.discard();
    while (pending.length >= 3) {
      pending.remove(pending.keys.first)?.discard();
    }
    pending[key] = opening;
    final limit = Duration(seconds: opening.total <= 768 * 1024 ? 8 : 4);
    opening.expiry = Timer(ttl < limit ? ttl : limit, () {
      if (identical(pending[key], opening)) pending.remove(key);
      opening.discard();
    });
  }

  void keepSample(
    Uri uri,
    Map<String, String> headers,
    Response<ResponseBody> response,
    Uint8List bytes,
  ) {
    final ttl = _PreparedPlayback.lifetime(response.headers);
    const maxBytes = 3 * 1024 * 1024;
    if (ttl == null || bytes.isEmpty || bytes.length > maxBytes) return;
    final bounds = RegExp(
      r'^bytes 0-(\d+)/(\d+)$',
    ).firstMatch(response.headers.value('content-range') ?? '');
    if (response.statusCode != 206 ||
        bounds == null ||
        int.parse(bounds[1]!) + 1 != bytes.length) {
      return;
    }
    final total = int.parse(bounds[2]!);
    final etag = response.headers.value('etag') ?? '';
    if (total < bytes.length ||
        (total > bytes.length && !RegExp(r'^"[^"]*"$').hasMatch(etag))) {
      return;
    }
    final entries = _prepared.segments, key = _resourceKey(uri, headers);
    entries.remove(key);
    entries.removeWhere((_, e) => !DateTime.now().isBefore(e.expires));
    var size = entries.values.fold<int>(
      bytes.length,
      (total, e) => total + e.prefix.length,
    );
    while (entries.length >= 12 || size > maxBytes) {
      size -= entries.remove(entries.keys.first)!.prefix.length;
    }
    entries[key] = (
      expires: DateTime.now().add(ttl),
      prefix: bytes,
      total: total,
      etag: etag,
      type:
          response.headers.value('content-type') ?? 'application/octet-stream',
    );
  }

  Future<Response<ResponseBody>> playbackStream(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    String? range,
    bool metadata = false,
  }) async {
    if (!metadata && (range == null || range == 'bytes=0-')) {
      final key = _resourceKey(uri, headers);
      final opening = _prepared.openings.remove(key);
      if (opening != null) {
        if (!opening.token.isCancelled && cancel?.isCancelled != true) {
          debugPrint('NAKU-TV startup takeoverBytes=${opening.prefix.length} total=${opening.total}');
          return opening.take(range != null, cancel);
        }
        opening.discard();
      }
      final sample = _prepared.segments.remove(key);
      if (sample != null && DateTime.now().isBefore(sample.expires)) {
        final status = range == null ? 200 : 206;
        final responseHeaders = Headers.fromMap({
          'content-length': ['${sample.total}'],
          'content-type': [sample.type],
          'accept-ranges': ['bytes'],
          if (range != null)
            'content-range': ['bytes 0-${sample.total - 1}/${sample.total}'],
        });
        if (sample.prefix.length == sample.total) {
          return Response(
            requestOptions: RequestOptions(path: uri.toString()),
            statusCode: status,
            headers: responseHeaders,
            data: ResponseBody(Stream.value(sample.prefix), status),
          );
        }
        final offset = sample.prefix.length;
        try {
          final tail = await stream(
            uri,
            {...headers, 'If-Range': sample.etag},
            cancel: cancel,
            range: 'bytes=$offset-',
          );
          if (tail.statusCode == 206 &&
              tail.headers.value('etag') == sample.etag &&
              tail.headers.value('content-range') ==
                  'bytes $offset-${sample.total - 1}/${sample.total}') {
            Stream<Uint8List> joined() async* {
              yield sample.prefix;
              yield* tail.data!.stream;
            }

            return Response(
              requestOptions: tail.requestOptions,
              statusCode: status,
              extra: tail.extra,
              headers: responseHeaders,
              data: ResponseBody(joined(), status),
            );
          }
          if (tail.statusCode == 200) return tail;
          await tail.data?.stream.listen((_) {}).cancel();
        } on DioException {
          if (cancel?.isCancelled == true) rethrow;
        }
      }
    }
    final response = await stream(
      uri,
      headers,
      cancel: cancel,
      range: range,
      metadata: metadata,
    );
    // Internal provenance, never copied from an upstream HTTP header. A
    // prefetched prefix or shared socket must not inflate TV delivery speed.
    if (NakuDevice.isTV && !metadata) {
      response.extra = {...response.extra, 'nakuFreshOriginRead': true};
    }
    return response;
  }

  static Dio _create() {
    final config = NetworkConfig.forMedia();
    return Dio(
      BaseOptions(
        connectTimeout: config.connectTimeout,
        receiveTimeout: const Duration(seconds: 12),
        sendTimeout: config.sendTimeout,
      ),
    )..httpClientAdapter = config.createAdapter();
  }

  Future<Response<ResponseBody>> stream(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    String? range,
    bool metadata = false,
  }) {
    if (_network case final network?) {
      final revision = network.revision;
      final previous = _observedNetwork;
      _observedNetwork = revision;
      if (previous != null && previous != revision) {
        final previousAdapter = dio.httpClientAdapter;
        dio.httpClientAdapter = _directConfig.createAdapter();
        previousAdapter.close();
      }
    }
    if (router?.active == true) {
      return router!.open(
        uri,
        headers,
        cancel: cancel,
        range: range,
        metadata: metadata,
      );
    }
    return dio.get<ResponseBody>(
      uri.toString(),
      cancelToken: cancel,
      options: Options(
        responseType: ResponseType.stream,
        headers: {...headers, 'Range': ?range},
        validateStatus: (code) => code != null && code >= 200 && code < 300,
      ),
    );
  }

  Future<Uint8List> bytes(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    int limit = 2 * 1024 * 1024,
    bool partial = false,
    String? range,
    bool metadata = false,
    Duration timeout = const Duration(seconds: 20),
  }) async => (await read(
    uri,
    headers,
    cancel: cancel,
    limit: limit,
    partial: partial,
    range: range,
    metadata: metadata,
    timeout: timeout,
  )).bytes;

  Future<({Uint8List bytes, Uri uri})> read(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    int limit = 2 * 1024 * 1024,
    bool partial = false,
    String? range,
    bool metadata = false,
    bool prepareManifest = false,
    int probePosition = 0,
    bool rememberVOD = false,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final owned = CancelToken();
    if (cancel?.isCancelled == true) owned.cancel();
    if (cancel != null) {
      unawaited(cancel.whenCancel.then((_) => owned.cancel()));
    }
    final deadline = Timer(timeout, () => owned.cancel('请求超时'));
    try {
      final response = await stream(
        uri,
        headers,
        cancel: owned,
        range: range,
        metadata: metadata,
      );
      if (range == null && !partial && response.statusCode == 206) {
        throw const FormatException('片源返回不完整的媒体片段');
      }
      if (range != null && !partial && response.statusCode != 206) {
        await response.data!.stream.listen((_) {}).cancel();
        throw const FormatException('片源不支持分段范围请求');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.data!.stream) {
        if (builder.length + chunk.length > limit) {
          if (!partial) throw const FormatException('媒体片段超过缓存限制');
          builder.add(chunk.sublist(0, limit - builder.length));
          break;
        }
        builder.add(chunk);
        if (partial && builder.length >= limit) break;
      }
      var resolved = response.requestOptions.uri;
      for (final redirect in response.redirects) {
        resolved = resolved.resolveUri(redirect.location);
      }
      final body = builder.takeBytes();
      if ((prepareManifest || rememberVOD) &&
          body.length < limit &&
          response.statusCode == 200) {
        final ttl = _PreparedPlayback.lifetime(
          response.headers, ceiling: rememberVOD ? 120 : 12,
        );
        final text = utf8
            .decode(body, allowMalformed: true)
            .replaceFirst('\uFEFF', '');
        if (ttl != null &&
            text.trimLeft().startsWith('#EXTM3U') &&
            (prepareManifest && text.contains('#EXT-X-STREAM-INF:') ||
                text.contains('#EXT-X-ENDLIST') &&
                    (!rememberVOD || !text.contains('#EXT-X-KEY:') &&
                        !text.contains('#EXT-X-MAP:') && body.length <= 512 * 1024))) {
          final docs = _prepared.documents, key = _resourceKey(uri, headers);
          docs.remove(key);
          while (docs.length >= 24) {
            docs.remove(docs.keys.first);
          }
          docs[key] = (
            expires: DateTime.now().add(ttl),
            base: resolved,
            text: text,
            probePositions: prepareManifest && !rememberVOD ? {probePosition} : null,
          );
        }
      }
      return (bytes: body, uri: resolved);
    } finally {
      deadline.cancel();
      owned.cancel();
    }
  }

  Future<String> text(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
  }) async => utf8
      .decode(await bytes(uri, headers, cancel: cancel, metadata: true))
      .replaceFirst('\uFEFF', '');

  // Probe and foreground player may share a short-lived VOD manifest.
  // The probe still reads the actual segment at its own resume position.
  ({String text, Uri uri})? _startupVod(
    Uri uri,
    Map<String, String> headers, {
    required int? probePosition,
  }) {
    final doc = _prepared.documents[_resourceKey(uri, headers)];
    if (doc == null ||
        !DateTime.now().isBefore(doc.expires) ||
        !doc.text.contains('#EXT-X-ENDLIST') ||
        doc.text.contains('#EXT-X-KEY:') || doc.text.contains('#EXT-X-MAP:')) {
      return null;
    }
    // Reuse the short-lived index across seeks, but a fresh Android race at
    // an already sampled position must escape an inconclusive playlist.
    final positions = doc.probePositions;
    if (probePosition != null && positions != null &&
        (positions.length >= 32 || !positions.add(probePosition))) {
      return null;
    }
    return (text: doc.text, uri: doc.base);
  }

  Future<({String text, Uri uri})> document(
    Uri uri,
    Map<String, String> headers, {
    CancelToken? cancel,
    bool rememberVOD = false,
  }) async {
    final prepared = _prepared.documents.remove(_resourceKey(uri, headers));
    if (prepared != null &&
        DateTime.now().isBefore(prepared.expires) &&
        cancel?.isCancelled != true) {
      if (NakuDevice.isTV) debugPrint('NAKU-TV startup manifest=reused');
      return (text: prepared.text, uri: prepared.base);
    }
    // One extra handoff for a static VOD when the provider permits
    // caching. Keep the original playlist, never another session's loopback URLs.
    final result = await read(
      uri,
      headers,
      cancel: cancel,
      metadata: true,
      rememberVOD: rememberVOD && (cinemaAndroidMedia || Platform.isMacOS),
    );
    return (
      text: utf8.decode(result.bytes).replaceFirst('\uFEFF', ''),
      uri: result.uri,
    );
  }
}

enum CinemaQualityEvidence { unknown, manifest, videoHeader }

enum CinemaMediaStage {
  playlist('播放清单'),
  segment('视频分片'),
  file('视频文件'),
  startup('起播'),
  firstFrame('首帧'),
  playback('播放中');

  const CinemaMediaStage(this.label);
  final String label;
}

bool cinemaIsFullHDRaster(int? width, int? height) =>
    width == 1920 && height == 1080;

class CinemaMediaProbeResult {
  const CinemaMediaProbeResult({
    required this.ok,
    required this.elapsedMs,
    this.mediaQueueMs = 0,
    this.tvCompletion,
    this.sampleBytes = 0,
    this.segmentBytes = 0,
    this.segmentHost,
    this.sampledRange,
    this.sampledAt,
    this.firstByteMs,
    this.stage,
    this.playlistRead = false,
    this.mbps,
    this.width,
    this.height,
    this.bitrate,
    this.viaProxy,
    this.networkRevision,
    this.reason = '',
    this.codec = '',
    this.hlsVariants = const [],
    this.hlsFallbackSource,
    this.hlsFallbackVariants = const {},
    this.hasUhdVariant = false,
    this.qualityEvidence = CinemaQualityEvidence.unknown,
  });
  final CinemaMediaStage? stage;
  final bool playlistRead;
  final String codec;
  final List<Uri> hlsVariants;
  final Uri? hlsFallbackSource;
  final Map<Uri, Uri> hlsFallbackVariants;
  final bool hasUhdVariant;
  final CinemaQualityEvidence qualityEvidence;
  final bool ok;
  final int elapsedMs;
  final Future<CinemaMediaProbeResult?>? tvCompletion;
  final int mediaQueueMs, sampleBytes, segmentBytes;

  /// Keep the measured rate for display. A TV reads a small HLS range when
  /// starting. Charge its connection latency once per complete segment rather
  /// than once per 256 KiB of that segment. Never extrapolate a tiny burst.
  double? get startupMbps {
    final speed = mbps;
    final wait = firstByteMs ?? 0;
    if (speed == null || !speed.isFinite || speed <= 0 ||
        wait <= 0 || sampleBytes < 128 * 1024 || segmentBytes <= sampleBytes) {
      return speed;
    }
    final totalMs = sampleBytes * 8 / (speed * 1000);
    final bodyMs = totalMs - wait;
    if (bodyMs < 12) return speed;
    final expected = wait + bodyMs * segmentBytes / sampleBytes;
    return (segmentBytes * 8 / (expected * 1000)).clamp(speed, speed * 2.5);
  }
  final String? segmentHost;
  final DateTime? sampledAt;

  // A resolution may stay the same for hours, but a speed measured before
  // leaving the detail page must not win a later race on stale throughput.
  static const startupLifetime = Duration(seconds: 12);
  bool freshForStartup(DateTime now) {
    final stamp = sampledAt;
    return stamp == null ||
        !now.isBefore(stamp) && now.difference(stamp) < startupLifetime;
  }

  final ({double start, double end})? sampledRange;
  bool covers(int position) {
    final range = sampledRange;
    return ok &&
        range != null &&
        range.start <= position &&
        position < range.end;
  }

  // The caller still observes total elapsed time. Do not penalise a CDN
  // for time it spent waiting for a read permit on this device.
  int get routeMs => (elapsedMs - mediaQueueMs).clamp(0, elapsedMs);
  final int? firstByteMs, width, height, bitrate;
  final double? mbps;

  /// Path used for the sample bytes when the transport can identify it.
  final bool? viaProxy;

  /// Local network revision of a direct-only probe. Configured paths omit it.
  final int? networkRevision;
  final String reason;

  /// The shared bandwidth tier includes cropped movies. Only a measured
  /// 1920x1080 stream may finish a Full HD race.
  bool get exactFullHD =>
      ok && qualityEvidence == CinemaQualityEvidence.videoHeader &&
      cinemaIsFullHDRaster(width, height);

  bool get matchesFullHD => exactFullHD;

  int get confirmedQualityTier {
    final w = width ?? 0, h = height ?? 0;
    if (!ok ||
        qualityEvidence != CinemaQualityEvidence.videoHeader ||
        w <= 0 ||
        h <= 0) {
      return 0;
    }
    if (w >= 7680 || h >= 4320) return 4320;
    if (w >= 3840 || h >= 2160) return 2160;
    // Scope encodes remove the letterbox. Keep the actual dimensions in
    // qualityLabel and compare the 1920-wide image as the Full HD rendition.
    if (h >= 1080 || w == 1920 && h >= 768) return 1080;
    return h;
  }

  String get qualityLabel => confirmedQualityTier == 0
      ? '待检测'
      : '$width×$height${codec.isEmpty ? '' : ' · $codec'} · 视频头确认';
  String get label => labelForRate(1);
  String labelForRate(double rate) => ok
      ? '${mbps?.toStringAsFixed(1) ?? '?'}Mbps · 响应 ${firstByteMs ?? elapsedMs}ms'
            ' · $qualityLabel'
            '${bitrate == null || mbps == null
                ? ''
                : mbps! * 1000000 > bitrate! * 1.3 * CinemaPlaybackBufferPolicy(rate).rate
                ? ' · 码率余量充足'
                : ' · 码率余量偏低'}'
      : [
          if (playlistRead) '清单可读',
          if (stage != null) stage!.label,
          reason,
        ].join(' · ');
}

/// Reads actual media bytes, not the catalogue API. Samples are capped at 2 MiB
/// and a wall-clock deadline. Throughput includes time to first byte.
class CinemaMediaProbeCache {
  final entries = <String, ({DateTime at, CinemaMediaProbeResult result})>{};
  final _jobs = <String, _CinemaProbeJob>{};
  void clear() {
    entries.clear();
    // Detach old reads without cancelling a different page's active subscriber.
    _jobs.clear();
  }
}

class _CinemaProbeJob {
  final token = CancelToken();
  int subscribers = 0;
  bool finished = false;
  CinemaMediaProbeResult? confirmedFallback;
  late final Future<CinemaMediaProbeResult> future;
  static const cancelled = CinemaMediaProbeResult(
    ok: false,
    elapsedMs: 0,
    reason: '测速超时或已取消',
  );
  Future<CinemaMediaProbeResult> listen(
    CancelToken? client,
    Duration timeout,
  ) async {
    subscribers++;
    try {
      return await Future.any<CinemaMediaProbeResult>([
        future,
        if (client != null) client.whenCancel.then((_) => cancelled),
      ]).timeout(
        timeout,
        onTimeout: () => client?.isCancelled == true
            ? cancelled
            : confirmedFallback ?? cancelled,
      );
    } finally {
      if (--subscribers == 0 && !finished) token.cancel('已无测速请求');
    }
  }
}

typedef _HlsVariantRetry = ({
  CinemaHlsVariant variant,
  Map<Uri, Uri> path,
  bool hasUhdVariant,
});

/// Manifests may be read together. The permits cover media samples only.
/// When samples compete, grant a waiting independent CDN the next slot
/// before a second request to the same host.
class CinemaMediaReadBudget {
  CinemaMediaReadBudget()
    : _slots = 2,
      _hedgeDelay = const Duration(milliseconds: 550);

  // A TV can retain the opening socket for the player as well. Leave
  // headroom for that socket and for slower hardware parsing video headers.
  CinemaMediaReadBudget.androidStartup()
    : _slots = NakuDevice.isTV ? 3 : 4,
      _hedgeDelay = Duration(milliseconds: NakuDevice.isTV ? 210 : 180);

  final int _slots;
  final Duration _hedgeDelay;
  final _waiting = <({Completer<bool> waiter, String host})>[];
  final _hosts = <String, int>{};
  var _active = 0;
  Timer? _hedge;
  final _waitingForBytes = <CancelToken, Stopwatch>{};
  Timer? _stalled;

  // When every permit is occupied, rotate one silent connection at a time
  // so independent CDNs can still send a sample before the race deadline.
  // A transferring segment, or a request without rivals, is never evicted.
  void _checkStalls() {
    if (_waitingForBytes.isEmpty || _waiting.isEmpty || _active <= _slots) {
      _stalled?.cancel();
      _stalled = null;
      return;
    }
    if (_stalled != null) return;
    const stallMs = 1300;
    final elapsed = _waitingForBytes.values.first.elapsedMilliseconds;
    final delay = Duration(milliseconds: (stallMs - elapsed).clamp(180, stallMs));
    _stalled = Timer(delay, () {
      _stalled = null;
      // The connection that was slow at scheduling time may have advanced.
      // Recheck the oldest transfer before giving its slot to a waiting CDN.
      if (_active > _slots && _waiting.isNotEmpty && _waitingForBytes.isNotEmpty) {
        final oldest = _waitingForBytes.entries.first;
        if (oldest.value.elapsedMilliseconds >= stallMs) {
          _waitingForBytes.remove(oldest.key);
          oldest.key.cancel('同轮有其他线路排队，释放无响应连接');
        }
      }
      _checkStalls();
    });
  }

  void _admitSample(CancelToken token) {
    _waitingForBytes[token] = Stopwatch()..start();
    _checkStalls();
  }

  // Some CDNs send a tiny first chunk and then stall the body. Keep the
  // permit on the watchdog until the sample (including its map) is ready.
  void _sampleProgress(CancelToken token) {
    final watch = _waitingForBytes.remove(token);
    if (watch != null) _waitingForBytes[token] = watch..reset();
  }

  void _receivedOrDone(CancelToken token) {
    if (_waitingForBytes.remove(token) != null) _checkStalls();
  }

  Future<bool> acquire(CancelToken token, {String host = ''}) async {
    if (token.isCancelled) return false;
    if (_active < _slots) {
      _grant(host);
      return true;
    }
    final entry = (waiter: Completer<bool>(), host: host);
    _waiting.add(entry);
    _checkStalls();
    unawaited(token.whenCancel.then((_) {
      if (_waiting.remove(entry)) {
        entry.waiter.complete(false);
        _checkStalls();
      }
      if (_waiting.isEmpty) {
        _hedge?.cancel();
        _hedge = null;
      }
    }));
    _scheduleHedge();
    return entry.waiter.future;
  }

  void _grant(String host) {
    _active++;
    if (host.isNotEmpty) _hosts[host] = (_hosts[host] ?? 0) + 1;
  }

  void _grantNext() {
    final index = _waiting.indexWhere((e) => !_hosts.containsKey(e.host));
    final entry = _waiting.removeAt(index < 0 ? 0 : index);
    _grant(entry.host);
    entry.waiter.complete(true);
  }

  void _scheduleHedge() {
    if (_active != _slots || _waiting.isEmpty || _hedge != null) return;
    _hedge = Timer(_hedgeDelay, () {
      _hedge = null;
      if (_waiting.isNotEmpty && _active == _slots) _grantNext();
    });
  }

  void release({String host = ''}) {
    _active--;
    if (host.isNotEmpty) {
      final count = _hosts[host]!;
      if (count == 1) {
        _hosts.remove(host);
      } else {
        _hosts[host] = count - 1;
      }
    }
    if (_active < _slots && _waiting.isNotEmpty) _grantNext();
    _hedge?.cancel();
    _hedge = null;
    _checkStalls();
    _scheduleHedge();
  }
}

class CinemaMediaProbe {
  CinemaMediaProbe({
    CinemaMediaTransport? transport,
    this.quick = false,
    this.tvStartup = false,
    this.mediaReadBudget,
    this.preferFullHD = false,
    this.allowHlsVariantFallback = false,
    this.supportsVariant,
    this.routingPolicy = CinemaMediaRoutingPolicy.configured,
    CinemaMediaProbeCache? cache,
    CinemaMediaNetwork? network,
  }) : transport =
           transport ??
           (routingPolicy == CinemaMediaRoutingPolicy.directOnly
               ? CinemaMediaTransport.direct(
                   network: network ?? CinemaMediaNetwork.instance,
                 )
               : CinemaMediaTransport()),
       _network = network ?? CinemaMediaNetwork.instance,
       _results = cache ?? CinemaMediaProbeCache();
  factory CinemaMediaProbe.detail({
    bool tvStartup = false,
    CinemaMediaTransport? transport,
    bool preferFullHD = false,
    bool allowHlsVariantFallback = false,
    bool Function(CinemaHlsVariant)? supportsVariant,
    CinemaMediaRoutingPolicy routingPolicy =
        CinemaMediaRoutingPolicy.configured,
    CinemaMediaNetwork? network,
  }) => CinemaMediaProbe(
    transport: transport,
    tvStartup: tvStartup,
    quick: true,
    mediaReadBudget: preferFullHD && cinemaAndroidMedia
        ? CinemaMediaReadBudget.androidStartup()
        : CinemaMediaReadBudget(),
    preferFullHD: preferFullHD,
    allowHlsVariantFallback: allowHlsVariantFallback,
    supportsVariant: supportsVariant,
    routingPolicy: routingPolicy,
    cache: sharedResults,
    network: network,
  );
  static final sharedResults = CinemaMediaProbeCache();
  int _reads = 0;
  bool _closing = false;
  bool _gracefulClose = false;
  void closeWhenIdle({bool graceful = false}) {
    _closing = true;
    _gracefulClose = graceful;
    if (_reads == 0) transport.dio.close(force: !graceful);
  }

  final CinemaMediaTransport transport;
  final CinemaMediaReadBudget? mediaReadBudget;
  final CinemaMediaRoutingPolicy routingPolicy;
  final CinemaMediaNetwork _network;
  final bool quick, preferFullHD, allowHlsVariantFallback, tvStartup;
  final bool Function(CinemaHlsVariant)? supportsVariant;
  bool get _androidRegular => preferFullHD && cinemaAndroidMedia;
  bool get _isDirectOnly =>
      routingPolicy == CinemaMediaRoutingPolicy.directOnly;
  final CinemaMediaProbeCache _results;
  Map<String, ({DateTime at, CinemaMediaProbeResult result})> get _cache =>
      _results.entries;
  String _key(
    String url,
    Map<String, String> headers,
    bool hls,
    int? networkRevision, {
    bool? sampleQuick,
  }) {
    final names = headers.keys.toList()..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              url,
              routingPolicy.name,
              networkRevision,
              transport.router?.networkRevision.toString(),
              hls,
              sampleQuick ?? quick,
              preferFullHD,
              allowHlsVariantFallback,
              if (supportsVariant != null) supportsVariant.hashCode,
              {for (final name in names) name: headers[name]},
            ]),
          ),
        )
        .toString();
  }

  void invalidate() => _results.clear();
  Future<CinemaMediaProbeResult> measure(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
  }) => measureAt(url, headers, cancel: cancel, timeout: timeout, hls: hls);

  Future<CinemaMediaProbeResult> measureAt(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
    int positionSeconds = 0,
  }) async {
    final tracksNetwork = _isDirectOnly || _network.tracksAndroid;
    if (tracksNetwork) await _network.refresh();
    final networkRevision = tracksNetwork ? _network.revision : null;
    final at =
        positionSeconds > 0 &&
            (hls ||
                Uri.tryParse(url)?.path.toLowerCase().endsWith('.m3u8') == true)
        ? positionSeconds
        : 0;
    final fingerprint = _key(url, headers, hls, networkRevision);
    final key = '$fingerprint:$at';
    if (_closing || cancel?.isCancelled == true) {
      return _CinemaProbeJob.cancelled;
    }
    final cached = _cache.remove(key);
    if (cached != null &&
        (!_androidRegular ||
            cached.result.exactFullHD &&
                cached.result.freshForStartup(DateTime.now())) &&
        DateTime.now().difference(cached.at) <
            (cached.result.ok
                ? const Duration(minutes: 1)
                : const Duration(seconds: 4))) {
      _cache[key] = cached;
      return cached.result;
    }
    // During handoff the saved resume point can advance a second or two.
    // Only a fresh, measured VOD segment can cover that nearby position.
    if (_androidRegular && quick && hls && at > 0) {
      final now = DateTime.now();
      for (final entry in _cache.entries) {
        if (entry.key.startsWith('$fingerprint:') &&
            !now.isBefore(entry.value.at) &&
            now.difference(entry.value.at) < const Duration(seconds: 10) &&
            entry.value.result.freshForStartup(now) &&
            entry.value.result.exactFullHD &&
            entry.value.result.covers(at)) {
          return entry.value.result;
        }
      }
    }
    // Only a verified, strong detail sample may replace a full foreground read.
    // Never use a sample from another position or a failed verification pass.
    if (!quick &&
        preferFullHD &&
        identical(_results, sharedResults) &&
        !NakuDevice.isTV) {
      final prefixKey =
          '${_key(url, headers, hls, networkRevision, sampleQuick: true)}:$at';
      final done = _cache[prefixKey];
      if (done != null &&
          DateTime.now().difference(done.at) < const Duration(seconds: 12)) {
        final r = done.result;
        if (r.exactFullHD &&
            r.sampleBytes >= 192 * 1024 &&
            (r.mbps ?? 0) >=
                ((r.bitrate ?? 0) > 0 ? r.bitrate! * 2 / 1000000 : 12)) {
          return r;
        }
      }
    }
    var job = _results._jobs[key];
    if (job == null || job.token.isCancelled) {
      final owner = _CinemaProbeJob();
      _results._jobs[key] = owner;
      _reads++;
      owner.future =
          _measure(
                url,
                headers,
                atSeconds: at,
                cancel: owner.token,
                owner: owner,
                // The independent subscriber timers below release the transport as
                // soon as the last caller times out. A short hover must not expire
                // a concurrent full playback request.
                timeout: timeout < const Duration(seconds: 12)
                    ? const Duration(seconds: 12)
                    : timeout,
                hls: hls,
                networkRevision: networkRevision,
              )
              .then((result) {
                if (identical(_results._jobs[key], owner) &&
                    !owner.token.isCancelled &&
                    (!tvStartup || result.ok) &&
                    result.reason != '测速超时或已取消' &&
                    (networkRevision == null ||
                        networkRevision == _network.revision)) {
                  _cache[key] = (at: DateTime.now(), result: result);
                  while (_cache.length > 128) {
                    _cache.remove(_cache.keys.first);
                  }
                }
                return result;
              })
              .whenComplete(() {
                owner.finished = true;
                if (identical(_results._jobs[key], owner)) {
                  _results._jobs.remove(key);
                }
                if (--_reads == 0 && _closing) {
                  transport.dio.close(force: !_gracefulClose);
                }
              });
      job = owner;
    }
    return job.listen(cancel, timeout);
  }

  Future<CinemaMediaProbeResult> _measure(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    required Duration timeout,
    required bool hls,
    required int? networkRevision,
    required int atSeconds,
    _HlsVariantRetry? retry,
    _CinemaProbeJob? owner,
  }) async {
    final token = CancelToken(), timer = Stopwatch()..start();
    if (cancel?.isCancelled == true) token.cancel();
    if (cancel != null) {
      unawaited(cancel.whenCancel.then((_) => token.cancel()));
    }
    final deadline = Timer(timeout, () => token.cancel('测速超时'));
    CancelToken? openingToken;
    StreamIterator<Uint8List>? openingTail;
    var transferred = false;
    final rendition = retry?.variant;
    int? width = rendition?.width,
        height = rendition?.height,
        bitrate = rendition?.bitrate;
    var evidence = width != null && height != null
        ? CinemaQualityEvidence.manifest
        : CinemaQualityEvidence.unknown;
    CinemaHlsProbeResource? sampleResource, initialization;
    var codec = rendition?.codec ?? '';
    var hasUhdVariant = retry?.hasUhdVariant ?? false;
    final selectedVariants = <Uri, Uri>{...?retry?.path};
    _HlsVariantRetry? alternate;
    final hdChallengers = <Uri, _HlsVariantRetry>{};
    var stage = CinemaMediaStage.file;
    var playlistRead = false, reusableVod = false;
    bool hasMediaSlot = false;
    int mediaQueueMs = 0;
    var sampleHost = '';
    void releaseSlot() {
      if (hasMediaSlot) {
        mediaReadBudget!._receivedOrDone(token);
        mediaReadBudget!.release(host: sampleHost);
        hasMediaSlot = false;
      }
    }
    // A rejected rendition may also need a conventional lower fallback. A
    // successful low measurement is already a fallback; only look for HD.
    Future<CinemaMediaProbeResult?> compareSiblings([
      CinemaMediaProbeResult? primary,
    ]) async {
      releaseSlot();
      var best = primary;
      if (best != null && best.confirmedQualityTier > 0) {
        owner?.confirmedFallback = best;
      }
      final backup = alternate;
      final choices = <Uri, _HlsVariantRetry>{
        if (primary == null && backup != null) backup.variant.uri: backup,
        ...hdChallengers,
      }.values.iterator;
      // Bound work per master. Two simultaneous reads let a valid stream
      // pass a stalled sibling. Both share the original deadline, permits
      // and cancellation, including an early return on confirmed full HD.
      final active = <Uri, Future<(Uri, CinemaMediaProbeResult)>>{};
      while (!token.isCancelled) {
        while (active.length < 2 && choices.moveNext()) {
          final remaining = timeout - timer.elapsed;
          if (remaining <= Duration.zero) break;
          final next = choices.current;
          final uri = next.variant.uri;
          active[uri] = _measure(
            url,
            headers,
            atSeconds: atSeconds,
            cancel: token,
            timeout: remaining,
            hls: true,
            networkRevision: networkRevision,
            retry: next,
          ).then((result) => (uri, result));
        }
        if (active.isEmpty) break;
        final (uri, result) = await Future.any(active.values);
        active.remove(uri);
        if (token.isCancelled) break;
        if (result.exactFullHD) return result;
        final tier = result.confirmedQualityTier;
        if (tier > (best?.confirmedQualityTier ?? 0) && tier <= 1080) {
          best = result;
          owner?.confirmedFallback = best;
        }
      }
      return best;
    }

    try {
      final source = Uri.parse(url);
      var target = rendition?.uri ?? source;
      if (!['http', 'https'].contains(target.scheme)) {
        throw const FormatException('仅支持网络视频');
      }
      if (hls || target.path.toLowerCase().endsWith('.m3u8')) {
        stage = CinemaMediaStage.playlist;
        for (var depth = selectedVariants.length; depth < 4; depth++) {
          final prepared = tvStartup && !token.isCancelled
              ? transport._startupVod(
                  target, headers, probePosition: _androidRegular ? atSeconds : null,
                )
              : null;
          final String manifest;
          if (prepared != null) {
            target = prepared.uri;
            manifest = prepared.text;
            debugPrint('NAKU-TV startup probeManifest=reused');
          } else {
            final document = await transport.read(
              target,
              headers,
              cancel: token,
              limit: atSeconds > 0 || tvStartup ? 1048576 : 65536,
              partial: true,
              metadata: true,
              prepareManifest: true,
              probePosition: atSeconds,
            );
            target = document.uri;
            manifest = utf8.decode(document.bytes).replaceFirst('\uFEFF', '');
          }
          if (!manifest.trimLeft().startsWith('#EXTM3U')) {
            throw const FormatException('媒体清单无效');
          }
          final listed = cinemaHlsVariants(manifest, target);
          if (listed.isNotEmpty) {
            // Apply the same decoder and display constraints to the primary,
            // the redirect after a rejection and the unlabelled challenger.
            final accepts = supportsVariant;
            final variants = accepts == null
                ? listed
                : listed.where(accepts).toList(growable: false);
            if (variants.isEmpty) {
              throw const FormatException('此设备不支持清单中的视频格式');
            }
            hasUhdVariant |= variants.any(
              (v) => (v.width ?? 0) >= 3840 || (v.height ?? 0) >= 2160,
            );
            final variant = cinemaPreferredHlsVariant(
              variants,
              fullHD: preferFullHD,
            );
            if (variant == null) {
              // A UHD-only master is an on-demand option. Do not read its segments.
              final advertised = cinemaPreferredHlsVariant(variants);
              width = advertised?.width;
              height = advertised?.height;
              evidence = CinemaQualityEvidence.manifest;
              throw const FormatException('此清单没有常规画质');
            }
            if (preferFullHD && allowHlsVariantFallback && retry == null) {
              final backup = cinemaPreferredHlsVariant(
                variants.where(
                  (v) =>
                      v.uri != variant.uri &&
                      (v.width ?? 0) > 0 &&
                      (v.height ?? 0) > 0,
                ),
                fullHD: true,
              );
              _HlsVariantRetry option(CinemaHlsVariant v) => (
                variant: v,
                path: {...selectedVariants, target: v.uri},
                hasUhdVariant: hasUhdVariant,
              );
              if (backup != null) alternate = option(backup);
              if (_androidRegular) {
                // Give the highest-rate unlabelled video a slot alongside
                // labelled HD. Repeated false labels must not crowd it out.
                final peers = variants.where((v) =>
                    v.uri != variant.uri &&
                    (cinemaIsFullHDRaster(v.width, v.height) ||
                        v.width == null && v.height == null &&
                            cinemaPreferredHlsVariant([v], fullHD: true) != null))
                    .toList()
                  ..sort((a, b) => b.bitrate.compareTo(a.bitrate));
                final labelled = peers.where((v) => v.width != null).firstOrNull;
                final hidden = peers.where((v) => v.width == null).firstOrNull;
                for (final peer in [?labelled, ?hidden, ...peers]) {
                  if (hdChallengers.length >= 4) break;
                  hdChallengers.putIfAbsent(peer.uri, () => option(peer));
                }
              }
            }
            selectedVariants[target] = variant.uri;
            target = variant.uri;
            width = variant.width;
            height = variant.height;
            bitrate = variant.bitrate;
            codec = variant.codec;
            if (width != null && height != null) {
              evidence = CinemaQualityEvidence.manifest;
            }
          } else {
            reusableVod = manifest.contains('#EXT-X-ENDLIST');
            final sample = cinemaHlsProbeSample(
              manifest,
              target,
              atSeconds: atSeconds,
            );
            sampleResource = sample.media;
            initialization = sample.initialization;
            target = sample.media.uri;
            break;
          }
        }
        if (sampleResource == null) throw const FormatException('清单嵌套层数过多');
        playlistRead = true;
        stage = CinemaMediaStage.segment;
      }
      final budget = mediaReadBudget;
      if (budget != null) {
        final queuedAt = timer.elapsedMilliseconds;
        if (_androidRegular) sampleHost = target.host;
        hasMediaSlot = await budget.acquire(token, host: sampleHost);
        mediaQueueMs = timer.elapsedMilliseconds - queuedAt;
        if (!hasMediaSlot || token.isCancelled) {
          throw const FormatException('测速已取消');
        }
        if (_androidRegular && quick) budget._admitSample(token);
      }
      CinemaVideoMetadata? metadata;
      final keys = <Uri, Future<Uint8List?>>{};
      Future<Uint8List?> loadKey(Uri uri) async {
        try {
          final value = await transport.bytes(
            uri,
            headers,
            cancel: token,
            limit: 16,
            metadata: true,
          );
          return value.length == 16 ? value : null;
        } catch (_) {
          return null;
        }
      }

      Future<CinemaVideoMetadata?> inspect(
        Uint8List bytes,
        CinemaHlsProbeEncryption? encryption,
      ) async {
        Uint8List? key;
        if (encryption != null) {
          final uri = encryption.key;
          if (uri == null || encryption.iv == null) return null;
          key = await (keys[uri] ??= loadKey(uri));
          if (key == null) return null;
        }
        // Parse/decrypt only the bounded sample, off the UI isolate. No player,
        // audio decoder or persistent copy of the key is created.
        final iv = encryption?.iv;
        return _inspectVideoHeader(bytes, key: key, iv: iv);
      }

      var initializationBytes = 0;
      Future<CinemaVideoMetadata?> readInitialization(
        CinemaHlsProbeResource resource,
      ) async {
        final bytes = await transport.bytes(
          resource.uri,
          headers,
          cancel: token,
          range: resource.range(65536),
          limit: resource.sampleLength(65536),
          partial: resource.start == 0,
        );
        initializationBytes = bytes.length;
        return inspect(bytes, resource.encryption);
      }

      // A map and a media fragment are independently addressable. Start
      // both immediately and measure only the fragment's transfer time.
      // Attach the error handler now, even if the other request fails first.
      Future<CinemaVideoMetadata?>? pendingInit;
      Object? initError;
      if (initialization != null) {
        if (_androidRegular && quick) {
          pendingInit = readInitialization(initialization).catchError((Object e) {
            initError = e;
            return null;
          });
        } else {
          metadata = await readInitialization(initialization);
          if (metadata != null) {
            width = metadata.width;
            height = metadata.height;
            codec = metadata.codec;
            evidence = CinemaQualityEvidence.videoHeader;
          }
        }
      } else if (_androidRegular && quick) {
        final enc = sampleResource?.encryption;
        final uri = enc?.key;
        if (uri != null && enc?.iv != null) keys[uri] = loadKey(uri);
      }
      // Share a bounded opening read with the matching playback request. Exclude live,
      // encrypted, byte-range and initialization-map resources.
      final donate = tvStartup && quick && reusableVod &&
          sampleResource != null && sampleResource.start == 0 &&
          sampleResource.length == null && sampleResource.encryption == null &&
          initialization == null;
      final limit = donate ? 131072 : quick ? 262144 : 1572864 - initializationBytes;
      final sampleLimit = sampleResource?.sampleLength(limit) ?? limit;
      final key = donate ? transport._resourceKey(target, headers) : null;
      if (donate) {
        final owned = openingToken = CancelToken();
        unawaited(token.whenCancel.then((_) {
          if (!transferred) owned.cancel();
        }));
      }
      final sampleWatch = Stopwatch()..start();
      final response = await transport.stream(
        target,
        headers,
        cancel: openingToken ?? token,
        range: donate ? 'bytes=0-' :
            sampleResource?.range(sampleLimit) ?? 'bytes=0-${sampleLimit - 1}',
      );
      if (sampleResource != null &&
          sampleResource.start > 0 &&
          (response.statusCode != 206 ||
              response.headers
                      .value('content-range')
                      ?.startsWith('bytes ${sampleResource.start}-') !=
                  true)) {
        await response.data!.stream.listen((_) {}).cancel();
        throw const FormatException('片源不支持分段范围请求');
      }
      final type = response.headers.value('content-type')?.toLowerCase() ?? '';
      if (type.contains('text/html') || type.contains('application/json')) {
        await response.data!.stream.listen((_) {}).cancel();
        throw const FormatException('片源返回网页而非视频');
      }
      int count = 0;
      final sample = BytesBuilder(copy: false);
      int? firstByte;
      final cursor = openingTail = StreamIterator(response.data!.stream);
      Uint8List? remainder;
      while (await cursor.moveNext()) {
        final chunk = cursor.current;
        if (firstByte == null && chunk.isNotEmpty) {
          firstByte = sampleWatch.elapsedMilliseconds;
          budget?._sampleProgress(token);
        }
        final length = chunk.length.clamp(0, sampleLimit - count);
        sample.add(Uint8List.sublistView(chunk, 0, length));
        if ((count >> 14) != ((count + length) >> 14)) {
          budget?._sampleProgress(token);
        }
        count += length;
        if (count >= sampleLimit) {
          if (donate && length < chunk.length) {
            remainder = Uint8List.sublistView(chunk, length);
          }
          break;
        }
      }
      if (!donate) {
        await cursor.cancel();
        openingTail = null;
      }
      sampleWatch.stop();
      if (count < 1024) throw const FormatException('视频数据不足');
      final bytes = sample.takeBytes();
      final prefix = latin1
          .decode(Uint8List.sublistView(bytes, 0, bytes.length.clamp(0, 96)))
          .trimLeft()
          .toLowerCase();
      if (prefix.startsWith('<!doctype html') || prefix.startsWith('<html')) {
        throw const FormatException('视频地址返回了网页或接口数据');
      }
      if (!donate && reusableVod &&
          sampleResource?.encryption == null &&
          sampleResource?.start == 0) {
        transport.keepSample(target, headers, response, bytes);
      }
      if (pendingInit != null) {
        metadata = await pendingInit;
        if (initError case final error?) throw error;
      }
      budget?._receivedOrDone(token);
      metadata ??= await inspect(bytes, sampleResource?.encryption);
      // A fast-start MP4 needs no extra request. A moov-at-end MP4 may use
      // one bounded suffix range; never download the full film to inspect it.
      final contentRange = response.headers.value('content-range') ?? '';
      final total = int.tryParse(contentRange.split('/').last) ?? 0;
      final duration = sampleResource?.durationSeconds;
      final fullSegment =
          (tvStartup || NakuDevice.isTV || _androidRegular || !preferFullHD && !quick) &&
          sampleResource != null &&
          response.statusCode == 200 &&
          sampleResource.start == 0 &&
          response.headers.value('content-encoding') == null;
      final segmentBytes =
          sampleResource?.length ??
          (response.statusCode == 206 && contentRange.startsWith('bytes 0-')
              ? total
              : fullSegment
              ? int.tryParse(response.headers.value('content-length') ?? '') ??
                    0
              : 0);
      if (bitrate == null &&
          duration != null &&
          duration.isFinite &&
          duration >= 1 &&
          segmentBytes >= count) {
        final estimate = segmentBytes * 8 / duration;
        if (estimate >= 100000 && estimate <= 500000000) {
          bitrate = estimate.ceil();
        }
      }
      Duration? fileDuration;
      if (!quick && !preferFullHD && sampleResource == null && total > 0) {
        fileDuration = cinemaOriginalPayload(bytes, total)?.duration;
      }
      if (sampleResource == null &&
          metadata == null &&
          total > sampleLimit &&
          response.statusCode == 206) {
        try {
          final remaining =
              (quick ? 524288 : 2097152) - initializationBytes - count;
          final start = (total - remaining).clamp(sampleLimit, total - 1);
          final tail = await transport.stream(
            target,
            headers,
            cancel: token,
            range: 'bytes=$start-${total - 1}',
          );
          if (tail.statusCode == 206 &&
              tail.headers
                      .value('content-range')
                      ?.startsWith('bytes $start-') ==
                  true) {
            final suffix = BytesBuilder(copy: false);
            await for (final chunk in tail.data!.stream) {
              final allowed = chunk.length.clamp(0, remaining - suffix.length);
              suffix.add(Uint8List.sublistView(chunk, 0, allowed));
              if (suffix.length >= remaining) break;
            }
            final tailBytes = suffix.takeBytes();
            metadata = await _inspectVideoHeader(tailBytes, mp4Tail: true);
            if (!quick && !preferFullHD && metadata != null) {
              fileDuration ??= cinemaMp4IndexDuration(tailBytes);
            }
          } else {
            await tail.data!.stream.listen((_) {}).cancel();
          }
        } catch (_) {
          if (token.isCancelled) rethrow;
        }
      }
      if (fileDuration != null &&
          fileDuration.inSeconds > 0 &&
          total >= count) {
        final rate = total * 8 / fileDuration.inSeconds;
        if (rate >= 100000 && rate <= 500000000) bitrate = rate.ceil();
      }
      if (metadata != null) {
        width = metadata.width;
        height = metadata.height;
        codec = metadata.codec;
        evidence = CinemaQualityEvidence.videoHeader;
      }
      if (token.isCancelled) throw const FormatException('检测已取消');
      Future<({int bytes, double mbps})?>? completedSpeed;
      if (key != null && openingToken != null && metadata != null &&
          key == transport._resourceKey(target, headers)) {
        final ttl = _PreparedPlayback.lifetime(response.headers);
        final size = int.tryParse(response.headers.value('content-length') ?? '') ?? 0;
        final whole = response.statusCode == 200 && contentRange.isEmpty ||
            response.statusCode == 206 && contentRange == 'bytes 0-${size - 1}/$size';
        if (ttl != null && whole && size >= count + (remainder?.length ?? 0) &&
            size <= 4 * 1024 * 1024 && response.headers.value('content-encoding') == null) {
          final prefix = remainder == null ? bytes :
              (BytesBuilder(copy: false)..add(bytes)..add(remainder)).takeBytes();
          final opening = _TVOpening(prefix, cursor, openingToken, response, size);
          transport._offerOpening(key, opening, ttl);
          transferred = true;
          // Finish a small cropped fallback on this socket as well. Size
          // alone never gives it a Full HD win, but it avoids a second GET.
          if (count < size && (cinemaIsFullHDRaster(width, height) ||
              size <= 768 * 1024 && (width == 1920 || height == 1080))) {
            completedSpeed = opening.verify(sampleWatch.elapsedMicroseconds);
          }
        }
      }
      final sampledAt = DateTime.now();
      CinemaMediaProbeResult measured([({int bytes, double mbps})? verified]) => CinemaMediaProbeResult(
        sampledAt: sampledAt,
        stage: stage,
        playlistRead: playlistRead,
        ok: true,
        elapsedMs: timer.elapsedMilliseconds,
        mediaQueueMs: mediaQueueMs,
        tvCompletion: verified == null
            ? completedSpeed?.then((speed) => speed == null ? null : measured(speed))
            : null,
        sampleBytes: verified?.bytes ?? count,
        segmentBytes:
            (tvStartup || NakuDevice.isTV || _androidRegular || !preferFullHD && !quick) &&
                duration != null &&
                duration >= 1 &&
                duration.isFinite &&
                segmentBytes * 8 / duration <= 500000000
            ? segmentBytes
            : 0,
        segmentHost: response.realUri.host,
        sampledRange:
            reusableVod &&
                sampleResource != null &&
                duration != null &&
                duration.isFinite &&
                duration > 0
            ? (
                start: sampleResource.startSeconds,
                end: sampleResource.startSeconds + duration,
              )
            : null,
        firstByteMs: firstByte,
        hasUhdVariant: hasUhdVariant,
        mbps: verified?.mbps ?? count * 8 / sampleWatch.elapsedMicroseconds.clamp(1, 100000000),
        width: width,
        height: height,
        bitrate: bitrate,
        viaProxy: switch (response.extra['cinemaRoute']) {
          '直连' => false,
          '代理' => true,
          _ => _isDirectOnly ? false : null,
        },
        networkRevision: networkRevision,
        codec: codec,
        qualityEvidence: evidence,
        hlsVariants: List.unmodifiable(selectedVariants.values),
        hlsFallbackSource: retry == null ? null : source,
        hlsFallbackVariants: retry == null
            ? const {}
            : Map.unmodifiable(selectedVariants),
      );
      if (tvStartup) {
        debugPrint('NAKU-TV startup sampleMs=${timer.elapsedMilliseconds} '
            'readMs=${sampleWatch.elapsedMilliseconds} size=${width}x$height '
            'firstByteMs=$firstByte transferable=$transferred');
      }
      final primary = measured();
      if (hdChallengers.isNotEmpty &&
          !primary.exactFullHD &&
          primary.confirmedQualityTier < 2160 &&
          !token.isCancelled) {
        return await compareSiblings(primary) ?? primary;
      }
      return primary;
    } catch (error) {
      final remaining = timeout - timer.elapsed;
      // A single rendition CDN can fail while the rest of the ladder
      // is still live. Do not fan out after rate limiting or cancellation.
      final status = error is DioException ? error.response?.statusCode : null;
      if (!token.isCancelled &&
          (alternate != null || hdChallengers.isNotEmpty) &&
          remaining > Duration.zero &&
          (const {403, 404, 410, 444, 451}.contains(status) ||
              _androidRegular && const {500, 502, 503, 504}.contains(status))) {
        final result = await compareSiblings();
        if (result != null && !token.isCancelled) return result;
      }
      return CinemaMediaProbeResult(
        stage: stage,
        playlistRead: playlistRead,
        ok: false,
        elapsedMs: timer.elapsedMilliseconds,
        mediaQueueMs: mediaQueueMs,
        networkRevision: networkRevision,
        hasUhdVariant: hasUhdVariant,
        reason: token.isCancelled
            ? '测速超时或已取消'
            : error is FormatException
            ? error.message
            : error is DioException &&
                  [401, 403].contains(error.response?.statusCode)
            ? 'HTTP ${error.response?.statusCode} · 片源鉴权失败'
            : error is DioException && error.response?.statusCode != null
            ? 'HTTP ${error.response!.statusCode}'
            : '视频连接失败',
        width: width,
        height: height,
        bitrate: bitrate,
        codec: codec,
        qualityEvidence: evidence,
      );
    } finally {
      if (!transferred) {
        openingToken?.cancel();
        unawaited(openingTail?.cancel());
      }
      releaseSlot();
      deadline.cancel();
      token.cancel();
    }
  }
}

Future<CinemaVideoMetadata?> _inspectVideoHeader(
  Uint8List bytes, {
  Uint8List? key,
  Uint8List? iv,
  bool mp4Tail = false,
}) => Isolate.run(() {
  var plain = bytes;
  if (key != null) {
    final cipher = CBCBlockCipher(AESEngine())
      ..init(false, ParametersWithIV(KeyParameter(key), iv!));
    plain = Uint8List(bytes.length - bytes.length % 16);
    for (var at = 0; at < plain.length; at += 16) {
      cipher.processBlock(bytes, at, plain, at);
    }
  }
  return cinemaVideoMetadata(plain, mp4Tail: mp4Tail);
});

class CinemaHlsVariant {
  const CinemaHlsVariant(
    this.uri,
    this.bitrate,
    this.width,
    this.height, [
    this.codec = '',
    this.codecs = '',
    this.videoRange = '',
    this.frameRate,
  ]);
  final double? frameRate;
  final Uri uri;
  final int bitrate;
  final int? width, height;
  final String codec, codecs, videoRange;
}

/// The measured fallback can be reused only for the same playback source.
CinemaHlsVariant? cinemaMeasuredFallbackHlsVariant(
  Iterable<CinemaHlsVariant> variants,
  Uri source,
  Uri master,
  CinemaMediaProbeResult? measured,
) {
  if (measured == null ||
      measured.hlsFallbackSource != source ||
      measured.confirmedQualityTier <= 0 ||
      measured.confirmedQualityTier > 1080) {
    return null;
  }
  return cinemaPreferredHlsVariant(
    variants.where((v) => measured.hlsFallbackVariants[master] == v.uri),
    fullHD: true,
  );
}

/// In Full HD mode prefer the largest rendition up to 1080p. An unlabelled
/// rendition is a fallback, while a known UHD-only master returns null.
CinemaHlsVariant? cinemaPreferredHlsVariant(
  Iterable<CinemaHlsVariant> variants, {
  bool fullHD = false,
}) {
  CinemaHlsVariant? best;
  var pixels = -1;
  for (final variant in variants) {
    final w = variant.width ?? 0, h = variant.height ?? 0;
    if (fullHD &&
        (w > 2048 ||
            h > 1080 ||
            w == 0 &&
                h == 0 &&
                variant.codec.isEmpty &&
                RegExp(
                  r'^(?:mp4a|ac-3|ec-3|opus)(?:[.,]|$)',
                  caseSensitive: false,
                ).hasMatch(variant.codecs))) {
      continue;
    }
    // Use the advertised size to order probes only. A video header still
    // has to confirm the result before it can win automatic selection.
    if (fullHD && best != null &&
        cinemaIsFullHDRaster(best.width, best.height) != cinemaIsFullHDRaster(w, h)) {
      if (cinemaIsFullHDRaster(w, h)) {
        best = variant;
        pixels = w * h;
      }
      continue;
    }
    final area = w * h;
    if (best == null ||
        area > pixels ||
        area == pixels && variant.bitrate > best.bitrate) {
      best = variant;
      pixels = area;
    }
  }
  return best;
}

List<CinemaHlsVariant> cinemaHlsVariants(String text, Uri base) {
  final lines = text.split('\n').map((s) => s.trim()).toList();
  final result = <CinemaHlsVariant>[];
  for (var i = 0; i + 1 < lines.length; i++) {
    if (!lines[i].startsWith('#EXT-X-STREAM-INF:')) continue;
    final resolution = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(lines[i]);
    final rate = RegExp(
      r'(?:^|,)BANDWIDTH=(\d+)',
    ).firstMatch(lines[i].split(':').skip(1).join(':'));
    final next = lines.skip(i + 1).where((s) => s.isNotEmpty).firstOrNull;
    if (next == null || next.startsWith('#')) continue;
    final uri = base.resolve(next);
    if (!['http', 'https'].contains(uri.scheme)) continue;
    result.add(
      CinemaHlsVariant(
        uri,
        int.tryParse(rate?[1] ?? '') ?? 0,
        int.tryParse(resolution?[1] ?? ''),
        int.tryParse(resolution?[2] ?? ''),
        _cinemaHlsVideoCodec(lines[i]),
        RegExp(r'CODECS="([^"]+)"').firstMatch(lines[i])?[1] ?? '',
        RegExp(r'VIDEO-RANGE=([^,]+)').firstMatch(lines[i])?[1] ?? '',
        double.tryParse(RegExp(r'FRAME-RATE=([0-9.]+)').firstMatch(lines[i])?[1] ?? ''),
      ),
    );
  }
  return result;
}

String _cinemaHlsVideoCodec(String line) {
  final value =
      RegExp(r'CODECS="([^"]+)"').firstMatch(line)?[1]?.toLowerCase() ?? '';
  if (value.contains('avc1') ||
      value.contains('avc3') ||
      value.contains('dvav') ||
      value.contains('dva1')) {
    return 'AVC';
  }
  if (value.contains('hvc1') ||
      value.contains('hev1') ||
      value.contains('dvhe') ||
      value.contains('dvh1')) {
    return 'HEVC';
  }
  if (value.contains('av01') || value.contains('dav1')) return 'AV1';
  if (value.contains('vp09')) return 'VP9';
  return '';
}
