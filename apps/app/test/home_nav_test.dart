import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/ui/shell_frame.dart' show SectionButton;
import 'package:davdart_app/ui/workspace_overview.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

void main() {
  testWidgets('a peek closes when Home or a workspace page opens', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [Note(uid: 'n1', summary: 'Note one')],
      tasks: [mkTask('t1', summary: 'Job')],
    );
    await s.openNote('n1', mode: OpenMode.peek);
    expect(s.peekUid, 'n1');
    s.showWorkspacePage(WorkspacePage.tasks);
    expect(s.peekUid, isNull);
    await s.openTask('t1', mode: OpenMode.peek);
    expect(s.peekUid, 't1');
    s.showInbox();
    expect(s.peekUid, isNull);
    await s.openTask('t1', mode: OpenMode.peek);
    await s.goHome();
    expect(s.peekUid, isNull);
    // An item being edited keeps its peek: its draft is not dropped silently.
    await s.openNote('n1', mode: OpenMode.peek);
    s.startEdit('n1');
    s.draft!.titleController.text = 'Changed';
    s.showWorkspacePage(WorkspacePage.overview);
    expect(s.peekUid, 'n1');
  });

  testWidgets('Inbox routes land on Home, on its Inbox tab', (t) async {
    final s = await pumpTasksApp(t);
    expect(sectionDefs.any((d) => d.id == 'inbox'), isFalse);
    expect(_k('rail-inbox'), findsNothing);
    expect(s.onInboxTab, isFalse);
    s.showInbox();
    await t.pumpAndSettle();
    expect(s.onInboxTab, isTrue);
    expect(
      s.workspacePage == null || s.workspacePage == WorkspacePage.myWork,
      isTrue,
    );
    expect(_k('ws-page-inbox'), findsOneWidget);
    expect(_k('mywork-tabs'), findsOneWidget);
    // Another tab leaves the Inbox; Home itself keeps the tab it was on.
    s.setMyWorkTab(MyWorkTab.today);
    await t.pumpAndSettle();
    expect(s.onInboxTab, isFalse);
    expect(_k('ws-page-inbox'), findsNothing);
    s.showInbox();
    await t.pumpAndSettle();
    expect(s.onInboxTab, isTrue);
  });

  testWidgets('the unread count shows on Home, not on an Inbox entry', (
    t,
  ) async {
    final s = await pumpTasksApp(t);
    s.session.inboxNotes['i1'] = buildInboxNote(
      uid: 'i1',
      title: 'Look',
      body: '',
      recipient: 'tm',
      from: 'cod',
      reason: InboxReason.mention,
      now: DateTime.now().toUtc(),
    );
    s.notifyListeners();
    await t.pumpAndSettle();
    expect(s.inboxCount, 1);
    expect(t.widget<SectionButton>(_k('rail-home')).badge, 1);
  });

  testWidgets('the workspace switcher offers Overview, Tasks and Calendar', (
    t,
  ) async {
    final s = await pumpTasksApp(t);
    s.showWorkspacePage(WorkspacePage.overview);
    await t.pumpAndSettle();
    expect(_k('ws-tab-overview'), findsOneWidget);
    expect(_k('ws-tab-tasks'), findsOneWidget);
    expect(_k('ws-tab-calendar'), findsOneWidget);
    expect(_k('ws-tab-notes'), findsNothing);
    expect(WorkspacePageSwitcher.pagesOf(s), [
      WorkspacePage.overview,
      WorkspacePage.tasks,
      WorkspacePage.calendar,
    ]);
  });

  testWidgets('Back to a Home place does not remember Home as a page', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      size: const Size(390, 800),
      notes: [Note(uid: 'n1', summary: 'Item one')],
    );
    s.showInbox();
    await t.pumpAndSettle();
    await s.openNote('n1');
    await t.pumpAndSettle();
    expect(s.navBack(), isTrue);
    await t.pumpAndSettle();
    expect(s.onInboxTab, isTrue);
    expect(s.session.workspacePage, isNot(WorkspacePage.myWork));
  });
}
