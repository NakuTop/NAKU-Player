import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart' show CancelToken;
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';
import 'cinema_video_metadata_test.dart' show metadataMp4;

class _DirectoryClient implements HttpClient {
  _DirectoryClient(this.port);
  final int port;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.host, CinemaQuarkDrive.service.host);
    return client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Discovery extends CinemaPanSearch {
  int calls = 0;
  final seen = Completer<void>();
  final finish = Completer<void>();
  @override
  bool get available => true;
  @override
  Future<void> search(
    List<String> names,
    void Function(Map) result,
    bool Function() current,
  ) async {
    calls++;
    if (!seen.isCompleted) seen.complete();
    result({
      'merged_by_type': {
        'other': [
          {
            'note': 'Fjord 2026 2160p',
            'url': 'https://pan.baidu.com/s/backup123',
          },
        ],
      },
    });
    await finish.future;
  }
}

void main() {
  const subject = CinemaTitle(
    sourceId: 'test',
    id: '1',
    title: '峡湾',
    aliases: 'Fjord',
    year: '2026',
    category: '电影',
  );
  for (final auto in [true, false]) {
    test(
      'panel reuses current search or starts it once (auto=$auto)',
      () async {
        final worker = _Discovery();
        final hidden = Uri.parse('http://127.0.0.1:1');
        final index = CinemaCloudIndex.quark(
          CinemaCloudConfig(
            bundled: auto,
            quark: true,
            pan: hidden,
            openList: hidden,
            dav: hidden,
          ),
          worker,
        );
        final search = CinemaOriginalSearch(
          cloudIndex: index,
          identity: (_) async => [],
          get: (_) async => null,
        );
        final lookup = search.findForPlayback(
          subject,
          '正片',
          includeArchive: true,
        );
        if (auto) {
          await worker.seen.future.timeout(const Duration(seconds: 2));
        } else {
          await lookup.finished;
          expect(worker.calls, 0);
        }
        lookup.ensureCloudSearch();
        lookup.ensureCloudSearch();
        await worker.seen.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);
        expect(worker.calls, 1);
        expect(lookup.cloudBusy, isTrue);
        expect(lookup.cloudShares, isEmpty);
        worker.finish.complete();
        await lookup.nextAvailable<Object>((_) => null, playback: true);
        expect(lookup.cloudErrors, isEmpty);
        lookup.ensureCloudSearch();
        await Future<void>.delayed(Duration.zero);
        expect(worker.calls, 1);
        lookup.refreshCloud(explicit: true);
        await lookup.nextAvailable<Object>((_) => null, playback: true);
        expect(worker.calls, 2);
      },
    );
  }
  test(
    'size limit applies to each file before probing, never to the whole pack',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = _DirectoryClient(server.port);
      addTearDown(() async {
        client.client.close(force: true);
        await server.close(force: true);
      });
      server.listen((request) async {
        await request.drain<void>();
        final folder = request.uri.queryParameters['pdir_fid'];
        final data = request.uri.path.endsWith('/token')
            ? {'stoken': 'fixture'}
            : {
                'list': folder == '0'
                    ? [
                        {
                          'dir': true,
                          'file_name': 'Season 1',
                          'fid': 'season',
                          'size': 160000000000,
                        },
                      ]
                    : [
                        for (final gb in [0, 80, 60, 49, 40, 30, 12])
                          {
                            'file_name': '$gb.2160p.mkv',
                            'fid': 'file$gb',
                            'size': gb * 1000000000,
                            'video_width': 3840,
                            'video_height': 2160,
                          },
                      ],
              };
        request.response.write(jsonEncode({'code': 0, 'data': data}));
        await request.response.close();
      });

      Future<List<int>> inspect(int gb) async {
        final results = <int>[];
        final skipped = <int>[];
        await CinemaQuarkDrive.inspect(
          client,
          Uri.https('pan.quark.cn', '/s/test123'),
          '',
          connected: false,
          limitGB: gb,
          sizeSkipped: (bytes) => skipped.add(bytes ~/ 1000000000),
          live: () => true,
          matches: (_) => true,
          plausible: (_) => false,
          tagged: true,
          related: (_) => true,
          collection: false,
          lower: (_) => fail('Unexpected lower quality'),
          found: (f) => results.add(f.size ~/ 1000000000),
        );
        expect(skipped, [80, 60, 49, 40, 30, 12].where((n) => n >= gb));
        return results;
      }

      expect(await inspect(40), [30, 12]);
      expect(await inspect(60), [49, 40, 30]);
      expect(await inspect(20), [12]);
      expect(
        QuarkFile(
          'movie.mkv',
          49000000000,
          0,
          0,
          limitGB: 60,
        ).canInspectUnlabelled,
        isTrue,
      );
      expect(
        QuarkFile(
          'movie.mkv',
          20000000000,
          0,
          0,
          limitGB: 20,
        ).canInspectUnlabelled,
        isFalse,
      );
    },
  );
  test(
    'the selected cap covers automatic picks and pinned editions at open',
    () async {
      var cap = 60;
      final work = OriginalWork(names: ['Fjord'], years: {'2026'});
      final id = Uri.parse('naku-cloud:large');
      final file = OriginalEdition.fromOnline(
        'Fjord.2026.2160p.mkv',
        OriginalOnline(
          OriginalTransport.cloud,
          id,
          cloud: CloudMedia(
            id,
            CinemaQuarkDrive.service,
            49000000000,
            (_) async => throw StateError('not resolved yet'),
            selectionLimitGB: () => cap,
          ),
        ),
        size: 49000000000,
      );
      final matches = OriginalMatches(work, [file]);
      final engine = CinemaOriginalEngine();
      expect(engine.preferred(matches)?.edition, same(file));
      final stream = await engine.open(matches, file, cancel: CancelToken());
      cap = 40;
      expect(engine.preferred(matches, preferredHash: file.hash), isNull);
      await expectLater(
        engine.open(matches, file, cancel: CancelToken()),
        throwsFormatException,
      );
      await stream.close();
    },
  );
  test('measured dimensions outrank provider labels and names', () {
    final f = QuarkFile('film.2160p.mp4', 6000000000, 3840, 2160);
    f.checkVideo(metadataMp4());
    expect(f.belowUhd, isTrue);
    expect(f.verifiedSize, isEmpty);
    f.checkVideo(metadataMp4(width: 3840, height: 1600));
    expect(f.verifiedSize, '3840×1600');
    f.checkVideo(Uint8List(10));
    expect(f.belowUhd, isFalse);
    expect(f.verifiedSize, isEmpty);
    expect(
      QuarkFile('Fjord (2026).mkv', 6000000000, 0, 0).canInspectUnlabelled,
      isTrue,
    );
    expect(
      QuarkFile(
        'Fjord (2026) Sample.mkv',
        6000000000,
        0,
        0,
      ).canInspectUnlabelled,
      isFalse,
    );
  });
  test('film folder and nested exact episode do not admit other works', () {
    final film = OriginalWork(names: ['Fjord'], years: {'2026'});
    final series = OriginalWork(
      names: ['Slow Horses'],
      years: {'2022'},
      season: 1,
      episode: 3,
    );
    expect(
      CinemaCloudIndex.matches(
        film,
        '/Fjord (2026)/Fjord.2160p.BluRay.x265.mkv',
      ),
      isTrue,
    );
    expect(
      CinemaCloudIndex.matches(film, '/Fjord (2026)/Fjord 2.2160p.mkv'),
      isFalse,
    );
    expect(
      CinemaCloudIndex.matches(series, '/Slow Horses/S01/EP03.2160p.mkv'),
      isTrue,
    );
    expect(
      CinemaCloudIndex.matches(series, '/Slow Horses/S02/EP03.2160p.mkv'),
      isFalse,
    );
    expect(
      CinemaCloudIndex.matches(series, '/Slow Horses/S01/EP04.2160p.mkv'),
      isFalse,
    );
  });
  test(
    'opening before ordinary routes arrive retains only the selected identity',
    () {
      final work = OriginalWork(
        names: ['Slow Horses'],
        years: {'2022'},
        season: 1,
        episode: 3,
      );
      final id = Uri.parse('naku-cloud:private-object');
      final file = OriginalEdition.fromOnline(
        'Slow Horses S01E03 UHD.mkv',
        OriginalOnline(
          OriginalTransport.cloud,
          id,
          cloud: CloudMedia(
            id,
            CinemaQuarkDrive.service,
            9999999999,
            (_) async => throw StateError('not resolved yet'),
          ),
        ),
        size: 9999999999,
      );
      final matches = OriginalMatches(work, [file]);
      const title = CinemaTitle(
        id: '2',
        title: '流人',
        sourceId: 'test',
        category: '剧集',
        year: '2022',
      );
      final target = originalPlaybackTarget(title, (
        matches: matches,
        edition: file,
      ));
      final episode = target.title.routes[target.road].episodes[target.episode];
      expect(matches.acceptsEpisode(episode.name), isTrue);
      expect(target.source, originalCatalogSource);
      expect(episode.url, isNot(contains('private-object')));
      expect(target.title.originalReference?.hash, isEmpty);
    },
  );
}
