import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/state/note_draft.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:davdart_app/ui/surface.dart';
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

Note _n(String uid, String parent, String status) => Note(
  uid: uid,
  summary: uid,
  parentUid: parent,
  description: 'status: $status\n\nx',
);

final _notes = [
  _f('c', 'Projects', container: true),
  _f('a', 'Alpha', parent: 'c'),
  _f('b', 'Beta', parent: 'c'),
  _f('sub', 'Sub', parent: 'a'),
  _n('n1', 'sub', 'done'),
  _n('n2', 'a', 'review'),
  _n('out', 'zz', 'todo'),
];

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1280, 900),
  List<Note>? notes,
}) async {
  final s = await pumpTasksApp(
    general: false,
    t,
    size: size,
    notes: notes ?? _notes,
    tasks: [
      mkTask('t1', parent: 'a'),
      mkTask('t2', parent: 'sub'),
    ],
  );
  await s.activateTab(null);
  s.setSection(Section.notes); // the old Day | Board main view, not Home
  await t.pumpAndSettle();
  return s;
}

/// The same app with a named workspace, so the rail can name and initial it.
Future<AppState> _namedApp(WidgetTester t, String name) async {
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage()
    ..write(
      'davdart.spaces.v1',
      '[{"id":"planning","name":"My workspace"},{"id":"other","name":"$name"}]',
    )
    ..write('davdart.currentspace.v1', 'other');
  final c = SpaceCatalog(storage, planningSeed: SeedNotes(_notes));
  final s = AppState(
    filesLooseIntoGeneral: false,
    c.sourceFor(c.current!),
    prefs: storage,
    catalog: c,
  );
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  s.setSection(Section.projects);
  await t.pumpAndSettle();
  return s;
}

/// The app with two named Spaces, as the rail's avatar per Space.
Future<AppState> _twoSpaceApp(
  WidgetTester t, {
  Size size = const Size(1280, 900),
  String currentId = 'planning',
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage()
    ..write(
      'davdart.spaces.v1',
      '[{"id":"planning","name":"First"},{"id":"other","name":"Second"}]',
    )
    ..write('davdart.currentspace.v1', currentId);
  final c = SpaceCatalog(storage, planningSeed: SeedNotes(_notes));
  final s = AppState(
    filesLooseIntoGeneral: false,
    c.sourceFor(c.current!),
    prefs: storage,
    catalog: c,
  );
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return s;
}

Future<void> _end(WidgetTester t) => t.pump(const Duration(seconds: 1));

void main() {
  setUp(() {
    personalSections = true;
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    personalSections = false;
    workspaceListPages = false;
    projectCalendarTab = false;
  });
  group('rail and panel', () {
    testWidgets(
      'rail item opens the Projects panel with one line per project',
      (t) async {
        final s = await _app(t);
        // The panel already shows Projects by default; a press on its open
        // item folds it, so fold first to test the press that opens it.
        s.setSidebarCollapsed(true);
        await t.pumpAndSettle();
        await t.tap(_k('rail-projects'));
        await t.pumpAndSettle();
        expect(s.section, Section.projects);
        expect(_k('projects-view'), findsOneWidget);
        expect(_k('projects-all'), findsOneWidget);
        expect(_k('project-a'), findsOneWidget);
        expect(_k('project-b'), findsOneWidget);
        expect(_k('project-sub'), findsNothing); // not a project
        // One line per project: avatar and name; no counts, progress or chips.
        expect(_k('project-avatar-a'), findsOneWidget);
        expect(_k('project-counts-a'), findsNothing);
        expect(_k('proj-percent-a'), findsNothing);
        expect(_k('project-progress-a'), findsNothing);
        expect(_k('proj-changed-a'), findsNothing);
        expect(_k('proj-placeholder-a'), findsNothing);
        expect(find.text('Status, members'), findsNothing);
        expect(find.text('Not in a project'), findsNothing);
        await _end(t);
      },
    );

    testWidgets('the panel lists projects by title, ignoring case', (t) async {
      final s = await _app(
        t,
        notes: [
          _f('c', 'Projects', container: true),
          _f('z', 'beta', parent: 'c'),
          _f('a', 'Alpha', parent: 'c'),
        ],
      );
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      expect(
        t.getRect(_k('project-a')).top,
        lessThan(t.getRect(_k('project-z')).top),
      );
      // Opening the later card leaves the order alone.
      s.openFolder('z');
      await t.pumpAndSettle();
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      expect(
        t.getRect(_k('project-a')).top,
        lessThan(t.getRect(_k('project-z')).top),
      );
      await _end(t);
    });

    testWidgets('the rail names the active workspace and shows its initial', (
      t,
    ) async {
      await _namedApp(t, 'craftox');
      final rail = t.widget<SectionButton>(_k('rail-ws-other'));
      expect(rail.label, 'craftox');
      expect(rail.avatarName, 'craftox');
      expect(
        find.descendant(of: _k('rail-ws-other'), matching: find.text('C')),
        findsOneWidget,
      );
      await _end(t);
    });

    testWidgets('the mounted ordinary Space keeps its own avatar key', (
      t,
    ) async {
      await _twoSpaceApp(t, currentId: 'other');
      expect(_k('rail-projects'), findsNothing);
      expect(_k('rail-ws-planning'), findsOneWidget); // the user space too
      final active = t.widget<SectionButton>(_k('rail-ws-other'));
      expect(active.label, 'Second');
      expect(active.avatarName, 'Second');
      expect(
        find.descendant(of: _k('rail-ws-other'), matching: find.text('S')),
        findsOneWidget,
      );
      expect(_k('rail-account'), findsOneWidget);
      await _end(t);
    });

    testWidgets(
      'the wide rail groups the user space, workspaces, then the tools',
      (t) async {
        await _twoSpaceApp(t);
        final keys = [
          'rail-home',
          'rail-inbox',
          'rail-notes',
          'rail-tasks',
          'rail-events',
          'rail-ws-other',
          'rail-search',
        ];
        final ys = [for (final k in keys) t.getRect(_k(k)).top];
        expect(ys, [...ys]..sort());
        // The user-space items sit together; the avatars and tools are set apart.
        final step = ys[1] - ys[0];
        for (var i = 2; i < 5; i++) {
          expect(ys[i] - ys[i - 1], closeTo(step, 1));
        }
        expect(ys[5] - ys[4], greaterThan(step));
        expect(ys[6] - ys[5], greaterThan(step));
        await _end(t);
      },
    );

    testWidgets('a rail avatar switches Space and opens Projects', (t) async {
      final s = await _twoSpaceApp(t);
      s.setSection(Section.notes);
      await t.pumpAndSettle();
      await t.tap(_k('rail-ws-other'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, 'other');
      expect(s.section, Section.projects);
      expect(_k('projects-view'), findsOneWidget);
      expect(t.widget<SectionButton>(_k('rail-ws-other')).label, 'Second');
      expect(_k('rail-ws-planning'), findsOneWidget);
      await _end(t);
    });

    testWidgets('a user-space item mounts the user space before acting', (
      t,
    ) async {
      final s = await _twoSpaceApp(t, currentId: 'other');
      expect(t.widget<SectionButton>(_k('rail-notes')).active, isFalse);
      await t.tap(_k('rail-notes'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, s.catalog!.userSpaceId);
      expect(s.workspacePage, WorkspacePage.notes);
      // The press folded the docked panel; the page is the current place.
      expect(t.widget<SectionButton>(_k('rail-notes')).active, isTrue);
      await _end(t);
    });

    testWidgets('Overview clears the scope and shows the workspace page', (
      t,
    ) async {
      final s = await _app(t);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: _k('projects-all'),
          matching: find.byKey(const Key('projects-overview-label')),
        ),
        findsOneWidget,
      );
      expect(t.widget<Text>(_k('projects-overview-label')).data, 'Overview');
      s.openFolder('sub');
      await t.pumpAndSettle();
      await t.tap(_k('projects-all'));
      await t.pumpAndSettle();
      expect(s.scopeUid, isNull);
      expect(s.atHome, isTrue);
      expect(_k('ws-overview'), findsOneWidget);
      expect(_k('home-page'), findsNothing);
      expect(_k('overview-page'), findsNothing);
      await _end(t);
    });

    testWidgets('Overview is lit only while its page is shown', (t) async {
      final s = await _app(t);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      Surface overview() => t.widget<Surface>(
        find.descendant(of: _k('projects-all'), matching: find.byType(Surface)),
      );
      // At Home the workspace Overview page is not the page shown.
      expect(s.atHome, isTrue);
      expect(overview().selected, isFalse);
      await t.tap(_k('projects-all'));
      await t.pumpAndSettle();
      expect(overview().selected, isTrue);
      s.openFolder('a');
      await t.pumpAndSettle();
      expect(overview().selected, isFalse);
      await _end(t);
    });

    testWidgets('tap enters the project; All clears it', (t) async {
      final s = await _app(t);
      s.setSidebarCollapsed(true);
      await t.pumpAndSettle();
      await t.tap(_k('rail-projects'));
      await t.pumpAndSettle();
      await t.tap(_k('project-b'));
      await t.pumpAndSettle();
      expect(s.scopeUid, 'b');
      expect(s.mainProjectUid, 'b');
      // Back to the flat list, then leave the project.
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      await t.tap(_k('projects-all'));
      await t.pumpAndSettle();
      expect(s.scopeUid, isNull);
      // A folder inside a project keeps that project selected.
      s.openFolder('sub');
      await t.pumpAndSettle();
      expect(s.projectIndex.projectOf(s.scopeUid!)!.uid, 'a');
      await _end(t);
    });

    testWidgets('New project creates the container once', (t) async {
      final s = await _app(t, notes: const []);
      // No project yet: an editable Space still shows the rail item, so the
      // first project can be made.
      expect(_k('rail-projects'), findsOneWidget);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      expect(_k('projects-empty'), findsOneWidget);
      await t.tap(_k('new-project'));
      await t.pumpAndSettle();
      await t.enterText(_k('new-project-title'), 'First');
      await t.tap(_k('new-project-add'));
      await t.pumpAndSettle();
      expect(s.projectIndex.containers(), hasLength(1));
      expect(s.projectIndex.containers().single.summary, 'Projects');
      expect(s.projectIndex.containers().single.categories, [
        folderTag,
        projectsTag,
      ]);
      expect(s.projectIndex.projects().single.summary, 'First');
      expect(s.scopeUid, s.projectIndex.projects().single.uid);
      await t.tap(_k('new-project'));
      await t.pumpAndSettle();
      await t.enterText(_k('new-project-title'), 'Second');
      await t.tap(_k('new-project-add'));
      await t.pumpAndSettle();
      expect(s.projectIndex.containers(), hasLength(1));
      expect(s.projectIndex.projects(), hasLength(2));
      await _end(t);
    });

    testWidgets('a project card enters it on Overview; its tabs stay there', (
      t,
    ) async {
      final s = await _app(t);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      await t.tap(_k('project-a'));
      await t.pumpAndSettle();
      expect(s.scopeUid, 'a');
      expect(s.mainProjectUid, 'a');
      expect(_k('overview-page'), findsOneWidget);
      expect(_k('proj-by-status'), findsOneWidget);
      // The switcher changes the page, not the section (the panel stays).
      await t.tap(_k('proj-tab-notes'));
      await t.pumpAndSettle();
      expect(s.mainProjectUid, 'a');
      expect(_k('proj-notes-tab'), findsOneWidget);
      // Clearing the scope leaves the project page for Home.
      s.openFolder(null);
      await t.pumpAndSettle();
      expect(s.mainProjectUid, isNull);
      expect(s.scopeUid, isNull);
      await _end(t);
    });

    testWidgets('a declined prompt leaves scope and section alone', (t) async {
      final s = await _app(t);
      // An unsaved edit holds the peek, and the prompt keeps it.
      s.clickNote('out');
      s.startEdit('out');
      s.draftFor('out')!.titleController.text = 'Changed';
      s.leaveGuard = () async => DraftChoice.keep;
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      await t.tap(_k('project-a'));
      await t.pumpAndSettle();
      expect(s.scopeUid, isNull, reason: 'the scope waited for the prompt');
      expect(s.section, Section.projects);
      // Discarding goes through: scope and section together.
      s.leaveGuard = () async => DraftChoice.discard;
      await t.tap(_k('project-a'));
      await t.pumpAndSettle();
      expect(s.scopeUid, 'a');
      expect(s.mainProjectUid, 'a');
      await _end(t);
    });

    testWidgets('the container itself still shows when it is the scope', (
      t,
    ) async {
      final s = await _app(t);
      s.openFolder('c');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await _end(t);
    });

    testWidgets('kind-projects is hidden from tag lists', (t) async {
      final s = await _app(t);
      expect(s.tags, isNot(contains(projectsTag)));
      expect(s.tags, isNot(contains(folderTag)));
      await _end(t);
    });

    testWidgets('new tasks and events go under the scoped project', (t) async {
      final s = await _app(t);
      s.openFolder('sub');
      final tid = await t.runAsync(() => s.addTask('Scoped'));
      final eid = await t.runAsync(
        () => s.addEvent('Meet', start: DateTime(2026, 12, 1, 9)),
      );
      await t.pumpAndSettle();
      expect(s.tasks.firstWhere((k) => k.uid == tid).parentUid, 'sub');
      expect(s.events.firstWhere((e) => e.uid == eid).parentUid, 'sub');
      expect(s.projectIndex.projectOf(tid!)!.uid, 'a');
      s.openFolder(null);
      final free = await t.runAsync(() => s.addTask('Free'));
      expect(s.tasks.firstWhere((k) => k.uid == free).parentUid, isNull);
      await _end(t);
    });

    testWidgets('container scope gives new items no container parent', (
      t,
    ) async {
      final s = await _app(t);
      s.openFolder('c');
      final tid = await t.runAsync(() => s.addTask('Loose'));
      final eid = await t.runAsync(
        () => s.addEvent('Evt', start: DateTime.utc(2026, 12, 1, 9)),
      );
      await t.runAsync(() => s.addNote('Nt', parentUid: 'c'));
      expect(s.tasks.firstWhere((k) => k.uid == tid).parentUid, isNull);
      expect(s.events.firstWhere((e) => e.uid == eid).parentUid, isNull);
      expect(s.notes.firstWhere((n) => n.summary == 'Nt').parentUid, isNull);
      await _end(t);
    });

    testWidgets('concurrent addProject creates one container', (t) async {
      final s = await _app(t, notes: [_f('x', 'Other')]);
      final r = await t.runAsync(
        () => Future.wait([s.addProject('P1'), s.addProject('P2')]),
      );
      expect(r!.every((u) => u != null), isTrue);
      expect(s.projectIndex.containers(), hasLength(1));
      expect(s.projectIndex.projects(), hasLength(2));
      await _end(t);
    });
  });

  group('phone', () {
    testWidgets('the strip lists an avatar per workspace', (t) async {
      final s = await _twoSpaceApp(t, size: const Size(390, 800));
      await t.tap(_k('menu'));
      await t.pumpAndSettle();
      expect(_k('rail-ws-other'), findsOneWidget);
      await t.tap(_k('rail-ws-other'));
      await t.pumpAndSettle();
      expect(_k('side-menu'), findsOneWidget);
      expect(s.currentSpaceId, 'other');
      expect(s.section, Section.projects);
      await _end(t);
    });

    testWidgets('side menu has a Projects section listing projects', (t) async {
      final s = await _app(t, size: const Size(390, 800));
      await t.tap(_k('menu'));
      await t.pumpAndSettle();
      await t.tap(_k('rail-projects'));
      await t.pumpAndSettle();
      expect(s.section, Section.projects);
      expect(_k('project-a'), findsOneWidget);
      await t.tap(_k('project-a'));
      await t.pumpAndSettle();
      expect(s.scopeUid, 'a');
      await _end(t);
    });
  });
}
