import 'dart:convert';
import 'dart:io';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import '../cinema_cloud_index.dart';
import '../cinema_cloud_quark.dart';

/// The server has a separate sandbox. Sharing access is an explicit opt-in
/// bound to one NAS identity. Keep WebKit grants out of preferences and NAS.
class MiniQuarkSettings {
  MiniQuarkSettings({
    CinemaCloudIndex? index,
    this.file = _file,
    this.verify = CinemaQuarkDrive.signedIn,
    this.resetLogin = _resetLogin,
  }) : _index = index ?? CinemaCloudIndex.instance;

  final CinemaCloudIndex _index;
  final Future<File> Function() file;
  final Future<bool> Function() verify;
  final Future<void> Function() resetLogin;

  static bool ownsDomain(String? name) {
    final host = name?.toLowerCase();
    return host == 'quark.cn' || host?.endsWith('.quark.cn') == true;
  }

  // Only for explicit new links. WKWebsiteDataStore is local to this sandbox;
  // remove cookies only, without importing cookie values into Dart.
  static Future<void> _resetLogin() async {
    final store = PlatformWebStorageManager(
      const PlatformWebStorageManagerCreationParams(),
    );
    final types = {WebsiteDataType.WKWebsiteDataTypeCookies};
    final entries = await store.fetchDataRecords(dataTypes: types);
    final records = entries
        .where((row) => ownsDomain(row.displayName))
        .toList();
    if (records.isEmpty) return;
    await store.removeDataFor(dataTypes: types, dataRecords: records);
    final current = await store.fetchDataRecords(dataTypes: types);
    if (current.any((row) => ownsDomain(row.displayName))) {
      throw StateError('请关闭夸克登录页后重试');
    }
  }

  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/mini_quark.json');

  late final available = _index.worker.available;
  bool linked = false;
  int limit = CinemaQuarkDrive.defaultLimitGB;
  String _owner = '';
  int _epoch = 0;

  void _apply(bool enable, int gb) {
    linked = enable && available;
    limit = CinemaQuarkDrive.limitsGB.contains(gb)
        ? gb
        : CinemaQuarkDrive.defaultLimitGB;
    _index.configure(
      CinemaCloudConfig(bundled: true, quark: linked, quarkLimitGB: limit),
    );
  }

  Future<void> activate(String namespace) async {
    final generation = ++_epoch;
    _owner = namespace;
    Map? saved;
    try {
      final target = await file();
      if (await target.exists() && await target.length() <= 1024) {
        final data = jsonDecode(await target.readAsString());
        if (data is Map && data['owner'] == namespace) saved = data;
      }
    } catch (_) {
      // A damaged profile must not prevent normal TV pairing or playback.
    }
    if (_epoch != generation) return;
    _apply(
      saved?['linked'] == true,
      saved?['limit'] is int
          ? saved!['limit']
          : CinemaQuarkDrive.defaultLimitGB,
    );
  }

  void suspend() {
    _epoch++;
    _owner = '';
    _apply(false, CinemaQuarkDrive.defaultLimitGB);
  }

  Future<bool> prepareLogin(String namespace) async {
    if (_owner != namespace || _owner.isEmpty || !available) return false;
    // A verified owner's renewal can retain its provider session. Never allow
    // a cancelled login from a different owner to restore the old grant.
    if (linked) return true;
    if (!await update(namespace, enabled: false)) return false;
    final generation = _epoch;
    await resetLogin().timeout(const Duration(seconds: 5));
    return generation == _epoch && _owner == namespace;
  }

  Future<bool> update(String namespace, {bool? enabled, int? limitGB}) async {
    if (_owner.isEmpty || _owner != namespace || !available) return false;
    final generation = _epoch;
    final next = enabled ?? linked;
    final gb = limitGB ?? limit;
    if (!CinemaQuarkDrive.limitsGB.contains(gb)) return false;
    final target = await file();
    if (generation != _epoch) return false;
    await target.parent.create(recursive: true);
    final pending = File('${target.path}.new');
    await pending.writeAsString(
      jsonEncode({'owner': namespace, 'linked': next, 'limit': gb}),
      flush: true,
    );
    if (generation != _epoch) return false;
    await pending.rename(target.path);
    if (generation != _epoch) return false;
    _apply(next, gb);
    return true;
  }
}
