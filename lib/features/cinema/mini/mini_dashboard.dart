import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';

import '../cinema_cloud_quark.dart';
import 'mini_quark_login.dart';
import 'mini_quark_settings.dart';

import '../cinema_nas_page.dart' show CinemaNASClient, CinemaNASQRDialog;
import 'mini_host.dart';

/// The dashboard owns its host for the lifetime of the server process. It
/// deliberately does not bind the player's library, sync or playback state.
class MiniDashboard extends StatefulWidget {
  const MiniDashboard({super.key, this.client, this.host, this.quark});

  final MiniQuarkSettings? quark;

  final CinemaNASClient? client;
  final MiniHostController? host;

  @override
  State<MiniDashboard> createState() => _MiniDashboardState();
}

class _MiniDashboardState extends State<MiniDashboard> {
  static const _power = MethodChannel('naku/download-power');
  late final _nas = widget.client ?? CinemaNASClient();
  late final _host = widget.host ?? MiniHostController();
  final _address = TextEditingController(text: NakuDevice.personalNASAddress);
  final _username = TextEditingController();
  final _password = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  late final Timer _watch;
  String _identity = '', _name = '';
  String? _error;
  bool _busy = false, _restoring = true, _retry = false, _closed = false;
  bool _checking = false, _keepAwake = false;
  bool _editingCloud = false;
  bool? _verified;
  int _accountEpoch = 0;
  MaterialPageRoute<bool>? _loginPage;

  @override
  void initState() {
    super.initState();
    _host.addListener(_refreshPower);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(_checkSession());
        if (widget.quark != null) unawaited(MacOSSystemProxy.initialize());
      },
      onExitRequested: () async {
        _closed = true;
        _watch.cancel();
        try {
          await _host.stop().timeout(const Duration(seconds: 3));
        } catch (_) {
          // A stalled media subprocess must not keep Cmd-Q from returning.
        } finally {
          await _setPower(false);
        }
        return AppExitResponse.exit;
      },
    );
    // currentSession reads process memory only, including when hidden.
    _watch = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _checkSession(),
    );
    unawaited(_run(_restore));
  }

  @override
  void dispose() {
    _closed = true;
    _watch.cancel();
    _lifecycle.dispose();
    _host.removeListener(_refreshPower);
    unawaited(_setPower(false));
    _host.dispose();
    _address.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _refreshPower() => unawaited(_setPower(!_closed && _host.running));

  Future<void> _setPower(bool active) async {
    if (_keepAwake == active) return;
    _keepAwake = active;
    try {
      await _power.invokeMethod<void>('setActive', active);
    } on PlatformException {
      if (active && !_closed) _keepAwake = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _closed) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on PlatformException catch (error) {
      _error = error.message ?? '无法连接 NAS，请稍后重试。';
    } catch (_) {
      _error = _identity.isEmpty ? '登录失败，请检查 NAS 地址和网络。' : '无法启动服务，请检查局域网连接。';
    } finally {
      if (!_closed) {
        _refreshPower();
        setState(() {
          _restoring = false;
          _busy = false;
        });
      }
    }
  }

  Future<void> _restore() async {
    final current = await _nas.call('currentSession');
    if (_closed) return;
    if (current['namespace'] != null) return _activate(current);
    final saved = await _nas.call('savedLogin');
    if (_closed || saved.isEmpty) return;
    _address.text = saved['address']?.toString() ?? _address.text;
    _username.text = saved['username']?.toString() ?? '';
    _retry = true;
    await _activate(await _nas.call('restore'));
  }

  Future<void> _login() async {
    if (_address.text.trim().isEmpty ||
        _username.text.trim().isEmpty ||
        _password.text.isEmpty) {
      _error = '请填写 NAS 地址、账号和密码。';
      return;
    }
    await _activate(
      await _nas.call('login', {
        'address': _address.text.trim(),
        'username': _username.text.trim(),
        'password': _password.text,
        'remember': true,
      }),
    );
  }

  Future<void> _scan() async {
    final session = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => CinemaNASQRDialog(
        client: _nas,
        address: _address.text.trim(),
        remember: true,
      ),
    );
    if (session != null) await _activate(session);
  }

  Future<void> _activate(Map<String, dynamic> session) async {
    if (_closed) return;
    final id = session['namespace'];
    if (id is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw const FormatException();
    }
    _password.clear();
    _retry = false;
    _identity = id;
    _username.text = session['username']?.toString() ?? '';
    _name = session['name']?.toString() ?? 'NAS';
    _address.text = session['address']?.toString() ?? _address.text;
    final epoch = ++_accountEpoch;
    final cloud = widget.quark;
    await cloud?.activate(id);
    if (_closed || epoch != _accountEpoch) return;
    // The membership request runs in parallel with pairing, never on its path.
    if (cloud != null && cloud.linked) unawaited(_verifyLogin(cloud, epoch));
    await _start();
  }

  Future<void> _verifyLogin(MiniQuarkSettings cloud, int epoch) async {
    var ok = false;
    try {
      ok = await cloud.verify();
    } catch (_) {
      // A transient network failure does not revoke the local opt-in.
    }
    if (!_closed &&
        epoch == _accountEpoch &&
        cloud.linked &&
        _verified == null) {
      setState(() => _verified = ok);
    }
  }

  Future<void> _changeCloud({bool? link, int? limit}) async {
    final cloud = widget.quark;
    if (cloud == null || _busy || _editingCloud || _closed) return;
    final current = _identity;
    final epoch = _accountEpoch;
    bool active() => !_closed && epoch == _accountEpoch && current == _identity;
    setState(() {
      _editingCloud = true;
      _error = null;
    });
    try {
      if (link == true) {
        if (!await _stillSignedIn(current)) {
          if (active()) await _run(_lostSession);
          return;
        }
        if (!active() ||
            !await cloud.prepareLogin(current) ||
            !active() ||
            !mounted) {
          return;
        }
        final page = MaterialPageRoute<bool>(
          builder: (_) => MiniQuarkLogin(verify: cloud.verify),
        );
        _loginPage = page;
        final ok = await Navigator.of(context).push(page);
        _loginPage = null;
        if (ok != true || !active()) return;
      }
      final valid = await _stillSignedIn(current);
      if (!active()) return;
      if (!valid) {
        await _run(_lostSession);
        return;
      }
      if (!await cloud.update(current, enabled: link, limitGB: limit) ||
          !active()) {
        return;
      }
      if (link != null) _verified = link;
      _host.refreshCloudAccess(revoke: link != null);
    } catch (_) {
      if (active()) _error = '夸克设置未保存，请重试。';
    } finally {
      if (active()) setState(() => _editingCloud = false);
    }
  }

  Future<bool> _stillSignedIn(String expected) async {
    final current = await _nas.call('currentSession');
    return expected.isNotEmpty && current['namespace'] == expected;
  }

  Future<void> _start() async {
    final expected = _identity;
    final valid = await _stillSignedIn(expected);
    if (_closed) return;
    if (!valid) return _lostSession();
    await _host.start(expected);
    if (_closed) return;
    final unchanged = await _stillSignedIn(expected);
    if (!_closed && !unchanged) await _lostSession();
  }

  Future<void> _checkSession() async {
    if (_closed || _busy || _checking || _identity.isEmpty) return;
    final expected = _identity;
    _checking = true;
    try {
      final valid = await _stillSignedIn(expected);
      if (!_closed && !valid && _identity == expected) {
        await _run(_lostSession);
      }
    } on PlatformException {
      // An unavailable platform channel is distinct from a confirmed logout.
    } finally {
      _checking = false;
    }
  }

  Future<void> _lostSession() async {
    await _host.stop();
    if (_closed) return;
    _clearAccount();
    _error = 'NAS 账号已变化，请重新登录。';
  }

  void _clearAccount() {
    _accountEpoch++;
    _editingCloud = false;
    _verified = null;
    widget.quark?.suspend();
    final page = _loginPage;
    if (page != null && page.isActive) Navigator.of(context).removeRoute(page);
    _loginPage = null;
    _identity = _nas.namespace = _name = '';
    _retry = false;
    _username.clear();
    _password.clear();
  }

  Future<void> _logout() async {
    await _host.stop();
    if (_closed) return;
    // Native forget invalidates the session and removes both Keychain records.
    try {
      await _nas.call('forget');
      if (!_closed) _clearAccount();
    } on PlatformException {
      if (!_closed) {
        _clearAccount();
        _retry = true;
        _error = '服务已停止，请解锁钥匙串后重试忘记账号。';
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff11151a),
    body: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -1.1),
          radius: 1.25,
          colors: [Color(0xff173441), Color(0xff11151a)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 450),
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 22,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.connected_tv_rounded,
                      size: 48,
                      color: Color(0xff90dded),
                    ),
                    const SizedBox(height: 14),
                    if (_restoring) ...[
                      const Text('正在连接 NAS', style: _heading),
                      const SizedBox(height: 18),
                      const CupertinoActivityIndicator(),
                    ] else if (_identity.isEmpty)
                      ..._loginForm()
                    else
                      ListenableBuilder(
                        listenable: _host,
                        builder: (_, _) => _status(),
                      ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Color(0xffffb5aa)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  static const _heading = TextStyle(fontSize: 25, fontWeight: FontWeight.w600);
  static const _muted = TextStyle(color: Color(0xffb4c1ca), fontSize: 13);

  List<Widget> _loginForm() => [
    const Text('家庭影音服务器', style: _heading),
    const SizedBox(height: 6),
    const Text('用与电视相同的 NAS 账号登录，自动配对。', style: _muted),
    const SizedBox(height: 24),
    TextField(
      controller: _address,
      enabled: !_busy,
      decoration: const InputDecoration(labelText: 'NAS 地址或 UGlink 别名'),
      autocorrect: false,
      textInputAction: TextInputAction.next,
    ),
    const SizedBox(height: 10),
    TextField(
      controller: _username,
      enabled: !_busy,
      decoration: const InputDecoration(labelText: 'NAS 账号'),
      autocorrect: false,
      textInputAction: TextInputAction.next,
    ),
    const SizedBox(height: 10),
    TextField(
      controller: _password,
      enabled: !_busy,
      decoration: const InputDecoration(labelText: '密码'),
      autocorrect: false,
      obscureText: true,
      enableSuggestions: false,
      onSubmitted: (_) => _run(_login),
    ),
    const SizedBox(height: 18),
    Row(
      children: [
        Expanded(
          child: FilledButton(
            onPressed: _busy ? null : () => _run(_login),
            child: _busy
                ? const CupertinoActivityIndicator()
                : const Text('登录'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton(
            onPressed: _busy ? null : () => _run(_scan),
            child: const Text('扫码登录'),
          ),
        ),
      ],
    ),
    if (_retry)
      Wrap(
        children: [
          TextButton(
            onPressed: _busy ? null : () => _run(_restore),
            child: const Text('重新连接'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _run(_logout),
            child: const Text('忘记账号'),
          ),
        ],
      ),
    const SizedBox(height: 10),
    const Text('登录凭据保存在此 Mac 的钥匙串中。', style: _muted),
  ];

  Widget _status() {
    final running = _host.running;
    final title = _host.playingTitle?.trim();
    return Column(
      children: [
        Text(_host.status, style: _heading, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          !running
              ? '恢复服务后，电视会自动重新连接。'
              : _host.televisionCount == 0
              ? '在同一局域网的电视上打开 NAKU，登录相同 NAS 账号。'
              : '关闭窗口后，电视仍可继续播放。',
          textAlign: TextAlign.center,
          style: _muted,
        ),
        const SizedBox(height: 24),
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0x0dffffff),
            border: Border.all(color: const Color(0x16ffffff)),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              _row(Icons.storage_rounded, 'NAS', '${_username.text} · $_name'),
              const Divider(
                height: 1,
                indent: 50,
                endIndent: 16,
                color: Color(0x18ffffff),
              ),
              _row(Icons.tv_rounded, '已连接电视', '${_host.televisionCount} 台'),
              if (widget.quark case final cloud?) ...[
                const Divider(
                  height: 1,
                  indent: 50,
                  endIndent: 16,
                  color: Color(0x18ffffff),
                ),
                _quarkRow(cloud),
              ],
              const Divider(
                height: 1,
                indent: 50,
                endIndent: 16,
                color: Color(0x18ffffff),
              ),
              _row(
                Icons.play_circle_outline_rounded,
                '正在播放',
                _host.streamCount == 0
                    ? '暂无'
                    : _host.streamCount == 1 &&
                          title != null &&
                          title.isNotEmpty
                    ? title
                    : '${_host.streamCount} 路视频',
              ),
              if (_host.readout case final info?)
                _row(Icons.bolt_rounded, '连续预读', info),
            ],
          ),
        ),
        const SizedBox(height: 22),
        FilledButton.tonal(
          onPressed: _busy || _editingCloud
              ? null
              : () => _run(running ? _host.stop : _start),
          child: _busy
              ? const CupertinoActivityIndicator()
              : Text(running ? '暂停服务' : '恢复服务'),
        ),
        TextButton(
          onPressed: _busy || _editingCloud ? null : () => _run(_logout),
          child: const Text('退出 NAS 账号'),
        ),
      ],
    );
  }

  Widget _quarkRow(MiniQuarkSettings cloud) {
    final busy = _busy || _editingCloud;
    final state = !cloud.available
        ? '缺少搜索组件'
        : !cloud.linked
        ? '未关联'
        : switch (_verified) {
            true => '已登录',
            false => '待确认',
            null => '验证中…',
          };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
      child: Row(
        children: [
          const Icon(Icons.cloud_outlined, size: 18, color: Color(0xffadc2cb)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('夸克原画', style: _muted),
                Text(state, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
          if (cloud.available && !cloud.linked)
            FilledButton.tonal(
              onPressed: busy ? null : () => _changeCloud(link: true),
              child: const Text('登录夸克'),
            ),
          if (cloud.linked) ...[
            PopupMenuButton<int>(
              key: const ValueKey('mini-quark-limit'),
              tooltip: '单片或单集大小上限。较大的原画需要更高的持续网速。',
              enabled: !busy,
              initialValue: cloud.limit,
              onSelected: (value) {
                if (value != cloud.limit) unawaited(_changeCloud(limit: value));
              },
              itemBuilder: (_) => [
                const PopupMenuItem<int>(
                  enabled: false,
                  child: Text('单片或单集上限'),
                ),
                for (final gb in CinemaQuarkDrive.limitsGB)
                  PopupMenuItem<int>(
                    value: gb,
                    child: Text(
                      gb == CinemaQuarkDrive.defaultLimitGB
                          ? '$gb GB（默认）'
                          : '$gb GB',
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Text('${cloud.limit} GB'),
                    const Icon(Icons.expand_more_rounded, size: 18),
                  ],
                ),
              ),
            ),
            if (_verified == false)
              TextButton(
                onPressed: busy ? null : () => _changeCloud(link: true),
                child: const Text('重新登录'),
              ),
            TextButton(
              onPressed: busy ? null : () => _changeCloud(link: false),
              child: const Text('断开'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(IconData icon, String label, String value) => Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      children: [
        Icon(icon, size: 18, color: const Color(0xffadc2cb)),
        const SizedBox(width: 12),
        Text(label, style: _muted),
        const SizedBox(width: 16),
        Expanded(
          child: Tooltip(
            message: value,
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    ),
  );
}
