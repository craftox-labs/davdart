import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/setting_row.dart';
import 'package:davdart_app/ui/theme.dart' show tokensOf;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

void main() {
  testWidgets('every setting is one aligned row: text left, control right', (
    t,
  ) async {
    final s = await pumpTasksApp(t, size: const Size(390, 844));
    s.setSection(Section.settings);
    await t.tap(_k('menu'));
    await t.pumpAndSettle();
    const ids = [
      'layout-side',
      'open-mode',
      'vim-keys',
      'vim-editor',
      'settings-agents',
    ];
    final labels = <double>[];
    for (final id in ids) {
      final row = _k(id);
      final label = find.descendant(of: row, matching: find.byType(Text)).first;
      labels.add(t.getTopLeft(label).dx);
      // A description wraps in full: it is never cut with an ellipsis.
      for (final d in t.widgetList<Text>(
        find.descendant(of: row, matching: find.byType(Text)),
      )) {
        expect(d.overflow, isNot(TextOverflow.ellipsis), reason: id);
        expect(d.maxLines, isNull, reason: id);
      }
    }
    expect(labels.toSet().length, 1, reason: 'one label x: $labels');
    // Choices show a select (value and chevron), flags a checkbox, Agents a
    // chevron, each on the label's line at the right edge.
    expect(
      find.descendant(
        of: _k('layout-side'),
        matching: find.byType(SettingSelect),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _k('open-mode'),
        matching: find.byType(SettingSelect),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _k('vim-keys'), matching: find.byType(FCheckbox)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _k('settings-agents'),
        matching: find.byType(SettingChevron),
      ),
      findsOneWidget,
    );
    // The select looks like a control: a property row tall on a phone.
    expect(
      t.getSize(find.byType(SettingSelect).first).height,
      tokensOf(t.element(_k('layout-side'))).property.rowHeightTouch,
    );
    for (final (id, control) in [
      ('layout-side', SettingSelect),
      ('vim-keys', FCheckbox),
      ('settings-agents', SettingChevron),
    ]) {
      final c = find.descendant(of: _k(id), matching: find.byType(control));
      final label = find
          .descendant(of: _k(id), matching: find.byType(Text))
          .first;
      expect(
        t.getRect(c).right,
        closeTo(t.getRect(_k(id)).right, 1),
        reason: id,
      );
      expect(t.getCenter(c).dy, closeTo(t.getCenter(label).dy, 4), reason: id);
    }
  });
}
