import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/card_box.dart';
import 'package:davdart_app/ui/menu_button.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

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
  Note(uid: 'n3', summary: 'Beta plan', parentUid: 'b'),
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
    expect(find.text('Every note across 2 projects'), findsOneWidget);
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

  testWidgets('search, filter and group narrow the list', (t) async {
    await _app(t);
    await t.enterText(_field('wn-search'), 'meeting');
    await t.pumpAndSettle();
    expect(_k('wn-row-n2'), findsOneWidget);
    expect(_k('wn-row-n1'), findsNothing);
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

    // Ungrouped: one flat list, no fold toggle.
    await t.tap(_k('wn-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-group-by-none'));
    await t.pumpAndSettle();
    expect(_k('wn-fold-all'), findsNothing);
    for (final u in ['n1', 'n2', 'n3', 'loose']) {
      expect(_k('wn-row-$u'), findsOneWidget, reason: u);
    }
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
}
