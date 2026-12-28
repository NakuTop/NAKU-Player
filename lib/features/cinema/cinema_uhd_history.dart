import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'cinema_original_match.dart';

/// A hint for which readers to open first. A current video sample always
/// decides the winner. Nothing from this file is part of library sync.
class CinemaUhdHistory {
  CinemaUhdHistory({this.file, DateTime Function()? now})
    : _now = now ?? DateTime.now;
  static final instance = CinemaUhdHistory();
  final File? file;
  final DateTime Function() _now;
  final _rows = <String, int>{};
  Future<void>? _loaded;
  Future<void> _writes = Future.value();

  static String _digest(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();
  Future<File> _path() async =>
      file ??
      File(
        '${(await getApplicationSupportDirectory()).path}/cinema/uhd-health-v1.json',
      );

  /// Only a combined digest reaches disk. No address, name, account,
  /// original hash, URL, request headers or tokens are persisted.
  static Future<String?> network({required String mode}) async {
    try {
      final addresses = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final local = [
        for (final card in addresses)
          for (final address in card.addresses)
            '${card.name}/${address.address}',
      ]..sort();
      if (local.isEmpty) return null;
      return _digest([
        mode,
        local,
        MacOSSystemProxy.findProxy(Uri.https('archive.org', '/')),
      ]);
    } catch (_) {
      return null;
    }
  }

  String _key(String network, OriginalEdition edition) {
    final web = edition.online;
    final version =
        web == null ||
            web.kind == OriginalTransport.archive ||
            web.kind == OriginalTransport.cloud
        ? edition.hash
        : [web.uri.origin, web.source];
    return _digest([network, edition.transport.name, version]);
  }

  bool _valid(int entry) {
    final age = _now().millisecondsSinceEpoch - entry.abs();
    return age >= 0 &&
        age <
            (entry < 0
                    ? const Duration(minutes: 20)
                    : const Duration(hours: 24))
                .inMilliseconds;
  }

  Future<void> load() => _loaded ??= _read();
  Future<void> _read() async {
    try {
      final f = await _path();
      if (!await f.exists() || await f.length() > 32768) return;
      final data = jsonDecode(await f.readAsString());
      if (data is! Map) return;
      for (final item in data.entries) {
        if (_rows.length >= 128) break;
        if (item.value is int &&
            _valid(item.value) &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(item.key)) {
          _rows[item.key] = item.value;
        }
      }
    } catch (_) {
      /* Missing or partial hints do not affect playback. */
    }
  }

  int rank(String? network, OriginalEdition edition) {
    if (network == null) return 0;
    final row = _rows[_key(network, edition)];
    return row == null || !_valid(row)
        ? 0
        : row > 0
        ? -1
        : 1;
  }

  Future<void> record(
    String network,
    OriginalEdition edition, {
    required bool stable,
  }) {
    final at = _now().millisecondsSinceEpoch;
    final key = _key(network, edition);
    return _writes = _writes
        .then((_) async {
          await load();
          _rows.removeWhere((id, t) => !_valid(t) || id == key);
          while (_rows.length >= 128) {
            _rows.remove(_rows.keys.first);
          }
          _rows[key] = stable ? at : -at;
          final f = await _path();
          await f.parent.create(recursive: true);
          final tmp = File('${f.path}.$pid.tmp');
          await tmp.writeAsString(jsonEncode(_rows), flush: true);
          await tmp.rename(f.path);
        })
        .catchError((Object _) {});
  }
}
