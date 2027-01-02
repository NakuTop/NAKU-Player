import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';
import 'dart:typed_data';
import 'package:dio/dio.dart' show CancelToken;
import 'cinema_video_metadata_test.dart' show metadataBox, metadataMp4;
import 'package:kazumi/features/cinema/cinema_uhd_history.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_original_stall_monitor.dart';

void main() {
  final work = OriginalWork(names: ['峡湾', 'Fjord'], years: {'2026'});
  test('exact movie, remake, pack and edition boundaries', () {
    bool matches(String s) => CinemaCloudIndex.matches(work, s);
    expect(
      matches('/Fjord (2026) - 2160p WEB-DL DoVi HDR10 H265 DDP 5.1.mkv'),
      isTrue,
    );
    expect(matches('/电影/峡湾 (2026) 4K/峡湾.mp4'), isTrue);
    expect(matches('/电影/4K/Fjord (2026).mov'), isTrue);
    expect(matches('/电影/4K/花絮/Fjord (2026) 4K.mov'), isFalse);
    expect(matches('/电影/4K/Fjord (2026) 1080p.mp4'), isFalse);
    expect(matches('/电影/4K/Fjord (2025).mp4'), isFalse);
    for (final path in [
      'Fjord.2025.2160p.mkv',
      'Fjord.2026.UHD.1080p.mp4',
      'Fjord.2026.2160p.trailer.mkv',
      'Fjord.2026.2160p.ass',
      'Fjord.2026.2160p.mkv.zip',
      'Fjord (2026) 4K/Other Film.mp4',
      'Fjord S01E01 2160p.mp4',
      'Fake Fjord 2026 4K.mp4',
    ]) {
      expect(matches(path), isFalse, reason: path);
    }
    final episode = OriginalWork(
      names: ['Slow Horses', '流人'],
      years: {'2022'},
      season: 1,
      episode: 3,
    );
    for (final file in [
      'Slow.Horses.S01E03.2160p.WEB-DL.mkv',
      '/Slow Horses/S01E03 2160p.mp4',
    ]) {
      expect(CinemaCloudIndex.matches(episode, file), isTrue, reason: file);
    }
    for (final file in [
      'Slow.Horses.S01E04.2160p.mp4',
      'Slow.Horses.S02E03.2160p.mp4',
      'Slow.Horses.S01.2160p.mp4',
    ]) {
      expect(CinemaCloudIndex.matches(episode, file), isFalse);
    }
  });
  test('quoted bilingual PanSou shares are leads, never inferred films', () {
    CloudShare? parse(String url, String note) =>
        CloudShare.parse(work, {'url': url, 'note': note});
    const link = 'https://pan.quark.cn/s/example';
    expect(parse(link, '🗄 峡湾 Fjord(2026)【4K.DV.HDR】')?.provider, '夸克');
    expect(parse(link, '【豆瓣TOP9】峡湾(2026)【4K】')?.provider, '夸克');
    expect(parse(link, '【4K】峡湾(2026)')?.provider, '夸克');
    expect(parse(link, '芬兰剧 2026 4K'), isNull);
    expect(parse(link, '峡湾 2025 2160p'), isNull);
    expect(
      parse('https://pan.quark.cn.evil.invalid/s/a', '峡湾 2026 4K'),
      isNull,
    );
    expect(parse('https://alice@pan.quark.cn/s/x', '峡湾 2026 4K'), isNull);
    for (final bad in [
      'http://service.example',
      'file:///private/x',
      'https://a:b@cloud.example',
      'https://cloud.example/?token=secret',
    ]) {
      expect(() => cloudService(bad), throwsFormatException);
    }
    expect(
      () => CinemaCloudConfig.folder('/Movies/../Private'),
      throwsFormatException,
    );
  });

  late HttpServer server;
  late Uri base;
  late HttpClient client;
  group('cloud protocol', () {
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://127.0.0.1:${server.port}');
      client = cloudClient();
    });
    tearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });

    test(
      'honors rate limiting across reopens without refreshing a grant',
      () async {
        var requests = 0;
        server.listen((r) async {
          requests++;
          r.response.statusCode = 429;
          r.response.headers.set('retry-after', '15');
          await r.response.close();
        });
        final media = CloudMedia(
          Uri.parse('naku-cloud:rate'),
          base,
          10,
          (_) async => (url: base, length: 10, version: 'a'),
        );
        for (var i = 0; i < 4; i++) {
          await expectLater(
            CloudOrigin(media).range(client, 0, 5),
            throwsFormatException,
          );
        }
        expect(requests, 1);
      },
    );

    test('Mini fills beyond the probe while TV is still opening', () async {
      const size = 64 << 20;
      final advanced = Completer<void>();
      int high = 0;
      server.listen((request) async {
        final response = request.response;
        final parts = request.headers.value('range')!.substring(6).split('-');
        final start = int.parse(parts.first), end = int.parse(parts.last);
        if (end > high) high = end;
        if (high >= 8 << 20 && !advanced.isCompleted) advanced.complete();
        try {
          response.statusCode = 206;
          response.headers.set('content-range', 'bytes $start-$end/$size');
          response.headers.set('etag', '"mini-test"');
          response.contentLength = end - start + 1;
          response.add(Uint8List(end - start + 1));
          await response.close();
        } on IOException {
          // Closing the view cancels the prefetch in flight.
        }
      });
      final id = Uri.parse('naku-cloud:mini-warm');
      final source = CloudOrigin(CloudMedia(id, base, size,
          (_) async => (url: base, length: size, version: '1'),
          verifiedSize: '3840×2160', segmented: true));
      final view = await CinemaOriginalStreamView.open(id, size, null, {}, archive: source);
      addTearDown(view.close);
      final sample = await view.warmPlayback(
        start: 0, length: 3 << 20, requiredMbps: 15.6,
        earlyHandoff: true, miniPreload: true, timeout: const Duration(seconds: 4),
      );
      // A verified Mini stream can hand off at 64 KiB; the ongoing reader
      // must pass 8 MiB without waiting for the consumer to request bytes.
      expect(sample?.bytes, greaterThanOrEqualTo(64 << 10));
      await advanced.future.timeout(const Duration(seconds: 5));
      expect(high, lessThan(48 << 20));
    });

    test(
      'a rejected seek retires the reader and returns Retry-After without a local spin',
      () async {
        const size = 256 << 20;
        const seek = 180 << 20;
        var upstream = 0;
        server.listen((request) async {
          upstream++;
          final header = request.headers.value('range')!;
          final start = int.parse(header.substring(6, header.indexOf('-')));
          final end = int.parse(header.split('-').last);
          final r = request.response;
          try {
            if (start >= seek) {
              r.statusCode = 429;
              r.headers.set('retry-after', '35');
            } else {
              r.statusCode = 206;
              r.headers.set('content-range', 'bytes $start-$end/$size');
              r.contentLength = end - start + 1;
              final body = Uint8List(64 << 10);
              for (var at = start; at <= end; at += body.length) {
                r.add(body);
                await r.flush();
              }
            }
            await r.close();
          } on IOException {
            // A seek cancels the old warm reader.
          }
        });
        final id = Uri.parse('naku-cloud:seek');
        final source = CloudOrigin(
          CloudMedia(
            id,
            base,
            size,
            (_) async => (url: base, length: size, version: '1'),
          ),
        );
        final view = await CinemaOriginalStreamView.open(
          id,
          size,
          null,
          {},
          archive: source,
        );
        addTearDown(view.close);
        await view.warmPlayback(
          start: 0,
          length: 3 << 20,
          timeout: const Duration(seconds: 5),
          requiredMbps: 73,
        );
        Future<int> seekOnce() async {
          final request = await client.getUrl(view.url);
          request.headers.set('range', 'bytes=$seek-');
          final response = await request.close().timeout(
            const Duration(seconds: 3),
          );
          if (response.statusCode == 503) {
            expect(
              int.parse(response.headers.value('retry-after')!),
              greaterThan(0),
            );
          }
          await response.drain<void>();
          return response.statusCode;
        }

        expect(await seekOnce(), anyOf(502, 503));
        final count = upstream;
        for (var i = 0; i < 4; i++) {
          expect(await seekOnce(), 503);
        }
        expect(upstream, count);
        expect(view.readActivity.requests, lessThanOrEqualTo(3));
      },
    );

    for (final front in [true, false]) {
      test(
        'large ${front ? "leading" : "trailing"} movie index keeps 4K wire data seekable',
        () async {
          final small = metadataMp4(width: 3840, height: 1714);
          final index = metadataBox('moov', [
            ...metadataBox('free', Uint8List(644 << 10)),
            ...small.sublist(8),
          ]);
          final parts = BytesBuilder(copy: false)
            ..add(metadataBox('ftyp', 'qt  0000'.codeUnits));
          if (front) parts.add(index);
          parts.add(metadataBox('mdat', Uint8List(5 << 20)));
          if (!front) parts.add(index);
          final bytes = parts.takeBytes();
          final id = Uri.parse('naku-cloud:movie-$front');
          final media = CloudMedia(
            id,
            base,
            bytes.length,
            (_) async => (url: base, length: bytes.length, version: '1'),
          );
          server.listen((r) async {
            final bounds = RegExp(
              r'bytes=(\d+)-(\d+)',
            ).firstMatch(r.headers.value('range')!)!;
            final a = int.parse(bounds[1]!), b = int.parse(bounds[2]!);
            try {
              r.response.statusCode = 206;
              r.response.headers.set(
                'content-range',
                'bytes $a-$b/${bytes.length}',
              );
              r.response.contentLength = b - a + 1;
              r.response.add(Uint8List.sublistView(bytes, a, b + 1));
              await r.response.close();
            } on IOException {
              // The player closes speculative reads as soon as it has a sample.
            }
          });
          final edition = OriginalEdition.fromOnline(
            'Fjord (2026) 2160p.mov',
            OriginalOnline(OriginalTransport.cloud, id, cloud: media),
            size: bytes.length,
          );
          final engine = CinemaOriginalEngine();
          final choice = engine.preferred(OriginalMatches(work, [edition]));
          final actual = await engine.openPlayable(
            choice!,
            cancel: CancelToken(),
            measurePayload: true,
          );
          try {
            expect(actual.stream.startup?.confirmed4K, isTrue);
            expect(actual.stream.startup!.mediaBytes, greaterThan(64 << 10));
            expect(actual.stream.url.host, '127.0.0.1');
          } finally {
            await actual.stream.close();
          }
        },
      );
    }

    test(
      'expiring grants refresh once across concurrent seeks, stable file only',
      () async {
        var resolutions = 0;
        final seen = <String>[];
        server.listen((request) async {
          seen.add(request.uri.path);
          final response = request.response;
          if (request.uri.path == '/old') {
            response.statusCode = 403;
          } else {
            response.statusCode = 206;
            response.headers.set('content-range', 'bytes 4-6/10');
            response.headers.set('etag', '"same"');
            response.add([4, 5, 6]);
          }
          await response.close();
        });
        final source = CloudOrigin(
          CloudMedia(Uri.parse('naku-cloud:fixture'), base, 10, (http) async {
            resolutions++;
            await Future<void>.delayed(const Duration(milliseconds: 25));
            return (
              url: base.resolve(resolutions == 1 ? '/old' : '/fresh'),
              version: 'film',
              length: 10,
            );
          }),
        );
        await Future.wait(
          List.generate(4, (_) async {
            final response = await source.range(client, 4, 7);
            expect(await response.expand((chunk) => chunk).toList(), [4, 5, 6]);
          }),
        );
        expect(resolutions, 2);
        expect(seen.where((s) => s == '/fresh').length, 4);
        expect(() => source.range(client, 0, 11), throwsFormatException);
      },
    );
    test(
      'reject 200, shifted offsets, changed total size, encoding or ETag',
      () async {
        var i = 0;
        server.listen((r) async {
          final n = i++, res = r.response;
          res.statusCode = n == 1 ? 200 : 206;
          res.headers.set(
            'content-range',
            n == 2
                ? 'bytes 2-4/10'
                : n == 3
                ? 'bytes 0-2/11'
                : 'bytes 0-2/10',
          );
          res.headers.set('etag', n == 5 ? '"other"' : '"same"');
          if (n == 4) res.headers.set('content-encoding', 'gzip');
          res.add([0, 1, 2]);
          await res.close();
        });
        final src = CloudOrigin(
          CloudMedia(
            Uri.parse('naku-cloud:f'),
            base,
            10,
            (_) async => (url: base, version: 'v', length: 10),
          ),
        );
        await (await src.range(client, 0, 3)).drain<void>();
        for (int n = 1; n <= 5; n++) {
          await expectLater(src.range(client, 0, 3), throwsFormatException);
        }
      },
    );
    test(
      'a permission renewal cannot silently change the file or leak credentials',
      () async {
        var calls = 0;
        server.listen((r) async {
          expect(r.headers.value('authorization'), isNull);
          r.response.statusCode = 410;
          await r.response.close();
        });
        final src = CloudOrigin(
          CloudMedia(
            Uri.parse('naku-cloud:f'),
            base,
            10,
            (_) async => (url: base, version: '${calls++}', length: 10),
          ),
        );
        await expectLater(src.range(client, 0, 3), throwsFormatException);
        expect(calls, 2);
      },
    );

    test(
      'parallel PanSou and OpenList search keeps slow share apart from playable file and BT',
      () async {
        const film = 'Fjord (2026) 2160p.mp4';
        final gate = Completer<void>();
        final requests = <String>[];
        server.listen((req) async {
          final res = req.response;
          final input = req.method == 'POST'
              ? jsonDecode(await utf8.decoder.bind(req).join())
              : null;
          final path = req.uri.path;
          requests.add(path);
          Object? data;
          if (path == '/api/search') {
            expect(req.headers.value('authorization'), 'Bearer search');
            await gate.future;
            data = {
              'merged_by_type': {
                'baidu': [
                  {
                    'url': 'https://pan.baidu.com/s/file',
                    'note': '峡湾 2026 4K',
                    'password': 'private',
                  },
                ],
              },
            };
          } else if (path == '/file') {
            expect(req.headers.value('authorization'), isNull);
            res.statusCode = 206;
            res.headers.set('content-range', 'bytes 0-2/123456789');
            res.add([1, 2, 3]);
            await res.close();
            return;
          } else {
            expect(req.headers.value('authorization'), 'drive');
            if (path == '/api/fs/get') {
              expect(input['path'], '/Movies/$film');
              data = {
                'name': film,
                'size': 123456789,
                'raw_url': '$base/file?signature=private',
              };
            } else {
              data = {
                'content': [
                  {'name': film, 'size': 123456789, 'parent': '/Movies'},
                  {
                    'name': 'Fjord (2026) 720p.mp4',
                    'size': 555,
                    'parent': '/Movies',
                  },
                  {
                    'name': 'Other 2026 2160p.mkv',
                    'size': 999,
                    'parent': '/Movies',
                  },
                ],
              };
            }
          }
          res.write(jsonEncode({'code': 200, 'data': data}));
          await res.close();
        });
        final index = CinemaCloudIndex(
          CinemaCloudConfig(
            pan: base,
            openList: base,
            root: '/Movies',
            openToken: 'drive',
            panToken: 'search',
          ),
        );
        final search = CinemaOriginalSearch(
          cloudIndex: index,
          identity: (_) async => [],
          get: (_) async => null,
        );
        const title = CinemaTitle(
          sourceId: 'x',
          id: '1',
          title: '峡湾',
          aliases: 'Fjord',
          category: '电影',
          year: '2026',
        );
        final lookup = search.findForPlayback(
          title,
          '正片',
          includeArchive: true,
        );
        final engine = CinemaOriginalEngine();
        final first = await lookup.nextAvailable(
          (m) => engine.preferred(m),
          playback: true,
          budget: const Duration(seconds: 3),
        );
        expect(first?.edition.transport, OriginalTransport.cloud);
        expect(lookup.cloudBusy, isTrue);
        expect(lookup.playbackDone, isFalse);
        expect(lookup.matches, isNull);
        expect(lookup.cloudFiles.length, 1);
        expect(requests, isNot(contains('/api/fs/get')));
        gate.complete();
        await lookup.nextAvailable<Object>((_) => null, playback: true);
        expect(lookup.cloudShares.single.provider, '百度网盘');
        expect(
          lookup.playbackMatches!.editions.single.hash,
          first!.edition.hash,
        );
        expect(
          first.edition.online!.uri.toString(),
          isNot(contains('private')),
        );
        expect(CinemaUhdHistory().rank('test', first.edition), 0);
        final origin = CloudOrigin(first.edition.online!.cloud!);
        expect(
          await (await origin.range(client, 0, 3)).expand((e) => e).toList(),
          [1, 2, 3],
        );
        final saved = originalLibraryTitle(
          title,
          lookup.playbackMatches,
          edition: first.edition,
        );
        expect(saved.originalReference?.hash ?? '', isEmpty);
        index.configure(const CinemaCloudConfig());
        search.findForPlayback(title, '正片', includeArchive: true);
        expect(lookup.cloudFiles, isEmpty);
      },
    );

    test(
      'WebDAV handles encoded names and keeps credentials inside the configured mount',
      () async {
        final requests = <String>[];
        server.listen((req) async {
          requests.add(req.method);
          final res = req.response;
          expect(req.headers.value('authorization'), 'Basic test');
          if (req.method == 'PROPFIND') {
            res.statusCode = 207;
            res.write('''<d:multistatus xmlns:d="DAV:">
          <d:response><d:href>/movies/Fjord%202026%202160p.mp4</d:href><d:propstat><d:prop><d:getcontentlength>64</d:getcontentlength></d:prop></d:propstat></d:response>
          <d:response><d:href>/movies/Fjord.2026.BluRay.1080p.mp4</d:href><d:getcontentlength>65</d:getcontentlength></d:response>
          <d:response><d:href>/movies/Fjord.2026.WEB-DL.1080p.mp4</d:href><d:getcontentlength>66</d:getcontentlength></d:response>
          <d:response><d:href>https://other.invalid/movies/Fjord.2026.2160p.mp4</d:href><d:getcontentlength>9000</d:getcontentlength></d:response>
          </d:multistatus>''');
          } else {
            res.statusCode = 206;
            res.headers.set('content-range', 'bytes 2-4/64');
            res.add([2, 3, 4]);
          }
          await res.close();
        });
        final files = <OriginalEdition>[];
        await CinemaCloudIndex(
          CinemaCloudConfig(
            dav: base.resolve('/movies'),
            davAuth: 'Basic test',
          ),
        ).search(work, files.add, current: () => true);
        expect(files, hasLength(2));
        final disc = files.singleWhere((e) => e.bluRay1080);
        expect(disc.online!.cloud!.verifiedSize, isEmpty);
        expect(disc.acceptsOriginalFrame(1920,1080), isTrue);
        expect(disc.acceptsOriginalFrame(1280,720), isFalse);
        final src = CloudOrigin(files.singleWhere((e) => !e.bluRay1080).online!.cloud!);
        await (await src.range(client, 2, 5)).drain<void>();
        expect(requests, ['PROPFIND', 'GET']);
      },
    );
  });

  test(
    'forecast watches sustained depletion; never cut healthy playback or a seek',
    () {
      final f = CinemaSupplyForecast();
      bool sample(int t, int position, int ahead, {bool waiting = false}) =>
          f.sample(
            elapsed: Duration(seconds: t),
            position: Duration(seconds: position),
            ahead: Duration(seconds: ahead),
            playing: true,
            buffering: waiting,
            rate: 1,
          );
      for (int i = 0; i < 7; i++) {
        expect(sample(i, i, 7 - i), isFalse);
      }
      expect(f.atRisk, isTrue);
      expect(sample(7, 7, 0, waiting: true), isFalse);
      expect(sample(8, 7, 0, waiting: true), isFalse);
      expect(sample(9, 7, 0, waiting: true), isTrue);
      expect(sample(10, 400, 0, waiting: true), isFalse);
      expect(f.atRisk, isFalse);
      for (int i = 11; i < 24; i++) {
        expect(sample(i, 400 + i, 9), isFalse);
      }
      expect(f.atRisk, isFalse);
    },
  );
}
