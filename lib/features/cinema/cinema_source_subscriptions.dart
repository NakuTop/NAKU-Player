import 'dart:async';
import 'dart:convert';
import 'cinema_models.dart';
import 'cinema_store.dart';
import 'cinema_subscription_document.dart';
export 'cinema_subscription_document.dart';

class CinemaSourceSubscriptions {
  CinemaSourceSubscriptions(this.store, {CinemaSubscriptionReader? reader})
    : reader = reader ?? readCinemaSubscription;
  final CinemaStore store;
  final CinemaSubscriptionReader reader;
  List<Map<String, dynamic>> get subscriptions =>
      jsonMaps(store.extras['subscriptions']);

  // Concurrent automatic and interactive refreshes must not overwrite a newer
  // snapshot. Network IO stays outside the store transaction.
  static final _writes = Expando<Future<void>>();
  Future<T> _exclusive<T>(Future<T> Function() task) {
    final result = (_writes[store] ?? Future<void>.value()).then((_) => task());
    _writes[store] = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<CinemaSourceImport> preview(String input) async {
    final text = input.trim();
    final uri = Uri.tryParse(text);
    if (uri != null &&
        ['http', 'https'].contains(uri.scheme) &&
        uri.userInfo.isEmpty) {
      return readCinemaWarehouse(await reader(uri), root: uri, fetch: reader);
    }
    return readCinemaWarehouse(text, fetch: reader);
  }

  List<CinemaSource> additions(CinemaSourceImport list) {
    final known = store.sources.map((s) => cinemaSourceUrlKey(s.url)).toSet();
    return list.sources
        .where((s) => known.add(cinemaSourceUrlKey(s.url)))
        .toList();
  }

  Future<int> import(CinemaSourceImport list) => _exclusive(() async {
    final items = additions(list);
    if (items.isNotEmpty) await store.addSources(items);
    return items.length;
  });

  Future<int> subscribe(
    String url, {
    String name = '',
    CinemaSourceImport? preloaded,
  }) async {
    final uri = requireHttpUrl(url.trim());
    if (uri.userInfo.isNotEmpty) throw const FormatException('订阅地址不能包含账号密码');
    final parsed = preloaded ?? await preview(uri.toString());
    return _exclusive(
      () => _apply(uri.toString(), name.isEmpty ? uri.host : name, parsed),
    );
  }

  Future<int> _apply(
    String url,
    String name,
    CinemaSourceImport list, {
    bool rollback = false,
  }) async {
    final rows = subscriptions;
    final index = rows.indexWhere((e) => e['url'] == url);
    final old = index < 0 ? <String, dynamic>{} : rows[index];
    final previous = jsonMaps(old['items']);
    final known = {for (final s in store.sources) cinemaSourceUrlKey(s.url): s};
    final incoming = {
      for (final s in list.sources) cinemaSourceUrlKey(s.url): s,
    };
    final origins = <String, List<String>>{};
    for (final part in list.parts.entries) {
      for (final source in part.value) {
        (origins[cinemaSourceUrlKey(source.url)] ??= []).add(part.key);
      }
    }
    final others = rows
        .where((e) => e['url'] != url)
        .expand((e) => jsonMaps(e['items']))
        .map((e) => e['id'])
        .toSet();
    final retired = Map<String, bool>.from(old['retired'] as Map? ?? {});
    final removed = Set<String>.from(old['removed'] as List? ?? []);
    final changes = <CinemaSource>[], snapshot = <Map<String, dynamic>>[];
    final previousByKey = {
      for (final doc in previous) cinemaSourceUrlKey(doc['url'] as String): doc,
    };
    var added = 0;
    for (final entry in incoming.entries) {
      final next = entry.value,
          existing = known[entry.key],
          prior = previousByKey[entry.key];
      final owned = prior?['managed'] == true;
      final isShared = existing != null && others.contains(existing.id);
      final sharedOwner = rows
          .where((s) => s['url'] != url)
          .expand((s) => jsonMaps(s['items']))
          .any((e) => e['id'] == existing?.id && e['managed'] == true);
      // Deleting a source in the library is a local decision, not an invitation to recreate it.
      if (existing == null && prior != null) removed.add(next.id);
      final managed =
          owned ||
          sharedOwner ||
          existing == null ||
          retired.containsKey(existing.id);
      snapshot.add({
        ...next.toJson(),
        'id': existing?.id ?? next.id,
        'managed': managed,
        if (origins.containsKey(entry.key))
          'origins': {
            ...origins[entry.key]!,
            if (prior?['origins'] is List)
              ...(prior!['origins'] as List).whereType<String>().where(
                list.failed.contains,
              ),
          }.toList(),
      });
      if (existing == null) {
        if (removed.contains(next.id) ||
            store.sources.any((s) => s.id == next.id)) {
          continue;
        }
        changes.add(next);
        added++;
      } else if (managed && !isShared) {
        final wasEnabled = retired.remove(existing.id);
        final enabled = next.enabled && (wasEnabled ?? existing.enabled);
        if (!next.enabled) {
          retired[existing.id] = wasEnabled ?? existing.enabled;
        }
        final updated = next.copyWith(
          id: existing.id,
          name: existing.name,
          enabled: enabled,
          description: existing.description,
        );
        if (jsonEncode(updated.toJson()) != jsonEncode(existing.toJson())) {
          changes.add(updated);
        }
      }
    }
    for (final entry in previousByKey.entries) {
      if (incoming.containsKey(entry.key)) continue;
      final doc = entry.value;
      final from = doc['origins'];
      // Healthy siblings can retire a source even while another child is
      // offline. An absent nested branch is ambiguous, so preserve it.
      if (list.failed.isNotEmpty &&
          (from is! List ||
              from.any(
                (url) =>
                    list.failed.contains(url) || !list.parts.containsKey(url),
              ))) {
        snapshot.add(doc);
        continue;
      }
      final existing = known[entry.key];
      if (existing == null ||
          doc['managed'] != true ||
          others.contains(existing.id)) {
        continue;
      }
      retired[existing.id] = existing.enabled;
      if (existing.enabled) changes.add(existing.copyWith(enabled: false));
    }
    final changed = jsonEncode(previous) != jsonEncode(snapshot);
    final row = <String, dynamic>{
      ...old,
      'url': url,
      'name': name,
      'autoRefresh': old['autoRefresh'] ?? true,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'count': snapshot.length,
      'failed': list.failed.length,
      'items': snapshot,
      'retired': retired,
      'removed': removed.toList(),
      if (changed && index >= 0 && !rollback && previous.isNotEmpty)
        'previous': previous,
    };
    if (rollback) row.remove('previous');
    if (index < 0) {
      rows.add(row);
    } else {
      rows[index] = row;
    }
    await store.applySubscriptionChanges(changes, rows);
    return added;
  }

  Future<void> rollback(String url) => _exclusive(() async {
    final row = subscriptions.where((v) => v['url'] == url).firstOrNull;
    final previous = jsonMaps(row?['previous']);
    if (previous.isEmpty) throw const FormatException('暂无可恢复的订阅版本');
    await _apply(
      url,
      row!['name'].toString(),
      CinemaSourceImport(previous.map(CinemaSource.fromJson).toList(), 0),
      rollback: true,
    );
  });

  Future<int> refresh({bool automatic = false}) async {
    var failures = 0;
    for (final sub in subscriptions) {
      final at = DateTime.tryParse('${sub['updatedAt']}');
      if (automatic &&
          (sub['autoRefresh'] == false ||
              at != null && DateTime.now().difference(at).inHours < 24)) {
        continue;
      }
      try {
        final url = sub['url'] as String;
        final parsed = await preview(url);
        await _exclusive(() async {
          if (!subscriptions.any(
            (s) => s['url'] == url && s['updatedAt'] == sub['updatedAt'],
          )) {
            return;
          }
          await _apply(url, sub['name'].toString(), parsed);
        });
        if (parsed.failed.isNotEmpty) failures++;
      } catch (_) {
        failures++;
      }
    }
    return failures;
  }

  Future<void> remove(String url) => _exclusive(
    () => store.setExtra(
      'subscriptions',
      subscriptions.where((s) => s['url'] != url).toList(),
    ),
  );
  String export() => const JsonEncoder.withIndent('  ').convert({
    'version': 1,
    'sources': store.sources
        .where((s) => s.kind == CinemaSourceKind.maccms)
        .map((s) => s.toJson())
        .toList(),
  });
}
