import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The system's explicit Low Power Mode, not an inferred battery percentage.
/// Losing focus is not a reason to interrupt video or reduce its byte budget.
class MacOSPlaybackPower extends ChangeNotifier {
  MacOSPlaybackPower({MethodChannel? channel, bool? supported})
    : _channel = channel ?? const MethodChannel('naku/playback-power'),
      supported = supported ?? Platform.isMacOS;
  static final instance = MacOSPlaybackPower();
  final MethodChannel _channel;
  final bool supported;
  bool lowPowerMode = false, _disposed = false;
  bool thermalPressure = false;
  int maxRefreshHz = 0;
  bool onBattery = false, metered = false;
  Future<int> reserveSpace() async {
    if (!supported || _disposed) return -1;
    try {
      return await _channel.invokeMethod<int>('reserveSpace') ?? -1;
    } on Exception {
      return -1;
    }
  }

  int _revision = 0;
  Future<void>? _initializing;

  Future<void> initialize() => _initializing ??= _initialize();
  Future<void> _initialize() async {
    if (!supported || _disposed) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        _revision++;
        _apply(call.arguments);
      }
    });
    final revision = _revision;
    try {
      final state = await _channel.invokeMethod<Object?>('state');
      if (revision == _revision) _apply(state);
    } on MissingPluginException {
      // Older hosts retain the ordinary 30-second pause grace.
    } on PlatformException {
      // Optional power information must never block playback.
    }
  }

  void _apply(Object? value) {
    if (_disposed || value is! Map || value['lowPowerMode'] is! bool) return;
    final next = value['lowPowerMode'] as bool;
    final hot = value['thermalPressure'] == true;
    final battery = value['onBattery'] == true;
    final limited = value['metered'] == true;
    final hz = value['maxRefreshHz'];
    final refresh = hz is int && hz >= 24 && hz <= 600 ? hz : 0;
    if (next == lowPowerMode &&
        refresh == maxRefreshHz &&
        hot == thermalPressure &&
        battery == onBattery &&
        limited == metered) {
      return;
    }
    maxRefreshHz = refresh;
    onBattery = battery;
    metered = limited;
    thermalPressure = hot;
    lowPowerMode = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (supported) _channel.setMethodCallHandler(null);
    super.dispose();
  }
}
