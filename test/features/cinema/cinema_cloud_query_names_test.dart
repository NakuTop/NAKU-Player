import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';

void main() {
  List<String> queries(List<String> titles, {int? season}) {
    final work = OriginalWork(names: titles, years: {}, season: season);
    final keys = work.keys.toSet();
    final names = cloudQueryNames(work);
    expect(names.length, lessThanOrEqualTo(6));
    expect(names.map((n) => n.toLowerCase()).toSet().length, names.length);
    expect(work.keys, keys);
    return names;
  }

  test('literal search keeps regional names and both punctuation variants', () {
    final names = queries(['Lust, Caution', '色，戒', '色·诱', '色戒']);
    expect(names.take(2), ['色,戒', 'Lust, Caution']);
    expect(names, containsAll(['色戒', '色·诱', 'Lust Caution']));
    expect(names, contains('色戒 4K'));
  });

  test('aliases keep all language slots even with repeated romanizations', () {
    final names = queries([
      'Spirited Away',
      'SPIRITED AWAY',
      'Sen to Chihiro no Kamikakushi',
      'Chihiros Reise',
      '千与千寻',
      '千と千尋の神隠し',
      '神隐少女',
    ]);
    expect(names.take(3), ['千与千寻', 'Spirited Away', '千と千尋の神隠し']);
    expect(names, containsAll(['千与千寻 4K', '神隐少女']));
  });

  test(
    'season packs have unsuffixed, Chinese and original-language queries',
    () {
      final names = queries(['Slow Horses', '流人', '外放特务组'], season: 2);
      expect(names.take(2), ['流人', 'Slow Horses']);
      expect(
        names,
        containsAll(['流人 S02', '流人第二季', 'Slow Horses S02', '外放特务组']),
      );
      final twelve = queries(['美国恐怖故事', 'American Horror Story'], season: 12);
      expect(
        twelve,
        containsAll(['美国恐怖故事第十二季', '美国恐怖故事第12季', 'American Horror Story S12']),
      );
    },
  );

  test(
    'normalized queries preserve digit boundaries and skip malformed aliases',
    () {
      final names = queries([
        '11.2',
        '112',
        'https://bad.invalid/title',
        '...',
      ]);
      expect(names, containsAll(['11.2', '112']));
      expect(names.any((q) => q.contains('://')), isFalse);
      expect(queries(['11.2']), isNot(contains('112')));
      expect(
        queries(['海上钢琴师', 'The Legend of 1900']),
        contains('The Legend of 1900'),
      );
    },
  );
  test('short titles may use one spare query for the premiere year', () {
    List<String> forYears(Set<String> years) =>
        cloudQueryNames(OriginalWork(names: ['峡湾', 'Fjord'], years: years));
    expect(forYears({'2026'}), ['峡湾', 'Fjord', '峡湾 4K', '峡湾 2026']);
    expect(forYears({'2025', '2026'}), ['峡湾', 'Fjord', '峡湾 4K']);
  });
}
