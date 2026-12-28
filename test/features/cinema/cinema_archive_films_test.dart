import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_archive_films.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';

const _item = {
  'identifier': 'lune',
  'title': 'A Trip to the Moon (1902)',
  'licenseurl': 'https://creativecommons.org/publicdomain/mark/1.0/',
  'year': 1902,
  'mediatype': 'movies',
};
const _file = {
  'source': 'original',
  'name': 'Le Voyage dans la Lune.1902.720p.mp4',
  'length': '936.24',
  'size': '309254080',
  'width': 1440,
  'height': 1072,
};
Map _found(List docs) => {
  'response': {'docs': docs},
};
Future<List<CinemaArchiveFilm>> _find(CinemaArchiveFilms library) =>
    library.search(
      title: '月球旅行记',
      year: '1902',
      imdbId: 'tt0000417',
      aliases: ['A Trip to the Moon', 'Le Voyage dans la Lune'],
    );

class _Production extends HttpOverrides {}

/// Real HTTP semantics for redirect/length checks without external traffic.
class _Local implements HttpClient {
  _Local(this.port);
  final int port;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';

  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    expect(url.host, anyOf('archive.org', 'ia800901.us.archive.org'));
    expect(url.scheme, 'https');
    expect(url.userInfo, isEmpty);
    return client.getUrl(
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  void close({bool force = false}) => client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('unidentified films never issue a query or leak a URL', () async {
    final api = CinemaArchiveFilms(
      fetch: (u) async => fail('Unexpected request'),
    );
    addTearDown(api.close);
    for (final year in ['', 'A', '1902 or *', '2199']) {
      expect(await api.search(title: 'Moon', year: year), isEmpty);
    }
    expect(
      await api.search(
        title: 'https://example.com/file?token=hidden',
        year: '1902',
      ),
      isEmpty,
    );
    expect(
      await api.search(title: 'Moon', year: '1902', cancelled: () => true),
      isEmpty,
    );
  });
  test(
    'the query is bounded and does not trust a title, URL, or an arbitrary CC marker',
    () async {
      var calls = 0;
      final api = CinemaArchiveFilms(
        fetch: (u) async {
          calls++;
          expect(u.origin, 'https://archive.org');
          expect(u.path, '/advancedsearch.php');
          expect(
            u.queryParameters['q'],
            allOf(
              contains('year:1902'),
              contains('title:"Le Voyage dans la Lune"'),
              contains('licenseurl:'),
              contains('mediatype:movies'),
            ),
          );
          return _found([
            {..._item, 'title': 'A Trip to the Moon 2'},
            {..._item, 'title': '(1902) A Trip to the Moon (Other Movie) HD'},
            {..._item, 'title': '(1995) A Trip to the Moon HD'},
            {
              ..._item,
              'licenseurl': [_item['licenseurl'], 'unverified'],
            },
            {..._item, 'title': 'A Trip to the Moon: Trailer'},
            {..._item, 'identifier': '../foreign'},
            {..._item, 'identifier': 'teaser-movie'},
            {..._item, 'year': 1999},
            {..._item, 'licenseurl': null},
            {
              ..._item,
              'licenseurl':
                  'https://creativecommons.org.evil/publicdomain/mark/1.0/',
            },
            {
              ..._item,
              'licenseurl': 'https://creativecommons.org/licenses/by/4.0/',
            },
          ]);
        },
      );
      addTearDown(api.close);
      expect(await _find(api), isEmpty);
      expect(calls, 1);
    },
  );
  test(
    'a folder cannot license, relabel or promote a wrong file or UHD release',
    () async {
      for (final changes in [
        {'is_dark': true},
        for (final key in [
          {'title': 'Other'},
          {'identifier': 'other'},
          {'mediatype': 'audio'},
          {'year': '2012', 'date': '1902-03-30'},
          {'year': null, 'date': '1902-14-58'},
          {'year': null, 'date': '1903-01-01'},
          {'year': null, 'publicdate': '1902-08-01'},
          {'imdb': 'tt9999999'},
          {'licenseurl': ''},
          {'access-restricted-item': 'true'},
        ])
          {
            'metadata': {..._item, ...key},
          },
        for (final file in [
          {'source': 'derivative'},
          {'private': true},
          {'length': 120},
          {'width': 3840},
          {'name': 'Moon.webm'},
          {'name': 'A Trip to the Moon (1995).mp4'},
          {'name': 'Trailers/A Trip to the Moon.mp4'},
          {'name': 'A Trip to the Moon 2.1902.mp4'},
          {'name': 'A Trip to the Moon.1902.4K.mkv'},
          {'name': '../A Trip to the Moon.mp4'},
          {'name': 'A Trip to the Moon.1902.srt'},
        ])
          {
            'files': [
              {..._file, ...file},
            ],
          },
      ]) {
        final api = CinemaArchiveFilms(
          fetch: (u) async => u.path == '/advancedsearch.php'
              ? _found([_item])
              : {
                  'metadata': _item,
                  'files': [_file],
                  ...changes,
                },
          createClient: () => fail('No HTTP ranges expected for $changes'),
        );
        expect(await _find(api), isEmpty);
        api.close();
      }
    },
  );
  test(
    'four metadata candidates, two at once, one retry after IO failure',
    () async {
      final perId = <String, int>{};
      int count = 0, active = 0, peak = 0;
      final api = CinemaArchiveFilms(
        fetch: (u) async {
          if (u.path == '/advancedsearch.php') {
            return _found([
              for (int i = 0; i < 30; i++) {..._item, 'identifier': 'film-$i'},
            ]);
          }
          perId.update(u.path, (n) => n + 1, ifAbsent: () => 1);
          count++;
          if (++active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 1));
          active--;
          throw const SocketException('stale');
        },
      );
      addTearDown(api.close);
      expect(await _find(api), isEmpty);
      expect(count, 8);
      expect(perId, hasLength(4));
      expect(perId.values, everyElement(2));
      expect(peak, 2);
    },
  );
  test(
    'deadline and close stop late metadata from starting playback probes',
    () async {
      for (final close in [true, false]) {
        final response = Completer<Map>();
        final api = CinemaArchiveFilms(
          fetch: (u) async => u.path == '/advancedsearch.php'
              ? _found([_item])
              : response.future,
          timeout: const Duration(milliseconds: 35),
          createClient: () => fail('Late request'),
        );
        final result = _find(api);
        await Future<void>.delayed(Duration.zero);
        if (close) api.close();
        expect(await result.timeout(const Duration(seconds: 1)), isEmpty);
        response.complete({
          'metadata': _item,
          'files': [_file],
        });
        await Future<void>.delayed(Duration.zero);
        api.close();
      }
    },
  );
  test(
    'only a validated header and a seekable interior via trusted hosts can win',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seen = <String>[];
      var mode = '';
      server.listen((req) async {
        final res = req.response;
        expect(req.headers.value('authorization'), isNull);
        expect(req.headers.value('cookie'), isNull);
        final range = req.headers.value('range')!;
        seen.add(range);
        if (req.uri.path.startsWith('/download/')) {
          await res.redirect(
            Uri.parse(
              mode == 'host'
                  ? 'https://archive.org.invalid/video.mp4'
                  : 'https://ia800901.us.archive.org/15/items/lune/file.mp4',
            ),
          );
          return;
        }
        final offset = int.parse(range.split('=').last.split('-').first);
        res.statusCode = mode == 'notSeekable' && offset > 0 ? 200 : 206;
        res.headers.set(
          'content-range',
          'bytes $offset-${offset + 63}/${mode == 'replaced' ? 999 : _file['size']}',
        );
        res.headers.contentType = mode == 'html'
            ? ContentType.html
            : ContentType('video', 'mp4');
        final body = List.filled(mode == 'short' ? 63 : 64, 0);
        if (mode != 'notVideo') body.setAll(4, 'ftyp'.codeUnits);
        res.add(body);
        await res.close();
      });
      for (final m in [
        'host',
        'notSeekable',
        'replaced',
        'short',
        'html',
        'notVideo',
        'dateOnly',
        'bilingual',
        'valid',
      ]) {
        mode = m;
        seen.clear();
        final item = m == 'bilingual'
            ? {
                ..._item,
                'title':
                    '(1902) A Trip to the Moon (Le Voyage dans la Lune) [1920x1080] HD',
                'licenseurl': [
                  'https://creativecommons.org/publicdomain/mark/1.0',
                ],
              }
            : _item;
        final api = CinemaArchiveFilms(
          fetch: (u) async => u.path == '/advancedsearch.php'
              ? _found([item])
              : {
                  'metadata': mode == 'dateOnly'
                      ? {
                          ..._item,
                          'year': null,
                          'date': '1902-08-01',
                          'licenseurl':
                              'https://creativecommons.org/publicdomain/zero/1.0/',
                        }
                      : item,
                  'files': [_file],
                },
          createClient: () => _Local(server.port),
        );
        final results = await _find(api);
        api.close();
        if (m != 'valid' && m != 'dateOnly' && m != 'bilingual') {
          expect(results, isEmpty, reason: m);
          expect(seen, isNotEmpty, reason: m);
          continue;
        }
        expect(results.single.identifier, 'lune');
        expect(results.single.videoUrl.pathSegments, [
          'download',
          'lune',
          _file['name'],
        ]);
        expect(results.single.videoUrl.host, 'archive.org');
        expect(seen, ['bytes=0-63', 'bytes=0-63', 'bytes=154627040-154627103']);
      }
    },
  );
  for (final (title, year, aliases) in [
    ('月球旅行记', '1902', ['A Trip to the Moon', 'Le voyage dans la lune']),
    ('福尔摩斯二世', '1924', ['Sherlock Jr.']),
    ('诺斯费拉图', '1922', ['Nosferatu', 'Nosferatu: Eine Symphonie des Grauens']),
  ]) {
    test(
      'live Archive public domain film, header and interior range $title',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final addr = Uri.tryParse(Platform.environment['HTTPS_PROXY'] ?? '');
          if (addr != null &&
              addr.host == '127.0.0.1' &&
              addr.hasPort &&
              addr.userInfo.isEmpty) {
            MacOSSystemProxy.setConfiguration({
              'HTTPSEnable': 1,
              'HTTPSProxy': addr.host,
              'HTTPSPort': addr.port,
            });
            addTearDown(() => MacOSSystemProxy.setConfiguration({}));
          }
          final api = CinemaArchiveFilms();
          addTearDown(api.close);
          final films = await api.search(
            title: title,
            year: year,
            aliases: aliases,
          );
          expect(films, isNotEmpty);
          expect(films.first.year, year);
          expect(films.first.videoUrl.origin, 'https://archive.org');
        }, _Production());
      },
      skip: !const bool.fromEnvironment('NAKU_ARCHIVE_FILMS_LIVE'),
    );
  }
}
