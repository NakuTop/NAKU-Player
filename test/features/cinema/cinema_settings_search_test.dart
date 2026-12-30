import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_settings_page.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_theme.dart';

class _Store extends CinemaStore {
  _Store() : super(defaults: const []);
  String? savedKey;
  Object? value;
  @override
  Future<void> setExtra(String key, Object? data) async {
    savedKey = key;
    value = data;
  }
}

void main() {
  for (final width in [375.0, 1024.0]) {
    testWidgets('macOS settings search and subtitle appearance at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _Store();
      final routes = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: CinemaTheme.data.copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: CinemaSettingsPage(
              store: store,
              platform: TargetPlatform.macOS,
              enabledSourceCount: 2,
              sourceCount: 4,
              onAppearance: () {},
              onUpdates: () {},
              onTools: () {},
              onSources: () {},
              onOpenRoute: routes.add,
            ),
          ),
        ),
      );
      final search = find.byKey(const ValueKey('settings-search'));
      Future<void> query(String q) async {
        await tester.enterText(search, q);
        await tester.pumpAndSettle();
      }

      await query('硬解');
      expect(find.text('硬件解码器'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      expect(routes, ['/settings/player/decoder']);
      await query('缓存');
      expect(find.text('播放缓存与片库迁移'), findsOneWidget);
      await tester.tap(find.text('存储与日志'));
      expect(routes.last, '/settings/storage');
      await query('音频');
      expect(find.text('HomePod 低延迟输出'), findsOneWidget);
      await query('字幕');
      await tester.tap(find.text('字幕大小与位置'));
      await tester.pumpAndSettle();
      final slider = find.byKey(const ValueKey('subtitle-font-size'));
      await tester.tap(slider);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(store.savedKey, 'subtitleAppearance');
      expect((store.value as Map)['fontSize'], greaterThan(32));
      await query('not found');
      expect(find.text('没有匹配的设置'), findsOneWidget);
      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('片源管理'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
