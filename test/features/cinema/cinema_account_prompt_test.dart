import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_account_prompt.dart';

void main() {
  Widget app(
    Set<PlaybackAccount> missing, {
    AccountAction? action,
    AccountCheck? check,
  }) => MaterialApp(
    home: Scaffold(
      body: CinemaAccountPrompt(
        check: check ?? () async => missing,
        connect: action ?? (_, _) async => true,
        child: const Text('home'),
      ),
    ),
  );
  testWidgets('saved accounts keep home uninterrupted', (t) async {
    await t.pumpWidget(app({}));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets(
    'cancel, write failure and unfinished save never complete setup',
    (t) async {
      var attempts = 0;
      final write = Completer<bool>();
      await t.pumpWidget(
        app(
          PlaybackAccount.values.toSet(),
          action: (_, a) async {
            if (a == PlaybackAccount.bili) return ++attempts > 1;
            if (++attempts == 3) throw StateError('write');
            return write.future;
          },
        ),
      );
      await t.pumpAndSettle();
      for (final label in ['扫码登录', '扫码登录', '登录并保存']) {
        await t.tap(find.text(label));
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
      }
      expect(find.textContaining('未能确认'), findsOneWidget);
      expect(find.text('扫码登录'), findsNothing);
      await t.tap(find.text('登录并保存'));
      await t.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      write.complete(true);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'defer survives route changes but does not mark next launch done',
    (t) async {
      for (var i = 0; i < 2; i++) {
        await t.pumpWidget(app({PlaybackAccount.bili}));
        await t.pumpAndSettle();
        expect(find.text('扫码登录'), findsOneWidget);
        expect(find.text('登录并保存'), findsNothing);
        await t.tap(find.text('稍后登录'));
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        await t.pumpWidget(const SizedBox());
      }
    },
  );
  testWidgets('deferred check cannot cover playback and retries on home', (
    t,
  ) async {
    final check = Completer<Set<PlaybackAccount>>();
    await t.pumpWidget(app({}, check: () => check.future));
    final nav = Navigator.of(t.element(find.text('home')));
    unawaited(
      nav.push<void>(MaterialPageRoute(builder: (_) => const Text('player'))),
    );
    await t.pumpAndSettle();
    check.complete({PlaybackAccount.quark});
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    nav.pop();
    await t.pumpAndSettle();
    expect(find.text('登录并保存'), findsOneWidget);
  });
}
