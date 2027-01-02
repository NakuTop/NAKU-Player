import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_bluray.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'cinema_video_metadata_test.dart' show metadataMp4;

void main() {
  final film = OriginalWork(
    names: ['Northern Lights', '北境之光'],
    years: {'1983'},
  );
  final series = OriginalWork(
    names: ['City Sky', '城市天空'],
    years: {'2020'},
    season: 2,
    episode: 3,
    episodeCount: 8,
  );
  test('independent 1080p Blu-ray search, preserving aliases and UHD', () {
    final names = cloudQueryNames(film);
    expect(names, containsAll(['北境之光', 'Northern Lights', '北境之光 4K']));
    expect(cloudRetryNames(film, names), contains('北境之光 BluRay 1080p'));
    for (final name in [
      '北境之光 (1983) 蓝光1080P',
      'Northern Lights (1983) 1080p BluRay',
    ]) {
      expect(
        cloudFilmHint(film, {'note': name}, quark: true)?.level,
        2,
        reason: name,
      );
    }
    for (final name in [
      '北境之光 (1984) 蓝光1080P',
      '北境之光 (1983) WEB-DL 1080p',
      '北境之光 (1983) 蓝光1080p 预告',
      '北境之光 2 (1983) 蓝光1080P',
    ]) {
      expect(
        cloudFilmHint(film, {'note': name}, quark: true),
        isNull,
        reason: name,
      );
    }
  });
  test('the same season and episode must match a disc listing', () {
    expect(
      CinemaCloudIndex.matches(
        series,
        'City.Sky.S02E03.BDRemux.1080p.mkv',
        tagged4K: true,
      ),
      isTrue,
    );
    for (final name in [
      'City.Sky.S02E04.BDRemux.1080p.mkv',
      'City.Sky.S01E03.BluRay.1080p.mkv',
      'City.Sky.S02E03.1080p.mkv',
      'City.Sky.S02E03.1080p.BluRay.Trailer.mkv',
    ]) {
      expect(
        CinemaCloudIndex.matches(series, name, tagged4K: true),
        isFalse,
        reason: name,
      );
    }
  });
  test(
    'a folder, listing or measured height alone never establishes Blu-ray',
    () {
      final f = QuarkFile(
        '北境之光 (1983) 蓝光/正片.1080p.mkv',
        4000000000,
        1920,
        1080,
      );
      expect(f.eligible(tagged: false), isTrue);
      expect(f.bluRay1080, isFalse);
      expect(f.verifiedSize, isEmpty);
      f.checkVideo(metadataMp4(width: 1920, height: 1080));
      expect(f.verifiedSize, '1920×1080');
      f.checkVideo(metadataMp4(width: 1280, height: 720));
      expect(f.verifiedSize, isEmpty);
      for (final size in [
        (1280, 720),
        (1440, 810),
        (1920, 650),
        (1080, 1920),
      ]) {
        f.video = CinemaVideoMetadata(size.$1, size.$2, 'H.264');
        expect(f.verifiedSize, isEmpty);
      }
      for (final size in [(1920, 1080), (1920, 800), (1440, 1080)]) {
        f.video = CinemaVideoMetadata(size.$1, size.$2, 'H.264');
        expect(f.bluRay1080, isTrue);
        expect(f.verifiedSize, '${size.$1}×${size.$2}');
      }
      final regular = QuarkFile('北境之光.1080p.mkv', 4000000000, 1920, 1080)
        ..video = const CinemaVideoMetadata(1920, 1080, 'H.264');
      expect(regular.bluRay1080, isFalse);
      expect(regular.verifiedSize, isEmpty);
      expect(cinemaBluRayMember('a.mkv', listing: '北境之光 蓝光 1080p'), isTrue);
      for (final title in [
        '蓝光影视 1080p',
        '蓝光线路 1080p',
        '蓝光 1080p 4K 合集',
        '蓝光 1080p 预告',
        'WEB-DL 1080p',
        'BDRip 720p',
      ]) {
        expect(cinemaBluRayMember('a.mkv', listing: title), isFalse);
      }
      expect(cinemaBluRayMember('蓝光1080p/a.WEBRip.mkv'), isFalse);
      expect(
        QuarkFile(
          '北境之光.1080p.BluRay.mkv',
          41000000000,
          1920,
          1080,
          limitGB: 40,
        ).eligible(tagged: true),
        isFalse,
      );
    },
  );
}
