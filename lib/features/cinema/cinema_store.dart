import 'cinema_playback_cut.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'cinema_playback_preferences.dart';
import 'dart:async';
import 'package:kazumi/services/storage/personal_defaults.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'cinema_models.dart';
import 'cinema_library_identity.dart';

/// A one-time preset migration. Library records are never removed with sources.
class CinemaSourcePack {
  const CinemaSourcePack({
    required this.id,
    required this.sources,
    this.removedSourceIds = const [],
    this.sourceUrlUpgrades = const {},
    this.backupVersion = '0.3.0',
  });

  final String id;
  final List<CinemaSource> sources;
  final List<String> removedSourceIds;
  final Map<String, (String, String)> sourceUrlUpgrades;
  final String backupVersion;

  CinemaSource upgradeUrl(CinemaSource source) {
    final upgrade = sourceUrlUpgrades[source.id];
    if (upgrade == null ||
        _canonicalUrl(source.url) != _canonicalUrl(upgrade.$1)) {
      return source;
    }
    return source.copyWith(url: upgrade.$2);
  }
}

/// Restores only the removed work, once, without replacing newer user activity.
class CinemaLibraryUndo {
  CinemaLibraryUndo._(this._restore);
  factory CinemaLibraryUndo.action(Future<bool> Function() restore) =>
      CinemaLibraryUndo._(restore);

  final Future<bool> Function() _restore;
  bool _used = false;

  Future<bool> restore() async {
    if (_used) return false;
    _used = true;
    return _restore();
  }
}

typedef _RemovedLibraryEntry = ({int index, Map<String, dynamic> document});

/// Stored apart from Kazumi's Bangumi history and favourites.
class CinemaStore extends ChangeNotifier {
  CinemaStore({
    File? file,
    List<CinemaSource>? defaults,
    List<CinemaSourcePack>? sourcePacks,
  }) : _file = file,
       _defaults = List.unmodifiable(defaults ?? _initialCinemaSources()),
       _sourcePacks = List.unmodifiable(
         sourcePacks ??
             (defaults == null ? bundledCinemaSourcePacks : const []),
       ),
       // A new library already has its explicitly chosen defaults. Mark the
       // current packs handled without inserting anything into custom defaults.
       _freshSourcePackIds = {
         for (final pack in sourcePacks ?? bundledCinemaSourcePacks) pack.id,
       };
  File? _file;
  final List<CinemaSource> _defaults;
  final List<CinemaSourcePack> _sourcePacks;
  final Set<String> _freshSourcePackIds;
  final Set<String> _appliedSourcePacks = {};
  Map<String, dynamic> _libraryExtras = {};
  final Map<String, Map<String, dynamic>> _sourceDocuments = {};
  final Map<String, Map<String, dynamic>> _favoriteDocuments = {};
  final Map<String, Map<String, dynamic>> _historyDocuments = {};
  List<CinemaTitle>? _identityTitles;
  final Map<(bool, String), Set<String>> _identityMatches = {};
  final List<CinemaSource> _sources = [];
  final List<CinemaTitle> _favorites = [];
  final List<CinemaHistory> _history = [];
  Future<void>? _loading;
  Future<void> _writeTail = Future.value();
  Completer<void>? _restoring;
  bool _loaded = false;
  bool _disposed = false;
  String? lastError;

  bool get loaded => _loaded;
  // A TV must be able to play even if an earlier library cannot be
  // decoded. Use a read-only catalogue in that case. Never write fallback
  // rows over a damaged library or re-enable a disabled provider.
  List<CinemaSource> get _playbackSources {
    if (!NakuDevice.isTV ||
        _sources.any((s) => s.kind == CinemaSourceKind.maccms)) {
      return _sources;
    }
    return [
      ..._sources,
      for (final s in _defaults)
        if (s.kind == CinemaSourceKind.maccms &&
            s.enabled &&
            !_sources.any((item) => item.id == s.id))
          s,
    ];
  }

  List<CinemaSource> get sources => List.unmodifiable(_playbackSources);
  List<CinemaSource> get enabledSources =>
      _playbackSources.where((source) => source.enabled).toList();
  List<CinemaTitle> get favorites => List.unmodifiable(_favorites);
  // Keep the browsing window separate from the account snapshot. Falling off
  // this list is not a deletion, including on the next cold start.
  List<CinemaHistory>? _displayHistory;
  List<CinemaHistory> get history {
    if (!Platform.isMacOS || NakuDevice.isTV) {
      return List.unmodifiable(_history.take(200));
    }
    return _displayHistory ??= List.unmodifiable(
      cinemaDisplayHistory(_history.take(200).toList()),
    );
  }

  /// Include merged source identities so changing source does not orphan cache.
  Set<String> get historyCacheKeys => _historyDocuments.values
      .expand((document) => _recordTitles(document, history: true))
      .map((title) => title.key)
      .toSet();

  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _read().whenComplete(() => _loading = null);
  }

  Future<void> _read() async {
    try {
      _file ??= File(
        '${(await getApplicationSupportDirectory()).path}/cinema/library-v1.json',
      );
      if (await _file!.exists()) {
        final original = await _file!.readAsBytes();
        final decoded = jsonDecode(utf8.decode(original));
        var recovered = false;
        if (NakuDevice.isTV &&
            decoded is Map<String, dynamic> &&
            decoded['version'] == 1) {
          // Older overlapping reloads could append identical source records.
          // Do not resolve conflicting settings (or invalid records) by guessing.
          final seen = <String, Map<String, dynamic>>{};
          for (final row in _strictMaps(decoded['sources'])) {
            final id = row['id'];
            if (id is! String ||
                seen.containsKey(id) && !_syncJSONEqual(seen[id], row)) {
              seen.clear();
              break;
            }
            seen[id] = row;
          }
          if (seen.isNotEmpty &&
              seen.length < (decoded['sources'] as List).length) {
            decoded['sources'] = seen.values.toList();
            recovered = true;
          }
        }
        final raw = _validatedLibrary(decoded);
        final sourceMaps = _strictMaps(raw['sources']);
        final sources = sourceMaps.map(CinemaSource.fromJson).toList();
        final favoriteMaps = _strictMaps(raw['favorites']);
        final historyMaps = _strictMaps(raw['history']);
        // Keep stable order for ties; the first history is the most recently
        // watched complete source/route/episode snapshot, never mixed fields.
        final sortedHistory = historyMaps.indexed.toList()
          ..sort((a, b) {
            final comparison = CinemaHistory.fromJson(
              b.$2,
            ).updatedAt.compareTo(CinemaHistory.fromJson(a.$2).updatedAt);
            return comparison == 0 ? a.$1.compareTo(b.$1) : comparison;
          });
        final context = [
          ...favoriteMaps.expand((map) => _recordTitles(map, history: false)),
          ...historyMaps.expand((map) => _recordTitles(map, history: true)),
        ];
        final compactFavorites = _consolidateRecords(
          favoriteMaps,
          history: false,
          context: context,
        );
        final compactHistory = _consolidateRecords(
          sortedHistory.map((entry) => entry.$2).toList(),
          history: true,
          context: context,
        );
        final needsConsolidation =
            compactFavorites.length != favoriteMaps.length ||
            compactHistory.length != historyMaps.length;
        final applied = _readAppliedPacks(raw);
        final pending = _sourcePacks
            .where((pack) => !applied.contains(pack.id))
            .toList();
        _validatePacks(_sourcePacks);
        if (pending.isNotEmpty) {
          for (final pack in pending) {
            sources.removeWhere((s) => pack.removedSourceIds.contains(s.id));
            sourceMaps.removeWhere(
              (s) => pack.removedSourceIds.contains(s['id']),
            );
            for (final (index, source) in sources.indexed) {
              final upgraded = pack.upgradeUrl(source);
              if (identical(upgraded, source)) continue;
              sources[index] = upgraded;
              sourceMaps[index] = {...sourceMaps[index], 'url': upgraded.url};
            }
            final ids = sources.map((source) => source.id).toSet();
            final urls = sources
                .map((source) => _canonicalUrl(source.url))
                .toSet();
            final additions = <CinemaSource>[];
            for (final source in pack.sources) {
              final url = _canonicalUrl(source.url);
              if (ids.contains(source.id) || urls.contains(url)) continue;
              additions.add(source);
              ids.add(source.id);
              urls.add(url);
            }
            final insertion =
                sources.lastIndexWhere(
                  (source) => source.kind == CinemaSourceKind.maccms,
                ) +
                1;
            sources.insertAll(insertion, additions);
            sourceMaps.insertAll(
              insertion,
              additions.map((source) => source.toJson()),
            );
            // A skipped duplicate is handled too; a deleted preset stays deleted.
            applied.add(pack.id);
          }
        }
        if (pending.isNotEmpty || needsConsolidation || recovered) {
          if (recovered) {
            await _backupBeforeWorkConsolidation(original);
            debugPrint('NAKU-TV catalogue recovered duplicate providers');
          }
          final upgraded = {
            ...raw,
            if (pending.isNotEmpty) 'sources': sourceMaps,
            if (pending.isNotEmpty) 'appliedSourcePacks': applied.toList(),
            if (needsConsolidation) 'favorites': compactFavorites,
            if (needsConsolidation) 'history': compactHistory,
          };
          // Back up exact original bytes before either migration writes. A
          // library-only consolidation must not mark a source pack installed.
          if (needsConsolidation) {
            await _backupBeforeWorkConsolidation(original);
          }
          for (final pack in pending) {
            await _backupBeforeSourceUpgrade(original, pack.backupVersion);
          }
          await _writeEncoded(
            const JsonEncoder.withIndent('  ').convert(upgraded),
          );
        }
        // Publish a complete in-memory snapshot in one synchronous turn.
        // Readers keep using the previous routes throughout async disk I/O.
        final parsedFavorites = compactFavorites
            .map(CinemaTitle.fromJson)
            .toList();
        final parsedHistory = [
          for (final map in compactHistory)
            CinemaHistory.fromJson(
              map,
              recoveredVariants: _mergedEntries(
                map,
              ).map((entry) => _recordTitle(entry, history: true)),
            ),
        ];
        _libraryExtras = Map.of(raw)
          ..removeWhere(
            (key, _) => const {
              'version',
              'sources',
              'favorites',
              'history',
              'appliedSourcePacks',
            }.contains(key),
          );
        _appliedSourcePacks
          ..clear()
          ..addAll(applied);
        _sources
          ..clear()
          ..addAll(sources);
        _favorites
          ..clear()
          ..addAll(parsedFavorites);
        _history
          ..clear()
          ..addAll(parsedHistory);
        _sourceDocuments.clear();
        _favoriteDocuments.clear();
        _historyDocuments.clear();
        for (final map in sourceMaps) {
          _sourceDocuments[map['id'] as String] = map;
        }
        for (final (index, title) in parsedFavorites.indexed) {
          _favoriteDocuments[title.key] = compactFavorites[index];
        }
        for (final (index, item) in parsedHistory.indexed) {
          _historyDocuments[item.title.key] = compactHistory[index];
        }
      } else {
        _libraryExtras.addAll(PersonalDefaults.current.cinema);
        for (final source in _defaults) {
          source.validate();
        }
        _validatePacks(_sourcePacks);
        _sources.addAll(_defaults);
        _appliedSourcePacks.addAll(_freshSourcePackIds);
      }
      _invalidateIdentityCache();
      _loaded = true;
      lastError = null;
      _notify();
    } catch (error) {
      if (NakuDevice.isTV) {
        final reason =
            error is FormatException && error.message.endsWith('原文件已保留')
            ? error.message.replaceAll(RegExp(r'[a-zA-Z0-9_]+'), 'field')
            : error.runtimeType;
        debugPrint('NAKU-TV catalogue load failed=$reason');
      }
      lastError = '本地影院资料读取失败：$error';
      _notify();
      rethrow;
    }
  }

  CinemaSource? sourceById(String id) =>
      _playbackSources.where((source) => source.id == id).firstOrNull;
  bool isFavorite(CinemaTitle title) => _favoriteMatches(title).isNotEmpty;

  /// Route and episode indexes belong to a source. A different source's latest
  /// work history must never silently become this source's resume position.
  CinemaHistory? historyFor(CinemaTitle title) =>
      _history.where((item) => item.title.key == title.key).firstOrNull;

  /// For display/navigation: open the returned title to resume its saved source.
  CinemaHistory? historyForWork(CinemaTitle title) {
    final matches = _historyMatches(title);
    return _history
        .where((item) => matches.contains(item.title.key))
        .firstOrNull;
  }

  List<CinemaTitle> get _identityContext => _identityTitles ??= [
    ..._favoriteDocuments.values.expand(
      (m) => _recordTitles(m, history: false),
    ),
    ..._historyDocuments.values.expand((m) => _recordTitles(m, history: true)),
  ];

  void _invalidateIdentityCache() {
    _identityTitles = null;
    _identityMatches.clear();
  }

  Set<String> _matches(CinemaTitle title, {required bool history}) {
    final key = (history, _identitySignature(title));
    final cached = _identityMatches[key];
    if (cached != null) return cached;
    final result = _matchingRecordKeys(
      title,
      history ? _historyDocuments.values : _favoriteDocuments.values,
      history: history,
      context: _identityContext,
    );
    if (_identityMatches.length >= 512) {
      _identityMatches.remove(_identityMatches.keys.first);
    }
    _identityMatches[key] = result;
    return result;
  }

  Set<String> _favoriteMatches(CinemaTitle title) =>
      _matches(title, history: false);
  Set<String> _historyMatches(CinemaTitle title) =>
      _matches(title, history: true);

  Map<String, dynamic> get extras => Map.unmodifiable(_libraryExtras);

  /// Caption contents stay in the local application cache, outside library
  /// exports and backups. Tests use the directory of their explicit store.
  Future<Directory> subtitleCacheDirectory() async {
    await _ready();
    return Directory('${_file!.parent.path}/subtitles-v1');
  }

  Future<void> setExtra(String key, Object? value) async {
    if (const {
      'version',
      'sources',
      'favorites',
      'history',
      'appliedSourcePacks',
    }.contains(key)) {
      throw const FormatException('保留的片库字段');
    }
    await _ready();
    _libraryExtras[key] = jsonDecode(jsonEncode(value));
    await _persist();
    _notify();
  }

  Future<void> _ready() async {
    await load();
    while (_restoring != null) {
      await _restoring!.future;
    }
  }

  /// Even a clean conditional poll must respect an in-flight restore or write.
  Future<void> settleForAccountSync() async {
    await _ready();
    await flush();
  }

  /// Only the complete account records, including merged variants and records
  /// outside the 200-item UI. Copy at the boundary, just as a full export does.
  Future<Map<String, dynamic>> accountSyncRecords() async {
    await settleForAccountSync();
    final records = <String, dynamic>{
      for (final item in _favorites)
        'cf:${item.key}': _favoriteDocuments[item.key]!,
      for (final item in _history)
        'ch:${item.title.key}': _historyDocuments[item.title.key]!,
    };
    return jsonDecode(jsonEncode(records)) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> exportLibrary() async {
    await _ready();
    await flush();
    return _snapshotLoaded();
  }

  Map<String, dynamic> _snapshotLoaded() =>
      jsonDecode(
            jsonEncode({
              ..._libraryExtras,
              'version': 1,
              'sources': _sources
                  .map(
                    (s) =>
                        _mergeKnownDocument(_sourceDocuments[s.id], s.toJson()),
                  )
                  .toList(),
              'favorites': _favorites
                  .map((s) => _favoriteDocuments[s.key])
                  .toList(),
              'history': _history
                  .map((s) => _historyDocuments[s.title.key])
                  .toList(),
              'appliedSourcePacks': _appliedSourcePacks.toList(),
            }),
          )
          as Map<String, dynamic>;

  static void validateBackup(Object? raw) {
    _validatedLibrary(raw);
  }

  /// Validate before mutation. Merge preserves local source order and chooses
  /// the latest whole history snapshot, never mixing episode and position.
  Future<void> restoreLibrary(
    Map<String, dynamic> backup, {
    bool merge = true,
  }) async {
    final imported = _validatedLibrary(jsonDecode(jsonEncode(backup)));
    await _ready();
    while (_restoring != null) {
      await _restoring!.future;
    }
    final barrier = _restoring = Completer<void>();
    try {
      await flush();
      var next = imported;
      if (merge) {
        final current = _snapshotLoaded();
        final sources = _strictMaps(current['sources']);
        final ids = sources.map((s) => s['id']).toSet();
        final remap = <String, String>{};
        for (final source in _strictMaps(imported['sources'])) {
          final existing = sources
              .where((s) => s['url'] == source['url'])
              .firstOrNull;
          final oldId = source['id'] as String;
          if (existing != null) {
            remap[oldId] = existing['id'] as String;
            continue;
          }
          var id = oldId;
          while (!ids.add(id)) {
            id = '$id-import';
          }
          remap[oldId] = id;
          sources.add({...source, 'id': id});
        }
        Object? mapped(Object? value) {
          if (value is List) return value.map(mapped).toList();
          if (value is Map) {
            return {
              for (final e in value.entries)
                e.key.toString(): e.key == 'sourceId'
                    ? remap[e.value] ?? e.value
                    : mapped(e.value),
            };
          }
          return value;
        }

        final favorites = [
          ..._strictMaps(current['favorites']),
          ..._strictMaps(mapped(imported['favorites'])),
        ];
        final history =
            [
              ..._strictMaps(current['history']),
              ..._strictMaps(mapped(imported['history'])),
            ]..sort(
              (a, b) => CinemaHistory.fromJson(
                b,
              ).updatedAt.compareTo(CinemaHistory.fromJson(a).updatedAt),
            );
        final context = [
          ...favorites.expand((m) => _recordTitles(m, history: false)),
          ...history.expand((m) => _recordTitles(m, history: true)),
        ];
        next = {
          ...imported,
          ...current,
          'sources': sources,
          'favorites': _consolidateRecords(
            favorites,
            history: false,
            context: context,
          ),
          'history': _consolidateRecords(
            history,
            history: true,
            context: context,
          ).toList(),
          'appliedSourcePacks': {
            ..._readAppliedPacks(current),
            ..._readAppliedPacks(imported),
          }.toList(),
          'subscriptions': {
            for (final sub in jsonMaps(current['subscriptions']))
              '${sub['url']}': sub,
            for (final sub in jsonMaps(imported['subscriptions']))
              '${sub['url']}': sub,
          }.values.toList(),
        };
      }
      _validatedLibrary(next);
      final original = await _file!.exists()
          ? await _file!.readAsBytes()
          : null;
      if (original != null) {
        await File(
          '${_file!.path}.pre-restore-${DateTime.now().microsecondsSinceEpoch}.bak',
        ).writeAsBytes(original, flush: true);
      }
      await _writeEncoded(const JsonEncoder.withIndent('  ').convert(next));
      await _read();
    } finally {
      _restoring = null;
      barrier.complete();
    }
  }

  /// Applies remote library values only if the local value has not changed
  /// since it was observed. Playback and UI edits wait behind this barrier.
  Future<Set<String>> applyAccountSync(
    Map<String, dynamic> expected,
    Map<String, dynamic> desired,
  ) async {
    await _ready();
    while (_restoring != null) {
      await _restoring!.future;
    }
    final barrier = _restoring = Completer<void>();
    final skipped = <String>{};
    try {
      await flush();
      final current = _snapshotLoaded();
      final next = Map<String, dynamic>.from(current);
      for (final (field, prefix) in [
        ('favorites', 'cf:'),
        ('history', 'ch:'),
      ]) {
        String key(Map<String, dynamic> m) =>
            prefix +
            (field == 'history'
                ? CinemaHistory.fromJson(m).title.key
                : CinemaTitle.fromJson(m).key);
        final rows = {for (final m in _strictMaps(current[field])) key(m): m};
        for (final k in {
          ...expected.keys,
          ...desired.keys,
        }.where((k) => k.startsWith(prefix))) {
          // Canonical serialization below avoids map insertion-order differences.
          if (!_syncJSONEqual(rows[k], expected[k])) {
            skipped.add(k);
            continue;
          }
          if (desired[k] == null) {
            rows.remove(k);
          } else {
            rows[k] = Map<String, dynamic>.from(desired[k]);
          }
        }
        final values = rows.values.toList();
        if (field == 'history') {
          values.sort(
            (a, b) => CinemaHistory.fromJson(
              b,
            ).updatedAt.compareTo(CinemaHistory.fromJson(a).updatedAt),
          );
        }
        next[field] = values;
      }
      _validatedLibrary(next);
      if (!_syncJSONEqual(next, current)) {
        await _writeEncoded(jsonEncode(next));
        await _read();
      }
      return skipped;
    } finally {
      _restoring = null;
      barrier.complete();
    }
  }

  /// Apply only the managed delta; keep unknown fields, favorites and user order.
  Future<void> applySubscriptionChanges(
    List<CinemaSource> updates,
    List<Map<String, dynamic>> subscriptions,
  ) async {
    await _ready();
    for (final source in updates) {
      source.validate();
    }
    final oldSubscriptions = _libraryExtras['subscriptions'];
    final before = <String, CinemaSource?>{};
    final oldDocs = <String, Map<String, dynamic>?>{};
    for (final source in updates) {
      final index = _sources.indexWhere((s) => s.id == source.id);
      before[source.id] = index < 0 ? null : _sources[index];
      oldDocs[source.id] = _sourceDocuments[source.id];
      final doc = {...?_sourceDocuments[source.id]};
      for (final key in [
        'headers',
        'rule',
        'searchable',
        'quickSearch',
        'changeable',
      ]) {
        doc.remove(key);
      }
      _sourceDocuments[source.id] = {...doc, ...source.toJson()};
      if (index < 0) {
        _sources.add(source);
      } else {
        _sources[index] = source;
      }
    }
    final saved = jsonDecode(jsonEncode(subscriptions));
    _libraryExtras['subscriptions'] = saved;
    try {
      await _persist();
    } catch (_) {
      if (identical(saved, _libraryExtras['subscriptions'])) {
        if (oldSubscriptions == null) {
          _libraryExtras.remove('subscriptions');
        } else {
          _libraryExtras['subscriptions'] = oldSubscriptions;
        }
      }
      for (final source in updates) {
        final i = _sources.indexOf(source);
        if (i < 0) continue;
        final old = before[source.id];
        if (old == null) {
          _sources.removeAt(i);
        } else {
          _sources[i] = old;
        }
        final doc = oldDocs[source.id];
        if (doc == null) {
          _sourceDocuments.remove(source.id);
        } else {
          _sourceDocuments[source.id] = doc;
        }
      }
      rethrow;
    }
    _notify();
  }

  Future<void> addSources(List<CinemaSource> sources) async {
    for (final source in sources) {
      source.validate();
    }
    await _ready();
    final ids = _sources.map((s) => s.id).toSet();
    final urls = _sources.map((s) => _canonicalUrl(s.url)).toSet();
    for (final source in sources) {
      if (ids.contains(source.id) || urls.contains(_canonicalUrl(source.url))) {
        continue;
      }
      ids.add(source.id);
      urls.add(_canonicalUrl(source.url));
      _sources.add(source);
      _sourceDocuments[source.id] = source.toJson();
    }
    await _persist();
    _notify();
  }

  Future<void> saveSource(CinemaSource source) async {
    source.validate();
    await _ready();
    final document = Map<String, dynamic>.of(_sourceDocuments[source.id] ?? {})
      ..remove('headers')
      ..remove('searchable')
      ..remove('quickSearch')
      ..remove('changeable')
      ..remove('rule');
    _sourceDocuments[source.id] = {...document, ...source.toJson()};
    final index = _sources.indexWhere((item) => item.id == source.id);
    if (index < 0) {
      _sources.add(source);
    } else {
      _sources[index] = source;
    }
    _notify();
    await _persist();
  }

  Future<void> reorderMovieSources(List<String> ids) async {
    await _ready();
    final movieSources = {
      for (final s in _sources)
        if (s.kind == CinemaSourceKind.maccms) s.id: s,
    };
    if (ids.length != movieSources.length ||
        ids.toSet().length != ids.length ||
        !ids.every(movieSources.containsKey)) {
      throw const FormatException('片源列表已变化，请重新拖动');
    }
    var next = 0;
    for (var i = 0; i < _sources.length; i++) {
      if (_sources[i].kind == CinemaSourceKind.maccms) {
        _sources[i] = movieSources[ids[next++]]!;
      }
    }
    _notify();
    await _persist();
  }

  Future<void> removeSource(String id) async {
    await _ready();
    _sources.removeWhere((source) => source.id == id);
    _sourceDocuments.remove(id);
    _notify();
    await _persist();
  }

  Future<void> toggleFavorite(CinemaTitle title) async {
    await _ready();
    final matches = _favoriteMatches(title);
    if (matches.isNotEmpty) {
      _favorites.removeWhere((item) => matches.contains(item.key));
      _favoriteDocuments.removeWhere((key, _) => matches.contains(key));
    } else {
      _favorites.insert(0, title);
      _favoriteDocuments[title.key] = title.toJson();
    }
    _invalidateIdentityCache();
    _notify();
    await _persist();
  }

  Future<void> recordProgress({
    required CinemaTitle title,
    required int routeIndex,
    required int episodeIndex,
    required int positionSeconds,
    int durationSeconds = 0,
    CinemaContentAnchor? contentAnchor,
    CinemaPlaybackPreferences? playbackPreferences,
    bool? playedOriginal,
    Iterable<CinemaTitle> variants = const [],
  }) async {
    await _ready();
    if (routeIndex < 0 ||
        episodeIndex < 0 ||
        positionSeconds < 0 ||
        durationSeconds < 0) {
      throw const FormatException('播放进度不能为负数');
    }
    final matches = _historyMatches(title);
    final previous = [
      for (final item in _history)
        if (matches.contains(item.title.key))
          _historyDocuments[item.title.key]!,
    ];
    var identityChanged =
        previous.length != 1 ||
        _identitySignature(_recordTitle(previous.single, history: true)) !=
            _identitySignature(title);
    final known = <String, CinemaTitle>{
      for (final record in _history.where((h) => matches.contains(h.title.key)))
        for (final v in [record.title, ...record.variants]) v.key: v,
      for (final v in variants) v.key: v,
    }..remove(title.key);
    final previousPreferences = previous
        .map(
          (doc) => CinemaPlaybackPreferences.parse(doc['playbackPreferences']),
        )
        .nonNulls
        .firstOrNull;
    final item = CinemaHistory(
      variants: known.values
          .take(32)
          .map((v) => v.copyWith(routes: const []))
          .toList(),
      title: title,
      routeIndex: routeIndex,
      episodeIndex: episodeIndex,
      positionSeconds: positionSeconds,
      durationSeconds: durationSeconds,
      contentAnchor: contentAnchor,
      playedOriginal: playedOriginal,
      playbackPreferences: playbackPreferences == null
          ? previousPreferences
          : previousPreferences?.merge(playbackPreferences) ??
                playbackPreferences,
      updatedAt: DateTime.now().toUtc(),
    );
    final sameSource =
        _historyDocuments[title.key] ??
        previous
            .expand((m) => [m, ..._mergedEntries(m)])
            .where((m) => _recordTitle(m, history: true).key == title.key)
            .firstOrNull;
    final document = _mergeKnownDocument(sameSource, item.toJson());
    if (contentAnchor == null) document.remove('contentAnchor');
    if (playedOriginal == null) document.remove('playedOriginal');
    final combined = _mergeRecordDocuments(
      document,
      previous.where((m) => _recordTitle(m, history: true).key != title.key),
      history: true,
    );
    _history.removeWhere((item) => matches.contains(item.title.key));
    _historyDocuments.removeWhere((key, _) => matches.contains(key));
    _history.insert(0, item);
    _historyDocuments[title.key] = combined;
    if (identityChanged) _invalidateIdentityCache();
    _notify();
    await _persist();
  }

  Future<CinemaLibraryUndo?> removeFavorite(CinemaTitle title) =>
      _removeLibraryEntry(title, history: false);

  Future<CinemaLibraryUndo?> removeHistory(CinemaTitle title) =>
      _removeLibraryEntry(title, history: true);

  Future<CinemaLibraryUndo?> _removeLibraryEntry(
    CinemaTitle title, {
    required bool history,
  }) async {
    await _ready();
    final matches = _matches(title, history: history);
    if (matches.isEmpty) return null;
    final documents = history ? _historyDocuments : _favoriteDocuments;
    final orderedKeys = history
        ? _history.map((item) => item.title.key)
        : _favorites.map((item) => item.key);
    final removed = <_RemovedLibraryEntry>[
      for (final entry in orderedKeys.indexed)
        if (matches.contains(entry.$2))
          (
            index: entry.$1,
            // Preserve merged source identities, timestamps and unknown fields.
            document: Map<String, dynamic>.from(
              jsonDecode(jsonEncode(documents[entry.$2])) as Map,
            ),
          ),
    ];
    if (history) {
      _history.removeWhere((item) => matches.contains(item.title.key));
    } else {
      _favorites.removeWhere((item) => matches.contains(item.key));
    }
    documents.removeWhere((key, _) => matches.contains(key));
    _invalidateIdentityCache();
    _notify();
    try {
      await _persist();
    } catch (_) {
      _restoreLibraryEntries(removed, history: history);
      // A queued concurrent save may already contain the deletion. Append the
      // compensating snapshot without allowing another failure to hide it.
      try {
        await _persist();
      } catch (_) {}
      rethrow;
    }
    return CinemaLibraryUndo._(() async {
      await _ready();
      if (!_restoreLibraryEntries(removed, history: history)) return false;
      await _persist();
      return true;
    });
  }

  bool _restoreLibraryEntries(
    List<_RemovedLibraryEntry> removed, {
    required bool history,
  }) {
    final documents = history ? _historyDocuments : _favoriteDocuments;
    final originals = removed
        .expand((entry) => _recordTitles(entry.document, history: history))
        .toList();
    final context = [..._identityContext, ...originals];
    if (originals.any(
      (title) => _matchingRecordKeys(
        title,
        documents.values,
        history: history,
        context: context,
      ).isNotEmpty,
    )) {
      // Watching or favoriting this work again takes precedence over undo.
      return false;
    }
    for (final entry in removed) {
      final document = entry.document;
      if (history) {
        final item = CinemaHistory.fromJson(document);
        _history.insert(entry.index.clamp(0, _history.length), item);
        _historyDocuments[item.title.key] = document;
      } else {
        final item = CinemaTitle.fromJson(document);
        _favorites.insert(entry.index.clamp(0, _favorites.length), item);
        _favoriteDocuments[item.key] = document;
      }
    }
    if (history) {
      final ordered = _history.indexed.toList()
        ..sort((a, b) {
          final updated = b.$2.updatedAt.compareTo(a.$2.updatedAt);
          return updated == 0 ? a.$1.compareTo(b.$1) : updated;
        });
      _history
        ..clear()
        ..addAll(ordered.map((entry) => entry.$2));
      final kept = _history.map((item) => item.title.key).toSet();
      _historyDocuments.removeWhere((key, _) => !kept.contains(key));
    }
    _invalidateIdentityCache();
    _notify();
    return true;
  }

  Future<void> clearHistory() async {
    await _ready();
    _history.clear();
    _historyDocuments.clear();
    _invalidateIdentityCache();
    _notify();
    await _persist();
  }

  Future<void> _persist() {
    final encoded = const JsonEncoder.withIndent('  ').convert({
      ..._libraryExtras,
      'version': 1,
      'sources': _sources
          .map(
            (item) =>
                _mergeKnownDocument(_sourceDocuments[item.id], item.toJson()),
          )
          .toList(),
      'favorites': _favorites
          .map((item) => _favoriteDocuments[item.key]!)
          .toList(),
      'history': _history
          .map((item) => _historyDocuments[item.title.key]!)
          .toList(),
      'appliedSourcePacks': _appliedSourcePacks.toList(),
    });
    // A failed write is reported to its caller and does not poison later writes.
    final next = _writeTail.catchError((Object _) {}).then((_) async {
      try {
        await _writeEncoded(encoded);
        lastError = null;
      } catch (error) {
        lastError = '本地影院资料保存失败：$error';
        _notify();
        rethrow;
      }
    });
    _writeTail = next;
    return next;
  }

  Future<void> _writeEncoded(String encoded) async {
    final file = _file!;
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(encoded, flush: true);
    await temporary.rename(file.path);
  }

  Future<void> _backupBeforeSourceUpgrade(
    List<int> original,
    String version,
  ) async {
    final backup = File('${_file!.path}.pre-$version.bak');
    if (await backup.exists()) return;
    final temporary = File('${backup.path}.tmp');
    await temporary.writeAsBytes(original, flush: true);
    await temporary.rename(backup.path);
  }

  Future<void> _backupBeforeWorkConsolidation(List<int> original) async {
    final base = '${_file!.path}.pre-work-dedup-v1';
    var backup = File('$base.bak');
    if (await backup.exists()) {
      if (listEquals(await backup.readAsBytes(), original)) return;
      var suffix = DateTime.now().microsecondsSinceEpoch;
      do {
        backup = File('$base.$suffix.bak');
        suffix++;
      } while (await backup.exists());
    }
    final temporary = File('${backup.path}.tmp');
    await temporary.writeAsBytes(original, flush: true);
    await temporary.rename(backup.path);
  }

  /// Await this before closing the player or the application.
  Future<void> flush() => _writeTail;

  void _notify() {
    _displayHistory = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

// The visible arrays remain one record per work. Removed source snapshots
// remain here so unknown per-entry data and stronger identity evidence survive.
const _workEntriesKey = 'nakuWorkEntriesV1';

List<Map<String, dynamic>> _mergedEntries(Map<String, dynamic> document) {
  if (!document.containsKey(_workEntriesKey)) return const [];
  final result = _strictMaps(document[_workEntriesKey]);
  if (result.any((entry) => entry.containsKey(_workEntriesKey))) {
    throw const FormatException('影院合并记录不可嵌套，原文件已保留');
  }
  return result;
}

String _identitySignature(CinemaTitle title) => jsonEncode([
  title.sourceId,
  title.id,
  title.title,
  title.year,
  title.category,
  title.aliases,
  title.releaseDateText,
  title.remarks,
  title.doubanId,
  title.imdbId,
  title.rottenTomatoesId,
]);

CinemaTitle _recordTitle(
  Map<String, dynamic> document, {
  required bool history,
}) {
  final title = history
      ? Map<String, dynamic>.from(document['title'] as Map)
      : document;
  // Identity checks never need to parse stored media routes or signed URLs.
  return CinemaTitle.fromJson({
    for (final key in [
      'id',
      'sourceId',
      'title',
      'year',
      'category',
      'aliases',
      'releaseDateText',
      'remarks',
      'doubanId',
      'imdbId',
      'rottenTomatoesId',
    ])
      key: title[key],
  });
}

Iterable<CinemaTitle> _recordTitles(
  Map<String, dynamic> document, {
  required bool history,
}) sync* {
  yield _recordTitle(document, history: history);
  for (final original in _mergedEntries(document)) {
    yield _recordTitle(original, history: history);
  }
}

Set<String> _matchingRecordKeys(
  CinemaTitle query,
  Iterable<Map<String, dynamic>> documents, {
  required bool history,
  required Iterable<CinemaTitle> context,
}) {
  final records = documents.toList();
  final groups = groupCinemaLibraryTitles([
    ...context,
    ...records.expand((m) => _recordTitles(m, history: history)),
    query,
  ]);
  final group = groups
      .where((g) => g.variants.any((v) => v.key == query.key))
      .firstOrNull;
  if (group == null) return {};
  final keys = group.variants.map((v) => v.key).toSet();
  return {
    for (final record in records)
      if (_recordTitles(
        record,
        history: history,
      ).any((v) => keys.contains(v.key)))
        _recordTitle(record, history: history).key,
  };
}

List<Map<String, dynamic>> _consolidateRecords(
  List<Map<String, dynamic>> originals, {
  required bool history,
  required List<CinemaTitle> context,
}) {
  final groups = groupCinemaLibraryTitles(context);
  final groupByKey = <String, int>{};
  for (var i = 0; i < groups.length; i++) {
    for (final title in groups[i].variants) {
      groupByKey[title.key] = i;
    }
  }
  final compact = <Map<String, dynamic>>[];
  final savedByGroup = <int, Set<int>>{};
  for (final original in originals) {
    final title = _recordTitle(original, history: history);
    final group = groupByKey[title.key];
    final matches = savedByGroup[group] ?? const <int>{};
    final int index;
    if (matches.length == 1) {
      index = matches.single;
      compact[index] = _mergeRecordDocuments(compact[index], [
        original,
      ], history: history);
    } else {
      // Multiple possible saved works must not be joined through weak metadata.
      index = compact.length;
      compact.add(original);
    }
    for (final identity in _recordTitles(original, history: history)) {
      final group = groupByKey[identity.key];
      if (group != null) savedByGroup.putIfAbsent(group, () => {}).add(index);
    }
  }
  return compact;
}

Map<String, dynamic> _mergeRecordDocuments(
  Map<String, dynamic> primary,
  Iterable<Map<String, dynamic>> others, {
  required bool history,
}) {
  var result = Map<String, dynamic>.of(primary)..remove(_workEntriesKey);
  final key = _recordTitle(primary, history: history).key;
  final archived = <String, Map<String, dynamic>>{};
  // Newer visible snapshots precede already archived snapshots for a source.
  final candidates = [
    ...others,
    ..._mergedEntries(primary),
    ...others.expand(_mergedEntries),
  ];
  for (final document in candidates) {
    final clean = Map<String, dynamic>.of(document)..remove(_workEntriesKey);
    final candidateKey = _recordTitle(clean, history: history).key;
    if (candidateKey == key) {
      result = _mergeKnownDocument(clean, result);
    } else {
      final newer = archived[candidateKey];
      archived[candidateKey] = newer == null
          ? clean
          : _mergeKnownDocument(clean, newer);
    }
  }
  if (archived.isNotEmpty) result[_workEntriesKey] = archived.values.toList();
  return result;
}

/// Preserve unrecognized fields on an existing entry while honoring every
/// explicit replacement (including removed headers/rules) in known fields.
Map<String, dynamic> _mergeKnownDocument(
  Map<String, dynamic>? old,
  Map<String, dynamic> fresh,
) {
  if (old == null) return fresh;
  final result = {...old, ...fresh};
  if (old['title'] is Map<String, dynamic> &&
      fresh['title'] is Map<String, dynamic>) {
    result['title'] = _mergeKnownDocument(
      old['title'] as Map<String, dynamic>,
      fresh['title'] as Map<String, dynamic>,
    );
  }
  for (final field in ['routes', 'episodes']) {
    if (old[field] is! List || fresh[field] is! List) continue;
    final previous = _strictMaps(old[field]);
    result[field] = _strictMaps(fresh[field]).map((entry) {
      final candidates = previous
          .where(
            (other) => field == 'episodes'
                ? other['url'] == entry['url']
                : other['name'] == entry['name'],
          )
          .toList();
      return candidates.length == 1
          ? _mergeKnownDocument(candidates.single, entry)
          : entry;
    }).toList();
  }
  return result;
}

List<Map<String, dynamic>> _strictMaps(Object? value) {
  if (value is! List || value.any((item) => item is! Map<String, dynamic>)) {
    throw const FormatException('影院资料列表包含无效条目，原文件已保留');
  }
  return value.map((item) => Map<String, dynamic>.from(item as Map)).toList();
}

void _stringField(
  Map<String, dynamic> map,
  String key, {
  bool required = false,
  bool nonempty = false,
}) {
  if (!map.containsKey(key) && !required) return;
  final value = map[key];
  if (value is! String || (nonempty && value.trim().isEmpty)) {
    throw FormatException('影院资料字段 $key 无效，原文件已保留');
  }
}

void _validateTitleMap(Map<String, dynamic> map) {
  for (final key in ['id', 'sourceId', 'title']) {
    _stringField(map, key, required: true, nonempty: true);
  }
  for (final key in [
    'poster',
    'description',
    'category',
    'categoryId',
    'year',
    'remarks',
  ]) {
    _stringField(map, key);
  }
  for (final route in _strictMaps(
    map.containsKey('routes') ? map['routes'] : const [],
  )) {
    _stringField(route, 'name', required: true);
    for (final episode in _strictMaps(route['episodes'])) {
      _stringField(episode, 'name', required: true);
      _stringField(episode, 'url', required: true, nonempty: true);
      requireHttpUrl(episode['url'] as String);
    }
  }
  CinemaTitle.fromJson(map);
}

Set<String> _readAppliedPacks(Map<String, dynamic> raw) {
  if (!raw.containsKey('appliedSourcePacks')) return {};
  final value = raw['appliedSourcePacks'];
  if (value is! List ||
      value.any((id) => id is! String || id.trim().isEmpty) ||
      value.toSet().length != value.length) {
    throw const FormatException('片源升级记录无效，原文件已保留');
  }
  return value.cast<String>().toSet();
}

Map<String, dynamic> _validatedLibrary(Object? value) {
  if (value is! Map<String, dynamic> || value['version'] != 1) {
    throw const FormatException('影院本地数据格式无法识别，原文件已保留');
  }
  final raw = Map<String, dynamic>.of(value);
  final ids = <String>{};
  for (final map in _strictMaps(raw['sources'])) {
    for (final key in ['id', 'name', 'kind', 'url']) {
      _stringField(map, key, required: true, nonempty: true);
    }
    _stringField(map, 'description');
    if ((map.containsKey('enabled') && map['enabled'] is! bool) ||
        (map['rule'] != null && map['rule'] is! Map<String, dynamic>)) {
      throw const FormatException('片源配置字段无效，原文件已保留');
    }
    if (map.containsKey('headers')) {
      final headers = map['headers'];
      if (headers is! Map<String, dynamic> ||
          headers.values.any((value) => value is! String)) {
        throw const FormatException('片源请求头资料无效，原文件已保留');
      }
    }
    final source = CinemaSource.fromJson(map);
    if (!ids.add(source.id)) {
      throw const FormatException('片源 ID 重复，原文件已保留');
    }
  }
  for (final title in _strictMaps(raw['favorites'])) {
    _validateTitleMap(title);
    for (final archived in _mergedEntries(title)) {
      _validateTitleMap(archived);
    }
  }
  final historyRecords = _strictMaps(raw['history']);
  for (final history in [
    ...historyRecords,
    ...historyRecords.expand(_mergedEntries),
  ]) {
    final title = history['title'];
    if (title is! Map<String, dynamic>) {
      throw const FormatException('观看记录影片资料无效，原文件已保留');
    }
    _validateTitleMap(title);
    for (final key in [
      'routeIndex',
      'episodeIndex',
      'positionSeconds',
      'durationSeconds',
    ]) {
      if (key == 'durationSeconds' && !history.containsKey(key)) continue;
      final number = history[key];
      if (number is! int || number < 0) {
        throw FormatException('观看记录字段 $key 无效，原文件已保留');
      }
    }
    _stringField(history, 'updatedAt', required: true);
    if (DateTime.tryParse(history['updatedAt'] as String) == null) {
      throw const FormatException('观看记录时间无效，原文件已保留');
    }
    CinemaHistory.fromJson(history);
  }
  _readAppliedPacks(raw);
  return raw;
}

void _validatePacks(List<CinemaSourcePack> packs) {
  final ids = <String>{};
  for (final pack in packs) {
    if (pack.id.trim().isEmpty ||
        !ids.add(pack.id) ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(pack.backupVersion)) {
      throw const FormatException('片源升级包 ID 无效');
    }
    for (final source in pack.sources) {
      source.validate();
    }
  }
}

String _canonicalUrl(String value) {
  final uri = requireHttpUrl(value);
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final port = uri.hasPort && uri.port != (scheme == 'https' ? 443 : 80)
      ? uri.port
      : null;
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  final ikunAlias =
      scheme == 'https' &&
      host == _ikunApiHost &&
      port == null &&
      !uri.hasQuery &&
      _ikunAliasPaths.contains(path);
  final keys = uri.queryParametersAll.keys.toList()..sort();
  return Uri(
    scheme: scheme,
    host: host,
    port: port,
    path: ikunAlias ? _ikunHlsPath : path,
    queryParameters: keys.isEmpty
        ? null
        : {for (final key in keys) key: uri.queryParametersAll[key]!},
  ).toString();
}

const cinemaRuyiSource = CinemaSource(
  id: 'maccms-ruyi',
  name: '如意影视',
  kind: CinemaSourceKind.maccms,
  url: 'https://cj.rycjapi.com/api.php/provide/vod',
  description: '电影 / 剧集',
);

List<CinemaSource> _initialCinemaSources() {
  final profile = PersonalDefaults.current.sources;
  if (profile.isEmpty) return bundledCinemaSources;
  final sources = profile
      .map(CinemaSource.fromJson)
      .map(cinemaFeifanHttpsPack.upgradeUrl)
      .toList();
  for (final preset in [
    if (Platform.isMacOS || Platform.isAndroid) cinemaRuyiSource,
    if (Platform.isAndroid || Platform.isMacOS || Platform.isWindows)
      cinemaFilmLibrarySource,
    cinemaLiangziSource,
    if (Platform.isMacOS || Platform.isAndroid && NakuDevice.isTV)
      cinemaIKunSource,
  ]) {
    if (sources.any(
      (s) =>
          s.id == preset.id ||
          _canonicalUrl(s.url) == _canonicalUrl(preset.url),
    )) {
      continue;
    }
    sources.insert(
      sources.lastIndexWhere((s) => s.kind == CinemaSourceKind.maccms) + 1,
      preset,
    );
  }
  return sources;
}

const cinemaFilmLibrarySource = CinemaSource(
  id: 'maccms-dytt',
  name: '电影天堂',
  kind: CinemaSourceKind.maccms,
  url: 'https://api.dyttcj.com/api.php/provide/vod/',
  description: '电影 / 剧集',
);
const cinemaFilmLibraryPack = CinemaSourcePack(
  id: 'cinema-android-film-library-3.2.21',
  backupVersion: '3.2.21',
  sources: [cinemaFilmLibrarySource],
);

const cinemaLiangziSource = CinemaSource(
  id: 'maccms-liangzi',
  name: '量子影视',
  kind: CinemaSourceKind.maccms,
  url: 'https://lzzyapi.com/api.php/provide/vod/from/lzm3u8/',
  description: '电影 / 剧集 · HLS',
);
const cinemaLiangziSourcePack = CinemaSourcePack(
  id: 'cinema-liangzi-hls',
  backupVersion: '3.2.55',
  sources: [cinemaLiangziSource],
);

const _ikunApiHost = 'ikunzyapi.com';
const _ikunApiPath = '/api.php/provide/vod';
const _ikunHlsPath = '$_ikunApiPath/from/ikm3u8/at/json';
const _ikunAliasPaths = {
  _ikunApiPath,
  '$_ikunApiPath/at/json',
  '$_ikunApiPath/from/ikm3u8',
};

const cinemaIKunSource = CinemaSource(
  id: 'maccms-ikun',
  name: 'iKun影视',
  kind: CinemaSourceKind.maccms,
  url: 'https://$_ikunApiHost$_ikunHlsPath',
  description: '电影 / 剧集 / 综艺 · HLS',
);
const cinemaIKunSourcePack = CinemaSourcePack(
  id: 'cinema-ikun-hls',
  backupVersion: '3.2.58',
  sources: [cinemaIKunSource],
);

const cinema030SourcePack = CinemaSourcePack(
  id: 'cinema-sources-0.3.0',
  sources: [
    CinemaSource(
      id: 'maccms-jisu',
      name: '极速影视',
      kind: CinemaSourceKind.maccms,
      url: 'https://jszyapi.com/api.php/provide/vod/',
      description: '第三方目录 · 电影短样本 1920×808，非全片验证',
    ),
    cinemaRuyiSource,
    CinemaSource(
      id: 'maccms-360',
      name: '360影视',
      kind: CinemaSourceKind.maccms,
      url: 'https://360zy.com/api.php/provide/vod',
      description: '第三方备用目录 · 剧集短样本 1920×1080，电影需另行核验',
    ),
  ],
);

const cinema110SourcePack = CinemaSourcePack(
  id: 'cinema-sources-1.10.0',
  backupVersion: '1.10.0',
  removedSourceIds: ['maccms-modu', 'maccms-360'],
  sources: [
    CinemaSource(
      id: 'maccms-feifan',
      name: '非凡影视',
      kind: CinemaSourceKind.maccms,
      url: _feifanHttpsUrl,
      description: '第三方电影 / 剧集目录',
    ),
    CinemaSource(
      id: 'maccms-juliang',
      name: '巨量资源',
      kind: CinemaSourceKind.maccms,
      url: 'https://api.juliang.live/api/provide/vod/',
      description: '第三方电影 / 剧集目录',
    ),
  ],
);

const _feifanHttpsUrl = 'https://ffzy5.tv/api.php/provide/vod';
const cinemaFeifanHttpsPack = CinemaSourcePack(
  id: 'cinema-feifan-https',
  backupVersion: '3.2.57',
  sources: [],
  sourceUrlUpgrades: {
    'maccms-feifan': ('http://ffzy5.tv/api.php/provide/vod', _feifanHttpsUrl),
  },
);

const cinemaZuidSourcePack = CinemaSourcePack(
  id: 'cinema-sources-zuid-2026-11-09',
  backupVersion: '3.1.8',
  sources: [
    CinemaSource(
      id: 'maccms-zuid',
      name: '最大影视',
      kind: CinemaSourceKind.maccms,
      url: 'https://api.zuidapi.com/api.php/provide/vod/',
      description: '第三方电影 / 剧集 / 动漫目录',
    ),
  ],
);

// Withdraw the 3.2.14 preset from existing libraries as well as fresh installs.
// Library records and user source ordering are retained by the normal migration.
const cinemaWithdrawFourkAVSourcePack = CinemaSourcePack(
  id: 'cinema-sources-withdraw-4kav-2026-11-20',
  backupVersion: '3.2.15',
  removedSourceIds: ['maccms-4kav'],
  sources: [],
);

const cinemaMacRuyiSourcePack = CinemaSourcePack(
  id: 'cinema-macos-ruyi-3.2.17',
  backupVersion: '3.2.17',
  sources: [cinemaRuyiSource],
);

final bundledCinemaSourcePacks = List<CinemaSourcePack>.unmodifiable([
  cinema030SourcePack,
  cinema110SourcePack,
  cinemaZuidSourcePack,
  cinemaWithdrawFourkAVSourcePack,
  if (Platform.isMacOS || Platform.isAndroid) cinemaMacRuyiSourcePack,
  if (Platform.isAndroid || Platform.isMacOS || Platform.isWindows)
    cinemaFilmLibraryPack,
  cinemaLiangziSourcePack,
  cinemaFeifanHttpsPack,
  if (Platform.isMacOS || Platform.isAndroid && NakuDevice.isTV)
    cinemaIKunSourcePack,
]);

/// Public third-party catalogues verified on 2026-10-08. Availability and quality
/// are claims of each provider; these are not Netflix or studio endpoints.
final List<CinemaSource> bundledCinemaSources = [
  ...cinema110SourcePack.sources,
  const CinemaSource(
    id: 'maccms-guangsu',
    name: '光速影视',
    kind: CinemaSourceKind.maccms,
    url: 'https://api.guangsuapi.com/api.php/provide/vod/',
    description: '第三方 MacCMS 目录 · 电影 / 剧集 / 动漫',
  ),
  const CinemaSource(
    id: 'maccms-haohua',
    name: '豪华影视',
    kind: CinemaSourceKind.maccms,
    url: 'https://hhzyapi.com/api.php/provide/vod/',
    description: '第三方备用目录 · 短样本 1920×808 宽银幕，非全片验证',
  ),
  const CinemaSource(
    id: 'maccms-wujin',
    name: '无尽影视',
    kind: CinemaSourceKind.maccms,
    url: 'https://api.wujinapi.me/api.php/provide/vod/',
    description: '第三方 MacCMS 目录 · 电影样本发现时间轴异常，请按片核验',
  ),
  ...cinema030SourcePack.sources.where((s) => s.id != 'maccms-360'),
  ...cinemaZuidSourcePack.sources,
  if (Platform.isAndroid || Platform.isMacOS || Platform.isWindows)
    cinemaFilmLibrarySource,
  cinemaLiangziSource,
  if (Platform.isMacOS || Platform.isAndroid && NakuDevice.isTV)
    cinemaIKunSource,
  CinemaSource(
    id: 'kazumi-dm84',
    name: 'DM84',
    kind: CinemaSourceKind.kazumi,
    url: 'https://dmbus.cc/',
    description: 'Kazumi XPath 动漫搜索规则',
    rule:
        jsonDecode(r'''
{
  "api": "5",
  "type": "anime",
  "name": "DM84",
  "version": "1.4",
  "muliSources": true,
  "useWebview": true,
  "useNativePlayer": true,
  "userAgent": "",
  "adBlocker": true,
  "baseURL": "https://dmbus.cc/",
  "searchURL": "https://dmbus.cc/s----------.html?wd=@keyword",
  "searchList": "//div/div[3]/ul/li",
  "searchName": "//div/a[2]",
  "searchResult": "//div/a[2]",
  "chapterRoads": "//div/div[4]/div/ul",
  "chapterResult": "//li/a"
}
''')
            as Map<String, dynamic>,
  ),
  CinemaSource(
    id: 'kazumi-mxdm',
    name: 'MXdm',
    kind: CinemaSourceKind.kazumi,
    url: 'https://www.dcc3.com',
    description: 'Kazumi XPath 动漫搜索规则',
    rule:
        jsonDecode(r'''
{
  "api": "5",
  "type": "anime",
  "name": "MXdm",
  "version": "2.4",
  "muliSources": true,
  "useWebview": true,
  "useNativePlayer": true,
  "usePost": false,
  "useLegacyParser": false,
  "adBlocker": true,
  "userAgent": "",
  "baseURL": "https://www.dcc3.com",
  "searchURL": "https://www.dcc3.com/search/?wd=@keyword",
  "searchList": "//div[contains(@class, 'search')]/ul/li",
  "searchName": "//h3/a",
  "searchResult": "//h3/a",
  "chapterRoads": "//div[@class='playlist']/div[@class='row']/ul",
  "chapterResult": "//li/a"
}
''')
            as Map<String, dynamic>,
  ),
  CinemaSource(
    id: 'kazumi-moonci',
    name: 'moonci',
    kind: CinemaSourceKind.kazumi,
    url: 'https://www.moonci.com/',
    description: 'Kazumi XPath 动漫搜索规则',
    rule:
        jsonDecode(r'''
{
  "api": "8",
  "type": "anime",
  "name": "moonci",
  "version": "1.0",
  "muliSources": true,
  "useWebview": true,
  "useNativePlayer": true,
  "usePost": false,
  "useLegacyParser": false,
  "adBlocker": false,
  "userAgent": "",
  "baseURL": "https://www.moonci.com/",
  "searchURL": "https://www.moonci.com/search/-------------.html?wd=@keyword",
  "searchList": "//ul[contains(@class, 'hl-one-list')]/li[contains(@class, 'hl-list-item')]",
  "searchName": ".//div[contains(@class, 'hl-item-title')]/a",
  "searchResult": ".//div[contains(@class, 'hl-item-title')]/a",
  "chapterRoads": "//div[contains(@class, 'hl-play-source')]//ul[contains(@class, 'hl-plays-list')]",
  "chapterResult": ".//a[contains(@href, '/play/')]",
  "referer": "",
  "searchMode": "xpath",
  "chapterMode": "xpath",
  "antiCrawlerConfig": {
    "enabled": false,
    "captchaType": 1,
    "captchaImage": "",
    "captchaInput": "",
    "captchaButton": "",
    "captchaDetectType": 1,
    "captchaDetectValue": "",
    "captchaScript": ""
  }
}
''')
            as Map<String, dynamic>,
  ),
];

bool _syncJSONEqual(dynamic a, dynamic b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && _syncJSONEqual(a[k], b[k]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        List.generate(
          a.length,
          (i) => i,
        ).every((i) => _syncJSONEqual(a[i], b[i]));
  }
  return a == b;
}
