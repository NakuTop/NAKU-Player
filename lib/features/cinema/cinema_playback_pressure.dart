/// Session-local counter deltas. A seek, suspension or counter reset invalidates
/// the window. Never compare output against the panel's refresh rate.
class CinemaPlaybackPressure {
  Duration? _time, _position, _busySince, _sinceReset, _healthySince;
  int? _lost, _shown;
  bool reduceOverlay = false;
  bool overloaded = false;
  bool holdPrefetch = false;
  bool stable = false;
  void reset() {
    _time = _position = _busySince = _healthySince = _sinceReset = null;
    _lost = _shown = null;
    stable = overloaded = holdPrefetch = reduceOverlay = false;
  }

  void sample({
    required Duration now,
    required Duration position,
    required Duration ahead,
    required bool playing,
    required bool buffering,
    required double rate,
    required int? lost,
    required int? shown,
    required double? fps,
  }) {
    if (!playing || !rate.isFinite || rate <= 0) {
      reset();
      return;
    }
    final gap = now - (_time ?? now);
    final progress = position - (_position ?? position);
    if (gap.isNegative ||
        gap > const Duration(seconds: 6) ||
        progress.isNegative ||
        progress > gap * (rate + 1) + const Duration(seconds: 1) ||
        (lost != null && _lost != null && lost < _lost!) ||
        (shown != null && _shown != null && shown < _shown!)) {
      reset();
    }
    final drops = lost != null && _lost != null ? lost - _lost! : null;
    final frames = shown != null && _shown != null ? shown - _shown! : null;
    _time = now;
    _position = position;
    _lost = lost;
    _shown = shown;
    final thin = !ahead.isNegative && ahead < const Duration(seconds: 2) * rate;
    if (buffering || thin) {
      holdPrefetch = true;
    } else if (ahead >= const Duration(seconds: 6) * rate || ahead.isNegative) {
      holdPrefetch = false;
    }
    final expected = fps != null && fps.isFinite && fps >= 8 && fps <= 120
        ? fps * progress.inMicroseconds / 1000000
        : null;
    final body = frames != null && drops != null ? frames + drops : expected;
    final excessive =
        !buffering &&
        !thin &&
        rate <= 1.25 &&
        !ahead.isNegative &&
        gap >= const Duration(seconds: 1) &&
        progress >= const Duration(milliseconds: 500) &&
        drops != null &&
        body != null &&
        body >= 16 &&
        drops >= body * .15 &&
        (frames == null || expected == null || frames < expected * .89);
    if (excessive) {
      _healthySince = null;
      final age = now - (_busySince ??= now - gap);
      if (age >= const Duration(seconds: 4)) reduceOverlay = true;
      overloaded = age >= const Duration(seconds: 12);
    } else {
      overloaded = false;
      _busySince = null;
      if (!buffering && !thin && progress > Duration.zero) {
        if (now - (_healthySince ??= now) >= const Duration(seconds: 12)) {
          reduceOverlay = false;
        }
      } else {
        _healthySince = null;
      }
    }
    if (excessive || buffering || thin || progress <= Duration.zero) {
      _sinceReset = null;
    }
    stable = now - (_sinceReset ??= now) >= const Duration(seconds: 30);
  }
}

/// Only a mode that actually played smoothly can become a short-lived hint.
/// Limit scope to the exact release, and never override a user choice.
class CinemaMiniExperience {
  final _entries = <String, ({String mode, DateTime at})>{};
  final _attempts = <String, Set<String>>{};
  String choose(String hash, String initial, Object? setting, DateTime now) {
    if (setting != null && setting != 'auto') return initial;
    final cached = _entries[hash];
    if (cached == null ||
        now.isBefore(cached.at) ||
        now.difference(cached.at) > const Duration(hours: 3)) {
      return initial;
    }
    if (initial == 'hevc' && cached.mode == 'remux') return initial;
    return cached.mode;
  }

  bool attempt(String hash, String mode) =>
      (_attempts[hash] ??= <String>{}).add(mode);
  void beginEpisode() => _attempts.clear();
  void success(String hash, String mode, DateTime now) {
    if (!const {'direct', 'hevc', 'remux', 'hd'}.contains(mode)) return;
    _entries.remove(hash);
    if (mode == 'direct') return;
    if (_entries.length >= 32) _entries.remove(_entries.keys.first);
    _entries[hash] = (mode: mode, at: now);
  }
}

/// TV only. Buffer transitions can both occur between two watchdog samples.
/// This gate only sheds new comments; it must never change the chosen movie,
/// selected providers, saved density, or the decision to replace a stream.
class CinemaTVCommentBudget {
  Duration? _start, _lastStall, _healthy, _lastSample, _ignoreUntil;
  bool _limited = false;
  bool get limited => _limited;

  void reset() {
    _start = _lastStall = _healthy = _lastSample = _ignoreUntil = null;
    _limited = false;
  }

  void seeking(Duration now) {
    reset();
    _ignoreUntil = now + const Duration(seconds: 1);
  }

  void buffering(Duration now, bool active) {
    if (_ignoreUntil != null && now < _ignoreUntil!) return;
    if (active) {
      _start ??= now;
      return;
    }
    final start = _start;
    _start = null;
    if (start == null || now - start < const Duration(milliseconds: 350)) {
      return;
    }
    final previous = _lastStall;
    _lastStall = now;
    _healthy = null;
    if (now - start >= const Duration(seconds: 2) ||
        previous != null &&
            start >= previous &&
            start - previous <= const Duration(seconds: 12)) {
      _limited = true;
    }
  }

  // Require continuous healthy samples before restoring density. Time in a
  // menu, in sleep or paused cannot count as successful playback.
  void sample(Duration now, {required bool healthy}) {
    final last = _lastSample;
    _lastSample = now;
    if (last != null &&
        (now < last || now - last > const Duration(seconds: 6))) {
      _healthy = null;
    }
    if (_start != null || !healthy) {
      _healthy = null;
      return;
    }
    if (_limited && now - (_healthy ??= now) >= const Duration(seconds: 12)) {
      reset();
    }
  }
}
