import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_phone_remote.dart';
import 'package:kazumi/features/cinema/cinema_remote_session.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_tv_comfort.dart';

class _Phone extends CinemaPhoneRemote {
  _Phone() : super('192.168.1.10', 2000, 'test', 'test', () async => true);
  final sent = <(String, int?, String?)>[];
  bool playing = true;
  @override
  Future<RemoteMap> request(String action, {int? arg, String? media}) async {
    sent.add((action, arg, media));
    if (action == 'pause') playing = false;
    return {
      'title': '一部名字非常长的测试影片 · 第 3 季 · 第 42 集',
      'ready': true,
      'playing': playing,
      'media': 'episode42',
      'position': 30000,
      'duration': 7200000,
      'seekEnd': 90000,
      'prev': true,
      'next': true,
      'audio': ['中文', '英语'],
      'subtitle': ['关闭字幕', '自动匹配'],
      'episode': ['第 41 集', '第 42 集'],
    };
  }
}

class _TV extends CinemaStore {
  final values = <String, dynamic>{};
  @override
  Map<String, dynamic> get extras => values;
  @override
  Future<void> setExtra(String key, Object? value) async {
    values[key] = value;
  }
}

void main() {
  testWidgets(
    'phone sends one clamped seek, supports track sheets and leaves the TV alone in background',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      final phone = _Phone();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CinemaPhoneRemotePanel(remote: phone)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('120:00'), findsOneWidget);
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      expect(phone.sent.where((message) => message.$1 == 'pause').single, (
        'pause',
        null,
        'episode42',
      ));
      await tester.drag(find.byType(Slider), const Offset(140, 0));
      await tester.pumpAndSettle();
      expect(phone.sent.where((e) => e.$1 == 'seek').single, (
        'seek',
        90000,
        'episode42',
      ));
      for (final triplet in [
        ('选集', '第 41 集', 'episode', 0),
        ('音轨', '英语', 'audio', 1),
        ('字幕', '自动匹配', 'subtitle', 1),
      ]) {
        await tester.tap(find.text(triplet.$1));
        await tester.pumpAndSettle();
        await tester.tap(find.text(triplet.$2));
        await tester.pumpAndSettle();
        expect(phone.sent.where((message) => message.$1 == triplet.$3).single, (
          triplet.$3,
          triplet.$4,
          'episode42',
        ));
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final n = phone.sent.length;
      await tester.pump(const Duration(seconds: 12));
      expect(phone.sent.length, n);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(phone.sent.length, n + 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('TV settings receive focus at open and persist D-pad edits', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);
    final store = _TV();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showCinemaTVComfort(c, store),
              child: const Text('遥控器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('遥控器'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(CinemaTVComfort(store.values).confirmToggles, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(CinemaTVComfort(store.values).step, 15);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('播放与遥控器'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
