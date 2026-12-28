import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_connection.dart';

void main() {
  final endpoint = Uri.https('example.invalid', '/signed/path', {
    'private': 'value',
  });
  for (final failure in [
    'HTTP/1.1 407 Proxy Authentication Required\r\n\r\n',
    'HTTP/1.1 2000 bad\r\n\r\n',
    'HTTP/1.1 200 OK\r\n\r\nbad\r\n\r\n',
    'HTTP/1.0 200 OK\r\nx: ${'a' * 8192}\r\n\r\n',
  ]) {
    test(
      'the proxy sees only the authority and must return a valid CONNECT reply (${failure.length})',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        final reply = Completer<String>();
        server.listen((client) {
          addTearDown(client.destroy);
          var request = '';
          client.listen((bytes) {
            request += ascii.decode(bytes);
            if (!request.contains('\r\n\r\n') || reply.isCompleted) return;
            reply.complete(request);
            client.write(failure);
          }, onError: (Object _) {});
        });
        final task = await openCloudProxyConnection(
          endpoint,
          Uri.http('127.0.0.1:${server.port}'),
        );
        await expectLater(
          task.socket.timeout(const Duration(seconds: 3)),
          throwsA(isA<HttpException>()),
        );
        expect(
          await reply.future,
          'CONNECT example.invalid:443 HTTP/1.1\r\nHost: example.invalid:443\r\n\r\n',
        );
      },
    );
  }
  test('refuses cleartext or embedded credentials before connecting', () async {
    for (final url in [
      'http://example.invalid/',
      'https://user@example.invalid/',
    ]) {
      await expectLater(
        openCloudProxyConnection(Uri.parse(url), Uri.http('127.0.0.1:1')),
        throwsFormatException,
      );
    }
  });
  test('CONNECT success alone never authorizes plaintext media', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final greeting = Completer<int>();
    server.listen((client) {
      addTearDown(client.destroy);
      var sent = false;
      client.listen((bytes) {
        if (!sent) {
          sent = true;
          client.write('HTTP/1.1 200 OK\r\n\r\n');
        } else if (!greeting.isCompleted) {
          greeting.complete(bytes.first);
          client.write('HTTP/1.1 200 OK\r\n\r\n');
        }
      }, onError: (Object _) {});
    });
    final task = await openCloudProxyConnection(
      endpoint,
      Uri.http('127.0.0.1:${server.port}'),
    );
    await expectLater(
      task.socket.timeout(const Duration(seconds: 3)),
      throwsA(isA<HandshakeException>()),
    );
    expect(await greeting.future, 0x16);
  });
}
