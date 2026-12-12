import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'cinema_playback_cut.dart';

String _digest(List<Object?> value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

class CinemaSceneMark {
  const CinemaSceneMark(this.episode, this.edition, this.mediaMs, this.anchor);
  final String episode, edition;
  final int mediaMs;
  final CinemaContentAnchor? anchor;
  Duration get position => Duration(milliseconds: mediaMs);
  Map<String, dynamic> toJson() => {
    'episode': episode,
    'edition': edition,
    'ms': mediaMs,
    if (anchor != null) 'anchor': anchor!.toJson(),
  };
  static CinemaSceneMark? parse(Object? raw) {
    if (raw is! Map) return null;
    final e = raw['episode'], v = raw['edition'], ms = raw['ms'];
    final digest = RegExp(r'^[0-9a-f]{64}$');
    if (e is! String ||
        v is! String ||
        !digest.hasMatch(e) ||
        !digest.hasMatch(v) ||
        ms is! int ||
        ms < 0 ||
        ms > 604800000) {
      return null;
    }
    final anchor = CinemaContentAnchor.parse(raw['anchor']);
    if (raw['anchor'] != null && anchor == null) return null;
    return CinemaSceneMark(e, v, ms, anchor);
  }
}

class CinemaSceneScope {
  CinemaSceneScope({
    required String account,
    required String work,
    required String name,
    required String media,
    required this.duration,
    this.cut,
  }) : episode = _digest(['scene-v1', account, work, name]),
       edition = _digest([media, duration.inMilliseconds]);
  final String episode, edition;
  final Duration duration;
  final CinemaPlaybackCut? cut;

  CinemaSceneMark mark(Duration at) =>
      CinemaSceneMark(episode, edition, at.inMilliseconds, cut?.anchorAt(at));
  Duration? replay(CinemaSceneMark mark) {
    if (mark.episode != episode) return null;
    final a = mark.anchor;
    final Duration? target;
    if (a != null) {
      target = cut?.restore(
        CinemaContentAnchor(
          a.scope,
          (a.positionMs - 3000).clamp(0, a.durationMs),
          a.durationMs,
          a.stableScope,
        ),
      );
    } else {
      if (mark.edition != edition || mark.position > duration) return null;
      target = Duration(
        milliseconds: (mark.mediaMs - 3000).clamp(0, mark.mediaMs),
      );
    }
    return target != null && target <= duration ? target : null;
  }
}

/// Only opaque hashes and playback times. Never included in library exports.
class CinemaSceneMarks {
  CinemaSceneMarks({this.directory});
  final Directory? directory;
  static final instance = CinemaSceneMarks();
  Future<void> _tail = Future.value();
  Future<List<CinemaSceneMark>> update(
    CinemaSceneScope scope, {
    CinemaSceneMark? add,
    CinemaSceneMark? remove,
  }) {
    final result = _tail.then((_) async {
      final root = directory ?? await getApplicationSupportDirectory();
      final file = File('${root.path}/cinema/scene-marks-v1.json');
      final all = <CinemaSceneMark>[];
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is List) {
          all.addAll(raw.map(CinemaSceneMark.parse).nonNulls.take(240));
        }
      }
      if (add != null || remove != null) {
        final mark = add ?? remove!;
        if (mark.episode != scope.episode) throw StateError('书签已过期');
        all.removeWhere(
          (m) =>
              m.episode == scope.episode &&
              m.edition == mark.edition &&
              (m.mediaMs - mark.mediaMs).abs() < (add == null ? 1 : 2000),
        );
        if (add != null) all.insert(0, add);
        int count = 0;
        all.removeWhere((m) => m.episode == scope.episode && ++count > 24);
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(
          jsonEncode(all.take(240).toList()),
          flush: true,
        );
        await temp.rename(file.path);
      }
      return all.take(240).where((m) => m.episode == scope.episode).toList();
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
