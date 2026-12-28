import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_auxiliary.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';

void main() {
  testWidgets(
    'long lists keep the remote cursor through a late route refresh',
    (tester) async {
      final labels = List.generate(600, (i) => '第${i + 1}集');
      String? activated;
      Future<void> draw(List<String> items, int current) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 340,
                height: 320,
                child: CinemaTVEpisodePicker(
                  labels: items,
                  current: current,
                  onSelected: (i) => activated = items[i],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await draw(labels, 299);
      await tap(LogicalKeyboardKey.arrowRight);
      await tap(LogicalKeyboardKey.arrowDown);
      await draw(List.of(labels), 299);
      await tap(LogicalKeyboardKey.enter);
      expect(activated, '第311集');
      await draw(['序', ...labels], 300);
      await tap(LogicalKeyboardKey.enter);
      expect(activated, '第311集');
      await tap(LogicalKeyboardKey.arrowLeft);
      await tap(LogicalKeyboardKey.enter);
      expect(activated, '第301集');
      await draw(labels.sublist(0, 8), 4);
      await tap(LogicalKeyboardKey.enter);
      expect(activated, '第8集');
      await draw([], 0);
      expect(find.text('暂无集数'), findsOneWidget);
      await draw(labels, 597);
      await tap(LogicalKeyboardKey.arrowRight);
      await tap(LogicalKeyboardKey.enter);
      expect(activated, '第600集');
      expect(find.byType(OutlinedButton).evaluate().length, lessThan(25));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'watch panel swaps lists in place and back closes the whole panel',
    (tester) async {
      var probes = 0, cancelled = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () => showCinemaTVWatchPanel(
                    context,
                    openSources: false,
                    allowSwitch: true,
                    beginSourceLookup: () => probes++,
                    leaveSources: () => cancelled++,
                    episodes: (_) => CinemaTVEpisodePicker(
                      labels: const ['第一集', '第二集'],
                      current: 1,
                      onSelected: (_) {},
                    ),
                    sources: (_) => TextButton(
                      autofocus: true,
                      onPressed: () {},
                      child: const Text('当前线路'),
                    ),
                  ),
                  child: const Text('打开'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(probes, 0);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV episode 2');
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('当前线路'), findsOneWidget);
      expect(find.text('第二集'), findsNothing);
      expect(find.byType(Dialog), findsOneWidget);
      expect(probes, 1);
      expect(cancelled, 0);
      await tester.tap(find.byKey(const ValueKey('tv-tab-episodes')));
      expect(cancelled, 1);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV episode 2');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(probes, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
