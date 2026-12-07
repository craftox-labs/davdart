import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/state/event_rules.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/state/task_rules.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool container = false,
  int daysAgo = 0,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  lastModified: DateTime.now().toUtc().subtract(Duration(days: daysAgo)),
  categories: [folderTag, if (container) projectsTag],
);

Note _note(String uid, String? parent, {String? summary, int daysAgo = 0}) =>
    Note(
      uid: uid,
      summary: summary ?? uid,
      parentUid: parent,
      lastModified: DateTime.now().toUtc().subtract(Duration(days: daysAgo)),
      dtstamp: DateTime.now().toUtc().subtract(Duration(days: daysAgo)),
      description: 'body',
    );

final _notes = [
  _folder('c', 'Projects', container: true),
  _folder('a', 'Alpha', parent: 'c'),
  _folder('b', 'Beta', parent: 'c', daysAgo: 3),
  _note('pn', 'a', daysAgo: 4), // project note: not personal
  _note('n1', null, daysAgo: 0), // loose note
];

final _tasks = [
  mkTask('lt', days: 1), // loose, open
  mkTask('late', days: -2), // loose, overdue
  mkTask('pt', parent: 'a'), // project: not personal
  Task(
    uid: 'done',
    summary: 'done',
    status: 'COMPLETED',
    completed: DateTime.now(),
    lastModified: DateTime.now().toUtc(),
  ),
];

final _events = [
  mkEvent('e1', days: 0), // loose
  mkEvent('pe1', parent: 'a'), // project: not personal
];

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1280, 900),
  List<Note>? notes,
  List<Task>? tasks,
  List<Event>? events,
}) async {
  final s = await pumpTasksApp(
    t,
    size: size,
    notes: notes ?? _notes,
    tasks: tasks ?? _tasks,
    events: events ?? _events,
  );
  await s.activateTab(null);
  await t.pumpAndSettle();
  return s;
}

String _value(WidgetTester t, String id) =>
    t.widget<Text>(_k('home-tile-$id-value')).data!;

Set<String> _uids(AppState s, String block) => {
  for (final e in s.nav.rowsOf(KeyNav.homeList))
    if (e.block == block) e.uid ?? e.id,
};

void main() {
  testWidgets('header, tiles and the Home page itself', (t) async {
    final s = await _app(t);
    expect(_k('home-page'), findsOneWidget);
    // The shared page header row names the page, as a workspace page does.
    expect(t.widget<Text>(_k('page-title')).data, 'Home');
    // Creation lives in the panel, the palette and the phone + button.
    expect(_k('home-new-task'), findsNothing);
    expect(_k('home-new-note'), findsNothing);
    expect(_k('home-new-project'), findsNothing);
    expect(_k('home-tiles'), findsOneWidget);
    // Personal tasks only, whatever the open project scope.
    s.openFolder('a'); // opens the project's tab; Home resets the scope
    s.showHome();
    await t.pumpAndSettle();
    expect(_k('home-page'), findsOneWidget);
    expect(_value(t, 'open'), '2'); // lt, late (pt is a project task)
    expect(_value(t, 'overdue'), '1');
    expect(_value(t, 'events'), '1'); // e1 (pe1 is a project event)
    expect(_value(t, 'assigned'), '0');
    // The tiles are the personal four; no projects or done tile.
    expect(_k('home-tile-projects'), findsNothing);
    expect(_k('home-tile-done'), findsNothing);
    expect(s.isMine(_tasks.first), isTrue);
  });

  testWidgets('Home has no projects card and no About card', (t) async {
    await _app(t);
    expect(_k('home-projects'), findsNothing);
    expect(_k('home-about'), findsNothing);
    expect(_k('home-by-status'), findsNothing);
    expect(_k('home-upcoming'), findsOneWidget);
  });

  testWidgets('personal tasks: loose items only, five rows, See all', (
    t,
  ) async {
    final s = await _app(t);
    expect(_k('home-personal-tasks'), findsOneWidget);
    // Upcoming is the first tab: the late task is on Overdue, no project task.
    expect(_uids(s, 'tasks'), {'lt'});
    expect(_k('home-task-pt'), findsNothing);
    await t.tap(_k('home-tasks-tab-overdue'));
    await t.pumpAndSettle();
    expect(_uids(s, 'tasks'), {'late'});
    expect(_k('home-task-late'), findsOneWidget);
    await t.tap(_k('home-tasks-tab-completed'));
    await t.pumpAndSettle();
    expect(_uids(s, 'tasks'), {'done'});
    expect(find.text('Upcoming 1'), findsOneWidget);
    expect(find.text('Overdue 1'), findsOneWidget);
    expect(find.text('Completed 1'), findsOneWidget);
    // See all lists the whole workspace: the list matches the heading.
    s.openFolder('a');
    s.showHome();
    await t.pumpAndSettle();
    await t.ensureVisible(_k('home-tasks-all'));
    await t.tap(_k('home-tasks-all'));
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.tasks);
    expect(s.scopeUid, isNull);
  });

  testWidgets(
    'My tasks: the tabs sit in the header wide, in a row below narrow',
    (t) async {
      await _app(t, size: const Size(1900, 1000));
      final link = t.getCenter(_k('home-tasks-all')).dy;
      expect((t.getCenter(_k('home-tasks-tabs')).dy - link).abs(), lessThan(4));
      await t.pumpWidget(const SizedBox());
      await _app(t, size: const Size(600, 900));
      expect(
        t.getCenter(_k('home-tasks-tabs')).dy,
        greaterThan(t.getCenter(_k('home-tasks-all')).dy + 10),
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'an overdue personal task due word is blocked, a normal one muted',
    (t) async {
      await _app(t);
      await t.tap(_k('home-tasks-tab-overdue'));
      await t.pumpAndSettle();
      final tokens = tokensOf(t.element(_k('home-task-late')));
      final overdue = t.widget<Text>(
        find.descendant(
          of: _k('home-task-late'),
          matching: find.text('Overdue'),
        ),
      );
      expect(overdue.style!.color, tokens.statusBlocked);

      await t.tap(_k('home-tasks-tab-upcoming'));
      await t.pumpAndSettle();
      final lt = t.widgetList<Text>(
        find.descendant(of: _k('home-task-lt'), matching: find.byType(Text)),
      );
      final note = lt.firstWhere((w) => w.data != 'lt');
      expect(note.style!.color, tokens.muted);
    },
  );

  testWidgets('upcoming: loose events and dated loose tasks', (t) async {
    final s = await _app(t);
    expect(_k('home-upcoming'), findsOneWidget);
    expect(_uids(s, 'calendar'), {
      'e1',
      'lt',
    }); // no project event, no past task
    await t.tap(_k('home-tile-events-go'));
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.calendar);
    expect(s.scopeUid, isNull);
  });

  testWidgets('recently modified: loose notes and tasks only', (t) async {
    final s = await _app(t);
    expect(_k('home-recent'), findsOneWidget);
    final uids = _uids(s, 'recent');
    expect(uids, containsAll(['n1', 'lt']));
    expect(uids, isNot(contains('pn'))); // project note
    expect(uids, isNot(contains('pt'))); // project task
  });

  testWidgets('items under the Projects container or a project never leak', (
    t,
  ) async {
    final s = await _app(
      t,
      notes: [
        _folder('c', 'Projects', container: true),
        _folder('a', 'Alpha', parent: 'c'),
        _note('under', 'c'), // directly under the container
        _note('deep', 'a'), // inside the project
        _folder('loose', 'Loose'),
        _note('loose-note', 'loose'), // a plain folder is personal
      ],
      tasks: [
        mkTask('under-task', parent: 'c'),
        mkTask('deep-task', parent: 'a'),
        mkTask('loose-task', days: 1, parent: 'loose'),
      ],
      events: [
        mkEvent('under-event', parent: 'c'),
        mkEvent('deep-event', parent: 'a'),
        mkEvent('loose-event', parent: 'loose'),
      ],
    );
    final tasks = _uids(s, 'tasks');
    final calendar = _uids(s, 'calendar');
    final recent = _uids(s, 'recent');
    expect(tasks, {'loose-task'});
    expect(calendar, {'loose-task', 'loose-event'});
    expect(recent, containsAll(['loose-note', 'loose-task']));
    for (final leak in [
      'under',
      'deep',
      'under-task',
      'deep-task',
      'under-event',
      'deep-event',
    ]) {
      expect(find.byKey(Key('home-recent-$leak')), findsNothing);
    }
  });

  testWidgets('switching Space on Home keeps Home', (t) async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(
      storage,
      planningSeed: SeedNotes([Note(uid: 'n1', summary: 'Planning note')]),
    );
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    expect(_k('home-page'), findsOneWidget);
    await s.createSpace('Other');
    final other = s.currentSpaceId!;
    await s.switchSpace('planning');
    // The Spaces panel keeps a list section; Home must stay Home.
    s.setSection(Section.overview); // not supported here: resolves to Notes
    s.showHome();
    await s.switchSpace(other);
    await t.pumpAndSettle();
    // Still on the Home tab; a shared workspace shows its Overview there.
    expect(s.atHome, isTrue);
    expect(_k('ws-overview'), findsOneWidget);
  });

  testWidgets('previews stop at five rows', (t) async {
    final many = [for (var i = 0; i < 8; i++) mkTask('t$i', days: i)];
    final s = await _app(t, tasks: many);
    expect(_uids(s, 'tasks').length, 5);
    expect(_uids(s, 'calendar').length, 6); // the shared Upcoming limit
    expect(s.workspacePage, isNull); // Home is not a page
  });

  testWidgets('the Inbox is a real card with a capture box', (t) async {
    await _app(t);
    expect(_k('home-inbox'), findsOneWidget);
    expect(_k('home-inbox-capture'), findsOneWidget);
    expect(_k('placeholder-inbox'), findsNothing);
  });

  testWidgets('an empty Space hides Projects and shows empty lists', (t) async {
    final s = await _app(t, notes: [], tasks: [], events: []);
    expect(_k('home-tasks-empty'), findsOneWidget);
    expect(_k('home-upcoming-empty'), findsOneWidget);
    expect(_k('home-recent-empty'), findsOneWidget);
    expect(_value(t, 'open'), '0');
    expect(s.nav.rowsOf(KeyNav.homeList), isEmpty);
  });

  testWidgets('the Home action returns to the dashboard from an Overview', (
    t,
  ) async {
    final s = await _app(t);
    s.openProjectTab('a');
    await t.pumpAndSettle();
    expect(s.mainProjectUid, 'a');
    await t.tap(_k('rail-home'));
    await t.pumpAndSettle();
    expect(_k('home-page'), findsOneWidget);
    expect(s.activeTab, isNull);
    expect(s.scopeUid, isNull, reason: 'Home is personal');
  });

  testWidgets('Home has no view switcher and no Columns toggle', (t) async {
    await _app(t);
    expect(_k('home-tabs'), findsNothing);
    expect(_k('home-tab-overview'), findsNothing);
    expect(_k('home-tab-board'), findsNothing);
    expect(_k('home-tab-events'), findsNothing);
    expect(_k('home-tab-notes'), findsNothing);
    expect(_k('home-strip'), findsNothing);
    expect(_k('home-focus-day'), findsNothing);
    expect(_k('home-cols'), findsNothing);
    // The Overview is the page: no other Home view renders.
    expect(_k('home-page'), findsOneWidget);
    expect(_k('calendar-view'), findsNothing);
    expect(_k('home-board-tab'), findsNothing);
    expect(_k('home-notes-tab'), findsNothing);
  });

  testWidgets('Overview-only Home: wide and 360 wide, no overflow', (t) async {
    for (final size in [const Size(1280, 900), const Size(360, 800)]) {
      await _app(t, size: size);
      expect(_k('home-tabs'), findsNothing, reason: '$size');
      expect(_k('home-tiles'), findsOneWidget, reason: '$size');
      expect(_k('home-page'), findsOneWidget, reason: '$size');
      expect(t.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('phone: one column, nothing overflows', (t) async {
    await _app(t, size: const Size(360, 800));
    expect(_k('home-page'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.ensureVisible(_k('home-recent'));
    expect(t.takeException(), isNull);
  });

  testWidgets('phone: the tiles sit two by two at the same height', (t) async {
    await _app(t, size: const Size(360, 800));
    double h(String id) => t.getSize(_k('home-tile-$id')).height;
    double y(String id) => t.getTopLeft(_k('home-tile-$id')).dy;
    expect(h('open'), h('events'));
    expect(h('assigned'), h('overdue'));
    expect(y('open'), y('events'));
    expect(y('assigned'), y('overdue'));
    expect(y('assigned'), greaterThan(y('open')));
    expect(t.takeException(), isNull);
  });

  for (final (key, page) in [
    ('home-tasks-all', 'ws-page-tasks'),
    ('home-tile-events-go', 'ws-page-calendar'),
    ('home-inbox-all', 'ws-page-inbox'),
  ]) {
    testWidgets('phone: $key opens the page', (t) async {
      await _app(t, size: const Size(360, 800));
      await t.ensureVisible(_k(key));
      await t.tap(_k(key));
      await t.pumpAndSettle();
      // The page takes the main area; the phone's side menu stays shut.
      expect(_k(page), findsOneWidget);
      expect(_k('home-page'), findsNothing);
      expect(_k('side-menu'), findsNothing);
    });
  }

  testWidgets('the Open and Overdue tiles open the Tasks page', (t) async {
    final s = await _app(t);
    await t.tap(_k('home-tile-overdue-go'));
    await t.pumpAndSettle();
    expect(_k('ws-page-tasks'), findsOneWidget);
    expect(s.sidebarCollapsed, isTrue);
    expect(s.workspacePage, WorkspacePage.tasks);
    // Back Home for the other tile: the page had replaced it.
    await t.tap(_k('rail-home'));
    await t.pumpAndSettle();
    expect(_k('home-page'), findsOneWidget);
    await t.tap(_k('home-tile-open-go'));
    await t.pumpAndSettle();
    expect(_k('ws-page-tasks'), findsOneWidget);
  });

  testWidgets('the Home tab is named after the Space', (t) async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage, planningSeed: SeedNotes(const []));
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    expect(s.homeTitle, s.currentSpaceName);
    expect(s.mainPageTitle, s.currentSpaceName);
    expect(await s.renameSpace('Studio'), isNull);
    expect(s.homeTitle, 'Studio');
    // No Space name: back to the plain word.
    expect(AppState(SeedNotes(const [])).homeTitle, 'Home');
  });

  group('Assigned to me', () {
    Note assignedNote(String uid, String? parent) =>
        _note(uid, parent)..extraLines.add('X-DAVDART-ASSIGNEE:tm');

    testWidgets('explicit assignments from anywhere in the workspace', (
      t,
    ) async {
      final s = await _app(
        t,
        notes: [
          _folder('c', 'Projects', container: true),
          _folder('a', 'Alpha', parent: 'c'),
          assignedNote('an', 'a'), // in a project: still mine to do
          _note('plain-note', null),
        ],
        tasks: [
          mkTask('at', days: 1, parent: 'a')
            ..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
          mkTask('other', days: 1)..extraLines.add('X-DAVDART-ASSIGNEE:claude'),
          mkTask('plain-task', days: 1),
        ],
        events: [
          mkEvent('ae', parent: 'a')..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(_k('home-assigned'), findsOneWidget);
      expect(_k('home-assigned-empty'), findsNothing);
      expect(_uids(s, 'assigned'), {'at', 'ae', 'an'});
      // Tasks, then events, then notes.
      expect(
        [
          for (final e in s.nav.rowsOf(KeyNav.homeList))
            if (e.block == 'assigned') e.uid ?? e.id,
        ],
        ['at', 'ae', 'an'],
      );
      expect(s.assignedToMeTasks.map((k) => k.uid), ['at']);
      expect(s.assignedToMeEvents().map((o) => o.event.uid), ['ae']);
      expect(s.assignedToMeNotes.map((n) => n.uid), ['an']);
      // Unassigned items are Home's own lists' business, not this card's.
      expect(
        find.descendant(
          of: _k('home-assigned'),
          matching: find.byKey(const Key('home-assigned-task-plain-task')),
        ),
        findsNothing,
      );
    });

    testWidgets('nothing assigned: the card says so', (t) async {
      final s = await _app(t);
      expect(_k('home-assigned'), findsOneWidget);
      expect(_k('home-assigned-empty'), findsOneWidget);
      expect(_uids(s, 'assigned'), isEmpty);
      expect(s.assignedToMeTasks, isEmpty);
      expect(s.assignedToMeNotes, isEmpty);
      expect(s.assignedToMeEvents(), isEmpty);
    });

    testWidgets('five rows at most, the title carries the count', (t) async {
      final s = await _app(
        t,
        tasks: [
          for (var i = 0; i < 8; i++)
            mkTask('a$i', days: i)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(_uids(s, 'assigned').length, 5);
      expect(find.text('ASSIGNED TO ME (8)'), findsOneWidget);
    });

    testWidgets('a row opens its item', (t) async {
      final s = await _app(
        t,
        tasks: [mkTask('at', days: 1)..extraLines.add('X-DAVDART-ASSIGNEE:tm')],
      );
      await t.tap(_k('home-assigned-task-at'));
      await t.pumpAndSettle();
      expect(s.peekUid, 'at');
    });

    testWidgets('phone: the card sits with Inbox and Recent, no overflow', (
      t,
    ) async {
      final s = await _app(
        t,
        size: const Size(360, 800),
        tasks: [
          mkTask('at', days: 1, summary: 'A long assigned task title')
            ..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(_k('home-assigned'), findsOneWidget);
      expect(_uids(s, 'assigned'), {'at'});
      expect(t.takeException(), isNull);
    });

    testWidgets('day labels are the viewer-zone day, not the written fields', (
      t,
    ) async {
      LocalZone.use('America/New_York');
      addTearDown(() => LocalZone.use(null));
      final n = DateTime.now().add(const Duration(days: 20));
      final task = Task(
        uid: 'z',
        summary: 'z',
        due: ICalDate.date(n.year, n.month, n.day),
        status: 'NEEDS-ACTION',
        lastModified: DateTime.now().toUtc(),
      )..extraLines.add('X-DAVDART-ASSIGNEE:tm');
      await _app(t, tasks: [task]);
      final expected = dayLabel(taskDueDay(task)!);
      expect(
        find.descendant(
          of: _k('home-assigned-task-z'),
          matching: find.text(expected),
        ),
        findsOneWidget,
      );
    });

    testWidgets('assigned events drop cancelled and finished events', (
      t,
    ) async {
      final s = await _app(
        t,
        events: [
          mkEvent('past', days: -10)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
          mkEvent('cancelled', days: 2, status: 'CANCELLED')
            ..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
          mkEvent('future', days: 2)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(_k('home-assigned-event-future'), findsOneWidget);
      expect(_k('home-assigned-event-past'), findsNothing);
      expect(_k('home-assigned-event-cancelled'), findsNothing);
      expect(s.assignedToMeEvents().map((o) => o.event.uid), ['future']);
    });

    testWidgets('the assigned events follow the clock Home passes in', (
      t,
    ) async {
      final s = await _app(
        t,
        events: [
          mkEvent('today', days: 0)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(s.assignedToMeEvents().map((o) => o.event.uid), ['today']);
      // A later clock starts the window on a later day, so today's one goes.
      expect(
        s.assignedToMeEvents(DateTime.now().add(const Duration(days: 2))),
        isEmpty,
      );
    });

    testWidgets('a recurring assigned event shows its next start, not the '
        'series start', (t) async {
      final seriesStart = DateTime.now().subtract(const Duration(days: 100));
      final stale = dayLabel(wallDay(seriesStart));
      await _app(
        t,
        events: [
          mkEvent('rec', days: -100, rrule: 'FREQ=WEEKLY')
            ..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(_k('home-assigned-event-rec'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('home-assigned-event-rec'),
          matching: find.text(stale),
        ),
        findsNothing,
      );
    });

    testWidgets('a cancelled instance is not the next occurrence', (t) async {
      final today = wallDay(wallNow(DateTime.now()));
      String stamp(DateTime d) =>
          '${d.year}${'${d.month}'.padLeft(2, '0')}'
          '${'${d.day}'.padLeft(2, '0')}T090000';
      // A weekly series on today's weekday, so today's instance is the next
      // one; a RECURRENCE-ID override cancels just that instance.
      final s = await _app(
        t,
        events: [
          mkEvent(
            'rec',
            days: -98,
            rrule: 'FREQ=WEEKLY',
            siblingLines: [
              'BEGIN:VEVENT',
              'UID:rec',
              'RECURRENCE-ID:${stamp(today)}',
              'DTSTART:${stamp(today)}',
              'STATUS:CANCELLED',
              'END:VEVENT',
            ],
          )..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      final next = s.assignedToMeEvents().single;
      expect(next.isCancelled, isFalse);
      expect(next.start, today.add(const Duration(days: 7, hours: 9)));
      // The row shows next week, not the cancelled day.
      expect(
        find.descendant(
          of: _k('home-assigned-event-rec'),
          matching: find.text(dayLabel(today.add(const Duration(days: 7)))),
        ),
        findsOneWidget,
      );
    });

    testWidgets('mixed kinds share the five rows', (t) async {
      final s = await _app(
        t,
        tasks: [
          for (var i = 0; i < 8; i++)
            mkTask('t$i', days: i)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
        events: [
          for (var i = 0; i < 3; i++)
            mkEvent('e$i', days: i)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
        notes: [
          for (var i = 0; i < 3; i++)
            _note('n$i', null, daysAgo: i)
              ..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      final uids = _uids(s, 'assigned');
      expect(uids.length, 5);
      expect(uids.intersection({'e0', 'e1', 'e2'}), isNotEmpty);
      expect(uids.intersection({'n0', 'n1', 'n2'}), isNotEmpty);
      expect(
        uids.intersection({'t0', 't1', 't2', 't3', 't4', 't5', 't6', 't7'}),
        isNotEmpty,
      );
    });

    testWidgets('closed and cancelled assigned tasks are left out', (t) async {
      final s = await _app(
        t,
        tasks: [
          mkTask('open', days: 1)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
          mkTask('done', days: 1, status: 'COMPLETED')
            ..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
          mkTask('cancelled', days: 1, status: 'CANCELLED')
            ..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(s.assignedToMeTasks.map((k) => k.uid), ['open']);
      expect(_k('home-assigned-task-open'), findsOneWidget);
      expect(_k('home-assigned-task-done'), findsNothing);
      expect(_k('home-assigned-task-cancelled'), findsNothing);
    });

    testWidgets('Overdue and Today labels', (t) async {
      await _app(
        t,
        tasks: [
          mkTask('over', days: -2)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
          mkTask('today', days: 0)..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(
        find.descendant(
          of: _k('home-assigned-task-over'),
          matching: find.text('Overdue'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('home-assigned-task-today'),
          matching: find.text('Today'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('phone: 320 wide with a long title and Overdue label', (
      t,
    ) async {
      await _app(
        t,
        size: const Size(320, 800),
        tasks: [
          mkTask(
            'at',
            days: -2,
            summary:
                'A very long assigned task title that keeps going and going',
          )..extraLines.add('X-DAVDART-ASSIGNEE:tm'),
        ],
      );
      expect(_k('home-assigned'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('home-assigned-task-at'),
          matching: find.text('Overdue'),
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('a loose item in two cards keeps distinct nav rows', (t) async {
      final s = await _app(
        t,
        tasks: [mkTask('at', days: 1)..extraLines.add('X-DAVDART-ASSIGNEE:tm')],
      );
      final rows = [
        for (final e in s.nav.rowsOf(KeyNav.homeList))
          if (e.uid == 'at') e,
      ];
      expect(rows.length, greaterThan(1));
      expect(rows.map((r) => r.id).toSet().length, rows.length);
      s.nav.setCursor(KeyNav.homeList, rows.first.id);
      expect(s.nav.cursorId(KeyNav.homeList), rows.first.id);
    });
  });

  testWidgets('wide: lists left (7), Upcoming and Recent right (5)', (t) async {
    await _app(t);
    expect(_k('home-columns'), findsOneWidget);
    final left = t.getTopLeft(_k('home-tiles')).dx;
    final right = t.getTopLeft(_k('home-upcoming')).dx;
    expect(right, greaterThan(left));
    expect(t.getTopLeft(_k('home-recent')).dx, right);
    expect(
      t.getTopLeft(_k('home-recent')).dy,
      greaterThan(t.getTopLeft(_k('home-upcoming')).dy),
    );
    expect(t.getTopLeft(_k('home-personal-tasks')).dx, left);
    expect(t.getTopLeft(_k('home-assigned')).dx, left);
    expect(t.getTopLeft(_k('home-tiles')).dx, left);
    expect(t.takeException(), isNull);
  });

  testWidgets('Upcoming lists a day by start time and shows the time', (
    t,
  ) async {
    await _app(
      t,
      notes: const [],
      tasks: const [],
      events: [
        mkEvent('late', summary: 'Archive', days: 1, hour: 17),
        mkEvent('early', summary: 'Standup', days: 1, hour: 9),
      ],
    );
    final early = t.getTopLeft(_upcoming('early')).dy;
    final late = t.getTopLeft(_upcoming('late')).dy;
    expect(early, lessThan(late));
    expect(
      find.descendant(
        of: _upcoming('early'),
        matching: find.textContaining('09:00'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _upcoming('late'),
        matching: find.textContaining('17:00'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Upcoming has a See all that opens Events', (t) async {
    final s = await _app(t);
    await t.tap(_k('home-upcoming-all'));
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.calendar);
  });

  testWidgets('wide: l crosses from Tasks to Upcoming and h returns', (
    t,
  ) async {
    final s = await _app(t);
    s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
    await t.pump();
    String? block() => s.nav.cursorEntry(KeyNav.homeList)?.block;
    s.nav.setCursor(KeyNav.homeList, 'home-task-lt');
    await t.pump();
    expect(block(), 'tasks');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.pump();
    expect(block(), 'calendar');
    await t.sendKeyEvent(LogicalKeyboardKey.keyH);
    await t.pump();
    expect(['tasks', 'recent', 'assigned', 'inbox'], contains(block()));
  });

  testWidgets('700 px is one column, Upcoming above Recent', (t) async {
    final s = await _app(t, size: const Size(700, 900));
    expect(s.nav.homeColumns, isEmpty);
    final left = t.getTopLeft(_k('home-recent')).dx;
    expect(t.getTopLeft(_k('home-upcoming')).dx, left);
    expect(
      t.getTopLeft(_k('home-upcoming')).dy,
      lessThan(t.getTopLeft(_k('home-recent')).dy),
    );
    final blocks = [for (final e in s.nav.rowsOf(KeyNav.homeList)) e.block];
    expect(blocks.lastIndexOf('calendar'), lessThan(blocks.indexOf('recent')));
    expect(t.takeException(), isNull);
  });
}

Finder _upcoming(String uid) => find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith('home-upcoming-e-$uid-'),
);
