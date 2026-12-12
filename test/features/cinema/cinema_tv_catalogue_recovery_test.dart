import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/services/platform/naku_device.dart';

const source = CinemaSource(
  id: 'a',
  name: '测试',
  kind: CinemaSourceKind.maccms,
  url: 'https://source.invalid/api',
);
const movie = CinemaTitle(
  id: '11',
  sourceId: 'a',
  title: '作品',
  year: '2026',
  category: '电影',
);

void main() {
  late Directory directory;
  late File file;
  late CinemaStore store;
  late bool wasTV;
  setUp(() async {
    wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    directory = await Directory.systemTemp.createTemp('catalogue-restore-');
    file = File('${directory.path}/library-v1.json');
    store = CinemaStore(file: file, defaults: [source]);
  });
  tearDown(() async {
    NakuDevice.isTV = wasTV;
    store.dispose();
    await directory.delete(recursive: true);
  });
  Map<String, dynamic> snapshot(List<CinemaSource> sources) => {
    'version': 1,
    'sources': sources.map((s) => s.toJson()).toList(),
    'favorites': [movie.toJson()],
    'history': [],
    'futureField': true,
  };
  test(
    'a duplicated TV snapshot is backed up and identical records collapse',
    () async {
      final raw = jsonEncode(snapshot([source, source]));
      await file.writeAsString(raw);
      await store.load();
      expect(store.enabledSources.single.id, source.id);
      expect(store.favorites.single.title, movie.title);
      final saved = jsonDecode(await file.readAsString());
      expect(saved['sources'], hasLength(1));
      expect(saved['futureField'], isTrue);
      final bak = directory.listSync().whereType<File>().firstWhere(
        (f) => f.path.endsWith('.bak'),
      );
      expect(await bak.readAsString(), raw);
    },
  );
  test(
    'a conflicting backup remains intact, playback can still find built-ins',
    () async {
      final raw = jsonEncode(
        snapshot([source, source.copyWith(url: 'https://other.invalid')]),
      );
      await file.writeAsString(raw);
      await expectLater(store.load(), throwsFormatException);
      expect(store.loaded, isFalse);
      expect(store.enabledSources.single.id, source.id);
      expect(store.sourceById('a'), source);
      expect(await file.readAsString(), raw);
      expect(
        () => CinemaStore.validateBackup(jsonDecode(raw)),
        throwsFormatException,
      );
    },
  );
  test('a person who disabled a source keeps that choice', () async {
    await file.writeAsString(
      jsonEncode(snapshot([source.copyWith(enabled: false)])),
    );
    await store.load();
    expect(store.enabledSources, isEmpty);
  });
  test(
    'an empty provider list can play without overwriting the saved library',
    () async {
      final raw = jsonEncode(snapshot([]));
      await file.writeAsString(raw);
      await store.load();
      expect(store.enabledSources.single, source);
      expect(store.favorites.single.id, '11');
      expect(await file.readAsString(), raw);
    },
  );
  test(
    'parallel account sync and loading do not publish empty or duplicate sources',
    () async {
      await store.load();
      final observed = <int>[];
      store.addListener(() => observed.add(store.sources.length));
      final item = 'cf:${movie.key}';
      await Future.wait([
        store.applyAccountSync({}, {item: movie.toJson()}),
        store.applyAccountSync({}, {item: movie.toJson()}),
        for (var i = 0; i < 25; i++)
          Future<void>.delayed(Duration(milliseconds: i), () async {
            await store.load();
            expect(store.sources.single.id, source.id);
          }),
      ]);
      expect(observed, isNotEmpty);
      expect(observed, everyElement(1));
      expect(store.favorites.single.key, movie.key);
      CinemaStore.validateBackup(jsonDecode(await file.readAsString()));
    },
  );
}
