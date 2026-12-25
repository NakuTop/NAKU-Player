import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';

/// Live Flutter tests have no AppDelegate to supply SystemConfiguration.
Future<void> useLiveSystemProxy() async {
  if (!Platform.isMacOS) return;
  final config = await Process.run('/usr/sbin/scutil', ['--proxy']);
  if (config.exitCode != 0) return;
  final settings = <String, dynamic>{};
  for (final line in config.stdout.toString().split('\n')) {
    final entry = RegExp(
      r'^\s*(HTTPS?(?:Enable|Proxy|Port)) : (.+)$',
    ).firstMatch(line);
    if (entry == null) continue;
    settings[entry[1]!] = int.tryParse(entry[2]!) ?? entry[2]!;
  }
  MacOSSystemProxy.setConfiguration(settings);
  addTearDown(() => MacOSSystemProxy.setConfiguration({}));
}
