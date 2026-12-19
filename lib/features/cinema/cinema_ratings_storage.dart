import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

/// The v1 JSON is a migration input and a portable backup format. Only the
/// worker doing the transaction owns its SQLite connection. No native handles
/// or large unchanged values cross isolates on a normal save.
class CinemaRatingsStorage {
  static const _sections = [
    'bindings',
    'cache',
    'mappings',
    'doubanDetails',
    'doubanSubjects',
    'cards',
  ];
  static String pathFor(String legacy) =>
      '${File(legacy).parent.path}/ratings-v2.sqlite';

  // Keep the evidence used by identityFromEntity and season-parent matching.
  // A complete Wikidata response can include thousands of unrelated claims,
  // references, qualifiers and image descriptions.
  static Map<String, dynamic> identityEntity(Map entity) {
    final claims = entity['claims'];
    return {
      'labels': entity['labels'],
      'aliases': entity['aliases'],
      if (claims is Map)
        'claims': {
          for (final p in const [
            'P4529',
            'P345',
            'P1258',
            'P31',
            'P577',
            'P580',
            'P179',
            'P361',
          ])
            if (claims[p] is List)
              p: [
                for (final c in (claims[p] as List).whereType<Map>())
                  if (c['rank'] != 'deprecated' && c['mainsnak'] is Map)
                    {
                      'mainsnak': {'datavalue': c['mainsnak']['datavalue']},
                    },
              ],
        },
    };
  }

  static Map<String, dynamic> _normalize(Map data) {
    if (data['version'] != 1 ||
        data['bindings'] is! Map ||
        data['cache'] is! Map ||
        data['mappings'] is! Map) {
      throw const FormatException('评分文件格式无效');
    }
    final result = <String, dynamic>{
      'version': 1,
      for (final section in _sections)
        section: data[section] is Map
            ? Map<String, dynamic>.from(data[section])
            : <String, dynamic>{},
    };
    (result['mappings'] as Map<String, dynamic>).updateAll((_, entry) {
      if (entry is! Map || entry['entity'] is! Map) return entry;
      return {
        ...Map<String, dynamic>.from(entry),
        'entity': identityEntity(entry['entity']),
      };
    });
    return result;
  }

  static T _transaction<T>(String legacy, T Function(Database db) body) {
    File(legacy).parent.createSync(recursive: true);
    final db = sqlite3.open(pathFor(legacy));
    try {
      db.execute('PRAGMA busy_timeout=3000');
      db.execute('BEGIN IMMEDIATE');
      try {
        if (db.userVersion > 1) throw const FormatException('评分数据库版本过高');
        final result = body(db);
        db.execute('COMMIT');
        return result;
      } catch (_) {
        if (db.autocommit == false) db.execute('ROLLBACK');
        rethrow;
      }
    } finally {
      db.dispose();
    }
  }

  static void _write(
    Database db,
    Map<String, dynamic> changed,
    Map<String, List<String>> removed,
  ) {
    final delete = db.prepare('DELETE FROM ratings WHERE section=? AND id=?');
    try {
      for (final section in removed.entries) {
        for (final key in section.value) {
          delete.execute([section.key, key]);
        }
      }
    } finally {
      delete.dispose();
    }
    // Replacement moves refreshed rows to the end of the eviction order.
    final put = db.prepare(
      'INSERT OR REPLACE INTO ratings(section,id,data) VALUES(?,?,?)',
    );
    try {
      for (final section in _sections) {
        final rows = changed[section] as Map?;
        if (rows == null) continue;
        for (final entry in rows.entries) {
          put.execute([section, entry.key, jsonEncode(entry.value)]);
        }
      }
    } finally {
      put.dispose();
    }
  }

  static void _initialize(Database db, Map<String, dynamic> data) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS ratings(section TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(section,id))',
    );
    db.execute('DELETE FROM ratings');
    _write(db, data, const {});
    db.userVersion = 1;
  }

  static Future<Map<String, dynamic>> read(String legacy) => Isolate.run(
    () => _transaction(legacy, (db) {
      if (db.userVersion == 0) {
        final file = File(legacy);
        final data = _normalize(
          file.existsSync()
              ? jsonDecode(file.readAsStringSync()) as Map
              : {'version': 1, 'bindings': {}, 'cache': {}, 'mappings': {}},
        );
        _initialize(db, data);
        return data;
      }
      final data = <String, dynamic>{
        'version': 1,
        for (final k in _sections) k: <String, dynamic>{},
      };
      for (final row in db.select(
        'SELECT section,id,data FROM ratings ORDER BY rowid',
      )) {
        (data[row['section']] as Map)[row['id']] = jsonDecode(
          row['data'] as String,
        );
      }
      return data;
    }),
  );

  static Future<void> patch(
    String legacy,
    Map<String, dynamic> changes,
    Map<String, List<String>> removals,
  ) => Isolate.run(
    () => _transaction(legacy, (db) {
      if (db.userVersion != 1) throw StateError('评分数据库已变更');
      _write(db, changes, removals);
    }),
  );

  static Future<void> replace(String legacy, Map data) => Isolate.run(
    () => _transaction(legacy, (db) => _initialize(db, _normalize(data))),
  );
}
