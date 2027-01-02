// Local contract probe. No account, external URL, token, video file or device.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/mini/mini_client.dart';
import 'package:kazumi/features/cinema/mini/mini_host.dart';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_quark_supplement.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/mini/mini_cloud_directory.dart';
import 'features/cinema/cinema_video_metadata_test.dart'
    show metadataBox, metadataMp4;

// Exercise the production provider check without weakening its origin
// policy. The test transport can only reach the loopback fixture.
class _FixtureTransport implements HttpClient {
  _FixtureTransport(this.client, this.port);
  final HttpClient client;
  final int port;
  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    if (cloudLoopback(url)) return client.getUrl(url);
    if (url.origin != CinemaQuarkDrive.service.origin ||
        !const {'/raw/movie.mp4', '/raw/hd.mp4'}.contains(url.path)) {
      throw const FormatException();
    }
    return client.getUrl(
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (!cloudLoopback(url)) throw const FormatException();
    return client.openUrl(method, url);
  }

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  set idleTimeout(Duration value) => client.idleTimeout = value;
  @override
  set maxConnectionsPerHost(int? value) => client.maxConnectionsPerHost = value;
  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;
  @override
  set autoUncompress(bool value) => client.autoUncompress = value;
  @override
  set findProxy(String Function(Uri)? value) =>
      client.findProxy = (_) => 'DIRECT';
  @override
  void close({bool force = false}) => client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Local extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

const _actor =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _cookie = 'test-session-opaque', _grant = 'test-sig-opaque';
final _work = OriginalWork(
  names: ['Coastal Lights'],
  years: {'2024'},
  season: 1,
  episode: 2,
  episodeCount: 8,
);

class _Worker extends CinemaPanSearch {
  @override
  bool get available => true;
}

class _ObservedLookup extends OriginalLookup {
  bool get observed => hasListeners;
}

class _Season extends CinemaCloudIndex {
  _Season(this.n)
    : super.quark(
        const CinemaCloudConfig(bundled: true, quark: true),
        _Worker(),
      );
  final int n;
  int calls = 0;
  int? secondSize;
  int revisits = 0;
  bool includeDisc = false;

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
    if (!work.series) {
      share?.call(
        CloudShare(
          '夸克',
          'Coastal lights',
          Uri.https('pan.quark.cn', '/s/test'),
          '',
        )..lower = QuarkFile('unverified-name.mp4', 3200000000, 1920, 1080),
      );
      return;
    }
    expect(work.key, _work.key);
    if (supplemental) {
      expect(explicit, isTrue);
      revisits++;
      expect(directories.single.lowerHintWidth, 1920);
      expect(directories.single.files, isEmpty);
      // A provider returning a regular grant must not leak into the picker.
      found(_cloud(CinemaQuarkDrive.service, n).edition);
      found(_cloud(CinemaQuarkDrive.service, secondSize!, lower: true).edition);
      return;
    }
    calls++;
    final collection = CloudShare(
      '夸克',
      'Coastal Lights',
      Uri.https('pan.quark.cn', '/s/test'),
      '',
    );
    collection.lower = QuarkFile('low.mp4', 90000000, 1920, 1080);
    collection.seasonEpisodes.addAll([1, 2, 3, 4, 5, 6, 7, 8]);
    final edition = _cloud(CinemaQuarkDrive.service, n).edition;
    collection.mediaIds.add(edition.online!.uri);
    share?.call(collection);
    if (current() && includeDisc) {
      final disc = _cloud(CinemaQuarkDrive.service, secondSize!, disc: true).edition;
      collection.mediaIds.add(disc.online!.uri);
      found(disc);
    }
    if (current()) {
      found(_cloud(CinemaQuarkDrive.service, 40000000000).edition);
      found(edition);
    }
  }
}

OriginalSelection _wrap(OriginalEdition e) =>
    (edition: e, matches: OriginalMatches(_work, [e]));

OriginalSelection _cloud(Uri service, int n, {bool lower = false, bool disc = false}) {
  final id = Uri.parse(
    disc ? 'naku-cloud:synthetic-disc' :
    lower ? 'naku-cloud:synthetic-hd' : 'naku-cloud:synthetic',
  );
  final signed = service.replace(
    path: lower || disc ? '/raw/hd.mp4' : '/raw/movie.mp4',
    queryParameters: {'sig': _grant},
  );
  final media = CloudMedia(
    id,
    service,
    n,
    (_) async => (url: signed, length: n, version: 'v1'),
    segmented: true,
    supplemental: lower,
    bluRay1080: disc,
    verifiedSize: lower || disc ? '1920×1080' : '3840×2160',
    authorizeFirstHop: (request, uri) async {
      if (uri != signed ||
          !cloudLoopback(request.uri) ||
          request.uri.path != signed.path ||
          request.uri.query != signed.query) {
        throw const FormatException();
      }
      request.cookies.add(Cookie('mock', _cookie));
    },
  );
  return _wrap(
    OriginalEdition.fromOnline(
      disc ? 'Coastal.Lights.2024.BluRay.1080p.mp4' :
      lower ? 'Coastal.Lights.2024.1080p.mp4' : 'Coastal.Lights.2024.2160p.mp4',
      OriginalOnline(OriginalTransport.cloud, id, source: '夸克', cloud: media),
      size: n,
    ),
  );
}

void _notOnTV(String value) {
  for (final field in [
    _cookie,
    _grant,
    '/raw/movie.mp4',
    'naku-cloud:synthetic',
  ]) {
    expect(value, isNot(contains(field)));
  }
}

void main() {
  _Local();
  test(
    'Cloud grants bind the exact peer, file, setting revision and session',
    () async {
      final index = _Season(1000000000);
      final directory = MiniCloudDirectory(index);
      await directory.configure();
      final peer = Object();
      final found = await directory.query(peer, {
        'session': miniId(),
        'cursor': 0,
        'work': miniWork(_work),
      });
      final row = (found['files'] as List).single;
      final token = row['ticket'], hash = row['hash'];
      expect(directory.resolve(peer, token, hash)?.matches.work.episode, 2);
      expect(directory.resolve(Object(), token, hash), isNull);
      expect(directory.resolve(peer, token, 'different'), isNull);
      index.configure(const CinemaCloudConfig());
      expect(directory.resolve(peer, token, hash), isNull);
    },
  );
  test(
    'an only verified Mini file can warm up even with a past slow rating',
    () {
      bool eligible(
        int rank, {
        bool verified = true,
        int size = 17000000000,
        String? ticket = 'grant',
      }) {
        final edition = OriginalEdition.fromOnline(
          'Coastal.Lights.2024.2160p.mp4',
          OriginalOnline(
            OriginalTransport.cloud,
            Uri.parse('mini-media:test'),
            source: '夸克',
            miniTicket: ticket,
            miniRank: rank,
            miniVerified: verified,
          ),
          size: size,
        );
        return CinemaMiniClient.canPrepareResume(edition);
      }

      expect(eligible(0), isTrue);
      expect(eligible(2), isTrue);
      expect(eligible(1, verified: false), isFalse);
      expect(eligible(2, verified: false), isFalse);
      expect(eligible(2, size: 33000000000), isFalse);
      expect(eligible(0, ticket: null), isFalse);
    },
  );

  test('skip returns before slower cloud results', () async {
    final lookup = _ObservedLookup();
    lookup.attachTVCloud(_Season(1000000000));
    final skipped = Completer<void>();
    final attempt = lookup.firstTVCloud(skip: skipped.future);
    skipped.complete();
    expect(await attempt.timeout(const Duration(milliseconds: 100)), isNull);
    expect(lookup.observed, false);
    lookup.dispose();
  });
  test(
    'v1 selection omits the private grant but cannot represent a cloud edition',
    () {
      final edition = _cloud(Uri.http('127.0.0.1:12345'), 9000000000);
      final input = miniSelection(edition);
      _notOnTV(jsonEncode(input));
      expect(edition.edition.hash, startsWith('web-'));
      expect(() => miniReadSelection(input), throwsFormatException);
    },
  );
  test(
    'TV queries the paired Quark season, checks grants and reads exact video bytes after reopening',
    () async {
      // MP4 track header and patterned bytes exercise byte accuracy, not decoding.
      final b = BytesBuilder(copy: false)
        ..add(metadataBox('ftyp', 'qt  0000'.codeUnits))
        ..add(metadataMp4(width: 3840, height: 2160, codec: 'hvc1'))
        ..add(
          metadataBox(
            'mdat',
            Uint8List.fromList(
              List<int>.generate(6 << 20, (i) => (i * 71 + i ~/ 101) % 251),
            ),
          ),
        );
      final clip = Platform.environment['NAKU_MINI_TEST_CLIP'];
      final bytes = clip == null
          ? b.takeBytes()
          : await File(clip).readAsBytes();
      final hdClip = Platform.environment['NAKU_MINI_TEST_HD'];
      final hdBytes = hdClip == null
          ? (BytesBuilder(copy: false)
                  ..add(metadataBox('ftyp', 'qt  0000'.codeUnits))
                  ..add(metadataMp4(width: 1920, height: 1080, codec: 'avc1'))
                  ..add(metadataBox('mdat', Uint8List(4 << 20))))
                .takeBytes()
          : await File(hdClip).readAsBytes();
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      int reads = 0, rejected = 0;
      origin.listen((r) async {
        final range = RegExp(
          r'^bytes=(\d+)-(\d+)$',
        ).firstMatch(r.headers.value('range') ?? '');
        if (r.method != 'GET' ||
            range == null ||
            r.uri.queryParameters['sig'] != _grant ||
            !r.cookies.any((c) => c.name == 'mock' && c.value == _cookie)) {
          rejected++;
          r.response.statusCode = 403;
          await r.response.close();
          return;
        }
        reads++;
        final payload = r.uri.path == '/raw/hd.mp4' ? hdBytes : bytes;
        final start = int.parse(range[1]!), end = int.parse(range[2]!) + 1;
        try {
          r.response
            ..statusCode = 206
            ..headers.set('etag', '"v1"')
            ..headers.set('set-cookie', 'hidden=$_cookie')
            ..headers.set('x-signed-url', _grant)
            ..headers.set(
              'content-range',
              'bytes $start-${end - 1}/${payload.length}',
            )
            ..contentLength = end - start
            ..add(Uint8List.sublistView(payload, start, end));
          await r.response.close();
        } on IOException {
          /* header probes can finish early */
        }
      });
      final id = miniId(), key = miniId();
      final tv = CinemaMiniClient(loopback: true)..bind(id, _actor, key);
      final discovery = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => discovery.close(force: true));
      discovery.listen((r) async {
        await miniServe(r, () => tv.attach(r, () async => true));
      });
      var opened = 0;
      final index = _Season(bytes.length)..secondSize = hdBytes.length;
      const helper = String.fromEnvironment('NAKU_MINI_FFMPEG');
      final host = MiniHostController(
        ffmpeg: helper.isEmpty ? null : helper,
        cloudIndex: index,
        loopback: true,
        nas: CinemaNASClient(
          invoke: (name, args) async {
            if (name != 'castSecret' ||
                args?['id'] != id ||
                args?['namespace'] != _actor) {
              throw StateError('unexpected method');
            }
            return {
              'namespace': _actor,
              'secret': key,
              'expires': miniNow + 60000,
            };
          },
        ),
        openMedia: (selection, cancel, stage) async {
          // Only the remote provider is replaced by an HTTP fixture.
          // Both Mini protocol hops and openPlayable are real.
          expect(
            selection.edition.online?.cloud?.service,
            CinemaQuarkDrive.service,
          );
          final lower = selection.edition.online!.supplemental || selection.edition.bluRay1080;
          final length = lower ? hdBytes.length : bytes.length;
          expect(selection.edition.size, length);
          if (selection.matches.work.key != _work.key) {
            throw const FormatException();
          }
          opened++;
          final ready = await CinemaOriginalEngine.instance.openPlayable(
            selection,
            cancel: cancel,
            measurePayload: true,
            allowSlow: true,
            acceptsVideo: (v) => miniAcceptsFrame(selection.edition, v.width, v.height),
            onStage: stage,
          );
          return ready.stream;
        },
      );
      final player = miniHttp();
      addTearDown(() async {
        player.close(force: true);
        tv.dispose();
        await host.stop();
        host.dispose();
      });
      final parent = Zone.current;
      await HttpOverrides.runZoned(
        () => host.start(_actor),
        createHttpClient: (ctx) => _FixtureTransport(
          parent.run(() => HttpClient(context: ctx)),
          origin.port,
        ),
      );
      host.discover({'host': '127.0.0.1', 'port': discovery.port, 'id': id});
      for (
        int i = 0;
        i < 300 && (!tv.connected || host.televisionCount == 0);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(tv.connected, true);
      expect(tv.serverVersion, const String.fromEnvironment('NAKU_MINI_VERSION', defaultValue: '6.1.5'));
      expect(tv.cloud('local'), isNull);
      final drive = tv.cloud('auto')!;
      OriginalSelection? first;
      for (int pass = 0; pass < 2; pass++) {
        final candidates = <OriginalEdition>[];
        await drive.search(_work, candidates.add, current: () => true);
        final edition = candidates.single;
        expect(edition.name, contains('8 集'));
        _notOnTV(jsonEncode(miniSelection(_wrap(edition))));
        expect(edition.online!.cloud, isNull);
        expect(edition.online!.miniTicket, isNotNull);
        if (first != null) {
          expect(
            edition.online!.miniTicket,
            isNot(first.edition.online!.miniTicket),
          );
        }
        first ??= _wrap(edition);
        const resume = Duration(seconds: 1);
        if (pass == 1) {
          final before = opened;
          final detail = Object();
          tv.preparePlayback(_wrap(edition), resume, owner: detail);
          tv.cancelPreview(owner: Object());
          tv.prepareResume(_wrap(edition), resume);
          tv.cancelPreview(owner: detail);
          for (int i = 0; i < 100 && opened == before; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(
            opened,
            before + 1,
            reason: 'focus opens one verified original',
          );
        }
        final clock = Stopwatch()..start();
        final media = (await tv.open(
          _wrap(edition),
          CancelToken(),
          (_) {},
          mode: 'direct',
          pinned: pass == 1,
          position: pass == 1 ? resume : Duration.zero,
        ))!;
        expect(media.url.host, '127.0.0.1');
        expect(media.url.port, isNot(origin.port));
        expect(media.url.query, isEmpty);
        expect(media.startup?.confirmed4K, true);
        expect(media.headers, isEmpty);
        if (pass == 0) {
          const channel = MethodChannel('naku/subtitle-tools');
          var translations = 0;
          final bus =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          addTearDown(() => bus.setMockMethodCallHandler(channel, null));
          bus.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'canTranslateEnglishCaptions') return true;
            expect(call.method, 'translateEnglishCaptions');
            expect(call.arguments, ['Look up.']);
            if (++translations == 1)
              throw PlatformException(code: 'translation');
            return ['抬头看。'];
          });
          final translate = edition.online!.miniTranslation!;
          expect(await translate(['Look up.']), ['抬头看。']);
          expect(translations, 2);
        }
        _notOnTV('${media.url} ${media.headers} ${media.file.path}');
        for (final start in [0, bytes.length - 2000, 100000]) {
          final req = await player.getUrl(media.url);
          req.headers.set('range', 'bytes=$start-${start + 1023}');
          final res = await req.close();
          expect(res.statusCode, 206);
          expect(
            res.headers.value('content-range'),
            'bytes $start-${start + 1023}/${bytes.length}',
          );
          expect(res.headers.value('x-signed-url'), isNull);
          expect(res.headers.value('set-cookie'), isNull);
          _notOnTV(res.headers.toString());
          final actual = await res.fold<List<int>>([], (a, b) => a..addAll(b));
          expect(actual, bytes.sublist(start, start + 1024));
        }
        final decoder = Platform.environment['NAKU_MINI_TEST_DECODER'];
        if (clip != null && decoder != null) {
          final prepared = clock.elapsedMilliseconds;
          // An optional standby FFmpeg window may seek away while the direct
          // decoder reads the tail and restarts. It must reuse the grant
          // without taking over the primary cursor or opening a second file.
          final beforeStandby = opened;
          final standby = pass == 0 && helper.isNotEmpty
              ? tv.open(
                  _wrap(edition),
                  CancelToken(),
                  (_) {},
                  mode: 'remux',
                  sharedOnly: true,
                )
              : null;
          // Validate every byte independently of frame pacing and decoder
          // buffering. Include a second seek into the body near the end.
          for (final offset in [bytes.length * 3 ~/ 4, 0]) {
            final req = await player.getUrl(media.url);
            req.headers.set('range', 'bytes=$offset-');
            final res = await req.close();
            expect(res.statusCode, 206);
            var cursor = offset;
            await for (final part in res) {
              for (final b in part) {
                if (cursor >= bytes.length || b != bytes[cursor]) {
                  fail('Range mismatch at $cursor');
                }
                cursor++;
              }
            }
            expect(cursor, bytes.length);
          }
          if (standby != null) {
            final backup = await standby;
            expect(backup?.miniMode, 'remux');
            expect(opened, beforeStandby);
            final req = await player.getUrl(backup!.url);
            final playlist = await req.close();
            expect(playlist.statusCode, 200);
            expect(await playlist.transform(utf8.decoder).join(), contains('#EXTINF:'));
            await backup.close();
          }
          for (final start in [0, 5, 1]) {
            final timer = Stopwatch()..start();
            final args = [
              '-nostdin',
              '-v',
              'error',
              '-xerror',
              '-ss',
              '$start',
              '-i',
              media.url.toString(),
              '-map',
              '0:v:0',
              if (start > 0) ...['-frames:v', '1'],
              '-vf',
              'scale=32:18',
              '-fps_mode',
              'passthrough',
              '-pix_fmt',
              'gray',
              '-f',
              'rawvideo',
              '-',
            ];
            final process = await Process.start(decoder, args);
            int frames = 0;
            int? firstFrame;
            final err = process.stderr.transform(utf8.decoder).join();
            await for (final bytes in process.stdout) {
              firstFrame ??= timer.elapsedMilliseconds;
              frames += bytes.length;
            }
            final error = await err;
            expect(await process.exitCode, 0, reason: error);
            expect(
              frames,
              (start == 0 ? 216 : 1) * 32 * 18,
              reason: 'pass=$pass seek=$start $error',
            );
            print(
              'pass=$pass seek=$start prepareMs=$prepared firstMs=$firstFrame frames=${frames ~/ 576}',
            );
          }
        }
        await media.close();
      }
      if (clip != null && helper.isNotEmpty) {
        // Validated grant, real FFmpeg, two concurrent windows, no old
        // decoder interruption and no second cloud open on seek.
        final window = await tv.open(
          first!,
          CancelToken(),
          (_) {},
          mode: 'remux',
        );
        expect(window, isNotNull);
        final before = opened;
        final next = await tv.open(
          first,
          CancelToken(),
          (_) {},
          mode: 'remux',
          position: const Duration(seconds: 5),
        );
        expect(next, isNotNull);
        expect(opened, before);
        final previous = await player.getUrl(window!.url);
        final previousList = await previous.close();
        expect(previousList.statusCode, 200);
        await previousList.drain<void>();
        await window.close();
        final following = await player.getUrl(next!.url);
        final newList = await following.close();
        expect(newList.statusCode, 200);
        expect(
          await newList.transform(utf8.decoder).join(),
          contains('#EXTINF:'),
        );
        await next.close();
        expect(opened, 3);
      } else {
        expect(opened, 2);
      }
      expect(index.calls, 2);
      expect(drive.supportsOtherQualities, isTrue);
      final listing = <CloudShare>[];
      final movie = OriginalWork(names: ['Coastal Lights'], years: {'2024'});
      await drive.search(
        movie,
        (_) => fail('directory hint issued a grant'),
        current: () => true,
        share: listing.add,
      );
      expect(listing.single.lower?.width, 1920);
      expect(listing.single.lower?.height, 1080);
      expect(listing.single.lower?.path, isEmpty);
      expect(listing.single.link.host, isEmpty);
      expect(drive.recentMatches(movie), isEmpty);
      expect(index.revisits, 0);
      final choices = await cinemaQuarkSupplements(
        _work,
        index: drive,
        explicit: true,
        current: () => true,
      );
      final choice = choices!.editions.single;
      expect(choice.online!.verifiedMiniAlternative, isTrue);
      expect(choice.online!.resolution, '1920×1080');
      expect(index.revisits, 1);
      expect(
        choice.online!.miniTicket,
        isNot(first!.edition.online!.miniTicket),
      );
      _notOnTV(jsonEncode(miniSelection(_wrap(choice))));
      final selected = await tv.open(
        _wrap(choice),
        CancelToken(),
        (_) {},
        pinned: true,
        mode: 'direct',
      );
      expect(selected, isNotNull);
      expect(selected!.startup?.confirmed4K, isFalse);
      final read = await player.getUrl(selected.url);
      final pos = hdBytes.length ~/ 2;
      read.headers.set('range', 'bytes=$pos-${pos + 2047}');
      final part = await read.close();
      expect(part.statusCode, 206);
      expect(
        await part.expand((b) => b).toList(),
        hdBytes.sublist(pos, pos + 2048),
      );
      final decoder = Platform.environment['NAKU_MINI_TEST_DECODER'];
      Future<void> verifyFullHD(Uri url, int seconds) async {
        if (hdClip == null || decoder == null) return;
        final frame = await Process.run(decoder, [
          '-v',
          'error',
          '-xerror',
          '-ss',
          '$seconds',
          '-i',
          url.toString(),
          '-frames:v',
          '1',
          '-pix_fmt',
          'gray',
          '-f',
          'rawvideo',
          '-',
        ], stdoutEncoding: null);
        expect(frame.exitCode, 0, reason: frame.stderr.toString());
        expect((frame.stdout as List<int>).length, 1920 * 1080);
      }
      await verifyFullHD(selected.url, 5);
      await selected.close();
      final fresh = <OriginalEdition>[];
      await drive.search(_work, fresh.add, current: () => true);
      expect(fresh.single.online!.resolution, '3840×2160');
      expect(
        drive.recentMatches(_work).any((e) => e.online!.supplemental),
        isFalse,
      );
      // The same resolution is automatic only with a verified Blu-ray
      // grant. Exercise the real authenticated TV query, reopen and seek.
      index.includeDisc = true;
      final automatic = <OriginalEdition>[];
      await drive.search(_work, automatic.add, current: () => true);
      expect(automatic.map((e) => e.online!.resolution), ['3840×2160', '1920×1080']);
      final disc = automatic.last;
      expect(disc.bluRay1080, true);
      expect(disc.online!.supplemental, false);
      expect(disc.name, contains('蓝光'));
      expect(disc.name, contains('8 集'));
      expect(CinemaMiniClient.canPrepareResume(disc), true);
      expect(drive.recentMatches(_work).first.bluRay1080, false);
      expect(automatic.first.online!.miniPlaybackOrder, lessThan(disc.online!.miniPlaybackOrder));
      expect(index.revisits, 1);
      for (final seconds in [0, 5]) {
        final playback = (await tv.open(
          _wrap(disc), CancelToken(), (_) {},
          position: Duration(seconds: seconds),
        ))!;
        expect(playback.startup!.confirmed4K, false);
        expect(playback.file.path, contains('BluRay-1080p'));
        _notOnTV(playback.file.path);
        final req = await player.getUrl(playback.url);
        final offset = seconds == 0 ? 0 : hdBytes.length * 2 ~/ 3;
        req.headers.set('range', 'bytes=$offset-${offset + 2047}');
        final result = await req.close();
        expect(result.statusCode, 206);
        expect(await result.expand((b) => b).toList(), hdBytes.sublist(offset, offset + 2048));
        await verifyFullHD(playback.url, seconds);
        if (seconds == 0 && hdClip != null && helper.isNotEmpty) {
          final backup = (await tv.open(
            _wrap(disc), CancelToken(), (_) {}, mode: 'remux', sharedOnly: true,
          ))!;
          expect(backup.startup!.confirmed4K, false);
          expect(backup.miniMode, 'remux');
          await verifyFullHD(backup.url, 0);
          await backup.close();
        }
        await playback.close();
      }
      host.refreshCloudAccess();
      await expectLater(
        tv.open(_wrap(disc), CancelToken(), (_) {}),
        throwsFormatException,
      );
      await expectLater(
        tv.open(_wrap(choice), CancelToken(), (_) {}),
        throwsFormatException,
      );
      await expectLater(
        tv.open(first, CancelToken(), (_) {}),
        throwsFormatException,
      );
      expect(tv.connected, true);
      expect(reads, greaterThan(0));
      expect(rejected, 0);
    },
  );
}
