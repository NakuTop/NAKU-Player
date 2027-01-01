import 'dart:io';
import 'package:flutter/services.dart';
import 'mini_wire.dart';

/// Keep all authentication and revocation in the existing isolate. The
/// renderer may request one GET for one exact range of an active local URL.
/// Neither the NAS ticket nor the session signing key ever leaves this side.
class MiniMediaGrants {
  static const _channel = MethodChannel('naku/mini-ranges');
  static final _live = <String, MiniMediaGrants>{};

  MiniMediaGrants({
    required this.local,
    required this.remote,
    required this.auth,
    required this.epoch,
    required this.length,
    required this.onStart,
    required this.onProgress,
  });

  final Uri local, remote;
  final MiniAuth auth;
  final String epoch;
  final int length;
  final int Function() onStart;
  final void Function(int id, int added, bool done, int code) onProgress;
  final _inFlight = <int>{};
  bool _closed = false;

  void register() {
    if (!Platform.isAndroid ||
        !const bool.fromEnvironment('NAKU_MINI_NATIVE', defaultValue: true))
      return;
    if (_live.isEmpty) _channel.setMethodCallHandler(_receive);
    _live[local.toString()] = this;
  }

  static Future<Object?> _receive(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map) return null;
    final owner = _live[args['url']];
    if (owner == null) return null;
    if (call.method == 'open') return owner.authorize(args['range']);
    if (call.method == 'bytes') {
      owner.record(args['id'], args['bytes'], args['end'], args['code']);
    }
    return null;
  }

  Map<String, Object>? authorize(Object? range) {
    if (_closed ||
        length <= 0 ||
        _inFlight.length >= 12 ||
        remote.scheme != 'http' ||
        !miniLan(remote.host) ||
        !remote.hasPort ||
        !RegExp(r'^/media/[a-f0-9]{32}/source$').hasMatch(remote.path) ||
        remote.userInfo.isNotEmpty ||
        remote.hasQuery ||
        remote.hasFragment ||
        range is! String ||
        (range.isNotEmpty &&
            !RegExp(r'^bytes=\d{1,17}-\d{0,17}$').hasMatch(range)))
      return null;
    if (range.isNotEmpty) {
      final pair = range.substring(6).split('-');
      final start = int.parse(pair.first);
      if (start >= length ||
          (pair.last.isNotEmpty && int.parse(pair.last) < start)) {
        return null;
      }
    }
    final id = onStart();
    _inFlight.add(id);
    return {
      'id': id,
      'length': length,
      'url': remote.toString(),
      'tv': auth.id,
      'proof': auth.seal(remote.path, {
        'epoch': epoch,
        'method': 'GET',
        'range': range,
      }),
    };
  }

  void record(Object? id, Object? bytes, Object? end, Object? code) {
    if (_closed ||
        id is! int ||
        !_inFlight.contains(id) ||
        bytes is! int ||
        bytes < 0 ||
        end is! bool ||
        code is! int)
      return;
    if (end) _inFlight.remove(id);
    onProgress(id, bytes, end, code);
  }

  void close() {
    _closed = true;
    _inFlight.clear();
    final key = local.toString();
    if (identical(_live[key], this)) {
      _live.remove(key);
      if (_live.isEmpty) _channel.setMethodCallHandler(null);
    }
  }
}
