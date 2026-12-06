import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/empty_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));
Finder _card(String uid) => find.byKey(ValueKey('nav-card-$uid'));
Finder _field(String key) =>
    find.descendant(of: _k(key), matching: find.byType(EditableText));

Note _note(String uid, String status, {String tag = '', String? body}) => Note(
  uid: uid,
  summary: 'Note $uid',
  description: 'status: $status\n\n${body ?? 'body of $uid'}',
  categories: ['status-$status', if (tag.isNotEmpty) tag],
  created: DateTime.utc(2026, 1, 1, 0, 0, uid.codeUnitAt(0)),
  lastModified: DateTime.now().toUtc(),
);

/// A mouse drag with pauses so the drop targets see it.
Future<void> _drag(WidgetTester t, Offset from, Offset to) async {
  final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
  await t.pump();
  await g.moveTo(from + const Offset(0, 12));
  await t.pump();
  await g.moveTo(to);
  await t.pump();
  await g.moveTo(to + const Offset(0, 1));
  await t.pump();
  await g.up();
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(seconds: 1));
}

String _status(AppState s, String uid) =>
    PlanItem.fromNote(s.findItem(uid) as Note).status ?? '';

void _desktop() {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
}

Future<void> _filter(WidgetTester t, String choice) async {
  await t.tap(_k('board-filter'));
  await t.pumpAndSettle();
  await t.tap(_k(choice));
  await t.pumpAndSettle();
  await t.tapAt(const Offset(5, 5));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets('the toolbar sits above the columns', (t) async {
    _desktop();
    await pumpHomeApp(t, notes: [_note('a', 'todo')]);
    expect(_k('board-search'), findsOneWidget);
    expect(_k('board-filter'), findsOneWidget);
    expect(
      t.getRect(_k('board-search')).bottom,
      lessThan(t.getRect(_k('board-drop-todo')).top),
    );
    // The search and Filter share one row and one height, as on a list page.
    final h = t.getSize(_k('board-search')).height;
    expect(t.getSize(_k('board-filter')).height, h);
    expect(
      t.getCenter(_k('board-filter')).dy,
      closeTo(t.getCenter(_k('board-search')).dy, 0.5),
    );
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('search narrows the cards and drag still works', (t) async {
    _desktop();
    final s = await pumpHomeApp(
      t,
      notes: [
        _note('a', 'todo', body: 'apple text'),
        _note('b', 'doing', body: 'banana text'),
      ],
    );
    expect(_card('a'), findsOneWidget);
    expect(_card('b'), findsOneWidget);

    await t.enterText(_field('board-search'), 'Note a');
    await t.pumpAndSettle();
    expect(_card('a'), findsOneWidget);
    expect(_card('b'), findsNothing);
    // The body is searched too.
    await t.enterText(_field('board-search'), 'banana');
    await t.pumpAndSettle();
    expect(_card('b'), findsOneWidget);
    expect(_card('a'), findsNothing);

    // A card still drags to another column while the search filters.
    await t.enterText(_field('board-search'), 'text');
    await t.pumpAndSettle();
    expect(_card('a'), findsOneWidget);
    expect(_card('b'), findsOneWidget);
    await _drag(t, t.getCenter(_card('b')), t.getCenter(_k('board-drop-todo')));
    expect(_status(s, 'b'), 'todo');
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a search that keeps nothing shows the no-match state', (
    t,
  ) async {
    _desktop();
    await pumpHomeApp(t, notes: [_note('a', 'todo')]);
    await t.enterText(_field('board-search'), 'zzz');
    await t.pumpAndSettle();
    expect(_k('board-no-match'), findsOneWidget);
    expect(find.text(noMatchesText), findsOneWidget);
    // The toolbar stays, so the search can be cleared again.
    expect(_k('board-search'), findsOneWidget);
    await t.enterText(_field('board-search'), '');
    await t.pumpAndSettle();
    expect(_card('a'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a search that keeps nothing leaves the field focused', (
    t,
  ) async {
    _desktop();
    final s = await pumpHomeApp(t, notes: [_note('a', 'todo')]);
    await t.tap(_field('board-search'));
    await t.pump();
    t.testTextInput.enterText('zzz');
    await t.pumpAndSettle();
    expect(_k('board-no-match'), findsOneWidget);
    // The empty board must not rebuild the field somewhere else: the same
    // field keeps the caret, so the rest of the typing still reaches it.
    final field = t.widget<EditableText>(_field('board-search'));
    expect(field.focusNode.hasFocus, isTrue);
    t.testTextInput.enterText('zzza');
    await t.pumpAndSettle();
    expect(s.boardQuery, 'zzza');
    expect(field.controller.text, 'zzza');
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Filter narrows by kind and tag, with a badge', (t) async {
    _desktop();
    // A tag on part of the work, so the Tag section has a choice.
    final s = await pumpHomeApp(
      t,
      notes: [
        _note('a', 'todo', tag: 'design'),
        _note('b', 'todo'),
      ],
      tasks: [mkTask('t1', summary: 'Bug')],
    );
    expect(_k('board-filter-badge'), findsNothing);
    await _filter(t, 'board-filter-kind-notes');
    expect(_k('board-filter-badge'), findsOneWidget);
    expect(_card('a'), findsOneWidget);
    expect(_card('b'), findsOneWidget);
    expect(_card('t1'), findsNothing);
    expect(s.homeKind, HomeKind.notes);

    // Tags are the board's existing tag filter.
    await _filter(t, 'board-filter-tag-design');
    expect(_card('a'), findsOneWidget);
    expect(_card('b'), findsNothing);
    expect(_k('board-filter-badge'), findsWidgets);

    // Clearing brings the whole board back.
    await _filter(t, 'board-filter-clear');
    expect(_k('board-filter-badge'), findsNothing);
    expect(s.homeKind, HomeKind.all);
    expect(s.tag, isNull);
    expect(_card('t1'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a task kind board filters tasks too', (t) async {
    _desktop();
    await pumpHomeApp(t, tasks: [mkTask('t1', summary: 'Bug')]);
    await _filter(t, 'board-filter-kind-tasks');
    expect(_card('t1'), findsOneWidget);
    await t.enterText(_field('board-search'), 'nothing here');
    await t.pumpAndSettle();
    expect(_k('board-no-match'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the board search is the view\'s own, apart from the panel\'s', (
    t,
  ) async {
    _desktop();
    final s = await pumpHomeApp(
      t,
      notes: [_note('a', 'todo'), _note('b', 'doing')],
    );
    s.setSection(Section.search);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    // Typing on the Board narrows its cards and leaves the side panel's own
    // search alone, so its hits stay what its field says.
    await t.enterText(_field('board-search'), 'Note a');
    await t.pumpAndSettle();
    expect(s.boardQuery, 'Note a');
    expect(s.query, isEmpty);
    expect(s.searchController.text, isEmpty);
    expect(_card('a'), findsOneWidget);
    expect(_card('b'), findsNothing);
    // And the panel's query does not reach the Board.
    s.setQuery('zzz');
    await t.pumpAndSettle();
    expect(_card('a'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Home Board has the same toolbar', (t) async {
    _desktop();
    final s = await pumpTasksApp(t, notes: [_note('a', 'todo')]);
    await s.activateTab(null);
    s.showHome();
    s.setHomeView(HomeView.board);
    await t.pumpAndSettle();
    expect(_k('board-search'), findsOneWidget);
    expect(_k('board-filter'), findsOneWidget);
    await t.enterText(_field('board-search'), 'zzz');
    await t.pumpAndSettle();
    expect(_k('board-no-match'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: the toolbar stacks over the accordion', (t) async {
    _desktop();
    await pumpHomeApp(
      t,
      notes: [_note('a', 'todo')],
      size: const Size(390, 900),
    );
    expect(_k('board-accordion'), findsOneWidget);
    expect(_k('board-search'), findsOneWidget);
    final search = t.getRect(_k('board-search'));
    final filter = t.getRect(_k('board-filter'));
    expect(filter.top, greaterThanOrEqualTo(search.bottom));
    expect(t.getRect(_k('board-acc-todo')).top, greaterThan(filter.bottom));
    await t.enterText(_field('board-search'), 'Note a');
    await t.pumpAndSettle();
    expect(_card('a'), findsOneWidget);
    await t.enterText(_field('board-search'), 'zzz');
    await t.pumpAndSettle();
    expect(_k('board-no-match'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });
}
