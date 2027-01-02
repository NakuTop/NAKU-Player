import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'cinema_cloud_origin.dart';
import 'cinema_cloud_read_hints.dart';
import 'cinema_video_metadata.dart';

/// Short-lived evidence from the existing directory probe. Only the exact
/// file the detail view selects may spend one extra range request.
class CinemaDetailCloudWarmup {
  static final _leads = <CloudHead, _Lead>{};
  static int _generation = 0;
  static Timer? _expiry;

  static void clear() {
    _generation++;
    _expiry?.cancel();
    _expiry = null;
    _leads.clear();
  }

  static void _prune() {
    _expiry?.cancel();
    final now = DateTime.now();
    _leads.removeWhere((_, lead) => !now.isBefore(lead.expires));
    if (_leads.isEmpty) return;
    _expiry = Timer(_leads.values.first.expires.difference(now), _prune);
  }

  static const maxIndex = 256 << 10;
  static const maxCluster = 128 << 10;

  static void register(
    CloudHead head,
    CloudOrigin origin,
    Uint8List prefix, {
    ({int offset, Uint8List data})? mp4,
  }) {
    if (!origin.canRepairGaps) return;
    final start = cinemaMkvLeadingAttachments(prefix, origin.length)?.end;
    final cue = cinemaMkvCuesRange(prefix, origin.length);
    if (mp4 == null && start == null && cue == null) return;
    if (_leads.length >= 6) _leads.remove(_leads.keys.first);
    _leads[head] = _Lead(origin, start, cue, mp4);
    _prune();
  }

  Timer? _timer;
  HttpClient? _client;
  CloudHead? _selected;
  bool _spent = false;

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _selected = null;
    _client?.close(force: true);
    _client = null;
  }

  void schedule(
    CloudMedia? media, {
    required bool resume,
    required bool Function() active,
  }) {
    final head = media?.head;
    if (head == null ||
        media == null ||
        !media.segmented ||
        media.slowAt != null ||
        media.manualOnly ||
        media.supplemental ||
        media.verifiedSize.isEmpty ||
        media.dvProfile == 5) {
      cancel();
      return;
    }
    if (identical(_selected, head)) return;
    cancel();
    if (_spent) return;
    final lead = _leads[head];
    if (lead == null || !lead.valid(media) || !active()) return;
    _selected = head;
    final generation = _generation;
    // Coalesce evolving recommendations. Do nothing for a fast click.
    _timer = Timer(const Duration(milliseconds: 320), () {
      if (generation != _generation || !active() || !lead.valid(media)) return;
      _spent = true;
      _leads.remove(head);
      _prune();
      final client = _client = lead.origin.client();
      bool current() =>
          generation == _generation &&
          identical(client, _client) &&
          active() &&
          lead.valid(media);
      unawaited(
        lead
            .load(client, media, resume, current)
            .timeout(const Duration(seconds: 3))
            .catchError((Object _) {
              // An optional read must not exclude a playable edition.
            })
            .whenComplete(() {
              if (identical(client, _client)) cancel();
            }),
      );
    });
  }
}

class _Lead {
  _Lead(this.origin, this.cluster, this.cues, this.mp4);
  final CloudOrigin origin;
  final int? cluster;
  final ({int start, int end})? cues;
  final ({int offset, Uint8List data})? mp4;
  final expires = DateTime.now().add(const Duration(seconds: 18));

  bool valid(CloudMedia media) =>
      origin.length == media.length &&
      origin.file.service == media.service &&
      DateTime.now().isBefore(expires);

  Future<void> load(
    HttpClient client,
    CloudMedia file,
    bool resume,
    bool Function() current,
  ) async {
    final key = origin.indexIdentityFor(file.id);
    if (key == null || !current()) return;
    final hints = CloudReadHints.instance;
    final tail = mp4;
    if (tail != null) {
      await hints.readIndex(
        key,
        tail.offset,
        tail.offset + tail.data.length,
        (_, _) async => tail.data,
        DateTime.now(),
      );
      return;
    }
    Future<Uint8List> read(int offset, int end) async {
      final response = await origin.range(client, offset, end);
      final bytes = BytesBuilder(copy: false);
      await for (final part in response) {
        if (!current() || part.length > end - offset - bytes.length) {
          throw const FormatException('probe cancelled');
        }
        bytes.add(part);
      }
      if (!current() ||
          origin.indexIdentityFor(file.id) != key ||
          bytes.length != end - offset) {
        throw const FormatException('probe incomplete');
      }
      return bytes.takeBytes();
    }

    final start = cluster;
    final index = cues;
    if (resume &&
        index != null &&
        index.start >= CloudHead.limit &&
        index.end - index.start <= CinemaDetailCloudWarmup.maxIndex) {
      await hints.readIndex(key, index.start, index.end, read, DateTime.now());
    } else if (start != null && start > 0 && start < origin.length) {
      final end = (start + CinemaDetailCloudWarmup.maxCluster).clamp(
        0,
        origin.length,
      );
      final data = await read(start, end);
      if (current() && cinemaMkvStartsWithMedia(data)) {
        hints.primeCluster(key, start, data, DateTime.now());
      }
    }
  }
}
