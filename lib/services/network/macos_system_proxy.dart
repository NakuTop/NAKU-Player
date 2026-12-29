import 'dart:io';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

/// Read-only snapshot of the user's macOS HTTP proxies. TLS validation stays on.
/// Refresh on launch/resume; no shell environment or fixed local port is needed.
abstract final class MacOSSystemProxy {
  static const _channel = MethodChannel('yingchuan/network');
  static Map<String, dynamic> _settings = {};

  static final changes = ValueNotifier<int>(0);
  static int get revision => changes.value;
  // Opaque, process-local scheduling hint only. Never a key for HTTP bodies,
  // origin credentials or media measurements. Returning to the same network
  // can reuse its scheduling order even after a VPN toggle.
  static int? _profile;
  static int? get profile => _profile;
  static Timer? _monitor, _debounce;
  static bool _reading = false, _dirty = false;
  static int _generation = 0;
  static bool _active = false;
  static void startMonitoring() {
    if (!Platform.isMacOS || _active) return;
    _active = true;
    final generation = ++_generation;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'changed' || !_active) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 220), initialize);
    });
    unawaited(_subscribe(generation));
  }

  static Future<void> _subscribe(int generation) async {
    bool supported = false;
    try {
      supported =
          await _channel
              .invokeMethod<Object?>('eventsAvailable')
              .timeout(const Duration(seconds: 3)) ==
          true;
    } on Exception {
      // Older hosts fall back to sparse samples.
    }
    if (generation != _generation || !_active) return;
    if (!supported) {
      _monitor = Timer.periodic(
        const Duration(seconds: 30),
        (_) => unawaited(initialize()),
      );
    }
    // Covers a network change between application start and subscription.
    await initialize();
  }

  static void stopMonitoring() {
    if (!_active) return;
    _active = false;
    _generation++;
    _channel.setMethodCallHandler(null);
    _monitor?.cancel();
    _debounce?.cancel();
    _monitor = _debounce = null;
  }

  static Future<void> initialize() async {
    if (!Platform.isMacOS) return;
    if (_reading) {
      _dirty = true;
      return;
    }
    _reading = true;
    try {
      final value = await _channel
          .invokeMapMethod<String, dynamic>('systemProxy')
          .timeout(const Duration(seconds: 3));
      setConfiguration(value ?? {});
    } on MissingPluginException {
      // Unit-test runners do not own the application's native channel.
    } on PlatformException {
      // Keep the last valid configuration on a transient bridge error.
    } on TimeoutException {
      // A missed sample is not proof that the system removed its proxy.
    } finally {
      _reading = false;
      if (_dirty) {
        _dirty = false;
        unawaited(initialize());
      }
    }
  }

  static void setConfiguration(Map<String, dynamic> value) {
    if (mapEquals(_settings, value) || _sameConfiguration(_settings, value)) {
      return;
    }
    _settings = Map.of(value);
    _profile = value['NAKUNetworkSignature'] == null
        ? null
        : Object.hashAllUnordered(
            value.entries.map(
              (entry) => Object.hash(
                entry.key,
                entry.value is List
                    ? Object.hashAll(entry.value as List)
                    : entry.value,
              ),
            ),
          );
    changes.value++;
  }

  static bool _sameConfiguration(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    if (a.length != b.length) return false;
    return a.keys.every(
      (key) => a[key] is List && b[key] is List
          ? listEquals(a[key] as List, b[key] as List)
          : a[key] == b[key],
    );
  }

  static bool _enabled(Object? value) => value == 1 || value == true;

  static bool get hasHTTPProxy =>
      _endpointForScheme('https') != null || _endpointForScheme('http') != null;

  static Uri? proxyFor(Uri url) {
    if (!['http', 'https'].contains(url.scheme) || _bypasses(url.host)) {
      return null;
    }
    return _endpointForScheme(url.scheme);
  }

  static Uri? _endpointForScheme(String scheme) {
    final prefix = scheme == 'https' ? 'HTTPS' : 'HTTP';
    if (!_enabled(_settings['${prefix}Enable'])) return null;
    final host = _settings['${prefix}Proxy']?.toString() ?? '';
    final port = int.tryParse(_settings['${prefix}Port']?.toString() ?? '');
    if (host.isEmpty ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        RegExp(r'[\s/@]').hasMatch(host)) {
      return null;
    }
    return Uri(scheme: 'http', host: host, port: port);
  }

  static String findProxy(Uri url) {
    final proxy = proxyFor(url);
    return proxy == null ? 'DIRECT' : 'PROXY ${proxy.authority}';
  }

  static String get description {
    if (hasHTTPProxy) {
      return '跟随 macOS 系统代理 · 保留证书校验';
    }
    if (_enabled(_settings['ProxyAutoConfigEnable'])) {
      return '系统使用 PAC；本版请在系统中配置 HTTP/HTTPS 代理';
    }
    return '直接连接 · 跟随 macOS 系统 HTTP/HTTPS 代理设置';
  }

  static bool _bypasses(String hostname) {
    final host = hostname.toLowerCase();
    if (host == 'localhost' || host == '::1' || host.startsWith('127.')) {
      return true;
    }
    if (_enabled(_settings['ExcludeSimpleHostnames']) && !host.contains('.')) {
      return true;
    }
    final exceptions = _settings['ExceptionsList'];
    if (exceptions is! List) return false;
    for (final value in exceptions) {
      final pattern = value.toString().toLowerCase();
      if (pattern == '<local>' && !host.contains('.')) return true;
      if (pattern.contains('/')) {
        final parts = pattern.split('/');
        final address = InternetAddress.tryParse(host);
        final network = InternetAddress.tryParse(parts.first);
        final bits = parts.length == 2 ? int.tryParse(parts.last) : null;
        if (address == null ||
            network == null ||
            bits == null ||
            address.rawAddress.length != network.rawAddress.length ||
            bits < 0 ||
            bits > address.rawAddress.length * 8) {
          continue;
        }
        var matches = true;
        for (var i = 0; i < address.rawAddress.length; i++) {
          final remaining = (bits - i * 8).clamp(0, 8);
          final mask = remaining == 0 ? 0 : (255 << (8 - remaining)) & 255;
          if ((address.rawAddress[i] & mask) !=
              (network.rawAddress[i] & mask)) {
            matches = false;
            break;
          }
        }
        if (matches) return true;
      } else if (RegExp(
        '^${RegExp.escape(pattern).replaceAll(r'\*', '.*')}\$',
      ).hasMatch(host)) {
        return true;
      }
    }
    return false;
  }
}
