import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazumi/features/cinema/cinema_bili_account.dart';
import 'package:kazumi/features/cinema/cinema_bili_login.dart';
import 'package:kazumi/features/cinema/cinema_public_series.dart';
import 'package:kazumi/features/cinema/cinema_public_stream.dart';
import 'package:qr_flutter/qr_flutter.dart';

const _vault = MethodChannel('test-only/bili');
const _key = 'test-login-key-12345';
const _ref = 'https://www.bilibili.com/video/BV1234567890?cid=22';
const _session = 'mock%2Csession%2Ftoken';
const _scan =
    'https://account.bilibili.com/h5/account-h5/auth/scan-web?qrcode_key=$_key';
const _host = 'https://media.bilivideo.com';

http.Response _response(
  Map<String, dynamic> data, {
  String? cookie,
  int code = 0,
}) => http.Response.bytes(
  utf8.encode(jsonEncode({'code': code, 'data': data})),
  200,
  headers: {'set-cookie': ?cookie},
);

class _Fixture {
  Map<String, String>? saved;
  List<int> polls = [0];
  String qr = _scan;
  int authCode = 0;
  bool offline = false, blockSave = false;
  Completer<void>? gate;
  int saves = 0;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  _Fixture() {
    messenger.setMockMethodCallHandler(_vault, (call) async {
      switch (call.method) {
        case 'read':
          return saved;
        case 'save':
          if (blockSave) throw PlatformException(code: 'locked');
          saves++;
          saved = Map<String, String>.from(call.arguments as Map);
          return null;
        case 'clear':
          saved = null;
          return null;
      }
      throw StateError('unexpected');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_vault, null));
  }

  CinemaBiliAccount create() => CinemaBiliAccount(
    vault: _vault,
    client: MockClient((req) async {
      expect(req.followRedirects, isFalse);
      if (req.url.host == 'passport.bilibili.com') {
        expect(req.headers['cookie'], isNull);
        if (req.url.path.endsWith('generate')) {
          return _response({'qrcode_key': _key, 'url': qr});
        }
        expect(req.url.queryParameters['qrcode_key'], _key);
        await gate?.future;
        return _response(
          {
            'code': polls.removeAt(0),
            'refresh_token': 'unused',
            'url': 'unused',
          },
          cookie:
              'unrelated=x; Expires=Mon, 10 Jan 2028 00:00:00 GMT; Path=/, SESSDATA=$_session; Secure; HttpOnly, bili_jct=ignore; Secure',
        );
      }
      expect(
        req.url.toString(),
        'https://api.bilibili.com/x/web-interface/nav',
      );
      expect(req.headers['cookie'], 'SESSDATA=$_session');
      if (offline) throw const SocketException('no network');
      return _response({
        'mid': 345,
        'uname': '登录测试',
        'vipStatus': 1,
        'isLogin': true,
      }, code: authCode);
    }),
  );
  Future<CinemaBiliAccount> login() async {
    final a = create();
    final ticket = await a.begin();
    expect(await a.poll(ticket), BiliScan.signedIn);
    return a;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'QR waits for phone confirmation and persists a single encoded session only',
    () async {
      final f = _Fixture()..polls = [86101, 86090, 0];
      final a = f.create();
      final ticket = await a.begin();
      expect(await a.poll(ticket), BiliScan.waiting);
      expect(await a.poll(ticket), BiliScan.scanned);
      expect(f.saved, isNull);
      expect(await a.poll(ticket), BiliScan.signedIn);
      expect(a.vip, isTrue);
      expect(a.displayName, '登录测试');
      expect(f.saved, {'id': '345', 'secret': _session});
      final b = f.create();
      await b.restore();
      await b.check(force: true);
      expect(b.signedIn, isTrue);
      expect(b.vip, isTrue);
      f.offline = true;
      await b.check(force: true);
      expect(b.signedIn, isTrue);
      f.offline = false;
      f.authCode = -101;
      await b.check(force: true);
      expect(b.expired, isTrue);
      expect(b.signedIn, isFalse);
      expect(f.saved, isNull);
    },
  );
  test(
    'invalid QR hosts, stale callbacks, expiration, and denied saves do not log in',
    () async {
      final f = _Fixture()
        ..qr = _scan.replaceFirst(
          'account.bilibili.com',
          'account.bilibili.com.invalid',
        );
      final a = f.create();
      await expectLater(a.begin(), throwsA(isA<BiliSignInError>()));
      f.qr = _scan;
      f.polls = [86038, 0, 0];
      expect(await a.poll(await a.begin()), BiliScan.expired);
      f.gate = Completer<void>();
      final old = a.poll(await a.begin());
      a.cancel();
      f.gate!.complete();
      expect(await old, BiliScan.cancelled);
      expect(f.saves, 0);
      f.blockSave = true;
      await expectLater(
        a.poll(await a.begin()),
        throwsA(isA<BiliSignInError>()),
      );
      expect(a.signedIn, isFalse);
      expect(f.saved, isNull);
    },
  );
  test(
    'only exact HTTPS manifest requests without redirects can use this login',
    () async {
      final a = await _Fixture().login();
      final epoch = a.revision;
      for (final url in [
        'https://api.bilibili.com.evil.invalid/x/player/playurl',
        'https://api.bilibili.com/x/web-interface/wbi/search/type',
        'http://api.bilibili.com/x/player/playurl',
        'https://api.bilibili.com:8080/x/player/playurl',
        'https://media.bilivideo.com/x/player/playurl',
      ]) {
        final req = http.Request('GET', Uri.parse(url))
          ..followRedirects = false;
        expect(
          () => a.authorizePlayback(req, epoch),
          throwsA(isA<BiliSignInError>()),
        );
        expect(req.headers['cookie'], isNull);
      }
      final req = http.Request(
        'GET',
        Uri.parse('https://api.bilibili.com/x/player/playurl'),
      );
      expect(
        () => a.authorizePlayback(req, epoch),
        throwsA(isA<BiliSignInError>()),
      );
      req.followRedirects = false;
      await a.logout();
      expect(
        () => a.authorizePlayback(req, epoch),
        throwsA(isA<BiliSignInError>()),
      );
    },
  );
  testWidgets(
    'expired login can refresh and closing the dialog cancels polling',
    (tester) async {
      final f = _Fixture()..polls = [86038, 0];
      final account = f.create();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CinemaBiliLogin(account: account)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text('二维码已过期'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      await tester.tap(find.text('刷新二维码'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      expect(f.polls, [0]);
      expect(f.saved, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'late or invalid scan cannot replace an existing authenticated account',
    () async {
      final f = _Fixture();
      final account = await f.login();
      final before = account.revision;
      f.authCode = -101;
      f.polls = [0];
      final next = await account.begin();
      await expectLater(account.poll(next), throwsA(isA<BiliSignInError>()));
      expect(account.signedIn, isTrue);
      expect(account.revision, before);
      expect(f.saves, 1);
    },
  );

  testWidgets(
    'scan UI grants access only after confirmation, then offers local logout',
    (tester) async {
      final f = _Fixture()..polls = [86090, 0];
      final a = f.create();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CinemaBiliLogin(account: a)),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.textContaining('已扫码'), findsOneWidget);
      expect(f.saved, isNull);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text('登录测试'), findsOneWidget);
      expect(find.text('退出登录'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'DASH picks real permitted pixels before bitrate, never an advertised tier or silent stream',
    () {
      CinemaPublicStream parse({int? cap}) => CinemaPublicStream.parse(
        {
          'accept_quality': [127, 120, 80],
          'timelength': 120000,
          'dash': {
            'duration': 120,
            'video': [
              for (final h in [720, 1080, 2160, 4320])
                {
                  'height': h,
                  'width': h * 16 ~/ 9,
                  'bandwidth': 9000 - h,
                  'mimeType': 'video/mp4',
                  'baseUrl': '$_host/$h.m4s',
                  if (h == 2160) 'drm_info': {},
                  if (h == 4320) 'need_vip': true,
                },
            ],
            'audio': [
              {'mimeType': 'audio/mp4', 'baseUrl': '$_host/sound.m4s'},
            ],
          },
        },
        maxHeight: cap,
        seconds: 120,
        blocked: (r) => r['need_vip'] == true,
        now: DateTime.now(),
      );
      expect(parse().dimensions, '1920 × 1080');
      expect(parse().edl, contains('sound.m4s'));
      expect(parse(cap: 1079).height, 720);
      expect(() => parse(cap: 480), throwsFormatException);
    },
  );
  test(
    'pauses and seek jumps never count as starvation; a held buffer drops one rung',
    () {
      final q = BiliPlaybackQuality()..opened(2160);
      bool sample(int t, int pos, {bool waiting = true}) => q.starved(
        now: Duration(seconds: t),
        position: Duration(seconds: pos),
        waiting: waiting,
      );
      expect(sample(1, 7), isFalse);
      expect(sample(2, 7), isFalse);
      expect(sample(6, 7), isFalse);
      expect(sample(7, 912), isFalse);
      expect(sample(12, 912, waiting: false), isFalse);
      expect(sample(22, 912), isFalse);
      expect(sample(27, 912), isTrue);
      expect(q.downgrade(), isTrue);
      expect(q.maxHeight, 2159);
      expect(q.downgrade(), isFalse);
      q.opened(360);
      expect(q.downgrade(), isFalse);
      expect(BiliPlaybackQuality().maxHeight, isNull);
    },
  );
  test(
    'account DASH takes precedence over guest MP4 cache, supports same-CID downgrade and logout',
    () async {
      final f = _Fixture();
      final a = f.create();
      final prior = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prior);
      final modes = <String>[];
      final service = CinemaPublicSeries(
        account: a,
        client: MockClient((req) async {
          final url = req.url;
          if (!url.path.endsWith('playurl')) {
            expect(req.headers['cookie'], isNull);
          }
          if (url.path.endsWith('/view')) {
            return _response({
              'bvid': 'BV1234567890',
              'pages': [
                {'cid': 22, 'duration': 120, 'page': 1},
              ],
            });
          }
          if (url.path.endsWith('/playurl')) {
            expect(url.queryParameters['cid'], '22');
            final mode = url.queryParameters['fnval']!;
            modes.add(mode);
            if (mode == '0') {
              expect(req.headers['cookie'], isNull);
              return _response({
                'format': 'mp4480',
                'timelength': 120000,
                'durl': [
                  {'url': '$_host/guest.mp4'},
                ],
              });
            }
            expect(mode, '4048');
            expect(url.queryParameters['qn'], '127');
            expect(req.headers['cookie'], 'SESSDATA=$_session');
            return _response({
              'timelength': 120000,
              'dash': {
                'duration': 120,
                'video': [
                  for (final h in [720, 2160, 1080])
                    {
                      'height': h,
                      'width': h * 16 ~/ 9,
                      'mimeType': 'video/mp4',
                      'baseUrl': '$_host/$h.m4s',
                    },
                ],
                'audio': [
                  {'mimeType': 'audio/mp4', 'baseUrl': '$_host/sound.m4s'},
                ],
              },
            });
          }
          expect(url.host, 'media.bilivideo.com');
          return http.Response.bytes(
            Uint8List(64)..setAll(4, ascii.encode('ftyp')),
            206,
          );
        }),
      );
      addTearDown(service.close);
      expect((await service.resolve(_ref)).path, '/guest.mp4');
      expect(await a.poll(await a.begin()), BiliScan.signedIn);
      final q = BiliPlaybackQuality();
      for (final h in [2160, 1080]) {
        final url = await service.resolve(_ref, quality: q);
        final io = HttpClient()..findProxy = (_) => 'DIRECT';
        final text = await (await (await io.getUrl(
          url,
        )).close()).transform(utf8.decoder).join();
        io.close(force: true);
        expect(text, contains('/$h.m4s'));
        expect(text, contains('sound.m4s'));
        expect(text, isNot(contains(_session)));
        expect(q.downgrade(), isTrue);
      }
      expect(
        (await service.resolve(_ref, forDownload: true)).path,
        '/guest.mp4',
      );
      await a.logout();
      expect((await service.resolve(_ref)).path, '/guest.mp4');
      expect(modes, ['0', '4048', '4048']);
    },
    skip: !Platform.isMacOS,
  );
}
