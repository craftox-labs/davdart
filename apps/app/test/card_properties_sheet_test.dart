import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

List<String> tags(AppState s) => s.noteTagsOf(s.tree.find('a')!.note);

void main() {
  dueSheetTests();
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets('phone: the open card sheet shows labels as they change', (
    t,
  ) async {
    final s = await pumpHomeApp(
      t,
      size: const Size(360, 780),
      notes: [
        Note(
          uid: 'a',
          summary: 'One',
          description: 'status: todo\n\nbody',
          categories: const ['status-todo'],
        ),
      ],
    );
    s.setView(ViewMode.board);
    await t.pumpAndSettle();
    if (_k('card-more-a').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    await t.tap(_k('card-more-a'));
    await t.pumpAndSettle();
    expect(_k('card-properties-sheet'), findsOneWidget);

    await t.enterText(_k('property-tag-card-labels-field'), 'red');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(tags(s), ['red']);
    expect(_k('card-properties-sheet'), findsOneWidget);
    expect(_k('property-tag-card-labels-red'), findsOneWidget);

    await t.enterText(_k('property-tag-card-labels-field'), 'blue');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(tags(s)..sort(), ['blue', 'red']);
    expect(_k('property-tag-card-labels-blue'), findsOneWidget);
    expect(_k('property-tag-card-labels-red'), findsOneWidget);

    // Removing one: the chip stays as a suggestion, but the item loses it.
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    await t.ensureVisible(_k('property-tag-card-labels-red'));
    await t.tap(_k('property-tag-card-labels-red'));
    await t.pumpAndSettle();
    expect(tags(s), ['blue']);

    // A change made elsewhere shows in the open sheet.
    await s.updateNoteTags('a', ['green']);
    await t.pumpAndSettle();
    expect(_k('card-properties-sheet'), findsOneWidget);
    expect(_k('property-tag-card-labels-green'), findsOneWidget);
    expect(_k('property-tag-card-labels-blue'), findsNothing);
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    await t.ensureVisible(_k('property-tag-card-labels-green'));
    await t.tap(_k('property-tag-card-labels-green'));
    await t.pumpAndSettle();
    expect(tags(s), isEmpty);
  });
}

void _dueSheetNoOverflow(double scale) {
  testWidgets('phone: task card sheet due calendar does not overflow '
      '(text scale $scale)', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await pumpHomeApp(
      t,
      size: const Size(360, 780),
      tasks: [mkTask('a', summary: 'One', days: 2)],
    );
    s.setView(ViewMode.board);
    await t.pumpAndSettle();
    if (_k('card-more-a').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    await t.tap(_k('card-more-a'));
    await t.pumpAndSettle();
    expect(_k('card-properties-sheet'), findsOneWidget);
    expect(_k('property-date-card-due-calendar'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}

void dueSheetTests() {
  _dueSheetNoOverflow(1);
  _dueSheetNoOverflow(1.5);
}
