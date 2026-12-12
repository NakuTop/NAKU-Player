import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_web_cast_ticket.dart';
import 'package:kazumi/features/cinema/cinema_tv_web_cast.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_work_sources.dart';

const source = CinemaSource(
  id: 'maccms-ikun',
  name: 'iKun影视',
  kind: CinemaSourceKind.maccms,
  url: 'https://provider.invalid/api',
);
const detail = CinemaTitle(
  id: '1234~s2',
  sourceId: 'maccms-ikun',
  title: '节目 第二季',
  year: '2026',
  routes: [
    CinemaRoute(
      name: 'ikm3u8',
      episodes: [
        CinemaEpisode(name: '第5期加更', url: 'https://video.invalid/plus'),
        CinemaEpisode(name: '第5期上', url: 'https://video.invalid/main'),
        CinemaEpisode(name: '第5期下', url: 'https://video.invalid/end'),
      ],
    ),
  ],
);
final ns = 'b' * 64;
Map<String, dynamic> request() => {
  'namespace': ns,
  'timestamp': 1234567,
  'nonce': '0' * 32,
  'sourceId': source.id,
  'titleId': detail.id,
  'title': detail.title,
  'episodeName': '第5期上',
  'routeName': 'ikm3u8',
  'position': 126,
};

const partial = CinemaTitle(
  id: '639',
  sourceId: 'maccms-ikun',
  title: '观影测试',
  category: '剧情片',
  year: '2026',
);

class _Partial extends CinemaRepository {
  @override
  Future<CinemaPage> searchProgressive(
    CinemaSource source,
    String keyword, {
    int page = 1,
    required void Function(List<CinemaTitle>) onBatch,
  }) async {
    onBatch([partial]);
    throw const CinemaSourceException('alias timeout');
  }
}

void main() {
  test(
    'one use and expiry bind the sender to the same private account and window',
    () {
      final ticket = CinemaWebCastTicket.create(ns, Random(2), 1234500);
      expect(ticket.code, hasLength(6));
      final token = sha256
          .convert(utf8.encode('naku-webcast-v1|$ns|${ticket.code}'))
          .toString()
          .substring(0, 32);
      expect(ticket.ticketName, 'wc-$token.json');
      expect(
        ticket.requestName,
        'wc-$token-${sha256.convert(utf8.encode(ticket.secret)).toString().substring(0, 16)}.json',
      );
      final msg = jsonEncode(request());
      expect(
        () => ticket.consume(msg, ns, 'other', 1234568),
        throwsFormatException,
      );
      expect(
        () => ticket.consume(msg, 'c' * 64, token, 1234568),
        throwsFormatException,
      );
      expect(
        () => ticket.consume(msg, ns, token, ticket.expires),
        throwsFormatException,
      );
      expect(ticket.consume(msg, ns, token, 1234568)['titleId'], detail.id);
      expect(
        () => ticket.consume(msg, ns, token, 1234569),
        throwsFormatException,
      );
    },
  );
  test(
    'same cut and season from the TV catalogue, no sender-controlled URL or index fallback',
    () async {
      Future<WebCastTarget> resolve(Map<String, dynamic> m) =>
          resolveTVWebCast(m, ns, [source], (s, title) async => detail);
      final m = request()
        ..['url'] = 'https://untrusted.invalid'
        ..['episodeIndex'] = 0;
      final target = await resolve(m);
      expect(target.episode, 1);
      expect(target.seconds, 126);
      expect(
        target.title.routes.first.episodes[target.episode].url,
        'https://video.invalid/main',
      );
      await expectLater(
        resolve({...m, 'episodeName': '第6期上'}),
        throwsFormatException,
      );
      await expectLater(
        resolve({...m, 'titleId': '1234~s1'}),
        throwsFormatException,
      );
      await expectLater(resolve({...m, 'position': -1}), throwsFormatException);
      await expectLater(
        resolve({...m, 'sourceId': 'unknown'}),
        throwsFormatException,
      );
      final hash = sha256
          .convert(utf8.encode('https://video.invalid/end'))
          .toString();
      expect(
        (await resolve({
          ...m,
          'episodeHash': hash,
          'episodeName': '第5期下集',
        })).episode,
        2,
      );
    },
  );
  testWidgets('TV requires confirmation and rechecks session before dispatch', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var account = ns;
    final calls = <String>[];
    final client = CinemaNASClient(
      invoke: (method, args) async {
        calls.add(method);
        return switch (method) {
          'currentSession' => {'namespace': account},
          'webCastOpen' => {
            'code': '003123',
            'id': 'x',
            'expires': DateTime.now().millisecondsSinceEpoch + 120000,
          },
          'webCastPoll' => {'request': request()},
          _ => {},
        };
      },
    );
    WebCastTarget? out;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                out = await showDialog<WebCastTarget>(
                  context: context,
                  builder: (_) => CinemaTVWebCast(
                    client: client,
                    sources: () => [source],
                    detail: (s, t) async => detail,
                  ),
                );
              },
              child: const Text('投屏'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('投屏'));
    await tester.pumpAndSettle();
    expect(find.text('003 123'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(out, isNull);
    expect(calls, contains('webCastPoll'));
    expect(find.textContaining('第5期上'), findsOneWidget);
    account = 'd' * 64;
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(out, isNull);
    expect(find.textContaining('账号或片源已更改'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls.last, 'webCastClose');
  });
  test(
    'partial matches survive a failed alias and remain available for HD comparison',
    () async {
      final anchor = partial.copyWith(
        id: '1234',
        sourceId: 'douban-discovery',
        category: '电影',
      );
      final result = await discoverCinemaWorkSources(
        anchor: anchor,
        known: [anchor],
        sources: [source],
        repository: _Partial(),
        isCurrent: () => true,
        parallelSources: true,
      ).last;
      expect(result.map((t) => t.key), contains(partial.key));
    },
  );
  test(
    'cinemascope competes with HD only after the video header has been read',
    () {
      int tier(int w, int h, CinemaQualityEvidence evidence) =>
          CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 1,
            width: w,
            height: h,
            qualityEvidence: evidence,
          ).confirmedQualityTier;
      expect(tier(1920, 800, CinemaQualityEvidence.videoHeader), 1080);
      expect(tier(1280, 720, CinemaQualityEvidence.videoHeader), 720);
      expect(tier(1920, 800, CinemaQualityEvidence.manifest), 0);
    },
  );
}
