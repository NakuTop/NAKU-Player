import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';

void main() {
  final show = OriginalWork(
    names: ['North Road'],
    years: {'2019'},
    season: 1,
    episode: 2,
  );
  const name = 'North.Road.S01E02.2160p.mkv';
  const other = 'North.Road.S01E03.2160p.mkv';
  final hash = 'b' * 40;
  final bare = {'infoHash': hash, 'name': '2160p'};
  const files = [OriginalFile(0, name, 512), OriginalFile(1, other, 1024)];
  test(
    'verified sparse rows recover the exact episode from an existing same-hash manifest',
    () {
      final lookedUp = <String>[];
      final unresolved = <String>[];
      for (final row in [
        bare,
        {...bare, 'fileIdx': 0},
        {
          ...bare,
          'behaviorHints': {'filename': name},
        },
        {
          ...bare,
          'behaviorHints': {'videoSize': 512},
        },
      ]) {
        final edition = parseOriginalStream(
          show,
          row,
          verifiedIdentity: true,
          onMissingFile: unresolved.add,
          manifestFor: (key) {
            lookedUp.add(key);
            return files;
          },
        );
        expect(edition?.size, 512);
        expect(edition?.name, name);
        expect(edition?.hash, hash);
      }
      expect(lookedUp, List.filled(4, hash));
      expect(unresolved, isEmpty);
      expect(
        parseOriginalStream(
          show,
          bare,
          verifiedIdentity: true,
          onMissingFile: unresolved.add,
        ),
        isNull,
      );
      expect(unresolved, [hash]);
    },
  );
  test(
    'inline file evidence and alternate field names preserve strict scope',
    () {
      for (final row in [
        {
          ...bare,
          'files': [
            {'path': name, 'length': 512},
            {'path': other, 'length': 1024},
          ],
        },
        {...bare, 'fileName': name, 'fileSize': '512'},
        {...bare, 'description': '$name\n👤 3', 'videoSize': 512},
      ]) {
        expect(
          parseOriginalStream(show, row, verifiedIdentity: true)?.size,
          512,
        );
        expect(parseOriginalStream(show, row), isNull);
      }
    },
  );
  test('missing metadata never admits a conflict or a pack-wide size', () {
    for (final row in [
      {...bare, 'fileIdx': 1},
      {...bare, 'fileIdx': -1},
      {...bare, 'fileIdx': '0'},
      {...bare, 'url': 'https://example.org'},
      {...bare, 'infoHash': 'bad'},
      {...bare, 'filename': other},
      {...bare, 'filename': name, 'title': '1080p'},
      {...bare, 'filename': name, 'title': 'Trailer'},
      {...bare, 'videoSize': 1024},
    ]) {
      expect(
        parseOriginalStream(
          show,
          row,
          verifiedIdentity: true,
          manifestFor: (_) => files,
        ),
        isNull,
        reason: '$row',
      );
    }
    expect(
      parseOriginalStream(show, {
        ...bare,
        'filename': name,
        'size': 4096,
      }, verifiedIdentity: true),
      isNull,
    );
    expect(
      parseOriginalStream(
        show,
        bare,
        verifiedIdentity: true,
        manifestFor: (_) => [...files, const OriginalFile(2, name, 512)],
      ),
      isNull,
    );
  });
}
