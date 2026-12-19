import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:kazumi/features/cinema/cinema_catalog_work.dart';
import 'package:kazumi/features/cinema/cinema_imdb_reader.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_ratings.dart';
import 'package:kazumi/features/cinema/cinema_ratings_storage.dart';
import 'package:kazumi/features/cinema/cinema_scroll_activity.dart';

void main() {
  late Directory dir;
  late String path;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('cinema-sql-');
    path = '${dir.path}/ratings-v1.json';
  });
  tearDown(() => dir.deleteSync(recursive: true));
  test(
    'migration preserves manual matches and keeps identification claims',
    () async {
      final claim = {
        'mainsnak': {
          'datavalue': {'value': 'tt1234567'},
        },
        'references': ['large'],
      };
      final old = jsonEncode({
        'version': 1,
        'bindings': {
          'manual': {'doubanId': '1001'},
        },
        'cache': {'a': 1},
        'mappings': {
          'one': {
            'qid': 'Q1',
            'entity': {
              'labels': {'en': 'title'},
              'aliases': {},
              'claims': {
                'P345': [
                  claim,
                  {...claim, 'rank': 'deprecated'},
                ],
                'P999': [claim],
              },
            },
          },
        },
      });
      File(path).writeAsStringSync(old);
      final first = await CinemaRatingsStorage.read(path);
      final claims = first['mappings']['one']['entity']['claims'] as Map;
      expect(claims.keys, ['P345']);
      expect(claims['P345'], [
        {'mainsnak': claim['mainsnak']},
      ]);
      expect(first['bindings']['manual']['doubanId'], '1001');
      expect(await CinemaRatingsStorage.read(path), first);
      final db = sqlite3.open(CinemaRatingsStorage.pathFor(path));
      try {
        db.execute(
          "CREATE TRIGGER guard BEFORE INSERT ON ratings WHEN NEW.section='mappings' BEGIN SELECT RAISE(ABORT,'rewritten'); END",
        );
      } finally {
        db.dispose();
      }
      await CinemaRatingsStorage.patch(
        path,
        {
          'cache': {'b': 2},
        },
        {
          'cache': ['a'],
        },
      );
      final next = await CinemaRatingsStorage.read(path);
      expect(next['cache'], {'b': 2});
      expect(next['mappings'], first['mappings']);
      expect(File(path).readAsStringSync(), old);
    },
  );
  test('a failed change rolls back all deletes and writes', () async {
    await CinemaRatingsStorage.read(path);
    await CinemaRatingsStorage.patch(path, {
      'bindings': {'user': 1},
    }, {});
    await expectLater(
      CinemaRatingsStorage.patch(
        path,
        {
          'cache': {'x': double.nan},
        },
        {
          'bindings': ['user'],
        },
      ),
      throwsA(anything),
    );
    expect((await CinemaRatingsStorage.read(path))['bindings'], {'user': 1});
    await expectLater(
      CinemaRatingsStorage.replace(path, {'version': 3}),
      throwsFormatException,
    );
    expect((await CinemaRatingsStorage.read(path))['bindings'], {'user': 1});
  });
  test('invalid legacy input is preserved and a later retry works', () async {
    File(path).writeAsStringSync('{');
    await expectLater(CinemaRatingsStorage.read(path), throwsFormatException);
    expect(File(path).readAsStringSync(), '{');
    File(
      path,
    ).writeAsStringSync('{"version":1,"cache":{},"bindings":{},"mappings":{}}');
    expect((await CinemaRatingsStorage.read(path))['cache'], isEmpty);
  });
  test(
    'repository persists multiple manual corrections across restarts',
    () async {
      CinemaTitle title(String id) =>
          CinemaTitle(id: id, title: id, sourceId: 'db');
      final repo = CinemaRatingsRepository(directory: dir, useSqlite: true);
      await Future.wait([
        for (final id in ['1001', '1002'])
          repo.setIdentity(title(id), RatingIdentity(doubanId: id)),
      ]);
      final next = CinemaRatingsRepository(directory: dir, useSqlite: true);
      await next.restore();
      await next.setIdentity(
        title('1001'),
        const RatingIdentity(doubanId: '1003'),
      );
      final data = await CinemaRatingsStorage.read(path);
      expect(data['bindings'][title('1001').key]['doubanId'], '1003');
      expect(data['bindings'][title('1002').key]['doubanId'], '1002');
      expect(File(path).existsSync(), false);
    },
  );
  test(
    'route replacement and active scrolling defer catalogue wakeup',
    () async {
      final gate = CinemaCatalogWork();
      final scroll = CinemaScrollActivity(catalog: gate);
      addTearDown(scroll.dispose);
      gate.enter(1);
      var completed = false;
      final pending = gate.whenIdle().then((_) {
        completed = true;
      });
      gate.leave(1);
      gate.enter(2);
      gate.enter(3);
      gate.leave(2);
      await Future<void>.delayed(Duration.zero);
      expect(completed, false);
      expect(scroll.covered, true);
      scroll.begin();
      gate.leave(3);
      await pending;
      expect(scroll.value, true);
      scroll.reset();
      expect(scroll.value, false);
    },
  );
  test(
    'queued posters do not hydrate during playback and drop stale requests',
    () async {
      final gate = CinemaCatalogWork.instance;
      gate.enter(1);
      addTearDown(() => gate.leave(1));
      var current = true, hydrated = false;
      final repo = CinemaRatingsRepository(directory: dir, useSqlite: true);
      final pending = repo.loadForCard(
        CinemaTitle(id: '1', sourceId: 'db', title: 'title'),
        isCurrent: () => current,
        resolveTitle: (v) async {
          hydrated = true;
          return v;
        },
      );
      final failure = expectLater(pending, throwsStateError);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(File(CinemaRatingsStorage.pathFor(path)).existsSync(), false);
      expect(hydrated, false);
      current = false;
      gate.leave(1);
      await failure;
    },
  );
  test(
    'IMDb shares a single decode, handles misses and reloads after replacement',
    () async {
      final reader = CinemaImdbReader(idle: const Duration(milliseconds: 80));
      addTearDown(reader.invalidate);
      void save(String rating) => File(path).writeAsBytesSync(
        gzip.encode(
          utf8.encode(
            'tconst\taverageRating\tnumVotes\ntt001\t$rating\t200\ntt002\t5.0\t3\n',
          ),
        ),
      );
      save('8.0');
      expect(await reader.read(path, 'tt001'), (8.0, 200));
      expect(await reader.read(path, 'tt002'), (5.0, 3));
      expect(await reader.read(path, 'tt00'), null);
      expect(reader.loads, 1);
      reader.invalidate();
      save('9.0');
      expect(await reader.read(path, 'tt001'), (9.0, 200));
      await Future<void>.delayed(const Duration(milliseconds: 130));
      expect(await reader.read(path, 'tt002'), (5.0, 3));
      expect(reader.loads, 3);
    },
  );
}
