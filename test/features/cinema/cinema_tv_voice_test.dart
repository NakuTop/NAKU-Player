import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_phone_input.dart';
import 'package:kazumi/features/cinema/cinema_tv_voice.dart';

// The default widget test HTTP stub can't exercise a real local address.
class _LoopbackHttp extends HttpOverrides {}

void main() {
  test('TV speech preserves titles and joins Mandarin language tokens', () {
    expect(cinemaTVVoiceTitle('  我 想 看 西部 世界。'), '西部世界');
    expect(cinemaTVVoiceTitle('帮我搜索一下 流浪 地球'), '流浪地球');
    expect(cinemaTVVoiceTitle('Harry Potter'), 'Harry Potter');
    expect(cinemaTVVoiceTitle('搜索'), '搜索');
    expect(cinemaTVVoiceTitle('一 一'), '一一');
  });

  testWidgets('permission failure offers a keyboard without retrying the mic', (
    tester,
  ) async {
    final calls = <String>[];
    const channel = MethodChannel('naku/tv_voice');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'listen') throw PlatformException(code: 'permission');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Object? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await cinemaTVVoicePrompt(context);
            },
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('键盘输入'));
    await tester.pumpAndSettle();
    expect(result, CinemaTVVoiceExit.keyboard);
    expect(calls.where((c) => c == 'listen'), hasLength(1));
  });

  testWidgets('closing voice cancels recording and ignores late recognition', (
    tester,
  ) async {
    final result = Completer<String>();
    const channel = MethodChannel('naku/tv_voice');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'listen') return result.future;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Object? answer = 'pending';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              answer = await cinemaTVVoicePrompt(context);
            },
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls, ['listen', 'cancel']);
    result.complete('不应搜到');
    await tester.pumpAndSettle();
    expect(answer, isNull);
    expect(find.text('start'), findsOneWidget);
  });

  test(
    'phone search link accepts one title, rejects cross-origin and other paths',
    () async {
      final received = <String?>[];
      final session = await CinemaTVPhoneInput.start(
        received: received.add,
        loopback: InternetAddress.loopbackIPv4,
      );
      addTearDown(session.close);
      final client = _LoopbackHttp().createHttpClient(null)
        ..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      Future<int> request(Uri uri, {String? query, String? origin}) async {
        final req = await client.openUrl(query == null ? 'GET' : 'POST', uri);
        if (origin != null) req.headers.set('Origin', origin);
        if (query != null) {
          final bytes = utf8.encode('title=${Uri.encodeQueryComponent(query)}');
          req.headers.contentType = ContentType(
            'application',
            'x-www-form-urlencoded',
          );
          req.contentLength = bytes.length;
          req.add(bytes);
        }
        final response = await req.close();
        await response.drain<void>();
        return response.statusCode;
      }

      final link = session.link;
      expect(await request(link), 200);
      expect(await request(link.replace(path: '/other')), 404);
      expect(
        await request(link, query: 'x', origin: 'https://invalid.example'),
        404,
      );
      expect(await request(link, query: ' '), 400);
      expect(await request(link, query: 'x' * 101), 400);
      expect(received, isEmpty);
      expect(await request(link, query: '一一', origin: link.origin), 200);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(received, ['一一']);
      await expectLater(
        request(link, query: '第二个'),
        throwsA(isA<IOException>()),
      );
    },
  );

  test('phone search link expires on its own', () async {
    final done = Completer<String?>();
    final s = await CinemaTVPhoneInput.start(
      received: done.complete,
      loopback: InternetAddress.loopbackIPv4,
      lifetime: const Duration(milliseconds: 30),
    );
    addTearDown(s.close);
    expect(await done.future.timeout(const Duration(seconds: 1)), isNull);
  });
}
