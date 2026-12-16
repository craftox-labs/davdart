import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/chips.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

final _folder = Note(
  uid: 'f',
  summary: 'Projx',
  categories: const ['kind-folder'],
  lastModified: DateTime.utc(2026, 1, 1),
);

Note _note({String body = 'Body text here', List<String> tags = const []}) =>
    Note(
      uid: 'n',
      summary: 'Alpha',
      parentUid: 'f',
      description: 'status: todo\nowner: Sam\n\n$body',
      categories: [cardTag, 'status-todo', ...tags],
      lastModified: DateTime.utc(2026, 1, 2),
    );

Task _task({List<String> tags = const []}) => Task(
  uid: 't',
  summary: 'Fix it',
  parentUid: 'f',
  categories: tags,
  description: 'task body',
  due: const ICalDate('20200101'),
  lastModified: DateTime.utc(2026, 1, 2),
);

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() {
    LocalZone.use(null);
  });

  Future<AppState> pump(WidgetTester t, {Size? size}) async {
    return pumpHomeApp(
      t,
      notes: [
        _folder,
        Note(
          uid: 'k',
          summary: 'Busy',
          categories: [cardTag],
          description: 'status: doing\n\nx',
        ),
        _note(tags: ['a', 'b', 'c']),
      ],
      tasks: [
        _task(tags: ['x', 'y']),
      ],
      size: size ?? const Size(1280, 900),
    );
  }

  testWidgets('doing is green and done is blue on the column dots', (t) async {
    await pumpHomeApp(
      t,
      notes: [
        Note(
          uid: 'k',
          summary: 'Busy',
          description: 'status: doing\n\nx',
          categories: [cardTag, 'status-doing'],
        ),
        Note(
          uid: 'd',
          summary: 'Shipped',
          description: 'status: done\n\nx',
          categories: [cardTag, 'status-done'],
        ),
      ],
      size: const Size(1280, 900),
    );
    Color dot(String label) {
      final header = find
          .ancestor(of: find.text(label), matching: find.byType(Row))
          .first;
      final box = find.descendant(
        of: find.descendant(of: header, matching: find.byType(StatusDot)),
        matching: find.byType(Container),
      );
      return (t.widget<Container>(box.first).decoration! as BoxDecoration)
          .color!;
    }

    expect(dot('DOING'), Tokens.light.statusDoing);
    expect(dot('DONE'), Tokens.light.statusDone);
    expect(Tokens.light.statusDoing, isNot(Tokens.light.statusDone));
  });

  for (final (name, size) in [
    ('wide', const Size(1280, 900)),
    ('phone', const Size(390, 800)),
  ]) {
    testWidgets('$name: a plan item card is titled by its summary, not slug', (
      t,
    ) async {
      await pumpHomeApp(
        t,
        notes: [
          Note(
            uid: 'n',
            summary: 'my-slug: Readable title here',
            description: 'item_id: my-slug\nstatus: todo\n\nbody',
            categories: [cardTag, 'status-todo'],
            lastModified: DateTime.utc(2026, 1, 2),
          ),
        ],
        size: size,
      );
      final card = _k('nav-card-n');
      expect(
        find.descendant(of: card, matching: find.text('Readable title here')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('my-slug')),
        findsNothing,
      );
    });
  }

  testWidgets('owner and decided-by are not on cards', (t) async {
    await pumpHomeApp(
      t,
      notes: [
        Note(
          uid: 'n',
          summary: 'Alpha',
          description: 'status: todo\nowner: Sam\ndecided_by: Kim\n\nbody',
          categories: [cardTag, 'status-todo'],
          lastModified: DateTime.utc(2026, 1, 2),
        ),
      ],
      size: const Size(1280, 900),
    );
    expect(_k('nav-card-n'), findsOneWidget);
    final card = _k('nav-card-n');
    for (final w in ['Sam', 'Kim']) {
      expect(
        find.descendant(of: card, matching: find.textContaining(w)),
        findsNothing,
      );
    }
  });

  testWidgets('phone: grip drag onto another section changes status', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final s = await pump(t, size: const Size(390, 844));
    if (_k('card-kind-n').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    expect(t.getSize(_k('card-grip-n')).width, Tokens.light.sizes.touchTarget);
    final from = t.getCenter(_k('card-grip-n'));
    final to = t.getCenter(_k('board-acc-doing-toggle'));
    final g = await t.startGesture(from);
    await t.pump(const Duration(milliseconds: 50));
    await g.moveTo(to);
    await t.pump();
    await g.moveTo(to + const Offset(0, 1));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(PlanItem.fromNote(s.findItem('n') as Note).status, 'doing');
  });

  testWidgets('phone: the grip drags, a drop on a card ranks', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final s = await pumpHomeApp(
      t,
      notes: [
        Note(
          uid: 'a',
          summary: 'Aaa',
          categories: [cardTag],
          description: 'status: todo\n\nx',
          lastModified: DateTime.utc(2026, 1, 1),
        ),
        Note(
          uid: 'b',
          summary: 'Bbb',
          categories: [cardTag],
          description: 'status: todo\n\nx',
          lastModified: DateTime.utc(2026, 1, 2),
        ),
      ],
      size: const Size(390, 844),
    );
    if (_k('card-kind-a').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    final from = t.getCenter(_k('card-grip-a'));
    final bRect = t.getRect(_k('nav-card-b'));
    final g = await t.startGesture(from);
    await t.pump(const Duration(milliseconds: 50));
    expect(_k('menu-sheet'), findsNothing);
    final to = Offset(bRect.center.dx, bRect.bottom - 3);
    await g.moveTo(to);
    await t.pump();
    await g.moveTo(to + const Offset(0, 1));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    final a = s.findItem('a') as Note;
    final b = s.findItem('b') as Note;
    expect(a.rank, isNotNull);
    expect(b.rank == null || a.rank! > b.rank!, isTrue);
  });

  testWidgets('phone: a long press on the card picks it, no drag', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final s = await pump(t, size: const Size(390, 844));
    if (_k('card-kind-n').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    await t.longPress(_k('card-kind-n'));
    await t.pumpAndSettle();
    // A long press picks the card (selection mode) instead of a menu sheet.
    expect(_k('menu-sheet'), findsNothing);
    expect(s.selectedUids, ['n']);
    expect(PlanItem.fromNote(s.findItem('n') as Note).status, 'todo');
  });

  testWidgets('phone: a long press on the grip does not open the menu', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pump(t, size: const Size(390, 844));
    if (_k('card-grip-n').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    await t.longPress(_k('card-grip-n'));
    await t.pumpAndSettle();
    expect(_k('menu-sheet'), findsNothing);
  });

  testWidgets('phone: the grip strip is as tall as the card', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pump(t, size: const Size(390, 844));
    if (_k('card-grip-n').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    final card = t.getRect(_k('nav-card-n'));
    final grip = t.getRect(_k('card-grip-n'));
    expect(grip.height, card.height);
    expect(grip.right, card.right);
  });

  testWidgets('phone: the grip still drags after a 30 second hold', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final s = await pump(t, size: const Size(390, 844));
    if (_k('card-grip-n').evaluate().isEmpty) {
      await t.tap(_k('board-acc-todo-toggle'));
      await t.pumpAndSettle();
    }
    final from = t.getCenter(_k('card-grip-n'));
    final to = t.getCenter(_k('board-acc-doing-toggle'));
    final g = await t.startGesture(from);
    await t.pump(const Duration(seconds: 30));
    expect(_k('menu-sheet'), findsNothing);
    await g.moveTo(to);
    await t.pump();
    await g.moveTo(to + const Offset(0, 1));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(PlanItem.fromNote(s.findItem('n') as Note).status, 'doing');
  });
}
