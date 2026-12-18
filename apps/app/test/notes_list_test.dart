import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/ui/notes_list_page.dart';
import 'package:davdart_app/ui/card_box.dart';
import 'package:davdart_app/ui/menu_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// A tree row inside the page's tree (the Notes panel has its own).
Finder _n(String uid) => find.descendant(
  of: find.byKey(const Key('wn-tree')),
  matching: find.byKey(Key('nav-notes-$uid')),
);

Note _f(String uid, String name, {String? parent, bool container = false}) =>
    Note(
      uid: uid,
      summary: name,
      parentUid: parent,
      categories: [folderTag, if (container) projectsTag],
    );

final _stamp = DateTime.now().toUtc();

final _notes = [
  _f('c', 'Projects', container: true),
  _f('a', 'Alpha', parent: 'c'),
  _f('b', 'Beta', parent: 'c'),
  _f('docs', 'Docs', parent: 'a'),
  Note(uid: 'n1', summary: 'Spec note', parentUid: 'a', lastModified: _stamp),
  Note(uid: 'n2', summary: 'Meeting', parentUid: 'docs', created: _stamp),
  Note(
    uid: 'n3',
    summary: 'Beta plan',
    description: 'Covers the abacus work',
    parentUid: 'b',
  ),
  Note(uid: 'loose', summary: 'Loose idea'),
];

Future<dynamic> _app(
  WidgetTester t, {
  Size size = const Size(1700, 900),
  List<Note>? notes,
}) async {
  final s = await pumpTasksApp(
    general: false,
    t,
    notes: notes ?? _notes,
    size: size,
  );
  s.openProjectTab('a');
  s.setProjectTab('a', ProjectTab.notes);
  await t.pumpAndSettle();
  return s;
}

void main() {
  testWidgets('the list sits on the page, not in one card', (t) async {
    await _app(t);
    expect(
      find.descendant(of: _k('ws-page-notes'), matching: find.byType(CardBox)),
      findsNothing,
    );
    expect(find.byType(ToolbarMenuButton), findsNWidgets(2));
  });

  group('board items', () {
    // A note whose header carries a status is a board item (a Board card and
    // a Tasks page row), so the Notes lists leave it out unless asked.
    final notes = [
      _f('c', 'Projects', container: true),
      _f('a', 'Alpha', parent: 'c'),
      Note(uid: 'n1', summary: 'Spec note', parentUid: 'a'),
      Note(
        uid: 'w1',
        summary: 'Card note',
        parentUid: 'a',
        description: 'status: todo\n\nDoes the work',
        categories: [cardTag, 'status-todo'],
      ),
    ];

    Future<void> toggle(WidgetTester t) async {
      await t.tap(_k('wn-filter'));
      await t.pumpAndSettle();
      expect(_k('wn-filter-board-items'), findsOneWidget);
      await t.tap(_k('wn-filter-board-items'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
    }

    testWidgets('the workspace page hides them until the Filter adds them', (
      t,
    ) async {
      await _app(t, notes: notes);
      expect(_k('wn-row-n1'), findsOneWidget);
      expect(_k('wn-row-w1'), findsNothing);
      expect(_k('wn-filter-badge'), findsNothing);
      await toggle(t);
      expect(_k('wn-row-w1'), findsOneWidget);
      expect(_k('wn-filter-badge'), findsOneWidget);
      // Clearing the filters brings the default back.
      await t.tap(_k('wn-filter'));
      await t.pumpAndSettle();
      await t.tap(_k('wn-filter-clear'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      expect(_k('wn-row-w1'), findsNothing);
    });

    testWidgets('a project Notes view hides them too', (t) async {
      final s = await pumpTasksApp(
        general: false,
        t,
        notes: notes,
        size: const Size(1700, 900),
      );
      await s.activateTab(null);
      s.openProjectTab('a');
      await t.pumpAndSettle();
      await t.tap(_k('proj-tab-notes'));
      await t.pumpAndSettle();
      expect(_k('wn-row-n1'), findsOneWidget);
      expect(_k('wn-row-w1'), findsNothing);
      await toggle(t);
      expect(_k('wn-row-w1'), findsOneWidget);
    });
  });

  testWidgets('the row menu button opens the note menu', (t) async {
    await _app(t);
    await t.tap(_k('wt-more-n1'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Delete…'), findsWidgets);
  });

  testWidgets('New note opens the shared dialog', (t) async {
    await _app(t);
    await t.tap(_k('ws-new-note'));
    await t.pumpAndSettle();
    expect(find.text('New note'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('phone: one column, chips stack under the title', (t) async {
    await _app(t, size: const Size(390, 900));
    expect(_k('wn-head'), findsNothing);
    expect(_k('wn-row-n1'), findsOneWidget);
    expect(_k('wn-fold-all'), findsOneWidget);
    final title = t.getTopLeft(_k('wn-title-n1'));
    final chip = t.getTopLeft(_k('wn-project-n1'));
    expect(chip.dy, greaterThan(title.dy));
    expect(t.takeException(), isNull);
    await t.tap(_k('wn-row-n1'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('phone: icon and title share a centre line, meta on one line, '
      'toolbar plus, group plus and row more end at one x', (t) async {
    await _app(t, size: const Size(390, 900));
    double cy(String k) => t.getCenter(_k(k)).dy;
    expect(cy('wn-kind-n1'), closeTo(cy('wn-title-n1'), 0.5));
    expect(cy('wn-project-n1'), closeTo(cy('wn-updated-n1'), 0.5));
    final title = t.getRect(_k('wn-title-n1'));
    // The meta line is under the title and starts at the title's x.
    expect(t.getRect(_k('wn-project-n1')).top, greaterThan(title.bottom - 1));
    expect(t.getTopLeft(_k('wn-project-n1')).dx, closeTo(title.left, 0.5));
    // The project chip is as wide as its content, not the whole line.
    expect(t.getSize(_k('wn-project-n1')).width, lessThan(title.width / 2));
    final right = t.getRect(_k('ws-new-note')).right;
    expect(t.getRect(_k('wn-group-add-a')).right, closeTo(right, 0.5));
    expect(t.getRect(_k('wt-more-n1')).right, closeTo(right, 0.5));
    expect(t.takeException(), isNull);
  });

  testWidgets('a header row labels the columns over the cells', (t) async {
    await _app(t);
    final head = t.getRect(_k('wn-head'));
    final row = t.getRect(_k('wn-row-n1'));
    expect(head.top, lessThan(row.top));
    expect(find.text('Updated'), findsOneWidget);
    expect(find.text('Project'), findsWidgets);
  });

  group('scope variants', () {
    testWidgets('a project Notes view lists only that project, no Project '
        'controls', (t) async {
      final s = await pumpTasksApp(
        general: false,
        t,
        notes: _notes,
        size: const Size(1700, 900),
      );
      await s.activateTab(null);
      s.openProjectTab('a');
      await t.pumpAndSettle();
      await t.tap(_k('proj-tab-notes'));
      await t.pumpAndSettle();
      expect(find.byType(NotesListPage), findsOneWidget);
      for (final u in ['n1', 'n2']) {
        expect(_k('wn-row-$u'), findsOneWidget, reason: u);
      }
      for (final u in ['n3', 'loose']) {
        expect(_k('wn-row-$u'), findsNothing, reason: u);
      }
      expect(find.text('Every note in Alpha'), findsNothing);
      // Folder is the default group; Project is not offered.
      expect(find.text('Group: Folder'), findsOneWidget);
      await t.tap(_k('wn-group'));
      await t.pumpAndSettle();
      expect(_k('wn-group-by-project'), findsNothing);
      expect(_k('wn-group-by-tree'), findsOneWidget);
    });
  });

  group('tree', () {
    Future<dynamic> tree(WidgetTester t, {Size? size}) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final s = await _app(t, size: size ?? const Size(1700, 900));
      await t.tap(_k('wn-group'));
      await t.pumpAndSettle();
      await t.tap(_k('wn-group-by-tree'));
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('an empty tree publishes no rows to the keyboard list', (
      t,
    ) async {
      final s = await tree(t);
      expect(s.nav.rowsOf(KeyNav.homeList), isNotEmpty);
      for (final uid in ['n1', 'n2', 'n3', 'loose']) {
        await s.deleteNote(uid);
      }
      await t.pumpAndSettle();
      expect(_k('wn-empty'), findsOneWidget);
      // The page's empty text is body size, not the small inline caption.
      expect(
        t.widget<Text>(find.text('No notes')).style!.fontSize,
        tokensOf(t.element(_k('wn-empty'))).type.bodyStyle.fontSize,
      );
      expect(s.nav.rowsOf(KeyNav.homeList), isEmpty);
    });

    testWidgets('New folder goes into the folder the tree is on', (t) async {
      final s = await tree(t);
      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      await t.tap(_k('ws-new-folder'));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: _k('new-folder-title'),
          matching: find.byType(EditableText),
        ),
        'Deep',
      );
      await t.tap(_k('new-folder-add'));
      await t.pumpAndSettle();
      final deep = s.notes.singleWhere((n) => n.summary == 'Deep');
      expect(deep.parentUid, 'docs');
      expect(AppState.isFolder(deep), isTrue);
    });

    testWidgets('New note goes into the folder the tree is on', (t) async {
      final s = await tree(t);
      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      await t.tap(_k('ws-new-note'));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: _k('new-note-title'),
          matching: find.byType(EditableText),
        ),
        'Fresh',
      );
      await t.tap(_k('new-note-add'));
      await t.pumpAndSettle();
      final n = s.notes.singleWhere((n) => n.summary == 'Fresh');
      expect(n.parentUid, 'docs');
    });

    testWidgets('a folder row menu offers New note and New folder inside', (
      t,
    ) async {
      await tree(t);
      await t.tap(
        find.text('Docs'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      expect(_k('menu-new-note-inside'), findsOneWidget);
      expect(_k('menu-new-folder-inside'), findsOneWidget);
    });

    testWidgets('phone: the tree works in one column', (t) async {
      await tree(t, size: const Size(390, 900));
      expect(_k('wn-tree'), findsOneWidget);
      expect(_n('n2'), findsOneWidget);
      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      expect(_n('n2'), findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('a project group plus creates a note in that project', (t) async {
    final s = await _app(t);
    expect(_k('wn-group-add-a'), findsOneWidget);
    await t.tap(_k('wn-group-add-a'));
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('new-note-title'),
        matching: find.byType(EditableText),
      ),
      'In Alpha',
    );
    await t.tap(_k('new-note-add'));
    await t.pumpAndSettle();
    expect(s.notes.singleWhere((n) => n.summary == 'In Alpha').parentUid, 'a');
  });

  testWidgets('a folder group plus creates a note inside that folder', (
    t,
  ) async {
    final s = await _app(t);
    await t.tap(_k('wn-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-group-by-folder'));
    await t.pumpAndSettle();
    expect(_k('wn-group-add-docs'), findsOneWidget);
    await t.tap(_k('wn-group-add-docs'));
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('new-note-title'),
        matching: find.byType(EditableText),
      ),
      'In Docs',
    );
    await t.tap(_k('new-note-add'));
    await t.pumpAndSettle();
    expect(
      s.notes.singleWhere((n) => n.summary == 'In Docs').parentUid,
      'docs',
    );
  });

  testWidgets('tree mode has the New folder button but no group pluses', (
    t,
  ) async {
    await _app(t);
    await t.tap(_k('wn-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-group-by-tree'));
    await t.pumpAndSettle();
    expect(_k('ws-new-folder'), findsOneWidget);
    expect(_k('wn-group-add-a'), findsNothing);
    expect(_k('ws-new-note'), findsOneWidget);
  });
}
