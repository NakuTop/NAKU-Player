import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_tv_focus.dart';

// Decoders often split Mandarin into single-character tokens. Preserve spaces
// inside Latin titles and don't strip titles that happen to contain "搜索".
String cinemaTVVoiceTitle(String raw) {
  final text = raw
      .trim()
      .replaceAll(RegExp(r'[\s，。！？!?,.]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ');
  final compact = text.replaceAllMapped(
    RegExp(r'([\u3400-\u9fff]) (?=[\u3400-\u9fff])'),
    (m) => m[1]!,
  );
  final stripped = compact
      .replaceFirst(
        RegExp(r'^(?:请)?(?:帮我|给我)(?:搜一下|搜索一下|搜索|查找|找一下|播放|搜)|^(?:我想看|搜索一下)'),
        '',
      )
      .trim();
  return stripped.isEmpty ? compact : stripped;
}

enum CinemaTVVoiceExit { keyboard, phone }

Future<Object?> cinemaTVVoicePrompt(BuildContext context) async {
  final route = DialogRoute<Object>(
    context: context,
    builder: (_) => const _VoicePrompt(),
  );
  final result = await Navigator.of(context, rootNavigator: true).push(route);
  // Retain channel ownership through removal of the old overlay. A very quick
  // second press must not lose its handler or be cancelled by an old dispose.
  await route.completed;
  return result;
}

class _VoicePrompt extends StatefulWidget {
  const _VoicePrompt();
  @override
  State<_VoicePrompt> createState() => _VoicePromptState();
}

class _VoicePromptState extends State<_VoicePrompt> {
  static const _bridge = MethodChannel('naku/tv_voice');
  String _state = 'preparing', _partial = '';
  String? _failure;
  int _serial = 0;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _bridge.setMethodCallHandler(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closed && ModalRoute.of(context)?.isCurrent == true) {
        _listen();
      }
    });
  }

  Future<void> _update(MethodCall event) async {
    if (!mounted || _closed || _failure != null || event.arguments is! String) {
      return;
    }
    final text = event.arguments as String;
    if (event.method == 'state' && text != _state) {
      setState(() => _state = text);
    } else if (event.method == 'partial' && text != _partial) {
      setState(() => _partial = text);
    }
  }

  Future<void> _cancel() async {
    try {
      await _bridge.invokeMethod<void>('cancel');
    } on PlatformException {
      // A detached activity has already released its recorder.
    } on MissingPluginException {
      // Tests and devices without a recognition provider.
    }
  }

  Future<void> _listen() async {
    final id = ++_serial;
    setState(() {
      _failure = null;
      _state = 'preparing';
      _partial = '';
    });
    String? value;
    String? error;
    try {
      value = await _bridge
          .invokeMethod<String>('listen')
          .timeout(const Duration(seconds: 40));
    } on TimeoutException {
      unawaited(_cancel());
      error = 'timeout';
    } on PlatformException catch (e) {
      error = e.code;
    } on MissingPluginException {
      error = 'unavailable';
    }
    if (!mounted ||
        _closed ||
        _serial != id ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final title = cinemaTVVoiceTitle(value ?? '');
    if (error == null) {
      _close(title.isEmpty ? null : title);
    } else {
      setState(() => _failure = error);
    }
  }

  void _close([Object? result]) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _bridge.setMethodCallHandler(null);
    if (!_closed || _failure == null) unawaited(_cancel());
    _closed = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final failed = _failure != null;
    final message = switch (_failure ?? _state) {
      'listening' => _partial.isEmpty ? '请说片名' : cinemaTVVoiceTitle(_partial),
      'recognizing' => '正在识别',
      'preparing' => '正在准备语音搜索',
      'permission' => '请在电视设置中允许使用麦克风',
      'busy' => '麦克风正被占用',
      'muted' => '麦克风没有声音，请检查电视麦克风开关',
      'input' => '电视麦克风未接通，可用手机听写',
      'model' => '离线语音模型未能加载',
      'unavailable' => '语音识别或麦克风暂不可用',
      'silence' => '没有听清片名',
      'timeout' => '语音搜索等待超时',
      _ => '语音识别暂时不可用',
    };
    return Dialog(
      backgroundColor: const Color(0xff1b1d22),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                failed ? Icons.mic_off_rounded : Icons.mic_rounded,
                size: 56,
                color: _state == 'listening' && !failed
                    ? const Color(0xffffc15e)
                    : Colors.white70,
              ),
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 26,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 26),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    autofocus: true,
                    style: CinemaTVButtons.style(),
                    onPressed: failed ? _listen : () => _close(),
                    child: Text(failed ? '再说一次' : '取消'),
                  ),
                  if (failed) ...[
                    TextButton(
                      style: CinemaTVButtons.style(),
                      onPressed: () => _close(CinemaTVVoiceExit.keyboard),
                      child: const Text('键盘输入'),
                    ),
                    TextButton(
                      style: CinemaTVButtons.style(),
                      onPressed: () => _close(CinemaTVVoiceExit.phone),
                      child: const Text('手机输入'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
