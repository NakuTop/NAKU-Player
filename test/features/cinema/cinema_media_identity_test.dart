import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_identity.dart';

import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_seasons.dart';

void main() {
  test(
    'title punctuation folds without erasing names, number boundaries or seasons',
    () {
      const title = '死神千年血战篇相克谭';
      final key = cinemaWorkTitleKey(title, '2024');
      for (final decorated in [
        '死神千年血战篇-相克谭-',
        '《死神 千年血战篇，〈相克谭〉》',
        '【死神】千年血战篇＿相克谭。',
        '死神千年血战篇～相克谭…',
        '死神千年血战篇・相克谭',
      ]) {
        expect(cinemaWorkTitleKey(decorated, '2024'), key, reason: decorated);
      }
      expect(
        cinemaWorkTitleKey('Spider－Man：No Way Home!', ''),
        'spidermannowayhome',
      );
      expect(cinemaWorkTitleKey('《西部世界》第十二季！', ''), '西部世界第12季');
      expect(cinemaWorkTitleKey('Westworld [Season 2]', ''), 'westworld第2季');
      expect(
        cinemaWorkTitleKey('11.2', ''),
        isNot(cinemaWorkTitleKey('112', '')),
      );
      expect(
        cinemaWorkTitleKey('11.2', ''),
        isNot(cinemaWorkTitleKey('11–2', '')),
      );
      expect(cinemaWorkTitleKey('11–2', ''), cinemaWorkTitleKey('１１－２', ''));
      expect(
        cinemaWorkTitleKey('明日－下篇', ''),
        isNot(cinemaWorkTitleKey('明日·上篇', '')),
      );
      expect(cinemaWorkTitleKey('死神千年血战篇－诀别谭－', '2024'), isNot(key));
      expect(cinemaSameSearchTitle('！！', '……', ''), isFalse);
    },
  );

  test('variety season aliases retain the actual season number', () {
    final season = cinemaSeasonName('假日现场第二季')!;
    CinemaTitle show(String title) => CinemaTitle.fromJson({
      'id': '1',
      'sourceId': 'demo',
      'title': title,
      'category': '大陆综艺',
      'aliases': '假日现场第二季',
      'year': '2026',
    });
    expect(cinemaMatchesSeasonQuery(show('周末访谈第2季'), season), isTrue);
    expect(cinemaMatchesSeasonQuery(show('周末访谈第3季'), season), isFalse);
    expect(cinemaWorkSearchQueries('你好，星期六'), contains('你好星期六'));
  });

  test('quality and dub suffixes identify the same film across sources', () {
    for (final name in [
      '泰坦尼克号国语4K',
      '泰坦尼克号4K',
      '泰坦尼克号 4K',
      '泰坦尼克号（国语4K）',
      '泰坦尼克号【4K HDR】',
      '泰坦尼克号.2160p.UHD.BluRay',
      '泰坦尼克号（普通话版）4K',
      '泰坦尼克号 1080P',
      '泰坦尼克号 4K国语',
    ]) {
      expect(cinemaMediaBaseTitle(name), '泰坦尼克号', reason: name);
      expect(cinemaMediaBaseTitle(cinemaMediaBaseTitle(name)), '泰坦尼克号');
    }
    for (final name in ['1917', '1984', '2046', '4K杀手', '泰坦尼克号2']) {
      expect(cinemaMediaBaseTitle(name), name);
    }
    expect(cinemaMediaBaseTitle('泰坦尼克号2 4K'), '泰坦尼克号2');
  });
}
