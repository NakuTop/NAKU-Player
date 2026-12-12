import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

/// One receive window. A code identifies the window inside the private
/// account, but cannot authorize a transfer by itself.
class CinemaWebCastTicket {
  CinemaWebCastTicket._(this.namespace, this.code, this.secret, this.expires);
  factory CinemaWebCastTicket.create(String namespace, Random random, int now) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(namespace)) {
      throw const FormatException('Invalid session');
    }
    final key = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return CinemaWebCastTicket._(
      namespace,
      random.nextInt(1000000).toString().padLeft(6, '0'),
      key,
      now + 120000,
    );
  }

  final String namespace, code, secret;
  final int expires;
  bool _used = false;
  static String _hash(String input) =>
      sha256.convert(utf8.encode(input)).toString();
  late final String id = _hash(
    'naku-webcast-v1|$namespace|$code',
  ).substring(0, 32);
  String get ticketName => 'wc-$id.json';
  String get requestName => 'wc-$id-${_hash(secret).substring(0, 16)}.json';
  List<int> get document => utf8.encode(
    jsonEncode({
      'format': 'NAKU-TV-1',
      'namespace': namespace,
      'expires': expires,
      'secret': secret,
    }),
  );
  bool live(String account, String window, int now) =>
      !_used && now < expires && namespace == account && window == id;

  Map<String, dynamic> consume(
    String plain,
    String account,
    String window,
    int now,
  ) {
    if (!live(account, window, now) || plain.length > 4096)
      throw const FormatException();
    final request = jsonDecode(plain);
    if (request is! Map<String, dynamic> ||
        request['namespace'] != account ||
        request['timestamp'] is! int ||
        ((request['timestamp'] as int) - now).abs() > 150000 ||
        request['nonce'] is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(request['nonce'] as String)) {
      throw const FormatException();
    }
    _used = true;
    return request;
  }
}
