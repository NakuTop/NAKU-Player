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
  int get bytes => _bytes;

  void clear() {
    _generation++;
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
    DateTime now,
  ) async {
    if (identity == null ||
        identity.length > 1024 ||
        start <= 0 ||
        end <= start ||
        end - start > 2 << 20) {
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
