import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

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
    this.warmCapacity = 8,
    this.fastStart = false,
    this.mediaRead = false,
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

  /// Decoder media only. Header and cue probes must retain their own budget.
  final bool mediaRead;
  final bool Function()? canRepairGap;
  final Duration gapTimeout;
  bool _repairing = false;
  Duration? _lastRepair;

  final void Function(int)? onCapacity;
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
  int get _ceiling =>
      fastStart || targetBytesPerSecond >= 3 << 20 ? maxConnections : 64;
  final _period = Stopwatch();
  final _samples = <int>[];
  bool get _stopped => _closed || cancelled();

  // An initial small packet or an out-of-order burst is not a throughput
  // measurement. Grow blocks on fast links to keep request and CPU cost down.
  void _sample(int bytes, int ms) {
    if (bytes >= ((fastStart && mediaRead ? 8 : 64) << 10)) {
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
            : fastStart && mediaRead && rate < 48 << 10
            ? 16 << 10
            : 64 << 10;
      }
    }
    if (!playing()) return;
    if (!fastStart) _growWindow();
    final elapsed = _period.elapsedMilliseconds;
    if (elapsed < (_limit < 64 ? 2000 : 3500)) return;
    final goodput = (_delivered - _lastDelivered) * 1000 / elapsed;
    final arrived = _received * 1000 / elapsed;
    _period.reset();
    _lastDelivered = _delivered;
    _received = 0;
    final previous = _previous;
    final incoming = _previousArrival;
    // A single late range blocks the decoder. A subsequent burst of those
    // bytes is not evidence that the network got faster, either.
    final slowerLink =
        !fastStart || incoming == null || arrived < incoming * .75;
    // After an out-of-order gap closes, delivered bytes can spike for
    // one interval without any increase in upstream capacity. Require
    // two actual arrival windows before retiring a short media window.
    final sustained = fastStart && mediaRead && _shorten;
    if (sustained && min(goodput, arrived) > targetBytesPerSecond * 1.2) {
      _surplus++;
    } else {
      _surplus = 0;
    }
    if (goodput >= targetBytesPerSecond) {
      _ramping = false;
      if ((!sustained || _surplus >= 2) &&
          goodput > targetBytesPerSecond * 1.5 &&
          (!fastStart || arrived > targetBytesPerSecond * 1.25)) {
        _limit = max(6, _limit - max(2, _limit ~/ 8));
      }
      _declines = 0;
    } else if (previous != null && goodput < previous * .65 && slowerLink) {
      // A single slow first block is common. Only back off after two
      // consecutive poor samples, without cancelling bytes already paid for.
      if (++_declines >= 2) {
        _ramping = false;
        _limit = max(8, fastStart ? _limit * 3 ~/ 4 : _limit ~/ 2);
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
              (fastStart && !slowerLink && goodput >= previous * .9))) {
        _limit = min(_ceiling, _limit + min(_limit, 64));
      }
    }
    if (fastStart &&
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
    onCapacity?.call(_limit);
  }

  void _growWindow() {
    if (!_ramping || _failed || _stopped || !playing()) return;
    final warm = warmCapacity.clamp(8, _ceiling);
    _limit = min(warm, _limit + min(_limit, 32));
    _ramping = _limit < warm;
  }

  // Small leading pieces limit the time spent waiting for a missing gap
  // before the first keyframe. Switch back to large reads for the rest.
  int _pieceSize(int offset) {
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
    final cap = playing() ? _limit : min(_limit, 6);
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
        _running >= _limit ||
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
        _lastRepair != null &&
            _period.elapsed - _lastRepair! < const Duration(seconds: 4))
      return;
    final initial = block.used;
    final length = block.data.length - initial;
    if (length <= 0 || length > 256 << 10) return;
    _lastRepair = _period.elapsed;
    _repairing = block.repaired = true;
    _running++;
    try {
      final tail = Uint8List(length);
      var cursor = 0;
      await for (final bytes in fetch(block.start + initial, block.end)) {
        if (_stopped || _failed || block.done || bytes.length > length - cursor)
          return;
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
        // The transport validates the grant, entity and exact byte interval
        // before yielding. Grow only once per responding lane, never per packet.
        if (fastStart && _ramping && block.used == part.length) {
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
              !block.checked &&
              mediaRead &&
              playing()) {
            await block.more().timeout(
              gapTimeout,
              onTimeout: () {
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
