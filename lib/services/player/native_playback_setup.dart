import 'dart:io';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:media_kit/media_kit.dart';
import 'windows_playback_policy.dart';
import 'package:kazumi/features/cinema/cinema_playback_buffer.dart';

/// Native and Dart downloads must use the same explicit connection choice.
/// An explicit direct policy applies only to this playback instance.
Future<void> configureNativePlayback(
  NativePlayer player,
  Uri media, {
  required bool Function() isCurrent,
  bool diskCache = true,
  int? bufferBytes,
  double playbackRate = 1,
  bool automaticRoute = false,
  CinemaMediaRoutingPolicy routingPolicy = CinemaMediaRoutingPolicy.configured,
  Map<String, String> mediaHeaders = const {},
}) async {
  final config = NetworkConfig.forMedia();
  final router = CinemaMediaRouter.instance;
  final loopback = const ['localhost', '127.0.0.1', '::1'].contains(media.host);
  final directOnly = routingPolicy == CinemaMediaRoutingPolicy.directOnly;
  final automatic = !directOnly && automaticRoute && router.active
      ? await router.select(media, mediaHeaders)
      : null;
  if (!isCurrent()) return;
  final properties = <String, String>{
    'http-proxy': loopback || directOnly
        ? ''
        : automatic != null
        ? automatic.proxy?.toString() ?? ''
        : config.proxyForUri(media)?.toString() ?? '',
    // An HLS loopback request can include the bounded network-path comparison.
    'network-timeout':
        !directOnly && automaticRoute && loopback && router.active
        ? '30'
        : '10',
    'tls-verify': 'yes',
    if (Platform.isMacOS) 'tls-ca-file': '/etc/ssl/cert.pem',
    // The movie player has no disk-cache directory. RAM cache remains bounded
    // by PlayerConfiguration.bufferSize; don't repeatedly try an invalid file.
    if (!diskCache) 'cache-on-disk': 'no',
    'vd-lavc-software-fallback': '3',
    if (Platform.isWindows && bufferBytes != null)
      ...windowsPlaybackProperties(bufferBytes),
    if (bufferBytes != null)
      ...CinemaPlaybackBufferPolicy(playbackRate).nativeProperties(bufferBytes),
  };
  for (final entry in properties.entries) {
    if (!isCurrent()) return;
    await player.setProperty(entry.key, entry.value);
  }
}

/// Random seeks in a local swarm may need a fresh remote piece. The player's
/// separate first-frame deadline still owns startup and edition failover.
Future<void> configureLocalOriginalPlayback(NativePlayer player) async {
  await player.setProperty('http-proxy', '');
  await player.setProperty('network-timeout', '90');
  // The engine has primed a contiguous range. Present a first frame while
  // read-ahead continues; normal underrun buffering resumes during playback.
  await player.setProperty('cache-pause-initial', 'no');
  // Refill a little further after a real underrun to avoid rapid stall/resume
  // cycles. The separate initial policy still starts at the first frame.
  await player.setProperty('cache-pause-wait', '2');
  await player.setProperty('slang', 'zh-Hans,zh-CN,zh,chi,zho,zh-Hant,zh-TW');
}

enum PlaybackFailureKind { network, format }

PlaybackFailureKind? playbackFailureKind(String message) {
  if (RegExp(
    r'handshake|connection (?:reset|refused|timed out)|'
    r'failed to open (?:segment|key)|unable to open resource|'
    r'HTTP error (?:4\d\d|5\d\d)|server returned (?:4\d\d|5\d\d)',
    caseSensitive: false,
  ).hasMatch(message)) {
    return PlaybackFailureKind.network;
  }
  if (RegExp(
    r'Failed to recognize file format|Failed to open|Nothing to play|'
    r'No video or audio streams selected',
    caseSensitive: false,
  ).hasMatch(message)) {
    return PlaybackFailureKind.format;
  }
  // A hardware decoder's fallback warning is not a terminal media failure.
  return null;
}
