import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

typedef ImdbScore = (double, int);

/// Owned by the repository's single-reader queue. A group of visible cards
/// shares one decompression, and the large string stays off the UI heap.
class CinemaImdbReader {
  CinemaImdbReader({this.idle = const Duration(seconds: 12)});
  final Duration idle;
  Timer? _release;
  Isolate? _worker;
  SendPort? _requests;
  ReceivePort? _port;
  StreamIterator<dynamic>? _replies;
  String? _generation;
  bool _busy = false;
  int loads = 0;

  Future<ImdbScore?> read(String path, String id) async {
    if (_busy) throw StateError('Concurrent IMDb lookup');
    _busy = true;
    _release?.cancel();
    try {
      final stat = await File(path).stat();
      final key = '$path:${stat.modified.microsecondsSinceEpoch}:${stat.size}';
      if (_requests == null || _generation != key) {
        _close();
        final port = _port = ReceivePort();
        _replies = StreamIterator(port);
        _worker = await Isolate.spawn(
          _serve,
          (port.sendPort, path),
          onExit: port.sendPort,
          onError: port.sendPort,
          debugName: 'cinema-imdb',
        );
        final ready = await _receive();
        if (ready is! SendPort) throw const FormatException('IMDb 数据集读取失败');
        _requests = ready;
        _generation = key;
        loads++;
      }
      _requests!.send(id);
      final result = await _receive();
      _release = Timer(idle, _close);
      return result == false ? null : result as ImdbScore;
    } catch (_) {
      _close();
      rethrow;
    } finally {
      _busy = false;
    }
  }

  Future<dynamic> _receive() async {
    final replies = _replies!;
    if (!await replies.moveNext().timeout(const Duration(seconds: 10)) ||
        replies.current == null ||
        replies.current is List) {
      throw const FormatException('IMDb 数据集读取失败');
    }
    return replies.current;
  }

  void invalidate() {
    _generation = null;
    if (!_busy) _close();
  }

  void _close() {
    _release?.cancel();
    _requests = null;
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _port?.close();
    _port = null;
    unawaited(_replies?.cancel());
    _replies = null;
  }

  static void _serve((SendPort, String) args) {
    final (reply, path) = args;
    final data = utf8.decode(gzip.decode(File(path).readAsBytesSync()));
    if (!data.startsWith('tconst\taverageRating\tnumVotes\n')) {
      throw const FormatException('IMDb 数据集格式变化');
    }
    final input = ReceivePort();
    reply.send(input.sendPort);
    input.listen((id) => reply.send(lookup(data, id as String) ?? false));
  }

  static ImdbScore? lookup(String data, String id) {
    final start = data.indexOf('\n$id\t');
    if (start < 0) return null;
    final end = data.indexOf('\n', start + 1);
    final row = data
        .substring(start + 1, end < 0 ? data.length : end)
        .split('\t');
    if (row.length != 3) return null;
    final score = double.tryParse(row[1]), count = int.tryParse(row[2]);
    if (score == null ||
        !score.isFinite ||
        score < 0 ||
        score > 10 ||
        count == null ||
        count < 0) {
      return null;
    }
    return (score, count);
  }
}
