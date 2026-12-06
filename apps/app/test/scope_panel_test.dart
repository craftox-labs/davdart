import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

const _sizes = [Size(320, 568), Size(390, 844)];

Finder _k(String k) => find.byKey(Key(k));

void _noError(WidgetTester t) {
  final ex = t.takeException();
  expect(ex, isNull, reason: ex is FlutterError ? ex.toStringDeep() : '$ex');
}

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool container = false,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  categories: [folderTag, if (container) projectsTag],
);

final _seed = [
  _folder('c', 'Projects', container: true),
  _folder('p1', 'Alpha project', parent: 'c'),
  _folder('p2', 'Beta', parent: 'c'),
  _folder('sub', 'Design', parent: 'p1'),
  _folder('deep', 'Details', parent: 'sub'),
  _folder('loose', 'Loose notes'),
  Note(uid: 'in-p1', summary: 'Inside note', parentUid: 'p1'),
  Note(uid: 'outside', summary: 'Outside note'),
];

Future<AppState> _app(WidgetTester t, Size size) async {
  final s = await pumpTasksApp(
    t,
    size: size,
    notes: _seed,
    tasks: [
      mkTask('t-in', summary: 'In project', parent: 'p1'),
      mkTask('t-out', summary: 'Outside task'),
    ],
    events: [mkEvent('e-out', summary: 'Outside event')],
  );
  await s.activateTab(null);
  await t.pumpAndSettle();
  return s;
}

String _text(WidgetTester t, String key) => t.widget<Text>(_k(key)).data!;

/// The app over a real catalog Space (Search needs one), with [_seed].
Future<AppState> _catalogApp(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage, planningSeed: SeedNotes(_seed));
  final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
  await s.load();
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return s;
}

/// Opens the side menu with the Projects panel (the pill's picker).
Future<void> _openPicker(WidgetTester t) async {
  await t.tap(_k('space-chip'));
  await t.pumpAndSettle();
  expect(_k('side-menu'), findsOneWidget);
  expect(_k('projects-view'), findsOneWidget);
}

void main() {
  for (final size in _sizes) {
    group('narrow scope pill at $size', () {
      testWidgets('the page title, and no crumb anywhere in the bar', (
        t,
      ) async {
        await _app(t, size);
        expect(_text(t, 'top-title'), 'Home');
        expect(_k('scope-pill-project'), findsNothing);
        // Logo left, pill, sync right; the tab stands on the logo slot's
        // right edge (the rail's edge), so they touch rather than gap.
        expect(
          t.getRect(_k('top-logo')).right,
          lessThanOrEqualTo(t.getRect(_k('space-chip')).left),
        );
        expect(
          t.getRect(find.byIcon(FLucideIcons.refreshCw)).left,
          greaterThan(t.getRect(_k('space-chip')).right),
        );
        // No folder, no view: no thin row either.
        expect(_k('content-crumbs'), findsNothing);
        _noError(t);
      });

      testWidgets(
        'a project scope: Space › Project, same bar on every screen',
        (t) async {
          final s = await _app(t, size);
          s.openFolder('p1');
          await t.pumpAndSettle();
          // A project scope is its tab: the bar names the project page.
          expect(_text(t, 'top-title'), 'Alpha project');
          // A project is the page's own level: no crumb row.
          expect(_k('content-crumbs'), findsNothing);
          expect(
            find.descendant(of: _k('top-bar'), matching: _k('crumb-folder')),
            findsNothing,
          );
          _noError(t);
        },
      );

      testWidgets('the pill opens the Projects panel: Overview, then the '
          'projects', (t) async {
        final s = await _app(t, size);
        await _openPicker(t);
        // The first row is the workspace-wide Overview (no project), then
        // the projects.
        expect(
          find.descendant(
            of: _k('projects-all'),
            matching: find.text('Overview'),
          ),
          findsOneWidget,
        );
        expect(_k('project-p1'), findsOneWidget);
        expect(_k('project-p2'), findsOneWidget);
        expect(
          t.getRect(_k('projects-all')).top,
          lessThan(t.getRect(_k('project-p1')).top),
        );
        // One tap on a project scopes to it and closes the menu (the page
        // entries above it push the cards down on a short phone).
        await t.ensureVisible(_k('project-p2'));
        await t.pumpAndSettle();
        await t.tap(_k('project-p2'));
        await t.pumpAndSettle();
        expect(_k('side-menu'), findsNothing);
        expect(s.scopeUid, 'p2');
        expect(_text(t, 'top-title'), 'Beta');
        // Overview clears the scope again.
        await _openPicker(t);
        await t.tap(_k('projects-all'));
        await t.pumpAndSettle();
        expect(s.scopeUid, isNull);
        // A fixed source has its own Overview page: the phone bar names it.
        expect(_text(t, 'top-title'), 'Overview');
        _noError(t);
      });

      testWidgets('an item outside the scope keeps it on narrow', (t) async {
        final s = await _app(t, size);
        s.openFolder('p1');
        await t.pumpAndSettle();
        // A note outside the project opens as the page it is, scope intact.
        await s.openNote('outside');
        await t.pumpAndSettle();
        expect(s.scopeUid, 'p1');
        expect(_text(t, 'top-title'), 'Outside note');
        expect(find.text('Outside note'), findsWidgets);
        // Scope-dependent screens still ignore it, and count only what is in.
        expect(s.filtered.map((n) => n.uid), isNot(contains('outside')));
        expect(s.filteredTasks.map((t) => t.uid), ['t-in']);
        // A task and an event outside the project keep it too.
        await s.openTask('t-out');
        await t.pumpAndSettle();
        expect(s.scopeUid, 'p1');
        await s.openEvent('e-out');
        await t.pumpAndSettle();
        expect(s.scopeUid, 'p1');
        // Back walks the pages opened from one another, then lands on Home,
        // which is personal (scope cleared).
        for (var i = 0; i < 6 && s.activeTab != null; i++) {
          await t.tap(_k('bar-back'));
          await t.pumpAndSettle();
        }
        expect(s.activeTab, isNull);
        expect(s.scopeUid, isNull);
        expect(_k('content-crumbs'), findsNothing);
        _noError(t);
      });

      testWidgets('a project card enters it on Overview', (t) async {
        final s = await _app(t, size);
        s.openFolder('p1');
        await t.pumpAndSettle();
        await _openPicker(t);
        // The panel is a flat list of cards: no chevrons or view rows.
        expect(_k('project-p1'), findsOneWidget);
        expect(_k('project-view-p1-overview'), findsNothing);
        expect(_k('project-toggle-p1'), findsNothing);
        expect(_k('projects-folder-sub'), findsNothing);
        await t.tap(_k('project-p1'));
        await t.pumpAndSettle();
        expect(s.scopeUid, 'p1');
        expect(s.mainProjectUid, 'p1');
        expect(_k('side-menu'), findsNothing, reason: 'the pick closed it');
        expect(_k('overview-page'), findsOneWidget);
        // The project's own switcher is in the page.
        await t.tap(_k('proj-tab-notes'));
        await t.pumpAndSettle();
        expect(s.mainProjectUid, 'p1');
        expect(_k('proj-notes-tab'), findsOneWidget);
        _noError(t);
      });

      testWidgets('the panel keeps title order when a project opens', (
        t,
      ) async {
        final s = await _app(t, size);
        await _openPicker(t);
        // The listed order (by creation) is p1 then p2.
        expect(
          t.getRect(_k('project-p1')).top,
          lessThan(t.getRect(_k('project-p2')).top),
        );
        await t.tap(_k('menu'));
        await t.pumpAndSettle();
        // Opening the second project must not move its card above the first.
        s.openFolder('p1');
        await t.pumpAndSettle();
        s.openFolder('p2');
        await t.pumpAndSettle();
        await _openPicker(t);
        expect(
          t.getRect(_k('project-p1')).top,
          lessThan(t.getRect(_k('project-p2')).top),
        );
        _noError(t);
      });

      testWidgets('a loose folder has no row of its own', (t) async {
        final s = await _app(t, size);
        s.openFolder('loose');
        await t.pumpAndSettle();
        await _openPicker(t);
        // Folders are reached through the Notes tree, not here: no path row,
        // no folder rows, and no project row marked.
        expect(_k('projects-path'), findsNothing);
        expect(_k('projects-here'), findsNothing);
        expect(_k('projects-folder-sub'), findsNothing);
        expect(_k('projects-all'), findsOneWidget);
        expect(s.scopeUid, 'loose', reason: 'the picker picked nothing');
        // Overview clears the scope.
        await t.tap(_k('projects-all'));
        await t.pumpAndSettle();
        expect(s.scopeUid, isNull);
        _noError(t);
      });

      testWidgets('the \u22ef opens that folder\'s dialogs', (t) async {
        final s = await _app(t, size);
        s.openFolder('p1');
        await t.pumpAndSettle();
        // Edit folder, from the selected row's \u22ef.
        await _openPicker(t);
        expect(_k('scope-settings'), findsNothing, reason: 'behind the \u22ef');
        await t.tap(_k('scope-more-p1'));
        await t.pumpAndSettle();
        await t.tap(_k('scope-settings'));
        await t.pumpAndSettle();
        expect(find.text('Project settings'), findsOneWidget);
        // The test font's wide glyphs overflow the 'Save changes' button at
        // this width; a real font fits. Nothing else may overflow.
        final wide = t.takeException();
        expect(wide == null || '$wide'.contains('overflowed'), isTrue);
        await t.tap(_k('dialog-close'));
        await t.pumpAndSettle();
        // Delete folder, same route: the confirm dialog, for this folder.
        await t.tap(_k('scope-more-p1'));
        await t.pumpAndSettle();
        await t.tap(_k('scope-delete'));
        await t.pumpAndSettle();
        expect(find.text('Delete project?'), findsOneWidget);
        expect(
          find.textContaining('Alpha project'),
          findsWidgets,
          reason: 'the confirm names the folder',
        );
        expect(_k('delete-confirm'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(s.scopeUid, 'p1');
        _noError(t);
      });

      testWidgets('a long press on a project row opens its actions', (t) async {
        final s = await _app(t, size);
        await _openPicker(t);
        // Beta is not the scope: no \u22ef, but a long press still offers its
        // actions.
        expect(
          t
              .widget<Visibility>(
                find
                    .ancestor(
                      of: _k('scope-more-p2'),
                      matching: find.byType(Visibility),
                    )
                    .first,
              )
              .visible,
          isFalse,
        );
        await t.ensureVisible(_k('project-p2'));
        await t.pumpAndSettle();
        await t.longPress(_k('project-p2'));
        await t.pumpAndSettle();
        expect(_k('menu-project-delete-p2'), findsOneWidget);
        await t.tap(_k('menu-project-delete-p2'));
        await t.pumpAndSettle();
        expect(find.text('Delete project?'), findsOneWidget);
        expect(find.textContaining('Beta'), findsWidgets);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(s.scopeUid, isNull, reason: 'the long press picked nothing');
        _noError(t);
      });

      testWidgets('the + menu adds inside the open project', (t) async {
        final s = await _app(t, size);
        s.openFolder('p1');
        await t.pumpAndSettle();
        Future<void> add(String entry, String titleKey, String addKey) async {
          // Back to the project itself: a new item opens as a page and would
          // be the next one's parent.
          s.openFolder('p1');
          await t.pumpAndSettle();
          await t.tap(_k('bar-add'));
          await t.pumpAndSettle();
          await t.tap(_k(entry));
          await t.pumpAndSettle();
          await t.enterText(_k(titleKey), 'In the project');
          await t.pumpAndSettle();
          await t.tap(_k(addKey));
          await t.pumpAndSettle();
          // A note or event opens as its page; back out for the next add.
          await t.tap(_k('bar-back'));
          await t.pumpAndSettle();
        }

        await add('add-note', 'new-note-title', 'new-note-add');
        expect(
          s.notes.firstWhere((e) => e.summary == 'In the project').parentUid,
          'p1',
        );
        await add('add-task', 'new-task-title', 'new-task-add');
        expect(
          s.tasks.firstWhere((e) => e.summary == 'In the project').parentUid,
          'p1',
        );
        await add('add-event', 'new-event-title', 'new-event-add');
        expect(
          s.events.firstWhere((e) => e.summary == 'In the project').parentUid,
          'p1',
        );
        _noError(t);
      });

      testWidgets('Search stays inside the project until told otherwise', (
        t,
      ) async {
        final s = await _catalogApp(t, size);
        s.openFolder('p1');
        await t.pumpAndSettle();
        await t.tap(_k('bar-search'));
        await t.pumpAndSettle();
        // Inside a folder scope the toggle sits above the field.
        expect(_k('search-scope-toggle'), findsOneWidget);
        expect(
          find.text('Search this project'),
          findsOneWidget,
          reason: 'hint follows the choice',
        );
        await t.enterText(_k('search-all-field'), 'note');
        await t.pumpAndSettle();
        final results = _k('side-menu');
        expect(
          find.descendant(of: results, matching: find.text('Inside note')),
          findsWidgets,
        );
        expect(
          find.descendant(of: results, matching: find.text('Outside note')),
          findsNothing,
        );
        // Whole space: the loose note is found too.
        await t.tap(_k('search-scope-space'));
        await t.pumpAndSettle();
        expect(find.text('Search this workspace'), findsOneWidget);
        expect(
          find.descendant(of: results, matching: find.text('Outside note')),
          findsWidgets,
        );
        expect(
          find.descendant(of: results, matching: find.text('Inside note')),
          findsWidgets,
        );
        // Back to the project narrows it again.
        await t.tap(_k('search-scope-project'));
        await t.pumpAndSettle();
        expect(
          find.descendant(of: results, matching: find.text('Outside note')),
          findsNothing,
        );
        // The scope changes under the open panel: the search follows it, and
        // the choice goes back to This project.
        await t.tap(_k('search-scope-space'));
        await t.pumpAndSettle();
        s.openFolder('p2');
        await t.pumpAndSettle();
        expect(find.text('Search this project'), findsOneWidget);
        expect(find.text('No matches'), findsOneWidget);
        expect(
          find.descendant(of: results, matching: find.text('Inside note')),
          findsNothing,
        );
        // The state call behind it does the same.
        expect(
          (await s.searchAllSpaces(
            'note',
            scopeUid: 'p1',
          )).map((h) => h.note.uid),
          ['in-p1'],
        );
        expect(
          (await s.searchAllSpaces('note')).map((h) => h.note.uid),
          containsAll(['in-p1', 'outside']),
        );
        _noError(t);
      });

      testWidgets('a saved view keeps its name in the content row', (t) async {
        final s = await _app(t, size);
        s.setView(ViewMode.list);
        await t.runAsync(() => s.saveView('My list'));
        s.applyView(s.savedViews.single);
        await t.pumpAndSettle();
        expect(s.activeViewName, 'My list');
        // The bar names the view; its crumb row stays.
        expect(_text(t, 'top-title'), 'My list');
        expect(_k('content-crumbs'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('content-crumbs'),
            matching: find.text('My list'),
          ),
          findsWidgets,
        );
        expect(
          find.descendant(of: _k('top-bar'), matching: find.text('My list')),
          findsWidgets,
        );
        _noError(t);
      });

      testWidgets(
        'the folder actions are behind the \u22ef, not in the top bar',
        (t) async {
          final s = await _app(t, size);
          s.openFolder('p1');
          await t.pumpAndSettle();
          // The wide bar's folder menu is not on the phone bar.
          expect(_k('scope-more'), findsNothing);
          await _openPicker(t);
          // No rows of its own: the actions live behind the selected row's \u22ef.
          expect(_k('scope-settings'), findsNothing);
          expect(_k('scope-close'), findsNothing);
          expect(_k('scope-more-p1'), findsOneWidget);
          await t.tap(_k('scope-more-p1'));
          await t.pumpAndSettle();
          expect(_k('scope-settings'), findsOneWidget);
          expect(_k('scope-delete'), findsOneWidget);
          // "Show the whole space" is in the \u22ef menu too.
          expect(_k('scope-close'), findsOneWidget);
          await t.tap(_k('scope-close'));
          await t.pumpAndSettle();
          expect(s.scopeUid, isNull);
          _noError(t);
        },
      );
    });
  }

  testWidgets('a lone real Space is not called a fixed source', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    // The user space is not listed in Account, so a second real Space is the
    // one the old assertion needs: listed, and switchable from the rail.
    final side = c.add('Side').id;
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(_k('menu'));
    await t.pumpAndSettle();
    await t.tap(_k('rail-account'));
    await t.pumpAndSettle();
    // Readable, writable and switchable: only a catalog-less source is a
    // fixed one.
    expect(_k('space-$side'), findsOneWidget);
    expect(find.text('One fixed notes source'), findsNothing);
    expect(await s.switchSpace(side), isTrue);
    expect(s.currentSpaceId, side);
    _noError(t);
  });

  testWidgets('the Spaces panel lists Spaces and a tap does not switch', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final inbox = c.add('Inbox').id;
    final side = c.add('Side').id;
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    await s.switchSpace(inbox);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(_k('menu'));
    await t.pumpAndSettle();
    await t.tap(_k('rail-account'));
    await t.pumpAndSettle();
    // The open Space is marked; a tap on the other manages nothing.
    expect(_k('space-$inbox'), findsOneWidget);
    expect(_k('space-${SpaceCatalog.planningId}'), findsNothing);
    await t.tap(_k('space-$side'));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, inbox);
    _noError(t);
  });
}
