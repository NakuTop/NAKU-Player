import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_file_captions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const text = '1\n00:00:00,000 --> 00:00:05,000\n今天一起出发。\n';
  test(
    'same-stem only, verifies actual dialogue, excludes commentary and links',
    () async {
      final tmp = await Directory.systemTemp.createTemp('caption-neighbours-');
      addTearDown(() => tmp.delete(recursive: true));
      final stem = '${tmp.path}/老剧.S01E01';
      final video = await File('$stem.mkv').create();
      final next = await File(
        '${tmp.path}/老剧.S01E02.zh.srt',
      ).writeAsString(text);
      await File('${stem}0.zh.srt').writeAsString(text);
      await File('$stem.signs.zh.srt').writeAsString(text);
      await File(
        '$stem.zh.srt',
      ).writeAsString(text.replaceAll('今天一起出发。', '皆さんお元気ですか'));
      if (!Platform.isWindows) await Link('$stem.zh-cn.srt').create(next.path);
      expect(await cinemaFileCaptionCompanion(video.path), isNull);
      await File('$stem.cht.srt').writeAsString(text);
      await File('$stem.zh_Hans.srt').writeAsString(text);
      expect(
        (await cinemaFileCaptionCompanion(video.path))?.name,
        '老剧.S01E01.zh_Hans.srt',
      );
      await File('$stem.zh_Hans.srt').writeAsString('broken');
      expect(
        (await cinemaFileCaptionCompanion(video.path))?.name,
        '老剧.S01E01.cht.srt',
      );
    },
  );
}
