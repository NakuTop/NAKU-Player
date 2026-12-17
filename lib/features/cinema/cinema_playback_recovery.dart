import 'package:dio/dio.dart';

enum CinemaPlaybackFailure {
  transientNetwork,
  accessDenied,
  unavailable,
  format,
  decoder,
  unknown,
}

CinemaPlaybackFailure cinemaPlaybackFailure(String message) {
  if (RegExp(
    r'\b(?:HTTP(?: error)?|server returned|status(?: code)?)[: ]+(?:401|403|444|451)\b|unauthorized|forbidden|certificate|SSL peer',
    caseSensitive: false,
  ).hasMatch(message)) {
    return CinemaPlaybackFailure.accessDenied;
  }
  if (RegExp(
    r'HTTP (?:error )?(?:404|410)|server returned (?:404|410)',
    caseSensitive: false,
  ).hasMatch(message)) {
    return CinemaPlaybackFailure.unavailable;
  }
  if (RegExp(
    r'connection (?:reset|refused|timed out)|timed? ?out|timeout|temporarily unavailable|network is unreachable|(?:HTTP (?:error )?|server returned )(?:408|429|5\d\d)|failed to open (?:segment|key)|unable to open resource',
    caseSensitive: false,
  ).hasMatch(message)) {
    return CinemaPlaybackFailure.transientNetwork;
  }
  if (RegExp(
    r'failed to recognize file format|nothing to play|no video or audio streams|invalid data',
    caseSensitive: false,
  ).hasMatch(message)) {
    return CinemaPlaybackFailure.format;
  }
  if (RegExp(
    r'failed to decode|could not open codec|decoder.*failed',
    caseSensitive: false,
  ).hasMatch(message)) {
    return CinemaPlaybackFailure.decoder;
  }
  return CinemaPlaybackFailure.unknown;
}

CinemaPlaybackFailure cinemaMedia3Failure(int? code, {int? httpStatus}) {
  if (httpStatus != null && httpStatus >= 400) {
    return cinemaPlaybackFailure('HTTP error $httpStatus');
  }
  return switch (code ?? -1) {
    2005 => CinemaPlaybackFailure.unavailable,
    2006 || 2007 => CinemaPlaybackFailure.accessDenied,
    2003 ||
    2008 ||
    4004 ||
    4005 ||
    >= 5001 && <= 5004 ||
    >= 3000 && < 4000 => CinemaPlaybackFailure.format,
    >= 4001 && <= 4006 => CinemaPlaybackFailure.decoder,
    >= 2000 && <= 2004 => CinemaPlaybackFailure.transientNetwork,
    _ => CinemaPlaybackFailure.unknown,
  };
}

CinemaPlaybackFailure cinemaPlaybackException(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    if ([401, 403, 444, 451].contains(status) ||
        error.type == DioExceptionType.badCertificate) {
      return CinemaPlaybackFailure.accessDenied;
    }
    if ([404, 410].contains(status)) return CinemaPlaybackFailure.unavailable;
    if (status == 408 ||
        status == 429 ||
        status != null && status >= 500 ||
        [
          DioExceptionType.connectionTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.connectionError,
        ].contains(error.type)) {
      return CinemaPlaybackFailure.transientNetwork;
    }
  }
  return cinemaPlaybackFailure(error.toString());
}

/// A retry budget belongs to one concrete media selection. A short successful
/// reopen does not replenish it; sustained forward progress does.
class CinemaPlaybackRecovery {
  CinemaPlaybackRecovery({DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  final _healthy = <String, ({DateTime since, DateTime last})>{};
  final _attempts = <String, ({int count, DateTime at})>{};
  Duration? retry(
    String key,
    CinemaPlaybackFailure failure, {
    int networkAttempts = 2,
    bool restartDecoder = false,
  }) {
    final limit = switch (failure) {
      CinemaPlaybackFailure.transientNetwork => networkAttempts,
      CinemaPlaybackFailure.decoder when restartDecoder => 1,
      _ => 0,
    };
    final previous = _attempts[key];
    final count = previous?.count ?? 0;
    if (count >= limit) return null;
    _healthy.remove(key);
    _attempts[key] = (count: count + 1, at: _now());
    while (_attempts.length > 64) {
      _attempts.remove(_attempts.keys.first);
    }
    return failure == CinemaPlaybackFailure.decoder
        ? Duration.zero
        : Duration(milliseconds: count == 0 ? 500 : 1500);
  }

  void progress(String key) {
    if (!_attempts.containsKey(key)) return;
    final now = _now(), previous = _healthy[key];
    final since =
        previous != null &&
            now.difference(previous.last) <= const Duration(seconds: 3)
        ? previous.since
        : now;
    _healthy[key] = (since: since, last: now);
    if (now.difference(since) >= const Duration(seconds: 30)) {
      _attempts.remove(key);
      _healthy.remove(key);
    }
  }

  void reset() {
    _attempts.clear();
    _healthy.clear();
  }
}
