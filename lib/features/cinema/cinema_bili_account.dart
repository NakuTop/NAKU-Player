import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../services/network/macos_system_proxy.dart';

typedef _Json = Map<String, dynamic>;

enum BiliScan { waiting, scanned, expired, signedIn, cancelled }

class BiliTicket {
  BiliTicket._(this.url, this._key);
  final String url, _key;
  final _deadline = Stopwatch()..start();
  bool get expired => _deadline.elapsed >= const Duration(seconds: 180);
}

class BiliSignInError implements Exception {
  const BiliSignInError(this.message);
  final String message;
  bool get retryable => identical(this, _connect);
  @override
  String toString() => message;
}

const _connect = BiliSignInError('连接 B 站失败，请重试');
const _storage = BiliSignInError('无法访问本机钥匙串，请解锁后重试');
const _passport = 'passport.bilibili.com';
const _api = 'api.bilibili.com';
const _base = '/x/passport-login/web/qrcode/';
const _nav = '/x/web-interface/nav';
const _play = '/x/player/playurl';
final _session = RegExp(r'^[A-Za-z0-9%._~+/=-]{8,1024}$');

/// One device-local login. No tokens in Hive, NAS sync, webviews, URLs or
/// player headers. The read-only session is scoped to two HTTPS endpoints.
class CinemaBiliAccount extends ChangeNotifier {
  CinemaBiliAccount({http.Client? client, MethodChannel? vault})
    : _client =
          client ??
          IOClient(HttpClient()..findProxy = MacOSSystemProxy.findProxy),
      _vault = vault ?? const MethodChannel('naku/bili-credentials');

  static final shared = CinemaBiliAccount();
  final http.Client _client;
  final MethodChannel _vault;
  String? _secret;
  String _name = '';
  bool _vip = false;
  bool _expired = false;
  bool _locked = false;
  int _revision = 0;
  int _attempt = 0;
  bool _committing = false;
  BiliTicket? _ticket;
  Future<void>? _restoring;
  Future<void>? _checking;
  DateTime? _verified;

  bool get signedIn => _secret != null;
  bool get vip => signedIn && _vip;
  bool get expired => _expired;
  bool get locked => _locked;
  bool get committing => _committing;
  String get displayName => _name;
  int get revision => _revision;
  String get label => signedIn
      ? (vip ? '大会员' : '已登录')
      : _expired
      ? '重新登录'
      : _locked
      ? '解锁后重试'
      : '扫码登录';

  Future<void> restore() => _restoring ??= _restore();
  Future<void> _restore() async {
    final before = revision;
    try {
      final row = await _vault
          .invokeMapMethod<String, String>('read')
          .timeout(const Duration(seconds: 3));
      if (before != revision) return;
      _locked = false;
      final token = row?['secret'] ?? '';
      if (row != null && _session.hasMatch(token)) {
        _secret = token;
        _revision++;
        notifyListeners();
        unawaited(check());
      }
    } on MissingPluginException {
      // Tests and non-desktop builds do not own this channel.
    } catch (_) {
      if (before == revision) {
        _locked = true;
        notifyListeners();
      }
    }
  }

  Future<void> retryStorage() async {
    if (_locked && !signedIn) {
      _restoring = null;
      await restore();
      notifyListeners();
    }
  }

  // Never apply account headers to a generic request, public search, media
  // probe, CDN redirect, or mpv. Even direct API calls may not redirect.
  void authorizePlayback(http.BaseRequest request, int epoch) {
    final uri = request.url;
    if (request.method != 'GET' ||
        request.followRedirects ||
        uri.scheme != 'https' ||
        uri.host != _api ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.path != _play ||
        !signedIn ||
        epoch != revision) {
      throw const BiliSignInError('B 站登录状态已变化');
    }
    request.headers['Cookie'] = 'SESSDATA=$_secret';
  }

  Future<({_Json data, String? session})> _request(
    Uri uri, {
    String? session,
  }) async {
    final stop = Completer<void>();
    Future<({_Json data, String? session})> fetch() async {
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: stop.future)
            ..followRedirects = false
            ..headers.addAll({
              'Referer': 'https://www.bilibili.com/',
              'User-Agent': 'NAKUPlayer/4.3.10',
              'Cache-Control': 'no-store',
            });
      if (session != null) {
        if (uri != Uri.https(_api, _nav)) throw _connect;
        request.headers['Cookie'] = 'SESSDATA=$session';
      }
      final response = await _client.send(request);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        throw _connect;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        bytes.add(chunk);
        if (bytes.length > 256 * 1024) throw _connect;
      }
      final body = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (body is! _Json) throw _connect;
      if (uri.path == _nav && body['code'] == -101) {
        return (data: <String, dynamic>{'isLogin': false}, session: null);
      }
      if (body['code'] != 0 || body['data'] is! _Json) throw _connect;
      // IOClient combines Set-Cookie lines. Never collect other cookies,
      // return URLs or refresh tokens. Preserve the original percent encoding.
      final cookie = uri.host == _passport && uri.path == '${_base}poll'
          ? RegExp(
              r'(?:^|,\s*)SESSDATA=([^;,\s]+)',
            ).firstMatch(response.headers['set-cookie'] ?? '')?.group(1)
          : null;
      return (data: body['data'] as _Json, session: cookie);
    }

    try {
      return await fetch().timeout(const Duration(seconds: 8));
    } catch (_) {
      throw _connect;
    } finally {
      stop.complete();
    }
  }

  Future<BiliTicket> begin() async {
    await restore();
    if (_committing || _locked) throw _storage;
    _ticket = null;
    final attempt = ++_attempt;
    final json = (await _request(
      Uri.https(_passport, '${_base}generate'),
    )).data;
    final key = json['qrcode_key'];
    final url = json['url'];
    if (attempt != _attempt ||
        key is! String ||
        url is! String ||
        url.length > 1024 ||
        !RegExp(r'^[a-zA-Z0-9_-]{12,128}$').hasMatch(key)) {
      throw _connect;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !((uri.host == 'account.bilibili.com' &&
                uri.path == '/h5/account-h5/auth/scan-web') ||
            (uri.host == _passport &&
                uri.path == '/h5-app/passport/login/scan')) ||
        uri.queryParametersAll['qrcode_key']?.length != 1 ||
        uri.queryParameters['qrcode_key'] != key) {
      throw _connect;
    }
    return _ticket = BiliTicket._(url, key);
  }

  void cancel() {
    _attempt++;
    _ticket = null;
  }

  Future<BiliScan> poll(BiliTicket ticket) async {
    if (_ticket != ticket || _committing) return BiliScan.cancelled;
    if (ticket.expired) return BiliScan.expired;
    final result = await _request(
      Uri.https(_passport, '${_base}poll', {'qrcode_key': ticket._key}),
    );
    if (ticket != _ticket) return BiliScan.cancelled;
    switch (result.data['code']) {
      case 86101:
        return BiliScan.waiting;
      case 86090:
        return BiliScan.scanned;
      case 86038:
        return BiliScan.expired;
      case 0:
        break;
      default:
        throw _connect;
    }
    final token = result.session;
    if (token == null || !_session.hasMatch(token)) {
      throw const BiliSignInError('未收到有效登录，请刷新二维码');
    }
    final user = await _profile(token);
    if (_ticket != ticket || _committing) return BiliScan.cancelled;
    if (user == null) throw const BiliSignInError('登录未生效，请重新扫码');
    _ticket = null;
    _committing = true;
    notifyListeners();
    try {
      await _vault.invokeMethod<void>('save', {'id': user.id, 'secret': token});
      _revision++;
      _secret = token;
      _expired = false;
      _locked = false;
      _setProfile(user);
      return BiliScan.signedIn;
    } catch (_) {
      throw _storage;
    } finally {
      _committing = false;
      notifyListeners();
    }
  }

  Future<({String id, String name, bool vip})?> _profile(String token) async {
    final user = (await _request(Uri.https(_api, _nav), session: token)).data;
    if (user['isLogin'] == false) return null;
    final id = user['mid'];
    if (user['isLogin'] != true || id is! int || id <= 0) throw _connect;
    final vip = user['vip'];
    return (
      id: '$id',
      name: user['uname'] is String ? user['uname'] as String : '',
      vip: user['vipStatus'] == 1 || vip is Map && vip['status'] == 1,
    );
  }

  void _setProfile(({String id, String name, bool vip}) user) {
    _name = user.name;
    _vip = user.vip;
    _verified = DateTime.now();
  }

  Future<void> check({bool force = false}) async {
    final token = _secret;
    if (token == null || _committing) return;
    if (!force &&
        _verified != null &&
        DateTime.now().difference(_verified!) < const Duration(minutes: 20)) {
      return;
    }
    if (_checking != null) return _checking;
    final epoch = revision;
    Future<void> verify() async {
      try {
        final user = await _profile(token);
        if (epoch != revision || _committing) return;
        if (user == null) {
          await logout(expired: true);
        } else {
          _setProfile(user);
          notifyListeners();
        }
      } catch (_) {
        // A transient failure never signs the user out.
      }
    }

    _checking = verify().whenComplete(() => _checking = null);
    return _checking;
  }

  Future<void> logout({bool expired = false}) async {
    if (_committing) return;
    if (!expired) cancel();
    _committing = true;
    try {
      await _vault.invokeMethod<void>('clear');
    } catch (_) {
      if (!expired) throw _storage;
    } finally {
      _committing = false;
    }
    _secret = null;
    _revision++;
    _expired = expired;
    _verified = null;
    _name = '';
    _vip = false;
    notifyListeners();
  }
}
