import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_panel.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

class _Lookup extends OriginalLookup {
  int searches = 0, retries = 0;
  bool loading = false;
  OriginalEdition? chosen;
  @override
  void ensureCloudSearch() => searches++;
  @override
  void refreshCloud({bool explicit = false}) {
    if (explicit) {
      retries++;
      notifyListeners();
    }
  }

  @override
  bool get cloudBusy => loading;
  @override
  final List<CloudShare> cloudShares = [];
  @override
  final List<OriginalEdition> cloudFiles = [];
  void add(OriginalEdition file) {
    cloudFiles.add(file);
    notifyListeners();
  }
}

CloudShare _share() => CloudShare(
  '夸克',
  '分享目录的外站标题',
  Uri.https('pan.quark.cn', '/s/test123'),
  'hideCode',
);

OriginalEdition _edition(
  String key, {
  int bytes = 20000000000,
  String measured = '3840×2072',
  bool disc = false,
  bool slow = false,
  String? tag,
  Uri? service,
}) {
  final id = Uri.parse('naku-cloud:$key');
  final source = service ?? CinemaQuarkDrive.service;
  final grant = (url: source, length: bytes, version: key);
  return OriginalEdition.fromOnline(
    '$key.mkv',
    OriginalOnline(
      OriginalTransport.cloud,
      id,
      source: '夸克',
      cloud: CloudMedia(
        id,
        source,
        bytes,
        (_) async => grant,
        verifiedSize: measured,
        bluRay1080: disc,
        directorySize: '3840×2160',
        slowAt: slow ? DateTime.now() : null,
        head: CloudHead.capture(grant, tag, [1, 2, 3]),
      ),
    ),
    size: bytes,
  );
}

Future<void> _open(WidgetTester tester, _Lookup lookup) async {
  addTearDown(lookup.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              lookup.chosen = await showCloudMovies(context, lookup);
            },
            child: const Text('网盘'),
          ),
        ),
      ),
    ),
  );
  expect(lookup.searches, 0);
  await tester.tap(find.text('网盘'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(lookup.searches, 1);
}

void main() {
  testWidgets(
    'one click selects a readable Quark file, never opening a public share',
    (tester) async {
      final selected = _edition('Fjord.2026');
      final lookup = _Lookup()
        ..cloudFiles.addAll([
          _edition('private', service: Uri.https('example.org', '/dav')),
          _edition('excluded-40GB', bytes: 40000000000),
          _edition('excluded-disc', bytes: 111848489424),
          OriginalEdition.fromOnline(
            'unreadable',
            OriginalOnline(
              OriginalTransport.cloud,
              Uri.parse('naku-cloud:empty'),
            ),
          ),
          selected,
        ])
        ..cloudShares.add(
          _share()..files.add(QuarkFile('other.mkv', 100, 3840, 1600)),
        );
      await _open(tester, lookup);
      expect(find.byType(ListTile), findsOneWidget);
      expect(find.textContaining('3840×2072'), findsOneWidget);
      expect(find.textContaining('3840×2160'), findsNothing);
      expect(find.textContaining('hideCode'), findsNothing);
      expect(find.textContaining('分享目录'), findsNothing);
      expect(find.byTooltip('复制提取码'), findsNothing);
      expect(lookup.chosen, isNull);
      await tester.tap(find.byTooltip('重新搜索'));
      await tester.pump();
      expect(lookup.retries, 1);
      await tester.tap(find.text(selected.name));
      await tester.pumpAndSettle();
      expect(lookup.chosen, same(selected));
    },
  );

  testWidgets('UHD stays first and manual Blu-ray keeps the real raster',
    (tester) async {
      final disc = _edition('bd', measured: '1920×800', disc: true, bytes: 5000000000);
      final uhd = _edition('uhd', slow: true);
      final lookup = _Lookup()..cloudFiles.addAll([disc, uhd]);
      await _open(tester, lookup);
      expect(find.descendant(of: find.byType(ListTile).first,
          matching: find.text(uhd.name)), findsOneWidget);
      expect(find.textContaining('蓝光 1920×800'), findsOneWidget);
      expect(find.textContaining('4K · 1920'), findsNothing);
      await tester.tap(find.text(disc.name));
      await tester.pumpAndSettle();
      expect(lookup.chosen, same(disc));
    },
  );

  testWidgets(
    'merges mirrors for display, keeps equal length cuts and prefers lighter tracks',
    (tester) async {
      final quick = _edition('quick', tag: '"a"');
      final lookup = _Lookup()
        ..cloudFiles.addAll([
          _edition('same', tag: '"a"', slow: true),
          _edition('other', tag: '"b"', slow: true),
          _edition('large', bytes: 39000000000),
          _edition('over-limit', bytes: 98000000000),
          quick,
          _edition('notMeasured', bytes: 8000000000, measured: ''),
        ]);
      await _open(tester, lookup);
      expect(lookup.cloudFiles.length, 6);
      expect(find.text('over-limit.mkv'), findsNothing);
      expect(find.text('same.mkv'), findsNothing);
      expect(find.byType(ListTile), findsNWidgets(4));
      expect(
        find.descendant(
          of: find.byType(ListTile).first,
          matching: find.text(quick.name),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('读取较慢'), findsOneWidget);
      expect(find.textContaining('目录 3840×2160'), findsOneWidget);
      expect(find.textContaining('4K ·'), findsNWidgets(3));
      await tester.tap(find.text(quick.name));
      await tester.pumpAndSettle();
      expect(lookup.chosen, same(quick));
      await tester.pump(const Duration(seconds: 21));
    },
  );

  testWidgets('a verified result can be played before discovery finishes', (
    tester,
  ) async {
    final lookup = _Lookup()..loading = true;
    await _open(tester, lookup);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final retry = tester.widget<IconButton>(find.byType(IconButton).first);
    expect(retry.onPressed, isNull);
    final first = _edition('first');
    lookup.add(first);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('正在匹配'), findsNothing);
    await tester.tap(find.text(first.name));
    await tester.pumpAndSettle();
    expect(lookup.chosen, same(first));
    expect(lookup.retries, 0);
  });

  testWidgets(
    'directory-only results distinguish missing login from a failed read',
    (tester) async {
      final lookup = _Lookup()
        ..cloudShares.add(
          _share()..files.add(QuarkFile('only.mkv', 17128077223, 3840, 1600)),
        );
      await _open(tester, lookup);
      expect(find.text('关联夸克'), findsOneWidget);
      expect(find.byIcon(Icons.play_circle_outline_rounded), findsNothing);
      expect(find.textContaining('hideCode'), findsNothing);
      expect(find.textContaining('分享目录'), findsNothing);
      expect(lookup.chosen, isNull);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(lookup.chosen, isNull);
    },
  );

  testWidgets(
    'an oversized match suggests the lowest usable cap without offering playback',
    (tester) async {
      final lookup = _Lookup()
        ..cloudShares.addAll([
          _share()..smallestSkipped = 77000000000,
          _share()..smallestSkipped = 50000000000,
        ]);
      await _open(tester, lookup);
      expect(find.textContaining('调高至 60 GB'), findsOneWidget);
      expect(find.text('调整大小上限'), findsOneWidget);
      expect(find.byIcon(Icons.play_circle_outline_rounded), findsNothing);
    },
  );
  testWidgets('restricted originals have no playback or external action', (
    tester,
  ) async {
    final lookup = _Lookup()
      ..cloudShares.add(
        _share()
          ..files.add(
            QuarkFile('only.mkv', 17128077223, 3840, 1600)..blocked = 23018,
          ),
      );
    await _open(tester, lookup);
    expect(find.textContaining('未开放免转存'), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
    expect(find.text('关联夸克'), findsNothing);
  });

  testWidgets(
    'a lower resolution directory never gets a play button or a 4K badge',
    (tester) async {
      final lookup = _Lookup()
        ..cloudShares.add(
          _share()..lower = QuarkFile('lower.mkv', 8888888888, 1920, 1036),
        );
      await _open(tester, lookup);
      expect(find.textContaining('1920×1036'), findsOneWidget);
      expect(find.byType(ListTile), findsNothing);
      expect(find.textContaining('4K ·'), findsNothing);
    },
  );

  testWidgets(
    'the size limit updates the open picker, persists on save and survives cancel',
    (tester) async {
      final index = CinemaCloudIndex.instance;
      final original = PathProviderPlatform.instance;
      final root = Directory.systemTemp.createTempSync('naku-qa-size-');
      PathProviderPlatform.instance = _Paths(root.path);
      addTearDown(() {
        PathProviderPlatform.instance = original;
        index.configure(const CinemaCloudConfig());
        root.deleteSync(recursive: true);
      });
      index.configure(const CinemaCloudConfig(bundled: true, quark: true));
      final lookup = _Lookup()
        ..cloudFiles.addAll([
          _edition('small', bytes: 12000000000),
          _edition('large', bytes: 48000000000),
          _edition('boundary', bytes: 60000000000),
        ]);
      await _open(tester, lookup);
      expect(find.text('large.mkv'), findsNothing);
      await tester.tap(find.text('小于 40 GB'));
      await tester.pumpAndSettle();
      expect(find.text('原画大小上限'), findsOneWidget);
      expect(find.textContaining('起播和拖动'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('quark-size-limit')));
      await tester.pumpAndSettle();
      expect(find.text('40 GB（默认）'), findsOneWidget);
      await tester.tap(find.text('60 GB'));
      await tester.pumpAndSettle();
      expect(find.textContaining('小于 60 GB 的'), findsOneWidget);
      expect((await index.configuration).quarkLimitGB, 40);
      final save =
          tester
                  .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
                  .onPressed!
              as Future<void> Function();
      final stored = await tester.runAsync(() async {
        await save();
        return CinemaCloudConfig.load();
      });
      await tester.pumpAndSettle();
      expect(stored!.quarkLimitGB, 60);
      expect(stored.quark && stored.bundled, isTrue);
      expect(lookup.retries, 1);
      expect(find.text('小于 60 GB'), findsOneWidget);
      expect(find.text('large.mkv'), findsOneWidget);
      expect(find.text('boundary.mkv'), findsNothing);
      await tester.tap(find.text('小于 60 GB'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quark-size-limit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20 GB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(lookup.retries, 1);
      expect(index.quarkLimitGB, 60);
      expect(find.text('large.mkv'), findsOneWidget);
    },
  );

  test(
    'legacy and invalid limits keep the association and default to 40 GB',
    () async {
      final original = PathProviderPlatform.instance;
      final root = Directory.systemTemp.createTempSync('naku-qa-size-migrate-');
      PathProviderPlatform.instance = _Paths(root.path);
      addTearDown(() {
        PathProviderPlatform.instance = original;
        root.deleteSync(recursive: true);
      });
      final path = File('${root.path}/naku_cloud_services.json');
      for (final extra in [
        '',
        ',"quarkLimitGB":0',
        ',"quarkLimitGB":500',
        ',"quarkLimitGB":"30"',
      ]) {
        await path.writeAsString('{"quark":true,"bundled":true$extra}');
        final config = await CinemaCloudConfig.load();
        expect(config.quark && config.bundled, isTrue);
        expect(config.quarkLimitGB, 40);
      }
    },
  );

  testWidgets('association and automatic lookup share one explicit save', (
    tester,
  ) async {
    final index = CinemaCloudIndex.instance;
    final original = PathProviderPlatform.instance;
    final root = Directory.systemTemp.createTempSync('naku-qa-opt-in-');
    PathProviderPlatform.instance = _Paths(root.path);
    addTearDown(() {
      PathProviderPlatform.instance = original;
      index.configure(const CinemaCloudConfig());
      root.deleteSync(recursive: true);
    });
    index.configure(const CinemaCloudConfig(quark: true));
    final lookup = _Lookup();
    await _open(tester, lookup);
    for (final value in [true, false]) {
      await tester.tap(find.byTooltip('夸克设置'));
      await tester.pumpAndSettle();
      expect(find.text('已关联'), findsOneWidget);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        !value,
      );
      await tester.tap(find.text('打开详情时自动搜索'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        value,
      );
      expect((await index.configuration).bundled, !value);
      final save =
          tester
                  .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
                  .onPressed!
              as Future<void> Function();
      final stored = await tester.runAsync(() async {
        await save();
        return CinemaCloudConfig.load();
      });
      await tester.pumpAndSettle();
      expect(stored!.bundled, value);
      expect(stored.quark, isTrue);
    }
    expect(lookup.retries, 2);
  });

  testWidgets(
    'only Quark association is presented, cancelling preserves old configuration',
    (tester) async {
      final index = CinemaCloudIndex.instance;
      final prior = CinemaCloudConfig(
        quark: true,
        pan: Uri.https('example.com', '/old'),
        openList: Uri.https('example.org', '/list'),
        dav: Uri.https('example.org', '/dav'),
        root: '/private',
        panToken: 'old-token',
      );
      index.configure(prior);
      addTearDown(() => index.configure(const CinemaCloudConfig()));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCloudSettings(context),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('夸克网盘'), findsOneWidget);
      expect(find.text('重新登录'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(find.textContaining('example.'), findsNothing);
      await tester.tap(find.text('断开关联'));
      await tester.pumpAndSettle();
      expect(find.text('登录并关联'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await index.configuration, same(prior));
    },
  );
  testWidgets(
    'saving disconnect leaves previous locations intact and does not persist tokens',
    (tester) async {
      final index = CinemaCloudIndex.instance;
      final root = Directory.systemTemp.createTempSync('naku-qa-settings-');
      final original = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(root.path);
      addTearDown(() {
        PathProviderPlatform.instance = original;
        index.configure(const CinemaCloudConfig());
        root.deleteSync(recursive: true);
      });
      final prior = CinemaCloudConfig(
        bundled: true,
        quark: true,
        pan: Uri.https('example.com', '/old'),
        openList: Uri.https('example.org', '/list'),
        dav: Uri.https('example.org', '/dav'),
        root: '/film',
        panToken: 'old-token',
        openToken: 'hidden',
        davAuth: 'legacy',
      );
      index.configure(prior);
      final lookup = _Lookup();
      await _open(tester, lookup);
      await tester.tap(find.byTooltip('夸克设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('断开关联'));
      await tester.pumpAndSettle();
      final save =
          tester
                  .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
                  .onPressed!
              as Future<void> Function();
      final stored = await tester.runAsync(() async {
        await save();
        return CinemaCloudConfig.load();
      });
      await tester.pumpAndSettle();
      expect(lookup.retries, 1);
      expect(stored!.quark, isFalse);
      expect(stored.bundled, isTrue);
      expect(stored.pan, prior.pan);
      expect(stored.openList, prior.openList);
      expect(stored.dav, prior.dav);
      expect(stored.root, prior.root);
      expect(stored.panToken, isEmpty);
      expect(stored.davAuth, isEmpty);
      expect(stored.openToken, isEmpty);
    },
  );
}
