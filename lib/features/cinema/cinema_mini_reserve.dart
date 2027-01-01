import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Per-reader spill space for completed, consecutive Mini windows. The file
/// has no name once opened: a cancelled seek or a process exit releases it.
/// A slot belongs to one window until the decoder has moved past that window.
class CinemaMiniReserve {
  CinemaMiniReserve(this._freeBytes, this._blockSize, int maxBytes)
    : _limit = maxBytes ~/ _blockSize;

  final Future<int> Function() _freeBytes;
  final int _blockSize, _limit;
  static const _freeFloor = 2 << 30;
  static const _totalLimit = 2 << 30;
  static int _reserved = 0;
  // Wait only while another live file holds the remaining shared budget.
  // An idle decoder cannot be relied on to issue a GET to wake this flow.
  static final _waiting = <CinemaMiniReserve, void Function()>{};
  void notifyOnCapacity(void Function() callback) {
    if (blockReason == 'shared-limit') _waiting[this] = callback;
  }
  int _allocated = 0, _untilCheck = 0;
  final _available = <int>[];
  final _owners = <int, Object>{};
  RandomAccessFile? _file;
  String? _writeFailure;
  bool _closed = false;
  Future<void> _tail = Future.value();
  Future<void>? _closing;
  int get count => _owners.length;
  bool get full => blockReason != null;
  bool get canRecycle => !_closed && _writeFailure == null;
  String? get blockReason {
    if (_closed) return 'closed';
    if (_writeFailure != null) return _writeFailure;
    if (count >= _limit) return 'disk-limit';
    if (_available.isEmpty && _reserved + _blockSize > _totalLimit) {
      return 'shared-limit';
    }
    return null;
  }

  bool owns(int slot, Object owner) => !_closed && identical(_owners[slot], owner);

  // Reads, slot reassignment and teardown share one file cursor. Calls
  // from concurrent metadata probes must not redirect a decoder read.
  Future<T> _run<T>(Future<T> Function() action) {
    final future = _tail.then((_) => action());
    _tail = future.then<void>((_) {}, onError: (Object _) {});
    return future;
  }

  Future<RandomAccessFile> _open() async {
    final dir = await Directory.systemTemp.createTemp('naku-ahead-');
    RandomAccessFile? file;
    try {
      final path = File.fromUri(dir.uri.resolve('chunks'));
      file = await path.open(mode: FileMode.write);
      await path.delete();
      return file;
    } catch (_) {
      await file?.close();
      rethrow;
    } finally {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // No media is ever written to a named file.
      }
    }
  }

  Future<int?> store(Object owner, Uint8List bytes) async {
    if (full || bytes.length != _blockSize) return null;
    return _run<int?>(() async {
      if (full) return null;
      try {
        if (_available.isEmpty) {
          if (_untilCheck < _blockSize) {
            final free = await _freeBytes().timeout(const Duration(seconds: 1));
            if (_closed || free < _freeFloor + (64 << 20)) {
              _writeFailure = free < 0 ? 'disk-unavailable' : 'disk-floor';
              return null;
            }
            _untilCheck = 64 << 20;
          }
          if (_reserved + _blockSize > _totalLimit) return null;
          _reserved += _blockSize;
          _untilCheck -= _blockSize;
          _available.add(_allocated++);
        }
        final f = _file ??= await _open();
        if (_closed) return null;
        final slot = _available.removeLast();
        await f.setPosition(slot * _blockSize);
        await f.writeFrom(bytes);
        if (_closed) return null;
        _owners[slot] = owner;
        return slot;
      } on Exception {
        // Low space, a missing platform channel or an unwritable temp
        // directory leave all existing windows and normal RAM reads usable.
        _writeFailure = 'disk-unavailable';
        return null;
      }
    });
  }

  Future<Uint8List> load(int slot, Object owner) => _run(() async {
    if (!owns(slot, owner)) {
      throw const HttpException('预读区间已切换');
    }
    final file = _file!;
    await file.setPosition(slot * _blockSize);
    final data = await file.read(_blockSize);
    if (!owns(slot, owner) || data.length != _blockSize) {
      throw const HttpException('预读区间不完整');
    }
    return data;
  });

  void release(int slot, Object owner) {
    if (!identical(_owners[slot], owner)) return;
    _owners.remove(slot);
    _available.add(slot);
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _waiting.remove(this);
    await _tail;
    _reserved -= _allocated * _blockSize;
    if (_allocated > 0 && _waiting.isNotEmpty) {
      for (final reserve in _waiting.keys.toList()) {
        if (!reserve.full) _waiting.remove(reserve)?.call();
      }
    }
    _owners.clear();
    _available.clear();
    try {
      await _file?.close();
    } on IOException {
      // Unlinked on open. A cleanup error cannot invalidate playback.
    }
  }
}
