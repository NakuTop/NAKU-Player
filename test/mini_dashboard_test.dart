import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/mini/mini_dashboard.dart';
import 'package:kazumi/features/cinema/mini/mini_host.dart';

class _Host extends MiniHostController {
  _Host(this.events);
  final List<String> events;
  Future<void>? delay;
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

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MiniDashboard(client: client, host: host),
      ),
    );
    await tester.pumpAndSettle();
  }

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
