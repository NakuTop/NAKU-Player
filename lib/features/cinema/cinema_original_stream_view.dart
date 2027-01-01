import 'cinema_cloud_origin.dart';
import 'cinema_cloud_read_hints.dart';
import 'cinema_cloud_connection.dart';
import 'cinema_cloud_prefetch.dart';
import 'cinema_mini_reserve.dart';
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

/// A short burst is inconclusive. Reject only a sustained shortfall across
/// both parts of a sustained media read, with a known file duration and byte count.
class OriginalSupplyTooSlow extends FormatException {
  const OriginalSupplyTooSlow(this.bytes, this.elapsed, this.requiredMbps)
    : super('当前节点供给不足');
  final int bytes;
  final Duration elapsed;
  final double requiredMbps;
}

/// Seekable loopback view of one immutable media file. Startup and recent
/// playback bytes are reused while uncached ranges retain upstream backpressure.
class CinemaOriginalStreamView {
  CinemaOriginalStreamView._(
    this._origin,
    this._length,
    this._layout,
    this._blocks,
    this._server,
    this.url,
    this._contentType,
    this._television,
  );
  final Uri _origin;
  final int _length;
  final CinemaMkvLayout? _layout;
  // Appended attachments count towards HTTP ranges, but not the file identity.
  int get servedLength {
    final layout = _layout;
    return _length + (layout == null ? 0 : layout.end - layout.start);
  }
  final Map<int, Uint8List> _blocks;
  final HttpServer _server;
  final Uri url;
  final String _contentType;
  final bool _television;
  static const _mediaWindow = 768 << 10;
  static const _mediaBudget = 3 << 20;
  // Match the Mini helper's input -probesize, without limiting the response.
  static const _resumeProbe = 4 << 20;
  _OriginalForwardRead? _forward;
  _MiniPlaybackCache? _cache;
  int _reused = 0;
  int get miniReusedBytes => _reused;
  bool _hasRead = false;
  // Only the selected Mini direct stream enables this. Exclude the whole
  // window being handed to the TV so we never count it as extra lookahead.
  int get miniAheadBytes => _forward?.ahead ?? 0;
  int get miniDiskBytes => (_cache?.disk.count ?? 0) * _mediaBudget;
  int get miniReadLanes => _cloudLanes ?? 0;

  // Only report the selected contiguous reader. Old parked ranges and
  // unrelated index probes must not inflate or stall the TV's live gauge.
  String get miniReadState {
    if (_closed) return 'closed';
    final flow = _forward;
    if (flow == null || flow.cancelled) return 'inactive';
    if (flow._done) {
      if (flow.writable.loadedEnd < flow.end) return 'retry';
      return flow.end == _length ? 'eof' : 'boundary';
    }
    if (!flow._selected) return 'priming';
    if (flow._demand != null) {
      if (flow._settling != null) return 'stabilizing';
      if (flow.reserve == null) return 'ram-limit';
      return flow.reserve!.blockReason ?? 'pinned';
    }
    return flow.replaying ? 'reusing' : 'filling';
  }

  void enableMiniReserve(Future<int> Function() freeBytes, {int maxBytes = 1 << 30}) {
    if (_closed || !_segmented || _cache != null || maxBytes < _mediaBudget) return;
    // A slow metadata probe can consume the startup sample's time slot.
    // Once the authenticated TV has selected this segmented file, do not
    // leave the decoder permanently on the two-window probe policy.
    final origin = _archive;
    if (!_miniPreload && origin is CloudOrigin && origin.file.verifiedSize.isNotEmpty) {
      _miniPreload = true;
      _playbackWindows = max(_playbackWindows, 4);
    }
    final cache = _cache = _MiniPlaybackCache(
      CinemaMiniReserve(freeBytes, _mediaBudget, maxBytes),
    );
    _forward?.enableReserve(cache);
  }
  int _decoderGeneration = 0;
  final _opening = <_OriginalMediaWindow>[];
  int _playbackWindows = 2;
  // Three parallel lanes fit inside the active reader's 24 MiB horizon.
  static const _largeRange = 6 << 20;
  bool _highBitrateCloud = false;
  bool _manualRead = false;
  bool _miniPreload = false;
  int? _cloudLanes;
  var _miniRanges = CinemaMiniRangeProfile();
  // One pool per opened file. A seek retires only the reader: pending
  // sockets observe the cancellation, idle tunnels can serve the next GOP.
  // Closing the view still force-closes the entire pool via _clients.
  HttpClient? _segmentClient;
  int _cloudTarget = 5 << 20;
  bool get _segmented => switch (_archive) {
    CloudOrigin origin => origin.file.segmented,
    _ => false,
  };
  final _mediaReads = <int, _OriginalMediaWindow>{};
  int _mediaBytes = 0;
  final _clients = <HttpClient>{};
  final _indexReads = <({int start, int end}), _OriginalMediaWindow?>{};
  final _waitingIndex = <Stopwatch>{};
  bool get slowDecoderIndex => _waitingIndex.any(
    (watch) => watch.elapsed >= const Duration(milliseconds: 2200),
  );
  CloudMovieIndex? _movieIndex;
  bool _closed = false;
  Future<void>? _closing;
  static const _upstreamIdle = Duration(seconds: 6);
  final _playbackReads = Stopwatch()..start();
  int _readRequests = 0;
  int _readBytes = 0;
  int _pendingReads = 0;
  Duration? _readBegan, _firstPayload;
  int? get firstPayloadMs => _firstPayload?.inMilliseconds;
  Duration _lastReadProgress = Duration.zero;

  OriginalReadActivity get readActivity => (
    requests: _readRequests,
    bytes: _readBytes,
    pending: _pendingReads,
    idle: _playbackReads.elapsed - _lastReadProgress,
  );

  static final _zeros = Uint8List(64 << 10);

  // A replacement HLS window must not take over the current FFmpeg
  // reader. Reuse only immutable metadata and complete, owned ranges.
  // Give each decoder its own socket pool, forward
  // window and cancellation lifetime, even while both are playing.
  Future<CinemaOriginalStreamView?> forkCloudSeek() async {
    if (_closed || !_segmented || slowDecoderIndex ||
        !const {'video/x-matroska', 'video/mp4'}.contains(_contentType)) {
      return null;
    }
    final blocks = {..._blocks};
    final spans = <({int start, int end})>[];
    for (final item in _indexReads.entries) {
      final window = item.value;
      if (window != null && window.used == window.data.length) {
        blocks.putIfAbsent(window.start, () => window.data);
      } else {
        spans.add(item.key);
      }
    }
    for (final window in _opening) {
      if (window.used > 0 && window.start < _resumeProbe) {
        final used = min(window.used, _resumeProbe - window.start);
        if (used > (blocks[window.start]?.length ?? 0)) {
          blocks[window.start] = Uint8List.sublistView(window.data, 0, used);
        }
      }
    }
    if (blocks[0] == null) return null;
    final next = await open(_origin, _length, _layout, blocks,
        mp4: _contentType == 'video/mp4', archive: _archive,
        television: _television, prioritizeCloudIndexes: _manualRead,
        indexSpans: spans);
    if (_closed) {
      await next.close();
      return null;
    }
    next._cache = _cache?.retain();
    next._hasRead = true;
    next._miniPreload = _miniPreload;
    next._cloudLanes = _cloudLanes;
    next._miniRanges = _miniRanges;
    next._cloudTarget = _cloudTarget;
    next._highBitrateCloud = _highBitrateCloud;
    next._playbackWindows = _playbackWindows;
    return next;
  }

  static Future<CinemaOriginalStreamView> open(
    Uri origin,
    int length,
    CinemaMkvLayout? layout,
    Map<int, Uint8List> media, {
    List<({int start, int end})> indexSpans = const [],
    bool mp4 = false,
    String? legacy,
    bool deferIndexes = false,
    bool prioritizeCloudIndexes = false,
    bool television = false,
    CinemaRangeOrigin? archive,
  }) async {
    if (archive == null
        ? (origin.scheme != 'http' || origin.host != '127.0.0.1')
        : archive.uri != origin || archive.length != length) {
      throw const FormatException('原画本地地址无效');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final extension = switch (legacy) {
      'rmvb' || 'avi' => legacy!,
      _ => mp4 ? 'mp4' : 'mkv',
    };
    final url = Uri.http(
      '127.0.0.1:${server.port}',
      '/$token/video.$extension',
    );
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
      switch (extension) {
        'rmvb' => 'application/vnd.rn-realmedia-vbr',
        'avi' => 'video/x-msvideo',
        _ => mp4 ? 'video/mp4' : 'video/x-matroska',
      },
      television,
    );
    view._archive = archive;
    view._manualRead = prioritizeCloudIndexes && view._segmented;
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
      view._indexReads[span] = null;
    }
    // Cache only a complete, validated trailing moov for this exact object.
    // A fresh lease still revalidates identity, prefix and permissions.
    if (Platform.isMacOS && archive is CloudOrigin && mp4) {
      for (final entry in media.entries) {
        if (entry.key <= 0) continue;
        final index = CloudReadHints.instance.movieIndex(
          archive.indexIdentity, entry.key, length - entry.key, entry.value,
        );
        if (index == null) continue;
        final cached = index.complete;
        if (cached != null) {
          view._blocks[entry.key] = cached;
        } else {
          view._movieIndex = index;
        }
        break;
      }
    }
    if (archive is CloudOrigin &&
        view._movieIndex == null &&
        mp4 &&
        length > 4 << 20 &&
        indexSpans.isEmpty &&
        !view._blocks.entries.any((e) => e.key + e.value.length >= length)) {
      // libavformat probes trailing MP4 atoms even if moov is at the front.
      // Do this while measuring the payload, not in the first-frame path.
      view._indexReads[(start: length - (64 << 10), end: length)] = null;
      view._startIndexReads();
    } else if (!deferIndexes || view._manualRead) {
      view._startIndexReads();
    }
    return view;
  }

  /// Samples contiguous playback bytes after any retained startup blocks.
  /// The fetch can finish for the decoder even after the measurement expires.
  Future<({int bytes, Duration elapsed})?> warmPlayback({
    required int start,
    required int length,
    required Duration timeout,
    double? requiredMbps,
    Duration recheck = Duration.zero,
    bool validateCluster = false,
    bool earlyHandoff = false,
    bool miniPreload = false,
  }) async {
    if (_closed ||
        start < (_layout?.end ?? 0) ||
        length <= 0 ||
        start >= _length ||
        timeout <= Duration.zero) {
      return null;
    }
    // Only the authenticated Mini for a selected, verified drive file can
    // start the active reader before the TV requests its first media range.
    _miniPreload = miniPreload && _segmented;
    // Standbys only hold two small windows. Once the player asks for media,
    // aim for ~9 s of forward data, plus the window it is consuming. Limit
    // RAM on old TVs and leave the longer reserve on the Mac mini.
    if ((_television || _archive is CloudOrigin || Platform.isMacOS) &&
        requiredMbps != null &&
        requiredMbps.isFinite &&
        requiredMbps > 0) {
      // A seek earns a new read horizon immediately. The window count is
      // bounded by bytes even for a very high bitrate remux.
      _highBitrateCloud = _archive is CloudOrigin && requiredMbps >= 25;
      if (_segmented) {
        _cloudTarget = (requiredMbps * 1.3 * 125000).ceil().clamp(256 << 10, 64 << 20);
      }
      final targetSeconds = _miniPreload ? 20 : _archive is CloudOrigin ? 14 : 9;
      final windows =
          (requiredMbps.clamp(0, 512) *
                  1e6 *
                  targetSeconds /
                  (8 * _mediaBudget))
              .ceil();
      _playbackWindows = (1 + windows).clamp(
        _archive is CloudOrigin ? 3 : 2,
        _miniPreload ? 16 : Platform.isMacOS ? 8 : 3,
      );
    }
    if (_segmented && _playbackWindows <= 2) _playbackWindows = 4;
    // A healthy account doesn't need the short-slice slow-link profile.
    // Run the normal adaptive stream immediately, without waiting for the
    // TV to parse tracks and ask for a long range.
    final origin = _archive;
    _manualRead = earlyHandoff && (!_miniPreload ||
        origin is CloudOrigin && origin.file.slowAt != null);
    final end = min<int>(_length, start + min<int>(length, _mediaBudget));
    var position = start;
    while (position < end) {
      final cached = _blocks.entries
          .where(
            (block) =>
                block.key <= position &&
                position < block.key + block.value.length,
          )
          .firstOrNull;
      if (cached == null) break;
      position = min(end, cached.key + cached.value.length);
    }
    if (position == end) return null;
    final stop = _nextBoundary(position, _length);
    final uncachedEnd = min(stop, end);
    final window =
        _forward?.at(position) ??
        _windowAt(position) ??
        (length >= _mediaBudget && uncachedEnd < stop && _forward == null
            ? _beginForward(position, uncachedEnd, stop)
            : _beginMediaWindow(position, uncachedEnd));
    if (window == null) return null;
    if (_archive is CloudOrigin && _opening.isEmpty) _opening.add(window);
    final tail = min(end, window.end);
    final clock = Stopwatch()..start();
    final before = max(position, min(tail, window.loadedEnd));
    if (validateCluster) {
      // Validate the marker on the same range the decoder will consume.
      // A separate 64 KiB range would reset the torrent reader at byte 65536.
      if (window.start != start || tail - start < 4) {
        _startIndexReads();
        return null;
      }
      await window.waitUntil(start + 4).timeout(timeout, onTimeout: () {});
      if (window.used < 4 && window.loading && recheck > Duration.zero) {
        await window.waitUntil(start + 4).timeout(recheck, onTimeout: () {});
        recheck = Duration.zero;
      }
      if (window.used < 4 ||
          ByteData.sublistView(window.data).getUint32(0) != 0x1f43b675) {
        if (identical(_forward?.head, window)) _cancelForward();
        _startIndexReads();
        return null;
      }
    }
    // A public file has one HTTPS handshake per large range. Amortise the
    // measured setup time over the actual range, never over the whole movie.
    var firstUs = 0;
    if (_archive != null && tail > before) {
      await window.waitUntil(before + 1).timeout(timeout, onTimeout: () {});
      firstUs = clock.elapsedMicroseconds;
    }
    // Hand the existing stream to the decoder without shortening the range.
    // A partial sample must not qualify as a sustained-throughput measurement.
    // For a probed Mini file only, overlap the next ranges with LAN
    // handoff. 64 KiB is the engine's hard minimum; this is not a speed
    // measurement and does not retire the live forward reader.
    final primedMini = _miniPreload && origin is CloudOrigin &&
        origin.file.verifiedSize.isNotEmpty && _forward != null;
    final lead = primedMini ? 64 << 10 : _segmented ? 256 << 10 : 128 << 10;
    final target = earlyHandoff && _archive is CloudOrigin && recheck == Duration.zero
        ? min(tail, before + lead)
        : tail;
    final left = timeout - clock.elapsed;
    await window
        .waitUntil(target)
        .timeout(left > Duration.zero ? left : Duration.zero, onTimeout: () {});
    var bytes = max(0, min(tail, window.loadedEnd) - before);
    ({int bytes, Duration elapsed}) sample(int count, Duration elapsed) {
      final flow = _forward;
      if (validateCluster &&
          (_miniPreload || const bool.fromEnvironment('NAKU_MINI')) &&
          _segmented &&
          start >= _resumeProbe &&
          count >= 64 << 10 &&
          flow != null &&
          identical(flow.head, window)) {
        flow.sampledResume = true;
      }
      return (bytes: count, elapsed: elapsed);
    }

    if (!_closed && target < tail && bytes > 0 && window.loadedEnd < tail) {
      _startIndexReads();
      return sample(min(bytes, target - before), clock.elapsed);
    }
    if (_archive != null && bytes >= 256 << 10 && firstUs > 0) {
      final range = min(
        _highBitrateCloud ? _largeRange : _archiveBlock,
        stop - before,
      );
      // Keep a conservative floor even on an unusually fast cached response.
      int estimateUs() {
        final weight = (bytes / range).clamp(
          _highBitrateCloud ? .05 : .25,
          1.0,
        );
        return max(
          100000,
          clock.elapsedMicroseconds - firstUs + (firstUs * weight).ceil(),
        );
      }

      final following = _forward?.at(tail);
      if (following != null &&
          following.start == tail &&
          requiredMbps != null &&
          recheck > Duration.zero &&
          bytes * 8 < requiredMbps * 1.3 * estimateUs()) {
        final second = Stopwatch()..start();
        if (_highBitrateCloud) {
          _forward?.at(position, advance: true, windows: 5);
        }
        var next = following;
        do {
          final left = recheck - second.elapsed;
          if (left <= Duration.zero) break;
          await next.waitUntil(next.end).timeout(left, onTimeout: () {});
          bytes += next.used;
          if (!_highBitrateCloud ||
              next.loadedEnd < next.end ||
              bytes * 8 >= requiredMbps * 1.3 * estimateUs()) {
            break;
          }
          final subsequent = _forward?.at(next.end);
          if (subsequent == null || subsequent.start != next.end) break;
          next = subsequent;
        } while (true);
      }
      _startIndexReads();
      return sample(bytes, Duration(microseconds: estimateUs()));
    }
    if (!_closed &&
        requiredMbps != null &&
        requiredMbps.isFinite &&
        requiredMbps > 0 &&
        recheck > Duration.zero &&
        window.loading &&
        window.loadedEnd < tail &&
        bytes * 8 < requiredMbps * clock.elapsedMicroseconds) {
      // Keep the same request open. Restarting the range would demote the
      // very pieces the active reader needs. A late burst can still recover.
      final firstBytes = bytes;
      final firstTime = clock.elapsedMicroseconds;
      await window.waitUntil(tail).timeout(recheck, onTimeout: () {});
      final elapsed = clock.elapsed;
      bytes = max(0, min(tail, window.loadedEnd) - before);
      final secondUs = elapsed.inMicroseconds - firstTime;
      if (!_closed &&
          window.loadedEnd < tail &&
          secondUs >= recheck.inMicroseconds * .95 &&
          bytes * 8 < requiredMbps * elapsed.inMicroseconds * .80 &&
          (bytes - firstBytes) * 8 < requiredMbps * secondUs * .90) {
        if (identical(_forward?.head, window)) _cancelForward();
        throw OriginalSupplyTooSlow(bytes, elapsed, requiredMbps);
      }
    }
    if (_closed) return null;
    if (bytes == 0) {
      _startIndexReads();
      // A closed, empty response is not a playable candidate. Never let
      // a fast header-only peer win while the other reader is still alive.
      if (!window.loading &&
          recheck > Duration.zero &&
          !window.contains(position)) {
        throw const HttpException('原画首段已断开');
      }
      return null;
    }
    // A swarm can spend most of the first interval finding the initial
    // piece. If it then filled the first window, use a second consecutive
    // window to distinguish a cold start from sustained starvation.
    if (_archive == null &&
        bytes >= 256 << 10 &&
        window.loadedEnd >= tail &&
        requiredMbps != null &&
        requiredMbps > 0 &&
        recheck > Duration.zero &&
        bytes * 8 < requiredMbps * clock.elapsedMicroseconds) {
      final following = _forward?.at(tail);
      if (following != null && following.start == tail && following.used == 0) {
        final second = Stopwatch()..start();
        final left = timeout + recheck - clock.elapsed;
        if (left > Duration.zero) {
          await following
              .waitUntil(following.end)
              .timeout(left, onTimeout: () {});
          final measured = second.elapsed;
          if (following.used >= 256 << 10 &&
              measured.inMilliseconds >= 100 &&
              following.used * 8 >=
                  1.3 * requiredMbps * measured.inMicroseconds) {
            _startIndexReads();
            return (bytes: following.used, elapsed: measured);
          }
        }
      }
    }
    _startIndexReads();
    return sample(bytes, clock.elapsed);
  }

  _OriginalMediaWindow? _windowAt(int start) {
    final hits = _mediaReads.values.where(
      (window) =>
          window.start <= start &&
          start < (window.loading ? window.end : window.loadedEnd),
    );
    final window =
        hits.where((window) => start < window.loadedEnd).firstOrNull ??
        hits.firstOrNull;
    if (window == null) return null;
    _mediaReads.remove(window.start);
    _mediaReads[window.start] = window;
    return window;
  }

  int _nextBoundary(int start, int end, {bool bridge = false}) {
    for (final offset in [
      ..._blocks.keys,
      for (final window in _mediaReads.values)
        if (!bridge || !window.complete) window.start,
      if (_forward case final flow?) flow.head.start,
      for (final span in _indexReads.keys) span.start,
    ]) {
      if (offset > start && offset < end) end = offset;
    }
    return end;
  }

  _OriginalMediaWindow? _reserveMediaWindow(
    int start,
    int end, {
    required bool loading,
    _OriginalMediaWindow? retained,
  }) {
    if (_closed ||
        end <= start ||
        end - start > _mediaBudget ||
        _mediaReads.containsKey(start)) {
      return null;
    }
    final size = end - start;
    while (_mediaBytes + size > _mediaBudget || _mediaReads.length >= 8) {
      final stale = _mediaReads.values
          .where((window) => !window.loading)
          .firstOrNull;
      if (stale == null) return null;
      _mediaReads.remove(stale.start);
      _mediaBytes -= stale.data.length;
    }
    final window = retained ?? _OriginalMediaWindow(start, end, loading);
    _mediaReads[start] = window;
    _mediaBytes += size;
    return window;
  }

  _OriginalMediaWindow? _beginMediaWindow(int start, int end) {
    final window = _reserveMediaWindow(start, end, loading: true);
    if (window != null) unawaited(_loadMediaWindow(window));
    return window;
  }

  // Measure the first window but keep the same upstream reader positioned
  // for playback. Increase lookahead only on active demand. Both the Mac and
  // Mini decoder may seek to metadata while the initial window is filling.
  _OriginalMediaWindow _beginForward(int start, int sampleEnd, int stop) {
    final flow = _OriginalForwardRead(
      _OriginalMediaWindow(start, sampleEnd, true),
      stop,
      _segmented
          ? (_segmentClient ??= segmentedCloudClient(_directClient()))
          : _directClient(),
    );
    if (_miniPreload) flow._limit = _playbackWindows;
    if (_cache case final cache?) {
      flow.enableReserve(cache);
      // Do not spend the entire disk horizon on an intermediate remote
      // destination. The decoder still gets its first packets immediately.
      if (_hasRead) flow.settle();
    }
    _hasRead = true;
    _forward = flow;
    unawaited(_pumpForward(flow));
    return flow.head;
  }

  Future<void> _cancelForward() {
    final flow = _forward;
    _forward = null;
    // A new playback range must not queue behind obsolete in-flight ranges.
    // A proven one-packet read can return its socket faster than another
    // TLS handshake. Discard its body, keep the shared pool, and invalidate
    // the old reader immediately. Longer transfers still need a hard stop.
    final busy = _miniPreload &&
        (!_miniRanges.compact || _playbackReads.elapsed - _lastReadProgress >=
            const Duration(milliseconds: 250)) &&
        flow != null && flow._demand == null &&
        !flow._done && identical(_segmentClient, flow.client);
    if (busy) _segmentClient = null;
    flow?.stop(reuseClient: _segmented && !busy);
    return Future<void>.value();
  }

  // A backward seek can leave the previous head directly in the new
  // reader's path. Never end prefetch at that head and wait for a new GET:
  // a paused decoder may issue none. This plan is local to an authenticated
  // view (or its explicit HLS fork), never a by-name or cross-grant cache.
  Stream<List<int>> _forwardSource(_OriginalForwardRead flow) {
    final start = flow.head.start;
    Stream<List<int>> network(int from, int to) => _readPlaybackRange(
      flow.client, from, to, () => flow.cancelled, forward: flow,
    );
    final cache = _cache;
    if (!_miniPreload || cache == null) return network(start, flow.end);
    final spans = <_OriginalMediaWindow>{
      ..._mediaReads.values,
      ...cache._anchors.values,
      ...cache._parked,
    }.where((w) => w.complete && w.end > start && w.start < flow.end).toList();
    if (spans.isEmpty) return network(start, flow.end);
    spans.sort((a, b) => a.start.compareTo(b.start));

    Stream<List<int>> join() async* {
      var cursor = start;
      bool stopped() => flow.cancelled || _closed || !identical(_cache, cache);
      for (final window in spans) {
        if (stopped()) return;
        if (window.end <= cursor || !window.complete) continue;
        if (cursor < window.start) {
          await for (final bytes in network(cursor, window.start)) {
            if (stopped()) return;
            cursor += bytes.length;
            if (cursor > window.start) throw const HttpException('原画分段越界');
            yield bytes;
          }
          if (stopped()) return;
          if (cursor != window.start) throw const HttpException('原画分段未读完');
        }
        // During the gap fetch this slot could have been evicted, adopted
        // by another decoder or overwritten. Pin only during the local read,
        // never while waiting for an upstream range or downstream demand.
        if (!window.complete || window.onDisk && !cache._parked.contains(window)) {
          continue;
        }
        final end = min(window.end, flow.end);
        final List<int> bytes;
        flow.replaying = true;
        window.readers++;
        try {
          bytes = await window.read(cursor, end).single;
        } on IOException {
          // Keep cursor at the first hole. Fetch that exact range instead.
          continue;
        } finally {
          window.readers--;
          flow.replaying = false;
          if (window.readers == 0) cache.wake();
        }
        if (stopped()) return;
        if (bytes.length != end - cursor) continue;
        // A shifted window will be stored at different boundaries. Retire
        // the old slot now that the complete payload is held in memory.
        // Aligned windows can instead rejoin the ring without a disk write.
        if (window.onDisk && window.readers == 0 &&
            (flow.writable.start != window.start || flow.writable.end != end)) {
          cache.retire(window);
        }
        cursor = end;
        flow.replaying = true;
        try {
          yield bytes;
        } finally {
          flow.replaying = false;
        }
      }
      if (!stopped() && cursor < flow.end) yield* network(cursor, flow.end);
    }

    return join();
  }

  Future<void> _pumpForward(_OriginalForwardRead flow) async {
    final client = flow.client;
    _clients.add(client);
    _countRead();
    var reading = true;
    try {
      final source = _forwardSource(flow);
      var offset = flow.head.start;
      await for (final chunk in source) {
        if (!flow.cancelled) _movieIndex?.append(offset, chunk);
        offset += chunk.length;
        var copied = 0;
        while (copied < chunk.length && !flow.cancelled) {
          final window = flow.writable;
          if (_opening.length == 1 &&
              identical(flow.head, _opening.first) &&
              window.start == _opening.first.end) {
            _opening.add(window);
          }
          final count = min(
            chunk.length - copied,
            window.end - window.loadedEnd,
          );
          window.append(chunk, from: copied, count: count);
          if (flow.replaying) {
            _reused += count;
          } else {
            _countBytes(count);
          }
          copied += count;
          if (window.loadedEnd != window.end) continue;
          window.finish();
          if (window.end == flow.end) return;
          // At a paused decoder the cloud scheduler used to drain every
          // parallel lane before each 3 MiB spill. Move a completed window
          // early so subsequent ranges can overlap. A successful write alone
          // expands the horizon; no speculative extra allocation or fetch.
          if (flow.shouldSpillEarly) {
            await flow.spill();
            if (flow.cancelled) return;
          }
          while (!flow.extend()) {
            if (flow.cancelled) return;
            if (flow.canSpill) {
              if (await flow.spill()) continue;
              if (flow.cancelled) return;
              if (flow.extend()) break;
            }
            // TV pause can exceed the HTTP idle interval. The authenticated
            // Mini lease owns cancellation, including after a long pause.
            _pendingReads--;
            reading = false;
            final demand = flow.waitForReader();
            if (flow.reserve != null) {
              if (flow.reserve!.blockReason == 'shared-limit') {
                flow.reserve!.notifyOnCapacity(flow._cache!.wake);
              }
              await demand;
            } else {
              await demand.timeout(const Duration(seconds: 20));
            }
            if (flow.cancelled) return;
            if (_pendingReads++ == 0) _lastReadProgress = _playbackReads.elapsed;
            reading = true;
          }
        }
        if (flow.cancelled) return;
      }
    } on StateError {
      if (!_closed && !flow.cancelled) rethrow;
    } on Exception {
      // The next request can reuse the retained prefix then resume normally.
    } finally {
      if (reading) _pendingReads--;
      flow.finish();
      if (!identical(client, _segmentClient)) {
        _clients.remove(client);
        client.close(force: true);
      }
    }
  }

  static const _archiveBlock = 12 << 20;
  CinemaRangeOrigin? _archive;
  HttpClient _directClient() =>
      _archive?.client() ??
      (HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 5)
        ..findProxy = (_) => 'DIRECT');

  Future<HttpClientResponse> _requestRange(
    HttpClient client,
    int start,
    int end,
  ) async {
    if (_archive case final archive?) {
      return archive.range(client, start, end);
    }
    final request = await client.getUrl(_origin);
    request.followRedirects = false;
    request.headers.set('Range', 'bytes=$start-${end - 1}');
    final response = await request.close().timeout(
      _upstreamIdle,
      onTimeout: () {
        final timeout = TimeoutException('原画分段响应超时', _upstreamIdle);
        request.abort(timeout);
        throw timeout;
      },
    );
    if (response.statusCode != 206 ||
        response.headers.value('content-range') !=
            'bytes $start-${end - 1}/$_length') {
      throw const HttpException('原画分段响应无效');
    }
    return response;
  }

  void _countRead() {
    _readBegan ??= _playbackReads.elapsed;
    _readRequests++;
    if (_pendingReads++ == 0) _lastReadProgress = _playbackReads.elapsed;
  }

  void _countBytes(int count) {
    if (count > 0 && _readBegan != null) {
      _firstPayload ??= _playbackReads.elapsed - _readBegan!;
    }
    _readBytes += count;
    _lastReadProgress = _playbackReads.elapsed;
  }

  // Only consecutive ranges of the same verified object may overlap.
  // Each lane streams its first bytes, even when the following lanes finish
  // earlier. A seek closes the owning client and releases all its readers.
  Stream<List<int>> _readPlaybackRange(
    HttpClient client,
    int start,
    int end,
    bool Function() disconnected, {
    _OriginalForwardRead? forward,
  }) async* {
    if (_segmented && end - start > 64 << 10) {
      client.maxConnectionsPerHost = CinemaCloudPrefetch.maxConnections;
      final reader = CinemaCloudPrefetch(
        fetch: (a, b) => _readSequential(client, a, b, disconnected),
        horizon: () => forward?.horizon ?? end,
        cancelled: () => _closed || disconnected(),
        playing: () => forward != null && (_manualRead || forward._limit > 2),
        targetBytesPerSecond: _cloudTarget,
        // The initial slow-link sample already ruled out a single fast
        // stream. Let the first successful blocks start the ramp.
        fastStart: forward != null && _manualRead,
        mediaRead: forward != null,
        canRepairGap: forward != null && Platform.isMacOS &&
            _archive is CloudOrigin
            ? () => (_archive as CloudOrigin).canRepairGaps
            : null,
        // The Mini reads ahead during decoder setup. Avoid opening hundreds
        // of small requests based only on a slow discovery sample.
        adaptiveLead: _miniPreload && forward != null,
        miniProfile: _miniPreload && forward != null ? _miniRanges : null,
        gapTimeout: Duration(milliseconds: _miniPreload ? 550 : 950),
        onSupply: !_miniPreload || forward == null ? null : (rate, arriving) {
          if (_closed || !identical(forward, _forward) || forward.cancelled) return;
          final required = max(1, (_cloudTarget / 1.3).ceil());
          // Reserve more when contiguous supply falls behind, not when
          // individual out-of-order lanes finish. The 16-window cap still
          // applies. Never allocate the extra windows until bytes arrive.
          final seconds = min(rate, arriving) < required ? 28 : 20;
          final windows = (1 + (seconds * required / _mediaBudget).ceil()).clamp(3, 16);
          if (windows > forward._limit) forward._limit = windows;
        },
        warmCapacity: _cloudLanes ??
            (_miniPreload
                ? _manualRead
                    ? (_cloudTarget / (32 << 10)).ceil().clamp(8, 80)
                    : (_cloudTarget / (64 << 10)).ceil().clamp(8, 48)
                : _manualRead ? (_cloudTarget / (10 << 10)).ceil().clamp(8, 192) : 8),
        onCapacity: (n) {
          if (forward != null && identical(_forward, forward)) _cloudLanes = n;
        },
      );
      forward?.reader = reader;
      try {
        yield* reader.read(start, end);
      } finally {
        if (identical(forward?.reader, reader)) forward?.reader = null;
      }
      return;
    }
    if (_archive is! CloudOrigin || end - start <= 1 << 20) {
      yield* _readSequential(client, start, end, disconnected);
      return;
    }
    var next = start;
    var stopped = false;
    bool cancelled() => stopped || _closed || disconnected();
    final readers = <_CloudLane>[];
    void fill() {
      // Limit the ranges requested on the wire, not just bytes consumed in
      // order. Cold candidates retain two windows until an explicit supply
      // recheck or until a decoder begins reading.
      final limit = _highBitrateCloud ? 3 : 5;
      final horizon = _highBitrateCloud && forward != null
          ? forward.horizon
          : end;
      while (!cancelled() && readers.length < limit && next < horizon) {
        final from = next;
        // Split the first sample across all three lanes. The next two
        // connections then contribute to startup instead of competing with it.
        final delta = from - start;
        final size = _highBitrateCloud
            ? (delta < _mediaBudget ? 1 << 20 : _largeRange)
            : (delta == 0
                  ? 1 << 20
                  : delta < 3 << 20
                  ? 2 << 20
                  : 3 << 20);
        next = min(horizon, from + size);
        readers.add(
          _CloudLane(
            _readSequential(client, from, next, cancelled),
            maxWaiting: _highBitrateCloud ? _largeRange : 3 << 20,
          ),
        );
      }
    }

    try {
      fill();
      while (!cancelled() && readers.isNotEmpty) {
        // A failed lane must terminate this response at its last contiguous
        // byte. Never append later chunks behind a missing range.
        await for (final chunk in readers.first.stream) {
          if (cancelled()) return;
          yield chunk;
        }
        readers.removeAt(0);
        fill();
      }
    } finally {
      stopped = true;
      for (final lane in readers) {
        lane.cancel();
      }
    }
  }

  Stream<List<int>> _readSequential(
    HttpClient client,
    int start,
    int end,
    bool Function() disconnected,
  ) async* {
    var offset = start;
    var retries = 0;
    while (offset < end && !_closed && !disconnected()) {
      final before = offset;
      try {
        final stop = _archive == null || _highBitrateCloud
            ? end
            : min(end, offset + _archiveBlock);
        final response = await _requestRange(client, offset, stop);
        if (disconnected() || _closed) {
          if (!_closed && identical(client, _segmentClient) &&
              _miniPreload && _miniRanges.compact && stop - offset <= 8192) {
            // Only finish already accepted short 206 responses. No new
            // requests, no retry on drain failure, no stale media delivery.
            await response.timeout(const Duration(milliseconds: 350)).drain<void>();
          } else {
            await response.listen((_) {}).cancel();
          }
          return;
        }
        // The reader maintains piece priority. Reopening for each slow piece
        // loses that priority, even though the peer has not disconnected.
        final idle = _archive is CloudOrigin
            ? const Duration(seconds: 3)
            : _television
            ? const Duration(seconds: 9)
            : _upstreamIdle;
        await for (final chunk in response.timeout(idle)) {
          if (_closed || disconnected()) return;
          if (chunk.length > stop - offset) {
            throw const FormatException('原画分段响应长度无效');
          }
          offset += chunk.length;
          yield chunk;
        }
        if (offset == stop) {
          retries = 0;
          continue;
        }
      } on StateError {
        if (_closed || disconnected()) return;
        rethrow;
      } on TimeoutException {
        if (_closed || disconnected()) return;
        if (retries >= 2) rethrow;
      } on Exception catch (error) {
        // Socket.startConnect can report a raw OSError instead of a
        // SocketException on macOS. Keep the same bounded retry per slice.
        if (error is! IOException && !(error is OSError && _segmented)) {
          rethrow;
        }
        if (_closed || disconnected()) return;
        if (retries >= 2 || (offset == before && _archive is! CloudOrigin)) {
          rethrow;
        }
        if (offset == before) {
          await Future<void>.delayed(Duration(milliseconds: 125 << retries));
        }
      }
      if (offset == end) return;
      if (retries >= 2) throw const HttpException('原画分段读取不完整');
      retries++;
    }
  }

  Future<void> _loadMediaWindow(
    _OriginalMediaWindow window, {
    bool index = false,
  }) async {
    // Tail-index probes can take more pieces than the per-host limit.
    // Use the same proxy-aware pooling as playback, on an independent client.
    final client = _segmented
        ? segmentedCloudClient(_directClient())
        : _directClient();
    _clients.add(client);
    var expired = false;
    final timer = Timer(const Duration(seconds: 10), () {
      expired = true;
      // A URL request queued for an idle socket may never complete on close.
      // Release readers now, retaining only the already validated prefix.
      window.finish();
      client.close(force: true);
    });
    if (!index) _countRead();
    try {
      final Stream<List<int>> response;
      final size = window.end - window.start;
      if (index && _segmented && _manualRead && size > 16 << 10) {
        // The demuxer needs these offsets before playback/seek. Overlap the
        // bounded index (2 MiB total) with media, but share at most 16
        // connections across all declared spans, independent of media tuning.
        final lanes = 16 ~/ max(1, _indexReads.length);
        client.maxConnectionsPerHost = lanes;
        response = CinemaCloudPrefetch(
          fetch: (a, b) => _readSequential(client, a, b, () => expired),
          horizon: () => window.end,
          cancelled: () => expired || _closed,
          playing: () => true,
          fastStart: true,
          warmCapacity: lanes,
        ).read(window.start, window.end);
      } else if (_segmented && size > 64 << 10) {
        response = _readPlaybackRange(
          client, window.start, window.end, () => expired,
        );
      } else {
        response = await _requestRange(client, window.start, window.end);
      }
      await for (final chunk in response) {
        if (expired || _closed || window.used + chunk.length > window.data.length) {
          break;
        }
        window.append(chunk);
        if (!index) _countBytes(chunk.length);
      }
    } on StateError {
      if (!_closed && !expired) rethrow;
    } on Exception {
      // Validated bytes already present can still serve a decoder's range.
    } finally {
      window.finish();
      if (!index &&
          window.used == 0 &&
          identical(_mediaReads[window.start], window)) {
        _mediaReads.remove(window.start);
        _mediaBytes -= window.data.length;
      }
      if (!index) _pendingReads--;
      timer.cancel();
      _clients.remove(client);
      client.close(force: true);
    }
  }

  void _startIndexReads() {
    if (_closed) return;
    for (final span in _indexReads.keys.toList()) {
      _indexReads[span] ??= _beginIndex(span.start, span.end);
    }
  }

  // Index spans have a separate, fixed budget. A short read still leaves
  // a usable prefix for other decoders and for the next seek.
  _OriginalMediaWindow _beginIndex(int start, int end) {
    final window = _OriginalMediaWindow(start, end, true);
    unawaited(_loadMediaWindow(window, index: true));
    return window;
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    HttpClient? upstream;
    Stopwatch? indexWait;
    bool finished = false;
    void disconnect() {
      if (finished) return;
      // addStream can finish with a socket error before response.done.
      // Stop range producers before closing their client on either path.
      finished = true;
      _waitingIndex.remove(indexWait);
      final client = upstream;
      if (client != null) {
        _clients.remove(client);
        client.close(force: true);
      }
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
      final size = servedLength;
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
      response.headers.set('Content-Type', _contentType);
      response.contentLength = end - start;
      if (request.method == 'HEAD') return;
      final blocks = _blocks.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      // A demuxer can open multiple ranges into the SAME retained intro.
      // Reader identity alone cannot tell which socket owns lookahead. Grant
      // ownership on ingress, before flushing the first cached byte. Short
      // requests (e.g. for cues at EOF) never supersede the active decoder.
      final generation = _segmented && end - start > _mediaWindow
          ? ++_decoderGeneration
          : null;
      // Media3 reads the header, jumps to Cues, then reopens the header
      // at a nonzero offset. Until this indexed reader is consumed, keep
      // every bounded intro probe separate from the warm resume window.
      // Linear playback still takes ownership after the probe boundary.
      final primed = _forward;
      final resume = primed != null && primed.sampledResume && end == size &&
          (generation == 1 && start == 0 ||
           _miniPreload && !primed._selected && start < _resumeProbe)
          ? primed : null;
      bool superseded() => generation != null && generation != _decoderGeneration;
      int pos = start;
      while (pos < end && !finished && !_closed) {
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
          // A linear decoder may cross many MiB of relocated attachments.
          // Stream the same zero block with backpressure, without a flush
          // per block or allocating the entire gap.
          final gap = min(end, layout.end) - pos;
          final size = _zeros.length;
          await response.addStream(
            Stream.fromIterable(
              Iterable.generate((gap + size - 1) ~/ size, (i) {
                final left = gap - i * size;
                return left >= size
                    ? _zeros
                    : Uint8List.sublistView(_zeros, 0, left);
              }),
            ),
          );
          pos += gap;
          continue;
        }
        final index = _indexReads.entries
            .where((i) => i.key.start <= pos && pos < i.key.end)
            .firstOrNull;
        if (index != null) {
          final span = index.key;
          final window = _indexReads[span] ??= _beginIndex(
            span.start,
            span.end,
          );
          if (window.loading || pos < window.loadedEnd) {
            final limit = min(span.end, end);
            // Only an explicit seek that stops advancing should trigger
            // a Matroska retry, never a background read or a steady stream.
            if (_television &&
                pos == start &&
                pos > 0 &&
                _contentType == 'video/x-matroska') {
              indexWait = Stopwatch()..start();
              _waitingIndex.add(indexWait);
            }
            try {
              await response.addStream(
                window.read(pos, limit).map((chunk) {
                  pos += chunk.length;
                  indexWait?.reset();
                  return chunk;
                }),
              );
            } finally {
              _waitingIndex.remove(indexWait);
              indexWait = null;
            }
            if (finished || _closed) return;
            if (pos == limit) continue;
            // The validated prefix is already on the wire. Resume below
            // at the exact byte missing after a timeout or short response.
          }
        }
        final next = min(end, pos < _length ? _length : size);
        int until = next;
        for (final offset in [
          ..._blocks.keys,
          for (final span in _indexReads.keys) span.start,
        ]) {
          if (offset > pos && offset < until) until = offset;
        }
        final original = pos < _length ? pos : layout!.start + pos - _length;
        var flow = _forward;
        final secondary = superseded();
        final probing =
            !secondary &&
            resume != null &&
            identical(flow, resume) &&
            pos < _resumeProbe;
        if (probing) {
          // Serve bounded windows with backpressure. A linear reader that
          // continues past the probe takes over normal lookahead below.
          until = min(until, min(pos + _mediaWindow, _resumeProbe));
        }
        final playing =
            !secondary && !probing && end - pos > _mediaWindow && pos < _length;
        // A reservation is not a cache hit. When a new long request skips
        // well past the contiguous prefix, reprioritize it immediately.
        if (_segmented && playing && flow != null) {
          final target = flow.at(original);
          if (target != null && original - target.loadedEnd >= 128 << 10) {
            _cancelForward();
            flow = null;
          }
        }
        var contiguous = flow?.at(
          original,
          advance: !_segmented || playing,
          windows: playing ? _playbackWindows : 2,
        );
        // Explicit short probes (indexes, attachments, thumbnails) must not
        // cancel playback. A distant playback seek must retire the old reader.
        // Retain the first media window across a decoder's tail probe.
        final opening = _opening.where((w) => w.contains(original)).firstOrNull;
        if (flow != null &&
            contiguous == null &&
            opening == null &&
            (pos == start || _segmented) &&
            playing) {
          // Retain the last complete decoder window for a return seek. Reuse
          // the existing look-behind budget; never evict the requested target.
          final prior = flow.head;
          if ((_highBitrateCloud || _miniPreload) &&
              !_opening.contains(prior) &&
              !prior.onDisk &&
              !prior.loading &&
              prior.loadedEnd == prior.end &&
              _windowAt(original) == null) {
            _reserveMediaWindow(
              prior.start,
              prior.end,
              loading: false,
              retained: prior,
            );
          }
          _cancelForward();
        }
        final cloud = _archive;
        final retained = contiguous == null && opening == null
            ? _cache?.lookup(original, except: _forward) : null;
        if (cloud is CloudOrigin &&
            contiguous == null &&
            opening == null &&
            retained == null &&
            _windowAt(original) == null &&
            cloud.retryAfter > Duration.zero) {
          // Don't allocate a new set of parallel readers for every decoder
          // retry while the provider is cooling down.
          if (pos == start) {
            response.headers.removeAll('content-range');
            response.headers.set(
              'retry-after',
              max(1, (cloud.retryAfter.inMilliseconds / 1000).ceil()),
            );
            response.statusCode = HttpStatus.serviceUnavailable;
            response.contentLength = 0;
          }
          return;
        }
        // A still-live second reader can finish without moving the active
        // cursor. Never launch another multi-lane prefetch on a stale socket.
        if (secondary) until = min(until, pos + (512 << 10));
        final last = _nextBoundary(original, original + until - pos);
        // Re-arm bounded lookahead on a real seek instead of permanently
        // degrading to a pass-through reader after leaving the first window.
        // A long seek into a previously parked slot still needs a live
        // horizon after the cached bytes. Short, parallel cue/thumbnail
        // probes and a sibling HLS reader must retain their own cursors.
        final cache = _cache;
        final rejoin = _miniPreload && cache != null &&
            retained != null && cache.ownsParked(retained) &&
            end - pos > _mediaBudget;
        if (contiguous == null &&
            opening == null &&
            (retained == null || rejoin) &&
            _forward == null &&
            _playbackWindows > 2 &&
            playing &&
            (pos == start || _highBitrateCloud || _segmented) &&
            (rejoin || _windowAt(original) == null)) {
          final stop = _nextBoundary(original, _length,
              bridge: _miniPreload && cache != null);
          if (stop - original > _mediaBudget) {
            contiguous = _beginForward(original, original + _mediaBudget, stop);
            flow = _forward;
            flow!.at(original, advance: true, windows: _playbackWindows);
            if (_highBitrateCloud || _segmented) {
              // Keep headers uncommitted until the first byte so a rejected
              // range can still report Retry-After. Feed the demuxer as soon
              // as possible while the remaining lanes replenish its cache.
              await contiguous.waitUntil(original + 1);
              if (finished || _closed) return;
              if (flow.cancelled) {
                if (superseded()) continue;
                return;
              }
              if (contiguous.loadedEnd <= original) {
                throw const HttpException('原画分段未收到数据');
              }
            }
          }
        }
        final shared =
            contiguous ??
            opening ??
            retained ??
            _windowAt(original) ??
            (!secondary && last - original <= _mediaWindow
                ? _beginMediaWindow(original, last)
                : null);
        if (shared != null) {
          final before = pos;
          final limit = min(last, shared.end);
          shared.readers++;
          try {
            await response.addStream(
              shared.read(original, limit).map((chunk) {
                pos += chunk.length;
                return chunk;
              }),
            );
          } on IOException {
            if (shared.diskReadFailed && playing && !superseded() &&
                identical(flow, _forward)) {
              // The loopback retry will request exactly the first missing
              // byte. Never splice bytes from an unreadable slot.
              await _cancelForward();
              final cache = _cache;
              _cache = null;
              await cache?.release();
            }
            rethrow;
          } finally {
            if (identical(shared, retained)) _reused += pos - before;
            shared.readers--;
            if (shared.readers == 0) _cache?.wake();
          }
          if (contiguous != null) {
            if (_closed || finished) return;
            if (flow!.cancelled) {
              if (superseded()) continue;
              return;
            }
            // A seek may close the old socket before addStream subscribes.
            // Dart can cancel it without an error or any byte advancing.
            // Retrying an available window here would spin in microtasks
            // and block the very next seek. Return through the HTTP cleanup.
            if (pos == before) {
              if (contiguous.contains(original)) return;
              // A cold seek can fail before the first byte. Starting the
              // same reader here would spin until the cooldown expires.
              throw const HttpException('原画分段未收到数据');
            }
            // A failed upstream is no longer discoverable beyond loadedEnd.
            // Let the regular range path resume precisely at that byte.
            continue;
          }
          if (pos == before) throw const HttpException('原画分段未收到数据');
          await response.flush();
          continue;
        }

        // Large streaming requests still send each upstream packet directly.
        // Keep a few recent windows for a decoder's repeated reads or seeks.
        final client = upstream ??= _segmented
            ? segmentedCloudClient(_directClient())
            : _directClient();
        _clients.add(client);
        _countRead();
        try {
          final rsp = secondary
              ? _readSequential(client, original, last, () => finished)
              : _readPlaybackRange(client, original, last, () => finished);
          var received = 0;
          // Let the socket apply backpressure. An explicit flush per packet
          // made the Mac wait for a separate write barrier on every read.
          // Media3 already has its own cache; only the Mac keeps a seek ring.
          _OriginalMediaWindow? recent;
          await response.addStream(
            rsp.map((chunk) {
              if (!_television && !secondary) {
                var copied = 0;
                while (copied < chunk.length) {
                  final offset = original + received + copied;
                  recent ??= _reserveMediaWindow(
                    offset,
                    min(last, offset + _mediaWindow),
                    loading: false,
                  );
                  final window = recent;
                  if (window == null) break;
                  final count = min(
                    chunk.length - copied,
                    window.data.length - window.used,
                  );
                  window.append(chunk, from: copied, count: count);
                  copied += count;
                  if (window.used == window.data.length ||
                      !identical(_mediaReads[window.start], window)) {
                    recent = null;
                  }
                }
              }
              received += chunk.length;
              _countBytes(chunk.length);
              return chunk;
            }),
          );
          if (received != last - original) {
            throw const HttpException('原画分段读取不完整');
          }
          pos += received;
        } finally {
          _pendingReads--;
        }
      }
    } catch (_) {
      try {
        final cloud = _archive;
        response.headers.removeAll('content-range');
        if (cloud is CloudOrigin && cloud.retryAfter > Duration.zero) {
          response.statusCode = HttpStatus.serviceUnavailable;
          response.headers.set(
            'retry-after',
            max(1, (cloud.retryAfter.inMilliseconds / 1000).ceil()),
          );
        } else {
          response.statusCode = HttpStatus.badGateway;
        }
        response.contentLength = 0;
      } on StateError {
        // A partial response already on the wire must end as a short read.
      } on HttpException {
        // The decoder may have closed its previous range to seek elsewhere.
      }
    } finally {
      disconnect();
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _movieIndex?.detach();
    final closing = _cancelForward();
    for (final window in _mediaReads.values) {
      window.finish();
    }
    for (final window in _indexReads.values) {
      window?.finish();
    }
    _indexReads.clear();
    _opening.clear();
    _mediaReads.clear();
    _mediaBytes = 0;
    for (final c in _clients.toList()) {
      c.close(force: true);
    }
    await _server.close(force: true);
    await closing;
    final cache = _cache;
    _cache = null;
    await cache?.release();
  }
}

// Other lanes can download a bounded prefix before becoming the current
// lane. Two waiting high-rate lanes retain at most 12 MiB.
class _CloudLane {
  final _output = StreamController<List<int>>();
  late final StreamSubscription<List<int>> _reader;
  Stream<List<int>> get stream => _output.stream;
  _CloudLane(Stream<List<int>> source, {required int maxWaiting}) {
    var buffered = 0;
    _reader = source.listen(
      (bytes) {
        _output.add(bytes);
        if (!_output.hasListener && (buffered += bytes.length) >= maxWaiting) {
          _reader.pause();
        }
      },
      onError: _output.addError,
      onDone: _output.close,
    );
    _output.onListen = () {
      if (_reader.isPaused) _reader.resume();
    };
    _output.onPause = _reader.pause;
    _output.onResume = _reader.resume;
  }

  void cancel() {
    unawaited(_reader.cancel());
  }
}

// A cache has no global lookup key. A second reader can only acquire it
// through forkCloudSeek on the same authenticated view. Overlap is bounded
// by the lease count. Never count old slots in a new reader's horizon.
class _MiniPlaybackCache {
  _MiniPlaybackCache(this.disk);
  final CinemaMiniReserve disk;
  final _parked = <_OriginalMediaWindow>{};
  final _anchors = <int, _OriginalMediaWindow>{};
  final _active = <_OriginalForwardRead>{};
  int _users = 1;

  _MiniPlaybackCache retain() {
    _users++;
    return this;
  }

  Future<void> release() async {
    if (--_users != 0) return;
    _parked.clear();
    _anchors.clear();
    await disk.close();
  }

  void wake() {
    for (final flow in _active) {
      if (flow.canSpill) flow._wake();
    }
  }

  void park(_OriginalMediaWindow w, {bool anchor = false}) {
    if (w.onDisk) {
      _parked.add(w);
    } else if (anchor && !w.loading && w.loadedEnd == w.end && w.used > 0) {
      // Four complete head windows, at most 12 MiB per file (not per seek).
      _anchors.remove(w.start);
      if (_anchors.length >= 4) _anchors.remove(_anchors.keys.first);
      _anchors[w.start] = w;
    }
  }

  _OriginalMediaWindow? lookup(int pos, {required _OriginalForwardRead? except}) {
    final hit = _anchors.values.where((w) => w.contains(pos)).firstOrNull;
    if (hit != null) {
      _anchors.remove(hit.start);
      _anchors[hit.start] = hit;
      return hit;
    }
    final past = _parked.where((w) => !w.diskReadFailed && w.contains(pos)).firstOrNull;
    if (past != null) {
      _parked.remove(past);
      _parked.add(past);
      return past;
    }
    for (final other in _active) {
      if (identical(other, except)) continue;
      final block = other.at(pos);
      if (block != null && block.complete) return block;
    }
    return null;
  }

  bool ownsParked(_OriginalMediaWindow window) =>
      identical(_anchors[window.start], window) || _parked.contains(window);

  // A parked slot is not part of any active flow. Reclaim it for the
  // same byte interval only, retaining its original owner and read pins.
  _OriginalMediaWindow? takeMatching(_OriginalMediaWindow item) {
    final match = _parked.where((w) => w.start == item.start &&
        w.end == item.end && w.complete).firstOrNull;
    if (match != null) _parked.remove(match);
    return match;
  }

  void retire(_OriginalMediaWindow window) {
    if (window.readers == 0 && _parked.remove(window)) {
      window.retire();
      wake();
    }
  }

  bool get canRecycle => disk.canRecycle &&
      _parked.any((w) => w.readers == 0);
  bool makeSpace(_OriginalForwardRead reader) {
    if (!disk.full) return true;
    if (!canRecycle) return false;
    // LRU within expendable ranges. If the entire old ring is still
    // ahead, protect the next gap first, sacrificing the farthest block.
    final cursor = reader.writable.loadedEnd;
    _OriginalMediaWindow? victim;
    for (final window in _parked) {
      if (window.readers != 0) continue;
      if (window.end <= cursor || window.start >= reader.end ||
          window.diskReadFailed) {
        victim = window;
        break;
      }
      if (victim == null || window.start > victim.start) victim = window;
    }
    if (victim == null) return false;
    retire(victim);
    return !disk.full;
  }
}

// Two 3 MiB windows while probing. Active TV streams can extend this
// rolling buffer up to the rate-based cap selected by warmPlayback.
// Retire the head only after the decoder actually enters the next window.
class _OriginalForwardRead {
  _OriginalForwardRead(_OriginalMediaWindow first, this.end, this.client)
    : _windows = [first];
  final List<_OriginalMediaWindow> _windows;
  _OriginalMediaWindow get head => _windows.first;
  int _limit = 2;
  final int end;
  final HttpClient client;
  Completer<void>? _demand;
  bool cancelled = false;
  bool sampledResume = false;
  bool replaying = false;
  CinemaCloudPrefetch? reader;
  bool _done = false;
  bool _selected = false;
  _MiniPlaybackCache? _cache;
  CinemaMiniReserve? get reserve => _cache?.disk;
  int _onDisk = 0;
  Timer? _settling;
  int get _capacity => _limit + _onDisk;
  int get ahead => reserve == null || !_selected || cancelled
      ? 0 : max(0, writable.loadedEnd - head.end);
  bool get canSpill => _selected && _settling == null && _cache != null &&
      (!reserve!.full || _cache!.canRecycle) && _windows.length >= 3;
  bool get shouldSpillEarly => canSpill &&
      _windows.length < _capacity &&
      _capacity - _windows.length <= min(5, _limit ~/ 3) &&
      horizon < end;
  void enableReserve(_MiniPlaybackCache value) {
    _cache = value;
    value._active.add(this);
    if (_selected) _wake();
  }

  void settle() {
    _settling = Timer(const Duration(milliseconds: 950), () {
      _settling = null;
      _wake();
    });
  }

  void _wake() {
    _demand?.complete();
    _demand = null;
  }

  Future<bool> spill() async {
    final disk = reserve!;
    // Leave the reader and its adjacent window in memory. A range that
    // advanced during the write must never claim a retired slot.
    final item = _windows.skip(2).where((w) => !w.onDisk && !w.loading &&
        w.used == CinemaOriginalStreamView._mediaBudget).firstOrNull;
    if (item == null || item.readers != 0) return false;
    final existing = _cache!.takeMatching(item);
    if (existing != null) {
      _windows[_windows.indexOf(item)] = existing;
      _onDisk++;
      return true;
    }
    if (!_cache!.makeSpace(this)) return false;
    final slot = await disk.store(item, item.data);
    if (slot == null) return false;
    if (cancelled || !_windows.contains(item) || item.readers != 0) {
      disk.release(slot, item);
      return false;
    }
    item.offload(disk, slot);
    _onDisk++;
    return true;
  }

  _OriginalMediaWindow get writable => _windows.last;
  int get horizon =>
      min(end, head.end + (_capacity - 1) * CinemaOriginalStreamView._mediaBudget);

  _OriginalMediaWindow? at(
    int offset, {
    bool advance = false,
    int windows = 2,
  }) {
    final index = _windows.indexWhere((window) => window.contains(offset));
    if (index < 0) return null;
    if (!advance) return _windows[index];
    final selectedNow = !_selected;
    _selected = true;
    for (var i = 0; i < index; i++) {
      final previous = _windows[i];
      if (previous.onDisk) _onDisk--;
      _cache?.park(previous, anchor: i == index - 1);
    }
    if (index > 0) _windows.removeRange(0, index);
    final grown = _limit < windows;
    _limit = max(_limit, windows);
    if (index > 0 || grown || selectedNow) _wake();
    return head;
  }

  bool extend() {
    if (_done || _windows.length >= _capacity || writable.end >= end) return false;
    final from = writable.end;
    final limit = min(end, from + CinemaOriginalStreamView._mediaBudget);
    _windows.add(_OriginalMediaWindow(from, limit, true));
    return true;
  }

  Future<void> waitForReader() => (_demand ??= Completer<void>()).future;

  void finish() {
    _done = true;
    for (final window in _windows) {
      window.finish();
    }
    _demand?.complete();
    _demand = null;
  }

  void stop({required bool reuseClient}) {
    if (cancelled) return;
    cancelled = true;
    reader?.cancel();
    _settling?.cancel();
    finish();
    if (_cache case final cache?) {
      cache._active.remove(this);
      for (final block in _windows) {
        cache.park(block, anchor: identical(block, head));
      }
      cache.wake();
    }
    if (!reuseClient) client.close(force: true);
  }
}

// Indexed by original file offset rather than a particular decoder request.
// Chunks become visible while the bounded upstream request is still filling.
class _OriginalMediaWindow {
  _OriginalMediaWindow(this.start, this.end, this.loading)
    : _data = Uint8List(end - start);

  final int start, end;
  Uint8List? _data;
  Uint8List get data => _data!;
  (CinemaMiniReserve, int)? _disk;
  bool get onDisk => _disk != null;
  bool diskReadFailed = false;
  bool get complete {
    if (loading || diskReadFailed || used == 0 || loadedEnd != end) return false;
    if (_disk case (final reserve, final slot)) return reserve.owns(slot, this);
    return true;
  }
  int readers = 0;
  void offload(CinemaMiniReserve reserve, int slot) {
    _disk = (reserve, slot);
    _data = null;
  }
  void retire() {
    if (_disk case (final reserve, final slot)) reserve.release(slot, this);
  }
  bool loading;
  int used = 0;
  Completer<void>? _change;
  int get loadedEnd => start + used;
  bool contains(int pos) => start <= pos && pos < (loading ? end : loadedEnd);

  void append(List<int> chunk, {int from = 0, int? count}) {
    final length = count ?? chunk.length;
    data.setRange(used, used + length, chunk, from);
    used += length;
    _updated();
  }

  void finish() {
    loading = false;
    _updated();
  }

  void _updated() {
    _change?.complete();
    _change = null;
  }

  Future<void> _changed() => (_change ??= Completer<void>()).future;

  Future<void> waitUntil(int position) async {
    while (loading && loadedEnd < position) {
      await _changed();
    }
  }

  Stream<List<int>> read(int position, int limit) async* {
    if (_disk case (final reserve, final slot)) {
      late final Uint8List block;
      try {
        block = await reserve.load(slot, this);
      } on IOException {
        diskReadFailed = true;
        rethrow;
      }
      yield Uint8List.sublistView(block, position - start, min(limit, loadedEnd) - start);
      return;
    }
    while (position < limit) {
      final to = min(limit, loadedEnd);
      if (position < to) {
        yield Uint8List.sublistView(data, position - start, to - start);
        position = to;
      } else if (loading) {
        await _changed();
      } else {
        break;
      }
    }
  }
}
