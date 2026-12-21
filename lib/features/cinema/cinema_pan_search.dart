import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:kazumi/services/network/macos_system_proxy.dart';

/// The bundled MIT-licensed worker runs only while a search is in progress.
/// No listening port or persistent search daemon.
class CinemaPanSearch {
  const CinemaPanSearch({this.binary});
  final String? binary;
  String get path =>
      binary ??
      File(
        Platform.resolvedExecutable,
      ).parent.parent.uri.resolve('Helpers/NakuPanSearch').toFilePath();
  bool get available => Platform.isMacOS && File(path).existsSync();

  Future<void> search(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    if (!current() || names.isEmpty) return;
    if (!available) throw const HttpException('未安装本机 PanSou');
    final proxy = MacOSSystemProxy.proxyFor(Uri.https('t.me', '/'));
    final child = await Process.start(
      path,
      const [],
      includeParentEnvironment: false,
      environment: {
        'GOMAXPROCS': '2',
        'GOMEMLIMIT': '80MiB',
        'HOME': Directory.systemTemp.path,
        'TMPDIR': Directory.systemTemp.path,
        if (proxy != null) 'HTTPS_PROXY': proxy.toString(),
      },
      workingDirectory: File(path).parent.path,
    );
    final watch = Stopwatch()..start();
    final stop = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      if (!current() || watch.elapsed.inSeconds >= 10) {
        child.kill();
        timer.cancel();
      }
    });
    try {
      unawaited(child.stderr.drain<void>());
      child.stdin.add(utf8.encode(jsonEncode(names.take(6).toList())));
      await child.stdin.close();
      await for (final row
          in child.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (!current()) return;
        if (row.isEmpty || row.length > 2 << 20) continue;
        // One malformed response must not discard later catalogue results.
        final Object? data;
        try {
          data = jsonDecode(row);
        } on FormatException {
          continue;
        }
        final groups = data is Map ? data['merged_by_type'] : null;
        if (groups is! Map) continue;
        final quark = groups['quark'];
        if (quark is List && quark.isNotEmpty) {
          result({
            'merged_by_type': {'quark': quark},
          });
        }
      }
      if (await child.exitCode != 0 && current()) {
        throw const HttpException('PanSou 暂不可用');
      }
    } finally {
      stop.cancel();
      child.kill();
    }
  }
}
