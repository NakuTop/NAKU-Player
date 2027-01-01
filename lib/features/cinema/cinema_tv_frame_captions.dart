import 'dart:async';
import 'package:flutter/foundation.dart';

/// Video pixels only. Never use this decision as an episode, language, or file
/// preference: several cuts of the same movie may share a saved SRT.
enum TVCaptionPlacement { normal, lifted, original }

class CinemaTVFrameCaptions extends ValueNotifier<TVCaptionPlacement> {
  CinemaTVFrameCaptions({required this.read, required this.mask})
    : super(TVCaptionPlacement.normal);
  final Future<Map?> Function() read;
  final void Function(bool) mask;
  final _hits = <int, ({double top, bool pair, bool strong})>{};
  Duration _next = Duration.zero, _last = Duration.zero;
  int _reports = 0;
  int _generation = 0, _misses = 0, _errors = 0;
  bool _reading = false, _closed = false, _override = false;
  bool get confirmed => _confirmed;
  bool _confirmed = false;
  bool get hidden => value == TVCaptionPlacement.original;

  // After a convincing two-line cue, short gaps often mean that the
  // external track is out of sync. Keep its reserved band and sample the
  // next cues promptly, then fall back to the low-cost idle schedule.
  bool get _pairPending =>
      _hits.values.any((h) => h.pair && h.strong) && _misses < 14;

  void _place(TVCaptionPlacement next) {
    if (_closed || value == next) return;
    if (hidden != (next == TVCaptionPlacement.original)) {
      mask(next == TVCaptionPlacement.original);
    }
    value = next;
  }

  void showAdditional(bool show) {
    if (_closed) return;
    _override = show;
    _generation++;
    _place(
      !show && _confirmed
          ? TVCaptionPlacement.original
          : TVCaptionPlacement.normal,
    );
  }

  void reset() {
    if (_closed) return;
    _generation++;
    _next = _last = Duration.zero;
    _reports = 0;
    _hits.clear();
    _confirmed = _override = false;
    _errors = _misses = 0;
    _place(TVCaptionPlacement.normal);
  }

  /// Called on playback clock events only; never acquire another decoder,
  /// keep video bytes, or sample paused, empty, or user-selected subtitles.
  void tick(
    Duration now, {
    required bool hasText,
    required bool automatic,
    required bool Function() current,
  }) {
    if (_closed) return;
    if (now < _last) {
      _generation++;
      _next = now;
    }
    _last = now;
    if (!automatic || _override) {
      if (_reading) _generation++;
      _place(TVCaptionPlacement.normal);
      return;
    }
    if (_confirmed) {
      _place(TVCaptionPlacement.original);
      return;
    }
    if (!hasText || _reading || now < _next || _errors >= 4 && _hits.isEmpty)
      return;
    _next =
        now +
        Duration(
          milliseconds: _errors >= 4
              ? 12000
              : _pairPending
              ? 600
              : _misses >= 24
              ? 15000
              : _misses >= 8
              ? 4700
              : 950,
        );
    _reading = true;
    unawaited(_sample(_generation, current));
  }

  Future<void> _sample(int ticket, bool Function() current) async {
    try {
      Map? row;
      try {
        row = await read().timeout(const Duration(milliseconds: 850));
      } catch (_) {
        // Some protected surfaces and older firmware cannot be sampled.
      }
      if (_closed || ticket != _generation || !current()) return;
      if (_reports < 3 || (_reports < 10 && row != null && row['score'] != 0)) {
        _reports++;
        debugPrint(
          "NAKU-TV captionProbe score=${row?['score']} pair=${row?['bilingual']} top=${(row?['top'] as num?)?.toStringAsFixed(3)}",
        );
      }
      if (row == null) {
        if (++_errors >= 2 && !_pairPending) _place(TVCaptionPlacement.normal);
        return;
      }
      _errors = 0;
      final score = (row['score'] as num?)?.toInt() ?? 0;
      final top = (row['top'] as num?)?.toDouble() ?? 0;
      final id = row['fingerprint'];
      if (score < 60 || top < .65 || top >= .99 || id is! int || id == 0) {
        _misses++;
        if (!_pairPending) {
          if (_misses >= 4) _place(TVCaptionPlacement.normal);
          if (_misses >= 8) _hits.clear();
        }
        return;
      }
      _place(TVCaptionPlacement.lifted);
      _misses = 0;
      if (_hits.length >= 8 && !_hits.containsKey(id)) {
        _hits.remove(_hits.keys.first);
      }
      final previous = _hits[id];
      _hits[id] = (
        top: top,
        pair: row['bilingual'] == true || previous?.pair == true,
        strong: score >= 80 || previous?.strong == true,
      );
      final consistent = _hits.values.where((h) => (h.top - top).abs() < .036);
      final pairs = consistent.where((h) => h.pair);
      final strong = consistent.where((h) => h.strong).length;
      // A fixed logo, a repeated frame, an English credit, or one subtitle
      // alone may move our text up, but must not suppress dialogue.
      if ((pairs.length >= 2 && pairs.where((h) => h.strong).length >= 2) ||
          (pairs.length >= 3 && strong >= 1) ||
          (strong >= 3 && pairs.any((h) => h.strong)) ||
          strong >= 4) {
        _confirmed = true;
        debugPrint(
          'NAKU-TV captions videoText=true distinct=${consistent.length} paired=${pairs.length}',
        );
        _place(TVCaptionPlacement.original);
      }
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    super.dispose();
  }
}
