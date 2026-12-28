import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_classic_sources.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_public_results.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';
import 'package:kazumi/services/platform/naku_device.dart';

final _pages = List.generate(
  60,
  (i) => CinemaEpisode(
    name: 'P${i + 1} · 片段',
    url: 'https://www.bilibili.com/video/BV1234567890?cid=${100 + i}',
  ),
);
final _title = CinemaTitle(
  id: 'bili-upload-BV1234567890',
  sourceId: cinemaDirectSource.id,
  title: '测试合集',
  routes: [CinemaRoute(name: 'B站', episodes: _pages)],
);
CinemaPlaybackCandidate _pick(CinemaTitle item, int index) =>
    CinemaPlaybackCandidate(
      title: item,
      source: cinemaDirectSource,
      routeIndex: 0,
      episodeIndex: index,
    );

class _Uploads extends CinemaClassicSources {
  @override
  Future<List<CinemaPublicVideo>> titleVideos(CinemaTitle work) async => [
    CinemaPublicVideo(bv: 'BV1234567890', title: work.title, rank: 1),
  ];
  @override
  Future<CinemaTitle> selectedVideo(CinemaPublicVideo hit) async => _title;
  @override
  Future<CinemaPlaybackCandidate> preparePart(
    CinemaTitle title,
    int part,
  ) async => _pick(title, part);
}

void main() {
  testWidgets(
    'TV opens multipart result with focus, restores row on Back and preserves selected CID and playlist',
    (tester) async {
      final previous = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = previous);
      final played = <CinemaPlaybackCandidate>[];
      final single = _title.copyWith(
        id: 'bili-short',
        routes: [
          CinemaRoute(name: 'B站', episodes: [_pages[11]]),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CinemaPublicResults(
                work: _title,
                create: _Uploads.new,
                matches: [_pick(single, 0)],
                onPlay: played.add,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('bili-result-1'));
      Focus.of(
        tester.element(find.descendant(of: first, matching: find.text('测试合集'))),
      ).requestFocus();
      await tester.pumpAndSettle();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await press(LogicalKeyboardKey.select);
      expect(find.byType(CinemaTVEpisodePicker), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(played, isEmpty);
      await press(LogicalKeyboardKey.select);
      expect(find.byType(CinemaTVEpisodePicker), findsOneWidget);
      await press(LogicalKeyboardKey.arrowRight);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.select);
      expect(played.single.episodeIndex, 11);
      expect(played.single.episode.url, endsWith('cid=111'));
      expect(played.single.route.episodes.length, 60);
    },
  );

  testWidgets('matched uploads also allow choosing a different page', (
    tester,
  ) async {
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              page = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final choice = cinemaTVPublicRoute(page, _pick(_title, 1));
    await tester.pumpAndSettle();
    expect(find.byType(CinemaTVEpisodePicker), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final result = await choice;
    expect(result!.episodeIndex, 2);
    expect(result.episode.url, endsWith('cid=102'));
    expect(result.route.episodes.length, 60);
  });
}
