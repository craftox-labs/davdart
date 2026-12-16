import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

/// The one gap from the page header to the page's content, on every page
/// family: switching between the workspace pages must not move the content
/// vertically, and a project's tabs must agree with each other. The gap is
/// measured in pixels, so a page that pads itself (or that its view pads)
/// differently from the others fails here rather than drifting unnoticed.

Finder _k(String k) => find.byKey(Key(k));

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool projects = false,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  categories: [folderTag, if (projects) projectsTag],
);

List<Note> _notes() => [
  _folder('c', 'Projects', projects: true),
  _folder('a', 'Alpha', parent: 'c'),
  _folder('n', 'A loose note'),
];

/// Pumps the app on a Space holding a project with a task, a loose note and an
/// event, so every workspace page has content under its header.
Future<AppState> _app(WidgetTester t) async {
  final s = await pumpTasksApp(
    t,
    size: const Size(1700, 900),
    notes: _notes(),
    tasks: [
      mkTask('a1', parent: 'a', days: 2),
      mkTask('loose', days: 4),
    ],
    events: [mkEvent('ev', summary: 'Kickoff', days: 1, parent: 'a')],
  );
  await s.activateTab(null);
  await t.pumpAndSettle();
  return s;
}

/// The vertical distance from [from]'s bottom edge to [to]'s top edge.
double _gap(WidgetTester t, Finder from, Finder to) =>
    t.getRect(to).top - t.getRect(from).bottom;

void main() {
  setUp(() {
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    workspaceListPages = false;
    projectCalendarTab = false;
  });

  testWidgets('workspace pages start their content at the same gap', (t) async {
    final s = await _app(t);
    // The title inside the shared page header row; the same text style on
    // every page, so its bottom edge moves only with the padding under it.
    final headerTitle = _k('page-title');
    final pages = <(WorkspacePage, Finder)>[
      (WorkspacePage.overview, _k('ws-tile-projects')),
      (WorkspacePage.tasks, _k('wt-search')),
      (WorkspacePage.notes, _k('wn-search')),
      (WorkspacePage.calendar, _k('cal-search')),
      (WorkspacePage.inbox, _k('inbox-capture-card')),
    ];
    final gaps = <WorkspacePage, double>{};
    for (final (page, content) in pages) {
      s.showWorkspacePage(page);
      await t.pumpAndSettle();
      expect(headerTitle, findsOneWidget, reason: '$page has no header title');
      expect(content, findsOneWidget, reason: '$page has no content');
      gaps[page] = _gap(t, headerTitle, content);
    }
    final first = gaps[pages.first.$1]!;
    for (final MapEntry(key: page, value: gap) in gaps.entries) {
      expect(
        gap,
        closeTo(first, 1),
        reason:
            '$page starts its content ${gap}px under the header, '
            '${pages.first.$1} ${first}px',
      );
    }
  });

  testWidgets('a project\'s tabs start their content at the same gap', (
    t,
  ) async {
    final s = await _app(t);
    s.openProjectTab('a');
    await t.pumpAndSettle();
    // A project's tab already names the page, so the header row has no title:
    // the gap is measured from the row itself.
    final headerRow = _k('page-header');
    final tabs = <(ProjectTab, Finder)>[
      (ProjectTab.board, _k('board-search')),
      (ProjectTab.notes, _k('wn-search')),
      (ProjectTab.calendar, _k('cal-search')),
    ];
    final gaps = <ProjectTab, double>{};
    for (final (tab, content) in tabs) {
      s.setProjectTab('a', tab);
      await t.pumpAndSettle();
      expect(content, findsOneWidget, reason: '$tab has no content');
      gaps[tab] = _gap(t, headerRow, content);
    }
    final first = gaps[tabs.first.$1]!;
    for (final MapEntry(key: tab, value: gap) in gaps.entries) {
      expect(
        gap,
        closeTo(first, 1),
        reason:
            '$tab starts its content ${gap}px under the header, '
            '${tabs.first.$1} ${first}px',
      );
    }
  });
}
