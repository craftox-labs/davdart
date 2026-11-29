import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/property/parent_property_picker.dart';
import 'package:davdart_app/ui/property/property_dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

void main() {
  testWidgets('a broad search lists at most maxMatches rows, built lazily', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        for (var i = 0; i < 400; i++) Note(uid: 'n$i', summary: 'Note $i'),
      ],
      tasks: [mkTask('me', summary: 'Mover')],
    );
    showMoveToParentDialog(
      t.element(find.byKey(const Key('home-page'))),
      s,
      'me',
    );
    await t.pumpAndSettle();
    await t.enterText(_k('property-parent-move-search'), 'note');
    await t.pumpAndSettle();
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(
            'property-parent-move-n',
          ),
    );
    expect(rows.evaluate().length, inInclusiveRange(1, parentPickerMaxMatches));
    expect(_k('property-parent-move-top'), findsOneWidget);
  });

  testWidgets('a truncated search says so and ranks prefix hits first', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        Note(uid: 'a', summary: 'Old note'),
        for (var i = 0; i < 40; i++) Note(uid: 'f$i', summary: 'Xnote $i'),
        Note(uid: 'z', summary: 'Notebook'),
      ],
      tasks: [mkTask('me', summary: 'Mover')],
    );
    showMoveToParentDialog(
      t.element(find.byKey(const Key('home-page'))),
      s,
      'me',
    );
    await t.pumpAndSettle();
    await t.enterText(_k('property-parent-move-search'), 'note');
    await t.pumpAndSettle();
    final prefix = t.getTopLeft(_k('property-parent-move-z')).dy;
    final word = t.getTopLeft(_k('property-parent-move-a')).dy;
    expect(prefix, lessThan(word));
    await t.scrollUntilVisible(
      find.text('Showing 30 of 42, keep typing to narrow'),
      100,
      scrollable: find.descendant(
        of: find.byWidgetPredicate((w) => w is ListView && w.shrinkWrap),
        matching: find.byType(Scrollable),
      ),
    );
    await t.enterText(_k('property-parent-move-search'), 'notebook');
    await t.pumpAndSettle();
    expect(find.textContaining('Showing'), findsNothing);
  });

  testWidgets('an item added while the picker is open appears', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [Note(uid: 'a', summary: 'Alpha')],
      tasks: [mkTask('me', summary: 'Mover')],
    );
    showMoveToParentDialog(
      t.element(find.byKey(const Key('home-page'))),
      s,
      'me',
    );
    await t.pumpAndSettle();
    await t.enterText(_k('property-parent-move-search'), 'brand');
    await t.pumpAndSettle();
    final inPicker = find.descendant(
      of: find.byWidgetPredicate((w) => w is ListView && w.shrinkWrap),
      matching: find.text('Brand new'),
    );
    expect(inPicker, findsNothing);
    await s.addNote('Brand new');
    await t.pumpAndSettle();
    await t.enterText(_k('property-parent-move-search'), 'brand n');
    await t.pumpAndSettle();
    expect(inPicker, findsOneWidget);
  });
}
