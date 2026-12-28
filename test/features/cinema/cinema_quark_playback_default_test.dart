import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';

import 'cinema_video_metadata_test.dart' show metadataMp4;

class _Drive extends CinemaCloudIndex {
  _Drive() : super.quark(const CinemaCloudConfig(quark: true));

  int calls = 0;
  final finish = Completer<void>();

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
    if (!explicit) return;
    calls++;
    await finish.future;
    if (!current()) return;
    found(_edition('ambiguous', manual: true));
    found(_edition('verified'));
  }
}

OriginalEdition _edition(
  String name, {
  bool manual = false,
  int size = 6000000000,
}) {
  final id = Uri.parse('naku-cloud:$name');
  return OriginalEdition.fromOnline(
    '$name.mkv',
    OriginalOnline(
      OriginalTransport.cloud,
      id,
      source: '夸克',
      cloud: CloudMedia(
        id,
        CinemaQuarkDrive.service,
        size,
        (_) async => throw StateError('no download'),
        verifiedSize: '3840×1600',
        segmented: true,
        manualOnly: manual,
      ),
    ),
    size: size,
  );
}

void main() {
  test(
    'Quark strictly limits individual originals, including stale or pinned offers',
    () async {
      const limit = 40000000000;
      final work = OriginalWork(names: ['Fjord'], years: {'2026'});
      final small = _edition('small', size: limit - 1);
      final engine = CinemaOriginalEngine();
      expect(CinemaQuarkDrive.acceptsSize(small.size), isTrue);
      expect(
        QuarkFile('episode.mkv', limit - 1, 3840, 1600).eligible(tagged: true),
        isTrue,
      );
      for (final size in [0, limit, limit + 1, 111848489424]) {
        expect(CinemaQuarkDrive.acceptsSize(size), isFalse);
        expect(
          QuarkFile('episode.mkv', size, 3840, 2160).eligible(tagged: true),
          isFalse,
        );
        expect(
          QuarkFile('episode.mkv', size, 0, 0).canInspectUnlabelled,
          isFalse,
        );
        final oversized = _edition('large', size: size);
        final matches = OriginalMatches(work, [oversized, small]);
        expect(
          engine.preferred(matches, preferredHash: oversized.hash)?.edition,
          same(small),
        );
        await expectLater(
          engine.open(matches, oversized, cancel: CancelToken()),
          throwsFormatException,
        );
      }
    },
  );
  test('same episode chooses the lighter verified file unless pinned', () {
    final work = OriginalWork(
      names: ['亢奋', 'Euphoria'], years: {'2019'}, season: 1, episode: 1,
    );
    final larger = _edition('larger', size: 8575214663);
    final smaller = _edition('smaller', size: 8444950697);
    final matches = OriginalMatches(work, [larger, smaller]);
    final engine = CinemaOriginalEngine();
    expect(engine.preferred(matches)?.edition, same(smaller));
    expect(engine.preferred(matches, preferredHash: larger.hash)?.edition, same(larger));
  });
  test('season premiere enrichment retains the verified episode without flashing empty', () async {
    final drive = _Drive()..finish.complete();
    final identity = Completer<List<CinemaDiscoveryTitle>>();
    final lookup = CinemaOriginalSearch(
      identity: (_) => identity.future,
      cloudIndex: drive,
      quarkPlaybackOnly: true,
      get: (_) async => null,
    ).findForPlayback(
      const CinemaTitle(
        sourceId: 'test', id: 's2', title: '亢奋 第二季', aliases: 'Euphoria',
        year: '2022', category: '剧集',
      ),
      '第1集', includeArchive: true,
    );
    lookup.ensureCloudSearch();
    final found = await lookup.nextAvailable((m) => m, playback: true, budget: const Duration(seconds: 2));
    expect(found, isNotNull);
    var lost = false;
    lookup.addListener(() {
      if (lookup.playbackMatches == null) lost = true;
    });
    identity.complete([
      const CinemaDiscoveryTitle(
        id: '1234567', title: '亢奋 第二季', originalTitle: 'Euphoria Season 2',
        year: '2022', kind: 'tv', seriesPremiere: '2019', identityVerified: true, episodeCount: 8,
      ),
    ]);
    await lookup.nextAvailable<Object>((_) => null, playback: true, budget: const Duration(seconds: 2));
    expect(lookup.work?.years, containsAll(['2022','2019']));
    expect(lost, isFalse);
    expect(lookup.playbackMatches?.work.episode, 1);
  });

  final film = OriginalWork(names: ['千与千寻', 'Spirited Away'], years: {'2001'});
  const hash = 'fb3eb015cd6b8b7b4c7a72a125703fc5';
  CloudFolderIdentity match(String path, {String listing = ''}) =>
      cloudFolderIdentity(film, path, listing: listing);

  test('an opaque file can inherit a dated single-film folder', () {
    for (final path in [
      '/千与千寻 (2001) 4K/$hash.mkv',
      '/电影合集/Spirited.Away.2001/4K/afG13vDq7mK4.mp4',
      '/千与千寻.2001/8a5c137d-9965-4c97-b15b-a98356be3d33.mkv',
      '/千与千寻 2001/���.2160p.mkv',
      '/千与千寻.2001.2160p/12345678901234.mp4',
    ]) {
      expect(match(path), CloudFolderIdentity.exact, reason: path);
    }
    expect(
      match('/千与千寻/$hash.mkv', listing: 'Spirited Away (2001) 4K'),
      CloudFolderIdentity.exact,
    );
    expect(match('/千与千寻/$hash.mkv'), CloudFolderIdentity.manual);
  });
  test(
    'never borrow a listing by itself, a sequel, an extra or an unrelated folder',
    () {
      for (final path in [
        '/$hash.mkv',
        '/千与千寻 2001/另一部电影.mkv',
        '/千与千寻 2001/Interstellar2.mkv',
        '/千与千寻 2002/$hash.mp4',
        '/千与千寻2 2001/$hash.mp4',
        '/千与千寻 2001/预告/$hash.mkv',
        '/千与千寻 2001/Extras/$hash.mkv',
        '/千与千寻 2001/$hash.1080p.mkv',
        '/千与千寻 2001/$hash.zip',
        '/千与千寻 2001/Other/$hash.mkv',
        '/千与千寻 2001/$hash.S01E02.mp4',
        '/千与千寻 2001/$hash.Sample.mp4',
        '/电影合集/$hash.mkv',
        '/千与千寻 2001/Season2/$hash.mp4',
      ]) {
        expect(
          match(path, listing: '千与千寻 2001'),
          CloudFolderIdentity.none,
          reason: path,
        );
      }
    },
  );
  test('episode identity must survive obfuscation', () {
    final work = OriginalWork(
      names: ['Slow Horses', '流人'],
      years: {'2022'},
      season: 1,
      episode: 2,
    );
    CloudFolderIdentity series(String path) =>
        cloudFolderIdentity(work, path, listing: '流人 S01');
    expect(series('/Slow Horses S01/E02.$hash.mkv'), CloudFolderIdentity.exact);
    expect(series('/Slow Horses S01/第2集-$hash.mkv'), CloudFolderIdentity.exact);
    expect(series('/Slow Horses S01/E01.$hash.mkv'), CloudFolderIdentity.none);
    expect(series('/Slow Horses S02/E02.$hash.mkv'), CloudFolderIdentity.none);
    expect(series('/Slow Horses S01/$hash.mkv'), CloudFolderIdentity.manual);
  });
  test('only a unique member with an actual UHD track may auto play', () {
    final file = QuarkFile('/千与千寻 2001/$hash.mkv', 9000000000, 3840, 2160);
    file.matchFolder(match(file.path), oneMember: true);
    expect(file.manualOnly, isTrue);
    file.checkVideo(metadataMp4());
    expect(file.manualOnly, isTrue);
    file.checkVideo(metadataMp4(width: 3840, height: 1600));
    expect(file.manualOnly, isFalse);
    file.matchFolder(match(file.path), oneMember: false);
    expect(file.manualOnly, isTrue);
    file.matchFolder(CloudFolderIdentity.manual, oneMember: true);
    expect(file.manualOnly, isTrue);
  });
  test('memory pressure releases dormant entries but keeps the live picker and grants',()async {
    final drive=_Drive()..finish.complete();
    final search=CinemaOriginalSearch(identity:(_)async=>[],cloudIndex:drive,quarkPlaybackOnly:true,get:(_)async=>null);
    const title=CinemaTitle(id:'t',sourceId:'test',title:'峡湾',year:'2026',category:'电影');
    OriginalLookup open()=>search.findForPlayback(title,'正片',includeArchive:true);
    final active=open();
    void visible(){}
    active.addListener(visible);
    active.ensureCloudSearch();
    await active.nextAvailable<Object>((_)=>null,playback:true,budget:const Duration(seconds:2));
    expect(active.playbackDone,isTrue);
    search.releaseIdleLookups();
    expect(open(),same(active));
    active.removeListener(visible);
    search.releaseIdleLookups();
    expect(open(),isNot(same(active)));
    expect(active.cloudFiles,hasLength(2));
  });

  test(
    'Mac lookup is opt-in, respects a pending search and never starts a BT query',
    () async {
      final drive = _Drive();
      var reads = 0;
      final search = CinemaOriginalSearch(
        identity: (_) async => [],
        cloudIndex: drive,
        quarkPlaybackOnly: true,
        get: (_) async {
          reads++;
          return null;
        },
      );
      const title = CinemaTitle(
        sourceId: 'test',
        id: 'a',
        title: '峡湾',
        year: '2026',
        category: '电影',
      );
      final lookup = search.findForPlayback(title, '正片', includeArchive: true);
      await lookup.nextAvailable<Object>((_) => null, playback: true);
      expect(drive.calls, 0);
      expect(lookup.playbackDone, isTrue);
      lookup.ensureCloudSearch();
      lookup.ensureCloudSearch();
      expect(lookup.playbackDone, isFalse);
      final result = lookup.nextAvailable((m) => m, playback: true);
      drive.finish.complete();
      final playable = await result.timeout(const Duration(seconds: 2));
      expect(playable!.editions.single.name, 'verified.mkv');
      expect(drive.calls, 1);
      expect(lookup.requestedIndexes, isEmpty);
      expect(reads, 0);
      expect(lookup.cloudFiles, hasLength(2));
      final manual = lookup.selectCloudEdition(lookup.cloudFiles.first)!;
      expect(manual.edition.online!.cloud!.manualOnly, isTrue);
      expect(
        CinemaOriginalEngine().preferred(manual.matches)!.edition.name,
        'verified.mkv',
      );
      expect(lookup.matches, isNull);
      final transfer = search.find(title, '正片');
      expect(transfer, same(search.find(title, '正片')));
      expect(transfer, isNot(same(lookup)));
      await transfer.finished;
      expect(reads, greaterThan(0));
      expect(lookup.requestedIndexes, isEmpty);
      search.invalidate(title, '正片');
      final next = search.findForPlayback(title, '正片', includeArchive: false);
      expect(next, isNot(same(lookup)));
      await next.finished;
    },
  );
}
