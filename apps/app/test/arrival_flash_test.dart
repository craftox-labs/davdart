import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/arrival_flash.dart';
import 'package:davdart_app/ui/motion.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

AppState _state() => AppState(
  SeedNotes([Note(uid: 'a', summary: 'A')]),
  prefs: MemoryStorage(),
);

Future<double> _tint(WidgetTester t, AppState s, String uid) async {
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ArrivalFlash(
        state: s,
        uid: uid,
        child: const SizedBox(width: 40, height: 40),
      ),
    ),
  );
  final f = find.descendant(
    of: find.byType(IgnorePointer),
    matching: find.byType(DecoratedBox),
  );
  final tint = f.evaluate().isEmpty
      ? 0.0
      : ((t.widget<DecoratedBox>(f).decoration as BoxDecoration).color!).a;
  await t.pumpAndSettle();
  return tint;
}

void main() {
  setUp(() => Motion.off = false);
  tearDown(() => Motion.off = true);

  test('a mark is taken once, only by its own item', () {
    final s = _state()..markArrival('a');
    expect(s.takeArrival('b'), isFalse);
    expect(s.takeArrival('a'), isTrue);
    expect(s.takeArrival('a'), isFalse);
  });

  testWidgets('a marked item flashes on arrival', (t) async {
    final s = _state()..markArrival('a');
    expect(await _tint(t, s, 'a'), greaterThan(0));
  });

  testWidgets('an unmarked item does not flash', (t) async {
    expect(await _tint(t, _state(), 'a'), 0);
  });
}
