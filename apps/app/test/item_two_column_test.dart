import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/item_sections.dart';
import 'package:davdart_app/ui/list_page_parts.dart' show ChevronToggle;
import 'package:davdart_app/ui/property/property_defs.dart';
import 'package:davdart_app/ui/property/property_row.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/semantics.dart';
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
  testWidgets('Properties: chevron over the row icons, label over the row '
      'titles, one header gap', (t) async {
    await _open(t, 'task');
    final head = _k('properties-toggle');
    final row = find.byType(PropertyRow).first;
    final chevron = find.descendant(of: head, matching: find.byType(Icon));
    final label = find.descendant(of: head, matching: find.byType(Text));
    final icon = find.descendant(of: row, matching: find.byType(Icon));
    final title = find.descendant(of: row, matching: find.byType(Text));
    expect(_r(t, chevron).center.dx, closeTo(_r(t, icon).center.dx, 0.5));
    expect(_r(t, label).left, closeTo(_r(t, title).left, 0.5));
    final gap = tokensOf(t.element(row)).space.sectionHeadGap;
    expect(_r(t, row).top - _r(t, head).bottom, closeTo(gap, 0.5));
  });

  for (final kind in ['note', 'task', 'event']) {
    testWidgets('$kind page, wide: Properties and text left, Comments right', (
      t,
    ) async {
      await _open(t, kind);
      final uid = {'note': 'n1', 'task': 'k1', 'event': 'e1'}[kind]!;
      final rail = _r(t, _k('item-rail'));
      final props = _r(t, _k('properties-section'));
      final comments = _r(t, _k('comments-$uid'));
      final activity = _r(t, _k('activity-$uid'));
      final composer = _r(t, _k('comment-composer-$uid'));
      final title = _r(
        t,
        find.descendant(of: _k('main-note'), matching: _k('pane-title')),
      );
      // Title and Properties in the left column, only discussion in the rail.
      expect(title.right, lessThanOrEqualTo(rail.left));
      expect(props.right, lessThanOrEqualTo(rail.left));
      expect(props.top, greaterThanOrEqualTo(title.bottom));
      for (final r in [comments, composer]) {
        expect(r.left, greaterThanOrEqualTo(rail.left - 0.5));
        expect(r.right, lessThanOrEqualTo(rail.right + 0.5));
      }
      // Activity closes the left column, not the rail.
      expect(activity.right, lessThanOrEqualTo(rail.left));
      expect(activity.top, greaterThanOrEqualTo(props.bottom));
      expect(_k('item-rail-composer'), findsNothing);
      // The composer sits on top of the comments.
      expect(composer.top, lessThan(_r(t, find.text('first comment')).top));
      // The text sits under Properties.
      if (kind == 'note') {
        expect(
          t.getTopLeft(find.text('Body text here')).dy,
          greaterThanOrEqualTo(props.bottom),
        );
      }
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
    // They are under the standard rows.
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
    final railTop = _r(t, _k('comments-n1')).top;
    final firstLine = find.text('line 0');
    final bodyTop = t.getTopLeft(firstLine).dy;
    await t.drag(find.text('line 0'), const Offset(0, -300));
    await t.pumpAndSettle();
    // The body moved; the rail did not.
    expect(t.getTopLeft(firstLine).dy, lessThan(bodyTop - 100));
    expect(_r(t, _k('comments-n1')).top, railTop);
  });

  testWidgets('narrow: one column, Properties open, then collapses', (t) async {
    await _open(t, 'task', size: const Size(600, 900), propertiesOpen: false);
    expect(_k('item-rail'), findsNothing);
    expect(_k('properties-section'), findsOneWidget);
    expect(_k('property-priority'), findsOneWidget);
    await t.tap(_k('properties-toggle'));
    await t.pumpAndSettle();
    expect(_k('property-priority'), findsNothing);
  });

  testWidgets('phone: title, chips, text, Properties, Comments', (t) async {
    for (final kind in ['task', 'note', 'event']) {
      await _open(t, kind, size: const Size(390, 900));
      final id = switch (kind) {
        'note' => 'n1',
        'task' => 'k1',
        _ => 'e1',
      };
      final order = [
        _k('pane-title'),
        _k('item-chips'),
        _k('properties-section'),
        _k('comments-$id'),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          _r(t, order[i]).top,
          greaterThan(_r(t, order[i - 1]).top),
          reason: '$kind $i',
        );
      }
      // Status and Due always have a chip on the phone (a prompt while
      // unset) and no row in Properties.
      expect(_k('chip-status'), findsOneWidget);
      expect(_k('property-status'), findsNothing);
      expect(_k('property-due'), findsNothing);
      expect(_k('chip-due'), kind == 'event' ? findsNothing : findsOneWidget);
    }
  });

  testWidgets('phone: an unset due is a prompt chip that opens the picker', (
    t,
  ) async {
    final handle = t.ensureSemantics();
    await _open(t, 'task', size: const Size(390, 900));
    expect(find.text('Due —'), findsOneWidget);
    final node = t.getSemantics(_k('chip-due'));
    expect(node.hint, Props.due.setLabel);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
    await t.tap(_k('chip-due'));
    await t.pumpAndSettle();
    expect(_k('property-sheet-due'), findsOneWidget);
  });

  testWidgets('phone: a chip opens the same picker as its row did', (t) async {
    await _open(t, 'task', size: const Size(390, 900));
    await t.tap(_k('chip-status'));
    await t.pumpAndSettle();
    expect(_k('property-sheet-status'), findsOneWidget);
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    await _open(t, 'event', size: const Size(390, 900));
    await t.tap(_k('chip-when'));
    await t.pumpAndSettle();
    expect(_k('property-sheet-when'), findsOneWidget);
  });

  testWidgets('peek: one column, Properties open by default', (t) async {
    final s = await pumpTasksApp(
      t,
      tasks: [mkTask('k1', summary: 'Pay rent')],
      propertiesOpen: false,
    );
    s.select('k1');
    await t.pumpAndSettle();
    expect(_k('detail-pane'), findsOneWidget);
    expect(_k('item-rail'), findsNothing);
    expect(_k('property-status'), findsOneWidget);
    expect(_k('comments-k1'), findsOneWidget);
    await t.tap(_k('properties-toggle'));
    await t.pumpAndSettle();
    expect(_k('property-status'), findsNothing);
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

  testWidgets('the sort button flips the order and is remembered', (t) async {
    final s = await _open(t, 'task');
    await s.addComment('k1', 'second comment');
    await t.pumpAndSettle();
    final cs = s.commentsFor('k1');
    Finder row(int i) => _k('comment-${cs[i].uid}');
    final sort = _k('comments-sort-k1');
    expect(sort, findsOneWidget);
    // Oldest first by default.
    expect(_r(t, row(0)).top, lessThan(_r(t, row(1)).top));
    await t.tap(sort);
    await t.pumpAndSettle();
    expect(_r(t, row(1)).top, lessThan(_r(t, row(0)).top));
    // The composer stays above both.
    expect(
      _r(t, _k('comment-composer-k1')).bottom,
      lessThanOrEqualTo(_r(t, row(1)).top),
    );
    expect(s.prefs!.read('davdart.comments-newest-first.v1'), 'true');
    await t.tap(sort);
    await t.pumpAndSettle();
    expect(_r(t, row(0)).top, lessThan(_r(t, row(1)).top));
    expect(s.prefs!.read('davdart.comments-newest-first.v1'), isNull);
    // Lets forui's tooltip-exit timer of the pressed button run out.
    await t.pump(const Duration(milliseconds: 400));
  });

  testWidgets('peek: composer on top, sort button present', (t) async {
    final s = await pumpTasksApp(t, tasks: [mkTask('k1', summary: 'Pay rent')]);
    await s.addComment('k1', 'first comment');
    s.select('k1');
    await t.pumpAndSettle();
    expect(_k('comments-sort-k1'), findsOneWidget);
    expect(
      _r(t, _k('comment-composer-k1')).top,
      lessThan(_r(t, find.text('first comment')).top),
    );
  });

  testWidgets('peek: the Comments chevron reads open beside the composer', (
    t,
  ) async {
    final s = await pumpTasksApp(t, tasks: [mkTask('k1', summary: 'Pay rent')]);
    s.select('k1');
    await t.pumpAndSettle();
    // No comments yet: only the pinned composer is shown under the heading.
    expect(_k('comment-composer-k1'), findsOneWidget);
    final chevron = find.descendant(
      of: _k('comments-k1-toggle'),
      matching: find.byType(ChevronToggle),
    );
    expect(t.widget<ChevronToggle>(chevron).open, isTrue);
    expect(t.widget<ChevronToggle>(chevron).dim, isFalse);
  });

  testWidgets('card peek: Tasks to Comments is the section stack gap', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        Note(uid: 'c1', summary: 'Card', categories: [cardTag]),
      ],
      tasks: [mkTask('k1', summary: 'Sub', parent: 'c1')],
    );
    await s.openNote('c1', mode: OpenMode.peek);
    await t.pumpAndSettle();
    final gap = tokensOf(t.element(_k('child-tasks-c1'))).space.sectionStackGap;
    expect(
      _r(t, _k('comments-c1')).top - _r(t, _k('child-tasks-c1')).bottom,
      closeTo(gap, 0.5),
    );
  });

  testWidgets('phone: the item title is the page title style', (t) async {
    await _open(t, 'task', size: const Size(390, 900));
    final type = tokensOf(t.element(_k('pane-title'))).type;
    final size = t.widget<Text>(_k('pane-title')).style!.fontSize;
    expect(size, type.titleStyle.fontSize);
    expect(size, greaterThan(type.paneTitleStyle.fontSize!));
  });
}
