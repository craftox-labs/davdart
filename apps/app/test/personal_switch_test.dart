import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

void main() {
  tearDown(() => personalSections = false);

  testWidgets('switch off: no personal rail entries, Home is My work', (
    t,
  ) async {
    final s = await pumpTasksApp(t);
    expect(_k('rail-home'), findsOneWidget);
    expect(_k('rail-inbox'), findsOneWidget);
    for (final id in ['notes', 'tasks', 'events']) {
      expect(_k('rail-$id'), findsNothing, reason: id);
    }
    expect(railEntries(s).where((d) => isUserSection(d)).map((d) => d.id), [
      'home',
      'inbox',
    ]);
    expect(sectionDefs.firstWhere((d) => d.id == 'home').label, 'My work');
  });

  testWidgets('switch off: routes to personal pages land on Home', (t) async {
    final s = await pumpTasksApp(t);
    for (final sec in [Section.notes, Section.tasks, Section.events]) {
      expect(await s.openPersonalPage(sec), isTrue);
      await t.pumpAndSettle();
      expect(s.workspacePage, isNull, reason: '$sec');
      expect(_k('home-page'), findsOneWidget, reason: '$sec');
    }
    // Inbox still opens.
    await s.openPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.inbox);
  });

  testWidgets('switch off: palette go.notes/tasks/events are disabled', (
    t,
  ) async {
    final s = await pumpTasksApp(t);
    bool on(String id) =>
        buildActions(s).firstWhere((a) => a.id == id).enabled(s);
    for (final id in ['go.notes', 'go.tasks', 'go.events']) {
      expect(on(id), isFalse, reason: id);
    }
    expect(on('go.home'), isTrue);
    expect(on('go.inbox'), isTrue);
    personalSections = true;
    expect(on('go.notes'), isTrue);
  });

  testWidgets('switch on: today’s rail comes back', (t) async {
    personalSections = true;
    await pumpTasksApp(t);
    for (final id in ['notes', 'tasks', 'events']) {
      expect(_k('rail-$id'), findsOneWidget, reason: id);
    }
  });
}
