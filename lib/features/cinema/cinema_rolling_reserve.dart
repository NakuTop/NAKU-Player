import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Per-reader spill space for completed, consecutive media windows. The file
/// has no name once opened: a cancelled seek or a process exit releases it.
/// A slot belongs to one window until the decoder has moved past that window.
class CinemaRollingReserve {
  CinemaRollingReserve(this._freeBytes, this._blockSize, int maxBytes)
    : _limit = maxBytes ~/ _blockSize;

  final Future<int> Function() _freeBytes;
  final int _blockSize;
  int _limit;
  static int get allocatedBytes => _reserved;
  int get allocatedBytesHere => _allocated * _blockSize;

  void resize(int bytes) => _limit = bytes.clamp(0, _totalLimit) ~/ _blockSize;
  static const _freeFloor = 2 << 30;
  static const _totalLimit = 2 << 30;
  static int _reserved = 0;
  int _allocated = 0, _untilCheck = 0;
  final _available = <int>[];
  final _owners = <int, Object>{};
  RandomAccessFile? _file;
  bool _disabled = false, _closed = false;
  Future<void> _tail = Future.value();
  Future<void>? _closing;
  int get count => _owners.length;
  // Reserve at most one eighth (up to 60 MiB) for a short reverse seek.
  // The currently consumed window is never recalled to make room.
  int get rewindSlots => (_limit ~/ 8).clamp(0, 20);
  bool get enabled => !_disabled && !_closed && _limit > 0;
  bool get full => _disabled || _closed || count >= _limit;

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
              _disabled = true;
              return null;
            }
            _untilCheck = 64 << 20;
          }
          if (full || _reserved + _blockSize > _totalLimit) return null;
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
        _disabled = true;
        return null;
      }
    });
  }

  Future<Uint8List> load(int slot, Object owner) => _run(() async {
    if (_closed || !identical(_owners[slot], owner)) {
      throw const HttpException('预读区间已切换');
    }
    final file = _file!;
    await file.setPosition(slot * _blockSize);
    final data = await file.read(_blockSize);
    if (data.length != _blockSize) throw const HttpException('预读区间不完整');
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
    await _tail;
    _reserved -= _allocated * _blockSize;
    _owners.clear();
    _available.clear();
    try {
      await _file?.close();
    } on IOException {
      // Unlinked on open. A cleanup error cannot invalidate playback.
    }
  }
}
