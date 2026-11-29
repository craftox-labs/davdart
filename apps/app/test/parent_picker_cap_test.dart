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
}
