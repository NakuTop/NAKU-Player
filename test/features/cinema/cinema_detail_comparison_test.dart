import 'dart:async';
import 'package:kazumi/services/platform/naku_device.dart';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_detail_comparison.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';
import 'package:kazumi/features/cinema/cinema_route_probe.dart';

const first = CinemaSource(
  id: 'maccms-zuid',
  name: '最大',
  kind: CinemaSourceKind.maccms,
  url: 'https://first.example',
);
const second = CinemaSource(
  id: 'maccms-juliang',
  name: '巨量',
  kind: CinemaSourceKind.maccms,
  url: 'https://second.example',
);
CinemaTitle movie(CinemaSource source, {bool card = false}) => CinemaTitle(
  id: 'movie',
  sourceId: source.id,
  title: '同一电影',
  category: '恐怖片',
  year: '2026',
  routes: card
      ? []
      : [
          CinemaRoute(
            name: 'm3u8',
            episodes: [
              for (final version in ['TD', 'HD', '4K'])
                CinemaEpisode(
                  name: version,
                  url: 'https://${source.id}.example/$version.m3u8',
                ),
            ],
          ),
        ],
);

class Repository extends CinemaRepository {
  final calls = <String>[];
  Completer<CinemaTitle>? firstPending;
  CinemaTitle Function(CinemaSource source)? respond;
  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async {
    calls.add(source.id);
    if (source.id == first.id && firstPending != null) {
      return firstPending!.future;
    }
    return respond?.call(source) ?? movie(source);
  }
}

class Probe extends CinemaMediaProbe {
  Probe() : super(transport: CinemaMediaTransport(dio: Dio()));
  final calls = <String>[];
  final tokens = <CancelToken>[];
  Completer<CinemaMediaProbeResult>? blocker;
  CinemaMediaProbeResult Function(String)? respond;
  final byUrl = <String, Completer<CinemaMediaProbeResult>>{};
  @override
  Future<CinemaMediaProbeResult> measure(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
  }) async {
    calls.add(url);
    if (cancel != null) tokens.add(cancel);
    if (byUrl[url] case final pending?) return pending.future;
    if (blocker != null) return blocker!.future;
    if (respond != null) return respond!(url);
    return CinemaMediaProbeResult(
      ok: true,
      elapsedMs: 30,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
      firstByteMs: 20,
      mbps: url.contains('juliang') ? 999 : 12,
      width: url.contains('TD')
          ? 7680
          : url.contains('4K')
          ? 3840
          : 1920,
      height: url.contains('TD')
          ? 4320
          : url.contains('4K')
          ? 2160
          : 1080,
    );
  }
}

void main() {
  for (final tv in [false, true]) {
    group('Android full HD comparison TV=$tv', () {
      setUp(() {
        NakuDevice.isTV = tv;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
      });
      tearDown(() {
        NakuDevice.isTV = false;
        debugDefaultTargetPlatformOverride = null;
      });
      CinemaMediaProbeResult sample(int latency, {int height = 1080}) =>
          CinemaMediaProbeResult(
            ok: true,
            elapsedMs: latency,
            width: height == 720 ? 1280 : 1920,
            height: height,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
            bitrate: 6000000,
            mbps: 23,
          );
      CinemaTitle regular(CinemaSource source, {int roads = 1}) =>
          movie(source).copyWith(
            routes: [
              for (var i = 0; i < roads; i++)
                CinemaRoute(
                  name: 'm3u8-$i',
                  episodes: [
                    CinemaEpisode(
                      name: '正片',
                      url: 'https://${source.id}.example/$i.m3u8',
                    ),
                  ],
                ),
            ],
          );
      CinemaDetailComparison compare(
        List<CinemaSource> sources,
        List<CinemaTitle> variants,
        Probe probe, {
        Repository? repository,
        int Function(CinemaPlaybackCandidate)? positionFor,
      }) {
        final comparison = CinemaDetailComparison(
          title: variants.first,
          source: sources.first,
          sources: sources,
          variants: variants.skip(1),
          repository: repository ?? Repository(),
          probe: probe,
          preferFullHD: true,
          fastStart: true,
          positionFor: positionFor,
        );
        addTearDown(() => probe.transport.dio.close(force: true));
        addTearDown(comparison.dispose);
        return comparison;
      }

      testWidgets('Android detail gives a 1080p challenger time after a quick 650p', (tester) async {
        final hd = Completer<CinemaMediaProbeResult>();
        final probe = Probe()
          ..respond = (_) => sample(20, height: 650);
        probe.byUrl['https://${second.id}.example/0.m3u8'] = hd;
        final comparison = compare([first, second], [regular(first), regular(second)], probe);
        final done = comparison.start();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 3600));
        final pending = comparison.running;
        hd.complete(sample(3600));
        await tester.pump();
        await done;
        debugDefaultTargetPlatformOverride = null;
        expect(pending, isTrue);
        expect(comparison.measuredRecommendation?.source.id, second.id);
      });

      test('Android detail recovers a transient failure without a manual refresh', () async {
        final probe = Probe();
        var reads = 0;
        probe.respond = (url) => url.contains(first.id)
            ? sample(25, height: 650)
            : ++reads == 1
            ? const CinemaMediaProbeResult(ok: false, elapsedMs: 400, reason: '连接超时')
            : sample(140);
        final comparison = compare([first, second], [regular(first), regular(second)], probe);
        await comparison.start();
        expect(comparison.measuredRecommendation?.source.id, second.id);
        expect(probe.calls, hasLength(3));
      });

      test('Android detail reads an HLS master again if its first rendition is low', () async {
        final probe = Probe();
        probe.respond = (_) => probe.calls.length == 1
            ? CinemaMediaProbeResult(
                ok: true,
                elapsedMs: 20,
                width: 1152,
                height: 650,
                qualityEvidence: CinemaQualityEvidence.videoHeader,
                mbps: 22,
                hlsVariants: [Uri.parse('https://cdn.example/low.m3u8')],
              )
            : sample(80);
        final comparison = compare([first], [regular(first)], probe);
        await comparison.start();
        expect(comparison.results.values.single.exactFullHD, isTrue);
        expect(probe.calls, hasLength(2));
      });

      test('Android detail finishes a short HD sample before settling for 650p', () async {
        final probe = Probe();
        probe.respond = (url) => url.contains(first.id)
            ? sample(15, height: 650)
            : CinemaMediaProbeResult(
                ok: true,
                elapsedMs: 200,
                width: 1920,
                height: 1080,
                qualityEvidence: CinemaQualityEvidence.videoHeader,
                bitrate: 6000000,
                sampleBytes: 131072,
                segmentBytes: 3000000,
                mbps: 3.5,
                tvCompletion: Future.value(sample(450)),
              );
        final comparison = compare([first, second], [regular(first), regular(second)], probe);
        await comparison.start();
        expect(comparison.measuredRecommendation?.source.id, second.id);
        expect(comparison.results[comparison.measuredRecommendation!.key]?.mbps, 23);
        expect(probe.calls, hasLength(2));
      });

      test('Android detail retries a failed catalogue without replacing the working fallback', () async {
        final probe = Probe()
          ..respond = (url) => sample(80, height: url.contains(first.id) ? 650 : 1080);
        final repository = Repository();
        repository.respond = (source) {
          if (repository.calls.length == 1) throw TimeoutException('offline');
          return regular(source);
        };
        final comparison = compare([first, second], [regular(first), movie(second, card: true)],
            probe, repository: repository);
        await comparison.start();
        expect(comparison.measuredRecommendation?.source.id, second.id);
        expect(repository.calls, [second.id, second.id]);
        expect(probe.calls, hasLength(2));
      });

      test('Android detail keeps the verified fallback after one failed master recheck', () async {
        final low = CinemaMediaProbeResult(
          ok: true, elapsedMs: 15, width: 1152, height: 650, mbps: 14,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
          hlsVariants: [Uri.parse('https://cdn.example/low.m3u8')],
        );
        final probe = Probe();
        probe.respond = (_) => probe.calls.length == 1
            ? low
            : const CinemaMediaProbeResult(ok: false, elapsedMs: 800, reason: '视频连接失败');
        final comparison = compare([first], [regular(first)], probe);
        await comparison.start();
        await comparison.start();
        expect(probe.calls, hasLength(2));
        expect(comparison.results.values.single, same(low));
        expect(comparison.playbackSample(comparison.measuredRecommendation!), same(low));
      });

      test('Android keeps an available regular fallback if the second sample is UHD only', () async {
        final low = CinemaMediaProbeResult(
          ok: true, elapsedMs: 15, width: 1152, height: 650, mbps: 14,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
          hlsVariants: [Uri.parse('https://cdn.example/low.m3u8')],
        );
        final probe = Probe();
        probe.respond = (_) => probe.calls.length == 1
            ? low
            : const CinemaMediaProbeResult(
                ok: true, elapsedMs: 50, width: 3840, height: 2160,
                qualityEvidence: CinemaQualityEvidence.videoHeader,
              );
        final comparison = compare([first], [regular(first)], probe);
        await comparison.start();
        expect(probe.calls, hasLength(2));
        expect(comparison.measuredRecommendation, isNotNull);
        expect(comparison.results.values.single, same(low));
      });

      test('Android detail hands off a pending master recheck instead of the low rendition', () async {
        final full = Completer<CinemaMediaProbeResult>();
        final probe = Probe();
        probe.respond = (url) {
          probe.byUrl[url] = full;
          return CinemaMediaProbeResult(
            ok: true, elapsedMs: 15, width: 1152, height: 650, mbps: 14,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
            hlsVariants: [Uri.parse('https://cdn.example/low.m3u8')],
          );
        };
        final comparison = compare([first], [regular(first)], probe);
        final done = comparison.start();
        await Future<void>.delayed(Duration.zero);
        expect(probe.calls, hasLength(2));
        expect(comparison.playbackSample(comparison.measuredRecommendation!), isNull);
        final target = CinemaRouteProbeBatch.plan(comparison.candidates).single;
        final transfer = comparison.handoff()!;
        final received = transfer.take(target)!;
        full.complete(sample(180));
        expect((await received)?.exactFullHD, isTrue);
        await done;
        await transfer.drained;
        transfer.cancel();
      });

      test(
        'initial and manual starts cover all providers and allow a faster late exact match',
        () async {
          final sources = List.generate(
            12,
            (i) => first.copyWith(id: 'race-$i'),
          );
          final probe = Probe();
          final comparison = compare(
            sources,
            sources.map(regular).toList(),
            probe,
          );
          for (final refresh in [false, true]) {
            probe.calls.clear();
            probe.tokens.clear();
            for (final source in sources) {
              probe.byUrl['https://${source.id}.example/0.m3u8'] = Completer();
            }
            final done = comparison.start(refresh: refresh);
            await Future<void>.delayed(Duration.zero);
            expect(probe.calls.toSet(), probe.byUrl.keys.toSet());
            probe.byUrl.values.first.complete(sample(300));
            await Future<void>.delayed(Duration.zero);
            expect(comparison.measuredRecommendation?.source.id, 'race-0');
            expect(probe.tokens.skip(1).every((t) => !t.isCancelled), isTrue);
            for (final gate in probe.byUrl.values.skip(1).take(10)) {
              gate.complete(sample(10, height: 800));
            }
            probe.byUrl.values.last.complete(sample(85));
            await done;
            expect(comparison.results, hasLength(12));
            expect(comparison.measuredRecommendation?.source.id, 'race-11');
          }
        },
      );

      test(
        'newly discovered sources still compete after the first pass finished',
        () async {
          final probe = Probe()
            ..respond = (url) => sample(url.contains(second.id) ? 90 : 240);
          final comparison = compare([first, second], [regular(first)], probe);
          await comparison.start();
          expect(comparison.measuredRecommendation?.source.id, first.id);
          comparison.addVariants([regular(second)]);
          while (comparison.running) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(comparison.measuredRecommendation?.source.id, second.id);
          expect(probe.calls, hasLength(2));
          final targets = CinemaRouteProbeBatch.plan(comparison.candidates);
          final transfer = comparison.handoff()!;
          for (final target in targets) {
            final candidate = target.candidates.single;
            expect(
              await transfer.take(target)!,
              same(comparison.results[candidate.key]),
            );
            expect(transfer.take(target), isNull);
          }
          await transfer.drained;
          transfer.cancel();
        },
      );

      test(
        'slow catalogue and blocked primary cannot hold a sibling on the same source',
        () async {
          final firstGate = Completer<CinemaMediaProbeResult>();
          final repository = Repository()..firstPending = Completer();
          final probe = Probe()
            ..byUrl['https://${second.id}.example/0.m3u8'] = firstGate
            ..respond = (_) => sample(250);
          final comparison = compare(
            [second, first],
            [regular(second, roads: 2), movie(first, card: true)],
            probe,
            repository: repository,
          );
          final ready = Completer<void>();
          comparison.addListener(() {
            if (comparison.measuredRecommendation != null &&
                !ready.isCompleted) {
              ready.complete();
            }
          });
          final done = comparison.start();
          await ready.future.timeout(const Duration(seconds: 1));
          expect(probe.calls, hasLength(2));
          expect(comparison.measuredRecommendation?.routeIndex, 1);
          expect(repository.firstPending!.isCompleted, isFalse);
          firstGate.complete(sample(5, height: 720));
          repository.firstPending!.complete(regular(first));
          await done;
          expect(comparison.forVariant(regular(second))?.routeIndex, 1);
          expect(comparison.measuredForSource(second.id)?.routeIndex, 1);
          expect(probe.calls, hasLength(3));
        },
      );

      test(
        'two hung paths do not hide the last HD mirror on one source',
        () async {
          final probe = Probe();
          for (var i = 0; i < 2; i++) {
            probe.byUrl['https://${first.id}.example/$i.m3u8'] = Completer();
          }
          probe.respond = (url) =>
              sample(180, height: url.endsWith('/13.m3u8') ? 1080 : 720);
          final comparison = compare(
            [first],
            [regular(first, roads: 14)],
            probe,
          );
          final ready = Completer<void>();
          comparison.addListener(() {
            if (comparison.measuredRecommendation?.routeIndex == 13 &&
                !ready.isCompleted) {
              ready.complete();
            }
          });
          final done = comparison.start();
          await ready.future.timeout(const Duration(seconds: 2));
          expect(probe.calls.toSet(), hasLength(14));
          for (final blocked in probe.byUrl.values) {
            blocked.complete(sample(1, height: 720));
          }
          await done;
          expect(comparison.measuredRecommendation?.routeIndex, 13);
        },
      );

      test('navigation inherits finished and running reads together', () async {
        final pending = Completer<CinemaMediaProbeResult>();
        final probe = Probe()..respond = (_) => sample(230);
        probe.byUrl['https://${second.id}.example/0.m3u8'] = pending;
        final comparison = compare(
          [first, second],
          [regular(first), regular(second)],
          probe,
        );
        final done = comparison.start();
        await Future<void>.delayed(Duration.zero);
        expect(comparison.measuredRecommendation?.source.id, first.id);
        final targets = CinemaRouteProbeBatch.plan(comparison.candidates);
        final transfer = comparison.handoff()!;
        await done;
        final active = transfer.take(
          targets.firstWhere((t) => t.candidates.single.source.id == second.id),
        )!;
        final complete = await transfer.take(
          targets.firstWhere((t) => t.candidates.single.source.id == first.id),
        )!;
        expect(complete?.elapsedMs, 230);
        expect(pending.isCompleted, isFalse);
        pending.complete(sample(85));
        expect((await active)?.elapsedMs, 85);
        await transfer.drained;
        expect(probe.calls, hasLength(2));
        transfer.cancel();
      });

      test(
        'an old shared probe cannot become fresh on opening the detail page',
        () async {
          final probe = Probe()
            ..respond = (_) => CinemaMediaProbeResult(
              ok: true,
              elapsedMs: 55,
              sampledAt: DateTime.now().subtract(const Duration(seconds: 20)),
              width: 1920,
              height: 1080,
              mbps: 28,
              qualityEvidence: CinemaQualityEvidence.videoHeader,
            );
          final comparison = compare([first], [regular(first)], probe);
          await comparison.start();
          expect(
            comparison.playbackSample(comparison.measuredRecommendation!),
            isNull,
          );
          expect(comparison.handoff(), isNull);
        },
      );

      test(
        'changing resume position cannot inherit a completed HLS sample',
        () async {
          var position = 0;
          final probe = Probe()..respond = (_) => sample(90);
          final comparison = compare(
            [first],
            [regular(first)],
            probe,
            positionFor: (_) => position,
          );
          await comparison.start();
          final choice = comparison.measuredRecommendation!;
          expect(comparison.playbackSample(choice), isNotNull);
          position = 120;
          expect(comparison.playbackSample(choice), isNull);
          expect(comparison.handoff(), isNull);
        },
      );
    });
  }

  test(
    'automatic show launch uses a playable opening, even from a reversed feed',
    () async {
      final title = CinemaTitle(
        id: 'test-main',
        sourceId: first.id,
        title: '山海的餐桌',
        category: '大陆综艺',
        year: '2026',
        routes: [
          CinemaRoute(
            name: 'HLS',
            episodes: [
              for (final (i, name) in [
                '花絮',
                '第4期上',
                '第叁期加更',
                '第3期【下】',
                '第3期（上）',
              ].indexed)
                CinemaEpisode(name: name, url: 'https://first.example/$i.m3u8'),
            ],
          ),
        ],
      );
      final probe = Probe();
      final comparison = CinemaDetailComparison(
        title: title,
        source: first,
        variants: [],
        sources: [first],
        repository: Repository(),
        probe: probe,
        preferFullHD: true,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await comparison.start();
      expect(comparison.measuredRecommendation?.episodeIndex, 4);
      expect(probe.calls, ['https://first.example/4.m3u8']);
    },
  );

  test('TV keeps probing after a fast cropped stream in the same source', () async {
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = false);
    final probe = Probe()
      ..respond = (url) {
        final full = url.endsWith('/4K.m3u8');
        return CinemaMediaProbeResult(
          ok: true, elapsedMs: full ? 280 : 20, mbps: full ? 16 : 60,
          width: 1920, height: full ? 1080 : 800,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
      };
    final comparison = CinemaDetailComparison(
      title: movie(first), source: first, variants: [],
      sources: [first], repository: Repository(), probe: probe,
      preferFullHD: true, fastStart: true,
    );
    addTearDown(comparison.dispose);
    addTearDown(() => probe.transport.dio.close(force: true));
    await comparison.start();
    expect(probe.calls, contains(endsWith('/HD.m3u8')));
    expect(comparison.measuredRecommendation?.episode.name, '4K');
    expect(comparison.measuredForSource(first.id)?.key, comparison.measuredRecommendation?.key);
  });
  test('TV probes regular HLS hidden behind a 4K label if ordinary versions are SD', () async {
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = false);
    final probe = Probe()
      ..respond = (url) {
        final hd = url.contains('4K');
        return CinemaMediaProbeResult(
          ok: true, elapsedMs: 10, mbps: hd ? 12 : 80,
          width: hd ? 1920 : 1280, height: hd ? 1080 : 720,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
      };
    final comparison = CinemaDetailComparison(
      title: movie(first), source: first, variants: [],
      sources: [first], repository: Repository(), probe: probe,
      preferFullHD: true, fastStart: true,
    );
    addTearDown(comparison.dispose);
    addTearDown(() => probe.transport.dio.close(force:true));
    await comparison.start();
    expect(comparison.measuredRecommendation?.episode.name, '4K');
    expect(probe.calls, isNot(contains(contains('/TD.m3u8'))));
  });
  test('TV recommends and opens the same HD edition, even with a faster SD one', () async {
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = false);
    final probe = Probe()
      ..respond = (url) {
        final hd = url.contains('4K');
        return CinemaMediaProbeResult(
          ok: true, elapsedMs: 10, mbps: hd ? 12 : 80,
          width: hd ? 1920 : 1280, height: hd ? 1080 : 720,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
      };
    final comparison = CinemaDetailComparison(
      title: movie(first), source: first, variants: [],
      sources: [first], repository: Repository(), probe: probe,
      preferFullHD: true, fastStart: true,
    );
    addTearDown(comparison.dispose);
    addTearDown(() => probe.transport.dio.close(force:true));
    await comparison.start();
    expect(comparison.forVariant(movie(first))?.key, comparison.measuredRecommendation?.key);
    expect(comparison.measuredForSource(first.id)?.key, comparison.measuredRecommendation?.key);
  });
  test(
    'opening playback adopts only identical outstanding reads and cancels the rest',
    () async {
      final probe = Probe()..blocker = Completer<CinemaMediaProbeResult>();
      addTearDown(() => probe.transport.dio.close(force: true));
      final comparison = CinemaDetailComparison(
        title: movie(first),
        source: first,
        variants: [movie(second)],
        sources: [first, second],
        repository: Repository(),
        probe: probe,
        preferFullHD: true,
        fastStart: true,
      );
      final session = comparison.start();
      await Future<void>.delayed(Duration.zero);
      final target = CinemaRouteProbeBatch.plan(
        comparison.candidates,
      ).firstWhere((c) => c.url == probe.calls.first);
      final transfer = comparison.handoff()!;
      comparison.dispose();
      await session;
      expect(probe.tokens.first.isCancelled, isFalse);
      final otherHeaders = CinemaRouteProbeTarget(target.url, {
        'x-version': 'other',
      }, target.hls)..candidates.addAll(target.candidates);
      expect(transfer.take(otherHeaders), isNull);
      final inherited = transfer.take(target)!;
      expect(transfer.take(target), isNull);
      const result = CinemaMediaProbeResult(ok: true, elapsedMs: 128);
      probe.blocker!.complete(result);
      expect(await inherited, same(result));
      await transfer.drained;
      expect(comparison.results, isEmpty);
      expect(probe.calls.where((url) => url == target.url), hasLength(1));
      transfer.cancel();
    },
  );
  test(
    'detail exposes sustainable full HD immediately and releases all completed reads',
    () async {
      final sources = List.generate(6, (i) => first.copyWith(id: 'race-$i'));
      final probe = Probe();
      for (final source in sources) {
        probe.byUrl['https://${source.id}.example/HD.m3u8'] = Completer();
      }
      final comparison = CinemaDetailComparison(
        title: movie(sources.first),
        source: sources.first,
        variants: sources.map(movie),
        sources: sources,
        repository: Repository(),
        probe: probe,
        preferFullHD: true,
        fastStart: true,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      final result = comparison.start();
      await Future<void>.delayed(Duration.zero);
      expect(probe.calls.length, sources.length);
      final slowTokens = probe.tokens.toList();
      const low = CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 5,
        mbps: 30,
        width: 1280,
        height: 720,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
      const notSustainable = CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 8,
        mbps: 5,
        bitrate: 6000000,
        width: 1920,
        height: 1080,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
      probe.byUrl.values.first.complete(low);
      probe.byUrl.values.elementAt(1).complete(notSustainable);
      await Future<void>.delayed(Duration.zero);
      expect(slowTokens.last.isCancelled, isFalse);
      probe.byUrl.values.last.complete(
        const CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 15,
          mbps: 25,
          bitrate: 8000000,
          width: 1920,
          height: 1080,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        ),
      );
      if (cinemaAndroidMedia) {
        await Future<void>.delayed(Duration.zero);
        expect(comparison.measuredRecommendation?.source.id, sources.last.id);
        for (final gate in probe.byUrl.values) {
          if (!gate.isCompleted) gate.complete(low);
        }
      }
      await result;
      expect(comparison.measuredRecommendation?.source.id, sources.last.id);
      expect(probe.tokens.every((token) => token.isCancelled), isTrue);
    },
  );

  test(
    'a main show waits for a broadcast instead of choosing a bonus',
    () async {
      CinemaTitle show(CinemaSource provider, String route, String episode) =>
          CinemaTitle(
            id: 'show',
            sourceId: provider.id,
            title: '周末旅行 第四季',
            category: '大陆综艺',
            year: '2026',
            routes: [
              CinemaRoute(
                name: route,
                episodes: [
                  CinemaEpisode(name: episode, url: '${provider.url}/HD.m3u8'),
                ],
              ),
            ],
          );
      final extra = show(first, '加更版 HLS', '第4期');
      final main = show(second, 'HLS', '第4期');
      final probe = Probe();
      final comparison = CinemaDetailComparison(
        title: extra,
        source: first,
        variants: [],
        sources: [first, second],
        repository: Repository(),
        probe: probe,
        preferFullHD: true,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await comparison.start();
      expect(probe.calls, isEmpty);
      expect(comparison.recommended, isNull);
      comparison.addVariants([main]);
      await comparison.start();
      while (comparison.running) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(probe.calls, ['${second.url}/HD.m3u8']);
      expect(comparison.measuredRecommendation?.title.key, main.key);
    },
  );

  test(
    'the fastest measured full HD wins even if another full HD provider is in the first batch',
    () async {
      final sources = List.generate(
        6,
        (n) => first.copyWith(id: 'provider-$n'),
      );
      final probe = Probe()
        ..respond = (url) {
          final late = url.contains('provider-5.');
          final full = late || url.contains('provider-0.');
          return CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 10,
            width: full ? 1920 : 1280,
            height: full ? 1080 : 720,
            mbps: late
                ? 35
                : full
                ? 12
                : 110,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
        };
      final compare = CinemaDetailComparison(
        title: movie(sources.first),
        source: sources.first,
        variants: sources.map(movie),
        sources: sources,
        repository: Repository(),
        probe: probe,
        preferFullHD: true,
      );
      addTearDown(compare.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await compare.start();
      expect(compare.measuredRecommendation?.source.id, 'provider-5');
      expect(
        compare
            .results[compare.measuredRecommendation!.key]!
            .confirmedQualityTier,
        1080,
      );
    },
  );
  for (final succeeds in [true, false]) {
    test(
      '1080p comparison bounds parallelism and measures every regular source while leaving UHD untouched ($succeeds)',
      () async {
        final sources = List.generate(
          8,
          (i) => first.copyWith(id: 'source-$i'),
        );
        final probe = Probe()..blocker = Completer<CinemaMediaProbeResult>();
        final comparison = CinemaDetailComparison(
          title: movie(sources.first),
          source: sources.first,
          variants: sources.take(6).map(movie),
          sources: sources,
          repository: Repository(),
          probe: probe,
          preferFullHD: true,
        );
        addTearDown(comparison.dispose);
        addTearDown(() => probe.transport.dio.close(force: true));
        final firstPass = comparison.start();
        await Future<void>.delayed(Duration.zero);
        expect(probe.calls, hasLength(2));
        expect(probe.calls, everyElement(endsWith('/HD.m3u8')));
        probe.blocker!.complete(
          CinemaMediaProbeResult(
            ok: succeeds,
            elapsedMs: 10,
            width: succeeds ? 1920 : null,
            height: succeeds ? 1080 : null,
            qualityEvidence: succeeds
                ? CinemaQualityEvidence.videoHeader
                : CinemaQualityEvidence.unknown,
          ),
        );
        await firstPass;
        expect(probe.calls, hasLength(6));
        comparison.addVariants(sources.skip(6).map(movie));
        await comparison.start();
        while (comparison.running) {
          await Future<void>.delayed(Duration.zero);
        }
        const afterDiscovery = 8;
        expect(probe.calls, hasLength(afterDiscovery));
        expect(probe.calls, everyElement(endsWith('/HD.m3u8')));
        expect(comparison.streaming4K?.episode.name, '4K');
        expect(comparison.measuredRecommendation != null, succeeds);
        await comparison.start(refresh: true);
        expect(probe.calls.length, 2 * afterDiscovery);
      },
    );
  }

  test(
    'one mixed HLS route offers both buttons after a single HD sample',
    () async {
      final probe = Probe()..blocker = Completer<CinemaMediaProbeResult>();
      final title = movie(first).copyWith(
        routes: [
          const CinemaRoute(
            name: 'HLS',
            episodes: [
              CinemaEpisode(
                name: '正片',
                url: 'https://film.example/master.m3u8',
              ),
            ],
          ),
        ],
      );
      final comparison = CinemaDetailComparison(
        title: title,
        source: first,
        variants: [],
        sources: [first],
        repository: Repository(),
        probe: probe,
        preferFullHD: true,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      probe.blocker!.complete(
        const CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 20,
          width: 1920,
          height: 1080,
          hasUhdVariant: true,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        ),
      );
      await comparison.start();
      final hd = comparison.measuredRecommendation!;
      expect(comparison.isUltraHD(hd), isFalse);
      expect(comparison.streaming4K?.key, hd.key);
      expect(probe.calls, ['https://film.example/master.m3u8']);
    },
  );

  test(
    'when the first two HD servers refuse media, a playable Ruyi result becomes the default',
    () async {
      final ruyi = first.copyWith(id: 'maccms-ruyi', name: '如意影视');
      final sources = [first, second, ruyi];
      final probe = Probe()
        ..respond = (url) => url.contains(ruyi.id)
            ? const CinemaMediaProbeResult(
                ok: true,
                elapsedMs: 16,
                width: 1920,
                height: 1080,
                qualityEvidence: CinemaQualityEvidence.videoHeader,
              )
            : const CinemaMediaProbeResult(
                ok: false,
                elapsedMs: 18,
                reason: 'HTTP 403',
              );
      final comparison = CinemaDetailComparison(
        title: movie(first),
        source: first,
        variants: sources.map(movie),
        sources: sources,
        repository: Repository(),
        probe: probe,
        preferFullHD: true,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await comparison.start();
      expect(comparison.measuredRecommendation?.source.id, ruyi.id);
      expect(probe.calls, hasLength(lessThanOrEqualTo(4)));
      expect(probe.calls.any((url) => url.contains('/4K.')), isFalse);
    },
  );

  test(
    'measured startup uses speed first and never promotes a manifest hint to proven 4K',
    () async {
      final probe = Probe();
      final comparison = CinemaDetailComparison(
        title: movie(first),
        source: first,
        variants: [movie(second)],
        sources: [first, second],
        repository: Repository(),
        probe: probe,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      expect(comparison.measuredRecommendation, isNull);
      await comparison.start();
      expect(comparison.measuredRecommendation?.source.id, second.id);
      expect(comparison.recommended?.source.id, first.id);
      final faster4k = comparison.measuredRecommendation!;
      comparison.results[faster4k.key] = const CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 1,
        mbps: 2000,
        width: 3840,
        height: 2160,
        qualityEvidence: CinemaQualityEvidence.manifest,
      );
      expect(comparison.results[faster4k.key]!.qualityLabel, '待检测');
      if (Platform.isWindows) {
        final recommended = comparison.measuredRecommendation!;
        expect(
          comparison.results[recommended.key]!.qualityEvidence,
          CinemaQualityEvidence.videoHeader,
        );
      } else {
        expect(comparison.measuredRecommendation?.key, faster4k.key);
      }
      for (final candidate in comparison.candidates.where(
        (c) => c.source.id == second.id,
      )) {
        comparison.results[candidate.key] = const CinemaMediaProbeResult(
          ok: false,
          elapsedMs: 1,
          mbps: 2000,
        );
      }
      expect(comparison.measuredRecommendation?.source.id, first.id);
    },
  );
  test(
    'ordinary routes choose actual speed first and measured resolution at equal speed',
    () async {
      final probe = Probe();
      final comparison = CinemaDetailComparison(
        title: movie(first),
        source: first,
        variants: [movie(second)],
        sources: [first, second],
        repository: Repository(),
        probe: probe,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await comparison.start();
      final hd = comparison.candidates.firstWhere(
        (c) => c.source.id == first.id && c.episode.name == 'HD',
      );
      final uhd = comparison.candidates.firstWhere(
        (c) => c.source.id == second.id && c.episode.name == '4K',
      );
      CinemaMediaProbeResult measured(double mbps, int w, int h) =>
          CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 100,
            mbps: mbps,
            width: w,
            height: h,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
      comparison.results
        ..clear()
        ..[hd.key] = measured(80, 1920, 1080)
        ..[uhd.key] = measured(24, 3840, 2160);
      expect(comparison.measuredRecommendation?.key, hd.key);
      comparison.results[uhd.key] = measured(80, 3840, 2160);
      expect(comparison.measuredRecommendation?.key, uhd.key);
      comparison.results[uhd.key] = measured(double.nan, 3840, 2160);
      expect(comparison.measuredRecommendation?.key, hd.key);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'unmeasured web sibling never hides completed source evidence',
    () async {
      final probe = Probe();
      final title = movie(first).copyWith(
        routes: const [
          CinemaRoute(
            name: '8K网页',
            episodes: [
              CinemaEpisode(
                name: '正片',
                url: 'https://first.example/watch.html',
              ),
            ],
          ),
          CinemaRoute(
            name: 'm3u8',
            episodes: [
              CinemaEpisode(name: '正片', url: 'https://first.example/HD.m3u8'),
            ],
          ),
        ],
      );
      final comparison = CinemaDetailComparison(
        title: title,
        source: first,
        variants: [],
        sources: [first],
        repository: Repository(),
        probe: probe,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await comparison.start();
      expect(probe.calls, hasLength(1));
      final displayed = comparison.forVariant(title)!;
      expect(displayed.routeIndex, 1);
      expect(comparison.results[displayed.key]!.height, 1080);
      comparison.results[displayed.key] = const CinemaMediaProbeResult(
        ok: false,
        elapsedMs: 100,
        reason: '连接失败',
      );
      expect(comparison.forVariant(title)!.key, displayed.key);
    },
  );
  test('every source is measured even beyond twenty-four routes', () async {
    final sources = List.generate(
      10,
      (i) => CinemaSource(
        id: 'source-$i',
        name: '源$i',
        kind: CinemaSourceKind.maccms,
        url: 'https://source-$i.example',
      ),
    );
    final probe = Probe();
    final comparison = CinemaDetailComparison(
      title: movie(sources.first),
      source: sources.first,
      variants: sources.map(movie),
      sources: sources,
      repository: Repository(),
      probe: probe,
    );
    addTearDown(comparison.dispose);
    addTearDown(() => probe.transport.dio.close(force: true));
    await comparison.start();
    expect(probe.calls.toSet(), hasLength(30));
    expect(comparison.results, hasLength(30));
    expect(comparison.pending, isEmpty);
  });
  test(
    'a source arriving after twelve seconds still gets measured automatically',
    () async {
      final probe = Probe(),
          repo = Repository()..firstPending = Completer<CinemaTitle>();
      final comparison = CinemaDetailComparison(
        title: movie(second),
        source: second,
        variants: [movie(first, card: true)],
        sources: [first, second],
        repository: repo,
        probe: probe,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      final task = comparison.start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(comparison.results, hasLength(3));
      await Future<void>.delayed(const Duration(seconds: 12));
      repo.firstPending!.complete(movie(first));
      await task;
      expect(comparison.results, hasLength(6));
      expect(comparison.running, isFalse);
    },
  );
  test(
    'lazy higher-priority source and its full-film versions precede loaded later source',
    () async {
      final repo = Repository(), anchor = movie(second);
      final catalogue = CinemaPlaybackCatalogue(
        title: anchor,
        source: second,
        variants: [movie(first, card: true)],
        sources: [first, second],
        repository: repo,
      );
      final choice = await catalogue.firstMatching(
        CinemaPlaybackCandidate(
          title: anchor,
          source: second,
          routeIndex: 0,
          episodeIndex: 0,
        ),
      );
      expect(repo.calls, [first.id]);
      expect(choice!.source.id, first.id);
      expect(choice.episode.name, '4K');
      final next = await catalogue.firstMatching(
        choice,
        accept: (c) => c.key != choice.key,
      );
      expect(next!.episode.name, 'HD');
      expect(next.source.id, first.id);
    },
  );
  test(
    'ready sources publish dimensions before a slow catalogue returns',
    () async {
      final probe = Probe(),
          repo = Repository()..firstPending = Completer<CinemaTitle>();
      final comparison = CinemaDetailComparison(
        title: movie(second),
        source: second,
        variants: [movie(first, card: true)],
        sources: [first, second],
        repository: repo,
        probe: probe,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      final ready = Completer<void>();
      comparison.addListener(() {
        if (comparison.results.isNotEmpty && !ready.isCompleted) {
          ready.complete();
        }
      });
      final task = comparison.start();
      await ready.future.timeout(const Duration(seconds: 1));
      expect(repo.firstPending!.isCompleted, isFalse);
      expect(comparison.results.values.first.height, 2160);
      expect(comparison.recommended!.source.id, second.id);
      repo.firstPending!.complete(movie(first));
      await task;
      expect(comparison.recommended!.source.id, first.id);
      expect(comparison.results, hasLength(6));
    },
  );
  test(
    'three bounded probes give both sources a turn before extra editions',
    () async {
      final probe = Probe()..blocker = Completer<CinemaMediaProbeResult>();
      final comparison = CinemaDetailComparison(
        title: movie(first),
        source: first,
        variants: [movie(second)],
        sources: [first, second],
        repository: Repository(),
        probe: probe,
      );
      final task = comparison.start();
      await Future<void>.delayed(Duration.zero);
      expect(probe.calls, hasLength(3));
      expect(probe.calls.take(2), [
        'https://${first.id}.example/4K.m3u8',
        'https://${second.id}.example/4K.m3u8',
      ]);
      comparison.dispose();
      await task.timeout(const Duration(seconds: 1));
      probe.blocker!.complete(
        const CinemaMediaProbeResult(ok: true, elapsedMs: 1),
      );
      probe.transport.dio.close(force: true);
    },
  );
  test(
    'detail compares all sources and every movie edition then recommends user-first 4K',
    () async {
      final probe = Probe(), repo = Repository();
      final comparison = CinemaDetailComparison(
        title: movie(second, card: true),
        source: second,
        variants: [movie(first, card: true)],
        sources: [first, second],
        repository: repo,
        probe: probe,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await comparison.start();
      expect(probe.calls, hasLength(6));
      expect(comparison.results, hasLength(6));
      expect(comparison.recommended!.source.id, first.id);
      expect(comparison.recommended!.episode.name, '4K');
      expect(comparison.running, false);
    },
  );
  test(
    'closing detail cancels an uncooperative media read and ignores late completion',
    () async {
      final probe = Probe()..blocker = Completer<CinemaMediaProbeResult>();
      final comparison = CinemaDetailComparison(
        title: movie(first),
        source: first,
        variants: [],
        sources: [first],
        repository: Repository(),
        probe: probe,
      );
      var changes = 0;
      comparison.addListener(() => changes++);
      final task = comparison.start();
      await Future<void>.delayed(Duration.zero);
      expect(probe.calls, isNotEmpty);
      comparison.dispose();
      final stopped = changes;
      await task.timeout(const Duration(seconds: 1));
      probe.blocker!.complete(
        const CinemaMediaProbeResult(ok: true, elapsedMs: 1, mbps: 999),
      );
      await Future<void>.delayed(Duration.zero);
      expect(changes, stopped);
      expect(comparison.results, isEmpty);
      probe.transport.dio.close(force: true);
    },
  );
  test(
    'late discovered source uses saved order and no duplicate media reads',
    () async {
      final probe = Probe();
      final comparison = CinemaDetailComparison(
        title: movie(second),
        source: second,
        variants: [],
        sources: [first, second],
        repository: Repository(),
        probe: probe,
      );
      addTearDown(comparison.dispose);
      addTearDown(() => probe.transport.dio.close(force: true));
      await comparison.start();
      expect(comparison.recommended!.source.id, second.id);
      comparison.addVariants([movie(first)]);
      while (comparison.running) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(comparison.recommended!.source.id, first.id);
      expect(probe.calls.toSet(), hasLength(6));
      expect(probe.calls, hasLength(6));
    },
  );
}
