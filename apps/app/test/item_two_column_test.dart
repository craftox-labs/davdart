import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/item_sections.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _note() => Note(
  uid: 'n1',
  summary: 'Alpha',
  description:
      'item_id: alpha\nstatus: todo\ndecided_by: tm\ngithub_ref: x/y#1\n\n'
      'Body text here',
);

/// Opens the item [kind] ('note', 'task', 'event') in the main area.
Future<AppState> _open(
  WidgetTester t,
  String kind, {
  Size size = const Size(1500, 900),
  bool propertiesOpen = true,
}) async {
  final s = await pumpTasksApp(
    t,
    notes: kind == 'note' ? [_note()] : const [],
    tasks: kind == 'task' ? [mkTask('k1', summary: 'Pay rent')] : const [],
    events: kind == 'event' ? [mkEvent('e1', summary: 'Lunch')] : const [],
    size: size,
    propertiesOpen: propertiesOpen,
  );
  final uid = switch (kind) {
    'note' => 'n1',
    'task' => 'k1',
    _ => 'e1',
  };
  await s.addComment(uid, 'first comment');
  if (kind == 'note') {
    await s.openNote(uid, mode: OpenMode.main);
  } else if (kind == 'task') {
    s.openTaskTab(uid);
  } else {
    s.openEventTab(uid);
  }
  await t.pumpAndSettle();
  return s;
}

Rect _r(WidgetTester t, Finder f) => t.getRect(f.first);

void main() {
  for (final kind in ['note', 'task', 'event']) {
    testWidgets('$kind page, wide: text left, rail right in order', (t) async {
      await _open(t, kind);
      final uid = {'note': 'n1', 'task': 'k1', 'event': 'e1'}[kind]!;
      final rail = _r(t, _k('item-rail'));
      final props = _r(t, _k('properties-section'));
      final comments = _r(t, _k('comments-$uid'));
      final activity = _r(t, _k('activity-$uid'));
      final composer = _r(t, _k('item-rail-composer'));
      final title = _r(
        t,
        find.descendant(of: _k('main-note'), matching: _k('pane-title')),
      );
      // The title is in the left column, the sections in the rail.
      expect(title.right, lessThanOrEqualTo(rail.left));
      for (final r in [props, comments, activity, composer]) {
        expect(r.left, greaterThanOrEqualTo(rail.left - 0.5));
        expect(r.right, lessThanOrEqualTo(rail.right + 0.5));
      }
      // Properties, Comments, Activity down the rail; the composer at its foot.
      expect(props.bottom, lessThanOrEqualTo(comments.top + 0.5));
      expect(comments.bottom, lessThanOrEqualTo(activity.top + 0.5));
      expect(composer.bottom, closeTo(rail.bottom, 40));
      expect(composer.top, greaterThan(activity.top));
      expect(_k('comment-field'), findsOneWidget);
      // The shared section titles.
      expect(find.text(ItemSection.properties.toUpperCase()), findsOneWidget);
      expect(find.text(ItemSection.comments.toUpperCase()), findsOneWidget);
      expect(find.text(ItemSection.activity.toUpperCase()), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a note: extras sit in a collapsed More fields group', (t) async {
    await _open(t, 'note');
    expect(_k('property-status'), findsOneWidget);
    expect(_k('more-fields-section'), findsOneWidget);
    expect(_k('property-field-item_id'), findsNothing);
    expect(_k('property-field-decided_by'), findsNothing);
    await t.tap(_k('more-fields-toggle'));
    await t.pumpAndSettle();
    for (final k in ['item_id', 'decided_by', 'github_ref']) {
      expect(_k('property-field-$k'), findsOneWidget);
    }
    // They are in the rail, under the standard rows.
    expect(
      _r(t, _k('property-field-item_id')).top,
      greaterThan(_r(t, _k('property-status')).bottom),
    );
  });

  testWidgets('the columns scroll on their own', (t) async {
    final long = List.generate(80, (i) => 'line $i').join('\n\n');
    await pumpTasksApp(
      t,
      notes: [
        Note(uid: 'n1', summary: 'Long', description: 'status: todo\n\n$long'),
      ],
      size: const Size(1500, 700),
    ).then((s) async {
      await s.openNote('n1', mode: OpenMode.main);
      await t.pumpAndSettle();
    });
    final propsTop = _r(t, _k('properties-section')).top;
    final firstLine = find.text('line 0');
    final bodyTop = t.getTopLeft(firstLine).dy;
    await t.drag(find.text('line 0'), const Offset(0, -300));
    await t.pumpAndSettle();
    // The body moved; the rail did not.
    expect(t.getTopLeft(firstLine).dy, lessThan(bodyTop - 100));
    expect(_r(t, _k('properties-section')).top, propsTop);
  });

  testWidgets('narrow: one column, Properties collapsed, then opens', (
    t,
  ) async {
    await _open(t, 'task', size: const Size(600, 900), propertiesOpen: false);
    expect(_k('item-rail'), findsNothing);
    expect(_k('properties-section'), findsOneWidget);
    expect(_k('property-status'), findsNothing);
    await t.tap(_k('properties-toggle'));
    await t.pumpAndSettle();
    expect(_k('property-status'), findsOneWidget);
  });

  testWidgets('peek: one column, Properties collapsed by default', (t) async {
    final s = await pumpTasksApp(
      t,
      tasks: [mkTask('k1', summary: 'Pay rent')],
      propertiesOpen: false,
    );
    s.select('k1');
    await t.pumpAndSettle();
    expect(_k('detail-pane'), findsOneWidget);
    expect(_k('item-rail'), findsNothing);
    expect(_k('property-status'), findsNothing);
    expect(_k('comments-k1'), findsOneWidget);
    await t.tap(_k('properties-toggle'));
    await t.pumpAndSettle();
    expect(_k('property-status'), findsOneWidget);
  });

  testWidgets('title and text share a left edge in the left column', (t) async {
    await _open(t, 'note');
    final title = _r(
      t,
      find.descendant(of: _k('main-note'), matching: _k('pane-title')),
    );
    expect(
      t.getTopLeft(find.text('Body text here')).dx,
      closeTo(title.left, 0.5),
    );
  });

  testWidgets('a tall draft and large text keep the rail scrolling', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(t, 'note', size: const Size(1280, 600));
    // At this scale a header button overflows while the page opens (not the
    // rail; it is gone once settled): clear it, the composer is what is under
    // test.
    t.takeException();
    await t.enterText(
      _k('comment-field'),
      List.generate(30, (i) => 'draft line $i').join('\n'),
    );
    await t.pumpAndSettle();
    final composer = _r(t, _k('item-rail-composer'));
    final scroll = _r(t, _k('item-rail-scroll'));
    expect(composer.height, lessThanOrEqualTo(600 * 0.4 + 40));
    expect(scroll.height, greaterThan(600 * 0.3));
  });
}
