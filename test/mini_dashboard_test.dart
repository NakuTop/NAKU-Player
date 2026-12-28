import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/mini/mini_dashboard.dart';
import 'package:kazumi/features/cinema/mini/mini_host.dart';
import 'package:kazumi/features/cinema/mini/mini_quark_settings.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';

class _Worker extends CinemaPanSearch {
  const _Worker();
  @override
  bool get available => true;
}

class _Settings extends MiniQuarkSettings {
  _Settings({required super.verify, this.saved = false});
  final bool saved;
  @override
  bool get available => true;

  @override
  Future<bool> prepareLogin(String namespace) async => true;
  @override
  Future<void> activate(String namespace) async {
    linked = saved;
  }

  @override
  void suspend() {
    linked = false;
  }

  @override
  Future<bool> update(String namespace, {bool? enabled, int? limitGB}) async {
    linked = enabled ?? linked;
    limit = limitGB ?? limit;
    return true;
  }
}

class _Host extends MiniHostController {
  _Host(this.events);
  final List<String> events;
  Future<void>? delay;
  @override
  void refreshCloudAccess({bool revoke = true}) {
    events.add('cloud-refresh-$revoke');
  }

  String? active;
  @override
  bool get running => active != null;
  @override
  int televisionCount = 0;
  @override
  int streamCount = 0;
  @override
  String? playingTitle;
  void onStream(String title) {
    playingTitle = title;
    televisionCount = streamCount = 1;
    notifyListeners();
  }

  @override
  Future<void> start(String namespace) async {
    events.add('start');
    await delay;
    active = namespace;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    if (active == null) return;
    events.add('stop');
    active = null;
    televisionCount = streamCount = 0;
    playingTitle = null;
    notifyListeners();
  }
}

void main() {
  const channel = MethodChannel('naku/download-power');
  const address = 'https://nas.example';
  final account = {
    'namespace': 'a' * 64,
    'username': 'demo',
    'name': 'Living Room',
    'address': address,
  };
  late List<String> events;
  late _Host host;
  late Map<String, dynamic> session, saved;
  late CinemaNASClient client;
  late bool unavailable;

  setUp(() {
    host = _Host(events = []);
    session = {};
    saved = {};
    unavailable = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'setActive');
          events.add('power-${call.arguments}');
          return null;
        });
    client = CinemaNASClient(
      invoke: (method, args) async {
        if (method != 'currentSession') events.add(method);
        switch (method) {
          case 'currentSession':
            return session;
          case 'savedLogin':
            return saved;
          case 'restore':
            if (unavailable) {
              throw PlatformException(code: 'nas', message: '暂时无法连接');
            }
            return session = account;
          case 'login':
            expect(args, {
              'address': address,
              'username': 'demo',
              'password': 'test-only',
              'remember': true,
            });
            return session = account;
          case 'qrCreate':
            expect(args!['address'], address);
            return {'url': 'https://nas.example/test-qr'};
          case 'qrPoll':
            expect(args!['remember'], true);
            session = account;
            return {...account, 'state': 'authorized'};
          case 'qrCancel':
            return null;
          case 'forget':
            expect(host.running, isFalse);
            saved = {};
            session = {};
            return null;
          default:
            fail('The server should not request $method');
        }
      },
    );
  });

  Future<void> mount(WidgetTester tester, {MiniQuarkSettings? cloud}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MiniDashboard(client: client, host: host, quark: cloud),
      ),
    );
    await tester.pumpAndSettle();
  }

  test(
    'Quark account changes require a fresh provider login even if cancelled',
    () async {
      final temp = await Directory.systemTemp.createTemp('mini-quark-owner-');
      addTearDown(() => temp.delete(recursive: true));
      final path = File('${temp.path}/prefs.json');
      final index = CinemaCloudIndex.quark(null, const _Worker());
      int resets = 0;
      final settings = MiniQuarkSettings(
        index: index,
        file: () async => path,
        resetLogin: () async {
          resets++;
        },
      );
      final a = 'a' * 64, b = 'b' * 64;
      await settings.activate(a);
      await settings.update(a, enabled: true);
      await settings.activate(a);
      expect(settings.linked, isTrue);
      expect(await settings.prepareLogin(a), isTrue);
      expect(resets, 0);
      await settings.activate(b);
      expect(settings.linked, isFalse);
      expect(await settings.prepareLogin(a), isFalse);
      expect(await settings.prepareLogin(b), isTrue);
      expect(resets, 1);
      await settings.activate(a);
      expect(settings.linked, isFalse);
      expect((await index.configuration).quark, isFalse);
      expect(MiniQuarkSettings.ownsDomain('quark.cn'), isTrue);
      expect(MiniQuarkSettings.ownsDomain('pan.quark.cn'), isTrue);
      expect(MiniQuarkSettings.ownsDomain('quark.cn.example'), isFalse);
      expect(MiniQuarkSettings.ownsDomain('notquark.cn'), isFalse);
      expect(MiniQuarkSettings.ownsDomain(null), isFalse);
    },
  );
  test(
    'Mini persists only consent and file limit for the same NAS account',
    () async {
      final temp = await Directory.systemTemp.createTemp('mini-quark-test-');
      addTearDown(() => temp.delete(recursive: true));
      final path = File('${temp.path}/prefs.json');
      final index = CinemaCloudIndex.quark(null, const _Worker());
      MiniQuarkSettings open() =>
          MiniQuarkSettings(index: index, file: () async => path);
      final initial = open();
      final owner = 'a' * 64;
      await initial.activate(owner);
      expect(initial.limit, 40);
      expect(initial.linked, isFalse);
      expect((await index.configuration).bundled, isTrue);
      expect(await initial.update(owner, enabled: true), isTrue);
      final revision = index.revision;
      expect(await initial.update(owner, limitGB: 60), isTrue);
      expect(index.revision, greaterThan(revision));
      expect((await index.configuration).quarkLimitGB, 60);
      expect(await initial.update(owner, limitGB: 600), isFalse);
      expect(jsonDecode(await path.readAsString()), {
        'owner': owner,
        'linked': true,
        'limit': 60,
      });
      final restored = open();
      await restored.activate(owner);
      expect(restored.linked, isTrue);
      expect(restored.limit, 60);
      expect((await index.configuration).quark, isTrue);
      restored.suspend();
      expect((await index.configuration).quark, isFalse);
      expect(await restored.update(owner, enabled: true), isFalse);
      await restored.activate('b' * 64);
      expect(restored.linked, isFalse);
      expect(restored.limit, 40);
      expect(await restored.update(owner, enabled: true), isFalse);
      await path.writeAsString('{');
      await restored.activate(owner);
      expect(restored.linked, isFalse);
      expect(restored.limit, 40);
    },
  );

  testWidgets(
    'Mini requires a verified Quark login, updates the limit and revokes on disconnect',
    (tester) async {
      session = account;
      bool verified = false;
      final cloud = _Settings(verify: () async => verified);
      await mount(tester, cloud: cloud);
      await tester.tap(find.text('登录夸克'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成登录'));
      await tester.pumpAndSettle();
      expect(cloud.linked, isFalse);
      expect(find.textContaining('未确认登录'), findsOneWidget);
      verified = true;
      await tester.tap(find.text('完成登录'));
      await tester.pumpAndSettle();
      expect(cloud.linked, isTrue);
      expect(find.text('已登录'), findsOneWidget);
      expect(find.text('40 GB'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mini-quark-limit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('60 GB'));
      await tester.pumpAndSettle();
      expect(cloud.limit, 60);
      await tester.tap(find.text('断开'));
      await tester.pumpAndSettle();
      expect(cloud.linked, isFalse);
      expect(host.running, isTrue);
      expect(events, [
        'start',
        'power-true',
        'cloud-refresh-true',
        'cloud-refresh-false',
        'cloud-refresh-true',
      ]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Quark verification never blocks TV pairing or retains a lost NAS session',
    (tester) async {
      session = account;
      final status = Completer<bool>();
      final cloud = _Settings(verify: () => status.future, saved: true);
      await tester.binding.setSurfaceSize(const Size(420, 430));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await mount(tester, cloud: cloud);
      expect(host.running, isTrue);
      expect(find.text('验证中…'), findsOneWidget);
      status.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('待确认'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('重新登录'));
      await tester.pumpAndSettle();
      session = {};
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(host.running, isFalse);
      expect(cloud.linked, isFalse);
      expect(find.text('完成登录'), findsNothing);
      expect(find.text('登录'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('NAS password login, TV stream, pause, resume and logout', (
    tester,
  ) async {
    await mount(tester);
    expect(host.running, isFalse);
    await tester.enterText(find.byType(TextField).at(0), address);
    await tester.enterText(find.byType(TextField).at(1), 'demo');
    await tester.enterText(find.byType(TextField).at(2), 'test-only');
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(host.active, account['namespace']);
    expect(find.text('demo · Living Room'), findsOneWidget);
    host.onStream('片名' * 20);
    await tester.pumpAndSettle();
    expect(find.text('1 台'), findsOneWidget);
    expect(find.text('片名' * 20), findsOneWidget);
    await tester.tap(find.text('暂停服务'));
    await tester.pumpAndSettle();
    expect(host.running, isFalse);
    await tester.tap(find.text('恢复服务'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出 NAS 账号'));
    await tester.pumpAndSettle();
    expect(events, [
      'savedLogin',
      'login',
      'start',
      'power-true',
      'stop',
      'power-false',
      'start',
      'power-true',
      'stop',
      'power-false',
      'forget',
    ]);
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('QR login only starts the server after authorization', (
    tester,
  ) async {
    await mount(tester);
    await tester.enterText(find.byType(TextField).first, address);
    await tester.tap(find.text('扫码登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(events, ['savedLogin', 'qrCreate']);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(events, containsAllInOrder(['qrPoll', 'start', 'power-true']));
    expect(host.active, account['namespace']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed Keychain restore can retry without another password', (
    tester,
  ) async {
    unavailable = true;
    saved = {'address': address, 'username': 'demo'};
    await mount(tester);
    expect(events, ['savedLogin', 'restore']);
    expect(find.text('暂时无法连接'), findsOneWidget);
    unavailable = false;
    await tester.tap(find.text('重新连接'));
    await tester.pumpAndSettle();
    expect(host.active, account['namespace']);
    expect(events, isNot(contains('login')));
    await tester.pumpWidget(const SizedBox());
    expect(events, contains('power-false'));
  });

  testWidgets('an account change immediately invalidates the previous host', (
    tester,
  ) async {
    session = account;
    await mount(tester);
    expect(events, ['start', 'power-true']);
    session = {...account, 'namespace': 'b' * 64};
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(events, ['start', 'power-true', 'stop', 'power-false']);
    expect(host.running, isFalse);
    expect(find.text('登录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'closing the window retains the session and quitting releases power',
    (tester) async {
      session = account;
      await tester.binding.setSurfaceSize(const Size(420, 430));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await mount(tester);
      host.onStream('A particularly long title' * 12);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 30));
      expect(host.active, account['namespace']);
      expect(events, ['start', 'power-true']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
      expect(events, ['start', 'power-true', 'stop', 'power-false']);
      expect(session, account);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a cancelled QR dialog does not sign in or start playback', (
    tester,
  ) async {
    await mount(tester);
    await tester.enterText(find.byType(TextField).first, address);
    await tester.tap(find.text('扫码登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(events, ['savedLogin', 'qrCreate', 'qrCancel']);
    expect(host.running, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no service survives logout during startup', (tester) async {
    session = account;
    final barrier = Completer<void>();
    host.delay = barrier.future;
    await tester.pumpWidget(
      MaterialApp(
        home: MiniDashboard(client: client, host: host),
      ),
    );
    await tester.pump();
    expect(events, ['start']);
    session = {};
    barrier.complete();
    await tester.pumpAndSettle();
    expect(host.running, isFalse);
    expect(find.text('登录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
