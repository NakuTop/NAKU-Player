import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_source_subscriptions.dart';

void main() {
  if (const bool.fromEnvironment('NAKU_CHECK_PUBLIC_TVBOX')) {
    test(
      'pinned public TVBox root uses verified TLS and expands seven children',
      () async {
        final uri = Uri.parse(
          'https://raw.githubusercontent.com/youhunwl/TVBox/e1d7c2e2597aaf7027f83b2e7ee4f7dd56bfe28d/all.json',
        );
        final input = await readCinemaSubscription(uri);
        final doc = await readCinemaWarehouse(
          input,
          root: uri,
          fetch: (child) {
            expect(child.host, 'gh-proxy.com');
            return readCinemaSubscription(
              uri.resolve(Uri.encodeComponent(child.pathSegments.last)),
            );
          },
        );
        expect(doc.failed, isEmpty);
        expect(doc.parts.length, 7);
        expect(doc.sources.length, 9);
        expect(doc.skipped, 590);
      },
      timeout: const Timeout(Duration(seconds: 55)),
    );
  }
  test(
    'a plugin-only child contributes individual reasons, no executable sources',
    () async {
      final parsed = await readCinemaWarehouse(
        '{"urls":["https://one.example/list","https://two.example/list"]}',
        fetch: (uri) async => uri.host == 'one.example'
            ? '{"sites":[{"api":"csp_a","type":3},{"api":"csp_b","type":"3"}]}'
            : '{"sites":[{"api":"https://two.example/api.php/provide/vod","name":"two"}]}',
      );
      expect(parsed.sources.single.name, 'two');
      expect(parsed.reasons['需插件'], 2);
      expect(parsed.skipped, 2);
      expect(parsed.failed, isEmpty);
    },
  );
  const root = 'https://main.example/sub';
  const url = 'https://a.example/api.php/provide/vod';
  String doc(List<String> hosts) => jsonEncode({
    'sites': [
      for (final h in hosts)
        {'name': h, 'api': 'https://$h.example/api.php/provide/vod', 'type': 1},
    ],
  });
  test(
    'partial warehouse refresh preserves offline children and only retires verified removals',
    () async {
      final dir = await Directory.systemTemp.createTemp('naku-multi');
      addTearDown(() => dir.delete(recursive: true));
      final store = CinemaStore(file: File('${dir.path}/state'), defaults: []);
      await store.load();
      addTearDown(store.dispose);
      var offline = false;
      final manager = CinemaSourceSubscriptions(
        store,
        reader: (loc) async {
          if (loc.path == '/sub') return '{"urls":["one","two"]}';
          if (loc.path == '/one') return doc(offline ? ['b'] : ['a', 'b']);
          if (offline) throw const FormatException();
          return doc(['c']);
        },
      );
      await manager.subscribe(root);
      offline = true;
      expect(await manager.refresh(), 1);
      expect(
        store.enabledSources.map((s) => s.name),
        unorderedEquals(['b', 'c']),
      );
      await manager.rollback(root);
      expect(
        store.enabledSources.map((s) => s.name),
        unorderedEquals(['a', 'b', 'c']),
      );
    },
  );
  test(
    'a short-lived poster must not expire the longer detail subscriber',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final started = Completer<void>();
      var hits = 0;
      addTearDown(() => server.close(force: true));
      server.listen((r) async {
        hits++;
        if (!started.isCompleted) started.complete();
        await Future<void>.delayed(const Duration(milliseconds: 260));
        r.response.statusCode = 403;
        await r.response.close();
      });
      final probe = CinemaMediaProbe();
      addTearDown(probe.closeWhenIdle);
      final address = 'http://127.0.0.1:${server.port}/movie';
      final first = probe.measure(
        address,
        {},
        timeout: const Duration(milliseconds: 150),
      );
      await started.future;
      final second = probe.measure(
        address,
        {},
        timeout: const Duration(seconds: 2),
      );
      expect((await first).reason, contains('取消'));
      expect((await second).reason, isNot(contains('取消')));
      expect(hits, 1);
    },
  );
  test(
    'JSONC, string types, slash and query aliases, filter preservation and credentials',
    () {
      final r = parseCinemaSourceImport('''{
 // a comment
 "sites":[{"name":"one//two","type":"1","api":"$url","header":{"Cookie":"secret","User-Agent":"test"}},
 {"api":"$url/?wd=a"},{"api":"$url?from=a","changeable":0},{"api":"$url?from=b","quickSearch":"0"},
 {"api":"$url/at/xml","type":0},{"api":"$url/other","searchable":"0"},{"api":"csp_one","type":3},
 {"api":"http://127.0.0.1/api/test"},],}''');
      expect(r.sources.length, 4);
      expect(r.skipped, 4);
      expect(r.sources.last.searchable, false);
      expect(r.sources.first.name, 'one//two');
      expect(r.sources.first.headers, {'User-Agent': 'test'});
      expect(r.sources[1].changeable, false);
      expect(r.sources[2].quickSearch, false);
    },
  );
  test(
    'cyclic warehouses with partial failure preserve working entries',
    () async {
      var calls = 0;
      final parsed = await readCinemaWarehouse(
        '{"urls":[{"url":"a"},"b","b","bad"]}',
        root: Uri.parse(root),
        fetch: (uri) async {
          calls++;
          if (uri.path == '/bad') throw const FormatException();
          if (uri.path == '/b') return '{"urls":["sub","a","c"]}';
          return doc(uri.path == '/a' ? ['a', 'b'] : ['a', 'c']);
        },
      );
      expect(calls, 4);
      expect(parsed.sources.length, 3);
      expect(parsed.failed.length, 1);
    },
  );
  test(
    'refresh is isolated, disabled stays off, retire and rollback keep stable IDs',
    () async {
      final temp = await Directory.systemTemp.createTemp('naku-sub');
      addTearDown(() => temp.delete(recursive: true));
      final store = CinemaStore(
        file: File('${temp.path}/lib.json'),
        defaults: [],
      );
      await store.load();
      addTearDown(store.dispose);
      final manager = CinemaSourceSubscriptions(
        store,
        reader: (uri) async {
          if (uri.path == '/bad') throw const FormatException();
          return doc(['a', 'c']);
        },
      );
      await manager.subscribe(
        'https://example.org/bad',
        preloaded: parseCinemaSourceImport(doc(['d'])),
      );
      await manager.subscribe(
        root,
        preloaded: parseCinemaSourceImport(doc(['a', 'b'])),
      );
      final id = store.sources.last.id;
      final a = store.sources.firstWhere((s) => s.name == 'a');
      await store.saveSource(a.copyWith(enabled: false, name: 'my source'));
      expect(await manager.refresh(), 1);
      expect(store.sourceById(id)?.enabled, false);
      await manager.rollback(root);
      expect(store.sourceById(id)?.enabled, true);
      expect(store.sourceById(a.id)?.enabled, false);
      expect(store.sourceById(a.id)?.name, 'my source');
      expect(store.enabledSources.map((s) => s.name), ['d', 'b']);
    },
  );
  test(
    'two pages share an in-flight read, cancelling the first leaves the second alive',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var hits = 0;
      final first = Completer<void>(), finish = Completer<void>();
      server.listen((req) async {
        hits++;
        if (!first.isCompleted) first.complete();
        await finish.future;
        req.response.statusCode = 403;
        await req.response.close();
      });
      final cache = CinemaMediaProbeCache();
      final a = CinemaMediaProbe(cache: cache),
          b = CinemaMediaProbe(cache: cache);
      addTearDown(b.closeWhenIdle);
      final token = CancelToken();
      final link = 'http://127.0.0.1:${server.port}/test.mp4';
      final r1 = a.measure(link, {}, cancel: token);
      await first.future.timeout(const Duration(seconds: 3));
      final r2 = b.measure(link, {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();
      a.closeWhenIdle();
      expect((await r1).reason, contains('取消'));
      finish.complete();
      expect((await r2).reason, isNot(contains('取消')));
      expect(hits, 1);
    },
  );
}
