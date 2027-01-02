import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_playback_race.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';

final _movie = OriginalWork(names: ['Night Ferry'], years: {'1981'});
final _series = OriginalWork(
  names: ['River'],
  years: {'2020'},
  season: 2,
  episode: 3,
);

OriginalEdition? _index(
  String name, {
  OriginalWork? work,
  String key = 'a',
  int seeds = 5,
}) => parseOriginalIndexRow(work ?? _movie, {
  'name': name,
  'infohash': key * 40,
  'seeders': seeds,
  'size_bytes': 6 << 30,
}, knaben: false);

final _disc = _index('Night.Ferry.1981.1080p.BluRay.AVC.CHS', seeds: 100)!;
final _uhd = _index('Night.Ferry.1981.2160p.WEB-DL.HEVC', key: 'b', seeds: 1)!;
final _pair = OriginalMatches(_movie, [_disc, _uhd]);

class _LiveLookup extends OriginalLookup {
  @override
  bool get cloudBusy => true;

  void publish(OriginalEdition first, [OriginalEdition? next]) {
    this.matches = OriginalMatches(_movie, [first, ?next]);
    notifyListeners();
  }
}

void main() {
  test('keep the verified active raster in a cropped cloud release label', () {
    final uri = Uri.parse('naku-cloud:verified');
    final disc = OriginalEdition.fromOnline(
      'Film',
      OriginalOnline(
        OriginalTransport.cloud,
        uri,
        source: '夸克',
        cloud: CloudMedia(
          uri,
          uri,
          5 << 30,
          (_) async => throw StateError('unexpected'),
          bluRay1080: true,
          verifiedSize: '1920×800',
        ),
      ),
      size: 5 << 30,
    );
    expect(disc.bluRay1080, isTrue);
    expect(disc.label, contains('蓝光 1920×800'));
    expect(disc.label, isNot(contains('1080p')));
  });

  testWidgets(
    'fast Blu-ray discovery does not hide later UHD from automatic playback',
    (tester) async {
      final lookup = _LiveLookup()..publish(_disc);
      addTearDown(lookup.dispose);
      final engine = CinemaOriginalEngine();
      final picked = lookup.firstQuark((m) => engine.preferred(m));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 850));
      lookup.publish(_disc, _uhd);
      await tester.pump();
      expect((await picked)?.edition, _uhd);
    },
  );

  testWidgets(
    'disc alone remains available at timeout and explicit no-wait returns immediately',
    (tester) async {
      final lookup = _LiveLookup()..publish(_disc);
      addTearDown(lookup.dispose);
      final engine = CinemaOriginalEngine();
      final immediate = await lookup.firstQuark(
        (m) => engine.preferred(m),
        grace: Duration.zero,
      );
      expect(immediate?.edition, _disc);
      final picked = lookup.firstQuark((m) => engine.preferred(m));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2701));
      expect((await picked)?.edition, _disc);
    },
  );

  test(
    'BT only adds explicit progressive 1080p disc releases of the same film',
    () {
      for (final tag in [
        'Blu-Ray 1080p',
        'BDRemux.1080p',
        '1080p.BDRip',
        '蓝光 1920x1080',
        '1080P.BRRip',
        'UHD BluRay 1080p',
      ]) {
        final candidate = _index('Night Ferry 1981 $tag');
        expect(candidate?.bluRay1080, isTrue, reason: tag);
        expect(candidate?.label, contains('蓝光 1080p'));
        expect(candidate?.acceptsOriginalFrame(1920, 804), isTrue);
        expect(candidate?.acceptsOriginalFrame(1280, 720), isFalse);
      }
      for (final name in [
        'Night Ferry 1981 1080p WEB-DL',
        'Night Ferry 1981 BluRay 1080p WEBRip',
        'Night Ferry 1981 720p BluRay',
        'Night Ferry 1981 1080i BluRay',
        'Night Ferry 1981 1080p.BluRay.720p',
        'Night Ferry 1981 1080p BluRay sample',
        'Night Ferry II 1981 1080p BluRay',
        'Night Ferry 1982 1080p BluRay',
        'Night Ferry 1981 S01E01 1080p BluRay',
        'Night Ferry 1981 1080p',
        'Night Ferry 1981 BluRay',
      ]) {
        expect(_index(name), isNull, reason: name);
      }
      expect(_movie.matchRelease('Night Ferry 1981 1080p BluRay'), isNull);
      expect(_uhd.acceptsOriginalFrame(1920, 1080), isFalse);
      expect(_uhd.acceptsOriginalFrame(3840, 1608), isTrue);
      expect(
        OriginalEdition.fromOnline(
          _disc.name,
          OriginalOnline(
            OriginalTransport.archive,
            Uri.parse('https://example.org/movie'),
          ),
        ).bluRay1080,
        isFalse,
      );
    },
  );

  test('a disc season pack only admits the right season and right episode', () {
    final pack = _index('River.S02.1080p.BluRay', work: _series)!;
    expect(pack.pack, isTrue);
    for (final scope in ['S02E04', 'S01E03', 'S02E03-E04']) {
      expect(_index('River.$scope.1080p.BluRay', work: _series), isNull);
    }
    final files = [
      const OriginalFile(1, 'River.S02.1080p.BluRay/River.S02E02.mkv', 1 << 30),
      const OriginalFile(
        2,
        'River.S02.1080p.BluRay/River.S02E03 - 1080p.mkv',
        1 << 30,
      ),
      const OriginalFile(3, 'River.S01.1080p.BluRay/River.S01E03.mkv', 1 << 30),
      const OriginalFile(4, 'River.S02.1080p.BluRay/S02E03.WebDL.mkv', 1 << 30),
      const OriginalFile(5, 'River.S02.1080p.BluRay/Other.S02E03.mkv', 1 << 30),
    ];
    expect(originalMainFile(_series, pack, files)?.id, 2);
    expect(
      originalMainFile(_series, pack, files.where((f) => f.id != 2).toList()),
      isNull,
    );
    expect(
      originalMainFile(_movie, _disc, [
        const OriginalFile(3, 'Night.Ferry.2022.1080p.BluRay.mkv', 4 << 30),
      ]),
      isNull,
    );
    expect(
      originalMainFile(_movie, _disc, [
        const OriginalFile(3, 'Night.Ferry.1981.1080p.BluRay.mkv', 4 << 30),
      ])?.id,
      3,
    );
  });

  test(
    'trusted stream labels and file markers combine without accepting web encodes',
    () {
      OriginalEdition? stream(String name, String file, {OriginalWork? work}) =>
          parseOriginalStream(work ?? _movie, {
            'name': name,
            'infoHash': 'a' * 40,
            'behaviorHints': {'filename': file, 'videoSize': 6 << 30},
          }, verifiedIdentity: true);
      expect(
        stream('1080p', 'Night.Ferry.1981.BluRay.mkv')?.bluRay1080,
        isTrue,
      );
      expect(stream('1080p', 'Night.Ferry.1981.WEB-DL.mkv'), isNull);
      expect(
        stream('1080p', 'Night.Ferry.1080p.BluRay.x264.mkv')?.bluRay1080,
        isTrue,
      );
      expect(stream('1080p', 'Night.Ferry.II.1080p.BluRay.x264.mkv'), isNull);
      expect(stream('BluRay 1080p', 'Night.Ferry.1981.720p.mkv'), isNull);
      expect(stream('4K', 'Night.Ferry.1981.UHD.BluRay.1080p.mkv'), isNull);
      expect(
        stream('1080p', 'River.S02.BluRay/E03.mkv', work: _series)?.pack,
        isTrue,
      );
      expect(
        stream('1080p', 'River.S02.BluRay/E04.mkv', work: _series),
        isNull,
      );
    },
  );

  test('UHD outranks a faster subtitled 1080p mirror but manual picks win', () {
    final engine = CinemaOriginalEngine();
    expect(_uhd.compareAvailability(_disc), lessThan(0));
    expect(engine.preferred(_pair)?.edition, _uhd);
    expect(engine.preferred(_pair, preferredHash: _disc.hash)?.edition, _disc);
    engine.record(_pair, _disc, const CinemaVideoMetadata(1920, 1080, 'AVC'));
    engine.record(_pair, _uhd, const CinemaVideoMetadata(1920, 1080, 'AVC'));
    expect(engine.preferred(_pair)?.edition, _disc);
    engine.record(_pair, _disc, const CinemaVideoMetadata(1280, 720, 'AVC'));
    expect(engine.preferred(_pair), isNull);
  });

  test(
    'a dedicated disc query finds releases buried below the broad page',
    () async {
      const movie = CinemaTitle(
        id: 'demo',
        sourceId: 'fixture',
        title: 'Night Ferry',
        category: '电影',
        year: '1981',
      );
      final queries = <String>{};
      final result = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (uri) async {
          final q = uri.queryParameters['q'] ?? '';
          queries.add(q);
          if (uri.host == 'apibay.org') return [];
          if (uri.host == 'api.knaben.org') return {'hits': []};
          if (uri.host == 'torrentio.strem.fun') return {'streams': []};
          return {
            'torrents': [
              if (q == 'Night Ferry 1981 1080p BluRay')
                {
                  'name': _disc.name,
                  'infohash': _disc.hash,
                  'size_bytes': _disc.size,
                  'seeders': 100,
                },
              if (q == 'Night Ferry 2160p')
                {
                  'name': _uhd.name,
                  'infohash': _uhd.hash,
                  'size_bytes': _uhd.size,
                  'seeders': 1,
                },
            ],
          };
        },
      ).find(movie, '正片');
      await result.finished;
      expect(queries, contains('Night Ferry 1981 1080p BluRay'));
      expect(result.matches?.editions.map((e) => e.hash), [
        _uhd.hash,
        _disc.hash,
      ]);
    },
  );

  for (final late in [false, true]) {
    testWidgets(
      'a warm disc yields to playable UHD without unbounded waiting (late $late)',
      (tester) async {
        final pending = Completer<OriginalStream>();
        OriginalStream ready() => OriginalStream(
          Uri.parse('http://127.0.0.1/media'),
          const {},
          const OriginalFile(1, 'file.mkv', 1 << 30),
          () async {},
        );
        final race = OriginalPlaybackRace(
          first: (matches: _pair, edition: _uhd),
          alternate: (matches: _pair, edition: _disc),
          nextCandidate: (_) => null,
          hedgeDelay: Duration.zero,
          prepare: (s, _) async => s.edition == _uhd ? pending.future : ready(),
        );
        final pick = race.take();
        await tester.pump();
        await tester.pump(Duration(milliseconds: late ? 2000 : 650));
        pending.complete(ready());
        await tester.pump();
        final chosen = await pick;
        expect(chosen?.selection.edition, late ? _disc : _uhd);
        race.close();
        await chosen?.stream.close();
      },
    );
  }
}
