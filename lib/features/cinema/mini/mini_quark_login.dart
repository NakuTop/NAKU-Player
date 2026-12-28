import 'package:flutter/material.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

import '../cinema_cloud_quark.dart';
import 'mini_quark_settings.dart';

/// Use the server's own persistent WKWebView store. The page never exports
/// cookies or injects application scripts into the provider's sign-in flow.
class MiniQuarkLogin extends StatefulWidget {
  const MiniQuarkLogin({super.key, required this.verify});
  final Future<bool> Function() verify;

  @override
  State<MiniQuarkLogin> createState() => _MiniQuarkLoginState();
}

class _MiniQuarkLoginState extends State<MiniQuarkLogin> {
  bool _checking = false, _failed = false;
  String? _message;
  int _attempt = 0;
  late PlatformInAppWebViewWidget? _page = _createPage();

  PlatformInAppWebViewWidget? _createPage() {
    if (InAppWebViewPlatform.instance == null) return null;
    final attempt = ++_attempt;
    void failed() {
      if (mounted && attempt == _attempt) setState(() => _failed = true);
    }

    return PlatformInAppWebViewWidget(
      PlatformInAppWebViewWidgetCreationParams(
        key: ValueKey(attempt),
        initialUrlRequest: URLRequest(url: WebUri(CinemaQuarkDrive.view)),
        initialSettings: InAppWebViewSettings(
          incognito: false,
          isInspectable: false,
          javaScriptCanOpenWindowsAutomatically: false,
          mediaPlaybackRequiresUserGesture: true,
          useShouldOverrideUrlLoading: true,
        ),
        shouldOverrideUrlLoading: (_, action) async {
          final url = action.request.url;
          if (!action.isForMainFrame) return NavigationActionPolicy.ALLOW;
          return url != null &&
                  url.scheme == 'https' &&
                  url.userInfo.isEmpty &&
                  url.port == 443 &&
                  MiniQuarkSettings.ownsDomain(url.host)
              ? NavigationActionPolicy.ALLOW
              : NavigationActionPolicy.CANCEL;
        },
        onReceivedError: (_, request, error) {
          if (request.isForMainFrame == true &&
              error.type != WebResourceErrorType.CANCELLED) {
            failed();
          }
        },
        onReceivedHttpError: (_, request, _) {
          if (request.isForMainFrame == true) failed();
        },
      ),
    );
  }

  Future<void> _finish() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _message = null;
    });
    var ok = false;
    try {
      ok = await widget.verify();
    } catch (_) {
      // A provider error must not authorize an unverified session.
    }
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _checking = false;
        _message = '未确认登录，请在夸克页面登录后重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: BackButton(onPressed: () => Navigator.pop(context, false)),
      title: const Text('夸克网盘'),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton(
            onPressed: _checking ? null : _finish,
            child: Text(_checking ? '验证中…' : '完成登录'),
          ),
        ),
      ],
    ),
    body: Column(
      children: [
        if (_message != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: _failed || _page == null
              ? Center(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重新加载登录页'),
                    onPressed: () => setState(() {
                      _failed = false;
                      _message = null;
                      _page = _createPage();
                    }),
                  ),
                )
              : _page!.build(context),
        ),
      ],
    ),
  );
}
