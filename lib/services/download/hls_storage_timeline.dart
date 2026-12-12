import 'dart:math' as math;

/// IDs are video indices followed by external audio indices. The on-disk
/// numbering stays per-track, including when resuming a pre-upgrade plan.
class HlsStorageTimeline {
  HlsStorageTimeline(this.video, this.audio) {
    final starts = <double>[];
    for (final track in [video, audio]) {
      var at = 0.0;
      for (final duration in track) {
        starts.add(at);
        if (!duration.isFinite || duration <= 0) {
          _timed = false;
        } else {
          at += duration;
        }
      }
    }
    order = List.generate(starts.length, (id) => id);
    if (audio.isNotEmpty && _timed) {
      order.sort((a, b) {
        final result = starts[a].compareTo(starts[b]);
        return result == 0 ? a.compareTo(b) : result;
      });
    }
  }

  final List<double> video, audio;
  late final List<int> order;
  final _finished = <int>{};
  var _video = 0, _audio = 0, _videoEnd = 0.0, _audioEnd = 0.0;
  var _timed = true;

  int markStored(int id) {
    if (!_timed) return 0;
    _finished.add(id);
    while (_video < video.length && _finished.remove(_video)) {
      _videoEnd += video[_video++];
    }
    while (_audio < audio.length && _finished.remove(video.length + _audio)) {
      _audioEnd += audio[_audio++];
    }
    return (audio.isEmpty ? _videoEnd : math.min(_videoEnd, _audioEnd)).floor();
  }
}
