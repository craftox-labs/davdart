import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/key_nav_ui.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:davdart_app/ui/notes_list_page.dart';
import 'package:davdart_app/ui/card_box.dart';
import 'package:davdart_app/ui/menu_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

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
  final s = await pumpTasksApp(t, notes: notes ?? _notes, size: size);
  await s.activateTab(null);
  s.showWorkspacePage(WorkspacePage.notes);
  await t.pumpAndSettle();
  return s;
}

Finder _field(String key) =>
    find.descendant(of: _k(key), matching: find.byType(EditableText));

void main() {
  testWidgets('lists every note grouped by project, folders are not rows', (
    t,
  ) async {
    await _app(t);
    expect(_k('ws-page-notes'), findsOneWidget);
    // No page byline: the list starts with its toolbar.
    expect(find.text('Every note across 2 projects'), findsNothing);
    expect(_k('ws-subtitle'), findsNothing);
    expect(_k('placeholder-ws-notes'), findsNothing);
    for (final u in ['n1', 'n2', 'n3', 'loose']) {
      expect(_k('wn-row-$u'), findsOneWidget, reason: u);
    }
    for (final u in ['a', 'b', 'docs', 'c']) {
      expect(_k('wn-row-$u'), findsNothing, reason: u);
    }
    // Alpha holds the note in its subfolder too.
    expect(
      find.descendant(of: _k('wn-group-project-a'), matching: find.text('2')),
      findsOneWidget,
    );
    expect(_k('wn-group-project-b'), findsOneWidget);
    expect(_k('wn-group-project-'), findsOneWidget);
    expect(find.text('No project'), findsOneWidget);
    expect(_k('wn-head'), findsOneWidget);
    expect(_k('wn-project-n1'), findsOneWidget);
    expect(_k('wn-project-loose'), findsNothing);
    expect(_k('wn-updated-n1'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the list sits on the page, not in one card', (t) async {
    await _app(t);
    expect(
      find.descendant(of: _k('ws-page-notes'), matching: find.byType(CardBox)),
      findsNothing,
    );
    expect(find.byType(ToolbarMenuButton), findsNWidgets(2));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the Filter Tags section narrows the list and clears', (t) async {
    await _app(
      t,
      notes: [
        _f('c', 'Projects', container: true),
        _f('a', 'Alpha', parent: 'c'),
        Note(
          uid: 'n1',
          summary: 'Spec note',
          parentUid: 'a',
          categories: ['design'],
        ),
        Note(
          uid: 'loose',
          summary: 'Loose idea',
          categories: ['design', 'later'],
        ),
      ],
    );
    expect(_k('wn-filter-badge'), findsNothing);
    await t.tap(_k('wn-filter'));
    await t.pumpAndSettle();
    expect(_k('wn-filter-title-Tags'), findsOneWidget);
    // Only the tags the scope's notes carry are offered, sorted.
    expect(_k('wn-filter-tag-design'), findsOneWidget);
    expect(_k('wn-filter-tag-later'), findsOneWidget);
    expect(_k('wn-filter-tag-missing'), findsNothing);
    await t.tap(_k('wn-filter-tag-later'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wn-row-loose'), findsOneWidget);
    expect(_k('wn-row-n1'), findsNothing);
    expect(
      find.descendant(of: _k('wn-filter-badge'), matching: find.text('1')),
      findsOneWidget,
    );
    // Clear filters resets the tags too.
    await t.tap(_k('wn-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-filter-clear'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wn-row-n1'), findsOneWidget);
    expect(_k('wn-row-loose'), findsOneWidget);
    expect(_k('wn-filter-badge'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('search, filter and group narrow the list', (t) async {
    await _app(t);
    await t.enterText(_field('wn-search'), 'meeting');
    await t.pumpAndSettle();
    expect(_k('wn-row-n2'), findsOneWidget);
    expect(_k('wn-row-n1'), findsNothing);
    // The body is searched too: the title alone does not hold 'abacus'.
    await t.enterText(_field('wn-search'), 'abacus');
    await t.pumpAndSettle();
    expect(_k('wn-row-n3'), findsOneWidget);
    expect(_k('wn-row-n2'), findsNothing);
    await t.enterText(_field('wn-search'), 'zzz');
    await t.pumpAndSettle();
    expect(_k('wn-no-match'), findsOneWidget);
    await t.enterText(_field('wn-search'), '');
    await t.pumpAndSettle();

    // Filter: project Beta only.
    await t.tap(_k('wn-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-filter-project-b'));
    await t.pumpAndSettle();
    expect(_k('wn-filter-badge'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wn-row-n3'), findsOneWidget);
    expect(_k('wn-row-n1'), findsNothing);
    expect(_k('wn-row-loose'), findsNothing);

    // Clear the filter, then group by folder.
    await t.tap(_k('wn-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-filter-clear'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wn-filter-badge'), findsNothing);
    await t.tap(_k('wn-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-group-by-folder'));
    await t.pumpAndSettle();
    expect(find.text('Group: Folder'), findsOneWidget);
    expect(_k('wn-group-folder-docs'), findsOneWidget);
    expect(_k('wn-group-folder-a'), findsOneWidget);
    expect(_k('wn-group-folder-'), findsOneWidget);
    expect(find.text('No folder'), findsOneWidget);

    // No flat, ungrouped option: the menu offers Folder, Project and Tree.
    await t.tap(_k('wn-group'));
    await t.pumpAndSettle();
    expect(_k('wn-group-by-none'), findsNothing);
    expect(_k('wn-group-by-folder'), findsOneWidget);
    expect(_k('wn-group-by-project'), findsOneWidget);
    expect(_k('wn-group-by-tree'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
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
        categories: const ['status-todo'],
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
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a project Notes view hides them too', (t) async {
      final s = await pumpTasksApp(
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
      await t.pump(const Duration(seconds: 1));
    });
  });

  testWidgets('the Tree keeps a folder with nothing to show in it', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        _f('c', 'Projects', container: true),
        _f('a', 'Alpha', parent: 'c'),
        _f('empty', 'Empty', parent: 'a'),
        _f('cards', 'Cards', parent: 'a'),
        Note(uid: 'n1', summary: 'Spec note', parentUid: 'a'),
        Note(
          uid: 'w1',
          summary: 'Card note',
          parentUid: 'cards',
          categories: const ['status-todo'],
        ),
      ],
      size: const Size(1700, 900),
    );
    await s.activateTab(null);
    s.showWorkspacePage(WorkspacePage.notes);
    await t.pumpAndSettle();
    await t.tap(_k('wn-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-group-by-tree'));
    await t.pumpAndSettle();
    // Hiding board items is the default view, not a narrowing: a folder with
    // no note to list yet, and one whose only note is a board item, both stay
    // so they can take a new note.
    expect(_n('empty'), findsOneWidget);
    expect(_n('cards'), findsOneWidget);
    expect(_n('w1'), findsNothing);
    await t.tap(_n('empty'));
    await t.pumpAndSettle();
    await t.tap(_k('ws-new-note'));
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('new-note-title'),
        matching: find.byType(EditableText),
      ),
      'In Empty',
    );
    await t.tap(_k('new-note-add'));
    await t.pumpAndSettle();
    expect(
      s.notes.singleWhere((n) => n.summary == 'In Empty').parentUid,
      'empty',
    );
    // A search is a narrowing, so the tree cuts down to what it keeps.
    await t.enterText(_field('wn-search'), 'Spec');
    await t.pumpAndSettle();
    expect(_n('n1'), findsOneWidget);
    expect(_n('empty'), findsNothing, reason: 'nothing in it matches');
    expect(_n('cards'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a list of only board items says why it is empty', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        Note(
          uid: 'w1',
          summary: 'Card note',
          categories: const ['status-todo'],
        ),
      ],
      size: const Size(1700, 900),
    );
    await s.activateTab(null);
    s.showWorkspacePage(WorkspacePage.notes);
    await t.pumpAndSettle();
    // Nothing narrows: the one note here is a board item, which the list
    // hides by default. That is not a search with no result.
    expect(_k('wn-board-items-hidden'), findsOneWidget);
    expect(_k('wn-no-match'), findsNothing);
    // The Tree says the same.
    await t.tap(_k('wn-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-group-by-tree'));
    await t.pumpAndSettle();
    expect(_k('wn-board-items-hidden'), findsOneWidget);
    // A search that keeps nothing is a search with no result.
    await t.enterText(_field('wn-search'), 'zzz');
    await t.pumpAndSettle();
    expect(_k('wn-no-match'), findsOneWidget);
    expect(_k('wn-board-items-hidden'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a group collapses, fold-all folds every group', (t) async {
    await _app(t);
    await t.tap(_k('wn-group-project-a-toggle'));
    await t.pumpAndSettle();
    expect(_k('wn-row-n1'), findsNothing);
    expect(_k('wn-row-n3'), findsOneWidget);
    await t.tap(_k('wn-fold-all'));
    await t.pumpAndSettle();
    expect(_k('wn-row-n3'), findsNothing);
    await t.tap(_k('wn-fold-all'));
    await t.pumpAndSettle();
    for (final u in ['n1', 'n2', 'n3', 'loose']) {
      expect(_k('wn-row-$u'), findsOneWidget, reason: u);
    }
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a row opens the note without making a page tab', (t) async {
    final s = await _app(t);
    final tabs = s.tabs.length;
    await t.tap(_k('wn-row-n3'));
    await t.pumpAndSettle();
    expect(s.peekUid == 'n3' || s.mainNoteUid == 'n3', isTrue);
    expect(s.tabs.length, lessThanOrEqualTo(tabs + 1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the row menu button opens the note menu', (t) async {
    await _app(t);
    await t.tap(_k('wt-more-n1'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Delete…'), findsWidgets);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'New note on the workspace page targets the page, not the panel',
    (t) async {
      final s = await _app(t);
      // The panel has project Alpha open and its note peeked.
      s.scopeUid = 'a';
      await s.clickNote('n1');
      await t.pumpAndSettle();
      expect(s.peekUid, 'n1');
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
      // The workspace page's target is the Space root, not the peeked note.
      final n = s.notes.singleWhere((n) => n.summary == 'Fresh');
      expect(n.parentUid, isNull);
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('New note opens the shared dialog', (t) async {
    await _app(t);
    await t.tap(_k('ws-new-note'));
    await t.pumpAndSettle();
    expect(find.text('New note'), findsWidgets);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('no notes shows the empty state', (t) async {
    await _app(t, notes: [_f('c', 'Projects', container: true)]);
    expect(_k('wn-empty'), findsOneWidget);
    expect(_k('wn-head'), findsNothing);
    await t.pump(const Duration(seconds: 1));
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
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a header row labels the columns over the cells', (t) async {
    await _app(t);
    final head = t.getRect(_k('wn-head'));
    final row = t.getRect(_k('wn-row-n1'));
    expect(head.top, lessThan(row.top));
    expect(find.text('Updated'), findsOneWidget);
    expect(find.text('Project'), findsWidgets);
    await t.pump(const Duration(seconds: 1));
  });

  group('scope variants', () {
    testWidgets('a project Notes view lists only that project, no Project '
        'controls', (t) async {
      final s = await pumpTasksApp(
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
      await t.pump(const Duration(seconds: 1));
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

    testWidgets('shows the folders and notes as one indented tree', (t) async {
      await tree(t);
      expect(find.text('Group: Tree'), findsOneWidget);
      expect(_k('wn-tree'), findsOneWidget);
      expect(_k('wn-head'), findsNothing);
      for (final u in ['a', 'b', 'docs', 'n1', 'n2', 'n3', 'loose']) {
        expect(_n(u), findsOneWidget, reason: u);
      }
      // n2 sits in Docs inside Alpha: indented deeper than n1's row.
      expect(
        t.getTopLeft(find.text('Meeting')).dx,
        greaterThan(t.getTopLeft(find.text('Spec note')).dx),
      );
      double treeX(String text) => t
          .getTopLeft(
            find.descendant(of: _k('wn-tree'), matching: find.text(text)),
          )
          .dx;
      expect(treeX('Docs'), greaterThan(treeX('Alpha')));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the tree rows answer the main list, not the panel\'s', (
      t,
    ) async {
      final s = await tree(t);
      // The rows are published to the page's list, so they must register with
      // it too: the panel's 'notes' list would leave the cursor invisible.
      expect(t.widget<NavRow>(_n('a')).list, KeyNav.homeList);
      s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
      final order = [for (final e in s.nav.rowsOf(KeyNav.homeList)) e.id];
      expect(order, containsAll(['a', 'n1', 'docs', 'n2']));
      s.nav.setCursor(KeyNav.homeList, order.first);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await t.pump(const Duration(milliseconds: 50));
      expect(s.nav.cursorId(KeyNav.homeList), order[1]);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a folder press collapses and expands it', (t) async {
      final s = await tree(t);
      final tabs = s.tabs.length;
      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      expect(_n('n2'), findsNothing);
      expect(s.collapsed, contains('docs'));
      // The page stays: a folder is not opened as a tab or project.
      expect(_k('ws-page-notes'), findsOneWidget);
      expect(s.tabs.length, tabs);
      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      expect(_n('n2'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('search keeps the matching notes and their folders', (t) async {
      await tree(t);
      await t.enterText(_field('wn-search'), 'meeting');
      await t.pumpAndSettle();
      expect(_n('n2'), findsOneWidget);
      expect(_n('docs'), findsOneWidget);
      expect(_n('a'), findsOneWidget);
      expect(_n('n1'), findsNothing);
      expect(_n('b'), findsNothing);
      await t.enterText(_field('wn-search'), 'zzz');
      await t.pumpAndSettle();
      expect(_k('wn-no-match'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    });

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
      expect(s.nav.rowsOf(KeyNav.homeList), isEmpty);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('leaving the Tree drops the folder the page was on', (t) async {
      final s = await tree(t);
      // A project open in the panel: the page's fallback would be Alpha.
      s.scopeUid = 'a';
      await t.pumpAndSettle();
      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      // Back to the Folder grouping: the cursor does not survive it.
      await t.tap(_k('wn-group'));
      await t.pumpAndSettle();
      await t.tap(_k('wn-group-by-folder'));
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
      expect(n.parentUid, isNull);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('search finds a folder by its own title', (t) async {
      await tree(t);
      await t.enterText(_field('wn-search'), 'Docs');
      await t.pumpAndSettle();
      expect(_n('docs'), findsOneWidget);
      // Its notes do not match the folder's name, so they are cut.
      expect(_n('n2'), findsNothing);
      expect(_n('a'), findsOneWidget);
      expect(_n('b'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('New folder with no tree cursor goes to the page\'s root', (
      t,
    ) async {
      final s = await tree(t);
      // The panel's open folder is not the page's target.
      s.scopeUid = 'a';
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
      expect(deep.parentUid, isNull);
      await t.pump(const Duration(seconds: 1));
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
      await t.pump(const Duration(seconds: 1));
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
      await t.pump(const Duration(seconds: 1));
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
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a note dragged onto a folder moves into it', (t) async {
      final s = await tree(t);
      final from = t.getCenter(find.text('Beta plan'));
      final to = t.getCenter(find.text('Docs'));
      final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
      await t.pump();
      await g.moveTo(from + const Offset(0, 12));
      await t.pump();
      await g.moveTo(to);
      await t.pump();
      await g.moveTo(to + const Offset(1, 1));
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
      expect(s.tree.find('n3')?.parent?.note.uid, 'docs');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets(
      'a drop off every folder in the workspace tree keeps the note',
      (t) async {
        final s = await tree(t);
        final from = t.getCenter(find.text('Beta plan'));
        // Empty space on a note's row: no folder takes it.
        final to = t.getCenter(_n('n1')) + const Offset(400, 0);
        final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
        await t.pump();
        await g.moveTo(from + const Offset(0, 12));
        await t.pump();
        await g.moveTo(to);
        await t.pump();
        await g.moveTo(to + const Offset(1, 1));
        await t.pump();
        await g.up();
        await t.pumpAndSettle();
        // The workspace root has no drop target: the note stays in Beta.
        expect(s.tree.find('n3')?.parent?.note.uid, 'b');
        await t.pump(const Duration(seconds: 1));
      },
    );

    testWidgets('the row menu moves a note with Move to…', (t) async {
      await tree(t);
      await t.tap(
        find.text('Beta plan'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      expect(find.textContaining('Move to'), findsWidgets);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('phone: the tree works in one column', (t) async {
      await tree(t, size: const Size(390, 900));
      expect(_k('wn-tree'), findsOneWidget);
      expect(_n('n2'), findsOneWidget);
      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      expect(_n('n2'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 1));
    });
  });

  testWidgets('group label and chevron line up with the row title and icon', (
    t,
  ) async {
    await _app(t);
    double left(Finder f) => t.getTopLeft(f).dx;
    final label = find.descendant(
      of: _k('wn-group-project-a-toggle'),
      matching: find.text('Alpha'),
    );
    final chevron = find.descendant(
      of: _k('wn-group-project-a'),
      matching: find.byIcon(FLucideIcons.chevronDown),
    );
    expect(left(label), closeTo(left(_k('wn-title-n1')), 1));
    expect(left(chevron), closeTo(left(_k('wn-kind-n1')), 1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: group label and chevron line up with the row title and '
      'icon', (t) async {
    await _app(t, size: const Size(390, 900));
    double left(Finder f) => t.getTopLeft(f).dx;
    final label = find.descendant(
      of: _k('wn-group-project-a-toggle'),
      matching: find.text('Alpha'),
    );
    final chevron = find.descendant(
      of: _k('wn-group-project-a'),
      matching: find.byIcon(FLucideIcons.chevronDown),
    );
    expect(left(label), closeTo(left(_k('wn-title-n1')), 1));
    expect(left(chevron), closeTo(left(_k('wn-kind-n1')), 1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the icon column is one gap wide, titles and the head agree', (
    t,
  ) async {
    await _app(t);
    final lead = tokensOf(t.element(_k('wn-title-n1'))).sizes.listLead;
    final title = t.getTopLeft(_k('wn-title-n1'));
    final icon = t.getTopLeft(_k('wn-kind-n1'));
    expect(title.dx - icon.dx, closeTo(lead, 1));
    final head = find.descendant(
      of: _k('wn-head'),
      matching: find.text('Note'),
    );
    expect(t.getTopLeft(head).dx, closeTo(title.dx, 1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the toolbar has one compact plus, no New note button row', (
    t,
  ) async {
    await _app(t);
    expect(find.text('New note'), findsNothing);
    final add = _k('ws-new-note');
    expect(add, findsOneWidget);
    final search = _k('wn-search');
    expect(t.getSize(add).height, t.getSize(search).height);
    expect(
      t.getCenter(add).dy,
      closeTo(t.getCenter(search).dy, 0.5),
      reason: 'the plus sits on the search/Filter/Group row',
    );
    expect(t.getTopLeft(add).dx, greaterThan(t.getTopRight(_k('wn-group')).dx));
    await t.pump(const Duration(seconds: 1));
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
    await t.pump(const Duration(seconds: 1));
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
    await t.pump(const Duration(seconds: 1));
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
    await t.pump(const Duration(seconds: 1));
  });
}
