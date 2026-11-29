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
    double box(WidgetTester t) =>
        t.getSize(find.byType(SizeTransition).first).height;

    testWidgets('leaving under reduced motion still reports gone', (t) async {
      var gone = 0;
      Widget h(bool v, {bool reduced = false}) => _app(
        FadeSize(
          visible: v,
          onGone: () => gone++,
          child: const SizedBox(width: 40, height: 40),
        ),
        reduced: reduced,
      );
      await t.pumpWidget(h(true));
      await t.pump(_m.medium ~/ 4);
      await t.pumpWidget(h(false, reduced: true));
      await t.pump();
      expect(gone, 1);
    });

    testWidgets('grows in on insert, then is the bare child', (t) async {
      await t.pumpWidget(host(true));
      await t.pump(_m.medium ~/ 4);
      expect(box(t), lessThan(40));
      await t.pumpAndSettle();
      expect(find.byType(SizeTransition), findsNothing);
      expect(find.byType(ClipRect), findsNothing);
      expect(t.getSize(find.byKey(const Key('c'))).height, 40);
    });

    testWidgets('appear false is bare from the start', (t) async {
      await t.pumpWidget(host(true, appear: false));
      expect(find.byType(SizeTransition), findsNothing);
      expect(find.byKey(const Key('c')), findsOneWidget);
    });

    testWidgets('shrinks out inert and leaves the tree', (t) async {
      await t.pumpWidget(host(true, appear: false));
      await t.pumpWidget(host(false, appear: false));
      await t.pump(_m.medium ~/ 4);
      expect(box(t), lessThan(40));
      expect(
        t.widget<IgnorePointer>(find.byType(IgnorePointer).first).ignoring,
        isTrue,
      );
      await t.pumpAndSettle();
      expect(find.byKey(const Key('c')), findsNothing);
    });

    testWidgets('reduced motion: instant in and out', (t) async {
      await t.pumpWidget(host(true, reduced: true));
      expect(find.byKey(const Key('c')), findsOneWidget);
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

  group('InsertScope', () {
    Widget list(List<String> ids, {bool enabled = true}) => _app(
      InsertScope(
        ids: ids,
        enabled: enabled,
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
    );
    bool animating(WidgetTester t, String id) => find
        .ancestor(
          of: find.byKey(Key('row-$id')),
          matching: find.byType(SizeTransition),
        )
        .evaluate()
        .isNotEmpty;

    testWidgets('first mount and initial load: no animation', (t) async {
      await t.pumpWidget(list(['a', 'b']));
      expect(animating(t, 'a'), isFalse);
      // Data arriving after mount: previous set empty.
      await t.pumpWidget(list([]));
      await t.pumpWidget(list(['a', 'b', 'c']));
      expect(animating(t, 'a'), isFalse);
      expect(animating(t, 'c'), isFalse);
    });

    testWidgets('one real insert animates', (t) async {
      await t.pumpWidget(list(['a', 'b']));
      await t.pumpWidget(list(['a', 'c', 'b']));
      await t.pump(_m.medium ~/ 4);
      expect(animating(t, 'a'), isFalse);
      expect(animating(t, 'c'), isTrue);
      await t.pumpAndSettle();
      expect(animating(t, 'c'), isFalse);
    });

    testWidgets('many new rows (filter change) do not animate', (t) async {
      await t.pumpWidget(list(['a']));
      await t.pumpWidget(list(['a', 'b', 'c', 'd', 'e', 'f', 'g']));
      expect(animating(t, 'g'), isFalse);
    });

    testWidgets('a wholesale swap (Space switch) does not animate', (t) async {
      await t.pumpWidget(list(['a', 'b']));
      await t.pumpWidget(list(['x']));
      expect(animating(t, 'x'), isFalse);
    });

    testWidgets('disabled (loading) does not animate', (t) async {
      await t.pumpWidget(list(['a']));
      await t.pumpWidget(list(['a', 'b'], enabled: false));
      expect(animating(t, 'b'), isFalse);
    });
  });

  group('MotionRows (removal)', () {
    Widget list(
      List<String> ids, {
      bool enabled = true,
      bool reduced = false,
      Set<String> tapped = const {},
    }) => _app(
      InsertScope(
        ids: ids,
        enabled: enabled,
        child: MotionRows(
          rows: [
            for (final id in ids)
              MotionRow(
                id,
                ValueKey(id),
                GestureDetector(
                  onTap: () => tapped.add(id),
                  child: SizedBox(key: Key('row-$id'), width: 40, height: 40),
                ),
              ),
          ],
        ),
      ),
      reduced: reduced,
    );
    Finder row(String id) => find.byKey(Key('row-$id'));

    testWidgets('one removed row fades out, is inert, then drops', (t) async {
      final tapped = <String>{};
      await t.pumpWidget(list(['a', 'b', 'c'], tapped: tapped));
      await t.pumpWidget(list(['a', 'c'], tapped: tapped));
      await t.pump(_m.medium ~/ 2);
      expect(row('b'), findsOneWidget);
      expect(
        t
            .getSize(
              find.ancestor(
                of: row('b'),
                matching: find.byType(SizeTransition),
              ),
            )
            .height,
        lessThan(40),
      );
      await t.tap(row('b'), warnIfMissed: false);
      expect(tapped, isNot(contains('b')));
      await t.pumpAndSettle();
      expect(row('b'), findsNothing);
      expect(row('a'), findsOneWidget);
      expect(row('c'), findsOneWidget);
    });

    testWidgets('the last row of a list leaves with the animation', (t) async {
      await t.pumpWidget(list(['a']));
      await t.pumpWidget(list([]));
      await t.pump(_m.medium ~/ 2);
      expect(row('a'), findsOneWidget);
      await t.pumpAndSettle();
      expect(row('a'), findsNothing);
    });

    testWidgets('many gone (filter change) go at once', (t) async {
      await t.pumpWidget(list(['a', 'b', 'c', 'd', 'e', 'f', 'g']));
      await t.pumpWidget(list(['a']));
      expect(row('g'), findsNothing);
      expect(row('b'), findsNothing);
    });

    testWidgets('a wholesale swap (Space switch) goes at once', (t) async {
      await t.pumpWidget(list(['a', 'b']));
      await t.pumpWidget(list(['x', 'y']));
      expect(row('a'), findsNothing);
      expect(row('x'), findsOneWidget);
    });

    testWidgets('disabled (loading) goes at once', (t) async {
      await t.pumpWidget(list(['a', 'b']));
      await t.pumpWidget(list(['a'], enabled: false));
      expect(row('b'), findsNothing);
    });

    testWidgets('reduced motion goes at once', (t) async {
      await t.pumpWidget(list(['a', 'b'], reduced: true));
      await t.pumpWidget(list(['a'], reduced: true));
      expect(row('b'), findsNothing);
    });

    testWidgets('a row that comes back cancels its ghost', (t) async {
      await t.pumpWidget(list(['a', 'b']));
      await t.pumpWidget(list(['a']));
      await t.pump(_m.medium ~/ 4);
      await t.pumpWidget(list(['a', 'b']));
      await t.pumpAndSettle();
      expect(row('b'), findsOneWidget);
      expect(t.getSize(row('b')).height, 40);
    });
  });

  group('limits and resume', () {
    testWidgets('a long list stays lazy with no MotionRows', (t) async {
      Widget host(int n) => _app(
        SizedBox(
          height: 200,
          child: InsertScope(
            ids: [for (var i = 0; i < n; i++) '$i'],
            child: ListView(
              children: motionRowList([
                for (var i = 0; i < n; i++)
                  MotionRow(
                    '$i',
                    ValueKey('r$i'),
                    SizedBox(key: Key('row-$i'), height: 40),
                  ),
              ]),
            ),
          ),
        ),
      );
      await t.pumpWidget(host(Motion.maxRows + 40));
      expect(find.byType(MotionRows), findsNothing);
      expect(find.byType(SizeTransition), findsNothing);
      expect(find.byKey(const Key('row-0')), findsOneWidget);
      expect(find.byKey(const Key('row-90')), findsNothing);
      await t.pumpWidget(host(5));
      expect(find.byType(MotionRows), findsOneWidget);
    });

    testWidgets('MotionRows sync stays linear: 500 rows add and remove', (
      t,
    ) async {
      Widget host(int n) => _app(
        SingleChildScrollView(
          child: InsertScope(
            ids: [for (var i = 0; i < n; i++) '$i'],
            child: MotionRows(
              rows: [
                for (var i = 0; i < n; i++)
                  MotionRow('$i', ValueKey('r$i'), const SizedBox(height: 1)),
              ],
            ),
          ),
        ),
      );
      final sw = Stopwatch()..start();
      await t.pumpWidget(host(500));
      await t.pumpWidget(host(250));
      await t.pumpWidget(host(500));
      await t.pumpAndSettle();
      await t.pumpWidget(host(0));
      await t.pumpAndSettle();
      expect(find.byType(InsertItem), findsNothing);
      expect(sw.elapsed, lessThan(const Duration(seconds: 10)));
    });

    testWidgets('FadeSize resumes mid-run, no jump', (t) async {
      Widget host(bool v) => _app(
        FadeSize(
          visible: v,
          appear: false,
          child: const SizedBox(key: Key('c'), width: 40, height: 40),
        ),
      );
      double op(WidgetTester t) => t
          .widget<FadeTransition>(find.byType(FadeTransition).last)
          .opacity
          .value;
      await t.pumpWidget(host(true));
      await t.pumpWidget(host(false));
      await t.pump(_m.medium ~/ 2);
      final mid = op(t);
      await t.pumpWidget(host(true));
      await t.pump(const Duration(milliseconds: 1));
      expect(op(t), closeTo(mid, 0.15));
      expect(mid, inInclusiveRange(0.01, 0.99));
    });

    testWidgets('animate: false applies a change at once', (t) async {
      Widget host(bool v) => _app(
        FadeSize(
          visible: v,
          animate: false,
          child: const SizedBox(key: Key('c'), width: 40, height: 40),
        ),
      );
      await t.pumpWidget(host(true));
      await t.pumpWidget(host(false));
      expect(find.byKey(const Key('c')), findsNothing);
      expect(find.byType(SizeTransition), findsNothing);
    });

    testWidgets('MotionRows tells when its last ghost is gone', (t) async {
      var idle = 0;
      Widget host(List<String> ids) => _app(
        InsertScope(
          ids: ids,
          child: MotionRows(
            onIdle: () => idle++,
            rows: [
              for (final id in ids)
                MotionRow(id, ValueKey(id), SizedBox(width: 40, height: 40)),
            ],
          ),
        ),
      );
      await t.pumpWidget(host(['a']));
      await t.pumpWidget(host([]));
      await t.pump(_m.medium ~/ 2);
      expect(idle, 0);
      await t.pumpAndSettle();
      expect(idle, greaterThan(0));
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
