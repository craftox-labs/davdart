import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/motion.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final _m = Tokens.light.motion;

Widget _app(Widget child, {bool reduced = false}) => Directionality(
  textDirection: TextDirection.ltr,
  child: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Center(child: child),
  ),
);

Color? _fill(WidgetTester t) {
  final d = t.widget<DecoratedBox>(
    find.descendant(
      of: find.byType(AnimatedContainer),
      matching: find.byType(DecoratedBox),
    ),
  );
  return (d.decoration as BoxDecoration).color;
}

void main() {
  setUp(() => Motion.off = false);
  tearDown(() => Motion.off = true);

  test('tokens: fast < medium < slow, curves differ', () {
    expect(_m.fast, const Duration(milliseconds: 120));
    expect(_m.medium, const Duration(milliseconds: 200));
    expect(_m.slow, const Duration(milliseconds: 280));
    expect(_m.fast < _m.medium && _m.medium < _m.slow, isTrue);
    expect(_m.curve, isNot(_m.exitCurve));
  });

  group('motionDuration', () {
    Future<Duration> read(WidgetTester t, {bool reduced = false}) async {
      late Duration d;
      await t.pumpWidget(
        _app(
          Builder(
            builder: (c) {
              d = motionDuration(c, _m.medium);
              return const SizedBox();
            },
          ),
          reduced: reduced,
        ),
      );
      return d;
    }

    testWidgets('keeps the duration normally', (t) async {
      expect(await read(t), _m.medium);
    });
    testWidgets('zero under reduced motion', (t) async {
      expect(await read(t, reduced: true), Duration.zero);
    });
    testWidgets('zero with the global switch', (t) async {
      Motion.off = true;
      expect(await read(t), Duration.zero);
    });
  });

  group('MotionFill', () {
    Widget fill(Color c) => MotionFill(
      decoration: BoxDecoration(color: c),
      child: const SizedBox(width: 10, height: 10),
    );

    testWidgets('eases between fills', (t) async {
      const a = Color(0xFF000000), b = Color(0xFFFFFFFF);
      await t.pumpWidget(_app(fill(a)));
      await t.pumpWidget(_app(fill(b)));
      await t.pump(_m.fast ~/ 2);
      expect(_fill(t), isNot(b));
      await t.pump(_m.fast);
      expect(_fill(t), b);
    });

    testWidgets('jumps under reduced motion', (t) async {
      const a = Color(0xFF000000), b = Color(0xFFFFFFFF);
      await t.pumpWidget(_app(fill(a), reduced: true));
      await t.pumpWidget(_app(fill(b), reduced: true));
      await t.pump();
      expect(_fill(t), b);
    });
  });

  group('MotionOpacity', () {
    testWidgets('fades, and is instant under reduced motion', (t) async {
      Widget w(double o, bool r) => _app(
        MotionOpacity(opacity: o, child: const SizedBox()),
        reduced: r,
      );
      double now() =>
          t.widget<FadeTransition>(find.byType(FadeTransition)).opacity.value;
      await t.pumpWidget(w(1, false));
      await t.pumpWidget(w(0, false));
      await t.pump(_m.fast ~/ 2);
      expect(now(), inInclusiveRange(0.01, 0.99));
      await t.pumpAndSettle();
      await t.pumpWidget(w(1, true));
      await t.pumpWidget(w(0, true));
      await t.pump();
      expect(now(), 0);
    });
  });

  group('FadeSize', () {
    Widget host(bool visible, {bool appear = true, bool reduced = false}) =>
        _app(
          FadeSize(
            visible: visible,
            appear: appear,
            child: const SizedBox(key: Key('c'), width: 40, height: 40),
          ),
          reduced: reduced,
        );
    double h(WidgetTester t) => t.getSize(find.byKey(const Key('c'))).height;
    double box(WidgetTester t) =>
        t.getSize(find.byType(SizeTransition).first).height;

    testWidgets('grows in on insert', (t) async {
      await t.pumpWidget(host(true));
      await t.pump(_m.medium ~/ 4);
      expect(box(t), lessThan(40));
      await t.pumpAndSettle();
      expect(box(t), 40);
      expect(h(t), 40);
    });

    testWidgets('appear false is there at once', (t) async {
      await t.pumpWidget(host(true, appear: false));
      expect(box(t), 40);
    });

    testWidgets('shrinks out and leaves the tree', (t) async {
      await t.pumpWidget(host(true, appear: false));
      await t.pumpWidget(host(false, appear: false));
      await t.pump(_m.medium ~/ 4);
      expect(box(t), lessThan(40));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('c')), findsNothing);
    });

    testWidgets('reduced motion: instant in and out', (t) async {
      await t.pumpWidget(host(true, reduced: true));
      expect(box(t), 40);
      await t.pumpWidget(host(false, reduced: true));
      expect(find.byKey(const Key('c')), findsNothing);
    });
  });

  group('SlideFade', () {
    Widget host({bool reduced = false}) => _app(
      const SlideFade(child: SizedBox(key: Key('c'), width: 40, height: 40)),
      reduced: reduced,
    );
    double op(WidgetTester t) => t
        .widget<FadeTransition>(find.byType(FadeTransition).last)
        .opacity
        .value;

    testWidgets('fades in over the medium duration', (t) async {
      await t.pumpWidget(host());
      expect(op(t), 0);
      await t.pump(_m.medium ~/ 2);
      expect(op(t), inInclusiveRange(0.01, 0.99));
      await t.pumpAndSettle();
      expect(op(t), 1);
    });

    testWidgets('reduced motion: shown at once', (t) async {
      await t.pumpWidget(host(reduced: true));
      expect(op(t), 1);
    });
  });

  group('ArrivalHighlight', () {
    Widget host({bool active = true, Object? trigger, bool reduced = false}) =>
        _app(
          ArrivalHighlight(
            active: active,
            trigger: trigger,
            child: const SizedBox(width: 40, height: 40),
          ),
          reduced: reduced,
        );
    double alpha(WidgetTester t) {
      final box = t.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(IgnorePointer),
          matching: find.byType(DecoratedBox),
        ),
      );
      return ((box.decoration as BoxDecoration).color!).a;
    }

    testWidgets('tints then fades out', (t) async {
      await t.pumpWidget(host());
      expect(alpha(t), greaterThan(0));
      await t.pumpAndSettle();
      expect(alpha(t), 0);
    });

    testWidgets('replays when the trigger changes', (t) async {
      await t.pumpWidget(host(trigger: 1));
      await t.pumpAndSettle();
      await t.pumpWidget(host(trigger: 2));
      expect(alpha(t), greaterThan(0));
      await t.pumpAndSettle();
    });

    testWidgets('inactive or reduced motion: never shows', (t) async {
      await t.pumpWidget(host(active: false));
      expect(alpha(t), 0);
      await t.pumpWidget(host(reduced: true));
      expect(alpha(t), 0);
    });
  });

  group('InsertScope', () {
    Widget list(List<String> ids, {bool reduced = false}) => _app(
      InsertScope(
        ids: ids,
        child: Column(
          children: [
            for (final id in ids)
              InsertItem(
                key: ValueKey(id),
                id: id,
                child: SizedBox(key: Key('row-$id'), width: 40, height: 40),
              ),
          ],
        ),
      ),
      reduced: reduced,
    );
    double h(WidgetTester t, String id) => t
        .getSize(
          find.ancestor(
            of: find.byKey(Key('row-$id')),
            matching: find.byType(SizeTransition),
          ),
        )
        .height;

    testWidgets('first rows are plain, an inserted row grows in', (t) async {
      await t.pumpWidget(list(['a', 'b']));
      expect(h(t, 'a'), 40);
      await t.pumpWidget(list(['a', 'c', 'b']));
      await t.pump(_m.medium ~/ 4);
      expect(h(t, 'a'), 40);
      expect(h(t, 'c'), lessThan(40));
      await t.pumpAndSettle();
      expect(h(t, 'c'), 40);
    });

    testWidgets('reduced motion: inserted row is there at once', (t) async {
      await t.pumpWidget(list(['a'], reduced: true));
      await t.pumpWidget(list(['a', 'b'], reduced: true));
      expect(h(t, 'b'), 40);
    });
  });

  group('FadeIn', () {
    Widget host({bool reduced = false}) => _app(
      FadeIn(child: SizedBox(key: const Key('c'), width: 40, height: 40)),
      reduced: reduced,
    );
    double op(WidgetTester t) => t
        .widget<FadeTransition>(find.byType(FadeTransition).last)
        .opacity
        .value;

    testWidgets('fades in but is laid out and tappable at once', (t) async {
      await t.pumpWidget(host());
      expect(op(t), 0);
      expect(t.getSize(find.byKey(const Key('c'))), const Size(40, 40));
      await t.pump(_m.slow ~/ 2);
      expect(op(t), inInclusiveRange(0.01, 0.99));
      await t.pumpAndSettle();
      expect(op(t), 1);
    });

    testWidgets('reduced motion: opaque at once', (t) async {
      await t.pumpWidget(host(reduced: true));
      expect(op(t), 1);
    });
  });
}
