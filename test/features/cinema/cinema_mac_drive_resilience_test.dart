import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_prefetch.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_cloud_sidecar.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'cinema_video_metadata_test.dart'
    show metadataBox, metadataMp4, hevcConfig;

class _LiveLookup extends OriginalLookup {
  @override
  bool get cloudBusy => true;
  bool get listening => hasListeners;

  void publish(OriginalMatches value) {
    this.matches = value;
    notifyListeners();
  }
}

class _Missing extends CinemaCloudIndex {
  _Missing() : super.quark(const CinemaCloudConfig(quark: true, bundled: true));
  int attempts = 0;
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
    attempts++;
    if (explicit && current()) found(_video('recovered'));
  }
}

OriginalEdition _video(String name, {int? dv, int size = 10000000000, bool slow = false}) {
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
        (_) async => throw StateError('unexpected'),
        segmented: true,
        verifiedSize: '3840×1600',
        slowAt: slow ? DateTime.now() : null,
        dvProfile: dv,
      ),
    ),
    size: size,
  );
}

void main() {
  final film = OriginalWork(names: ['峡湾', 'Fjord'], years: {'2026'});
  test('a lighter same-episode 4K may end the slow-start comparison early', () {
    final tv = OriginalWork(names: ['Fixture'], years: {'2024'},
        season: 1, episode: 3);
    final other = OriginalWork(names: ['Fixture'], years: {'2024'},
        season: 1, episode: 4);
    final big = _video('big', size: 7000000000, slow: true);
    final small = _video('small', size: 3900000000, slow: true);
    final fast = _video('fast');
    final matches = OriginalMatches(tv, [big, small, fast]);
    final first = (matches: matches, edition: big);
    final choice = (matches: matches, edition: small);
    final found = big.online!.cloud!.slowAt!;
    expect(originalQuarkChoiceWindow(first, now: found).inMilliseconds, 2700);
    expect(
      originalQuarkChoiceWindow(
        first,
        now: found.add(const Duration(milliseconds: 2400)),
      ).inMilliseconds,
      300,
    );
    expect(
      originalQuarkChoiceWindow(first, now: found.add(const Duration(seconds: 5))),
      Duration.zero,
    );
    expect(originalQuarkChoiceWindow((matches: matches, edition: fast)), Duration.zero);
    expect(originalQuarkReadyInstead(first, choice), isTrue);
    expect(originalQuarkReadyInstead(first, first), isFalse);
    expect(originalQuarkReadyInstead(first,
        (matches: OriginalMatches(other, [small]), edition: small)), isFalse);
    expect(originalQuarkReadyInstead(choice, first), isFalse);
    final engine = CinemaOriginalEngine();
    final slow = OriginalMatches(tv, [big, small]);
    expect(engine.preferred(slow)?.edition, same(small));
    expect(engine.preferred(slow, preferredHash: big.hash)?.edition, same(big));
  });

  test('a pending detail lookup may replace the first heavy result before opening', () async {
    final first = _video('large', size: 38000000000, slow: true);
    final small = _video('light', size: 11000000000, slow: true);
    final lookup = _LiveLookup();
    addTearDown(lookup.dispose);
    final current = OriginalMatches(film, [first]);
    lookup.publish(current);
    final engine = CinemaOriginalEngine();
    final result = lookup.firstQuark(
      (matches) => engine.preferred(matches),
      available: engine.preferred(current),
    );
    lookup.publish(OriginalMatches(film, [first, small]));
    expect((await result.timeout(const Duration(milliseconds: 300)))?.edition, same(small));
    expect(lookup.listening, isFalse);
  });

  test('a fast initial result is returned without waiting for more directories', () async {
    final fast = _video('original', size: 28000000000);
    final lookup = _LiveLookup()..publish(OriginalMatches(film, [fast]));
    addTearDown(lookup.dispose);
    final result = lookup.firstQuark((matches) => CinemaOriginalEngine().preferred(matches));
    expect((await result.timeout(const Duration(milliseconds: 300)))?.edition, same(fast));
    expect(lookup.listening, isFalse);
  });

  test(
    'a user tap recovers immediately from a background miss and joins concurrent taps',
    () async {
      final drive = _Missing();
      final engine = CinemaOriginalSearch(
        cloudIndex: drive,
        quarkPlaybackOnly: true,
        identity: (_) async => [],
        get: (_) async => null,
      );
      final lookup = engine.findForPlayback(
        const CinemaTitle(
          id: 'a',
          sourceId: 'test',
          title: '峡湾',
          category: '电影',
          year: '2026',
        ),
        '正片',
        includeArchive: false,
      );
      await lookup.finished;
      await lookup.nextAvailable((m) => m, playback: true);
      expect(lookup.cloudFiles, isEmpty);
      final before = drive.attempts;
      lookup
        ..ensureCloudSearch()
        ..ensureCloudSearch();
      final result = await lookup.firstQuark(
        (m) => CinemaOriginalEngine().preferred(m),
      );
      expect(result?.edition.name, 'recovered.mkv');
      expect(drive.attempts, before + 1);
    },
  );
  test('an exact dated slash alias nominates a directory, never a sequel', () {
    final w = OriginalWork(names: ['以他人之名'], years: {'2026'});
    CloudFilmHint? hint(String name) =>
        cloudFilmHint(w, {'note': name}, quark: true);
    expect(hint('以他人之名/以他之人(2026)【4K.DoVi】【高码率】【悬疑/惊悚】'), isNotNull);
    expect(hint('以他人之名2/以他之人(2026)【4K】'), isNull);
    expect(hint('以他人之名/以他之人(2024)【4K】'), isNull);
    expect(hint('以他人之名/以他之人(2026)【1080p】'), isNull);
  });
  test(
    'verified movie with slash-separated genres survives cold reopen without its grant',
    () async {
      final dir = await Directory.systemTemp.createTemp('naku-film-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/movie.json');
      CloudSeasonLibrary library() => CloudSeasonLibrary(() async => file);
      final now = DateTime.now();
      final hit =
          CloudShare(
              '夸克',
              '峡湾 Fjord(2026)【4K.DV.HDR】【高码率】【外挂简英双语特效字幕】【剧情/惊悚】',
              Uri.parse('https://pan.quark.cn/s/public001'),
              '',
            )
            ..files.add(
              QuarkFile(
                  '/峡湾 (2026)/Fjord.2026.DV.HDR.2160p.WEB-DL.H265.mkv',
                  17145000000,
                  3840,
                  1600,
                )
                ..video = const CinemaVideoMetadata(3840, 1600, 'HEVC')
                ..resolve = (_) async => throw StateError('stale'),
            );
      await library().remember(film, hit, now);
      final recalling = await library().recall(film, now);
      expect(recalling, hasLength(1));
      expect(recalling.single.files, isEmpty);
      expect(
        await library().recall(
          OriginalWork(names: ['峡湾'], years: {'2025'}),
          now,
        ),
        isEmpty,
      );
    },
  );
  test(
    'sidecars match the same release and never a different film, part or episode',
    () {
      List<String> list(OriginalWork work, String movie, List<String> files) =>
          cloudSubtitleCandidates(work, movie, [
            for (final name in files)
              {'fid': '1', 'file_name': name, 'size': 5000},
            {'fid': 'x', 'file_name': 'Fjord.2026.zh.ass', 'size': 30000000},
          ]).map((r) => r['file_name'] as String).toList();
      expect(
        list(film, 'Fjord.2026.2160p.mkv', [
          'Fjord.2026.2160p.srt',
          'Fjord.2026.2160p.chs.ass',
          'Fjord.2026.2160p.en.srt',
          'Fjord.2020.简体.ass',
          'Other.zh.ass',
          '../Fjord.2026.cht.srt',
          'Fjord.2026.s01e01.srt',
          'foo.zip',
        ]),
        ['Fjord.2026.2160p.chs.ass', 'Fjord.2026.2160p.srt'],
      );
      final series = OriginalWork(
        names: ['Series'],
        years: {'2021'},
        episode: 3,
        season: 1,
      );
      expect(
        list(series, 'Series.S01E03.mkv', [
          'Series.S01E03.chs.srt',
          'Series.S01E04.chs.srt',
          'Series.S02E03.chs.srt',
        ]),
        ['Series.S01E03.chs.srt'],
      );
    },
  );
  test(
    'DV profile comes from track boxes, without conflating HDR fallback and P5',
    () {
      final bytes = metadataMp4(
        codec: 'dvh1',
        children: [
          ...metadataBox('hvcC', hevcConfig(153)),
          ...metadataBox('dvcC', [1, 0, 10, 5, 0]),
        ],
      );
      final v = cinemaVideoMetadata(bytes)!;
      expect(v.dvProfile, 5);
      expect(v.hevcLevelIdc, 153);
      expect(
        cinemaVideoMetadata(
          metadataMp4(
            codec: 'hvc1',
            children: metadataBox('dvvC', [1, 0, 16, 5, 16]),
          ),
        )!.dvProfile,
        8,
      );
      expect(
        cinemaVideoMetadata(
          metadataMp4(codec: 'hvc1', children: metadataBox('dvcC', [1, 0, 10])),
        )!.dvProfile,
        isNull,
      );
      List<int> tag(List<int> id, List<int> data) => [
        ...id,
        0x80 + data.length,
        ...data,
      ];
      final track = tag(
        [0xae],
        [
          ...tag([0x83], [1]),
          ...tag([0x86], 'V_MPEGH/ISO/HEVC'.codeUnits),
          ...tag(
            [0xe0],
            [
              ...tag([0xb0], [15, 0]),
              ...tag([0xba], [8, 112]),
            ],
          ),
          ...tag(
            [0x41, 0xe4],
            [
              ...tag([0x41, 0xe7], 'dvcC'.codeUnits),
              ...tag([0x41, 0xed], [1, 0, 10, 5, 0]),
            ],
          ),
        ],
      );
      expect(
        cinemaVideoMetadata(
          Uint8List.fromList([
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
            ...tag([0x16, 0x54, 0xae, 0x6b], track),
          ]),
        )!.dvProfile,
        5,
      );
    },
  );
  test(
    'automatic route prefers compatible original, but manual choice wins',
    () {
      final p5 = _video('small', dv: 5, size: 8000000000);
      final hdr = _video('hdr', dv: 8);
      final m = OriginalMatches(film, [p5, hdr]);
      final engine = CinemaOriginalEngine();
      expect(engine.preferred(m)?.edition, same(hdr));
      expect(engine.preferred(m, preferredHash: p5.hash)?.edition, same(p5));
    },
    skip: !Platform.isMacOS,
  );
  test(
    'repair only a blocked prefix with a validated suffix while later blocks drain',
    () async {
      final release = Completer<void>();
      addTearDown(() => release.complete());
      final offsets = <int>[];
      const size = 512 * 1024;
      final reader = CinemaCloudPrefetch(
        fetch: (a, b) async* {
          offsets.add(a);
          if (a == 0) {
            yield List.filled(21, 7);
            await release.future;
          }
          yield List.filled(b - a, 7);
        },
        horizon: () => size,
        cancelled: () => false,
        playing: () => true,
        mediaRead: true,
        canRepairGap: () => true,
        gapTimeout: const Duration(milliseconds: 35),
      );
      final output = await reader
          .read(0, size)
          .expand((x) => x)
          .toList()
          .timeout(const Duration(seconds: 2));
      expect(output.length, size);
      expect(output.every((v) => v == 7), isTrue);
      expect(offsets.where((x) => x == 21), hasLength(1));
    },
  );
}
