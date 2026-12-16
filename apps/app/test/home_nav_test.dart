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
  tearDown(() {
    workspaceTasksPage = true;
    personalSections = false;
  });

  testWidgets('Inbox routes land on Home, on its Inbox tab', (t) async {
    final s = await pumpTasksApp(t);
    expect(sectionDefs.any((d) => d.id == 'inbox'), isFalse);
    expect(_k('rail-inbox'), findsNothing);
    expect(s.onInboxTab, isFalse);
    await s.openPersonalPage(Section.inbox);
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

  testWidgets('the workspace switcher offers only the pages that are on', (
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
    workspaceTasksPage = false;
    expect(WorkspacePageSwitcher.pagesOf(s), [
      WorkspacePage.overview,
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
