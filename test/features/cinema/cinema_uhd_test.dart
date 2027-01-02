import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_archive_media.dart';
import 'package:kazumi/features/cinema/cinema_archive_index.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_playback_race.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_media_cache.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_uhd_online.dart';
import 'package:kazumi/features/cinema/cinema_uhd_history.dart';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';
import 'cinema_video_metadata_test.dart' show metadataMp4;
import 'cinema_original_discovery_evidence_test.dart' show empty, card;

const doc = {'title': 'Glass Observatory (1982) 4K', 'identifier': 'movie-1'};
const film = {
  'source': 'original',
  'name': 'Glass Observatory (1982) [2160p].mkv',
  'length': '6650',
  'size': 7080000000,
  'width': 3840,
  'height': 1608,
};
Map<String, dynamic> item(List<Map> rows, {Map fields = const {}}) => {
  'metadata': {...doc, 'mediatype': 'movies', ...fields},
  'files': rows,
};
final work = OriginalWork(
  names: ['Glass Observatory'],
  years: {'1982'},
  imdbId: 'tt9012345',
);
final web = archiveOriginals(work, 'movie-1', item([film])).single;
const torrent = OriginalEdition(
  hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  name: 'Glass Observatory 1982 2160p',
  size: 7000000,
  seeds: 999,
  pack: false,
  magnet: '',
);
final hls = OriginalEdition.fromOnline(
  'mixed',
  OriginalOnline(
    OriginalTransport.hls,
    Uri.parse('https://streams.example.org/master.m3u8?secret=private-movie'),
    headers: const {'X-Test': 'only-in-memory'},
  ),
);
OriginalSelection choice(OriginalEdition e) =>
    (edition: e, matches: OriginalMatches(work, [torrent, web, hls]));
const master =
    '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="g",NAME="Main",DEFAULT=YES,URI="audio.m3u8"\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=1920x1080,AUDIO="g"\nhd.m3u8\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=3840x2160,AUDIO="g"\nuhd.m3u8\n';

void main() {
  test('archive disc release keeps real raster and stays behind UHD', () {
    final disc = {
      ...film,
      'name': 'Glass.Observatory.1982.BluRay.1080p.mkv',
      'width': 1920,
      'height': 800,
      'size': 2700000000,
    };
    final editions = archiveOriginals(
      work,
      'movie-1',
      item([
        disc,
        film,
        {...disc, 'name': 'Glass.Observatory.1982.WEB-DL.1080p.mkv'},
        {...disc, 'name': 'Glass.Observatory.1982.1080p.mkv'},
        {...disc, 'name': 'Glass.Observatory.2000.BluRay.1080p.mkv'},
        {
          ...disc,
          'name': 'Glass.Observatory.1982.BluRay.720p.mkv',
          'width': 1280,
          'height': 720,
        },
      ]),
    );
    expect(editions.map((e) => e.bluRay1080), [false, true]);
  });
  test(
    'same-work web discs need two measured media samples at the right tier',
    () {
      const source = CinemaSource(
        id: 'a',
        name: '蓝光站',
        kind: CinemaSourceKind.maccms,
        url: 'https://media.invalid/',
      );
      final title = CinemaTitle(
        id: 'matched',
        title: 'Movie',
        sourceId: 'a',
        category: '电影',
        routes: [
          for (final tag in ['1080p', '1080p Blu-ray', '4K', 'WEB-DL 1080p'])
            CinemaRoute(
              name: 'line',
              episodes: [
                CinemaEpisode(
                  name: tag,
                  url: 'https://media.invalid/${Uri.encodeComponent(tag)}.m3u8',
                ),
              ],
            ),
        ],
      );
      final options = cinemaUhdOnlineCandidates([
        for (int i = 0; i < 4; i++)
          CinemaPlaybackCandidate(
            title: title,
            source: source,
            routeIndex: i,
            episodeIndex: 0,
          ),
      ], {});
      expect(options.map((e) => e.bluRay1080), [false, true]);
      CinemaMediaProbeResult sample(int w, int h, {bool header = true}) =>
          CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 12,
            width: w,
            height: h,
            mbps: 50,
            sampleBytes: 1000000,
            qualityEvidence: header
                ? CinemaQualityEvidence.videoHeader
                : CinemaQualityEvidence.manifest,
          );
      final hd = sample(1920, 800);
      expect(
        cinemaUhdEvidence(
          [hd, hd],
          Duration.zero,
          discCandidate: true,
        ).confirmed4K,
        isFalse,
      );
      expect(
        () => cinemaUhdEvidence([hd], Duration.zero),
        throwsFormatException,
      );
      for (final other in [
        sample(1920, 1080, header: false),
        sample(1280, 720),
        sample(3840, 2160),
      ]) {
        expect(
          () => cinemaUhdEvidence(
            [hd, other],
            Duration.zero,
            discCandidate: true,
          ),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'metadata candidates exclude clips, wrong film, year, upscales and private rows',
    () {
      final result = archiveOriginals(
        work,
        'movie-1',
        item([
          film,
          {...film, 'name': 'Glass Observatory (1982) Trailer.mkv'},
          {...film, 'name': 'Glass Observatory 2026 2160p.mkv'},
          {...film, 'name': 'Other 1982.mkv'},
          {...film, 'name': 'Glass Observatory (1982) AI upscale.mkv'},
          {
            ...film,
            'name': 'Glass Observatory (1982) Director.mkv',
            'private': 'true',
          },
          {...film, 'name': 'Glass Observatory (1982) 4K.mp4', 'width': 1920},
        ]),
      );
      expect(result.map((e) => e.hash), [web.hash]);
      expect(
        archiveOriginals(
          work,
          'movie-1',
          item([film], fields: {'imdb_id': 'tt9988776'}),
        ),
        isEmpty,
      );
      expect(archiveOriginals(work, 'wrong', item([film])), isEmpty);
      expect(
        archiveOriginals(
          work,
          'movie-1',
          item([film], fields: {'access-restricted-item': true}),
        ),
        isEmpty,
      );
    },
  );
  test(
    'batch aliases share a single folder and never leak a different episode',
    () async {
      int reads = 0;
      final index = CinemaArchiveIndex(
        fetch: (u) async {
          if (u.path == '/advancedsearch.php') {
            return {
              'response': {
                'docs': [doc, doc],
              },
            };
          }
          reads++;
          return item([
            for (final suffix in ['S01', 'S01E01', 'S01E02', 'S02E01'])
              {...film, 'name': 'Glass Observatory $suffix 2160p.mkv'},
          ]);
        },
      );
      for (final episode in [1, 2]) {
        final files = <OriginalEdition>[];
        await index.search(
          OriginalWork(
            names: ['Glass Observatory', '玻璃天文台'],
            years: {'1982'},
            season: 1,
            episode: episode,
          ),
          files.add,
          current: () => true,
        );
        expect(files.single.name, contains('S01E0$episode'));
      }
      expect(reads, 1);
    },
  );
  test(
    'late HTTP can wake playback without changing torrent downloads or BT completion',
    () async {
      final gate = Completer<Object?>();
      final index = CinemaArchiveIndex(
        fetch: (u) async => u.path == '/advancedsearch.php'
            ? {
                'response': {
                  'docs': [doc],
                },
              }
            : gate.future,
      );
      final search = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (u) async => empty(u),
        archiveIndex: index,
      );
      final lookup = search.findForPlayback(
        card(premiere: true),
        '正片',
        includeArchive: true,
      );
      await lookup.finished.timeout(const Duration(seconds: 2));
      expect(lookup.done, true);
      expect(lookup.playbackDone, false);
      final next = lookup.nextAvailable(
        (m) => m?.editions.firstOrNull,
        playback: true,
      );
      gate.complete(item([film]));
      expect((await next)?.hash, web.hash);
      expect(lookup.matches?.editions ?? [], isEmpty);
      final saved = originalLibraryTitle(
        card(),
        choice(web).matches,
        edition: web,
      );
      expect(saved.originalReference?.hash, isEmpty);
      expect(jsonEncode(saved.toJson()), isNot(contains('archive.org')));
    },
  );
  test(
    'mini wire sends only an archive identifier, never a remote URL or grant',
    () {
      final packet = miniSelection(choice(web));
      expect(packet['archiveId'], 'movie-1');
      expect(jsonEncode(packet), isNot(contains('https://')));
      final pending = miniReadSelection(packet);
      expect(pending.edition.online!.uri.path, '/details/movie-1');
      expect(pending.edition.online!.seconds, 0);
      for (final id in ['../a', 'https://server/', '127.0.0.1:80', 'a/b']) {
        expect(
          () => miniReadSelection({...packet, 'archiveId': id}),
          throwsFormatException,
        );
      }
      expect(
        () => miniReadSelection({...packet, 'hash': torrent.hash}),
        throwsFormatException,
      );
      expect(
        () => miniReadSelection(miniSelection(choice(hls))),
        throwsFormatException,
      );
      expect(
        miniReadSelection(miniSelection(choice(torrent))).edition.hash,
        torrent.hash,
      );
    },
  );
  test('public range redirects must stay on HTTPS Archive hosts', () {
    expect(
      CinemaArchiveOrigin.allows(
        Uri.parse('https://ia8001.us.archive.org/files/a.mkv'),
      ),
      isTrue,
    );
    for (final s in [
      'http://archive.org/a',
      'https://archive.org:8443/a',
      'https://archive.org.example.org/a',
      'https://a@archive.org/a',
      'https://localhost/a',
      'https://archive.org/a%2Fb',
    ]) {
      expect(CinemaArchiveOrigin.allows(Uri.parse(s)), isFalse, reason: s);
    }
    expect(
      () => CinemaArchiveOrigin(Uri.parse('https://archive.org/details/x'), 12),
      throwsFormatException,
    );
  });
  test(
    'the three readers start together, the decoder gets only one, cancellation releases the rest',
    () async {
      final started = <OriginalTransport>[], closed = <OriginalTransport>[];
      final pending = <OriginalTransport, Completer<OriginalStream>>{};
      final list = [torrent, web, hls];
      final race = OriginalPlaybackRace(
        first: choice(torrent),
        hedgeDelay: Duration.zero,
        comparisonWindow: const Duration(milliseconds: 100),
        independentCandidate: (attempted, busy) => list
            .where(
              (e) => !busy.contains(e.transport) && !attempted.contains(e.hash),
            )
            .map(choice)
            .firstOrNull,
        nextCandidate: (_) => null,
        prepare: (s, c) {
          started.add(s.edition.transport);
          return (pending[s.edition.transport] = Completer<OriginalStream>())
              .future;
        },
      );
      final take = race.take();
      expect(started.toSet(), {
        OriginalTransport.torrent,
        OriginalTransport.hls,
        OriginalTransport.archive,
      });
      void deliver(OriginalTransport kind, double need) {
        pending[kind]!.complete(
          OriginalStream(
            Uri.parse('http://127.0.0.1/x'),
            {},
            const OriginalFile(1, 'stream', 0),
            () async {
              closed.add(kind);
            },
            startup: (
              confirmed4K: true,
              mediaBytes: 2000000,
              mediaMbps: need,
              readyTime: const Duration(seconds: 1),
              readTime: const Duration(seconds: 1),
            ),
          ),
        );
      }

      deliver(OriginalTransport.torrent, 19);
      deliver(OriginalTransport.archive, 6);
      final live = await take;
      expect(live?.selection.edition.hash, web.hash);
      race.close();
      deliver(OriginalTransport.hls, 8);
      await Future<void>.delayed(Duration.zero);
      expect(closed.toSet(), {
        OriginalTransport.torrent,
        OriginalTransport.hls,
      });
      await live!.stream.close();
      expect(closed.length, 3);
    },
  );
  test(
    'explicit edition keeps exclusive startup even when independent delivery exists',
    () async {
      final seen = <String>[];
      final race = OriginalPlaybackRace(
        first: choice(web),
        firstExclusive: true,
        hedgeDelay: Duration.zero,
        independentCandidate: (_, _) => choice(torrent),
        nextCandidate: (_) => null,
        prepare: (s, c) async {
          seen.add(s.edition.hash);
          return OriginalStream(
            Uri.parse('http://127.0.0.1/x'),
            {},
            const OriginalFile(1, 'x', 0),
            () async {},
          );
        },
      );
      final live = await race.take();
      expect(seen, [web.hash]);
      race.close();
      await live!.stream.close();
    },
  );
  test(
    'network-scoped hints survive restart without plaintext, and expire before they can lock in a bad choice',
    () async {
      final root = await Directory.systemTemp.createTemp('naku-history-');
      addTearDown(() => root.delete(recursive: true));
      final f = File('${root.path}/h.json');
      var now = DateTime(2026);
      CinemaUhdHistory load() => CinemaUhdHistory(file: f, now: () => now);
      final h = load();
      await Future.wait([
        h.record('home', torrent, stable: false),
        h.record('home', hls, stable: true),
      ]);
      final raw = await f.readAsString();
      for (final v in [
        'home',
        'only-in-memory',
        'streams.example.org',
        'private-movie',
        torrent.hash,
      ]) {
        expect(raw, isNot(contains(v)));
      }
      final copy = load();
      await copy.load();
      int rank(OriginalEdition e) => copy.rank('home', e);
      expect(rank(torrent), 1);
      expect(copy.rank('hotel', hls), 0);
      expect(rank(hls), -1);
      final engine = CinemaOriginalEngine();
      expect(
        engine.preferred(choice(hls).matches, historyRank: rank)?.edition,
        hls,
      );
      expect(
        engine
            .preferred(
              choice(hls).matches,
              historyRank: rank,
              preferredHash: torrent.hash,
            )
            ?.edition,
        torrent,
      );
      now = now.add(const Duration(minutes: 21));
      expect(rank(torrent), 0);
      now = now.add(const Duration(days: 1));
      expect(rank(hls), 0);
    },
  );
  test(
    'UHD hints include mixed master and direct route, exclude SD and duplicate URLs',
    () {
      const source = CinemaSource(
        id: 'a',
        name: 'A',
        kind: CinemaSourceKind.maccms,
        url: 'https://site.example.com',
      );
      final title = CinemaTitle(
        id: 'a',
        sourceId: 'a',
        title: 'A',
        routes: [
          for (final label in ['4K', '1080p', 'HD', '4K alternate'])
            CinemaRoute(
              name: label,
              episodes: [
                CinemaEpisode(
                  name: '正片',
                  url: label.startsWith('4K')
                      ? 'https://e.test/uhd.mp4'
                      : 'https://e.test/$label.m3u8',
                ),
              ],
            ),
        ],
      );
      final candidates = List.generate(
        4,
        (i) => CinemaPlaybackCandidate(
          title: title,
          source: source,
          routeIndex: i,
          episodeIndex: 0,
        ),
      );
      final result = cinemaUhdOnlineCandidates(candidates, {candidates[1].key});
      expect(result.map((v) => v.transport), [
        OriginalTransport.file,
        OriginalTransport.hls,
      ]);
    },
  );
  test(
    'manifest claims cannot establish 4K, and a slow second sample prevents automatic selection',
    () {
      CinemaMediaProbeResult sample(double rate, {bool header = true}) =>
          CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 90,
            width: 3840,
            height: 2160,
            mbps: rate,
            bitrate: 10000000,
            sampleBytes: 1000000,
            qualityEvidence: header
                ? CinemaQualityEvidence.videoHeader
                : CinemaQualityEvidence.manifest,
          );
      expect(
        () => cinemaUhdEvidence([sample(50, header: false)], Duration.zero),
        throwsFormatException,
      );
      expect(
        () => cinemaUhdEvidence([sample(80), sample(8)], Duration.zero),
        throwsA(isA<OriginalSupplyTooSlow>()),
      );
      expect(
        originalSustainedSupply(
          cinemaUhdEvidence([sample(20), sample(50)], Duration.zero),
        ),
        isTrue,
      );
    },
  );
  for (final disc in [false, true]) {
    test(
      'two real HLS fragments keep separate audio and pin the selected video (disc=$disc)',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final dio = Dio();
        final transport = CinemaMediaTransport(dio: dio);
        final root = await Directory.systemTemp.createTemp('uhd-hls-');
        final cache = CinemaMediaCache(directory: root, transport: transport);
        final client = HttpClient();
        addTearDown(() async {
          client.close(force: true);
          await cache.shutdown();
          cache.dispose();
          dio.close(force: true);
          await server.close(force: true);
          await root.delete(recursive: true);
        });
        final hits = <String>[];
        server.listen((r) async {
          final name = r.uri.pathSegments.last;
          hits.add(name);
          final body = switch (name) {
            'master.m3u8' => utf8.encode(
              disc
                  ? master.substring(
                      0,
                      master.lastIndexOf('#EXT-X-STREAM-INF:'),
                    )
                  : master,
            ),
            'uhd.m3u8' || 'hd.m3u8' => utf8.encode(
              '#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\na.mp4\n#EXTINF:5,\nb.mp4\n#EXTINF:5,\nc.mp4\n#EXT-X-ENDLIST\n',
            ),
            _ =>
              (BytesBuilder()
                    ..add(
                      metadataMp4(
                        width: disc ? 1920 : 3840,
                        height: disc ? 1080 : 2160,
                        codec: 'hvc1',
                      ),
                    )
                    ..add(Uint8List(300000)))
                  .takeBytes(),
          };
          r.response.contentLength = body.length;
          r.response.add(body);
          await r.response.close();
        });
        final e = OriginalEdition.fromOnline(
          'mixed',
          OriginalOnline(
            OriginalTransport.hls,
            Uri.parse('http://127.0.0.1:${server.port}/master.m3u8'),
            discCandidate: disc,
          ),
        );
        final output = await prepareCinemaUhdOnline(
          choice(e),
          CancelToken(),
          const Duration(seconds: 6),
          probe: CinemaMediaProbe(transport: transport),
          cache: cache,
        );
        addTearDown(output.close);
        expect(output.startup!.confirmed4K, !disc);
        expect(hits, containsAll(['b.mp4', 'c.mp4']));
        expect(hits, isNot(contains('a.mp4')));
        final res = await (await client.getUrl(output.url)).close();
        final text = await utf8.decodeStream(res);
        expect(text, contains('AUDIO="g"'));
        expect(
          text,
          contains(disc ? 'RESOLUTION=1920x1080' : 'RESOLUTION=3840x2160'),
        );
        expect(
          text,
          isNot(
            contains(disc ? 'RESOLUTION=3840x2160' : 'RESOLUTION=1920x1080'),
          ),
        );
        expect(hits, isNot(contains(disc ? 'uhd.m3u8' : 'hd.m3u8')));
      },
    );
  }

  test(
    'a short reading with plenty of cached data is not penalised as a slow torrent',
    () {
      OriginalStartupEvidence sample(int ms) => (
        confirmed4K: true,
        mediaBytes: 65536,
        mediaMbps: 16,
        readyTime: const Duration(seconds: 3),
        readTime: Duration(milliseconds: ms),
      );
      expect(originalMeasuredStarvation(sample(1105)), true);
      expect(originalMeasuredStarvation(sample(20)), false);
    },
  );
  const directory = String.fromEnvironment('NAKU_UHD_PLAYLIST');
  const decoder = String.fromEnvironment('NAKU_MINI_VERIFY');
  test(
    'decode UHD video and the separate audio through the local playlist',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dio = Dio();
      final transport = CinemaMediaTransport(dio: dio);
      final root = await Directory.systemTemp.createTemp('uhd-cache-');
      final cache = CinemaMediaCache(directory: root, transport: transport);
      addTearDown(() async {
        await cache.shutdown();
        cache.dispose();
        dio.close(force: true);
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final hits = <String>{};
      server.listen((r) async {
        final path = r.uri.pathSegments.single;
        hits.add(path);
        try {
          if (!RegExp(
            r'^(?:[a-z]+[0-9]*\.(?:m3u8|mp4|m4s|ts))$',
          ).hasMatch(path)) {
            r.response.statusCode = 404;
            return;
          }
          final f = File('$directory/$path');
          if (!f.existsSync()) {
            r.response.statusCode = 404;
            return;
          }
          final limit = f.lengthSync();
          final m = RegExp(
            r'bytes=(\d+)-(\d*)',
          ).firstMatch(r.headers.value('range') ?? '');
          final first = m == null ? 0 : int.parse(m[1]!);
          final end = m == null
              ? limit
              : ((int.tryParse(m[2]!) ?? limit - 1) + 1).clamp(0, limit);
          if (m != null) {
            r.response.statusCode = 206;
            r.response.headers.set(
              'content-range',
              'bytes $first-${end - 1}/$limit',
            );
          }
          r.response.contentLength = end - first;
          await r.response.addStream(f.openRead(first, end));
        } on SocketException {
          // Probe and decoder can request overlapping ranges and close early.
        } finally {
          await r.response.close();
        }
      });
      final media = OriginalEdition.fromOnline(
        'combined',
        OriginalOnline(
          OriginalTransport.hls,
          Uri.parse('http://127.0.0.1:${server.port}/master.m3u8'),
        ),
      );
      final output = await prepareCinemaUhdOnline(
        choice(media),
        CancelToken(),
        Duration.zero,
        probe: CinemaMediaProbe(transport: transport),
        cache: cache,
      );
      addTearDown(output.close);
      final result = await Process.run(decoder, [
        '-v',
        'error',
        '-nostdin',
        '-rw_timeout',
        '11000000',
        '-i',
        output.url.toString(),
        '-map',
        '0:v:0',
        '-map',
        '0:a:0',
        '-t',
        '8',
        '-f',
        'framemd5',
        '-',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final lines = const LineSplitter().convert(result.stdout);
      expect(lines.where((s) => s.contains('3840x2160')), isNotEmpty);
      expect(
        lines.where((s) => s.startsWith('0,')).length,
        greaterThanOrEqualTo(190),
      );
      expect(lines.where((s) => s.startsWith('1,')).length, greaterThan(300));
      expect(
        hits,
        containsAll(['uhd.m3u8', 'audio.m3u8', 'seg3.m4s', 'audio2.ts']),
      );
      expect(hits, isNot(contains('hd.m3u8')));
    },
    skip: directory.isEmpty || decoder.isEmpty,
  );
}
