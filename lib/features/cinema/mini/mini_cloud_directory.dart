import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import '../cinema_cloud_index.dart';
import '../cinema_cloud_quark.dart';
import '../cinema_quark_supplement.dart';
import '../cinema_original_match.dart';
import 'mini_wire.dart';
import 'mini_output.dart';
import 'mini_recent_files.dart';
import 'mini_cloud_resolution.dart';

/// Only the Mini resolves URLs. A ticket is scoped to one paired TV and
/// one approved media file. It is useless without the authenticated channel.
class MiniCloudDirectory {
  MiniCloudDirectory(
    this.index, {
    int Function()? clock,
    this.report,
    this.translateBatch,
  }) : _clock = clock ?? (() => miniNow);
  final int Function() _clock;
  final void Function(String)? report;
  final Future<List<String>?> Function(List<String>)? translateBatch;
  static const _grantLifetime = 15 * 60 * 1000;
  final CinemaCloudIndex index;
  final _jobs = <String, _Lookup>{};
  final _files = <String, _Grant>{};
  // Directory pointers never cross the pairing boundary. A second, explicit
  // search rechecks these directories; it cannot reuse a playback grant.
  final _directories = <Object, List<({OriginalWork work, int until, List<CloudShare> hints})>>{};
  int _revision = -1;
  bool _ready = false;
  bool get enabled => _ready && index.revision == _revision;

  Future<void> configure() async {
    clear();
    final revision = index.revision;
    final config = await index.configuration;
    if (revision != index.revision) return;
    _revision = revision;
    _ready =
        index.quarkOnly &&
        config.bundled &&
        config.quark &&
        index.worker.available;
  }

  void clear() {
    _ready = false;
    for (final job in _jobs.values) {
      job.finish();
    }
    _jobs.clear();
    _files.clear();
    _directories.clear();
  }

  void prune() {
    final now = miniNow;
    final stamp = _clock();
    _directories.removeWhere((_, entries) {
      entries.removeWhere((entry) => entry.until <= stamp);
      return entries.isEmpty;
    });
    _files.removeWhere((_, g) => g.expired(stamp));
    _jobs.removeWhere((_, job) {
      if (job.done) return now - job.seen > 12000;
      if (job.deadline > now && now - job.seen < 11000) return false;
      job.finish();
      return true;
    });
  }

  OriginalSelection? resolve(Object peer, Object? ticket, Object? hash) {
    final file = _files[ticket];
    if (!enabled ||
        file == null ||
        !identical(file.peer, peer) ||
        file.expired(_clock()) ||
        hash != file.selection.edition.hash) {
      return null;
    }
    return file.selection;
  }

  // A compatibility seek reopens the same ticket, sometimes after closing
  // the previous stream. Keep it valid through overlapping leases and give
  // the last consumer the normal reopen window. A revoked ticket is never
  // reinserted, even if the old stream closes after a settings change.
  void Function()? retain(
    Object peer,
    Object? ticket,
    OriginalSelection selection,
  ) {
    final grant = _files[ticket];
    if (grant == null ||
        !enabled ||
        !identical(grant.peer, peer) ||
        !identical(grant.selection.edition, selection.edition) ||
        grant.expired(_clock())) {
      return null;
    }
    grant.leases++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (--grant.leases == 0) grant.expires = _clock() + _grantLifetime;
    };
  }

  // A signed-in TV may translate verified online dialogue only during
  // playback of the leased file. Invalidate pending replies on logout.
  Future<MiniMap> translate(Object peer, MiniMap request) async {
    final ticket = request['ticket'], hash = request['hash'];
    final grant = _files[ticket];
    final lines = request['lines'];
    final run = translateBatch;
    if (run == null ||
        grant == null ||
        grant.leases <= 0 ||
        resolve(peer, ticket, hash) == null ||
        grant.translating ||
        lines is! List ||
        lines.isEmpty ||
        lines.length > 48 ||
        lines.any((s) => s is! String || s.trim().isEmpty) ||
        lines.cast<String>().fold<int>(
              0,
              (n, line) => n + utf8.encode(line).length,
            ) >
            24576 ||
        grant.dialogues + lines.length > 12000) {
      throw const FormatException();
    }
    grant.translating = true;
    grant.dialogues += lines.length;
    try {
      final result = await run(
        lines.cast<String>(),
      ).timeout(const Duration(seconds: 20));
      if (grant.leases <= 0 ||
          resolve(peer, ticket, hash) == null ||
          result == null ||
          result.length != lines.length ||
          utf8.encode(jsonEncode(result)).length > 42000)
        return {'ok': false};
      if (grant.dialogues == lines.length)
        report?.call('Mini caption translation ready');
      return {'ok': true, 'lines': result};
    } catch (_) {
      return {'ok': false};
    } finally {
      grant.translating = false;
    }
  }

  // Serve only a verified sidecar for the same peer and file. No remote
  // path or provider credentials travel to the TV, even for large ASS files.
  Future<MiniMap> caption(Object peer, MiniMap request) async {
    final ticket = request['ticket'], hash = request['hash'];
    final offset = request['offset'];
    final grant = _files[ticket];
    final read = resolve(
      peer,
      ticket,
      hash,
    )?.edition.online?.cloud?.localChineseSubtitle;
    if (grant == null || read == null || offset is! int || offset < 0) {
      throw const FormatException();
    }
    final subtitle = await (grant.caption ??= _readCaption(read));
    if (subtitle == null ||
        resolve(peer, ticket, hash) == null ||
        offset >= subtitle.data.length)
      return {'ok': false};
    // Base64 is wrapped a second time by the encrypted 64 KiB envelope.
    final end = (offset + 24576).clamp(0, subtitle.data.length);
    return {
      'ok': true,
      'length': subtitle.data.length,
      'format': subtitle.format,
      'data': base64.encode(Uint8List.sublistView(subtitle.data, offset, end)),
    };
  }

  Future<_Caption?> _readCaption(
    Future<({String name, String text})?> Function() read,
  ) async {
    try {
      final result = await read().timeout(const Duration(seconds: 8));
      if (result == null || result.text.length > 2097152) return null;
      final format = result.name.split('.').last.toLowerCase();
      final data = utf8.encode(result.text);
      if (!const {'ass', 'ssa', 'srt', 'vtt'}.contains(format) ||
          data.isEmpty ||
          data.length > 2097152)
        return null;
      return (format: format, data: data);
    } catch (_) {
      return null;
    }
  }

  // An unreadable grant can still be leased for an existing seek. Only
  // exclude it from subsequent matches, never interrupt that playback.
  void forgetFailed(Object peer, OriginalSelection selection) {
    for (final g in _files.values) {
      if (identical(g.peer, peer) &&
          identical(g.selection.edition, selection.edition)) {
        g.failed = true;
      }
    }
  }

  bool _makeRoom() {
    while (_files.length >= 36) {
      final idle = _files.entries.where((e) => e.value.leases == 0);
      if (idle.isEmpty) return false;
      _files.remove(idle.first.key);
    }
    return true;
  }

  Future<MiniMap> query(Object peer, MiniMap request) async {
    if (!enabled) return {'done': true, 'files': []};
    prune();
    final id = request['session'] as String;
    final cursor = request['cursor'];
    var job = _jobs[id];
    final broaden = request['otherQualities'] == true;
    if (job != null && (!identical(job.peer, peer) ||
        job.supplemental != broaden && request['stop'] != true)) {
      throw const FormatException();
    }
    if (request['stop'] == true) {
      _jobs.remove(id)?.finish();
      return {'done': true, 'files': []};
    }
    if (job == null) {
      if (cursor != 0 || request['work'] is! MiniMap) {
        return {'done': true, 'files': []};
      }
      final work = miniReadWork(request['work']);
      if (work.keys.isEmpty ||
          work.names.any(
            (s) => s.contains('://') || RegExp(r'[\x00-\x1f]').hasMatch(s),
          ) ||
          work.episodeCount < 0 ||
          work.episodeCount > 100000 ||
          (work.series &&
              (work.season! < 0 ||
                  work.season! > 9999 ||
                  (work.episode == null
                      ? work.show?.day.isNotEmpty != true
                      : work.episode! <= 0 || work.episode! > 100000))) ||
          (!work.series && work.episode != null) ||
          !RegExp(r'^(tt[0-9]{4,12})?$').hasMatch(work.imdbId) ||
          !RegExp(r'^[0-9]{0,16}$').hasMatch(work.doubanId)) {
        throw const FormatException();
      }
      // An outgoing long poll can outlive a change of episode or an
      // enriched identity. Prefer the user's newest valid lookup without
      // evicting another TV's jobs or invalidating tickets already issued.
      final owned = _jobs.entries.where((e) => identical(e.value.peer, peer));
      final completed = _jobs.entries
          .where(
            (e) =>
                e.value.done &&
                (identical(e.value.peer, peer) || _jobs.length >= 6),
          )
          .firstOrNull;
      if (completed != null && (owned.length >= 2 || _jobs.length >= 6)) {
        _jobs.remove(completed.key);
      }
      if (owned.length >= 2 || (_jobs.length >= 6 && owned.isNotEmpty)) {
        _jobs.remove(owned.first.key)?.finish();
      }
      if (_jobs.length >= 6) return {'done': true, 'files': []};
      if (broaden && (work.show != null || work.series && work.episode == null)) {
        throw const FormatException();
      }
      // Old TVs reject the whole page if an automatic row is not UHD.
      // Negotiate on the first request and keep its contract on cursor retries.
      job = _jobs[id] = _Lookup(peer, work, request['dolbyVision'] == true,
          broaden, !broaden && request['acceptBluRay1080'] == true,
          MiniOutputPolicy(request['limits']));
      // The same paired TV may reopen a movie with only the localized
      // name. Reissue a fresh handle for a verified match without extending
      // the original approval. Always refresh in parallel.
      final now = _clock();
      final supportsDV = job.dolbyVision;
      final verified = MiniRecentFiles.matching(
        work,
        _files.values.where((g) =>
            !g.failed && g.selection.edition.online?.supplemental != true && identical(g.peer, peer) && !g.expired(now) &&
            g.created > now - const Duration(minutes: 10).inMilliseconds &&
            g.selection.edition.online?.cloud?.verifiedSize.isNotEmpty == true &&
            miniColorSupported(g.selection.edition.online?.cloud?.dvProfile,
                dolbyVision: supportsDV)),
        (g) => g.selection.matches.work,
      ).toSet();
      for (final entry in _files.entries.toList().reversed) {
        final g = entry.value;
        final scope = g.selection.matches.work;
        if (broaden) break;
        if (!g.failed && g.selection.edition.online?.supplemental != true &&
            identical(g.peer, peer) &&
            !g.expired(now) &&
            (verified.contains(g) ||
                g.created > now - 120000 &&
                scope.key == work.key &&
                scope.imdbId == work.imdbId &&
                scope.doubanId == work.doubanId) &&
            miniColorSupported(g.selection.edition.online?.cloud?.dvProfile,
                dolbyVision: job.dolbyVision)) {
          if (g.selection.edition.bluRay1080) {
            if (job.acceptDiscs && job.discs.length < 3) {
              job.discs.putIfAbsent(g.selection.edition.hash, () => g);
            }
            continue;
          }
          if (!job.hashes.add(g.selection.edition.hash)) continue;
          if (!_issue(job, g.renew()) || job.rows.length == 3) break;
        }
      }
      unawaited(_search(job));
    }
    if (cursor is! int || cursor < 0 || cursor > job.rows.length) {
      throw const FormatException();
    }
    job.seen = miniNow;
    if (cursor == job.rows.length && !job.done) {
      final pending = job;
      await pending.progress.future.timeout(
        const Duration(milliseconds: 950),
        // Offer verified Blu-rays while still listening for delayed UHD rows.
        onTimeout: () => _publishDiscs(pending),
      );
    }
    if (!enabled || !identical(_jobs[id], job)) {
      return {'done': true, 'files': []};
    }
    // A lost last reply can be replayed with the identical cursor.
    job.seen = miniNow;
    // Deployed TVs accept at most six rows per reply. Keep their cursor
    // stable, including when two batches finish in one event-loop turn.
    final page = job.rows.skip(cursor).take(6).toList();
    final last = job.done && cursor + page.length == job.rows.length;
    return {
      'done': last,
      if (job.supplemental) 'otherQualities': true,
      if (job.done && job.rows.isEmpty && job.listingSize != null)
        'directorySize': job.listingSize,
      if (last && job.reason != null) 'status': job.reason,
      'files': page,
      if (job.episodes.isNotEmpty) 'episodes': job.episodes.take(1024).toList(),
    };
  }

  bool _issue(_Lookup job, _Grant grant) {
    if (!_makeRoom()) return false;
    final token = miniId();
    _files[token] = grant;
    job.episodes.addAll(grant.episodes);
    job.rows.add(grant.row(token, translateBatch != null, job.policy));
    job.firstMs ??= job.timer.elapsedMilliseconds;
    return true;
  }

  void _publishDiscs(_Lookup job) {
    if (!enabled || job.done || job.discs.isEmpty) return;
    for (final grant in job.discs.values) {
      if (grant.failed || grant.expired(_clock())) continue;
      if (!_issue(job, grant.renew())) break;
      job.hashes.add(grant.selection.edition.hash);
      job.issuedDiscs++;
    }
    job.discs.clear();
    job.wake();
  }

  Future<void> _search(_Lookup job) async {
    // Warm reissues (0..3) are instant hints. Give the fresh lookup its
    // own full six-result allowance, with no extra search or time budget.
    final limit = job.rows.length + 6;
    bool current() =>
        enabled &&
        !job.done &&
        miniNow < job.deadline &&
        miniNow - job.seen < 11000 &&
        job.rows.length - job.issuedDiscs < limit;
    final shares = <CloudShare>[];
    final revisit = <CloudShare>[];
    final directoryHints = <CloudShare>[];
    if (job.supplemental) {
      final entries = _directories[job.peer];
      if (entries != null) {
        final ids = <Uri>{};
        for (final entry in entries.reversed) {
          if (!MiniRecentFiles.same(entry.work, job.work)) continue;
          for (final hint in entry.hints) {
            if (ids.add(hint.link)) revisit.add(hint);
          }
        }
      }
    } else {
      final entries = _directories.putIfAbsent(job.peer, () => []);
      entries.removeWhere((entry) => MiniRecentFiles.same(entry.work, job.work) && entry.hints.isEmpty);
      if (entries.length >= 4) entries.removeAt(0);
      entries.add((work: job.work, until: _clock() + 120000, hints: directoryHints));
    }
    var unavailable = false;
    try {
      await index.search(
        job.work,
        (edition) {
          final file = edition.online?.cloud;
          final inspected = file?.inspectedVideo;
          if (!miniColorSupported(file?.dvProfile, dolbyVision: job.dolbyVision)) {
            job.incompatible++;
            return;
          }
          if (!current() ||
              file == null ||
              file.manualOnly ||
              file.supplemental != job.supplemental ||
              job.supplemental && !cinemaQuarkSupplementCandidate(edition) ||
              file.bluRay1080 &&
                  (!edition.bluRay1080 ||
                      !file.segmented ||
                      file.id != edition.online?.uri ||
                      file.supplementPart != null ||
                      inspected != null &&
                          file.verifiedSize != '${inspected.width}×${inspected.height}') ||
              (file.bluRay1080 || file.verifiedSize.isNotEmpty) &&
                  !validMiniResolution(file.verifiedSize, job.supplemental,
                      bluRay1080: file.bluRay1080) ||
              file.service != CinemaQuarkDrive.service ||
              file.length != edition.size ||
              !CinemaQuarkDrive.acceptsMedia(file) ||
              !CinemaQuarkDrive.acceptsSize(
                file.length,
                limitGB: index.quarkLimitGB,
              ) ||
              !job.hashes.add(edition.hash)) {
            return;
          }
          if (file.bluRay1080 && !job.acceptDiscs) {
            // Older clients can still explicitly ask for other qualities.
            if (!job.work.series) job.listingSize ??= file.verifiedSize;
            return;
          }
          // Keep names, headers, account data and share addresses on the Mini.
          final grant = _Grant(
            job.peer,
            (edition: edition, matches: OriginalMatches(job.work, [edition])),
            _clock(),
            _clock() + _grantLifetime,
          );
          for (final share in shares) {
            if (share.mediaIds.contains(file.id)) {
              grant.episodes.addAll(share.seasonEpisodes.take(1024));
            }
          }
          // A fast Blu-ray response must neither terminate the UHD search
          // early nor consume any of its six fresh slots. Give UHD at most
          // one poll's head start, then let the TV keep ranking both tiers.
          if (file.bluRay1080) {
            if (job.discs.containsKey(edition.hash) ||
                job.discs.length + job.issuedDiscs < 3) {
              job.discs[edition.hash] = grant;
            }
            return;
          }
          if (_issue(job, grant)) job.wake();
        },
        current: current,
        share: (hit) {
          shares.add(hit);
          if (!job.supplemental && current() && directoryHints.length < 24) {
            // Copy only the index entry, never cookies, resolvers, media
            // buffers or playable grants. Lower hints are ranked on finish.
            directoryHints.add(CloudShare(hit.provider, hit.title, hit.link, hit.code,
                level: hit.level, rank: hit.rank, localWork: hit.localWork));
          }
        },
        unavailable: (_) => unavailable = true,
        explicit: true,
        supplemental: job.supplemental,
        directories: revisit,
      );
    } catch (_) {
      unavailable = true;
    } finally {
      final cancelled = job.done || !enabled;
      if (!cancelled) _publishDiscs(job);
      if (directoryHints.isNotEmpty) {
        // Keep the most promising hints even if a late result was outside
        // the initial 24. A listing is only a hint, never a media grant.
        final ranked = shares.toList()
          ..sort((a,b) => (b.lower?.width ?? 0).compareTo(a.lower?.width ?? 0));
        directoryHints.clear();
        for (final hit in ranked.take(24)) {
          final hint = CloudShare(hit.provider, hit.title, hit.link, hit.code,
              level: hit.level, rank: hit.rank, localWork: hit.localWork)
            ..lowerHintWidth = hit.lower?.width ?? 0;
          directoryHints.add(hint);
        }
        final lower = ranked.firstOrNull?.lower;
        if (!cancelled && !job.work.series && lower != null &&
            !QuarkFile.isOriginalFrame(lower.width, lower.height)) {
          job.listingSize ??= '${lower.width}×${lower.height}';
        }
      }
      job.finish();
      // Keep diagnostics local and aggregate only. Neither a title, account,
      // raw exception, ticket nor any part of a share address is logged.
      {
        final candidates = shares.expand((s) => s.files);
        final expired = candidates
            .where((f) => f.blocked == 401 || f.blocked == 31001)
            .length;
        final denied = candidates.where((f) => f.blocked == 23018).length;
        final result = job.rows.isNotEmpty
            ? 'ready'
            : cancelled
            ? 'cancelled'
            : miniNow >= job.deadline
            ? 'timeout'
            : expired > 0
            ? 'login'
            : denied > 0
            ? 'denied'
            : job.incompatible > 0
            ? 'color'
            : unavailable
            ? 'unavailable'
            : 'empty';
        job.reason = result;
        report?.call(
          'Mini Quark search result=$result ms=${job.timer.elapsedMilliseconds} '
          'firstMs=${job.firstMs ?? -1} shares=${shares.length} '
          'inspected=${shares.where((s) => s.inspected).length} '
          'failed=${shares.where((s) => s.failed).length} '
          'overLimit=${shares.where((s) => s.smallestSkipped != null).length} '
          'lower=${shares.where((s) => s.lower != null).length} '
          'candidates=${candidates.length} login=$expired denied=$denied '
          'colorSkipped=${job.incompatible} tickets=${job.rows.length} verified=${job.rows.where((r) => r['verified'] == true).length}',
        );
      }
    }
  }
}

typedef _Caption = ({String format, Uint8List data});

class _Grant {
  _Grant(this.peer, this.selection, this.created, this.expires);
  final int created;
  bool failed = false;
  final episodes = <int>{};
  Future<_Caption?>? caption;
  bool translating = false;
  int dialogues = 0;
  MiniMap row(String token, bool translate, MiniOutputPolicy policy) {
    final edition = selection.edition, file = selection.edition.online!.cloud!;
    final video = file.inspectedVideo;
    return {
      // Only a routing hint crosses the LAN. The actual grant, decoder
      // and capabilities are always rechecked at open, including retries.
      if (video != null && (policy.decide('direct', video) != 'direct' ||
          !policy.acceptsTransfer(video))) 'conversion': true,
      'ticket': token,
      'hash': edition.hash,
      'size': edition.size,
      'verified': file.verifiedSize.isNotEmpty,
      if (file.verifiedSize.isNotEmpty) 'resolution': file.verifiedSize,
      if (file.supplemental) 'otherQualities': true,
      if (file.bluRay1080) 'bluRay1080': true,
      if (file.supplementPart != null) 'part': file.supplementPart,
      'subs': edition.chineseSubtitles,
      if (file.localChineseSubtitle != null) 'sidecar': true,
      if (translate) 'translate': true,
      'slow': file.limitedAt(DateTime.now()),
    };
  }

  // Reopening issues a distinct peer-bound ticket without extending approval.
  _Grant renew() => _Grant(peer, selection, created, expires)
    ..episodes.addAll(episodes);

  final OriginalSelection selection;
  final Object peer;
  int expires;
  int leases = 0;
  bool expired(int now) => leases == 0 && expires <= now;
}

class _Lookup {
  _Lookup(this.peer, this.work, this.dolbyVision, this.supplemental,
      this.acceptDiscs, this.policy);
  final bool acceptDiscs;
  final timer = Stopwatch()..start();
  int? firstMs;
  int issuedDiscs = 0;
  final discs = <String, _Grant>{};
  final MiniOutputPolicy policy;
  final bool supplemental;
  final bool dolbyVision;
  int incompatible = 0;
  String? reason, listingSize;
  final Object peer;
  final OriginalWork work;
  final rows = <MiniMap>[];
  final hashes = <String>{};
  final episodes = <int>{};
  final deadline = miniNow + 24000;
  int seen = miniNow;
  bool done = false;
  Completer<void> progress = Completer<void>();
  void wake() {
    progress.complete();
    progress = Completer<void>();
  }

  void finish() {
    if (done) return;
    done = true;
    discs.clear();
    timer.stop();
    wake();
  }
}
