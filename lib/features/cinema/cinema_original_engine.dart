import 'cinema_bluray.dart';
import 'cinema_cloud_read_hints.dart';
import 'dart:isolate';
import 'cinema_cloud_origin.dart';
import 'cinema_cloud_connection.dart';
import 'cinema_legacy_stream.dart';
import 'cinema_cloud_quark.dart' show CinemaQuarkDrive;
import 'cinema_cloud_prefetch.dart';
import 'cinema_archive_media.dart';
import 'dart:async';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/services/storage/cinema_disk_cache_files.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart' show CancelToken;
import 'cinema_original_match.dart';
import 'cinema_media_routing.dart';
import 'cinema_video_metadata.dart';
import 'cinema_original_stream_view.dart';

/// Only files whose parsed track and remote range were verified separately
/// may enter the non-UHD path. Recheck the same dimensions at open and decode.
bool cinemaVerifiedQuarkSupplement(CloudMedia? media, int width, int height) =>
    media != null && media.service == CinemaQuarkDrive.service &&
    media.supplemental && media.segmented && !media.manualOnly &&
    media.dvProfile != 5 && width >= 240 && height >= 144 &&
    width <= 8192 && height <= 4320 && media.verifiedSize == '$width×$height';

/// RealMedia PROP.duration is expressed in milliseconds. Walk object
/// boundaries so arbitrary text in a tag cannot set the timeline.
Duration? cinemaRealMediaDuration(Uint8List header) {
  if (header.length < 10) return null;
  final bytes = ByteData.sublistView(header);
  if (bytes.getUint32(0) != 0x2e524d46) return null;
  int offset = 0;
  for (var i = 0; i < 128 && offset + 10 <= header.length; i++) {
    final size = bytes.getUint32(offset + 4);
    if (size < 10 || offset + size > header.length) break;
    if (bytes.getUint32(offset) == 0x50524f50 && size >= 50 &&
        bytes.getUint16(offset + 8) == 0) {
      final ms = bytes.getUint32(offset + 30);
      if (ms > 0 && ms <= const Duration(hours: 24).inMilliseconds) {
        return Duration(milliseconds: ms);
      }
      return null;
    }
    offset += size;
  }
  return null;
}

/// Once real bytes arrive, give the demuxer and decoder time to produce a frame,
/// even when the peer connected near the end of the discovery window.
Duration originalStartupTimeout(
  Duration remaining,
  Duration limit, {
  bool decoding = false,
}) {
  final available =
      remaining + (decoding ? const Duration(seconds: 10) : Duration.zero);
  if (available <= Duration.zero) return Duration.zero;
  return available < limit ? available : limit;
}

enum OriginalStartupPhase {
  startingEngine,
  findingNodes,
  requestingVideo,
  readingVideo,
  openingVideo,
}

typedef OriginalStartupEvidence = ({
  bool confirmed4K,
  int mediaBytes,
  Duration readTime,
  Duration readyTime,
  double? mediaMbps,
});

// A cached piece can arrive in one event-loop tick. It is still useful to
// the decoder, but its apparent throughput is weak evidence for switching.
bool originalSustainedSupply(OriginalStartupEvidence sample) =>
    sample.confirmed4K &&
    sample.mediaBytes >= 256 << 10 &&
    sample.readTime >= const Duration(milliseconds: 100) &&
    (sample.mediaMbps ?? 0) > 0 &&
    sample.mediaBytes * 8 >=
        1.3 * sample.mediaMbps! * sample.readTime.inMicroseconds;

/// Confirm sustained underdelivery only after a full read window. A cached
/// burst or a missing duration is not evidence of an unusable peer.
bool originalMeasuredStarvation(OriginalStartupEvidence evidence) =>
    evidence.confirmed4K &&
    evidence.readTime >= const Duration(seconds: 1) &&
    (evidence.mediaMbps ?? 0) > 0 &&
    evidence.mediaBytes * 8 <
        evidence.mediaMbps! * evidence.readTime.inMicroseconds;

/// Allow an early decoder handoff for ordinary-size, verified encodes.
/// A full-disc sized release needs a sustained sample for auto selection.
/// A manual choice is always allowed to build a reserve.
bool originalQuarkQuickStart(OriginalEdition edition) {
  final file = edition.online?.cloud;
  return file != null && file.dvProfile != 5 && file.verifiedSize.isNotEmpty &&
      !file.manualOnly && edition.size > 0 && edition.size <= 32 * 1000000000;
}

/// Allow one more catalogue wave only for a verified, slow, sizeable file.
/// A normal first choice or a restored / pinned edition never pays this delay.
Duration originalQuarkChoiceWindow(OriginalSelection choice, {DateTime? now}) {
  final edition = choice.edition;
  final media = edition.online?.cloud;
  if (media == null || media.manualOnly || media.supplemental) {
    return Duration.zero;
  }
  final at = now ?? DateTime.now();
  if (!media.limitedAt(at)) {
    return originalQuarkQuickStart(edition)
        ? Duration.zero
        : const Duration(milliseconds: 650);
  }
  // The slow sample is taken at discovery. Deduct time already spent on
  // the details screen. Clicking Play must never restart this comparison.
  final elapsed = max(0, at.difference(media.slowAt!).inMilliseconds);
  final single = choice.matches.work.series &&
      choice.matches.work.episode != null && !edition.pack;
  final gb = edition.size / 1000000000;
  final window = gb >= 32 || single && gb >= 5
      ? 2700
      : gb >= 12
      ? 1300
      : 650;
  return Duration(milliseconds: max(0, window - elapsed));
}

/// Called only after normal identity, season, compatibility and supply ranking.
bool originalQuarkReadyInstead(OriginalSelection first, OriginalSelection next) {
  final before = first.edition;
  final candidate = next.edition;
  final media = candidate.online?.cloud;
  if ((!before.bluRay1080 && candidate.bluRay1080) ||
      first.matches.work.key != next.matches.work.key ||
      before.hash == candidate.hash ||
      media == null || media.supplemental ||
      !originalQuarkQuickStart(candidate)) {
    return false;
  }
  if (!media.limitedAt(DateTime.now())) return true;
  return !candidate.pack && !before.pack && before.size > 0 &&
      candidate.size * 4 <= before.size * 3;
}

/// Reserve is measured in seconds of actual video, not wall-clock time.
/// A 256 KiB handoff is enough to start decoding but can be shorter than
/// the normal starvation test. Only use it with independent slow-link evidence.
int originalCloudReserveSeconds(
  OriginalStartupEvidence? evidence, {
  required bool manual,
  required bool segmented,
  required int bufferBytes,
  bool limited = false,
}) {
  if (!manual ||
      !segmented ||
      evidence == null ||
      !evidence.confirmed4K ||
      evidence.mediaBytes < 64 << 10) {
    return 0;
  }
  final rate = evidence.mediaMbps ?? 0;
  if (!rate.isFinite || rate <= 0 || bufferBytes < rate * 125000 * 15) {
    return 0;
  }
  final shortSlowRead = limited &&
      evidence.readTime >= const Duration(milliseconds: 350) &&
      evidence.mediaBytes * 8 < rate * evidence.readTime.inMicroseconds;
  if (!shortSlowRead && !originalMeasuredStarvation(evidence)) return 0;
  if (rate < 25) return limited ? (rate < 16 ? 4 : 7) : 0;
  return 12;
}

/// A long user seek only needs a short runway to resume. Once the playback
/// clock advances at the destination, restore the normal underrun threshold.
class OriginalCloudSeekBuffer {
  OriginalCloudSeekBuffer(this.reserve, this._set);
  final int reserve;
  final Future<void> Function(int seconds) _set;
  int _revision = 0;
  Duration? _target;

  // The first frame and a seek should not pay the full underrun reserve.
  // mpv still refills to the larger watermark if playback actually stalls.
  static int runway(int reserve) => reserve >= 7 ? 2 : 1;

  Future<void> prime([Duration start = Duration.zero]) async {
    if (_closed || reserve <= runway(reserve)) return;
    final revision = ++_revision;
    await _apply(runway(reserve));
    if (!_closed && revision == _revision) _arm(start);
  }

  void _arm(Duration target) {
    _target = target;
    _fallback?.cancel();
    _fallback = Timer(const Duration(seconds: 45), _restore);
  }
  bool _closed = false;

  Timer? _fallback;
  Future<void> _writes = Future.value();

  Future<void> _apply(int value) {
    final revision = _revision;
    return _writes = _writes.then((_) async {
      if (_closed || revision != _revision) return;
      try {
        await _set(value).timeout(const Duration(milliseconds: 500));
      } catch (_) {
        // An older backend can reject this optional property.
        return;
      }
    });
  }

  void _restore() {
    _fallback?.cancel();
    _target = null;
    unawaited(_apply(reserve));
  }

  Future<void> seek(Duration target, Future<void> Function(Duration) jump) async {
    if (_closed) return;
    if (reserve <= runway(reserve)) {
      await jump(target);
      return;
    }
    final revision = ++_revision;
    _fallback?.cancel();
    _target = null;
    await _apply(runway(reserve));
    if (_closed || revision != _revision) return;
    try {
      await jump(target);
      if (_closed || revision != _revision) return;
      _arm(target);
    } catch (_) {
      if (!_closed && revision == _revision) {
        _target = null;
        await _apply(reserve);
      }
      rethrow;
    }
  }

  void progressed(Duration position) {
    final target = _target;
    if (target == null || _closed) return;
    final ahead = (position - target).inMilliseconds;
    if (ahead < 350 || ahead > 5000) return;
    _restore();
  }

  void close() {
    _fallback?.cancel();
    _closed = true;
    _target = null;
  }
}

typedef OriginalPeerSnapshot = ({
  int active,
  int seeders,
  int available,
  double mbps,
});

/// Startup diagnostics contain only counters and fixed phases, never signed URLs.
typedef OriginalMiniStartup = ({
  String phase,
  String outcome,
  int elapsedMs,
  int headBytes,
  int retries,
  int renewals,
  bool exhausted,
});

/// Keep local callers' format-error contract, but let the Mini distinguish
/// an expired read budget from a file that actually failed validation.
class OriginalReadDeadline extends FormatException {
  const OriginalReadDeadline() : super('节点尚未送达本集视频');
}

/// Only report measured track metadata. Errors from readers can contain
/// private loopback playback URLs and must never be interpolated into logs.
class OriginalVideoRejected extends FormatException {
  const OriginalVideoRejected(this.video) : super('本机无法播放此版本的实测格式');
  final CinemaVideoMetadata video;
  String get diagnostic {
    final name = video.codec.toUpperCase();
    final codec =
        const {'HEVC', 'H.265', 'H.264', 'AVC', 'AV1', 'VP9'}.contains(name)
        ? name
        : 'unknown';
    final reason = video.width < 3840 && video.height < 2160
        ? 'below-uhd'
        : 'unsupported-format';
    return 'reason=$reason codec=$codec size=${video.width}x${video.height}';
  }
}

class OriginalStream {
  OriginalStream(
    this.originalUrl,
    this.headers,
    this.file,
    this._release, {
    OriginalStartupEvidence? startup,
    this.archive,
    this.miniMode,
    this.miniOffset,
    this.miniRead,
    this.miniSlowIndex,
    this.miniAhead,
    this.miniSupply,
    this.miniInterrupted,
    this.miniSharedInput = false,
    Duration? containerDuration,
  }) : _startup = startup, _duration = containerDuration;
  final CinemaRangeOrigin? archive;
  final Duration? miniOffset;
  final OriginalReadActivity Function()? miniRead;
  final bool Function()? miniSlowIndex;
  final Stream<int>? miniAhead;
  final String? Function(bool waiting)? miniSupply;
  void enableMiniReserve(Future<int> Function() freeBytes) =>
      _view?.enableMiniReserve(freeBytes);
  int get servedLength => _view?.servedLength ?? file.length;
  int get miniAheadBytes => _view?.miniAheadBytes ?? 0;
  int get miniReusedBytes => _view?.miniReusedBytes ?? 0;
  int get miniDiskBytes => _view?.miniDiskBytes ?? 0;
  int get miniReadLanes => _view?.miniReadLanes ?? 0;
  String get miniReadState => _view?.miniReadState ?? 'inactive';
  // A confirmed lost Mini lease can precede decoder starvation by tens
  // of seconds. Normal close, pause and seeks do not emit this signal.
  final Future<void>? miniInterrupted;
  final bool miniSharedInput;
  OriginalStartupEvidence? _startup;
  final String? miniMode;
  OriginalStartupEvidence? get startup => _startup;
  ({int bytes, Duration elapsed})? _startupSample;
  Duration? _duration;
  Duration? get containerDuration => _duration;
  bool _measurePayload = false;
  bool _allowBluRay = false;
  bool _eligibleTrack(CinemaVideoMetadata metadata) =>
      cinemaUhdFrame(metadata.width, metadata.height) ||
      _allowBluRay && cinemaBluRayFrame(metadata.width, metadata.height);
  Duration _resumeAt = Duration.zero;
  bool _allowSlow = false;
  void Function(OriginalMiniStartup)? _miniStartup;
  bool Function(CinemaVideoMetadata)? _acceptsHeader;
  final Uri originalUrl;
  CinemaOriginalStreamView? _view;
  CinemaLegacyStream? _legacy;
  Uri get url => _legacy?.url ?? _view?.url ?? originalUrl;
  bool get hasPrimedMedia => _view != null || miniMode != null;
  bool get slowDecoderIndex => _view?.slowDecoderIndex ?? miniSlowIndex?.call() ?? false;
  int? get firstPayloadMs => _view?.firstPayloadMs;
  OriginalReadActivity? get readActivity => _view?.readActivity ?? miniRead?.call();

  /// Cloud streams have no engine-owned file handle. A new loopback view
  /// retains the same immutable grant without borrowing the playing socket.
  Future<OriginalStream?> forkCloudSeek() async {
    if (_closed || _legacy != null || archive is! CloudOrigin) return null;
    final view = await _view?.forkCloudSeek();
    if (view == null) return null;
    if (_closed) {
      await view.close();
      return null;
    }
    return OriginalStream(originalUrl, headers, file, () async {},
        archive: archive, containerDuration: _duration, startup: _startup)
      .._view = view;
  }
  final Map<String, String> headers;
  final OriginalFile file;
  final Future<void> Function() _release;
  bool _closed = false;
  void Function()? _firstBytes;
  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      try {
        try {
          await _legacy?.close();
        } finally {
          await _view?.close();
        }
      } finally {
        await _release();
      }
    }
  }
}

class CinemaOriginalEngine {
  CinemaOriginalEngine({String? host}) : _overrideHost = host;
  static final instance = CinemaOriginalEngine();
  final String? _overrideHost;
  String get helper =>
      _overrideHost ??
      (Platform.isAndroid
          ? NakuDevice.originalHost ?? ''
          : File(Platform.resolvedExecutable).parent.parent.uri
                .resolve('Helpers/NakuOriginalHost')
                .toFilePath());
  bool get available =>
      (Platform.isMacOS || Platform.isAndroid) &&
      helper.isNotEmpty &&
      File(helper).existsSync();
  final _refs = <String, int>{};
  // File membership belongs to the infohash. Consecutive episodes can use
  // it after re-registering the torrent; peer health is checked per playback.
  final _manifests = <String, List<OriginalFile>>{};

  /// Read-only metadata already obtained during a user-initiated playback.
  /// Detail searches must never start the engine or add a torrent.
  List<OriginalFile>? cachedManifest(String hash) =>
      _manifests[hash.toLowerCase()];
  final _healthy = <(int, String), ({DateTime at, Duration ready})>{};

  final _starved = <(int, String), DateTime>{};

  (int, String) _supplyKey(OriginalSelection choice) => (
    CinemaMediaNetwork.instance.revision,
    _key(choice.matches, choice.edition),
  );

  bool _recentlyStarved(OriginalSelection choice, DateTime now) {
    final at = _starved[_supplyKey(choice)];
    return at != null && now.difference(at) < const Duration(minutes: 2);
  }

  void noteStarvation(OriginalSelection choice) {
    final key = _supplyKey(choice);
    _healthy.remove(key);
    _starved.remove(key);
    if (_starved.length >= 64) _starved.remove(_starved.keys.first);
    _starved[key] = DateTime.now();
  }

  /// Use the local engine's live counters for diagnosis only. Traffic for
  /// other pieces is not the same thing as playable data at the read head.
  Future<OriginalPeerSnapshot?> peerSnapshot(OriginalEdition edition) async {
    final hash = edition.hash.toLowerCase();
    if (!_refs.containsKey(hash)) return null;
    try {
      final data = await _post('/torrents', {'action': 'get', 'hash': hash});
      if (data is! Map || data['hash']?.toString().toLowerCase() != hash ||
          !_refs.containsKey(hash)) {
        return null;
      }
      int count(String name) => (data[name] as num?)?.toInt() ?? 0;
      return (
        active: count('active_peers'),
        seeders: count('connected_seeders'),
        available: count('total_peers'),
        mbps: count('download_speed') * 8 / 1000000,
      );
    } catch (_) {
      return null;
    }
  }

  final _changes = <String, Future<void>>{};
  final _tracks = <String, CinemaVideoMetadata>{};
  Process? _process;
  Directory? _dir;
  HttpClient? _client;
  Uri? _base;
  final _random = Random.secure();
  String _auth = '';
  Future<void>? _boot;
  Future<void>? _stopping;
  Timer? _idle;
  int _users = 0;
  String _key(OriginalMatches m, OriginalEdition e) =>
      '${m.work.key}/${e.hash}';
  CinemaVideoMetadata? measured(OriginalMatches m, OriginalEdition e) =>
      _tracks[_key(m, e)];
  OriginalSelection? preferred(
    OriginalMatches? matches, {
    Set<String> excluding = const {},
    String preferredHash = '',
    int Function(OriginalEdition)? historyRank,
    int Function(OriginalEdition)? compatibility,
    bool Function(CinemaVideoMetadata)? acceptsMeasured,
  }) {
    if (matches == null) return null;
    OriginalEdition? best;
    final now = DateTime.now();
    // Several shares may lead to the same slow object. Prefer a genuinely
    // different file after a supply failure. Keep every mirror selectable.
    final dryClouds = <CloudMedia>[
      if (excluding.isNotEmpty)
        for (final e in matches.editions)
          if (excluding.contains(e.hash) &&
              _recentlyStarved((matches: matches, edition: e), now))
            ?e.online?.cloud,
    ];
    for (final edition in matches.editions) {
      if (excluding.contains(edition.hash)) continue;
      final media = edition.online?.cloud;
      if (edition.online?.supplemental == true) continue;
      if (media != null &&
          media.service == CinemaQuarkDrive.service &&
          (media.length != edition.size || !CinemaQuarkDrive.acceptsMedia(media))) {
        continue;
      }
      if (edition.online?.cloud?.manualOnly == true &&
          preferredHash != edition.hash) {
        continue;
      }
      final video = measured(matches, edition);
      if (video != null && !edition.acceptsOriginalFrame(video.width, video.height)) {
        continue;
      }
      if (preferredHash.isNotEmpty && edition.hash == preferredHash) {
        return (matches: matches, edition: edition);
      }
      if (video != null && acceptsMeasured != null && !acceptsMeasured(video)) {
        continue;
      }
      final rank = compatibility?.call(edition) ?? 0;
      if (rank < 0) continue;
      if (best == null) {
        best = edition;
        continue;
      }
      final bestRank = compatibility?.call(best) ?? 0;
      // A recent dry read demotes just this file on this network. It
      // never removes the last candidate or overrides an explicit choice.
      int penalty(OriginalEdition e) {
        if (_recentlyStarved((matches: matches, edition: e), now)) return 3;
        final file = e.online?.cloud;
        if (file == null || !file.limitedAt(now)) return 0;
        return dryClouds.any(file.likelySamePayload) ? 2 : 1;
      }
      // Avoid the non-backwards-compatible base layer on the Mac's
      // automatic route. Explicit selections stay available above.
      int colorRisk(OriginalEdition e) => Platform.isMacOS &&
              !const bool.fromEnvironment('NAKU_MINI') &&
              e.online?.cloud != null &&
              (measured(matches, e)?.dvProfile ?? e.online?.cloud?.dvProfile) == 5
          ? 1 : 0;
      var comparison = colorRisk(edition).compareTo(colorRisk(best));
      // Exclude incompatible tracks first. Within the safe candidates do
      // not let extra seeds, history or a warm 1080p read outrank UHD.
      if (comparison == 0 && edition.bluRay1080 != best.bluRay1080) {
        comparison = edition.bluRay1080 ? 1 : -1;
      }
      if (comparison == 0) comparison = penalty(edition).compareTo(penalty(best));
      if (comparison == 0) comparison = rank.compareTo(bestRank);
      if (comparison == 0 && historyRank != null) {
        comparison = historyRank(edition).compareTo(historyRank(best));
      }
      if (comparison == 0 && compatibility != null) {
        comparison = (edition.seeds == 0 ? 1 : 0).compareTo(
          best.seeds == 0 ? 1 : 0,
        );
      }
      if (comparison == 0) {
        Duration? ready(OriginalEdition e) {
          final sample = _healthy[_supplyKey((matches: matches, edition: e))];
          return sample != null &&
                  now.difference(sample.at) < const Duration(minutes: 10)
              ? sample.ready
              : null;
        }

        final measuredReady = ready(edition), previousReady = ready(best);
        if (measuredReady != null || previousReady != null) {
          comparison = measuredReady == null
              ? 1
              : previousReady == null
              ? -1
              : measuredReady.compareTo(previousReady);
        }
      }
      // Try a matched cloud file before an unmeasured swarm. A pinned
      // version, measured results and recent failures all take priority.
      if (comparison == 0) {
        int cloudRank(OriginalEdition item) => item.transport == OriginalTransport.cloud ? 0 : 1;
        comparison = cloudRank(edition).compareTo(cloudRank(best));
      }
      // A verified cloud member is one episode, never the season total.
      // Comparing pack sizes (including torrents) would favour incomplete packs.
      bool singleEpisode(OriginalEdition e) {
        final file = e.online?.cloud;
        return file != null && file.segmented && !file.manualOnly &&
            file.verifiedSize.isNotEmpty && !e.pack && e.size > 0;
      }
      if (comparison == 0 &&
          edition.online?.cloud != null && best.online?.cloud != null) {
        final verified = edition.online!.cloud!.verifiedSize.isNotEmpty;
        final previous = best.online!.cloud!.verifiedSize.isNotEmpty;
        if (verified != previous) comparison = verified ? -1 : 1;
        if (comparison == 0 && matches.work.show == null &&
            (!matches.work.series ||
             matches.work.episode != null && singleEpisode(edition) && singleEpisode(best))) {
          comparison = edition.size.compareTo(best.size);
        }
      }
      if (comparison == 0) comparison = edition.compareAvailability(best);
      if (comparison < 0) best = edition;
    }
    return best == null ? null : (matches: matches, edition: best);
  }

  OriginalSelection? alternate(
    OriginalSelection primary, {
    Set<String> excluding = const {},
    int Function(OriginalEdition)? compatibility,
    bool Function(CinemaVideoMetadata)? acceptsMeasured,
  }) {
    final first = primary.edition;
    final skipped = {...excluding, first.hash};
    // A compact, well-seeded encode can sustain playback when a large remux
    // has delivered its header but stalls. Never compare season-pack sizes.
    if (!first.pack && first.size > 0) {
      final preferredRank = compatibility?.call(first) ?? 0;
      final compact = preferred(
        primary.matches,
        compatibility: compatibility,
        acceptsMeasured: acceptsMeasured,
        excluding: {
          ...skipped,
          for (final e in primary.matches.editions)
            if (e.pack ||
                (!first.bluRay1080 && e.bluRay1080) ||
                e.size <= 0 ||
                e.size * 2 > first.size ||
                // Popular listings can vastly overstate actual connections.
                // Let a smaller encode with its own swarm enter the race.
                e.seeds < min(12, max(1, (first.seeds + 1) ~/ 2)) ||
                (compatibility?.call(e) ?? 0) > preferredRank)
              e.hash,
        },
      );
      if (compact != null && !_recentlyStarved(compact, DateTime.now())) {
        return compact;
      }
    }
    return preferred(
      primary.matches,
      excluding: skipped,
      compatibility: compatibility,
      acceptsMeasured: acceptsMeasured,
    );
  }

  void record(OriginalMatches m, OriginalEdition e, CinemaVideoMetadata v) {
    if (v.width <= 0 || v.height <= 0) return;
    if (_tracks.length >= 160) _tracks.remove(_tracks.keys.first);
    _tracks[_key(m, e)] = v;
  }

  Future<void> _start() async {
    await _stopping;
    if (_process != null && _base != null && _boot == null) return;
    await (_boot ??= _launch().whenComplete(() => _boot = null));
  }

  static Future<bool> _hasPeerIPv6() async {
    if (!Platform.isMacOS) return false;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv6,
      ).timeout(const Duration(milliseconds: 350));
      // Only attempt dual stack on a globally addressed interface.
      return interfaces.any((nic) => nic.addresses.any((addr) =>
          addr.type == InternetAddressType.IPv6 &&
          (addr.rawAddress.first & 0xe0) == 0x20));
    } on Exception {
      return false;
    }
  }

  Future<void> _launch() async {
    if (!available) throw const FormatException('本机原画引擎不可用');
    final dual = await _hasPeerIPv6();
    try {
      await _launchWithPolicy(dual);
    } on Exception {
      if (!dual || _users == 0) rethrow;
      await _launchWithPolicy(false);
    }
  }

  Future<void> _launchWithPolicy(bool dual) async {
    final root = _dir = await CinemaDiskCacheFiles.instance.openOriginal();
    try {
      final secret = base64Url.encode(
        List.generate(32, (_) => _random.nextInt(256)),
      );
      _auth = 'Basic ${base64.encode(utf8.encode('naku:$secret'))}';
      await File(
        '${root.path}/accs.db',
      ).writeAsString(jsonEncode({'naku': secret}), flush: true);
      final disk = await Directory('${root.path}/cache').create();
      // Configure the fresh, private session BEFORE creating the peer
      // client. Changing settings after boot tears down its DHT sockets.
      final policy = <String, Object>{
        'StoreSettingsInJson': true,
        'UseDisk': true,
        'CacheSize': (const bool.fromEnvironment('NAKU_MINI') ? 768 : 128) << 20,
        'PreloadCache': 4,
        'ReaderReadAHead': 85,
        'TorrentsSavePath': disk.path,
        'RemoveCacheOnDrop': true,
        'DisableUpload': true,
        'DisableUPNP': true,
        'EnableDLNA': false,
        'EnableLPD': false,
        'EnableBonjour': false,
        'EnableIPv6': dual,
        'TrackTimecode': false,
        'ConnectionsLimit': 45,
        'TorrentDisconnectTimeout': 30,
        'RetrackersMode': 0,
        'DefaultTrackers': '',
        'TrackersListURL': '',
        'ResponsiveMode': true,
      };
      await File('${root.path}/settings.json').writeAsString(
        jsonEncode({'BitTorr': policy}), flush: true,
      );
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
          port = socket.port;
      await socket.close();
      _base = Uri.parse('http://127.0.0.1:$port');
      _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2)
        ..findProxy = (_) => 'DIRECT';
      final proc = _process = await Process.start(helper, [
        '--ip',
        '127.0.0.1',
        '--port',
        '$port',
        '--httpauth',
        '--torrentaddr',
        dual ? ':0' : '0.0.0.0:0',
        '--path',
        root.path,
      ]);
      unawaited(proc.stdout.drain<void>());
      unawaited(proc.stderr.drain<void>());
      var exited = false;
      unawaited(
        proc.exitCode.then((_) {
          exited = true;
          if (identical(_process, proc)) {
            _process = null;
            _client?.close(force: true);
            _client = null;
            _base = null;
            unawaited(_remove(root));
          }
        }),
      );
      Map? settings;
      final end = DateTime.now().add(const Duration(seconds: 8));
      while (!exited && DateTime.now().isBefore(end)) {
        try {
          settings = await _post('/settings', {'action': 'get'}) as Map;
          break;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 90));
        }
      }
      if (settings == null) throw const FormatException('本机原画引擎启动超时');
      // A helper that predates JSON bootstrap can still apply the same
      // policy through its authenticated settings endpoint.
      bool configured(Map values) => policy.entries.every((entry) =>
          entry.key == 'DefaultTrackers' || entry.key == 'TrackersListURL' ||
          values[entry.key] == entry.value);
      if (!configured(settings)) {
        await _post('/settings', {
          'action': 'set',
          'sets': {...settings, ...policy},
        });
        final checked = await _post('/settings', {'action': 'get'});
        if (checked is! Map || !configured(checked)) {
          throw const FormatException('本机缓存未就绪');
        }
      }
    } catch (_) {
      await _stop();
      rethrow;
    }
  }

  Future<dynamic> _post(String path, Map<String, dynamic> data) async {
    final client = _client, base = _base;
    if (client == null || base == null) throw const FormatException('原画引擎已关闭');
    final req = await client
        .postUrl(base.resolve(path))
        .timeout(const Duration(seconds: 3));
    req.followRedirects = false;
    req.headers.set('Authorization', _auth);
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode(data)));
    final deadline = Timer(
      const Duration(seconds: 5),
      () => req.abort(TimeoutException('原画引擎响应超时')),
    );
    try {
      final rsp = await req.close();
      if (rsp.statusCode != 200) {
        await rsp.drain<void>();
        throw const FormatException('原画引擎未能读取资源');
      }
      final b = BytesBuilder(copy: false);
      await for (final c in rsp) {
        if (b.length + c.length > 4 << 20) {
          throw const FormatException('种子清单过大');
        }
        b.add(c);
      }
      return b.isEmpty ? null : jsonDecode(utf8.decode(b.takeBytes()));
    } finally {
      deadline.cancel();
    }
  }

  Future<void> _serial(String hash, Future<void> Function() action) {
    final prior = _changes[hash] ?? Future<void>.value();
    final f = prior.then((_) => action(), onError: (_) => action());
    _changes[hash] = f;
    f.then<void>(
      (_) {
        if (identical(_changes[hash], f)) _changes.remove(hash);
      },
      onError: (_) {
        if (identical(_changes[hash], f)) _changes.remove(hash);
      },
    );
    return f;
  }

  Future<OriginalStream> open(
    OriginalMatches matches,
    OriginalEdition edition, {
    required CancelToken cancel,
    Duration budget = const Duration(seconds: 15),
    void Function()? onMetadataRequested,
  }) async {
    if (edition.online case final web?) {
      if (web.kind == OriginalTransport.cloud) {
        final media = web.cloud;
        if (media == null || cancel.isCancelled || media.id != web.uri ||
            media.length != edition.size || media.length <= 0 ||
            (media.service == CinemaQuarkDrive.service &&
                !CinemaQuarkDrive.acceptsMedia(media))) {
          throw const FormatException('网盘原文件不可用');
        }
        return OriginalStream(
          media.id, const {}, OriginalFile(0, edition.name, media.length),
          () async {}, archive: CloudOrigin(media),
        );
      }
      if (web.kind != OriginalTransport.archive ||
          cancel.isCancelled ||
          web.seconds <= 0) {
        throw const FormatException('原画文件未验证');
      }
      return OriginalStream(
        web.uri,
        const {},
        OriginalFile(0, edition.name, edition.size),
        () async {},
        archive: CinemaArchiveOrigin(web.uri, edition.size),
        containerDuration: Duration(seconds: web.seconds),
      );
    }
    _idle?.cancel();
    _users++;
    final hash = edition.hash;
    var held = false;
    Future<void> release() async {
      if (held) {
        held = false;
        await _serial(hash, () async {
          final n = (_refs[hash] ?? 1) - 1;
          if (n > 0) {
            _refs[hash] = n;
            return;
          }
          _refs.remove(hash);
          try {
            await _post('/torrents', {'action': 'drop', 'hash': hash});
          } catch (_) {}
        });
      }
      if (--_users == 0) {
        _idle = Timer(const Duration(seconds: 3), () {
          if (_users == 0) {
            _stopping = _stop().whenComplete(() => _stopping = null);
          }
        });
      }
    }

    void check() {
      if (cancel.isCancelled) throw const FormatException('原画准备已取消');
    }

    try {
      await _start();
      check();
      await _serial(hash, () async {
        check();
        final prior = _refs[hash] ?? 0;
        _refs[hash] = prior + 1;
        held = true;
        if (prior == 0) {
          await _post('/torrents', {
            'action': 'add',
            'link': edition.magnet,
            'save_to_db': false,
          });
        }
      });
      check();
      onMetadataRequested?.call();
      final cached = _manifests[hash];
      if (cached != null) {
        final file = originalMainFile(matches.work, edition, cached);
        if (file != null) {
          return OriginalStream(
            _base!.resolve('/play/$hash/${file.id}'),
            const {},
            file,
            release,
          );
        }
      }
      final watch = Stopwatch()..start();
      while (watch.elapsed < budget) {
        check();
        final info = await _post('/torrents', {'action': 'get', 'hash': hash});
        check();
        if (info is Map &&
            info['hash']?.toString().toLowerCase() == hash &&
            info['file_stats'] is List) {
          final rows = (info['file_stats'] as List).whereType<Map>();
          if (rows.isNotEmpty) {
            final files = [
              for (final r in rows)
                if (r['id'] is int && r['path'] is String && r['length'] is int)
                  OriginalFile(r['id'], r['path'], r['length']),
            ];
            if (files.isNotEmpty && files.length <= 400) {
              if (_manifests.length >= 32) {
                _manifests.remove(_manifests.keys.first);
              }
              _manifests[hash] = List.unmodifiable(files);
            }
            final file = originalMainFile(matches.work, edition, files);
            if (file == null) throw const FormatException('此版本没有能确认的正片或集数');
            // The engine's playback-only endpoint serves active local torrents.
            // MPV owns its Range connections and never receives the control password.
            final uri = _base!.resolve('/play/$hash/${file.id}');
            return OriginalStream(uri, const {}, file, release);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 240));
      }
      throw const FormatException('该版本暂时没有可用节点');
    } catch (_) {
      await release();
      rethrow;
    }
  }

  /// Metadata and seed counts cannot establish that a peer has the selected
  /// episode's first piece. Keep its lease alive when handing it to the player.
  Future<({OriginalSelection selection, OriginalStream stream})> openPlayable(
    OriginalSelection first, {
    required CancelToken cancel,
    OriginalSelection? alternate,
    Duration hedge = const Duration(seconds: 2),
    Duration progressGrace = Duration.zero,
    Duration minimumReadBudget = Duration.zero,
    Duration budget = const Duration(seconds: 18),
    Duration resumeAt = Duration.zero,
    bool measurePayload = false,
    bool allowSlow = false,
    bool Function(CinemaVideoMetadata)? acceptsVideo,
    void Function(OriginalSelection)? onFailure,
    void Function()? onFirstBytes,
    void Function(OriginalMiniStartup)? miniStartup,
    void Function(OriginalStartupPhase)? onStage,
  }) async {
    final choices = [
      first,
      if (alternate != null && alternate.edition.hash != first.edition.hash)
        alternate,
    ];
    final result =
        Completer<({OriginalSelection selection, OriginalStream stream})>();
    final tokens = <CancelToken>[];
    final clock = Stopwatch()..start();
    var readDeadline = budget;
    var finished = 0;
    var receivedPayload = false;
    final active = <String, OriginalStartupPhase>{};
    OriginalStartupPhase? reported;
    void report() {
      if (onStage == null ||
          result.isCompleted ||
          cancel.isCancelled ||
          active.isEmpty) {
        return;
      }
      // A hedged read can fail while the other rendition is still connecting.
      // Report the furthest *live* candidate, without keeping its stale status.
      final stage = active.values.reduce((a, b) => a.index >= b.index ? a : b);
      if (reported == stage) return;
      reported = stage;
      onStage(stage);
    }

    void stageFor(OriginalSelection choice, OriginalStartupPhase stage) {
      if (onStage == null) return;
      active[choice.edition.hash] = stage;
      report();
    }

    void fail(Object error) {
      if (!result.isCompleted) result.completeError(error);
    }

    Future<void> tryNext() async {
      if (result.isCompleted || tokens.length >= choices.length) return;
      final choice = choices[tokens.length];
      final token = CancelToken();
      tokens.add(token);
      OriginalStream? lease;
      var keep = false;
      try {
        stageFor(choice, OriginalStartupPhase.startingEngine);
        lease = await open(
          choice.matches,
          choice.edition,
          cancel: token,
          budget: budget - clock.elapsed,
          onMetadataRequested: onStage == null
              ? null
              : () => stageFor(choice, OriginalStartupPhase.findingNodes),
        );
        if (result.isCompleted || token.isCancelled) return;
        // A slow cold start and peer discovery can consume most of the
        // connection budget. Reserve one bounded read window only after a
        // playable file has been selected, never for an idle swarm.
        if (minimumReadBudget > Duration.zero && clock.elapsed < budget) {
          final floor = clock.elapsed + minimumReadBudget;
          if (floor > readDeadline) readDeadline = floor;
        }
        stageFor(choice, OriginalStartupPhase.requestingVideo);
        lease._firstBytes = () {
          if (result.isCompleted || cancel.isCancelled || token.isCancelled) {
            return;
          }
          stageFor(choice, OriginalStartupPhase.readingVideo);
          receivedPayload = true;
          onFirstBytes?.call();
        };
        lease._measurePayload = measurePayload || lease.archive!=null;
        lease._allowBluRay = choice.edition.bluRay1080;
        lease._resumeAt = resumeAt;
        lease._allowSlow = allowSlow;
        lease._miniStartup = miniStartup;
        lease._acceptsHeader = acceptsVideo;
        final video = await readOriginalHead(
          lease,
          token,
          readDeadline + progressGrace - clock.elapsed,
        );
        if (result.isCompleted || token.isCancelled) return;
        lease._acceptsHeader = null;
        if (video != null) {
          record(choice.matches, choice.edition, video);
          if (lease._allowBluRay && !lease._eligibleTrack(video) ||
              acceptsVideo != null && !acceptsVideo(video)) {
            throw OriginalVideoRejected(video);
          }
        }
        final duration = lease._duration;
        final sample = lease._startupSample;
        lease._startup = (
          confirmed4K:
              video != null && cinemaUhdFrame(video.width, video.height),
          mediaBytes: sample?.bytes ?? 0,
          readTime: sample?.elapsed ?? Duration.zero,
          readyTime: clock.elapsed,
          mediaMbps: duration == null
              ? null
              : lease.file.length * 8 / duration.inMicroseconds,
        );
        if (measurePayload &&
            !allowSlow &&
            originalMeasuredStarvation(lease._startup!)) {
          final evidence = lease._startup!;
          throw OriginalSupplyTooSlow(
            evidence.mediaBytes,
            evidence.readTime,
            evidence.mediaMbps!,
          );
        }
        if (lease.archive != null) {
          final evidence = lease._startup!;
          final supplemental = video != null && cinemaVerifiedQuarkSupplement(
            choice.edition.online?.cloud, video.width, video.height,
          );
          final disc = video != null && lease._allowBluRay &&
              cinemaBluRayFrame(video.width, video.height);
          if ((!evidence.confirmed4K && !disc && !supplemental) ||
              lease._view == null ||
              evidence.mediaBytes < 64 << 10) {
            throw const FormatException('未确认原画视频轨或有效视频数据');
          }
          if (!allowSlow &&
              evidence.mediaMbps != null &&
              evidence.mediaBytes * 8 <
                  evidence.mediaMbps! *
                      1.3 *
                      evidence.readTime.inMicroseconds) {
            throw OriginalSupplyTooSlow(
              evidence.mediaBytes,
              evidence.readTime,
              evidence.mediaMbps!,
            );
          }
        }
        final legacyDuration = lease.containerDuration;
        if (Platform.isMacOS && legacyDuration != null &&
            choice.edition.online?.cloud?.supplemental == true &&
            lease.url.path.endsWith('/video.rmvb')) {
          final local = await CinemaLegacyStream.open(lease.url, legacyDuration);
          if (token.isCancelled || result.isCompleted || lease._closed) {
            await local.close();
            return;
          }
          lease._legacy = local;
        }
        if (originalSustainedSupply(lease._startup!)) {
          _starved.remove(_supplyKey(choice));
          if (_healthy.length >= 64) _healthy.remove(_healthy.keys.first);
          _healthy[_supplyKey(choice)] = (
            at: DateTime.now(),
            ready: clock.elapsed,
          );
        }
        stageFor(choice, OriginalStartupPhase.openingVideo);
        keep = true;
        result.complete((selection: choice, stream: lease));
      } catch (error) {
        if (error is OriginalSupplyTooSlow && !token.isCancelled && !cancel.isCancelled) {
          noteStarvation(choice);
        }
        active.remove(choice.edition.hash);
        report();
        if (!result.isCompleted && !token.isCancelled) onFailure?.call(choice);
        finished++;
        if (finished == choices.length) {
          fail(error);
        } else if (!result.isCompleted) {
          unawaited(tryNext());
        }
      } finally {
        if (!keep) await lease?.close();
      }
    }

    if (cancel.isCancelled) throw const FormatException('原画准备已取消');
    unawaited(
      cancel.whenCancel.then((_) => fail(const FormatException('原画准备已取消'))),
    );
    void expire() {
      if (!result.isCompleted) {
        for (final choice in choices.take(tokens.length)) {
          onFailure?.call(choice);
        }
        fail(const OriginalReadDeadline());
      }
    }

    Timer? extended;
    void checkDeadline() {
      if (result.isCompleted) return;
      final remaining =
          readDeadline + (receivedPayload ? progressGrace : Duration.zero) -
          clock.elapsed;
      if (remaining > Duration.zero) {
        extended = Timer(remaining, checkDeadline);
      } else {
        expire();
      }
    }

    final deadline = Timer(budget, checkDeadline);
    final backup = choices.length > 1 ? Timer(hedge, tryNext) : null;
    unawaited(tryNext());
    try {
      return await result.future;
    } finally {
      deadline.cancel();
      extended?.cancel();
      backup?.cancel();
      for (final token in tokens) {
        token.cancel('原画起播选择结束');
      }
    }
  }

  Future<CinemaVideoMetadata?> readOriginalHead(
    OriginalStream stream,
    CancelToken cancel,
    Duration remaining,
  ) async {
    if (cancel.isCancelled) {
      throw const FormatException('原画首段等待结束');
    }
    if (remaining <= Duration.zero) throw const OriginalReadDeadline();
    final readClock = Stopwatch()..start();
    final client =
        stream.archive?.client() ?? (HttpClient()..findProxy = (_) => 'DIRECT');
    final timer = Timer(remaining, () => client.close(force: true));
    final site = stream.archive;
    final mini = stream._miniStartup != null && site is CloudOrigin &&
        site.file.segmented;
    var phase = 'header';
    var contiguous = 0, retries = 0, renewals = 0;
    var exhausted = false;
    void trace(String outcome) {
      if (!mini) return;
      stream._miniStartup?.call((
        phase: phase,
        outcome: outcome,
        elapsedMs: readClock.elapsedMilliseconds,
        headBytes: contiguous,
        retries: retries,
        renewals: renewals,
        exhausted: exhausted,
      ));
    }
    unawaited(cancel.whenCancel.then((_) => client.close(force: true)));
    try {
      // Keep the alternate live while the winner starts delivering consecutive
      // media data. A Matroska tracks header alone does not feed the decoder.
      final n = min(384 * 1024, stream.file.length);
      if (n < 1) throw const FormatException('原画文件为空');
      final origin = stream.archive;
      // A TV may select a directory hit before the optional probe completes.
      // Give it the same bounded parallel header reads as a verified file;
      // video track, format and real payload checks still run below.
      final fastHeader = mini || stream._allowSlow &&
          origin is CloudOrigin &&
          origin.file.segmented &&
          origin.file.verifiedSize.isNotEmpty &&
          (const bool.fromEnvironment('NAKU_MINI') ||
              origin.file.slowAt != null || origin.file.supplemental);
      // Use the same destination-keyed tunnel policy for the header, Cues
      // and media ranges. Do not override a user's proxy with direct retries.
      if (origin is CloudOrigin && origin.file.segmented &&
          origin.file.service.scheme == 'https') {
        segmentedCloudClient(client);
      }
      if (fastHeader) client.maxConnectionsPerHost = 12;
      Stream<List<int>> range(int start, int end) async* {
        if (stream.archive case final archive?) {
          if (archive is! CloudOrigin) {
            yield* await archive.range(client, start, end);
            return;
          }
          // A grant can be valid and the body can still end early. Share one
          // retry between connect and read, retaining only contiguous bytes.
          // A selected Mini may also refresh a repeatedly stalled CDN grant.
          // Every request goes through the same version and Content-Range checks.
          var offset = start;
          for (var attempt = 0; offset < end; attempt++) {
            try {
              final response = await archive.range(client, offset, end);
              await for (final chunk in response.timeout(
                const Duration(seconds: 3),
              )) {
                if (chunk.length > end - offset) {
                  throw const FormatException('原画首段范围有误');
                }
                offset += chunk.length;
                yield chunk;
              }
              if (offset == end) return;
              throw const HttpException('网盘首段读取不完整');
            } on Exception catch (error) {
              if (mini && attempt >= 2 && error is HttpException) {
                exhausted = true;
              }
              if ((error is! IOException && error is! TimeoutException) ||
                  attempt >= (mini ? 2 : 1) ||
                  offset >= end ||
                  archive.retryAfter > Duration.zero ||
                  cancel.isCancelled ||
                  stream._closed ||
                  remaining - readClock.elapsed < const Duration(seconds: 2)) {
                rethrow;
              }
              if (attempt == 1) {
                if (remaining - readClock.elapsed < const Duration(seconds: 4)) {
                  rethrow;
                }
                if (archive.renewStalledStartup()) {
                  renewals++;
                  trace('renew');
                } else if (renewals == 0) {
                  exhausted = error is HttpException;
                  rethrow;
                }
              }
              if (++retries == 1) trace('retry');
              if (offset == start) {
                await Future<void>.delayed(const Duration(milliseconds: 250));
              }
              if (cancel.isCancelled ||
                  stream._closed ||
                  archive.retryAfter > Duration.zero ||
                  readClock.elapsed >= remaining) {
                rethrow;
              }
            }
          }
          return;
        }
        final request = await client.getUrl(stream.originalUrl);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-${end - 1}');
        final response = await request.close();
        if (response.statusCode != HttpStatus.partialContent ||
            response.headers.value(HttpHeaders.contentRangeHeader) !=
                'bytes $start-${end - 1}/${stream.file.length}') {
          throw const FormatException('原画分段不可读');
        }
        yield* response;
      }

      // A verified MKV/MP4 can already have its first media boundary
      // inside the discovery bytes. Only fetch a missing suffix, in bounded
      // contiguous ranges, and keep the same validated grant throughout.
      Stream<List<int>> header() async* {
        var start = 0;
        if (origin is CloudOrigin && origin.file.head != null) {
          final warm = await origin.takeHead(client, n);
          if (cancel.isCancelled || stream._closed) return;
          if (warm != null) {
            start = warm.length;
            yield warm;
          }
        }
        if (start == n || cancel.isCancelled || stream._closed) return;
        if ((!fastHeader && !(const bool.fromEnvironment('NAKU_MINI') &&
            origin is CloudOrigin && origin.file.segmented &&
            origin.file.verifiedSize.isNotEmpty)) || n - start <= 32 << 10) {
          yield* range(start, n);
          return;
        }
        yield* CinemaCloudPrefetch(
          fetch: range,
          horizon: () => n,
          cancelled: () => cancel.isCancelled || stream._closed,
          playing: () => true,
          warmCapacity: 12,
          fastStart: true,
        ).read(start, n);
      }

      Future<Uint8List> readRange(
        int start,
        int end, {
        bool blockingHeader = false,
      }) async {
        final bytes = BytesBuilder(copy: false);
        // Overlap the first cluster with remote demuxer indexes. The head
        // may already be available from discovery, so consume it only once.
        final source = stream.archive;
        // Only a declared header on the critical path can borrow the
        // foreground window. Speculative cue probes stay on the idle budget.
        final active = blockingHeader && end - start > 256 << 10 &&
            Platform.isMacOS && source is CloudOrigin && source.file.segmented;
        if (active) client.maxConnectionsPerHost = 24;
        final pieces = source is CloudOrigin &&
                source.file.segmented &&
                start > 0 &&
                end - start > 64 << 10
            ? CinemaCloudPrefetch(
                fetch: range,
                horizon: () => end,
                cancelled: () => cancel.isCancelled || stream._closed,
                playing: () => active,
                fastStart: active,
                adaptiveLead: active,
                warmCapacity: active ? 24 : 8,
              ).read(start, end)
            : range(start, end);
        await for (final chunk in pieces) {
          if (bytes.length + chunk.length > end - start) {
            throw const FormatException('原画首段范围有误');
          }
          bytes.add(chunk);
        }
        if (bytes.length != end - start) {
          throw const FormatException('原画首段读取不完整');
        }
        return bytes.takeBytes();
      }

      Future<Uint8List> readIndex(int start,int end) =>
          CloudReadHints.instance.readIndex(
            origin is CloudOrigin && Platform.isMacOS ? origin.indexIdentity : null,
            start,end,readRange,DateTime.now());

      final head = Uint8List(n);
      int used = 0;
      int nextInspection = fastHeader ? 1024 : 16 << 10;
      CinemaVideoMetadata? earlyVideo;
      CinemaOriginalPayload? earlyPayload;
      CinemaMkvLayout? layout;
      Uint8List? cluster;
      Future<Object?>? media;
      final tvStream =
          NakuDevice.isTV || const bool.fromEnvironment('NAKU_MINI');
      final cloud = stream.archive is CloudOrigin;
      final streamResume = (tvStream || cloud) &&
          stream._measurePayload &&
          stream._resumeAt > Duration.zero;
      ({int start, int end, Future<Uint8List?> bytes})? pendingIndex;

      void warmIndex() {
        final prefix = Uint8List.sublistView(head, 0, used);
        // Overlap just the declared, bounded Cues range with the header.
        // Never estimate a byte position from a time ratio in a VBR movie.
        if (streamResume && pendingIndex == null) {
          final span = cinemaMkvCuesRange(prefix, stream.file.length);
          if (span != null && span.start >= n) {
            pendingIndex = (
              start: span.start,
              end: span.end,
              bytes: readIndex(span.start, span.end).then<Uint8List?>(
                (value) => value, onError: (Object _) => null,
              ),
            );
          }
        }
        layout ??= cinemaMkvLeadingAttachments(prefix, stream.file.length);
        final leading = layout;
        if (leading != null) {
          media ??=
              readRange(
                leading.end,
                min(stream.file.length, leading.end + (128 << 10)),
              ).then<Object?>((bytes) {
                cluster = bytes;
                return null;
              }, onError: (Object error) => error);
          return;
        }
      }

      await for (final bytes in header()) {
        if (used + bytes.length > n) throw const FormatException('原画首段范围有误');
        if (used == 0 && bytes.isNotEmpty) {
          stream._firstBytes?.call();
          stream._firstBytes = null;
        }
        head.setAll(used, bytes);
        used += bytes.length;
        contiguous = used;
        if (used >= nextInspection) {
          while (nextInspection <= used) {
            nextInspection *= 2;
          }
          // The decoder may be ruled out by the track header long before
          // the first attachment, remote cluster or throughput sample arrives.
          final accepts = stream._acceptsHeader;
          if (accepts != null) {
            final track = cinemaVideoMetadata(
              Uint8List.sublistView(head, 0, used),
            );
            if (track != null && !accepts(track)) return track;
          }
          warmIndex();
          if (layout == null) {
            final prefix = Uint8List.sublistView(head, 0, used);
            final payload = cinemaOriginalPayload(prefix, stream.file.length);
            if (payload != null &&
                payload.offset >= 0 &&
                used - payload.offset >= (fastHeader ? 0 : 64 << 10)) {
              earlyVideo = cinemaVideoMetadata(prefix);
              if (earlyVideo != null) earlyPayload = payload;
            }
          }
        }
        if (layout != null || earlyPayload != null) break;
      }
      if (layout == null && earlyPayload == null) {
        if (used != n) throw const FormatException('节点未送达完整首段');
        warmIndex();
      }
      if (media != null) phase = 'cluster';
      final readFailure = await media;
      if (readFailure != null) throw readFailure;
      final leading = layout, first = cluster;
      var prefix = Uint8List.sublistView(head, 0, used);
      // A small font attachment followed by chapters is not relocatable.
      // Fetch through the last nearby metadata item once and share these
      // bytes with the decoder. Do not count the attachment as media.
      if (stream._measurePayload &&
          layout == null &&
          earlyPayload == null &&
          cinemaOriginalPayload(prefix, stream.file.length)?.offset == -1) {
        final near = cinemaMatroskaStartupRanges(
          prefix,
          stream.file.length,
          used,
        ).where((span) => span.start < (4 << 20)).lastOrNull;
        final until =
            near?.end ??
            (stream.archive == null ? used : min(2 << 20, stream.file.length));
        if (until > used &&
            until <= 5 << 20 &&
            remaining - readClock.elapsed > const Duration(seconds: 4)) {
          try {
            phase = 'mkv-metadata';
            final bytes = await readRange(used, until, blockingHeader: true);
            prefix =
                (BytesBuilder(copy: false)
                      ..add(prefix)
                      ..add(bytes))
                    .takeBytes();
            used = prefix.length;
          } on Exception {
            if(cancel.isCancelled) rethrow;
          }
        }
      }
      // Fast-start MP4/MOV may have a moov larger than the initial prefix.
      // Inspect only declared top-level boxes. Do not expand reads for mdat.
      if (stream.archive is CloudOrigin && earlyVideo == null &&
          prefix.length >= 8 &&
          ByteData.sublistView(prefix).getUint32(4) == 0x66747970) {
        var at = 0;
        for (var i = 0; i < 16 && at + 8 <= prefix.length; i++) {
          final box = cinemaMp4Box(prefix, at, stream.file.length - at);
          if (box == null || box.type == 0x6d646174) break;
          at += box.size;
          final active = Platform.isMacOS &&
              origin is CloudOrigin && origin.file.segmented;
          if (box.type == 0x6d6f6f76 && at + 16 > prefix.length &&
              at <= (active ? CloudReadHints.movieLimit : 8 << 20) &&
              !cancel.isCancelled) {
            phase = 'mp4-table';
            final end = min(at + (64 << 10), stream.file.length);
            if (active && at - prefix.length > 256 << 10) {
              // This moov is before mdat. Retain only its missing suffix,
              // verified against the new grant and the same strong ETag.
              // Always re-read the following bytes from the current grant.
              final table = await CloudReadHints.instance.readIndex(
                origin.indexIdentity,
                prefix.length,
                at,
                (a, b) => readRange(a, b, blockingHeader: true),
                DateTime.now(),
                movieTable: true,
              );
              final following = await readRange(at, end);
              prefix = Uint8List(end)
                ..setAll(0, prefix)
                ..setAll(prefix.length, table)
                ..setAll(at, following);
            } else {
              final more = await readRange(prefix.length, end);
              prefix = (BytesBuilder(copy: false)..add(prefix)..add(more)).takeBytes();
            }
            used = prefix.length;
            break;
          }
        }
      }
      // Legacy containers are restricted to separately verified cloud
      // supplements. They are served byte-for-byte, including the tail index.
      final supplement = origin is CloudOrigin && origin.file.supplemental;
      final legacy = supplement && prefix.length >= 12
          ? switch (String.fromCharCodes(prefix, 0, 4)) {
              '.RMF' => 'rmvb',
              'RIFF' when String.fromCharCodes(prefix, 8, 12) == 'AVI ' => 'avi',
              _ => null,
            }
          : null;
      var metadata = legacy == null
          ? earlyVideo ?? cinemaVideoMetadata(prefix)
          : CinemaQuarkDrive.supplementMetadata(prefix);
      ({int offset, Uint8List bytes})? index;
      final afterMedia = metadata == null
          ? cinemaMp4AfterMedia(prefix, stream.file.length)
          : null;
      if (afterMedia != null && !cancel.isCancelled) {
        phase = 'mp4-tail';
        final room =
            remaining - readClock.elapsed - const Duration(milliseconds: 100);
        if (room > Duration.zero) {
          try {
            final indexBudget = stream.archive is CloudOrigin
                ? const Duration(seconds:5) : const Duration(milliseconds:900);
            Future<(CinemaVideoMetadata?, ({int offset, Uint8List bytes})?)>
            loadIndex() async {
              ({int offset, Uint8List bytes})? partial;
              // Discovery can already verify a complete video sample entry
              // in a very large moov. Keep the same bounded inspection here.
              // The local view serves that prefix once, then libavformat can
              // read the rest at the original byte offsets, with backpressure.
              if (cloud && stream.file.length - afterMedia > 1 << 20) {
                final track = await inspectOriginalMp4(
                  prefix,
                  stream.file.length,
                  (a, b) async {
                    final data = await readIndex(a, b);
                    partial = (offset: a, bytes: data);
                    return data;
                  },
                );
                if (track != null || stream._closed || cancel.isCancelled) {
                  return (track, partial);
                }
              }
              final full = await _readMp4Index(
                afterMedia,
                stream.file.length,
                readIndex,
                cloud: cloud,
              );
              return (full == null ? null : cinemaVideoMetadata(full.bytes), full);
            }
            (metadata, index) = await loadIndex().timeout(
              room < indexBudget ? room : indexBudget,
            );
          } on Exception {
            // Leave unconfirmed layouts available to the decoder.
          }
        }
      }
      if (metadata != null && stream._acceptsHeader?.call(metadata) == false) {
        return metadata;
      }
      final payload =
          earlyPayload ??
          (stream._measurePayload || index != null
              ? cinemaOriginalPayload(
                  leading?.header ?? prefix,
                  stream.file.length,
                )
              : null);
      final hint=stream._duration;
      stream._duration = payload?.duration;
      if (stream._duration == null && index != null) {
        stream._duration = cinemaMp4IndexDuration(
          index.bytes,
          remaining: stream.file.length - index.offset,
        );
      }
      if (legacy == 'rmvb') {
        stream._duration = cinemaRealMediaDuration(prefix);
        if (stream._duration == null) {
          throw const FormatException('未能读取视频总时长');
        }
      }
      stream._duration ??= hint;
      final mkv =
          used >= 4 &&
          head[0] == 0x1a &&
          head[1] == 0x45 &&
          head[2] == 0xdf &&
          head[3] == 0xa3;
      final primed =
          leading != null && first != null && cinemaMkvStartsWithMedia(first);
      final mp4 = payload?.mp4 == true && metadata != null;
      final blocks = <int, Uint8List>{
        if (leading != null && first != null) leading.end: first else 0: prefix,
        if (metadata != null && index != null) index.offset: index.bytes,
      };
      final spans = cinemaMatroskaStartupRanges(
        leading?.header ?? prefix,
        stream.file.length,
        used,
      );
      var offset = legacy != null && metadata != null
          ? prefix.length : primed ? leading.end : payload?.offset;
      final firstOffset = offset;
      var validateCluster = false;
      if (mkv &&
          metadata != null &&
          (leading == null || primed) &&
          stream._resumeAt > Duration.zero &&
          !cancel.isCancelled &&
          !stream._closed) {
        phase = 'mkv-cues';
        // Leave the usual media sampling window untouched. Index and Cluster
        // reads share one optional deadline, even when the peer stalls.
        final room =
            remaining - readClock.elapsed - const Duration(milliseconds: 1200);
        if (room > Duration.zero) {
          final limit = streamResume
              ? const Duration(seconds: 4)
              : const Duration(milliseconds: 900);
          try {
            final resume = await _readMkvResume(
              prefix,
              stream.file.length,
              stream._resumeAt,
              blocks,
              (start, end) async {
                final pending = pendingIndex;
                if (pending != null && start == pending.start && end == pending.end) {
                  final data = await pending.bytes;
                  if (data == null) throw const FormatException('索引读取失败');
                  return data;
                }
                return readIndex(start, end);
              },
              streamCluster: streamResume,
            ).timeout(room < limit ? room : limit);
            if (resume != null) {
              offset = resume.offset;
              validateCluster = resume.validate;
              blocks.addAll(resume.blocks);
              _excludeRetainedRanges(spans, resume.blocks);
            }
          } on TimeoutException {
            client.close(force: true);
          } on Exception {
            // Resume is a hint, never a condition for opening the stream.
          }
        }
      }
      final sampleRoom =
          remaining - readClock.elapsed - const Duration(milliseconds: 100);
      final sampleMedia =
          stream._measurePayload &&
          offset != null &&
          offset >= 0 &&
          metadata != null &&
          (stream._eligibleTrack(metadata) ||
              (stream.archive is CloudOrigin && cinemaVerifiedQuarkSupplement(
                (stream.archive as CloudOrigin).file, metadata.width, metadata.height,
              ))) &&
          sampleRoom >= const Duration(milliseconds: 120);
      if (!cancel.isCancelled &&
          !stream._closed &&
          (primed || (leading == null && mkv && metadata != null) || mp4 ||
              (legacy != null && metadata != null && sampleMedia))) {
        final view = await CinemaOriginalStreamView.open(
          stream.originalUrl,
          stream.file.length,
          leading,
          blocks,
          mp4: mp4,
          legacy: legacy,
          archive: stream.archive,
          deferIndexes: sampleMedia,
          prioritizeCloudIndexes: fastHeader,
          television: tvStream,
          indexSpans: spans,
        );
        if (cancel.isCancelled || stream._closed) {
          await view.close();
        } else {
          stream._view = view;
          if (sampleMedia) {
            phase = 'sample';
            final limit = stream.archive == null
                ? const Duration(milliseconds: 1100)
                : const Duration(seconds: 6);
            final durationUs = stream._duration?.inMicroseconds ?? 0;
            final requiredMbps = durationUs > 0
                ? stream.file.length * 8 / durationUs
                : null;
            // The Mini already has the matched file, its validated track,
            // and a real media read. Fill its own buffer during TV startup.
            final origin = stream.archive;
            final verifiedDrive = stream._allowSlow && origin is CloudOrigin &&
                (origin.file.verifiedSize.isNotEmpty || mini &&
                    stream._eligibleTrack(metadata)) &&
                origin.file.segmented;
            // A customer-approved higher size limit should not disable
            // Mini's seek/paused prefetch for the very largest files.
            final preload = const bool.fromEnvironment('NAKU_MINI') &&
                verifiedDrive && CinemaQuarkDrive.acceptsMedia(origin.file);
            final handoff = preload || verifiedDrive &&
                (origin.file.slowAt != null || origin.file.supplemental);
            const recheck = Duration(milliseconds: 3300);
            stream._startupSample = await view.warmPlayback(
              start: offset,
              earlyHandoff: handoff,
              miniPreload: preload,
              validateCluster: validateCluster,
              length: 3 << 20,
              timeout: sampleRoom < limit ? sampleRoom : limit,
              requiredMbps: requiredMbps,
              recheck: !stream._allowSlow && sampleRoom >= limit + recheck
                  ? recheck
                  : Duration.zero,
            );
            // A broken Cue must not hide a readable movie. Only use the
            // unspent startup window and the verified first media offset.
            if (cloud &&
                validateCluster &&
                stream._startupSample == null &&
                firstOffset != null &&
                firstOffset >= 0 &&
                firstOffset != offset &&
                !cancel.isCancelled &&
                !stream._closed) {
              final left =
                  remaining - readClock.elapsed - const Duration(milliseconds: 100);
              if (left >= const Duration(milliseconds: 120)) {
                stream._startupSample = await view.warmPlayback(
                  start: firstOffset,
                  earlyHandoff: handoff,
                  miniPreload: preload,
                  length: 3 << 20,
                  timeout: left < limit ? left : limit,
                  requiredMbps: requiredMbps,
                );
              }
            }
          }
        }
      }
      trace('ready');
      return metadata;
    } catch (error) {
      trace(error.runtimeType.toString());
      if (mini && error is IOException &&
          readClock.elapsed + const Duration(milliseconds: 100) >= remaining) {
        throw const OriginalReadDeadline();
      }
      rethrow;
    } finally {
      timer.cancel();
      client.close(force: true);
    }
  }

  // Keep adjacent metadata from the coalesced index plan without reading the
  // cached Cues or Cluster a second time.
  static void _excludeRetainedRanges(
    List<({int start, int end})> spans,
    Map<int, Uint8List> blocks,
  ) {
    for (final block in blocks.entries) {
      final start = block.key, end = start + block.value.length;
      for (final span in spans.toList()) {
        if (span.end <= start || span.start >= end) continue;
        spans.remove(span);
        if (span.start < start) spans.add((start: span.start, end: start));
        if (span.end > end) spans.add((start: end, end: span.end));
      }
    }
  }

  /// All offsets remain in the original file's coordinates. This only primes
  /// the existing view. The decoder still seeks using its own timestamps.
  static Future<({int offset, Map<int, Uint8List> blocks, bool validate})?> _readMkvResume(
    Uint8List prefix,
    int length,
    Duration resumeAt,
    Map<int, Uint8List> retained,
    Future<Uint8List> Function(int, int) read, {
    required bool streamCluster,
  }) async {
    final range = cinemaMkvCuesRange(prefix, length);
    if (range == null) return null;
    final blocks = <int, Uint8List>{};
    final Uint8List cues;
    if (range.end <= prefix.length) {
      cues = Uint8List.sublistView(prefix, range.start, range.end);
    } else {
      cues = await read(range.start, range.end);
      blocks[range.start] = cues;
    }
    final offset = await _resumeOffset(prefix, cues, length, resumeAt);
    if (offset == null) return null;
    for (final block in [...retained.entries, ...blocks.entries]) {
      final at = offset - block.key;
      if (at < 0 || at + 4 > block.value.length) continue;
      if (ByteData.sublistView(block.value).getUint32(at) != 0x1f43b675) {
        return null;
      }
      return (offset: offset, blocks: blocks, validate: false);
    }
    if (streamCluster) {
      return (offset: offset, blocks: blocks, validate: true);
    }
    final until = offset < range.start ? range.start : length;
    final end = offset + min<int>(64 << 10, until - offset);
    final bytes = await read(offset, end);
    if (ByteData.sublistView(bytes).getUint32(0) != 0x1f43b675) return null;
    blocks[offset] = bytes;
    return (offset: offset, blocks: blocks, validate: false);
  }

  static Future<({int offset, Uint8List bytes})?> _readMp4Index(
    int start,
    int length,
    Future<Uint8List> Function(int, int) read, {
    required bool cloud,
  }) async {
    // Large remuxes can have multi-MiB sample tables. At the declared
    // end of mdat fetch a small tail in one go, bound any larger moov.
    final maxSize = cloud ? 8 << 20 : 256 << 10;
    for (var i = 0; i < 4 && start + 8 <= length; i++) {
      final probe = cloud && length - start <= 1 << 20 ? length - start : 16;
      final header = await read(start, min(start + probe, length));
      final box = cinemaMp4Box(header, 0, length - start);
      if (box == null) break;
      if (box.type == 0x6d6f6f76) {
        if (box.size > maxSize) break;
        if (header.length == box.size) return (offset: start, bytes: header);
        final bytes = Uint8List(box.size);
        final startBytes = min(header.length, bytes.length);
        bytes.setRange(0, startBytes, header);
        if (startBytes < bytes.length) {
          bytes.setRange(
            startBytes,
            bytes.length,
            await read(start + startBytes, start + bytes.length),
          );
        }
        return (offset: start, bytes: bytes);
      }
      start += box.size;
    }
    return null;
  }

  static Future<void> _remove(Directory d) async {
    try {
      await CinemaDiskCacheFiles.instance.closeOriginal(d);
    } catch (_) {}
  }

  Future<void> _stop() async {
    _idle?.cancel();
    final p = _process, d = _dir;
    _process = null;
    _base = null;
    _dir = null;
    _client?.close(force: true);
    _client = null;
    _refs.clear();
    if (p != null) {
      try {
        await p.stdin.close();
        await p.exitCode.timeout(const Duration(seconds: 5));
      } catch (_) {
        p.kill();
      }
    }
    if (d != null) await _remove(d);
  }
}

Future<int?> _resumeOffset(Uint8List prefix, Uint8List cues, int length,
    Duration resumeAt) async {
  if (!Platform.isMacOS || cues.length < 64 << 10) {
    return cinemaMkvResumeOffset(prefix, cues, length, resumeAt);
  }
  // Capture data only, never the client's HttpClient, stream or cancel token.
  final head = TransferableTypedData.fromList([prefix]);
  final index = TransferableTypedData.fromList([cues]);
  return Isolate.run(() => cinemaMkvResumeOffset(head.materialize().asUint8List(),
      index.materialize().asUint8List(), length, resumeAt));
}
