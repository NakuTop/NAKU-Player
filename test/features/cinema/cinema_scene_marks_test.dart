import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_scene_marks.dart';
import 'package:kazumi/features/cinema/cinema_playback_cut.dart';

void main() {
  CinemaSceneScope scope({
    String account = 'local-user',
    String name = '第2期下',
    String url = 'https://example.test/watch?token=secret',
    CinemaPlaybackCut? cut,
  }) => CinemaSceneScope(
    account: account,
    work: 'private-title',
    name: name,
    media: url,
    duration: const Duration(seconds: 800),
    cut: cut,
  );
  test(
    'scene storage isolates accounts and episodes, caps and removes without saving playback identifiers',
    () async {
      final root = await Directory.systemTemp.createTemp('scene-test');
      addTearDown(() => root.delete(recursive: true));
      final store = CinemaSceneMarks(directory: root);
      final here = scope();
      await Future.wait([
        for (var i = 0; i < 40; i++)
          store.update(here, add: here.mark(Duration(seconds: i * 10))),
      ]);
      final list = await store.update(here);
      expect(list, hasLength(24));
      expect(here.replay(list.first), const Duration(seconds: 387));
      expect(scope(url: 'different').replay(list.first), isNull);
      expect(await store.update(scope(account: 'other')), isEmpty);
      expect(await store.update(scope(name: '第2期上')), isEmpty);
      final raw = await File(
        '${root.path}/cinema/scene-marks-v1.json',
      ).readAsString();
      expect(
        raw,
        isNot(matches(RegExp('https|secret|local-user|第2期|private-title'))),
      );
      expect(await store.update(here, remove: list.first), hasLength(23));
    },
  );
  test(
    'three seconds pre-roll uses content time across ads only on the same cut',
    () {
      final key = 'hls-v1:${'a' * 64}';
      final marked = scope(
        cut: CinemaPlaybackCut(key, 120000, [
          (start: Duration.zero, end: const Duration(seconds: 30)),
        ]),
      ).mark(const Duration(seconds: 60));
      expect(
        scope(cut: CinemaPlaybackCut(key, 120000, [])).replay(marked),
        const Duration(seconds: 27),
      );
      expect(
        scope(
          cut: CinemaPlaybackCut('hls-v1:${'b' * 64}', 120000, []),
        ).replay(marked),
        isNull,
      );
      expect(scope().replay(marked), isNull);
    },
  );
}
