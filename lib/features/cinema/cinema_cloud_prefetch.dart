import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

/// The first few ranges can be much faster than sustained reads. Recheck
/// that estimate on busy Mini media reads only. A wider window is a trial:
/// keep it only if both the network and the consecutive reader benefit.
class CinemaMiniRangeFeedback {
  static const _normal = 192;
  int _upper = CinemaCloudPrefetch.maxConnections;
  (double, double)? _prior;
  double _baseline = 0;
  int _original = 0, _trial = 0, _cooldown = 0;

  // A seek must not inherit a trial that has not helped this file yet.
  int confirmed(int limit) => _trial > 0 ? min(_original, limit) : limit;

  int? step({
    required int limit,
    required int target,
    required double delivered,
    required double incoming,
    required bool saturated,
  }) {
    final prior = _prior;
    _prior = null;
    if (_cooldown > 0) {
      _cooldown--;
      return null;
    }
    final low = min(delivered, incoming);
    final high = max(delivered, incoming);
    // One block can straddle a sampling boundary. Compare both clocks
    // over a pair of busy intervals instead of chasing alternating bursts.
    final network = prior == null ? incoming : (prior.$2 + incoming) / 2;
    final reader = prior == null ? delivered : (prior.$1 + delivered) / 2;
    final rate = min(network, reader);
    if (_trial > 0) {
      final extended = _original >= _normal;
      if ((!extended || saturated && low > 0) &&
          (rate >= target || rate >= _baseline * 1.06)) {
        _trial = 0;
      } else {
        if (--_trial > 0 && saturated && low > 0 && incoming >= _baseline * .7) {
          _prior = (delivered, incoming);
          return null;
        }
        _trial = 0;
        _cooldown = 5;
        // Do not retry a failed extension on this reader. An early stop or
        // a saturated shared link is not a reason to keep adding work.
        if (extended) _upper = min(_upper, _original);
        return min(_original, limit);
      }
    }
    if (!saturated || limit >= _upper || high >= target * .9 ||
        low <= 0 || low < high * .65) {
      return null;
    }
    // Only the Mini's active media reader reaches this controller. Near
    // realtime, try a small part of the normal host budget still unused by
    // the paced profile. No expansion on a very slow link, idle decoder,
    // large head-of-line gap, or a reader with comfortable headroom.
    final extended = limit >= _normal;
    if (extended && (target < 2 << 20 || rate < target * .54 ||
        rate > target * .85 || low < target * .46)) {
      return null;
    }
    _prior = (delivered, incoming);
    if (prior == null || incoming < prior.$2 * .8 || delivered < prior.$1 * .6 ||
        rate < max(network, reader) * .88) {
      return null;
    }
    _original = limit;
    _baseline = rate;
    _trial = 2;
    _prior = null;
    return min(extended ? _upper : _normal,
        min(limit + 32, (limit * target / rate).ceil()));
  }
}

/// Evidence for a single Mini file, never shared between accounts or titles.
/// A high TTFB alone is not evidence of a slow response body. On some CDNs
/// the first packet arrives promptly, then every additional packet is paced.
class CinemaMiniRangeProfile {
  bool? _compact;
  int _packetKiB = 6;
  bool get compact => _compact == true;
}

/// Short adjacent byte ranges for a *single* validated, immutable object.
/// Network workers refill on completion, independently of the decoder. The
/// consumer sees only consecutive bytes and owns the lifetime of the client.
class CinemaCloudPrefetch {
  CinemaCloudPrefetch({
    required this.fetch,
    required this.horizon,
    required this.cancelled,
    required this.playing,
    this.targetBytesPerSecond = 5 << 20,
    this.onCapacity,
    this.onSupply,
    this.warmCapacity = 8,
    this.fastStart = false,
    this.adaptiveLead = false,
    this.mediaRead = false,
    this.miniProfile,
    this.canRepairGap,
    this.gapTimeout = const Duration(milliseconds: 950),
  });

  final Stream<List<int>> Function(int start, int end) fetch;
  final int Function() horizon;
  final bool Function() cancelled;
  final bool Function() playing;
  final int targetBytesPerSecond;
  final int warmCapacity;
  final bool fastStart;
  final bool adaptiveLead;

  /// Decoder media only. Header and cue probes must retain their own budget.
  final bool mediaRead;
  final CinemaMiniRangeProfile? miniProfile;
  static const _prefix = 6 << 10;
  int _observations = 0, _slowBodies = 0;
  int _fullPackets = 0, _longTails = 0, _comfortable = 0;
  int _packetDelay = 0, _responses = 0;

  // A slow second packet can hold up an entire queue of complete ranges.
  // Back off by 1 KiB only on measured payload delays; normal TTFB jitter
  // and a healthy reader are not reasons to increase the request rate.
  void _measureTail(int length, int prefix, int firstMs, int bodyMs) {
    if (!_compact || prefix <= 0 || length != miniProfile!._packetKiB << 10) return;
    _packetDelay += firstMs;
    _responses++;
    if (miniProfile!._packetKiB <= 4) return;
    ++_fullPackets;
    if (prefix < length && bodyMs >= 300) ++_longTails;
    if (_fullPackets >= 128) {
      if (_longTails >= 12) {
        miniProfile!._packetKiB--;
        _comfortable = 0;
      }
      _longTails = _fullPackets = 0;
    }
  }
  bool get _selectedMini => adaptiveLead && mediaRead && miniProfile != null;
  bool get _compact => _selectedMini && miniProfile!.compact;
  // Budget for roughly a third of a second per independent request.
  // Restore only a previously confirmed window, still under the normal
  // Mini ceiling. Earlier probes, a previous movie and metadata do not count.
  int get _compactCap => max(
    warmCapacity,
    (targetBytesPerSecond / (16 << 10)).ceil(),
  ).clamp(8, 192);

  // Keep byte-range decisions local to the active reader. Unknown, mixed
  // and single-packet probes must all converge, including a cold seek that
  // interrupts the previous sample. Never infer pacing from DNS/TLS time.
  void _bodySample(int firstBytes, int bytes, int elapsedMs) {
    if (!_selectedMini || miniProfile!._compact != null || bytes < 16 << 10 ||
        !playing() || _failed) {
      return;
    }
    if (firstBytes < bytes && elapsedMs >= 180 &&
        (bytes - firstBytes) * 1000 < elapsedMs * (64 << 10)) {
      _slowBodies++;
    }
    if (++_observations < 6) return;
    miniProfile!._compact = _slowBodies >= 4;
    if (_compact) _compactWindow();
  }

  void _compactWindow() {
    _pacedWindow = _compactCap;
    _limit = min(_limit, _pacedWindow);
    _ramping = _limit < _pacedWindow;
    _slice = _prefix;
  }

  final bool Function()? canRepairGap;
  final Duration gapTimeout;
  bool _repairing = false;
  // The rate sampling interval resets after 2–3.5 seconds. A four-second
  // repair cooldown needs its own monotonic clock.
  final _repairAge = Stopwatch();

  final void Function(int)? onCapacity;
  final void Function(int deliveredPerSecond, int arrivedPerSecond)? onSupply;
  // Same one-host ceiling as the Mac downloader. This is a ceiling for
  // one actively consumed high-bitrate object, never an initial fan-out.
  static const maxConnections = 256;
  static const maxAhead = 24 << 20;

  // Share Mini's media lane budget across busy household readers. Keep
  // granted requests intact on joins; only pace new dispatch. A paused
  // reader at its waterline, an index or a completed seek takes no share.
  static int _busyMiniReaders = 0;
  void _acquire() {
    if (_running++ == 0 && _selectedMini) _busyMiniReaders++;
  }

  void _release() {
    if (--_running == 0 && _selectedMini && !_closed) _busyMiniReaders--;
  }

  // An outstanding getUrl may never settle after a socket pool closes.
  // Wake the ordered consumer independently of individual lane futures.
  void cancel() {
    if (_closed) return;
    _closed = true;
    if (_selectedMini && _running > 0) _busyMiniReaders--;
    if (_queue.isNotEmpty) _queue.first.signal();
  }

  int get _dispatchLimit {
    if (!_selectedMini) return _limit;
    final n = _busyMiniReaders + (_running == 0 ? 1 : 0);
    return n <= 1 ? _limit : min(_limit, max(8, maxConnections ~/ n));
  }
  final _queue = Queue<_Block>();
  bool _closed = false, _failed = false;
  int _running = 0, _next = 0, _from = 0, _delivered = 0;
  int _limit = 8, _slice = 64 << 10;
  int _lastDelivered = 0;
  double? _previous, _previousArrival;
  int _end = 0, _declines = 0, _surplus = 0;
  int _received = 0;
  // Once a seek has a valid reply it can re-use a known window. Keep
  // gradual growth, and never refetch the same range to reach the cap.
  bool _ramping = true;
  // Carry the learned small-block window to a distant seek. A new file or
  // a metadata read always starts cold. Slow contiguous delivery is the
  // signal to trim a piece, never to exceed the connection ceiling.
  // For high bitrate originals a long tail on just one slice can starve
  // the decoder even when most lanes have already finished. Shorten on
  // the measured slow path before we hit the hard cap.
  bool get _highDemand => targetBytesPerSecond >= 4 << 20;
  int get _shortWindow => _highDemand ? _ceiling * 3 ~/ 4 : _ceiling;
  late bool _shorten = fastStart && mediaRead && warmCapacity >= _shortWindow;
  // The first probe may be fast even when each subsequent range is paced.
  // Learn from several independent transfers, excluding DNS/TTFB. Do not
  // apply this profile to metadata readers, idle prefetch or failed grants.
  final _laneRates = <int>[];
  int _pacedWindow = 0;
  int _sustained = 0;
  // At high throughput an entire reserve may fill before two timer
  // samples. Also measure two independent consecutive 2 MiB spans. Only
  // trust bytes BOTH received and delivered, never a burst behind a gap.
  int _fastPeriods = 0, _spanDelivered = 0, _spanArrivals = 0, _spanMs = 0;

  void _sampleFastSpan(int elapsed) {
    if (!_selectedMini || miniProfile!._compact != false || _paceMedia || _failed || _repairing) {
      return;
    }
    final contiguous = _delivered - _lastDelivered;
    final amount = min(contiguous - _spanDelivered, _received - _spanArrivals);
    if (amount < 2 << 20) return;
    final ms = max(1, elapsed - _spanMs);
    final threshold = max(8 << 20, targetBytesPerSecond * 2);
    _fastPeriods = amount * 1000 >= threshold * ms && _slice >= 512 << 10
        ? min(2, _fastPeriods + 1)
        : 0;
    _spanDelivered = contiguous;
    _spanArrivals = _received;
    _spanMs = elapsed;
  }


  final _feedback = CinemaMiniRangeFeedback();
  bool get _paceMedia => fastStart || _pacedWindow > 0;

  void _observeLane(int bytes, int millis) {
    if (_pacedWindow != 0 || _failed || !playing()) return;
    _laneRates.add((bytes * 1000) ~/ max(1, millis));
    if (_laneRates.length != 6) return;
    _laneRates.sort();
    final rate = _laneRates[3];
    // Initial ranges may be served from a hot edge cache. Keep observing
    // independent payloads until we have actually identified a paced link.
    _laneRates.clear();
    if (rate <= 0 || rate >= 64 << 10 ||
        rate * _limit >= targetBytesPerSecond || _limit < 8) {
      return;
    }
    if (_selectedMini) {
      miniProfile!._compact = true;
      _compactWindow();
      return;
    }
    // Raise the ramp by one step only. Further growth depends on measured
    // aggregate arrival and contiguous delivery, never the lane estimate.
    _pacedWindow = (targetBytesPerSecond * 1.12 / rate).ceil().clamp(8, 192);
    _limit = min(_ceiling, max(_limit, min(_pacedWindow, _limit + 32)));
    _ramping = false;
    _slice = 16 << 10;
    _fill();
  }

  int get _ceiling => _pacedWindow > 0
      ? max(64, _pacedWindow)
      : fastStart || targetBytesPerSecond >= 3 << 20 ? maxConnections : 64;
  final _period = Stopwatch();
  final _samples = <int>[];
  bool get _stopped => _closed || cancelled();

  // An initial small packet or an out-of-order burst is not a throughput
  // measurement. Grow blocks on fast links to keep request and CPU cost down.
  void _sample(int bytes, int ms) {
    if (bytes >= ((_paceMedia && mediaRead ? 8 : 64) << 10)) {
      _samples.add((bytes * 1000) ~/ max(1, ms));
      if (_samples.length >= 6) {
        _samples.sort();
        final rate = _samples[_samples.length ~/ 2];
        _samples.clear();
        _slice = rate >= 2 << 20
            ? 1 << 20
            : rate >= 512 << 10
            ? 512 << 10
            : rate >= 140 << 10
            ? 128 << 10
            : _paceMedia && mediaRead && rate < 48 << 10
            ? 16 << 10
            : 64 << 10;
      }
    }
    if (!playing()) return;
    if (!fastStart && !adaptiveLead) _growWindow();
    final elapsed = _period.elapsedMilliseconds;
    _sampleFastSpan(elapsed);
    if (elapsed < (_limit < 64 ? 2000 : 3500)) return;
    final goodput = (_delivered - _lastDelivered) * 1000 / elapsed;
    final arrived = _received * 1000 / elapsed;
    final busy = !_failed && !_repairing && _running * 4 >= _limit * 3 &&
        _next < min(horizon(), _end);
    if (adaptiveLead && mediaRead) {
      if (_compact && miniProfile!._packetKiB < 6) {
        final rate = min(goodput, arrived);
        _comfortable = rate >= targetBytesPerSecond * 1.12 ? _comfortable + 1 : 0;
        // If RTT dominates even the smallest reads, give each response more
        // work instead of opening more connections. Increase gradually.
        final latencyBound = _responses >= 128 && _packetDelay > 235 * _responses &&
            miniProfile!._packetKiB == 4 && rate < targetBytesPerSecond * .85;
        if (_comfortable >= 2 || latencyBound) {
          miniProfile!._packetKiB++;
          _fullPackets = _longTails = _comfortable = 0;
        }
      }
      _packetDelay = _responses = 0;
      _sustained = min(goodput, arrived) >= targetBytesPerSecond
          ? min(2, _sustained + 1) : 0;
    }
    onSupply?.call(goodput.round(), arrived.round());
    if (min(goodput, arrived) < targetBytesPerSecond || _repairing) _fastPeriods = 0;
    _spanDelivered = _spanArrivals = _spanMs = 0;
    _period.reset();
    _lastDelivered = _delivered;
    _received = 0;
    // Single-packet responses give us no per-lane rate. A persistent
    // aggregate plateau can still justify a reversible, measured trial.
    final revised = adaptiveLead && mediaRead &&
        (_pacedWindow > 0 || _limit >= warmCapacity && _limit < 192)
        ? _feedback.step(
            limit: _limit,
            target: targetBytesPerSecond,
            delivered: goodput,
            incoming: arrived,
            saturated: busy && (_pacedWindow == 0 || _limit >= _ceiling),
          )
        : null;
    final previous = _previous;
    final incoming = _previousArrival;
    // A single late range blocks the decoder. A subsequent burst of those
    // bytes is not evidence that the network got faster, either.
    final slowerLink =
        !_paceMedia || incoming == null || arrived < incoming * .75;
    // After an out-of-order gap closes, delivered bytes can spike for
    // one interval without any increase in upstream capacity. Require
    // two actual arrival windows before retiring a short media window.
    final sustained = _paceMedia && mediaRead && _shorten;
    if (sustained && min(goodput, arrived) > targetBytesPerSecond * 1.2) {
      _surplus++;
    } else {
      _surplus = 0;
    }
    if (goodput >= targetBytesPerSecond) {
      _ramping = false;
      if ((!sustained || _surplus >= 2) && (!_compact || busy) &&
          goodput > targetBytesPerSecond * 1.5 &&
          (!_paceMedia || arrived > targetBytesPerSecond * 1.25)) {
        _limit = max(6, _limit - max(2, _limit ~/ 8));
      }
      _declines = 0;
    } else if (previous != null && goodput < previous * .65 && slowerLink &&
        (!_compact || _limit > _compactCap || arrived < targetBytesPerSecond * .35) &&
        !(adaptiveLead && mediaRead && arrived > goodput * 1.4)) {
      // A single slow first block is common. Only back off after two
      // consecutive poor samples, without cancelling bytes already paid for.
      if (++_declines >= 2) {
        _ramping = false;
        _limit = max(8, _paceMedia ? _limit * 3 ~/ 4 : _limit ~/ 2);
        _declines = 0;
      }
    } else {
      _declines = 0;
      // Never scale on a burst of queued blocks alone. Grow in bounded
      // increments while both the link and the decoder still need bytes.
      if (arrived < targetBytesPerSecond &&
          goodput > 0 &&
          (previous == null ||
              goodput > previous * 1.1 ||
              (_paceMedia && !slowerLink && goodput >= previous * .9 &&
                  (_pacedWindow == 0 || arrived >= incoming * 1.05)))) {
        _limit = min(_ceiling, _limit + min(_limit, 64));
      }
    }
    if (revised != null) {
      _pacedWindow = revised;
      _limit = revised;
    }
    if (adaptiveLead && mediaRead && goodput < targetBytesPerSecond &&
        arrived > goodput * 1.4 && _slice > 128 << 10) {
      // Smaller intervals bound the loss when one lane is late.
      _slice = 128 << 10;
    }
    if (_paceMedia &&
        mediaRead &&
        _limit >= _shortWindow &&
        goodput < targetBytesPerSecond &&
        arrived < targetBytesPerSecond &&
        _slice <= 64 << 10) {
      _shorten = true;
    } else if (_surplus >= 2 || _slice > 64 << 10) {
      _shorten = false;
    }
    _previous = previous == null ? goodput : .5 * (previous + goodput);
    _previousArrival = incoming == null ? arrived : .5 * (incoming + arrived);
    onCapacity?.call(_feedback.confirmed(_limit));
  }

  void _growWindow() {
    if (!_ramping || _failed || _stopped || !playing()) return;
    final warm = _compact ? _pacedWindow : warmCapacity.clamp(8, _ceiling);
    // A capacity retained across ranges is a ceiling, never a command
    // to start every old socket during the first decoder read.
    if (adaptiveLead && _limit >= warm) {
      _ramping = false;
      return;
    }
    _limit = min(warm, _limit + min(_limit, 32));
    _ramping = _limit < warm;
  }

  // Small leading pieces limit the time spent waiting for a missing gap
  // before the first keyframe. Switch back to large reads for the rest.
  int _pieceSize(int offset) {
    if (_selectedMini && playing()) {
      // Deliver the decoder prefix first. Only eight longer ranges are
      // needed to compare the first packet with the rest of the response.
      if (_compact || miniProfile!._compact == null) {
        // For new TLS connections the first payload can be smaller than
        // on a keep-alive socket. Avoid a long tail on the decoder's head.
        final lead = _compact ? 2 << 20 : 128 << 10;
        if (offset < lead) return 4 << 10;
        if (_compact) return miniProfile!._packetKiB << 10;
        if (offset < lead + 8 * (16 << 10)) {
          return 16 << 10;
        }
        return _prefix;
      }
    }
    final size = _adaptiveSize(offset);
    if (!adaptiveLead || !mediaRead) return size;
    // A 1 MiB request at the head of a slow queue can stall video for a
    // minute. Earn larger requests with two windows of continuous delivery.
    if (_repairing || _sustained < 2 && (_fastPeriods < 2 || _paceMedia)) {
      return min(size, 64 << 10);
    }
    // Earn larger ranges only after two independent, fast 2 MiB spans.
    // Never inflate the slow-link probe or a repair behind a blocked head.
    final coalesce = _selectedMini && !_compact && _fastPeriods >= 2 &&
        !_paceMedia && !_repairing && !_failed && offset >= 4 << 20 &&
        (_queue.isEmpty || !_queue.first.checked);
    return min(size, coalesce ? 512 << 10 : 256 << 10);
  }

  int _adaptiveSize(int offset) {
    // Mini: a measured slow single stream benefits from a short head and
    // gradual ramp. A fast or unknown link keeps the ordinary range sizes.
    if (_pacedWindow > 0 && _slice <= 64 << 10 && playing()) {
      // Bound time lost to one slow first range. Avoid needless tiny
      // requests once sequential delivery catches up with this file.
      if (offset < 6 << 20) return 16 << 10;
      return _previous != null && _previous! >= targetBytesPerSecond
          ? 64 << 10 : 32 << 10;
    }
    if (adaptiveLead && mediaRead && fastStart &&
        _previous == null && _slice <= 64 << 10) {
      if (offset < 256 << 10) return 16 << 10;
      if (offset < 2 << 20) return 32 << 10;
    }
    if (adaptiveLead && mediaRead && !_shorten &&
        (_previous == null || _previous! >= targetBytesPerSecond)) {
      return offset < 128 << 10 ? 32 << 10 : max(_slice, 64 << 10);
    }
    if (fastStart && playing()) {
      if (!mediaRead) {
        if (offset < 512 << 10) return 16 << 10;
        if (offset < 4 << 20) return 32 << 10;
        return _slice;
      }
      if (offset < 4 << 20 && _slice <= 64 << 10) return 8 << 10;
      if (_shorten && _slice <= 64 << 10) {
        return (_highDemand ? 8 : 12) << 10;
      }
      if (offset < 12 << 20 && _slice <= 64 << 10) return 16 << 10;
    }
    return offset < 128 << 10 ? 32 << 10 : _slice;
  }

  void _fill() {
    if (_stopped || _failed) return;
    // Revisit the blocked head before assigning the next freed lane.
    // A timeout often fires while ALL lanes are in use or only one later
    // block has arrived. That is not a reason to miss repair forever.
    if (adaptiveLead && _queue.isNotEmpty && _queue.first.checked &&
        !_queue.first.done && !_queue.first.repaired && _running < _dispatchLimit) {
      unawaited(_repair(_queue.first));
    }
    final cap = playing() ? _dispatchLimit : min(_limit, 6);
    final boundary = min(horizon(), _end);
    final until = min(boundary, _delivered + maxAhead);
    // 8 KiB blocks exhaust a count-only queue on a single late reply.
    // Keep the same socket and byte budgets, allowing up to 8 MiB in
    // tiny queued blocks to keep the other lanes working across that gap.
    final tiny = _highDemand && _shorten && _slice <= 64 << 10 && playing();
    // A single late response must not idle every other lane. Bound the
    // reorder queue by both the request count and the existing byte budget.
    final queueLimit = _selectedMini && miniProfile!._compact != false && playing()
        ? min(8 * cap, (8 << 20) ~/ _prefix)
        : (tiny ? 4 : 2) * cap;
    while (_running < cap && _queue.length < queueLimit && _next < until) {
      final size = _pieceSize(_next - _from);
      final end = min(_next + size, until);
      // Don't issue a tiny request for every network packet consumed.
      if (end - _next < size && end < boundary) break;
      final block = _Block(_next, end);
      _next = end;
      _queue.add(block);
      _acquire();
      unawaited(_load(block));
    }
  }

  // One isolated straggler can hold back megabytes already delivered by
  // other lanes. Race just its missing suffix, on an idle socket, without
  // expanding concurrency or treating a globally slow origin as a gap.
  Future<void> _repair(_Block block) async {
    if (_stopped || _failed || _repairing || block.done || block.repaired ||
        _running >= _dispatchLimit || _queue.isEmpty || !identical(_queue.first, block) ||
        !playing() || canRepairGap?.call() != true ||
        _queue.skip(1).where((b) => b.done && b.failure == null).take(2).length < 2 ||
        _repairAge.isRunning && _repairAge.elapsed < (adaptiveLead
            ? const Duration(milliseconds: 1800) : const Duration(seconds: 4))) {
      return;
    }
    final initial = block.used;
    final length = block.data.length - initial;
    if (length <= 0 || length > (adaptiveLead ? 1 << 20 : 256 << 10)) return;
    _fastPeriods = _sustained = 0;
    _repairAge..reset()..start();
    _repairing = block.repaired = true;
    _acquire();
    try {
      final tail = Uint8List(length);
      var cursor = 0;
      await for (final bytes in fetch(block.start + initial, block.end)) {
        if (_stopped || _failed || block.done || bytes.length > length-cursor) return;
        tail.setRange(cursor,cursor+bytes.length,bytes);
        cursor += bytes.length;
      }
      if (cursor != length || _stopped || _failed || block.done) return;
      // Preserve every byte the decoder has consumed. Do not splice
      // conflicting transfers, even when an upstream reused a validator.
      for (int i=initial; i<block.used; i++) {
        if (tail[i-initial] != block.data[i]) return;
      }
      block.data.setRange(block.used,block.data.length,tail,block.used-initial);
      block.used = block.data.length;
      block.done = true;
      block.signal();
    } on Exception {
      // The primary read still owns the response and its normal retries.
    } finally {
      _release();
      _repairing = false;
      _fill();
    }
  }

  Future<void> _load(_Block block) async {
    final watch = Stopwatch()..start();
    var firstMs = -1, firstBytes = 0;
    var sampled = false;
    try {
      await for (final part in fetch(block.start, block.end)) {
        if (_stopped || block.done) return;
        if (part.isEmpty) continue;
        if (part.length > block.data.length - block.used) {
          throw const FormatException('夸克分片超出请求范围');
        }
        block.data.setRange(block.used, block.used + part.length, part);
        block.used += part.length;
        _received += part.length;
        block.signal();
        if (adaptiveLead && mediaRead && (_pacedWindow == 0 || _compact)) {
          if (firstMs == -1) {
            firstMs = watch.elapsedMilliseconds;
            firstBytes = block.used;
          } else if (!sampled && block.used - firstBytes >= 8192) {
            _observeLane(block.used - firstBytes, watch.elapsedMilliseconds - firstMs);
            sampled = true;
          }
        }
        // The transport validates the grant, entity and exact byte interval
        // before yielding. Grow only once per responding lane, never per packet.
        if ((fastStart || adaptiveLead) && _ramping && block.used == part.length) {
          _growWindow();
          _fill();
        }
      }
      if (block.done) return;
      if (!_stopped && block.used != block.data.length) {
        throw const FormatException('夸克分片未读完');
      }
      if (!_stopped && firstMs >= 0) {
        final tailMs = watch.elapsedMilliseconds - firstMs;
        _bodySample(firstBytes, block.used, tailMs);
        _measureTail(block.used, firstBytes, firstMs, tailMs);
      }
      if (!_stopped) _sample(block.used, watch.elapsedMilliseconds);
    } catch (error, trace) {
      if (block.done) return;
      _failed = true;
      block.failure = (error, trace);
    } finally {
      _release();
      block.done = true;
      block.signal();
      _fill();
    }
  }

  Stream<List<int>> read(int start, int end) async* {
    _end = end;
    _from = _delivered = _lastDelivered = _next = start;
    // fastStart on an active Mini is set only by a measured slow cloud
    // probe. Do not insert another round of long probes before a keyframe.
    if (_selectedMini && fastStart && playing() && miniProfile!._compact == null) {
      miniProfile!._compact = true;
      miniProfile!._packetKiB = 5;
    }
    if (_compact) _compactWindow();
    _period.start();
    try {
      while (!_stopped && _delivered < end) {
        _fill();
        if (_queue.isEmpty) break;
        final block = _queue.first;
        final offset = _delivered - block.start;
        // A complete byte count alone is not a completed HTTP response.
        // Keep its final byte pending until length and EOF have both passed.
        final to =
            block.end == end && block.used == block.data.length && !block.done
            ? block.used - 1
            : block.used;
        if (block.done && block.failure != null) {
          final (error, trace) = block.failure!;
          Error.throwWithStackTrace(error, trace);
        }
        if (offset < to) {
          _delivered = block.start + to;
          yield Uint8List.sublistView(block.data, offset, to);
        } else if (block.done) {
          _queue.removeFirst();
        } else {
          if (canRepairGap != null && !block.repaired && !_failed &&
              (!block.checked || adaptiveLead) && mediaRead && playing()) {
            // An isolated gap in the decoder prefix delays every subsequent
            // byte. For a validated Mini stream, revisit it sooner during
            // startup/seek. _repair still needs two later completions, a
            // free lane, the original validator and the normal cooldown.
            final urgent = _selectedMini && _delivered - start < 512 << 10 &&
                gapTimeout > const Duration(milliseconds: 220) && !block.checked;
            final wait = urgent ? const Duration(milliseconds: 220) : gapTimeout;
            await block.more().timeout(wait, onTimeout: () {
              block.checked = true;
              unawaited(_repair(block));
            });
          } else {
            await block.more();
          }
        }
      }
    } finally {
      cancel();
      _queue.clear();
      _period.stop();
    }
  }
}

class _Block {
  _Block(this.start, this.end) : data = Uint8List(end - start);
  final int start, end;
  final Uint8List data;
  int used = 0;
  bool done = false, repaired = false, checked = false;
  (Object, StackTrace)? failure;
  Completer<void>? _change;
  Future<void> more() => (_change ??= Completer<void>()).future;
  void signal() {
    _change?.complete();
    _change = null;
  }
}
