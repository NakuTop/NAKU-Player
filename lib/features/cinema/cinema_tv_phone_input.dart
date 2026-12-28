import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'cinema_android_nas.dart';
import 'cinema_tv_focus.dart';

/// Only accepts one title. No account, media, remote-control or playback API.
/// The form is intentionally scriptless so the keyboard's own dictation works
/// without a browser microphone permission on a LAN address.
class CinemaTVPhoneInput {
  CinemaTVPhoneInput._(this._server, this.link);
  final HttpServer _server;
  final Uri link;
  Timer? _expiry;
  bool _used = false;
  bool _closed = false;

  static Future<CinemaTVPhoneInput> start({
    required ValueChanged<String?> received,
    @visibleForTesting InternetAddress? loopback,
    Duration lifetime = const Duration(minutes: 2),
  }) async {
    final hosts = <InternetAddress>[];
    if (loopback != null && loopback.isLoopback) {
      hosts.add(loopback);
    } else {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final nic in interfaces) {
        if (RegExp(
          r'^(tun|ppp|rmnet|wg|vnet|dummy|docker|tailscale)',
        ).hasMatch(nic.name)) {
          continue;
        }
        for (final a in nic.addresses.where(
          (a) => CinemaAndroidNAS.privateIPv4(a.address),
        )) {
          if (nic.name.startsWith('wlan') || nic.name.startsWith('eth')) {
            hosts.insert(0, a);
          } else {
            hosts.add(a);
          }
        }
      }
    }
    if (hosts.isEmpty) throw const SocketException('no local address');
    final random = Random.secure();
    final code = base64UrlEncode(List.generate(24, (_) => random.nextInt(256)));
    final server = await HttpServer.bind(hosts.first, 0, backlog: 4);
    server.idleTimeout = const Duration(seconds: 6);
    final link = Uri(
      scheme: 'http',
      host: server.address.address,
      port: server.port,
      path: '/$code',
    );
    final session = CinemaTVPhoneInput._(server, link);
    server.listen(
      (r) => unawaited(session._reply(r, received)),
      onError: (Object _) {},
    );
    session._expiry = Timer(lifetime, () {
      if (!session._used && !session._closed) received(null);
      session.close();
    });
    return session;
  }

  Future<void> _reply(
    HttpRequest request,
    ValueChanged<String?> received,
  ) async {
    final out = request.response;
    String? accepted;
    try {
      out.persistentConnection = false;
      out.headers.contentType = ContentType.html;
      out.headers.set('Cache-Control', 'no-store');
      out.headers.set('Referrer-Policy', 'no-referrer');
      out.headers.set(
        'Content-Security-Policy',
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'",
      );
      final remote = request.connectionInfo?.remoteAddress;
      final origin = request.headers.value('origin');
      if (_closed ||
          _used ||
          remote == null ||
          !(CinemaAndroidNAS.privateIPv4(remote.address) ||
              (_server.address.isLoopback && remote.isLoopback)) ||
          request.headers.value('host') != link.authority ||
          request.uri.path != link.path ||
          request.uri.hasQuery ||
          (origin != null && origin != link.origin)) {
        out.statusCode = 404;
        return;
      }
      if (request.method == 'GET') {
        out.write(_form);
        return;
      }
      if (request.method != 'POST' ||
          request.contentLength <= 0 ||
          request.contentLength > 2048 ||
          request.headers.contentType?.mimeType !=
              'application/x-www-form-urlencoded') {
        out.statusCode = 400;
        return;
      }
      final body = await utf8.decoder
          .bind(request)
          .join()
          .timeout(const Duration(seconds: 5));
      final q = Uri.splitQueryString(body)['title']?.trim() ?? '';
      if (q.isEmpty ||
          q.length > 100 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(q) ||
          _used ||
          _closed) {
        out.statusCode = 400;
        return;
      }
      _used = true;
      accepted = q;
      out.write('$_page<h1>已发送到电视</h1>可以关闭此页');
    } catch (_) {
      if (!_closed) out.statusCode = 400;
    } finally {
      try {
        await out.close().timeout(const Duration(seconds: 2));
      } catch (_) {
        // The phone can leave as soon as the TV accepts the title.
      }
      if (!_closed && accepted != null) {
        close();
        received(accepted);
      }
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _expiry?.cancel();
    unawaited(_server.close(force: true));
  }

  static const _page = '''<!doctype html><html lang="zh-CN"><meta charset=utf-8>
<meta name=viewport content="width=device-width,initial-scale=1">
<title>NAKU TV · 搜索</title>
<style>body{background:#111216;color:#fff;font:17px system-ui;margin:12vh auto;width:min(88%,32rem)}
strong{color:#ffc052}h1{font-size:32px;margin:24px 0}input,button{font:inherit;font-size:20px;border:0;border-radius:14px;padding:16px;width:100%;box-sizing:border-box}
input{background:#25272d;color:#fff}button{font-weight:600;margin-top:24px;background:#fff;color:#111}</style>
<strong>NAKU TV</strong>''';
  static const _form =
      '''$_page<h1>想看什么？</h1><form method=post autocomplete=off>
<input name=title type=search required autofocus maxlength=100 placeholder="说出或输入片名" aria-label="片名">
<p>可用手机键盘的麦克风听写</p><button>在电视上搜索</button></form>''';
}

class CinemaTVPhonePrompt extends StatefulWidget {
  const CinemaTVPhonePrompt({super.key});
  @override
  State<CinemaTVPhonePrompt> createState() => _PhonePromptState();
}

class _PhonePromptState extends State<CinemaTVPhonePrompt>
    with WidgetsBindingObserver {
  CinemaTVPhoneInput? _input;
  String? _error;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  void _stop(String? message) {
    ++_revision;
    _input?.close();
    _input = null;
    setState(() => _error = message);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _stop('二维码已失效');
    }
  }

  Future<void> _start() async {
    _stop(null);
    final ticket = _revision;
    try {
      final input = await CinemaTVPhoneInput.start(
        received: (title) {
          if (!mounted || ticket != _revision) return;
          if (title == null || ModalRoute.of(context)?.isCurrent != true) {
            _stop('二维码已失效');
          } else {
            Navigator.of(context).pop(title);
          }
        },
      );
      if (mounted && ticket == _revision) {
        setState(() => _input = input);
      } else {
        input.close();
      }
    } on Exception {
      if (mounted && ticket == _revision) _stop('请先连接家庭网络');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _input?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: const Color(0xff1a1b20),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(30),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_input != null) ...[
            QrImageView(
              data: _input!.link.toString(),
              size: 200,
              backgroundColor: Colors.white,
              padding: const EdgeInsets.all(20),
            ),
            const SizedBox(width: 30),
          ],
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _error ?? '手机输入',
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                if (_error == null)
                  const Text(
                    '同一网络下扫码，可用手机键盘听写\n二维码两分钟内有效',
                    style: TextStyle(
                      fontSize: 17,
                      color: Colors.white70,
                      height: 1.5,
                    ),
                  ),
                const SizedBox(height: 18),
                TextButton(
                  autofocus: true,
                  style: CinemaTVButtons.style(),
                  onPressed: _error != null
                      ? _start
                      : () => Navigator.pop(context),
                  child: Text(_error != null ? '重新生成' : '返回'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
