import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

/// The first few ranges can be much faster than sustained reads. Recheck
/// that estimate on busy cloud media reads only. A wider window is a trial:
/// keep it only if both the network and the consecutive reader benefit.
class CinemaCloudRangeFeedback {
  static const _normal = 192;
  int _upper = CinemaCloudPrefetch.maxConnections;
  (double, double)? _prior;
  double _readerBaseline = 0, _networkBaseline = 0;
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
      // A blocked decoder can drain a backlog without receiving data
      // faster. A wider window is useful only when the wire also improved.
      final gained = reader >= _readerBaseline * 1.06 &&
          network >= _networkBaseline * 1.06;
      if ((!extended || saturated && low > 0) && (rate >= target || gained)) {
        _trial = 0;
      } else {
        if (--_trial > 0 &&
            saturated &&
            low > 0 &&
            incoming >= _networkBaseline * .7) {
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
    if (!saturated ||
        limit >= _upper ||
        high >= target * .9 ||
        low <= 0 ||
        low < high * .65) {
      return null;
    }
    // Only an active media reader reaches this controller. Near
    // realtime, try a small part of the normal host budget still unused by
    // the paced profile. No expansion on a very slow link, idle decoder,
    // large head-of-line gap, or a reader with comfortable headroom.
    final extended = limit >= _normal;
    if (extended &&
        (target < 2 << 20 ||
            rate < target * .54 ||
            rate > target * .85 ||
            low < target * .46)) {
      return null;
    }
    _prior = (delivered, incoming);
    if (prior == null ||
        incoming < prior.$2 * .8 ||
        delivered < prior.$1 * .6 ||
        rate < max(network, reader) * .88) {
      return null;
    }
    _original = limit;
    _readerBaseline = reader;
    _networkBaseline = network;
    _trial = 2;
    _prior = null;
    return min(
      extended ? _upper : _normal,
      min(limit + 32, (limit * target / rate).ceil()),
    );
  }
}

/// A paced read can take several seconds to produce even one conventional
/// throughput sample. Wait for two *contiguous* groups before a small first
/// step. Neither the number of requests nor the first packet grants capacity.
class CinemaCloudStartupWindow {
  int _at = 0, _bytes = 0, _good = 0;
  bool delivered({
    required int contiguous,
    required int elapsedMs,
    required int outstanding,
    required int target,
  }) {
    final span = contiguous - _bytes;
    final ms = elapsedMs - _at;
    if (span < 128 << 10 || ms < 180) return false;
    _bytes = contiguous;
    _at = elapsedMs;
    final rate = span * 1000 / ms;
    if (rate < 96 << 10 || rate >= target * .75 || outstanding > 1 << 20) {
      _good = 0;
      return false;
    }
    return ++_good == 2;
  }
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
    this.measuredRamp = false,
    this.verifiedCapacity = 0,
    this.mediaRead = false,
    this.canRepairGap,
    this.constrained,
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

  // Direct macOS playback can share a congested connection with discovery.
  // Start below the socket budget. Let a pair of contiguous media samples
  // earn each widening instead of multiplying a single slow lane estimate.
  final bool measuredRamp;
  bool get _guarded => measuredRamp && adaptiveLead && mediaRead;
  static const _coldCap = 20;
  // Carried only by the same immutable object, never across films. A new
  // request must still receive bytes before growing beyond the initial eight.
  final int verifiedCapacity;
  late int _confirmedCap = verifiedCapacity.clamp(_coldCap, 80);
  final _startWindow = CinemaCloudStartupWindow();

  /// Decoder media only. Header and cue probes must retain their own budget.
  final bool mediaRead;
  final bool Function()? canRepairGap;
  final bool Function()? constrained;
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
    if (!adaptiveLead || !mediaRead || _paceMedia || _failed || _repairing) {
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

  final _feedback = CinemaCloudRangeFeedback();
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
    if (rate <= 0 ||
        rate >= 64 << 10 ||
        rate * _limit >= targetBytesPerSecond ||
        _limit < 8) {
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

  int get _ceiling => _guarded ? _confirmedCap : _normalCeiling;
  int get _normalCeiling => _pacedWindow > 0
      ? max(64, _pacedWindow)
      : fastStart || targetBytesPerSecond >= 3 << 20
      ? maxConnections
      : 64;
  final _startup = Stopwatch();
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
    if (_guarded &&
        _limit == _coldCap &&
        _confirmedCap == _coldCap &&
        !_failed &&
        !_repairing &&
        _running * 4 >= _limit * 3 &&
        _next < min(horizon(), _end) &&
        _startWindow.delivered(
          contiguous: _delivered - _from,
          elapsedMs: _startup.elapsedMilliseconds,
          outstanding: _next - _delivered,
          target: targetBytesPerSecond,
        )) {
      _limit = _confirmedCap = 40;
    }
    final sampleMs = _guarded && _limit < 64
        ? 1500
        : _limit < 64 ? 2000 : 3500;
    if (elapsed < sampleMs) return;
    final goodput = (_delivered - _lastDelivered) * 1000 / elapsed;
    final arrived = _received * 1000 / elapsed;
    final busy =
        !_failed &&
        !_repairing &&
        _running * 4 >= _limit * 3 &&
        _next < min(horizon(), _end);
    if (adaptiveLead && mediaRead) {
      _sustained = min(goodput, arrived) >= targetBytesPerSecond
          ? min(2, _sustained + 1)
          : 0;
    }
    onSupply?.call(goodput.round(), arrived.round());
    if (min(goodput, arrived) < targetBytesPerSecond || _repairing) {
      _fastPeriods = 0;
    }
    _spanDelivered = _spanArrivals = _spanMs = 0;
    _period.reset();
    _lastDelivered = _delivered;
    _received = 0;
    // Single-packet responses give us no per-lane rate. A persistent
    // aggregate plateau can still justify a reversible, measured trial.
    final revised =
        adaptiveLead &&
            mediaRead &&
            (_guarded ||
                _pacedWindow > 0 ||
                _limit >= warmCapacity && _limit < 192)
        ? _feedback.step(
            limit: _limit,
            target: targetBytesPerSecond,
            delivered: goodput,
            incoming: arrived,
            saturated:
                busy && (_guarded || _pacedWindow == 0 || _limit >= _ceiling),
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
      if ((!sustained || _surplus >= 2) &&
          goodput > targetBytesPerSecond * 1.5 &&
          (!_paceMedia || arrived > targetBytesPerSecond * 1.25)) {
        _limit = max(6, _limit - max(2, _limit ~/ 8));
      }
      _declines = 0;
    } else if (previous != null &&
        goodput < previous * .65 &&
        slowerLink &&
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
              (_paceMedia &&
                  !slowerLink &&
                  goodput >= previous * .9 &&
                  (_pacedWindow == 0 || arrived >= incoming * 1.05)))) {
        _limit = min(_ceiling, _limit + min(_limit, 64));
      }
    }
    if (revised != null) {
      if (_guarded) _confirmedCap = max(_coldCap, revised);
      _pacedWindow = revised;
      _limit = revised;
    }
    if (adaptiveLead &&
        mediaRead &&
        goodput < targetBytesPerSecond &&
        arrived > goodput * 1.4 &&
        _slice > 128 << 10) {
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
    final warm = warmCapacity.clamp(8, _ceiling);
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
    final size = _adaptiveSize(offset);
    if (!adaptiveLead || !mediaRead) return size;
    // A 1 MiB request at the head of a slow queue can stall video for a
    // minute. Earn larger requests with two windows of continuous delivery.
    if (_sustained < 2 && (_fastPeriods < 2 || _paceMedia || _repairing)) {
      return min(size, 64 << 10);
    }
    // Apple silicon. Two independently fast 2 MiB spans earn larger
    // consecutive ranges. Keep the short head and the existing byte ceiling.
    // A late head, repair or paced lane demotes the very next allocation.
    final coalesce =
        _guarded &&
        _fastPeriods >= 2 &&
        !_paceMedia &&
        !_repairing &&
        !_failed &&
        offset >= 4 << 20 &&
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
          ? 64 << 10
          : 32 << 10;
    }
    if (adaptiveLead &&
        mediaRead &&
        fastStart &&
        _previous == null &&
        _slice <= 64 << 10) {
      if (offset < 256 << 10) return 16 << 10;
      if (offset < 2 << 20) return 32 << 10;
    }
    if (adaptiveLead &&
        mediaRead &&
        !_shorten &&
        (_previous == null || _previous! >= targetBytesPerSecond)) {
      return offset < 128 << 10 ? 32 << 10 : max(_slice, 64 << 10);
    }
    if (_guarded &&
        playing() &&
        _previous != null &&
        _previous! < targetBytesPerSecond &&
        _slice <= 64 << 10) {
      // Many tiny requests per second are expensive on long RTTs. Keep
      // a short leading range but amortize headers after the initial burst.
      return offset < 512 << 10 ? 16 << 10 : 32 << 10;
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

  // Keep already requested bytes, but stop feeding an enlarged parallel
  // queue while the Mac is under pressure. This caps repair lanes as well.
  int get _dispatchLimit => constrained?.call() == true
      ? min(_coldCap, _limit)
      : _limit;

  void _fill() {
    if (_stopped || _failed) return;
    // Revisit the blocked head before assigning the next freed lane.
    // A timeout often fires while ALL lanes are in use or only one later
    // block has arrived. That is not a reason to miss repair forever.
    if (adaptiveLead &&
        _queue.isNotEmpty &&
        _queue.first.checked &&
        !_queue.first.done &&
        !_queue.first.repaired &&
        _running < _dispatchLimit) {
      unawaited(_repair(_queue.first));
    }
    final cap = playing() ? _dispatchLimit : min(_dispatchLimit, 6);
    final boundary = min(horizon(), _end);
    final until = min(boundary, _delivered + maxAhead);
    // 8 KiB blocks exhaust a count-only queue on a single late reply.
    // Keep the same socket and byte budgets, allowing up to 8 MiB in
    // tiny queued blocks to keep the other lanes working across that gap.
    final tiny = _highDemand && _shorten && _slice <= 64 << 10 && playing();
    final queueLimit = (tiny ? 4 : 2) * cap;
    while (_running < cap && _queue.length < queueLimit && _next < until) {
      final size = _pieceSize(_next - _from);
      final end = min(_next + size, until);
      // Don't issue a tiny request for every network packet consumed.
      if (end - _next < size && end < boundary) break;
      final block = _Block(_next, end);
      _next = end;
      _queue.add(block);
      _running++;
      unawaited(_load(block));
    }
    // The decoder can hold a full horizon for minutes while paused. This
    // is backpressure, not a slow network. Sample only time with a live
    // transfer, leaving the separate repair cooldown on wall-clock time.
    if (_guarded) {
      if (_running == 0) {
        _period.stop();
        _startup.stop();
      } else {
        _period.start();
        _startup.start();
      }
    }
  }

  // One isolated straggler can hold back megabytes already delivered by
  // other lanes. Race just its missing suffix, on an idle socket, without
  // expanding concurrency or treating a globally slow origin as a gap.
  Future<void> _repair(_Block block) async {
    if (_stopped ||
        _failed ||
        _repairing ||
        block.done ||
        block.repaired ||
        _running >= _dispatchLimit ||
        _queue.isEmpty ||
        !identical(_queue.first, block) ||
        !playing() ||
        canRepairGap?.call() != true ||
        _queue
                .skip(1)
                .where((b) => b.done && b.failure == null)
                .take(2)
                .length <
            2 ||
        _repairAge.isRunning &&
            _repairAge.elapsed <
                (adaptiveLead
                    ? const Duration(milliseconds: 1800)
                    : const Duration(seconds: 4))) {
      return;
    }
    final initial = block.used;
    final length = block.data.length - initial;
    if (length <= 0 || length > (adaptiveLead ? 1 << 20 : 256 << 10)) return;
    _repairAge
      ..reset()
      ..start();
    _repairing = block.repaired = true;
    _running++;
    try {
      final tail = Uint8List(length);
      var cursor = 0;
      await for (final bytes in fetch(block.start + initial, block.end)) {
        if (_stopped ||
            _failed ||
            block.done ||
            bytes.length > length - cursor) {
          return;
        }
        tail.setRange(cursor, cursor + bytes.length, bytes);
        cursor += bytes.length;
      }
      if (cursor != length || _stopped || _failed || block.done) return;
      // Preserve every byte the decoder has consumed. Do not splice
      // conflicting transfers, even when an upstream reused a validator.
      for (int i = initial; i < block.used; i++) {
        if (tail[i - initial] != block.data[i]) return;
      }
      block.data.setRange(
        block.used,
        block.data.length,
        tail,
        block.used - initial,
      );
      // Account for the missing suffix exactly once. Overlapping bytes
      // already arrived on the primary, even when that stream lost the race.
      _received += length - (block.used - initial);
      block.used = block.data.length;
      block.done = true;
      block.signal();
    } on Exception {
      // The primary read still owns the response and its normal retries.
    } finally {
      _running--;
      _repairing = false;
      _fill();
    }
  }

  Future<void> _load(_Block block) async {
    final watch = Stopwatch()..start();
    var firstMs = -1, firstBytes = 0;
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
        // Progress cancels a pending gap, not a repair already in flight.
        // Otherwise the next unrelated completion can start a duplicate
        // transfer just as the original lane resumes.
        if (_guarded) block.checked = false;
        block.signal();
        if (adaptiveLead && mediaRead && _pacedWindow == 0) {
          if (firstMs == -1) {
            firstMs = watch.elapsedMilliseconds;
            firstBytes = block.used;
          } else if (firstMs >= 0 && block.used - firstBytes >= 8192) {
            _observeLane(
              block.used - firstBytes,
              watch.elapsedMilliseconds - firstMs,
            );
            firstMs = -2;
          }
        }
        // The transport validates the grant, entity and exact byte interval
        // before yielding. Grow only once per responding lane, never per packet.
        if ((fastStart || adaptiveLead) &&
            _ramping &&
            block.used == part.length) {
          _growWindow();
          _fill();
        }
      }
      if (block.done) return;
      if (!_stopped && block.used != block.data.length) {
        throw const FormatException('夸克分片未读完');
      }
      if (!_stopped) _sample(block.used, watch.elapsedMilliseconds);
    } catch (error, trace) {
      if (block.done) return;
      _failed = true;
      block.failure = (error, trace);
    } finally {
      _running--;
      block.done = true;
      block.signal();
      _fill();
    }
  }

  Stream<List<int>> read(int start, int end) async* {
    _end = end;
    _from = _delivered = _lastDelivered = _next = start;
    _startup.start();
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
          if (canRepairGap != null &&
              !block.repaired &&
              !_failed &&
              (!block.checked || adaptiveLead) &&
              mediaRead &&
              playing()) {
            // A single late slice here holds back the demuxer after a
            // start or seek. Require two completed neighbours, a spare lane
            // and the strong entity validator as for any other gap.
            const startupGap = Duration(milliseconds: 300);
            final leading = _guarded && _delivered - _from < 128 << 10;
            await block.more().timeout(
              leading && startupGap < gapTimeout ? startupGap : gapTimeout,
              onTimeout: () {
                _fastPeriods = 0;
                block.checked = true;
                unawaited(_repair(block));
              },
            );
          } else {
            await block.more();
          }
        }
      }
    } finally {
      _closed = true;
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
