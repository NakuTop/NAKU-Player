import 'dart:async';
import 'dart:typed_data';

/// Volatile hints only. A successful range with the same object version,
/// strong ETag, size and byte span is required before an index is reusable.
/// Neither signed URLs nor account data go into these keys.
class CloudReadHints {
  static final instance = CloudReadHints();
  static const capacity = 8 << 20;
  int _bytes = 0, _generation = 0;
  final _indexes = <(String, int, int), ({DateTime expires, Uint8List data})>{};
  final _folders = <String, ({DateTime expires, String folder, int page})>{};
  int get bytes => _bytes + (_movie?._data?.length ?? 0) +
      (_cluster?.bytes.length ?? 0);

  // A single selected MKV can skip its attachments before the Play gesture.
  // The short-lived media prefix stays separate from reusable movie indexes.
  ({String id, int start, Uint8List bytes, DateTime expires})? _cluster;
  Timer? _clusterExpiry;
  void _dropCluster() {
    _cluster = null;
    _clusterExpiry?.cancel();
    _clusterExpiry = null;
  }

  void primeCluster(String? identity, int start, Uint8List bytes, DateTime now) {
    if (identity == null || identity.isEmpty || identity.length > 1024 ||
        start <= 0 || bytes.isEmpty || bytes.length > 128 << 10) {
      return;
    }
    _dropCluster();
    const life = Duration(seconds: 60);
    _cluster = (id: identity, start: start,
      bytes: Uint8List.fromList(bytes).asUnmodifiableView(), expires: now.add(life));
    _clusterExpiry = Timer(life, _dropCluster);
  }

  Uint8List? takeCluster(String? identity, int start, int end, DateTime now) {
    final c = _cluster;
    if (c == null) return null;
    if (!now.isBefore(c.expires)) {
      _dropCluster();
      return null;
    }
    if (c.id != identity || c.start != start || c.bytes.length != end - start) {
      return null;
    }
    _dropCluster();
    return c.bytes;
  }
  // At most one validated trailing movie index. Only a decoder that
  // actually reads it can allocate the buffer. Never retain video ranges.
  static const movieLimit = 32 << 20;
  CloudMovieIndex? _movie;
  Timer? _expiry;

  void _releaseMovie() {
    _expiry?.cancel();
    _expiry = null;
    _movie?._data = null;
    _movie = null;
  }

  CloudMovieIndex? movieIndex(
    String? identity,
    int offset,
    int length,
    Uint8List prefix,
  ) {
    if (identity == null ||
        identity.isEmpty ||
        identity.length > 1024 ||
        offset <= 0 ||
        length <= prefix.length ||
        length > movieLimit ||
        prefix.length < 8 ||
        prefix.length > 96 << 10) {
      return null;
    }
    final head = ByteData.sublistView(prefix);
    if (head.getUint32(4) != 0x6d6f6f76 || head.getUint32(0) != length) {
      return null;
    }
    final old = _movie;
    if (old != null &&
        old._key == (identity, offset, length) &&
        old.complete != null &&
        old._matches(prefix)) {
      return old;
    }
    // A speculative handoff must not evict the current movie. It can
    // acquire the slot only after its own contiguous decoder read starts.
    return CloudMovieIndex._(this, _generation, (
      identity,
      offset,
      length,
    ), prefix);
  }

  bool _activate(CloudMovieIndex next) {
    if (_generation != next._generation ||
        (_movie != null && _movie?.complete == null)) {
      return false;
    }
    _releaseMovie();
    _movie = next;
    _expiry = Timer(const Duration(minutes: 10), _releaseMovie);
    return true;
  }

  void clear() {
    _generation++;
    _dropCluster();
    _releaseMovie();
    _indexes.clear();
    _folders.clear();
    _bytes = 0;
  }

  void rememberDirectory(String key, String folder, int page, DateTime now) {
    if (folder.length > 192 || key.length > 512 || page < 1 || page > 4) return;
    _folders.remove(key);
    if (_folders.length >= 64) _folders.remove(_folders.keys.first);
    _folders[key] = (
      expires: now.add(const Duration(minutes: 15)),
      folder: folder,
      page: page,
    );
  }

  ({String folder, int page})? lookupDirectory(String key, DateTime now) {
    final v = _folders[key];
    if (v == null || !now.isBefore(v.expires)) return null;
    return (folder: v.folder, page: v.page);
  }

  Future<Uint8List> readIndex(
    String? identity,
    int start,
    int end,
    Future<Uint8List> Function(int, int) read,
    DateTime now, {
    bool movieTable = false,
  }) async {
    if (identity == null ||
        identity.length > 1024 ||
        start <= 0 ||
        end <= start ||
        end - start > (movieTable ? capacity : 2 << 20)) {
      return read(start, end);
    }
    final key = (identity, start, end);
    final old = _indexes.remove(key);
    if (old != null) {
      if (now.isBefore(old.expires)) {
        _indexes[key] = old;
        return old.data;
      }
      _bytes -= old.data.length;
    }
    final generation = _generation;
    final data = await read(start, end);
    if (_generation != generation) return data;
    if (data.length != end - start || _indexes.containsKey(key)) return data;
    while (_indexes.length >= 24 || _bytes + data.length > capacity) {
      _bytes -= _indexes.remove(_indexes.keys.first)!.data.length;
    }
    final retained = Uint8List.fromList(data).asUnmodifiableView();
    _indexes[key] = (
      expires: now.add(const Duration(minutes: 10)),
      data: retained,
    );
    _bytes += retained.length;
    return data;
  }
}

/// One time-limited, contiguous MP4 moov. Expose only completed immutable
/// bytes. A cancelled or superseded reader cannot refill a cleared cache.
class CloudMovieIndex {
  CloudMovieIndex._(this._owner, this._generation, this._key, this._prefix)
    : _used = _prefix.length;
  final CloudReadHints _owner;
  final int _generation;
  final (String, int, int) _key;
  final Uint8List _prefix;
  int _used;
  bool _started = false;
  Uint8List? _data;

  Uint8List? get complete =>
      _used == _key.$3 ? _data?.asUnmodifiableView() : null;

  bool _matches(Uint8List other) {
    final data = _data!;
    for (var i = 0; i < other.length; i++) {
      if (data[i] != other[i]) return false;
    }
    return true;
  }

  void append(int absolute, List<int> part) {
    if (part.isEmpty ||
        absolute != _key.$2 + _used ||
        part.length > _key.$3 - _used) {
      return;
    }
    if (!_started) {
      if (!_owner._activate(this)) return;
      _started = true;
      _data = Uint8List(_key.$3)..setAll(0, _prefix);
    }
    final data = _data;
    if (data == null) return;
    data.setAll(_used, part);
    _used += part.length;
  }

  void detach() {
    if (identical(_owner._movie, this) && complete == null) {
      _owner._releaseMovie();
    }
  }
}
