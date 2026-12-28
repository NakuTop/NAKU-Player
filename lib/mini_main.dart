import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:kazumi/features/cinema/mini/mini_dashboard.dart';
import 'package:kazumi/features/cinema/mini/mini_quark_settings.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'package:kazumi/services/storage/cinema_disk_cache_files.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // The server has its own cache directory. Reclaim unlocked original-stream
  // sessions left by an interrupted process without delaying NAS sign-in.
  unawaited(_reapStaleSessions());
  unawaited(MacOSSystemProxy.initialize());
  MacOSSystemProxy.startMonitoring();
  runApp(
    MaterialApp(
      title: 'NAKU 影音服务器',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xff63c6dc),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0x0dffffff),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xff74d5ee)),
          ),
        ),
      ),
      home: MiniDashboard(quark: MiniQuarkSettings()),
    ),
  );
}

Future<void> _reapStaleSessions() async {
  try {
    await CinemaDiskCacheFiles.instance.entries();
  } catch (_) {
    // Cache storage may be unavailable while the machine is unlocking.
  }
}
