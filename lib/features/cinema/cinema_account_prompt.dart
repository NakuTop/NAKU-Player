import 'dart:async';

import 'package:flutter/material.dart';

import 'cinema_bili_account.dart';
import 'cinema_bili_login.dart';
import 'cinema_cloud_index.dart';
import 'cinema_cloud_quark.dart';
import 'cinema_webview_page.dart';

enum PlaybackAccount { bili, quark }

typedef AccountCheck = Future<Set<PlaybackAccount>> Function();
typedef AccountAction = Future<bool> Function(BuildContext, PlaybackAccount);

Future<Set<PlaybackAccount>> _missing() async {
  final bili = CinemaBiliAccount.shared;
  Future<bool> needsBili() async {
    await bili.restore();
    await bili.check();
    return !bili.signedIn;
  }

  Future<bool> needsQuark() async {
    final config = await CinemaCloudIndex.instance.configuration;
    return !config.quark || await CinemaQuarkDrive.sessionStatus() == false;
  }

  final flags = await Future.wait([needsBili(), needsQuark()]);
  return {
    if (flags.first) PlaybackAccount.bili,
    if (flags.last) PlaybackAccount.quark,
  };
}

Future<bool> _connect(BuildContext context, PlaybackAccount account) async {
  if (account == PlaybackAccount.bili) {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          CinemaBiliLogin(account: CinemaBiliAccount.shared, closeOnSave: true),
    );
    return CinemaBiliAccount.shared.signedIn;
  }
  final index = CinemaCloudIndex.instance;
  final previous = await index.configuration;
  if (previous.quark || !await CinemaQuarkDrive.signedIn()) {
    if (!context.mounted) return false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (ctx) => CinemaWebviewPage(
          title: '登录夸克后返回，自动保存',
          url: CinemaQuarkDrive.view,
          mediaToolsEnabled: false,
          onClose: () => Navigator.pop(ctx),
        ),
      ),
    );
    if (!context.mounted) return false;
    if (!await CinemaQuarkDrive.signedIn()) {
      throw const FormatException('未确认夸克登录');
    }
  }
  if (!context.mounted) return false;
  final c = await index.configuration;
  await CinemaCloudConfig(
    bundled: c.bundled,
    quark: true,
    quarkLimitGB: c.quarkLimitGB,
    pan: c.pan,
    openList: c.openList,
    root: c.root,
    dav: c.dav,
    openToken: c.openToken,
    panToken: c.panToken,
    davAuth: c.davAuth,
  ).save();
  return true;
}

/// Check once per home launch, even after a same-version restart. Never cover a
/// player, deep link or another login route while asynchronous checks finish.
class CinemaAccountPrompt extends StatefulWidget {
  const CinemaAccountPrompt({
    super.key,
    required this.child,
    this.check = _missing,
    this.connect = _connect,
  });
  final Widget child;
  final AccountCheck check;
  final AccountAction connect;
  @override
  State<CinemaAccountPrompt> createState() => _PromptState();
}

class _PromptState extends State<CinemaAccountPrompt> {
  bool checking = false, done = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == true && !checking && !done) {
      checking = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
    }
  }

  Future<void> _start() async {
    if (!mounted) return;
    try {
      final pending = await widget.check();
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      done = true;
      if (pending.isEmpty) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _Accounts(pending: pending, connect: widget.connect),
      );
    } finally {
      checking = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Accounts extends StatefulWidget {
  const _Accounts({required this.pending, required this.connect});
  final Set<PlaybackAccount> pending;
  final AccountAction connect;
  @override
  State<_Accounts> createState() => _AccountsState();
}

class _AccountsState extends State<_Accounts> {
  late final pending = Set.of(widget.pending);
  PlaybackAccount? busy;
  String? error;

  Future<void> login(PlaybackAccount account) async {
    if (busy != null) return;
    setState(() {
      busy = account;
      error = null;
    });
    try {
      final saved = await widget.connect(context, account);
      if (!mounted || !saved) return;
      pending.remove(account);
      if (pending.isEmpty && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      }
    } catch (_) {
      error = '未能确认并保存登录，请重试';
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('登录播放账号'),
        scrollable: true,
        content: SizedBox(
          width: 390,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in PlaybackAccount.values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    a == PlaybackAccount.bili
                        ? Icons.smart_display_outlined
                        : Icons.cloud_outlined,
                  ),
                  title: Text(a == PlaybackAccount.bili ? '哔哩哔哩' : '夸克网盘'),
                  subtitle: Text(
                    a == PlaybackAccount.bili ? '自动选择可用的最高画质' : '免转存播放网盘原画',
                  ),
                  trailing: !pending.contains(a)
                      ? const Icon(
                          Icons.check_circle_outline,
                          semanticLabel: '已关联',
                        )
                      : busy == a
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : FilledButton.tonal(
                          onPressed: busy == null ? () => login(a) : null,
                          child: Text(
                            a == PlaybackAccount.bili ? '扫码登录' : '登录并保存',
                          ),
                        ),
                ),
              if (error != null)
                Text(error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy != null ? null : () => Navigator.pop(context),
            child: Text(pending.isEmpty ? '完成' : '稍后登录'),
          ),
        ],
      ),
    );
  }
}
