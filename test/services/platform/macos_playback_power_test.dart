import 'dart:async';
import 'package:kazumi/features/cinema/cinema_mac_playback.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/platform/macos_playback_power.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('naku/power-test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  Future<void> send(bool value, {bool hot = false, int hz = 0}) async {
    final complete = Completer<void>();
    messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('changed', {
          'lowPowerMode': value,
          'thermalPressure': hot,
          'maxRefreshHz': hz,
        }),
      ),
      (_) => complete.complete(),
    );
    await complete.future;
  }

  testWidgets(
    'rapid seek bursts skip intermediate requests and stop on disposal',
    (tester) async {
      final gate = MacSeekGate();
      final calls = <int>[];
      for (final n in [12, 64, 32, 240]) {
        gate.issue(() => calls.add(n));
      }
      expect(calls, [12]);
      await tester.pump(const Duration(milliseconds: 110));
      expect(calls, [12, 240]);
      gate.issue(() => calls.add(777));
      gate.issue(() => calls.add(888));
      gate.close();
      await tester.pump(const Duration(milliseconds: 110));
      expect(calls, [12, 240, 777]);
    },
  );

  test(
    'initial state and changes track explicit system low power mode',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'lowPowerMode': true},
      );
      final power = MacOSPlaybackPower(channel: channel, supported: true);
      addTearDown(power.dispose);
      await power.initialize();
      expect(power.lowPowerMode, true);
      await send(false);
      expect(power.lowPowerMode, false);
    },
  );
  test(
    'thermal pressure is independent and recovers without polling',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'lowPowerMode': false},
      );
      final power = MacOSPlaybackPower(channel: channel, supported: true);
      addTearDown(power.dispose);
      await power.initialize();
      var count = 0;
      power.addListener(() => count++);
      await send(false, hot: true);
      await send(false, hot: true);
      expect(power.thermalPressure, true);
      expect(power.lowPowerMode, false);
      await send(false);
      expect(power.thermalPressure, false);
      expect(count, 2);
    },
  );
  test(
    'screen changes update the frame budget without repeating equal events',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'lowPowerMode': false, 'maxRefreshHz': 120},
      );
      final power = MacOSPlaybackPower(channel: channel, supported: true);
      addTearDown(power.dispose);
      await power.initialize();
      expect(power.maxRefreshHz, 120);
      var count = 0;
      power.addListener(() => count++);
      await send(false, hz: 60);
      await send(false, hz: 60);
      expect(count, 1);
      expect(power.maxRefreshHz, 60);
      await send(false, hz: -1);
      expect(power.maxRefreshHz, 0);
    },
  );
  test('new event cannot be overwritten by delayed startup state', () async {
    final result = Completer<Map>();
    messenger.setMockMethodCallHandler(channel, (_) => result.future);
    final power = MacOSPlaybackPower(channel: channel, supported: true);
    addTearDown(power.dispose);
    final initializing = power.initialize();
    await send(true);
    result.complete({'lowPowerMode': false});
    await initializing;
    expect(power.lowPowerMode, true);
  });
  test('unavailable host keeps ordinary pause grace usable', () async {
    final power = MacOSPlaybackPower(channel: channel, supported: true);
    addTearDown(power.dispose);
    await power.initialize();
    expect(power.lowPowerMode, false);
  });
}
