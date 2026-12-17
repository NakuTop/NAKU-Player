import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'cinema_android_nas.dart';

typedef RemoteMap = Map<String, dynamic>;
typedef RemoteCommand =
    Future<RemoteMap> Function(String action, int? argument);
final _random = Random.secure();
String cinemaRemoteNonce() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();
const _crypto = MethodChannel('naku/secure');

Future<String> sealCinemaRemote(String secret, RemoteMap data) async =>
    (await _crypto.invokeMethod<String>('seal', {
      'key': secret,
      'text': jsonEncode(data),
    }))!;
Future<RemoteMap> openCinemaRemote(String secret, String payload) async =>
    jsonDecode(
          (await _crypto.invokeMethod<String>('open', {
            'key': secret,
            'text': payload,
          }))!,
        )
        as RemoteMap;

/// Capability issued inside the encrypted cast, valid for one foreground player.
/// Monotonic sequence protects against reordered commands even with a fresh nonce.
class CinemaRemoteSession {
  CinemaRemoteSession(this.secret, this.namespace);
  final String secret, namespace;
  int _epoch = -1, _sequence = 0;
  bool _busy = false;
  RemoteCommand? _handler;
  String _media = '';
  bool get attached => _handler != null;
  void attach(int generation, RemoteCommand handler) {
    if (generation != _epoch) {
      _epoch = generation;
      _media = cinemaRemoteNonce();
    }
    _handler = handler;
  }

  void end() {
    _handler = null;
    _media = '';
    _epoch = -1;
  }

  Future<RemoteMap> dispatch(RemoteMap request) async {
    final action = request['action'],
        argument = request['arg'],
        seq = request['seq'];
    final handler = _handler;
    if (request['namespace'] != namespace ||
        namespace.isEmpty ||
        handler == null ||
        request['type'] != 'remote-v1' ||
        seq is! int ||
        seq <= _sequence ||
        !const {
          'status',
          'play',
          'pause',
          'seek',
          'audio',
          'subtitle',
          'episode',
          'next',
          'prev',
        }.contains(action) ||
        (const {'seek', 'audio', 'subtitle', 'episode'}.contains(action) &&
            (argument is! int || argument < 0 || argument > 604800000))) {
      throw const FormatException();
    }
    if (_busy) return {'busy': true};
    _sequence = seq;
    final current = _media;
    if (action != 'status' && request['media'] != current) {
      return {'stale': true};
    }
    _busy = true;
    try {
      final row = await handler(
        action,
        argument is int ? argument : null,
      ).timeout(const Duration(seconds: 4));
      if (_handler == null || current != _media) return {'stale': true};
      return {...row, 'media': current};
    } finally {
      _busy = false;
    }
  }
}

class CinemaPhoneRemote {
  CinemaPhoneRemote(
    this.host,
    this.port,
    this.secret,
    this.account,
    this.current,
  );
  final String host, secret, account;
  final int port;
  final Future<bool> Function() current;
  int _seq = 0;
  bool closed = false;
  HttpClient? _client;
  void close() {
    closed = true;
    _client?.close(force: true);
    _client = null;
  }

  Future<RemoteMap> request(String action, {int? arg, String? media}) async {
    if (closed ||
        !CinemaAndroidNAS.privateIPv4(host) ||
        !await current() ||
        closed) {
      close();
      throw const FormatException();
    }
    final nonce = cinemaRemoteNonce();
    final payload = await sealCinemaRemote(secret, {
      'type': 'remote-v1',
      'namespace': account,
      'nonce': nonce,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'seq': ++_seq,
      'action': action,
      'arg': ?arg,
      'media': ?media,
    });
    if (closed) throw const FormatException();
    final client = _client ??= (HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(seconds: 2)
      ..idleTimeout = const Duration(seconds: 6));
    final uri = Uri(scheme: 'http', host: host, port: port, path: '/remote');
    final req = await client.postUrl(uri);
    req.followRedirects = false;
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'payload': payload}));
    final res = await req.close().timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) {
      if (res.statusCode == 403) close();
      throw const FormatException();
    }
    final body = <int>[];
    await for (final bytes in res.timeout(const Duration(seconds: 3))) {
      if (body.length + bytes.length > 262144) throw const FormatException();
      body.addAll(bytes);
    }
    final row = await openCinemaRemote(secret, utf8.decode(body));
    if (row['reply'] != nonce || closed) throw const FormatException();
    return row;
  }
}
