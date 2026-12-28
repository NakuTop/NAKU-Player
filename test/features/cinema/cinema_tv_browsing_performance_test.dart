import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_tv_focus.dart';
import 'package:kazumi/features/cinema/cinema_tv_motion.dart';
import 'package:kazumi/features/cinema/cinema_tv_poster.dart';
import 'package:kazumi/services/platform/naku_device.dart';

class _Artwork extends CustomPainter {
  int paints = 0;
  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    canvas.drawRect(Offset.zero & size, Paint());
  }

  @override
  bool shouldRepaint(_Artwork oldDelegate) => false;
}

Widget _screen(Widget child, {bool reduce = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduce),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: child),
  ),
);

void main() {
  late bool before;
  setUp(() {
    before = NakuDevice.isTV;
    NakuDevice.isTV = true;
  });
  tearDown(() => NakuDevice.isTV = before);

  testWidgets('moving the focus ring reuses the painted artwork', (
    tester,
  ) async {
    final nodes = List.generate(3, (_) => FocusNode());
    final art = List.generate(3, (_) => _Artwork());
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });
    await tester.pumpWidget(
      _screen(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < nodes.length; i++)
              CinemaTVFocus(
                child: Focus(
                  focusNode: nodes[i],
                  child: CustomPaint(
                    painter: art[i],
                    size: const Size(100, 160),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paints = art.map((a) => a.paints).toList();
    for (final i in [0, 1, 2, 1, 2]) {
      nodes[i].requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pumpAndSettle();
    expect(nodes.last.hasPrimaryFocus, isTrue);
    expect(find.byKey(const ValueKey('tv-remote-focus-ring')), findsOneWidget);
    expect(
      art.map((a) => a.paints),
      paints,
      reason: 'moving focus must not repaint posters',
    );
  });

  testWidgets('a remote focus restored near either edge is on screen', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final nodes = List.generate(5, (_) => FocusNode());
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });
    await tester.pumpWidget(
      _screen(
        SizedBox(
          width: 250,
          height: 100,
          child: SingleChildScrollView(
            controller: controller,
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final node in nodes)
                  CinemaTVFocus(
                    child: Focus(
                      focusNode: node,
                      child: const SizedBox(width: 120, height: 100),
                    ),
                  ),
              ],
            ),
          ),
        ),
        reduce: true,
      ),
    );
    for (final node in [nodes.last, nodes.first]) {
      node.requestFocus();
      await tester.pumpAndSettle();
      final viewport = tester.getRect(find.byType(SingleChildScrollView));
      final focus = tester.getRect(
        find.byKey(const ValueKey('tv-remote-focus-ring')),
      );
      expect(viewport.contains(focus.center), isTrue);
      expect(focus.width, 120);
    }
  });

  test('only four base styles are needed for all selector rows', () {
    final all = <ButtonStyle>{};
    for (final primary in [true, false]) {
      for (final chosen in [true, false]) {
        for (final centered in [true, false]) {
          for (int i = 0; i < 30; i++) {
            final style = CinemaTVButtons.style(
              primary: primary,
              chosen: chosen,
              centered: centered,
            );
            all.add(style);
            expect(
              style.backgroundColor!.resolve({WidgetState.focused}),
              CinemaTVButtons.focus,
            );
            expect(
              style.backgroundColor!.resolve({}),
              primary || chosen
                  ? CinemaTVButtons.selected
                  : CinemaTVButtons.surface,
            );
            expect(
              style.alignment,
              centered ? Alignment.center : Alignment.centerLeft,
            );
          }
        }
      }
    }
    expect(all, hasLength(4));
  });
  testWidgets('TV transition uses one moving page without a full-frame fade', (
    tester,
  ) async {
    final route = MaterialPageRoute<void>(builder: (_) => const SizedBox());
    const item = SizedBox(key: ValueKey('new-screen'));
    for (final reduce in [false, true]) {
      await tester.pumpWidget(
        _screen(
          Builder(
            builder: (context) =>
                const CinemaTVPageTransitions().buildTransitions(
                  route,
                  context,
                  const AlwaysStoppedAnimation(.5),
                  kAlwaysDismissedAnimation,
                  item,
                ),
          ),
          reduce: reduce,
        ),
      );
      expect(find.byType(FadeTransition), findsNothing);
      expect(
        find.byType(SlideTransition),
        reduce ? findsNothing : findsOneWidget,
      );
      expect(find.byWidget(item), findsOneWidget);
    }
  });

  testWidgets('resizing within one pixel bucket avoids new poster requests', (
    tester,
  ) async {
    final requests = <int>[];
    Widget poster() => cinemaTVSizedPoster((pixels) {
      requests.add(pixels);
      return const SizedBox.expand();
    });
    final original = poster();
    for (final width in [276.0, 277.0, 278.0, 325.0]) {
      await tester.pumpWidget(
        _screen(SizedBox(width: width, height: 200, child: original)),
      );
    }
    expect(requests, [320, 384]);
    await tester.pumpWidget(
      _screen(SizedBox(width: 325, height: 200, child: poster())),
    );
    expect(requests, [320, 384, 384]);
  });

  testWidgets(
    'a fast scroll skips transient posters and loads the final rail',
    (tester) async {
      final requests = <int>[];
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _screen(
          SizedBox(
            width: 240,
            height: 200,
            child: ListView.builder(
              controller: controller,
              itemExtent: 100,
              scrollDirection: Axis.horizontal,
              scrollCacheExtent: const ScrollCacheExtent.pixels(0),
              itemCount: 100,
              itemBuilder: (_, i) => cinemaTVSizedPoster((pixels) {
                requests.add(i);
                return SizedBox(key: ValueKey('poster-$i'));
              }),
            ),
          ),
        ),
      );
      expect(requests, [0, 1, 2]);
      controller.animateTo(
        4000,
        duration: const Duration(milliseconds: 400),
        curve: Curves.linear,
      );
      await tester.pump();
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(requests, [0, 1, 2]);
      await tester.pumpAndSettle();
      expect(requests, [0, 1, 2, 40, 41, 42]);
      expect(find.byKey(const ValueKey('poster-41')), findsOneWidget);
    },
  );
  testWidgets('fast focus changes reveal one target in nested poster rails', (
    tester,
  ) async {
    final nodes = List.generate(4, (_) => FocusNode());
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });
    const window = ValueKey('rail-viewport');
    await tester.pumpWidget(
      _screen(
        SizedBox(
          key: window,
          width: 270,
          height: 130,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              children: [
                for (int row = 0; row < 2; row++)
                  SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (int col = 0; col < 2; col++)
                          CinemaTVFocus(
                            child: Focus(
                              focusNode: nodes[2 * row + col],
                              child: const SizedBox(width: 200, height: 95),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    for (final target in [3, 0]) {
      for (final i in [1, 2, target]) {
        nodes[i].requestFocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 24));
      }
      await tester.pumpAndSettle();
      expect(nodes[target].hasPrimaryFocus, isTrue);
      final viewport = tester.getRect(find.byKey(window)).inflate(.5);
      final focus = tester.getRect(
        find.byKey(const ValueKey('tv-remote-focus-ring')),
      );
      expect(viewport.contains(focus.topLeft), isTrue);
      expect(viewport.contains(focus.bottomRight), isTrue);
    }
  });
}
