import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'cinema_bili_account.dart';
import 'cinema_theme.dart';

Future<void> showBiliLogin(BuildContext context) async {
  final account = CinemaBiliAccount.shared;
  await account.restore();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => CinemaBiliLogin(account: account),
  );
}

class CinemaBiliLogin extends StatefulWidget {
  const CinemaBiliLogin({
    super.key,
    required this.account,
    this.closeOnSave = false,
  });
  final bool closeOnSave;
  final CinemaBiliAccount account;
  @override
  State<CinemaBiliLogin> createState() => _CinemaBiliLoginState();
}

class _CinemaBiliLoginState extends State<CinemaBiliLogin> {
  CinemaBiliAccount get account => widget.account;
  BiliTicket? _ticket;
  Timer? _timer;
  int _generation = 0, _errors = 0;
  String? _error;
  bool _scanned = false, _signingOut = false;

  @override
  void initState() {
    super.initState();
    if (account.signedIn) {
      unawaited(_verify());
    } else {
      _begin();
    }
  }

  Future<void> _verify() async {
    await account.check(force: true);
    if (mounted && !account.signedIn && !_signingOut) await _begin();
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    account.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    _timer?.cancel();
    final request = ++_generation;
    account.cancel();
    setState(() {
      _ticket = null;
      _scanned = false;
      _error = null;
      _errors = 0;
    });
    try {
      if (account.locked) await account.retryStorage();
      if (!mounted || request != _generation || account.signedIn) return;
      final ticket = await account.begin();
      if (!mounted || request != _generation) return;
      setState(() => _ticket = ticket);
      _schedule(ticket);
    } on BiliSignInError catch (e) {
      if (mounted && request == _generation) setState(() => _error = e.message);
    }
  }

  void _schedule(BiliTicket ticket) {
    _timer = Timer(Duration(seconds: _errors > 0 ? 4 : 2), () async {
      if (!mounted || _ticket != ticket) return;
      try {
        final status = await account.poll(ticket);
        if (!mounted || _ticket != ticket) return;
        _errors = 0;
        switch (status) {
          case BiliScan.waiting:
          case BiliScan.scanned:
            setState(() => _scanned = status == BiliScan.scanned);
            _schedule(ticket);
          case BiliScan.expired:
            setState(() => _error = '二维码已过期');
          case BiliScan.cancelled:
            return;
          case BiliScan.signedIn:
            if (widget.closeOnSave && ModalRoute.isCurrentOf(context) == true) {
              Navigator.pop(context);
              return;
            }
            setState(() => _ticket = null);
        }
      } on BiliSignInError catch (e) {
        if (!mounted || _ticket != ticket) return;
        if (++_errors <= 2 &&
            !ticket.expired &&
            !account.locked &&
            e.retryable) {
          setState(() {});
          _schedule(ticket);
        } else {
          setState(() => _error = e.message);
        }
      }
    });
  }

  Future<void> _logout() async {
    setState(() => _signingOut = true);
    try {
      await account.logout();
      if (mounted) Navigator.pop(context);
    } on BiliSignInError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _signingOut = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: account,
    builder: (context, _) {
      final active = account.signedIn;
      final busy = account.committing || _signingOut;
      final status =
          _error ??
          (active
              ? '${account.vip ? "大会员 · " : ""}自动播放可用的最高画质'
              : busy
              ? '正在保存登录'
              : _errors > 0
              ? '正在重新连接…'
              : _scanned
              ? '已扫码，请在手机上确认'
              : _ticket == null
              ? '正在获取二维码…'
              : '使用哔哩哔哩 App 扫码');
      return PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: Text(active ? 'B 站账号' : '扫码登录 B 站'),
          content: SizedBox(
            width: 300,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (active) ...[
                    const Icon(
                      Icons.account_circle_outlined,
                      size: 48,
                      color: CinemaTheme.muted,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      account.displayName.isEmpty ? '已登录' : account.displayName,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ] else if (_error == null) ...[
                    SizedBox.square(
                      dimension: 232,
                      child: _ticket == null
                          ? const Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : _scanned || busy
                          ? const Icon(Icons.phone_iphone_rounded, size: 54)
                          : DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: QrImageView(
                                data: _ticket!.url,
                                padding: const EdgeInsets.all(17),
                                semanticsLabel: 'B 站登录二维码',
                                size: 232,
                              ),
                            ),
                    ),
                  ] else
                    const Icon(
                      Icons.qr_code_rounded,
                      size: 64,
                      color: CinemaTheme.muted,
                    ),
                  const SizedBox(height: 14),
                  Text(
                    status,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    active ? '仅在这台 Mac 上生效' : '登录状态仅保存在本机钥匙串',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CinemaTheme.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (active)
              TextButton(
                onPressed: busy ? null : _logout,
                child: const Text('退出登录'),
              ),
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: Text(active ? '完成' : '取消'),
            ),
            if (!active)
              TextButton(
                onPressed: busy || (_ticket == null && _error == null)
                    ? null
                    : _begin,
                child: Text(account.locked ? '重试' : '刷新二维码'),
              ),
          ],
        ),
      );
    },
  );
}
