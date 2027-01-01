import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import '../cinema_tv_media_policy.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../cinema_cloud_index.dart';
import '../cinema_cloud_quark.dart' show QuarkFile;
import '../cinema_original_match.dart';
import 'mini_wire.dart';
import 'mini_recent_files.dart';

/// One client per pairing epoch. It has no Quark cookie, download URL or
/// access to Mac files. The opaque ticket is sent only in /mini/open.
class MiniCloudClient extends CinemaCloudIndex {
  // The Mini may publish another verified file until its 24 s query ends.
  // Allow one more polling interval for delivery of that last response.
  static const searchBudget = Duration(seconds: 25);

  MiniCloudClient(this._auth, this._host, this._epoch, {this.supportsOtherQualities = false})
    : super.quark(const CinemaCloudConfig(bundled: true, quark: true));
  @override
  final bool supportsOtherQualities;
  final MiniAuth _auth;
  final Uri _host;
  final String _epoch;
  final recent = MiniRecentFiles();
  @override
  List<OriginalEdition> recentMatches(OriginalWork work) =>
      _active ? recent.recall(work) : const [];
  bool _active = true;
  void invalidate() {
    recent.clear();
    _active = false;
    revision++;
  }

  // Only the verified online English fallback uses this callback. User
  // files, filenames, credentials and provider URLs aren't included.
  Future<List<String>?> _translate(
    String ticket,
    String hash,
    List<String> lines,
  ) async {
    if (!_active || utf8.encode(jsonEncode(lines)).length > 42000) return null;
    final client = miniHttp();
    try {
      final response = await _auth
          .send(client, _host, '/mini/translate', {
            'ticket': ticket,
            'hash': hash,
            'epoch': _epoch,
            'session': miniId(),
            'lines': lines,
          })
          .timeout(const Duration(seconds: 22));
      final result = response['lines'];
      if (!_active ||
          response['ok'] != true ||
          result is! List ||
          result.length != lines.length ||
          result.any((v) => v is! String))
        return null;
      return result.cast<String>();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<({String name, String text})?> _subtitle(
    String ticket,
    String hash,
  ) async {
    if (!_active) return null;
    final client = miniHttp();
    final bytes = BytesBuilder(copy: false);
    final watch = Stopwatch()..start();
    final session = miniId();
    String? format;
    int? length;
    try {
      while (_active && watch.elapsed.inSeconds < 14) {
        final page = await _auth
            .send(client, _host, '/mini/caption', {
              'ticket': ticket,
              'hash': hash,
              'epoch': _epoch,
              'session': session,
              'offset': bytes.length,
            })
            .timeout(Duration(seconds: bytes.isEmpty ? 10 : 3));
        if (!_active || page['ok'] != true) return null;
        length ??= page['length'] as int;
        format ??= page['format'] as String;
        if (length != page['length'] ||
            length <= 0 ||
            length > 2097152 ||
            format != page['format'] ||
            !const {'srt', 'vtt', 'ssa', 'ass'}.contains(format))
          return null;
        final chunk = base64.decode(page['data'] as String);
        if (chunk.isEmpty ||
            bytes.length + chunk.length > length ||
            (chunk.length != 24576 && bytes.length + chunk.length != length))
          return null;
        bytes.add(chunk);
        if (bytes.length == length) {
          return (
            name: 'subtitle.zh.$format',
            text: utf8.decode(bytes.takeBytes()),
          );
        }
      }
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
    return null;
  }

  @override
  Future<void> search(
    OriginalWork work,
    void Function(OriginalEdition) found, {
    required bool Function() current,
    void Function(CloudShare)? share,
    void Function()? updated,
    void Function(String)? unavailable,
    bool explicit = false,
    bool supplemental = false,
    Iterable<CloudShare> directories = const [],
  }) async {
    if (!_active || !current() ||
        supplemental && (!explicit || !supportsOtherQualities || work.show != null)) return;
    final client = miniHttp();
    final session = miniId();
    final watch = Stopwatch()..start();
    bool live() => _active && current() && watch.elapsed < searchBudget;
    var cursor = 0, polls = 0, retries = 0;
    String? failure;
    Future<MiniMap> call({bool first = false, bool stop = false}) => _auth
        .send(client, _host, '/mini/quark', {
          'epoch': _epoch,
          'session': session,
          'cursor': cursor,
          if (supplemental) 'otherQualities': true,
          if (first) 'work': miniWork(work),
          if (first) 'limits': CinemaTVMediaEnvironment.instance.playbackLimits,
          if (first)
            'dolbyVision':
                CinemaTVMediaEnvironment.instance.supportsDolbyVision,
          if (stop) 'stop': true,
        })
        .timeout(const Duration(seconds: 4));
    var first = true, done = false;
    try {
      while (live() && !done) {
        late final MiniMap response;
        try {
          response = await call(first: first);
        } catch (error) {
          // A poll is idempotent for the same peer, session and cursor.
          if (!live() ||
              retries >= 2 ||
              error is! TimeoutException &&
                  error is! SocketException &&
                  !(error is MiniReplyError &&
                      const {408, 502, 503, 504}.contains(error.status))) {
            rethrow;
          }
          retries++;
          await Future<void>.delayed(Duration(milliseconds: 125 * retries));
          continue;
        }
        polls++;
        first = false;
        // Accept a final in-flight response, but never publish across episodes.
        if (!_active || !current()) return;
        done = response['done'] == true;
        if (supplemental != (response['otherQualities'] == true)) {
          if (done && (response['files'] as List).isEmpty) return;
          throw const FormatException();
        }
        if (done && response['status'] is String) {
          final reason = response['status'] as String;
          if (const {
            'login',
            'timeout',
            'unavailable',
            'color',
            'denied',
            'empty',
          }.contains(reason)) {
            failure = reason;
            if (reason == 'login') recent.clear();
            if (!supplemental && (reason == 'denied' || reason == 'color')) {
              for (final hit in recent.recall(work)) {
                recent.discard(hit.online?.miniTicket);
              }
            }
            if (reason != 'empty')
              unavailable?.call(switch (reason) {
                'login' => '夸克登录已失效',
                'color' => '没有兼容当前屏幕的原画',
                'denied' => '夸克未允许读取',
                _ => 'Mac mini',
              });
          }
        }
        final rows = response['files'] as List;
        final hint = response['directorySize'];
        if (done && !supplemental && !work.series && cursor == 0 &&
            rows.isEmpty && hint is String && validMiniResolution(hint, true) &&
            !validMiniResolution(hint, false)) {
          final dims = hint.split('×').map(int.parse).toList();
          // Only the dimensions cross the wire. This synthetic listing
          // cannot be passed to the resolver as a share URL.
          share?.call(CloudShare('夸克', '', Uri.parse('mini-media:directory'), '')
            ..lower = QuarkFile('', 0, dims.first, dims.last));
        }
        if (rows.length > 6) throw const FormatException();
        for (final row in rows) {
          final hash = row['hash'], size = row['size'], ticket = row['ticket'];
          if (!miniValidId(ticket) ||
              hash is! String ||
              !RegExp(r'^web-[a-f0-9]{64}$').hasMatch(hash) ||
              size is! int ||
              size <= 0 ||
              size >= 120000000000) {
            throw const FormatException();
          }
          final resolution = row['resolution'] as String? ?? '';
          final part = row['part'];
          if (supplemental != (row['otherQualities'] == true) ||
              part != null && (!supplemental || part != 1 && part != 2) ||
              (supplemental || resolution.isNotEmpty) &&
                  (row['verified'] != true || !validMiniResolution(resolution, supplemental))) {
            throw const FormatException();
          }
          final episodes = (response['episodes'] as List?)
              ?.whereType<int>()
              .toSet();
          final range =
              work.series &&
                  episodes != null &&
                  episodes.length > 1 &&
                  episodes.contains(work.episode)
              ? ' · 目录 ${episodes.length} 集'
              : '';
          final edition = OriginalEdition(
            hash: hash,
            name: '夸克原画$range',
            size: size,
            pack: false,
            seeds: 0,
            magnet: '',
            subtitleHint: row['subs'] == true,
            online: OriginalOnline(
              OriginalTransport.cloud,
              Uri(scheme: 'mini-media', path: hash),
              source: '夸克',
              miniTicket: ticket as String,
              miniVerified: row['verified'] == true,
              miniRequiresConversion: row['conversion'] == true,
              miniResolution: resolution,
              miniPart: part as int?,
              miniSupplemental: supplemental,
              miniTranslation: row['translate'] == true
                  ? (lines) => _translate(ticket, hash, lines)
                  : null,
              miniSubtitle: row['sidecar'] == true
                  ? () => _subtitle(ticket, hash)
                  : null,
              miniRank:
                  (row['slow'] == true ? 2 : 0) +
                  (row['verified'] == true ? 0 : 1),
            ),
          );
          if (!supplemental) recent.remember(work, edition);
          found(edition);
          cursor++;
        }
      }
    } catch (error) {
      failure = error is TimeoutException
          ? 'timeout'
          : error is SocketException
          ? 'network'
          : error is MiniReplyError
          ? 'service-${error.status}'
          : error is HttpException
          ? 'service'
          : 'invalid';
      if (_active && current()) unavailable?.call('Mac mini');
    } finally {
      if (!done && _active && current() && cursor == 0 && failure == null) {
        failure = 'timeout';
        unavailable?.call('Mac mini');
      }
      final status =
          failure ??
          (done
              ? 'done'
              : !_active
              ? 'disconnected'
              : !current()
              ? 'cancelled'
              : 'timeout');
      debugPrint(
        'NAKU-TV Mini search status=$status ms=${watch.elapsedMilliseconds} '
        'polls=$polls retries=$retries files=$cursor names=${work.names.length} '
        'years=${work.years.length} series=${work.series}',
      );
      if (!done && !first && _active) {
        try {
          await call(stop: true).timeout(const Duration(milliseconds: 450));
        } catch (_) {}
      }
      client.close(force: true);
    }
  }
}

bool validMiniResolution(String value, bool supplemental) {
  if (!RegExp(r'^[1-9]\d{2,3}×[1-9]\d{2,3}$').hasMatch(value)) return false;
  final dimensions = value.split('×');
  final width = int.parse(dimensions.first), height = int.parse(dimensions.last);
  return width >= 240 && height >= 144 && width <= 8192 && height <= 4320 &&
      (supplemental || QuarkFile.isOriginalFrame(width, height));
}
