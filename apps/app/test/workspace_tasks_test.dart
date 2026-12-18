import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/card_box.dart';
import 'package:davdart_app/ui/chips.dart' show StatusDot;
import 'package:davdart_app/ui/empty_cell.dart';
import 'package:davdart_app/ui/menu_button.dart';
import 'package:davdart_app/ui/property/property_defs.dart' show statusWordOf;
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _f(String uid, String name, {String? parent, bool container = false}) =>
    Note(
      uid: uid,
      summary: name,
      parentUid: parent,
      categories: [folderTag, if (container) projectsTag],
    );

final _notes = [
  _f('c', 'Projects', container: true),
  _f('a', 'Alpha', parent: 'c'),
  _f('b', 'Beta', parent: 'c'),
  Note(
    uid: 'n1',
    summary: 'Spec note',
    parentUid: 'a',
    description: 'status: doing\npriority: high\n\nx',
  ),
  Note(uid: 'plain', summary: 'Plain', parentUid: 'a'),
];

Future<dynamic> _app(
  WidgetTester t, {
  Size size = const Size(1700, 900),
  List<Task>? tasks,
  bool byStatus = true,
}) async {
  final s = await pumpTasksApp(
    t,
    notes: _notes,
    size: size,
    tasks:
        tasks ??
        [
          mkTask('a1', summary: 'Late one', parent: 'a', days: -1, priority: 1),
          mkTask('a2', summary: 'Soon', parent: 'a', days: 2),
          mkTask('b1', summary: 'Finished', parent: 'b', status: 'COMPLETED'),
          mkTask('loose', summary: 'Loose end', days: 4),
          mkTask('b2', summary: 'Beta open', parent: 'b'),
        ],
  );
  await s.activateTab(null);
  s.showWorkspacePage(WorkspacePage.tasks);
  await t.pumpAndSettle();
  // The view opens grouped by due; these tests drive the status groups.
  if (byStatus) {
    await t.tap(_k('wt-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-group-by-status'));
    await t.pumpAndSettle();
  }
  return s;
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets('lists the tasks only (no notes), done hidden, by status', (
    t,
  ) async {
    await _app(t);
    expect(_k('ws-page-tasks'), findsOneWidget);
    expect(_k('placeholder-ws-tasks'), findsNothing);
    for (final u in ['a1', 'a2', 'loose']) {
      expect(_k('wt-row-$u'), findsOneWidget, reason: u);
    }
    // A status note and a plain note are not tasks; a done task is hidden.
    for (final u in ['n1', 'plain', 'b1']) {
      expect(_k('wt-row-$u'), findsNothing, reason: u);
    }
    expect(_k('wt-group-status-todo'), findsOneWidget);
    expect(
      find.descendant(of: _k('wt-group-status-todo'), matching: find.text('4')),
      findsOneWidget,
    );
    // Show done lists it, in a folded group.
    await t.tap(_k('wt-filter'));
    await t.pumpAndSettle();
    await t.ensureVisible(_k('wt-filter-show-done'));
    await t.tap(_k('wt-filter-show-done'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wt-group-status-done'), findsOneWidget);
    expect(_k('wt-row-b1'), findsNothing);
    expect(_k('task-check-a1'), findsOneWidget);
    expect(_k('wt-priority-a1'), findsOneWidget);
    expect(_k('wt-due-a1'), findsOneWidget);
    expect(_k('wt-project-a1'), findsOneWidget);
    expect(_k('wt-project-loose'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the Assignee column says Me for my own task, not a dash', (
    t,
  ) async {
    final s = await _app(
      t,
      tasks: [
        mkTask('mine', summary: 'Mine', days: 1),
        mkTask('theirs', summary: 'Theirs', days: 1),
        mkTask('free', summary: 'Free', days: 1),
      ],
    );
    await t.runAsync(() async {
      await s.setAssignee('mine', s.meName);
      await s.setAssignee('theirs', 'sam');
    });
    await t.pumpAndSettle();
    expect(
      t
          .widget<Text>(
            find.descendant(
              of: _k('wt-assignee-mine'),
              matching: find.byType(Text),
            ),
          )
          .data,
      'Me',
    );
    expect(
      find.descendant(
        of: _k('wt-assignee-theirs'),
        matching: find.text('@sam'),
      ),
      findsOneWidget,
    );
    expect(_k('wt-assignee-free'), findsNothing);
  });

  testWidgets('the title keeps its room: wide columns drop out before it', (
    t,
  ) async {
    for (final w in [960.0, 1040.0, 1120.0, 1200.0]) {
      await _app(t, size: Size(w, 900));
      final title = t.renderObject<RenderParagraph>(_k('wt-title-a1'));
      expect(title.didExceedMaxLines, isFalse, reason: 'width $w');
      expect(
        t.getSize(find.byKey(const Key('wt-row-a1'))).width,
        greaterThan(0),
      );
    }
  });

  testWidgets('the Filter Tags section narrows the list and clears', (t) async {
    await _app(
      t,
      tasks: [
        mkTask('a1', summary: 'Late one', parent: 'a', days: -1),
        mkTask('a2', summary: 'Soon', parent: 'a', days: 2, tags: ['home']),
        mkTask('b1', summary: 'Finished', parent: 'b', status: 'COMPLETED'),
        mkTask('loose', summary: 'Loose end', days: 4, tags: ['urgent']),
      ],
    );
    expect(_k('wt-filter-badge'), findsNothing);
    await t.tap(_k('wt-filter'));
    await t.pumpAndSettle();
    expect(_k('wt-filter-title-Tags'), findsOneWidget);
    // Only the tags the page's items carry are offered.
    expect(_k('wt-filter-tag-home'), findsOneWidget);
    expect(_k('wt-filter-tag-urgent'), findsOneWidget);
    expect(_k('wt-filter-tag-missing'), findsNothing);
    await t.ensureVisible(_k('wt-filter-tag-urgent'));
    await t.tap(_k('wt-filter-tag-urgent'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wt-row-loose'), findsOneWidget);
    expect(_k('wt-row-a1'), findsNothing);
    expect(_k('wt-row-a2'), findsNothing);
    expect(
      find.descendant(of: _k('wt-filter-badge'), matching: find.text('1')),
      findsOneWidget,
    );
    await t.tap(_k('wt-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-filter-clear'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wt-row-a1'), findsOneWidget);
    expect(_k('wt-row-a2'), findsOneWidget);
    expect(_k('wt-row-loose'), findsOneWidget);
    expect(_k('wt-filter-badge'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('search, filter and group narrow the list', (t) async {
    await _app(t);
    await t.enterText(
      find.descendant(of: _k('wt-search'), matching: find.byType(EditableText)),
      'soon',
    );
    await t.pumpAndSettle();
    expect(_k('wt-row-a2'), findsOneWidget);
    expect(_k('wt-row-a1'), findsNothing);
    await t.enterText(
      find.descendant(of: _k('wt-search'), matching: find.byType(EditableText)),
      'zzz',
    );
    await t.pumpAndSettle();
    expect(_k('wt-no-match'), findsOneWidget);
    await t.enterText(
      find.descendant(of: _k('wt-search'), matching: find.byType(EditableText)),
      '',
    );
    await t.pumpAndSettle();

    // Filter: project Beta only.
    await t.tap(_k('wt-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-filter-project-b'));
    await t.pumpAndSettle();
    expect(_k('wt-filter-badge'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(_k('wt-row-b2'), findsOneWidget);
    expect(_k('wt-row-a1'), findsNothing);

    // Group by project: one group for Beta.
    await t.tap(_k('wt-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-group-by-project'));
    await t.pumpAndSettle();
    expect(_k('wt-group-project-b'), findsOneWidget);
    expect(_k('wt-group-status-done'), findsNothing);
    expect(find.text('Group: Project'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a group collapses; a row opens the item', (t) async {
    final s = await _app(t);
    expect(_k('wt-row-a1'), findsOneWidget);
    await t.tap(_k('wt-group-status-todo-toggle'));
    await t.pumpAndSettle();
    expect(_k('wt-row-a1'), findsNothing);
    await t.tap(_k('wt-group-status-todo-toggle'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-row-a2'));
    await t.pumpAndSettle();
    expect(s.peekUid == 'a2' || s.mainTaskUid == 'a2', isTrue);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('New task opens the shared dialog', (t) async {
    await _app(t);
    expect(find.text('New task'), findsNothing);
    await t.tap(_k('ws-new-task'));
    await t.pumpAndSettle();
    expect(find.text('New task'), findsWidgets);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: rows stack under the title, no overflow', (t) async {
    await _app(t, size: const Size(390, 900));
    expect(_k('wt-row-a1'), findsOneWidget);
    final title = t.getTopLeft(_k('wt-title-a1'));
    final pill = t.getTopLeft(_k('wt-status-a1'));
    expect(pill.dy, greaterThan(title.dy));
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: kind icon and title share a centre line, the more '
      'button ends where the toolbar plus does', (t) async {
    await _app(t, size: const Size(390, 900));
    double cy(String k) => t.getCenter(_k(k)).dy;
    expect(cy('wt-kind-a1'), closeTo(cy('wt-title-a1'), 0.5));
    expect(
      t.getRect(_k('wt-more-a1')).right,
      closeTo(t.getRect(_k('ws-new-task')).right, 0.5),
    );
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a header row labels the columns, aligned with the cells', (
    t,
  ) async {
    await _app(t);
    double left(Finder f) => t.getTopLeft(f).dx;
    Finder head(String l) =>
        find.descendant(of: _k('wt-head'), matching: find.text(l));
    for (final l in ['Task', 'Status', 'Priority', 'Due', 'Project']) {
      expect(head(l), findsOneWidget, reason: l);
    }
    expect(left(head('Task')), closeTo(left(_k('wt-title-a1')), 0.5));
    expect(left(head('Status')), closeTo(left(_k('wt-status-a1')), 0.5));
    expect(left(head('Priority')), closeTo(left(_k('wt-priority-a1')), 0.5));
    expect(left(head('Due')), closeTo(left(_k('wt-due-a1')), 0.5));
    expect(left(head('Project')), closeTo(left(_k('wt-project-a1')), 0.5));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('narrow hides the header', (t) async {
    await _app(t, size: const Size(390, 900));
    expect(_k('wt-head'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a missing due, priority or project shows a muted dash', (
    t,
  ) async {
    await _app(t);
    // Every row here is unassigned (one dash). 'loose' has a due date but no
    // priority or project; 'a2' lacks only a priority.
    Finder dash(String uid) => find.descendant(
      of: _k('wt-row-$uid'),
      matching: find.byType(EmptyCell),
    );
    expect(dash('loose'), findsNWidgets(3));
    expect(dash('a2'), findsNWidgets(2));
    expect(dash('a1'), findsOneWidget);
    expect(
      find.descendant(of: dash('a2'), matching: find.text('—')),
      findsNWidgets(2),
    );
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the list sits on the page, not in one card', (t) async {
    await _app(t);
    expect(
      find.descendant(of: _k('ws-page-tasks'), matching: find.byType(CardBox)),
      findsNothing,
    );
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the fold toggle collapses all groups, then expands all', (
    t,
  ) async {
    await _app(t);
    expect(_k('wt-fold-all'), findsOneWidget);
    expect(
      find.descendant(
        of: _k('wt-head'),
        matching: find.byIcon(FLucideIcons.chevronsDownUp),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Collapse all'), findsOneWidget);
    await t.tap(_k('wt-fold-all'));
    await t.pumpAndSettle();
    for (final u in ['a1', 'a2', 'loose']) {
      expect(_k('wt-row-$u'), findsNothing, reason: u);
    }
    expect(find.byIcon(FLucideIcons.chevronsUpDown), findsOneWidget);
    expect(find.bySemanticsLabel('Expand all'), findsOneWidget);
    // A group opened by hand makes the next press collapse again.
    await t.tap(_k('wt-group-status-todo-toggle'));
    await t.pumpAndSettle();
    expect(_k('wt-row-a1'), findsOneWidget);
    expect(find.bySemanticsLabel('Collapse all'), findsOneWidget);
    await t.tap(_k('wt-fold-all'));
    await t.pumpAndSettle();
    expect(_k('wt-row-a1'), findsNothing);
    await t.tap(_k('wt-fold-all'));
    await t.pumpAndSettle();
    for (final u in ['a1', 'a2', 'loose']) {
      expect(_k('wt-row-$u'), findsOneWidget, reason: u);
    }
    // New groups follow the all state: collapse all, then group by project.
    await t.tap(_k('wt-fold-all'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-group-by-project'));
    await t.pumpAndSettle();
    expect(_k('wt-group-project-a'), findsOneWidget);
    expect(_k('wt-row-a1'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('no fold toggle when ungrouped', (t) async {
    await _app(t);
    await t.tap(_k('wt-group'));
    await t.pumpAndSettle();
    await t.tap(_k('wt-group-by-none'));
    await t.pumpAndSettle();
    expect(_k('wt-fold-all'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: the toggle moves to the toolbar', (t) async {
    await _app(t, size: const Size(390, 900));
    expect(_k('wt-head'), findsNothing);
    expect(_k('wt-fold-all'), findsOneWidget);
    await t.tap(_k('wt-fold-all'));
    await t.pumpAndSettle();
    expect(_k('wt-row-a1'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('fold-all, group chevron and kind icon share one centreline', (
    t,
  ) async {
    await _app(t);
    double cx(Finder f) => t.getCenter(f).dx;
    final fold = cx(_k('wt-fold-all'));
    final chevron = cx(
      find.descendant(
        of: _k('wt-group-status-todo'),
        matching: find.byIcon(FLucideIcons.chevronDown),
      ),
    );
    final kind = cx(_k('wt-kind-a1'));
    expect(chevron, closeTo(fold, 0.5));
    expect(kind, closeTo(fold, 0.5));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('search, Filter, Group and New task share one control height', (
    t,
  ) async {
    await _app(t);
    final h = t.getSize(_k('wt-search')).height;
    expect(t.getSize(_k('wt-filter')).height, h);
    expect(t.getSize(_k('wt-group')).height, h);
    expect(t.getSize(_k('ws-new-task')).height, h);
    final c = t.getCenter(_k('wt-search')).dy;
    expect(t.getCenter(_k('wt-filter')).dy, closeTo(c, 0.5));
    expect(t.getCenter(_k('wt-group')).dy, closeTo(c, 0.5));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('menus are the shared toolbar button', (t) async {
    await _app(t);
    expect(find.byType(ToolbarMenuButton), findsNWidgets(2));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('group label and chevron line up with the row title and icon', (
    t,
  ) async {
    await _app(t);
    double left(Finder f) => t.getTopLeft(f).dx;
    final label = find
        .descendant(
          of: _k('wt-group-status-todo'),
          matching: find.text(statusWordOf('todo')),
        )
        .first;
    final chevron = find.descendant(
      of: _k('wt-group-status-todo'),
      matching: find.byIcon(FLucideIcons.chevronDown),
    );
    expect(left(label), closeTo(left(_k('wt-title-a1')), 1));
    expect(left(chevron), closeTo(left(_k('wt-kind-a1')), 1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: group label and chevron line up with the row title and '
      'icon', (t) async {
    await _app(t, size: const Size(390, 900));
    double left(Finder f) => t.getTopLeft(f).dx;
    final label = find
        .descendant(
          of: _k('wt-group-status-todo'),
          matching: find.text(statusWordOf('todo')),
        )
        .first;
    final chevron = find.descendant(
      of: _k('wt-group-status-todo'),
      matching: find.byIcon(FLucideIcons.chevronDown),
    );
    expect(left(label), closeTo(left(_k('wt-title-a1')), 1));
    expect(left(chevron), closeTo(left(_k('wt-kind-a1')), 1));
    await t.pump(const Duration(seconds: 1));
  });
  for (final size in [const Size(390, 900), const Size(1280, 900)]) {
    testWidgets('group label to its first row is the desktop head gap, '
        '${size.width.toInt()}', (t) async {
      await _app(t, size: size);
      final head = _k('wt-group-status-todo-toggle');
      final label = find.descendant(of: head, matching: find.byType(Text));
      // Desktop: the head gap. A phone's taller touch heading keeps its label
      // at the bottom (its spare room goes above), so the rows follow at once.
      expect(
        t.getRect(_k('wt-row-a1')).top - t.getRect(label.first).bottom,
        closeTo(
          size.width < Tokens.wideBreakpoint
              ? 0
              : Tokens.light.space.sectionHeadGap,
          1.5,
        ),
      );
      await t.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('phone: a group heading sits with its own rows, the section '
      'gap above it', (t) async {
    await _app(
      t,
      size: const Size(360, 800),
      tasks: [
        mkTask('a1', summary: 'One', parent: 'a'),
        mkTask('a2', summary: 'Two', parent: 'a', status: 'IN-PROCESS'),
      ],
    );
    final space = Tokens.light.space.phone;
    final first = t.getRect(_k('wt-group-status-todo-toggle'));
    final second = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('wt-group-status-') &&
          (w.key as ValueKey<String>).value.endsWith('-toggle') &&
          w.key != const ValueKey('wt-group-status-todo-toggle'),
    );
    final head = t.getRect(second);
    final label = t.getRect(
      find.descendant(of: second, matching: find.byType(Text)).first,
    );
    // The heading box starts a section gap under the previous row; its label
    // sits at the bottom of the box, right above its own first row.
    expect(head.top - t.getRect(_k('wt-row-a1')).bottom, space.sectionGap);
    expect(t.getRect(_k('wt-row-a2')).top - label.bottom, closeTo(0, 1.5));
    expect(
      label.top - t.getRect(_k('wt-row-a1')).bottom,
      greaterThan(2 * (t.getRect(_k('wt-row-a2')).top - label.bottom) + 1),
    );
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the status dot has the same room before its label on a phone '
      'as on desktop', (t) async {
    final gaps = <double>[];
    for (final size in [const Size(1280, 900), const Size(390, 900)]) {
      await _app(t, size: size);
      final head = _k('wt-group-status-todo-toggle');
      final dot = t.getRect(
        find.descendant(of: head, matching: find.byType(StatusDot)),
      );
      final label = t.getRect(
        find.descendant(of: head, matching: find.byType(Text)).first,
      );
      final dotSize = tokensOf(t.element(head)).sizes.statusDot;
      gaps.add(label.left - (dot.center.dx + dotSize / 2));
    }
    expect(gaps.last, greaterThan(0));
    expect(gaps.last, closeTo(gaps.first, 0.5));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the Group selector never shifts its neighbours', (t) async {
    await _app(t);
    double left(Finder f) => t.getTopLeft(f).dx;
    final filterLeft = left(_k('wt-filter'));
    final groupLeft = left(_k('wt-group'));
    final groupWidth = t.getSize(_k('wt-group')).width;
    for (final by in ['project', 'due', 'none', 'status']) {
      await t.tap(_k('wt-group'));
      await t.pumpAndSettle();
      await t.tap(_k('wt-group-by-$by'));
      await t.pumpAndSettle();
      expect(t.getSize(_k('wt-group')).width, groupWidth);
      expect(left(_k('wt-filter')), closeTo(filterLeft, 0.5));
      expect(left(_k('wt-group')), closeTo(groupLeft, 0.5));
    }
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the toolbar plus is last on the row, at the controls height', (
    t,
  ) async {
    await _app(t);
    final add = _k('ws-new-task');
    final search = _k('wt-search');
    expect(t.getSize(add).height, t.getSize(search).height);
    expect(t.getCenter(add).dy, closeTo(t.getCenter(search).dy, 0.5));
    expect(t.getTopLeft(add).dx, greaterThan(t.getTopRight(_k('wt-group')).dx));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the icon column is one gap wide, titles and the head agree', (
    t,
  ) async {
    await _app(t);
    final t0 = tokensOf(t.element(_k('wt-title-a1')));
    final title = t.getTopLeft(_k('wt-title-a1'));
    final icon = t.getTopLeft(_k('wt-kind-a1'));
    expect(title.dx - icon.dx, closeTo(t0.listLeadCheck, 1));
    Finder head(String l) =>
        find.descendant(of: _k('wt-head'), matching: find.text(l));
    expect(t.getTopLeft(head('Task')).dx, closeTo(title.dx, 0.5));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('task status groups get no add button', (t) async {
    await _app(t);
    expect(_k('wt-group-add-todo'), findsNothing);
    expect(find.byTooltip('New task in Todo'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });
}
