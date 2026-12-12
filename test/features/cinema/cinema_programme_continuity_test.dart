import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_show_calendar.dart';
import 'package:kazumi/features/cinema/cinema_show_picker.dart';
import 'package:kazumi/features/cinema/cinema_variety_episode.dart';
import 'cinema_variety_episode_picker_test.dart' show guide, source;

List<Map<String, Object>> halves(
  int issue,
  String date, [
  String edition = '正片',
]) => [
  for (final part in ['上', '下'])
    {
      'issue': issue,
      'date': date,
      'half': part,
      'edition': edition,
      'seconds': 3600,
    },
];

void main() {
  testWidgets('late sources preserve the focused slot and scroll position', (
    tester,
  ) async {
    final values = [for (var i = 2; i <= 20; i++) '第$i期'];
    Widget panel(String id, List<String> names) => MaterialApp(
      home: Scaffold(
        body: CinemaShowPicker(
          choices: CinemaShowGuide().build([
            guide(id, names, title: '春日游园'),
          ], source),
          select: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(panel('first', values));
    final scroll = tester.widget<ListView>(find.byType(ListView)).controller!;
    scroll.jumpTo(192);
    await tester.pumpAndSettle();
    final row = find.widgetWithText(ListTile, '第8期');
    final before = tester.element(row), top = tester.getTopLeft(row).dy;
    await tester.pumpWidget(panel('later', ['第1期', ...values]));
    await tester.pumpAndSettle();
    expect(tester.element(row), same(before));
    expect(tester.getTopLeft(row).dy, top);
  });
  test(
    'an incomplete archive retains verified parts and extra editions across a roundtrip',
    () {
      final a = guide('a', ['第8期上', '第8期下', '第9期上', '第9期下'], title: '夜游记第三季');
      final b = guide('b', [
        '20261010上',
        '20261010下',
        '20261011上',
        '20261011下',
        '20261017上',
        '20261017下',
      ], title: a.title);
      final picker = CinemaShowGuide();
      List<String> regular() => picker
          .build([a, b], source)
          .where((r) => r.info.section == CinemaShowSection.main)
          .map((r) => r.label)
          .toList();
      final old = [
            ...halves(8, '2026-10-10'),
            ...halves(8, '2026-10-11', '沉浸'),
          ],
          current = halves(9, '2026-10-17');
      CinemaShowCalendar.register(a, {
        'rows': [...old, ...current],
        'latest': current.last,
      });
      final expected = ['第8期上', '第8期下', '第9期上', '第9期下'];
      expect(regular(), expected);
      CinemaShowCalendar.register(a, {
        'rows': current,
        'latest': current.last,
        'partial': true,
      });
      expect(regular(), expected);
      CinemaShowCalendar.register(a, {
        'rows': old,
        'latest': old[1],
        'partial': true,
      });
      expect(regular(), expected);
      expect(CinemaShowCalendar.of(a)!.latest, 9);
      final next = halves(10, '2026-10-24');
      CinemaShowCalendar.register(a, {
        'rows': next,
        'latest': next.last,
        'partial': true,
      });
      final snapshot = CinemaShowCalendar.of(a)!;
      expect(snapshot.latest, 10);
      expect(snapshot.slots.length, 8);
      final encoded = jsonEncode(snapshot.toJson());
      expect(encoded, isNot(contains('https')));
      CinemaShowCalendar.register(a, jsonDecode(encoded) as Map);
      expect(CinemaShowCalendar.of(a)!.revision, snapshot.revision);
      CinemaShowCalendar.register(a, {
        'rows': old,
        'latest': old[1],
        'partial': false,
      });
      expect(CinemaShowCalendar.of(a)!.slots.length, 4);
    },
  );
  test(
    'a later dated main can advance beyond a numbered issue without counting extras',
    () {
      final t = guide('a', [
        '20261010第8期下',
        '20261017上',
        '20261017下',
        '20261018加更版',
      ], title: '山海漫行');
      expect(
        cinemaLatestSourceMain(CinemaShowGuide().build([t], source)),
        '20261017下',
      );
    },
  );
  test('unmapped competing dates are selectable while waiting on evidence', () {
    final a = guide('num', ['第1期上', '第1期下', '第2期上', '第2期下'], title: '大地回声');
    final b = guide('date', [
      '20261110上',
      '20261110下',
      '20261112',
      '20261117上',
      '20261117下',
    ], title: a.title);
    final picker = CinemaShowGuide();
    final entries = picker.build([a, b], source);
    expect(
      entries.where((r) => r.info.section == CinemaShowSection.main),
      hasLength(4),
    );
    expect(
      entries.where((r) => r.info.section == CinemaShowSection.other),
      hasLength(5),
    );
    final rows = [
      ...halves(1, '2026-11-10'),
      ...halves(2, '2026-11-17'),
      ...halves(1, '2026-11-12', '沉浸'),
    ];
    CinemaShowCalendar.register(a, {'rows': rows, 'latest': rows[3]});
    final confirmed = picker.build([a, b], source);
    expect(
      confirmed.where((r) => r.info.section == CinemaShowSection.main),
      hasLength(4),
    );
    expect(
      confirmed.where((r) => r.info.section == CinemaShowSection.other),
      isEmpty,
    );
  });
}
