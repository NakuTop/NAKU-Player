import 'dart:async';

import 'package:flutter/foundation.dart';

/// Defers speculative catalogue work for the entire player route, including
/// loading, seeking and PiP. No playback request ever acquires this gate.
class CinemaCatalogWork extends ChangeNotifier {
  static final instance = CinemaCatalogWork();
  final _owners = <Object>{};
  Completer<void>? _idle;

  bool get paused => _owners.isNotEmpty;

  void enter(Object owner) {
    if (!_owners.add(owner) || _owners.length != 1) return;
    _idle ??= Completer<void>();
    notifyListeners();
  }

  void leave(Object owner) {
    if (!_owners.remove(owner) || paused) return;
    // A replacement route may enter within this frame. Avoid waking a wall
    // full of cards during a route swap or inside Flutter's dispose pass.
    scheduleMicrotask(() {
      if (paused || _idle == null) return;
      _idle!.complete();
      _idle = null;
      notifyListeners();
    });
  }

  Future<void> whenIdle() async {
    while (_idle != null) {
      await _idle!.future;
    }
  }
}
