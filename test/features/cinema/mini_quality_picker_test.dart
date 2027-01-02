import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/mini/mini_cloud_client.dart';
import 'package:kazumi/features/cinema/mini/mini_quality_picker.dart';

const _title = CinemaTitle(
  id: '7654321',
  sourceId: 'douban-discovery',
  doubanId: '7654321',
  title: '海边灯火',
  category: '电影',
  year: '2024',
);

class _Drive extends CinemaCloudIndex {
  _Drive({this.uhd = false, this.legacy = false})
    : super.quark(const CinemaCloudConfig(quark: true, bundled: true));
  final bool uhd, legacy;
  final release = Completer<void>();
  int broadened = 0;
  Duration renewDelay = Duration.zero;
  String resolution = '1920×1080';
  @override
  bool get supportsOtherQualities => !legacy;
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
    if (supplemental) {
      if (!explicit) throw StateError('expected an explicit request');
      broadened++;
      await release.future;
      if (broadened > 1 && renewDelay > Duration.zero) {
        await Future<void>.delayed(renewDelay);
      }
    } else if (!uhd) {
      share?.call(
        CloudShare('夸克', '', Uri.parse('mini-media:directory'), '')
          ..lower = QuarkFile('', 0, 1920, 1080),
      );
      return;
    }
    final id = supplemental ? 'hd' : 'uhd';
    // Intentionally return the last result even after cancellation.
    found(
      OriginalEdition.fromOnline(
        '夸克原画',
        OriginalOnline(
          OriginalTransport.cloud,
          Uri.parse('mini-media:$id'),
          source: '夸克',
          miniTicket: '$id-$broadened',
          miniVerified: true,
          miniSupplemental: supplemental,
          miniResolution: supplemental ? resolution : '3840×2160',
        ),
        size: supplemental ? 3000000000 : 16000000000,
      ),
    );
  }
}

Future<OriginalLookup> _mount(WidgetTester tester, _Drive drive) async {
  final lookup = CinemaOriginalSearch(
    identity: (_) async => [],
  ).findForMini(_title, '正片', drive);
  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('详情'))));
  await tester.pump();
  addTearDown(lookup.dispose);
  return lookup;
}

void main() {
  test('resolution is a measured frame, the default gate stays UHD', () {
    for (final d in ['3840×1600', '2880×2160', '3840×2160']) {
      expect(validMiniResolution(d, false), isTrue);
    }
    for (final d in ['1920×1080', '1280×720', '720×480']) {
      expect(validMiniResolution(d, false), isFalse);
      expect(validMiniResolution(d, true), isTrue);
    }
    for (final d in ['', '2160p', '1920x1080', '1×1', '8320×4320']) {
      expect(validMiniResolution(d, true), isFalse);
    }
  });

  test('disc negotiation cannot turn an arbitrary quality into a Blu-ray', () {
    for (final d in ['1920×1080', '1920×804', '1440×1080']) {
      expect(validMiniResolution(d, false, bluRay1080: true), isTrue);
      expect(validMiniResolution(d, true, bluRay1080: true), isFalse);
    }
    for (final d in ['', '1080p', '1280×720', '1920×650', '3840×2160']) {
      expect(validMiniResolution(d, false, bluRay1080: true), isFalse);
    }
  });

  testWidgets(
    'remote selects an inspected alternative exactly once and never promotes it',
    (tester) async {
      final drive = _Drive();
      final lookup = await _mount(tester, drive);
      expect(lookup.canBroadenCloud, isTrue);
      expect(drive.broadened, 0);
      final result = showMiniQualities(tester.element(find.text('详情')), lookup);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      expect(find.textContaining('目录最高 1920×1080'), findsOneWidget);
      drive.release.complete();
      await tester.pumpAndSettle();
      expect(find.text('1920×1080'), findsOneWidget);
      expect(lookup.tvCloudSelection, isNull);
      expect(lookup.playbackMatches?.editions ?? [], isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(MiniQualityPicker), findsNothing);
      final row = await result;
      expect(row?.online?.resolution, '1920×1080');
      final chosen = lookup.selectCloudEdition(row!)!;
      expect(lookup.selectCloudEdition(row), isNull);
      expect(lookup.tvCloudSelection, isNull);
      drive.renewDelay = const Duration(seconds: 12);
      final refresh = lookup.renewTVAlternative(
        chosen,
        current: () => true,
      );
      await tester.pump();
      await tester.pump(drive.renewDelay);
      final fresh = await refresh;
      expect(fresh?.edition.hash, chosen.edition.hash);
      expect(
        fresh?.edition.online?.miniTicket,
        isNot(chosen.edition.online?.miniTicket),
      );
      final abort = Completer<void>();
      final pending = lookup.renewTVAlternative(
        chosen,
        current: () => true,
        cancelled: abort.future,
      );
      await tester.pump();
      abort.complete();
      await tester.pump();
      expect(await pending, isNull);
      await tester.pump(drive.renewDelay);
      drive.renewDelay = Duration.zero;
      drive.resolution = '1280×720';
      expect(
        await lookup.renewTVAlternative(chosen, current: () => true),
        isNull,
      );
      expect(lookup.playbackMatches?.editions ?? [], isEmpty);
    },
  );

  testWidgets('return cancels a pending list without losing the existing UHD', (
    tester,
  ) async {
    final drive = _Drive(uhd: true);
    final lookup = await _mount(tester, drive);
    final initial = lookup.tvCloudSelection!.edition;
    final result = showMiniQualities(tester.element(find.text('详情')), lookup);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    drive.release.complete();
    await tester.pump();
    expect(await result, isNull);
    expect(lookup.otherCloudFiles, isEmpty);
    expect(lookup.tvCloudSelection!.edition, same(initial));
    expect(lookup.canBroadenCloud, isTrue);
  });

  testWidgets('old Mini still offers 4K and never gets a wider request', (
    tester,
  ) async {
    final drive = _Drive(uhd: true, legacy: true);
    final lookup = await _mount(tester, drive);
    expect(lookup.canBroadenCloud, isFalse);
    expect(
      await showMiniQualities(tester.element(find.text('详情')), lookup),
      isNull,
    );
    expect(drive.broadened, 0);
    expect(lookup.tvCloudSelection!.edition.online!.resolution, '3840×2160');
  });
}
