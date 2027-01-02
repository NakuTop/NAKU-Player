import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';

class _DirectoryClient implements HttpClient {
  _DirectoryClient(this.port);
  final int port;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  final visits = <String>[];

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.host, CinemaQuarkDrive.service.host);
    expect(url.pathSegments.last, anyOf('token', 'detail'));
    if (url.pathSegments.last == 'detail') {
      final page = url.queryParameters['_page'];
      final fid = url.queryParameters['pdir_fid'];
      visits.add(page == '1' ? fid! : '$fid:$page');
    }
    return client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _Row = Map<String, Object>;
_Row _dir(String id, String name) => {
  'dir': true,
  'fid': id,
  'file_name': name,
};
_Row _movie(String name, {int width = 3840, int gb = 5}) => {
  'fid': name,
  'file_name': name,
  'size': gb * 1000000000,
  'video_width': width,
  'video_height': width * 9 ~/ 16,
};

Future<({List<String> visits, List<QuarkFile> found})> _inspect(
  OriginalWork work,
  Map<String, List<_Row>> tree, {
  bool collection = false,
  int expected = 1,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final http = _DirectoryClient(server.port);
  addTearDown(() async {
    http.client.close(force: true);
    await server.close(force: true);
  });
  server.listen((request) async {
    await request.drain<void>();
    final data = request.uri.path.endsWith('/token')
        ? {'stoken': 'fixture'}
        : {'list': tree[http.visits.last] ?? []};
    request.response.write(jsonEncode({'code': 0, 'data': data}));
    await request.response.close();
  });
  final found = <QuarkFile>[];
  await CinemaQuarkDrive.inspect(
    http,
    Uri.https('pan.quark.cn', '/s/fixture'),
    '',
    connected: false,
    live: () => true,
    requestedWork: work,
    season: work.season,
    matches: (p) => CinemaCloudIndex.matches(work, p, tagged4K: true),
    plausible: (_) => false,
    tagged: true,
    related: (name) =>
        work.keys.any((key) => originalNameKey(name).contains(key)),
    collection: collection,
    lower: (_) {},
    found: found.add,
  );
  expect(http.visits.length, lessThanOrEqualTo(12));
  expect(found, hasLength(expected), reason: http.visits.toString());
  expect(found.every((v) => v.resolve == null), isTrue);
  return (visits: http.visits, found: found);
}

void main() {
  final film = OriginalWork(
    names: ['Northern Lights', '北境之光'],
    years: {'1983'},
  );
  final show = OriginalWork(
    names: ['City Sky', '城市天空'],
    years: {'2020'},
    season: 2,
    episode: 3,
    episodeCount: 8,
  );
  test('Blu-ray subfolders admit a matching feature, not web encodes', () async {
    final r = await _inspect(film, {
      '0': [_dir('bd', 'Northern Lights (1983) 1080p Blu-ray')],
      'bd': [
        _movie('Northern.Lights.1983.WEB-DL.1080p.mkv', width: 1920),
        _movie('Northern.Lights.1983.720p.mkv', width: 1280),
        _movie('Northern.Lights.1983.1080p.mkv', width: 1920),
      ],
    });
    expect(r.found.single.path, endsWith('1983.1080p.mkv'));
    expect(r.found.single.bluRay1080, isFalse);
  });
  test('multiple Blu-rays do not exhaust a later UHD directory', () async {
    final r = await _inspect(film, {
      '0': [
        for (final tag in ['BluRay', 'BDRip', 'BDRemux', '蓝光'])
          _movie('Northern.Lights.1983.$tag.1080p.mkv', width: 1920),
        _dir('u', '2160p'),
      ],
      'u': [_movie('Northern.Lights.1983.2160p.mkv')],
    }, expected: 3);
    expect(r.found.last.width, 3840);
  });
  test('specific film outranks generic UHD folders on a large share', () async {
    final r = await _inspect(film, {
      '0': [
        _dir('film', 'Northern Lights (1983)'),
        for (var i = 0; i < 18; i++) _dir('u$i', '影片$i 4K'),
      ],
      'film': [_movie('Northern.Lights.1983.2160p.mkv')],
    });
    expect(r.visits[1], 'film');
  });
  test('matching title and year outrank identically named reissues', () async {
    final r = await _inspect(film, {
      '0': [
        for (var i = 2000; i < 2015; i++) _dir('u$i', '北境之光 ($i) 4K'),
        _dir('target', 'Northern Lights (1983)'),
      ],
      'target': [_movie('Northern.Lights.1983.2160p.mkv')],
    }, collection: true);
    expect(r.visits[1], 'target');
  });
  test(
    'a delayed second page is not starved by generic UHD siblings',
    () async {
      final r = await _inspect(film, {
        '0': [for (var i = 0; i < 100; i++) _dir('u$i', '影片$i 4K')],
        '0:2': [_dir('film', 'Northern Lights (1983)')],
        'film': [_movie('Northern.Lights.1983.2160p.mkv')],
      });
      expect(r.visits.take(3), ['0', '0:2', 'film']);
    },
  );
  test(
    'decade and year containers can expose an exact title in a collection',
    () async {
      final r = await _inspect(film, {
        '0': [for (var i = 1920; i < 2020; i += 10) _dir('d$i', '$i年代')],
        'd1980': [for (var i = 1980; i < 1990; i++) _dir('y$i', '$i年')],
        'y1983': [
          _movie('Northern.Lights.1983.2160p.mkv'),
          _movie('Other.1983.2160p.mkv'),
        ],
      }, collection: true);
      expect(r.visits, ['0', 'd1980', 'y1983']);
    },
  );
  test(
    'the requested season in a collection is checked even if a title is present only on the files',
    () async {
      final r = await _inspect(show, {
        '0': [for (var i = 1; i <= 15; i++) _dir('s$i', 'Season $i')],
        's2': [
          _movie('Different.S02E03.2160p.mkv'),
          _movie('City.Sky.S02E03.2160p.mkv'),
          _movie('City.Sky.S02E03.4K.mkv', gb: 40),
        ],
      }, collection: true);
      expect(r.visits, ['0', 's2']);
      expect(r.found.single.path, endsWith('City.Sky.S02E03.2160p.mkv'));
    },
  );
  test(
    'a concrete UHD entry is checked before a page of unverified labels',
    () async {
      final r = await _inspect(film, {
        '0': [
          for (var i = 0; i < 9; i++)
            _movie('Northern.Lights.1983.4K.unknown$i.mkv', width: 0),
          _movie('Northern.Lights.1983.4K.verified.mkv'),
        ],
      }, expected: 3);
      expect(r.found.first.width, 3840);
    },
  );
  test('nested format-only directories may carry a dated film identity', () {
    bool matches(String path) =>
        CinemaCloudIndex.matches(film, path, tagged4K: true);
    expect(matches('/北境之光 (1983)/4K/HDR10/北境之光.mkv'), isTrue);
    for (final bad in [
      '/北境之光 (1983)/4K/Other/北境之光.mkv',
      '/北境之光 (1983)/4K/预告/北境之光.mkv',
      '/北境之光 (1983)/4K/1080p/北境之光.mkv',
      '/北境之光 (1984)/4K/HDR10/北境之光.mkv',
      '/北境之光 (1983)/4K/HDR10/北境之光2.mkv',
      '/北境之光 (1983)/4K/HDR10/Other.mkv',
    ]) {
      expect(matches(bad), isFalse, reason: bad);
    }
  });
  test(
    'an opaque member needs a dated title beyond the technical wrappers',
    () {
      CloudFolderIdentity check(String path) =>
          cloudFolderIdentity(film, path, listing: '北境之光 (1983) 4K');
      const name = 'b78fe21d1794f003f1ce107efbc005ab.mp4';
      expect(check('/北境之光 (1983)/4K/HDR10/$name'), CloudFolderIdentity.exact);
      for (final p in [
        '北境之光 (1983)/4K/幕后',
        '北境之光 (1983)/4K/未知目录',
        '北境之光 (1983)/4K/1080p',
        '北境之光 (1984)/4K/HDR10',
      ]) {
        expect(check('/$p/$name'), CloudFolderIdentity.none, reason: p);
      }
    },
  );
  test(
    'release metadata on season directories and numbered files preserves exact episodes',
    () {
      bool matches(String path) =>
          CinemaCloudIndex.matches(show, path, tagged4K: true);
      for (final p in [
        '/City Sky/Season 02/4K/HDR10/03.2160p.WEB-DL.H.265.mkv',
        '/城市天空/第二季 4K HDR10/第三集.2160p.WEB-DL.mkv',
        '/City Sky/4K/S02/2160p/[03].mkv',
      ]) {
        expect(matches(p), isTrue, reason: p);
      }
      for (final p in [
        '/City Sky/Season 01/4K/HDR10/03.2160p.WEB-DL.H.265.mkv',
        '/City Sky/Season 02/4K/HDR10/03-04.2160p.WEB-DL.H.265.mkv',
        '/City Sky/Season 02/4K/HDR10/04.2160p.WEB-DL.H.265.mkv',
        '/City Sky/Season 02/4K/HDR10/03.1080p.WEB-DL.H.265.mkv',
        '/City Sky/Season 02/4K/番外/03.2160p.WEB-DL.H.265.mkv',
        '/City Sky/Season 02/4K/03.S01E03.2160p.WEB-DL.H.265.mkv',
        '/另一部/第二季 4K HDR10/第三集.2160p.WEB-DL.mkv',
        '/City Sky/4K/HDR10/03.2160p.WEB-DL.H.265.mkv',
      ]) {
        expect(matches(p), isFalse, reason: p);
      }
    },
  );
}
