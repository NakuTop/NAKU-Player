import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';

class _CountingMembers extends CloudSeasonMembers {
  _CountingMembers(super.names);
  int scans = 0;
  @override
  Iterator<String> get iterator {
    scans++;
    return super.iterator;
  }
}

class _MockDirectory implements HttpClient {
  _MockDirectory(this.port);
  final int port;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  final requests = <String>[];

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.host, CinemaQuarkDrive.service.host);
    final kind = url.pathSegments.last;
    // No probing or per-episode URL grants are necessary to measure coverage.
    expect(kind, anyOf('token', 'detail'));
    requests.add(kind);
    return client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final work = OriginalWork(
    names: ['Euphoria', '亢奋'],
    years: {'2019'},
    season: 1,
    episode: 1,
    episodeCount: 8,
  );
  Map<String, Object> movie(
    String name, {
    String? fid,
    int sizeGB = 7,
    int width = 3840,
  }) => {
    'file_name': name,
    'size': sizeGB * 1000000000,
    'fid': fid ?? name,
    'video_width': width,
    'video_height': width > 0 ? width * 9 ~/ 16 : 0,
  };
  Map<String, Object> folder(String fid, String name) => {
    'dir': true,
    'fid': fid,
    'file_name': name,
    'size': 150000000000,
  };
  Future<Set<int>> inspect(
    Map<String, List<Map<String, Object>>> tree, {
    String title = '亢奋 第一季 Euphoria Season 1',
    OriginalWork? target,
    int season = 1,
    int limitGB = 40,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final http = _MockDirectory(server.port);
    addTearDown(() async {
      http.client.close(force: true);
      await server.close(force: true);
    });
    server.listen((request) async {
      await request.drain<void>();
      final data = request.uri.path.endsWith('/token')
          ? {'stoken': 'fixture'}
          : {'list': tree[request.uri.queryParameters['pdir_fid']] ?? []};
      request.response.write(jsonEncode({'code': 0, 'data': data}));
      await request.response.close();
    });
    final episodes = <int>{};
    final subject = target ?? work;
    await CinemaQuarkDrive.inspect(
      http,
      Uri.https('pan.quark.cn', '/s/test123'),
      '',
      connected: false,
      season: season,
      requestedWork: subject,
      listingTitle: title,
      limitGB: limitGB,
      seasonEpisodes: (row) {
        expect(row, isNotEmpty);
        expect(() => row.add(80), throwsUnsupportedError);
        episodes.addAll(row);
      },
      live: () => true,
      matches: (path) =>
          CinemaCloudIndex.matches(subject, path, tagged4K: true),
      plausible: (_) => false,
      tagged: true,
      related: (_) => true,
      collection: false,
      lower: (_) {},
      found: (_) {},
    );
    expect(http.requests.first, 'token');
    expect(http.requests.where((r) => r == 'token'), hasLength(1));
    return episodes;
  }

  test(
    'coverage uses distinct work and season coordinates within the file limit',
    () async {
      final tree = {
        '0': [
          movie('Euphoria.S01E01.2160p.mkv'),
          movie('Euphoria.S01E01.4K.mp4'),
          movie('Euphoria.S01E02.2160p.mkv', fid: 'shared'),
          movie('Euphoria.S01E03.2160p.mkv', fid: 'shared'),
          movie('Euphoria.S01E03.2160p.mp4', sizeGB: 40),
          movie('Euphoria.S01E04.2160p.mkv', width: 1920),
          movie('Euphoria.S01E04.1080p.mkv'),
          movie('Euphoria.S02E04.2160p.mkv'),
          movie('Euphoria.S01E05.2160p.mkv', sizeGB: 0),
          movie('Euphoria.S01E05.Special.2160p.mkv'),
          movie('Euphoria.S01E05.2160p.srt'),
          movie('Euphoria.S01E06-E07.2160p.mkv'),
          movie('Euphoria.S01E06.2160p.预告.mp4'),
          movie('Euphoria.S01E06.2160p.附录.mp4'),
          movie('Euphoria.S01E06.2160p.幕后.mp4'),
          movie('Other.S01E06.2160p.mkv'),
          movie('Euphoria.S01E07.2160p.mkv', width: 0),
          movie('Euphoria.S01E08.mkv', width: 0),
          movie('Euphoria.S01E09.2160p.mkv'),
          movie('Euphoria.S01E00.2160p.mkv'),
        ],
      };
      expect(await inspect(tree), {1, 2, 7});
      expect(await inspect(tree, limitGB: 60), {1, 2, 3, 7});
      expect(await inspect(tree, season: 2), isEmpty);
    },
  );
  test(
    'real anonymised season folder counts only this season, never specials',
    () async {
      final tree = {
        '0': [folder('root', 'K.F HBO高分剧集 全3季 4K.HDR&杜比视界')],
        'root': [
          folder('s1', '第一季 4K.HDR&杜比视界'),
          folder('s2', '第二季 4K.HDR&杜比视界'),
          folder('extras', '特别篇 全2集 4K'),
        ],
        's1': [
          for (var i in [1, 2, 3, 5, 6, 7, 8])
            movie('S01E0$i.2019.2160p.MAX.WEB-DL.x265.DV.HDR.DDP5.1-组.mkv'),
        ],
        's2': [movie('Euphoria.S01E04.2160p.mkv')],
        'extras': [movie('Euphoria.S01E04.2160p.Only.mkv')],
      };
      expect(await inspect(tree), {1, 2, 3, 5, 6, 7, 8});
      expect(await inspect(tree, title: '另一部 第一季 Other Season 1'), isEmpty);
    },
  );
  test('numbered members need a scoped directory and preserve gaps', () async {
    final tree = {
      '0': [folder('main', 'Slow Horses S02'), folder('other', 'Other S02')],
      'main': [
        movie('01.mkv'),
        movie('03.mkv'),
        movie('第4集.mp4'),
        movie('05.1080p.mkv'),
      ],
      'other': [movie('02.mkv')],
    };
    expect(
      await inspect(
        tree,
        season: 2,
        title: '流人第二季',
        target: OriginalWork(
          names: ['Slow Horses', '流人'],
          years: {'2022'},
          season: 2,
          episode: 2,
          episodeCount: 6,
        ),
      ),
      {1, 3, 4},
    );
  });
  test(
    '99 anonymised members require one evidence scan, not one per target',
    () {
      final titles = ['亢奋', 'Euphoria'];
      final years = {'2019'};
      String member(int e) => 'S01E$e.2019.2160p.MAX.WEB-DL.x265.mkv';
      final rows = [for (var i = 1; i < 100; i++) member(i)];
      final siblings = _CountingMembers(rows);
      final shared = siblings.subset(rows);
      expect(shared, same(siblings));
      bool check(int i, CloudSeasonMembers page) => cloudListedEpisode(
        OriginalWork(names: titles, years: years, season: 1, episode: i),
        '/K.F 高分剧集 全3季 4K/第一季 4K.HDR/${member(i)}',
        listing: '亢奋 第一季 Euphoria Season 1',
        siblings: page,
      );
      for (var i = 1; i < 100; i++) {
        expect(check(i, shared), isTrue);
        expect(shared.uniqueEpisode(member(i)), isTrue);
      }
      expect(siblings.scans, 1);
      final duplicates = CloudSeasonMembers([member(1), member(2), member(2)]);
      expect(check(1, duplicates), isFalse);
      expect(duplicates.uniqueEpisode(member(2)), isFalse);
      final mixed = CloudSeasonMembers([...rows, 'Different.S01E1.2160p.mkv']);
      // Self exclusion is episode-based; the duplicate still blocks autoplay.
      expect(check(1, mixed), isTrue);
      expect(mixed.uniqueEpisode(member(1)), isFalse);
      expect(check(2, mixed), isFalse);
      final filtered = mixed.subset(rows);
      expect(check(2, filtered), isTrue);
      expect(check(2, mixed), isFalse);
    },
  );
  test(
    'a full, potentially truncated page cannot establish anonymous episodes',
    () async {
      final tree = {
        '0': [folder('root', 'K.F HBO高分剧集 全3季 4K.HDR&杜比视界')],
        'root': [folder('s1', '第一季 4K.HDR&杜比视界')],
        's1': [
          for (var i in [1, 2, 3, 4, 5, 6, 7, 8])
            movie('S01E0$i.2019.2160p.MAX.WEB-DL.x265.DV.HDR.DDP5.1-组.mkv'),
          for (var i = 0; i < 92; i++) movie('subtitle_$i.srt'),
        ],
      };
      expect(await inspect(tree), isEmpty);
    },
  );
}
