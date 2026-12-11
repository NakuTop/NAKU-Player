import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

void main() {
  test(
    'a saved rerelease year never becomes a candidate premiere or an index query',
    () async {
      const card = CinemaTitle(
        id: 'saved',
        sourceId: 'catalog',
        title: '旧河',
        category: '电影',
        year: '2023',
        doubanId: '1234567',
        imdbId: 'tt7654321',
      );
      final queries = <String>[];
      final lookup = CinemaOriginalSearch(
        identity: (_) async => [
          const CinemaDiscoveryTitle(
            id: '1234567',
            imdbId: 'tt7654321',
            title: '旧河',
            originalTitle: 'Old River',
            year: '1979',
            identityVerified: true,
          ),
        ],
        get: (u) async {
          queries.add(u.queryParameters['q'] ?? u.path);
          if (u.host != 'api.knaben.org') return <String, dynamic>{};
          return {
            'hits': [
              for (final (name, hash) in [
                ('Old River 1979 2160p', 'a'),
                ('Old River 2023 2160p', 'b'),
                ('Old River 1979 trailer 2160p', 'c'),
                ('Old River 1979 1080p', 'd'),
              ])
                {
                  'title': name,
                  'hash': hash * 40,
                  'category': 'Movies',
                  'bytes': 4000000000,
                  'seeders': 5,
                },
            ],
          };
        },
      ).find(card, '正片');
      await lookup.finished;
      expect(queries.any((q) => q.contains('2023')), isFalse);
      expect(queries, contains('Old River 1979'));
      expect(queries, contains('/stream/movie/tt7654321.json'));
      expect(lookup.matches!.work.years, {'1979'});
      expect(lookup.matches!.editions.map((r) => r.hash), ['a' * 40]);
    },
  );

  test(
    'dated searches find archive releases while other indexes are parked',
    () async {
      final stalled = Completer<Object?>();
      const subject = CinemaTitle(
        id: '1979',
        sourceId: 'archive',
        title: 'Old River',
        year: '1979',
        category: '电影',
      );
      final lookup = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (uri) async {
          if (uri.host != 'api.knaben.org' ||
              uri.queryParameters['q'] != 'Old River 1979')
            return stalled.future;
          return {
            'hits': [
              for (final (name, hash) in [
                ('Old River Remastered (1979) 3840×1608', 'a'),
                ('Old River (1979) 4 K', 'b'),
                ('Old River (1988) 4K', 'c'),
                ('Old River (1979) UHD 1080p', 'd'),
                ('Old River II (1979) 4K', 'e'),
              ])
                {
                  'title': name,
                  'hash': hash * 40,
                  'category': 'Movies',
                  'bytes': 4000000000,
                  'seeders': 1,
                },
            ],
          };
        },
      ).find(subject, '正片');
      try {
        await lookup.ready.timeout(const Duration(seconds: 1));
        expect(lookup.done, isFalse);
        expect(
          lookup.matches!.editions.map((e) => e.hash),
          unorderedEquals(['a' * 40, 'b' * 40]),
        );
      } finally {
        stalled.complete({});
        await lookup.finished;
      }
    },
  );

  test(
    'verified crosswalks combine their release names and reject remakes',
    () async {
      const primary = CinemaDiscoveryTitle(
        id: '1234567',
        imdbId: 'tt7654321',
        title: '旧河',
        originalTitle: 'Old River',
        year: '1979',
        identityVerified: true,
      );
      const crosswalk = CinemaDiscoveryTitle(
        id: 'wikidata:Q123456',
        imdbId: 'tt7654321',
        title: '家乡旧河',
        originalTitle: 'Rivière ancienne',
        year: '1979',
        identityVerified: true,
      );
      final subject = primary.metadata.copyWith(year: '');
      expect(subject.imdbId, 'tt7654321');
      final queries = <String>{};
      final lookup = CinemaOriginalSearch(
        identity: (_) async => [primary, crosswalk],
        get: (uri) async {
          queries.add(uri.queryParameters['q'] ?? uri.path);
          if (uri.host != 'torrentio.strem.fun') return {};
          return {
            'streams': [
              for (final (name, hash) in [
                ('Old River.mkv', 'a'),
                ('Rivière ancienne.mkv', 'b'),
                ('Old River (2004).mkv', 'c'),
                ('Old River.1080p.mkv', 'd'),
              ])
                {
                  'name': 'Index\n4K',
                  'infoHash': hash * 40,
                  'behaviorHints': {'filename': name, 'videoSize': 4000000000},
                },
            ],
          };
        },
      ).find(subject, '正片');
      await lookup.finished;
      expect(queries, contains('/stream/movie/tt7654321.json'));
      expect(lookup.matches!.work.years, {'1979'});
      expect(
        lookup.matches!.editions.map((e) => e.hash),
        unorderedEquals(['a' * 40, 'b' * 40]),
      );
    },
  );
  test(
    'an unnumbered drama gets dated and format-specific index searches',
    () async {
      final queries = <String>{};
      final lookup =
          CinemaOriginalSearch(
            identity: (_) async => [],
            get: (uri) async {
              final query = uri.queryParameters['q'] ?? '';
              queries.add(query);
              if (uri.host != 'api.knaben.org' || query != '南城旧事 1998 2160p') {
                return uri.host == 'api.knaben.org' ? {'hits': []} : {};
              }
              return {
                'hits': [
                  for (final (title, hash) in [
                    ('南城旧事 (1998) 第03集 2160p', 'a'),
                    ('南城旧事 (1998) 第04集 2160p', 'b'),
                    ('南城旧事 (2012) 第03集 2160p', 'c'),
                    ('南城旧事之后 (1998) 第03集 2160p', 'd'),
                    ('南城旧事 (1998) S02E03 2160p', 'e'),
                  ])
                    {
                      'title': title,
                      'hash': hash * 40,
                      'category': 'TV',
                      'bytes': 8000000000,
                      'seeders': 5,
                    },
                ],
              };
            },
          ).find(
            const CinemaTitle(
              id: 'drama',
              sourceId: 'test',
              title: '南城旧事',
              year: '1998',
              category: '国产剧',
            ),
            '第3集',
          );
      await lookup.finished;
      expect(queries, contains('南城旧事 1998 2160p'));
      expect(lookup.matches!.editions.map((e) => e.hash), ['a' * 40]);
    },
  );

  test('card ID, translations and exact episode race independently', () async {
    final pending = Completer<Object?>();
    final queries = <String>{};
    const series = CinemaTitle(
      id: 'local',
      sourceId: 'test',
      title: '流人第一季',
      aliases: 'Slow Horses',
      category: '美剧',
      imdbId: 'tt5875444',
      year: '2022',
    );
    final lookup = CinemaOriginalSearch(
      identity: (_) async => [],
      get: (uri) async {
        queries.add(uri.queryParameters['q'] ?? uri.path);
        if (uri.host == 'therarbg.com') {
          return {
            'torrents': [
              for (final (id, tag, hash) in [
                ('tt5875444', 'S01E01', 'a'),
                ('tt5875444', 'S01', 'b'),
                ('tt5875444', 'S02E01', 'c'),
                ('tt5875444', 'S01E02', 'd'),
                ('tt9988776', 'S01E01', 'e'),
              ])
                {
                  'imdb': id,
                  'name': 'Slow.Horses.$tag.2160p.WEB',
                  'infoHash': hash * 40,
                  'size': 9000000000,
                  'seeders': 12,
                },
            ],
          };
        }
        return pending.future;
      },
    ).find(series, '第1集');
    try {
      await lookup.ready.timeout(const Duration(seconds: 2));
      expect(lookup.done, isFalse);
      expect(queries, contains('/api/v1/title/tt5875444/'));
      expect(queries.any((q) => q.contains('流人')), isTrue);
      expect(queries.any((q) => q.contains('Slow Horses')), isTrue);
      expect(
        lookup.matches!.editions.map((e) => e.hash),
        unorderedEquals(['a' * 40, 'b' * 40]),
      );
    } finally {
      pending.complete({});
      await lookup.finished;
    }
  });

  test('metadata between attachments and media respects EBML boundaries', () {
    const id = [0x1f, 0x43, 0xb6, 0x75];
    expect(
      cinemaMkvStartsWithMedia(
        Uint8List.fromList([0x12, 0x54, 0xc3, 0x67, 0x81, 0, ...id]),
      ),
      isTrue,
    );
    expect(
      cinemaMkvStartsWithMedia(Uint8List.fromList([0xec, 0x84, ...id])),
      isFalse,
    );
    expect(
      cinemaMkvStartsWithMedia(Uint8List.fromList([0xec, 0xff, ...id])),
      isFalse,
    );
  });

  test('anime index parses namespaced evidence and fractional GiB', () {
    final rows = parseOriginalAnimeRss(
      '<rss xmlns:n="https://nyaa.si/xmlns/nyaa"><channel><item>'
      '<title>Film 2160p</title><n:infoHash>abc</n:infoHash><n:size>1.5 GiB</n:size>'
      '<n:seeders>12</n:seeders></item></channel></rss>',
    );
    expect(rows['torrents'].single, {
      'name': 'Film 2160p',
      'infohash': 'abc',
      'size_bytes': 3 << 29,
      'seeders': '12',
    });
  });

  test(
    'plain MKV starts from primed bytes while its tail index is stalled',
    () async {
      final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final tail = Completer<void>();
      final requests = <String>[];
      source.listen((req) async {
        final value = req.headers.value('range')!;
        requests.add(value);
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(value)!;
        final a = int.parse(m[1]!), b = int.parse(m[2]!);
        if (a == 60) await tail.future;
        req.response.statusCode = 206;
        req.response.headers.set('Content-Range', 'bytes $a-$b/64');
        req.response.add([for (int i = a; i <= b; i++) i]);
        await req.response.close();
      });
      final view = await CinemaOriginalStreamView.open(
        Uri.parse('http://127.0.0.1:${source.port}/m'),
        64,
        null,
        {
          0: Uint8List.fromList([0, 1, 2, 3]),
        },
        indexSpans: [(start: 60, end: 64)],
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        if (!tail.isCompleted) tail.complete();
        client.close(force: true);
        await view.close();
        await source.close(force: true);
      });
      Future<List<int>> read(String range) async {
        final req = await client.getUrl(view.url);
        req.headers.set('Range', range);
        return (await req.close()).fold<List<int>>([], (a, b) => a..addAll(b));
      }

      expect(await read('bytes=0-3').timeout(const Duration(seconds: 1)), [
        0,
        1,
        2,
        3,
      ]);
      expect(await read('bytes=48-51'), [48, 49, 50, 51]);
      tail.complete();
      expect(await read('bytes=58-63'), [58, 59, 60, 61, 62, 63]);
      expect(
        requests,
        unorderedEquals(['bytes=60-63', 'bytes=48-51', 'bytes=58-59']),
      );
    },
  );

  test(
    'seekable MKV view serves primed bytes and retains the entire attachment',
    () async {
      // Unknown-length Segment, Tracks, a 2 MiB Attachments element, then Cluster.
      final prefix = Uint8List.fromList([
        0x1a,
        0x45,
        0xdf,
        0xa3,
        0x80,
        0x18,
        0x53,
        0x80,
        0x67,
        0xff,
        0x16,
        0x54,
        0xae,
        0x6b,
        0x80,
        0x19,
        0x41,
        0xa4,
        0x69,
        0x10,
        0x20,
        0,
        0,
      ]);
      final cluster = Uint8List.fromList([
        0x1f,
        0x43,
        0xb6,
        0x75,
        0x83,
        7,
        8,
        9,
      ]);
      final original = Uint8List(prefix.length + (2 << 20) + cluster.length)
        ..setAll(0, prefix);
      original.setAll(original.length - cluster.length, cluster);
      original[prefix.length] = 0xa5;
      final layout = cinemaMkvLeadingAttachments(prefix, original.length)!;
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <String>[];
      origin.listen((req) async {
        final range = req.headers.value('range')!;
        requests.add(range);
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final a = int.parse(m[1]!), b = int.parse(m[2]!);
        req.response.statusCode = 206;
        req.response.headers.set(
          'Content-Range',
          'bytes $a-$b/${original.length}',
        );
        req.response.contentLength = b - a + 1;
        req.response.add(Uint8List.sublistView(original, a, b + 1));
        await req.response.close();
      });
      final view = await CinemaOriginalStreamView.open(
        Uri.http('127.0.0.1:${origin.port}', '/movie'),
        original.length,
        layout,
        {layout.end: cluster},
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await view.close();
        await origin.close(force: true);
      });
      Future<List<int>> read(String range, {int status = 206}) async {
        final req = await client.getUrl(view.url);
        req.headers.set('Range', range);
        final res = await req.close();
        expect(res.statusCode, status);
        return res.fold<List<int>>([], (a, b) => a..addAll(b));
      }

      expect(await read('bytes=${layout.end}-${layout.end + 7}'), cluster);
      expect(await read('bytes=0-14'), prefix.take(15));
      expect(await read('bytes=${layout.start}-${layout.start}'), [0xec]);
      expect(await read('bytes=${layout.end - 4}-${layout.end - 1}'), [
        0,
        0,
        0,
        0,
      ]);
      expect(requests, isEmpty);
      final tail = await read('bytes=${original.length}-');
      expect(tail, Uint8List.sublistView(original, layout.start, layout.end));
      expect(await read('bytes=-4'), [0, 0, 0, 0]);
      expect(await read('bytes=999999999-', status: 416), isEmpty);
      final head = await (await client.openUrl('HEAD', view.url)).close();
      expect(head.contentLength, original.length + tail.length);
      expect(await head.isEmpty, isTrue);
    },
  );
}
