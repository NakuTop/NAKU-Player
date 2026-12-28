import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kazumi/services/network/macos_system_proxy.dart';

/// Keep a per-origin connection pool even with a macOS HTTPS proxy.
/// On the current Dart runtime, CONNECT sockets are returned to the
/// destination pool but subsequent requests look in the proxy pool.
/// Choose the system route in the socket factory so both keys are the
/// destination. Only the origin, never the signed path or headers, goes
/// into CONNECT. Never retry a failed proxy connection outside the proxy.
HttpClient segmentedCloudClient(HttpClient client) {
  if (!Platform.isMacOS || !MacOSSystemProxy.hasHTTPProxy) return client;
  client.idleTimeout = const Duration(seconds: 6);
  client.findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, _, _) async {
    final proxy = MacOSSystemProxy.proxyFor(uri);
    if (uri.scheme != 'https') {
      throw const HttpException('原画下载需要 HTTPS');
    }
    if (proxy == null) return SecureSocket.startConnect(uri.host, uri.port);
    return openCloudProxyConnection(uri, proxy);
  };
  return client;
}

Future<ConnectionTask<Socket>> openCloudProxyConnection(
  Uri uri,
  Uri proxy,
) async {
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !RegExp(r'^[a-zA-Z0-9.:-]+$').hasMatch(uri.host) ||
      proxy.scheme != 'http' ||
      proxy.host.isEmpty ||
      proxy.userInfo.isNotEmpty) {
    throw const FormatException('原画代理地址无效');
  }
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  final authority = '$host:${uri.port}';
  final task = await Socket.startConnect(proxy.host, proxy.port);
  Socket? pending;
  bool cancelled = false;
  final ready = task.socket.then<Socket>((socket) async {
    pending = socket;
    try {
      if (cancelled) throw const SocketException('已取消');
      final reply = Completer<void>();
      final bytes = <int>[];
      late final StreamSubscription<List<int>> input;
      void fail() {
        if (!reply.isCompleted) {
          reply.completeError(const HttpException('原画代理连接失败'));
        }
      }

      input = socket.listen(
        (chunk) {
          if (reply.isCompleted) return;
          if (bytes.length + chunk.length > 8192) return fail();
          bytes.addAll(chunk);
          final n = bytes.length;
          if (n < 4) return;
          if (bytes[n - 4] != 13 ||
              bytes[n - 3] != 10 ||
              bytes[n - 2] != 13 ||
              bytes[n - 1] != 10) {
            return;
          }
          input.pause();
          final response = latin1.decode(bytes);
          if (response.indexOf('\r\n\r\n') != n - 4 ||
              !RegExp(r'^HTTP/1\.[01] 200(?: |\r\n)').hasMatch(response)) {
            return fail();
          }
          reply.complete();
        },
        onError: (Object _) => fail(),
        onDone: fail,
      );
      socket.write('CONNECT $authority HTTP/1.1\r\nHost: $authority\r\n\r\n');
      await reply.future.timeout(const Duration(seconds: 4));
      if (cancelled) throw const SocketException('已取消');
      final secure = await SecureSocket.secure(socket, host: uri.host);
      if (cancelled) {
        secure.destroy();
        throw const SocketException('已取消');
      }
      return secure;
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  });
  return ConnectionTask.fromSocket(ready, () {
    cancelled = true;
    task.cancel();
    pending?.destroy();
  });
}
