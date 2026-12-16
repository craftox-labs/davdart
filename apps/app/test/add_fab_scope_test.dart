import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

// The phone's floating + follows the place: Tasks, Calendar and a project's
// Board/Calendar open their dialog at once, Notes (and a project's Notes) a
// two-row sheet, anything else the full sheet.

const _phone = Size(390, 800);

Finder _k(String k) => find.byKey(Key(k));

Future<void> _fab(WidgetTester t) async {
  await t.tap(_k('bar-add'));
  await t.pumpAndSettle();
}

void main() {
  tearDown(() => projectCalendarTab = false);

  testWidgets('Tasks page: + opens New task at once', (t) async {
    final s = await pumpTasksApp(t, size: _phone);
    s.showWorkspacePage(WorkspacePage.tasks);
    await t.pumpAndSettle();
    await _fab(t);
    expect(_k('add-task'), findsNothing);
    expect(_k('new-task-title'), findsOneWidget);
  });

  testWidgets('Calendar page: + lists New event first, then New task', (
    t,
  ) async {
    final s = await pumpTasksApp(t, size: _phone);
    s.showWorkspacePage(WorkspacePage.calendar);
    await t.pumpAndSettle();
    await _fab(t);
    expect(
      t.getTopLeft(_k('add-event')).dy,
      lessThan(t.getTopLeft(_k('add-task')).dy),
    );
    await t.tap(_k('add-event'));
    await t.pumpAndSettle();
    expect(_k('new-event-title'), findsOneWidget);
  });

  testWidgets('project Notes: two-row sheet, folder row opens New folder', (
    t,
  ) async {
    final s = await pumpHomeApp(t, size: _phone);
    s.setProjectTab(testProjectUid, ProjectTab.notes);
    await t.pumpAndSettle();
    await _fab(t);
    expect(_k('add-note'), findsOneWidget);
    expect(_k('add-folder'), findsOneWidget);
    expect(_k('add-task'), findsNothing);
    await t.tap(_k('add-folder'));
    await t.pumpAndSettle();
    expect(_k('new-folder-title'), findsOneWidget);
    expect(_k('dest-row'), findsOneWidget);
  });

  testWidgets('project tab: + follows Tasks, Calendar, Notes', (t) async {
    projectCalendarTab = true;
    final s = await pumpHomeApp(t, size: _phone);
    // Tasks: a task in this project.
    s.setProjectTab(testProjectUid, ProjectTab.tasks);
    await t.pumpAndSettle();
    await _fab(t);
    expect(_k('add-task'), findsNothing);
    await t.enterText(_k('new-task-title'), 'Scoped task');
    await t.tap(_k('new-task-add'));
    await t.pumpAndSettle();
    expect(
      s.tasks.firstWhere((k) => k.summary == 'Scoped task').parentUid,
      testProjectUid,
    );

    s.setProjectTab(testProjectUid, ProjectTab.calendar);
    await t.pumpAndSettle();
    await _fab(t);
    expect(_k('new-event-title'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(_k('new-event-title'), findsNothing);

    s.setProjectTab(testProjectUid, ProjectTab.overview);
    await t.pumpAndSettle();
    await _fab(t);
    expect(_k('add-note'), findsOneWidget);
    expect(_k('add-task'), findsOneWidget);
    expect(_k('add-folder'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    s.setProjectTab(testProjectUid, ProjectTab.notes);
    await t.pumpAndSettle();
    await _fab(t);
    expect(_k('add-folder'), findsOneWidget);
    await t.tap(_k('add-note'));
    await t.pumpAndSettle();
    expect(find.textContaining('Test project'), findsWidgets);
    await t.enterText(_k('new-note-title'), 'Scoped note');
    await t.tap(_k('new-note-add'));
    await t.pumpAndSettle();
    expect(
      s.notes.firstWhere((n) => n.summary == 'Scoped note').parentUid,
      testProjectUid,
    );
  });

  testWidgets('destination row picks the folder the note goes under', (
    t,
  ) async {
    final s = await pumpHomeApp(
      t,
      size: _phone,
      notes: [
        Note(uid: 'f1', summary: 'Docs', categories: [folderTag]),
      ],
    );
    s.setProjectTab(testProjectUid, ProjectTab.notes);
    await t.pumpAndSettle();
    await _fab(t);
    await t.tap(_k('add-note'));
    await t.pumpAndSettle();
    expect(find.text('In: Projects / Test project'), findsOneWidget);
    await t.tap(_k('dest-row'));
    await t.pumpAndSettle();
    expect(_k('move-folder-new'), findsOneWidget);
    await t.tap(_k('move-folder-f1'));
    await t.pumpAndSettle();
    expect(find.text('In: Projects / Test project / Docs'), findsOneWidget);
    await t.enterText(_k('new-note-title'), 'Inside docs');
    await t.tap(_k('new-note-add'));
    await t.pumpAndSettle();
    expect(
      s.notes.firstWhere((n) => n.summary == 'Inside docs').parentUid,
      'f1',
    );
  });

  testWidgets('destination "New folder here" makes and picks a folder', (
    t,
  ) async {
    final s = await pumpHomeApp(t, size: _phone);
    s.setProjectTab(testProjectUid, ProjectTab.notes);
    await t.pumpAndSettle();
    await _fab(t);
    await t.tap(_k('add-folder'));
    await t.pumpAndSettle();
    await t.tap(_k('dest-row'));
    await t.pumpAndSettle();
    await t.tap(_k('move-folder-new'));
    await t.pumpAndSettle();
    await t.enterText(_k('dest-folder-name'), 'Fresh');
    await t.tap(_k('dest-folder-add'));
    await t.pumpAndSettle();
    final fresh = s.notes.firstWhere((n) => n.summary == 'Fresh');
    expect(fresh.parentUid, testProjectUid);
    expect(find.text('In: Projects / Test project / Fresh'), findsOneWidget);
    await t.enterText(_k('new-folder-title'), 'Leaf');
    await t.tap(_k('new-folder-add'));
    await t.pumpAndSettle();
    expect(s.notes.firstWhere((n) => n.summary == 'Leaf').parentUid, fresh.uid);
  });

  testWidgets('project Calendar: the + prefills the picked day', (t) async {
    projectCalendarTab = true;
    final s = await pumpHomeApp(t, size: _phone);
    s.setProjectTab(testProjectUid, ProjectTab.calendar);
    await t.pumpAndSettle();
    final n = DateTime.now();
    final pick = n.day == 1
        ? n.add(const Duration(days: 1))
        : n.add(const Duration(days: -1));
    final day = DateTime.utc(pick.year, pick.month, pick.day);
    await t.tap(_k('calendar-number-${day.year}-${day.month}-${day.day}'));
    await t.pumpAndSettle();
    await _fab(t);
    await t.enterText(_k('new-event-title'), 'Picked day');
    await t.pump();
    await t.tap(_k('new-event-add'));
    await t.pumpAndSettle();
    final made = s.events.firstWhere((e) => e.summary == 'Picked day');
    expect(made.dtstart!.localDay, day);
  });

  testWidgets('a replaced calendar cannot clear its successor\'s pick', (
    t,
  ) async {
    final s = await pumpHomeApp(t, size: _phone);
    final a = Object(), b = Object();
    final d1 = DateTime.utc(2026, 12, 1), d2 = DateTime.utc(2026, 12, 2);
    s.publishOwnCalendarDay(a, d1);
    s.publishOwnCalendarDay(b, d2);
    s.releaseOwnCalendarDay(a);
    expect(s.ownCalendarDay, d2);
    s.releaseOwnCalendarDay(b);
    expect(s.ownCalendarDay, isNull);
  });
}
