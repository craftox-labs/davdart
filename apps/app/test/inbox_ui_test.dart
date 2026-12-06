import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _item(
  String uid,
  String title, {
  String? project,
  InboxReason reason = InboxReason.captured,
  String from = 'tm',
  String? target,
  int minutesAgo = 5,
  bool closed = false,
}) {
  final n = buildInboxNote(
    uid: uid,
    title: title,
    body: '',
    recipient: 'tm',
    from: from,
    reason: reason,
    targetUid: target,
    projectUid: project,
    now: DateTime.now().toUtc().subtract(Duration(minutes: minutesAgo)),
  );
  return closed ? n.copyWith(status: 'FINAL') : n;
}

final _notes = [
  Note(uid: 'doc', summary: 'Spec', lastModified: DateTime.now().toUtc()),
  _item('i1', 'Call the printer', minutesAgo: 30),
  _item(
    'i2',
    'Review the draft',
    reason: InboxReason.mention,
    from: 'claude',
    target: 'doc',
    minutesAgo: 10,
  ),
  _item('i3', 'Old and done', minutesAgo: 90, closed: true),
];

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1280, 900),
  List<Note>? notes,
}) async {
  final s = await pumpTasksApp(t, size: size, notes: notes ?? _notes);
  await s.activateTab(null);
  await t.pumpAndSettle();
  return s;
}

List<String> _ids(AppState s) => [for (final i in s.inboxOpen) i.uid];

void main() {
  projectTests();
  testWidgets('Home card lists open items newest first with their marks', (
    t,
  ) async {
    final s = await _app(t);
    expect(_ids(s), ['i2', 'i1']);
    expect(_k('home-inbox-item-i1'), findsOneWidget);
    expect(_k('home-inbox-item-i3'), findsNothing); // closed
    expect(
      t.getTopLeft(_k('home-inbox-item-i2')).dy,
      lessThan(t.getTopLeft(_k('home-inbox-item-i1')).dy),
    );
    expect(t.widget<Text>(_k('home-inbox-meta-i2')).data, '@claude · 10m ago');
    expect(t.widget<Text>(_k('home-inbox-meta-i1')).data, 'Captured · 30m ago');
  });

  testWidgets('the capture box adds an item on Add and on Enter', (t) async {
    final s = await _app(t);
    await t.enterText(
      find.descendant(
        of: _k('home-inbox-capture'),
        matching: find.byType(EditableText),
      ),
      'Buy stamps',
    );
    await t.tap(_k('home-inbox-capture-add'));
    await t.pumpAndSettle();
    expect(s.inboxOpen.first.title, 'Buy stamps');
    expect(s.inboxOpen.first.reason, InboxReason.captured);
    expect(s.inboxOpen.first.recipient, 'tm');
    expect(find.text('Buy stamps'), findsOneWidget);

    final box = find.descendant(
      of: _k('home-inbox-capture'),
      matching: find.byType(EditableText),
    );
    await t.enterText(box, 'Second one');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(s.inboxOpen.first.title, 'Second one');
    expect(s.inboxCount, 4);
    // Whitespace alone adds nothing.
    await t.enterText(box, '   ');
    await t.tap(_k('home-inbox-capture-add'));
    await t.pumpAndSettle();
    expect(s.inboxCount, 4);
  });

  testWidgets('Close removes the item from the open list', (t) async {
    final s = await _app(t);
    await t.tap(_k('home-inbox-close-i1'));
    await t.pumpAndSettle();
    expect(_ids(s), ['i2']);
    expect(_k('home-inbox-item-i1'), findsNothing);
    await s.reopenInboxItem('i1');
    await t.pumpAndSettle();
    expect(_ids(s), ['i2', 'i1']);
  });

  testWidgets('See all opens the Inbox page with its filters', (t) async {
    final s = await _app(t);
    await t.tap(_k('home-inbox-all'));
    await t.pumpAndSettle();
    expect(s.section, Section.inbox);
    expect(s.workspacePage, WorkspacePage.inbox);
    expect(_k('ws-page-inbox'), findsOneWidget);
    // The page takes the main area; the panel folded away.
    expect(s.sidebarCollapsed, isTrue);
    expect(_k('inbox-page-item-i1'), findsOneWidget);
    expect(_k('inbox-page-item-i2'), findsOneWidget);
    // The page's way in is the capture box, where the panel has its +.
    expect(_k('inbox-page-capture'), findsOneWidget);
    expect(_k('inbox-page-capture-add'), findsOneWidget);

    await t.tap(_k('inbox-page-filter-captured'));
    await t.pumpAndSettle();
    expect(_k('inbox-page-item-i1'), findsOneWidget);
    expect(_k('inbox-page-item-i2'), findsNothing);

    await t.tap(_k('inbox-page-filter-forMe'));
    await t.pumpAndSettle();
    expect(_k('inbox-page-item-i1'), findsNothing);
    expect(_k('inbox-page-item-i2'), findsOneWidget);

    await t.tap(_k('inbox-page-filter-all'));
    await t.pumpAndSettle();
    expect(_k('inbox-page-item-i1'), findsOneWidget);
  });

  testWidgets('the Inbox panel keeps the count and filters', (t) async {
    final s = await _app(t);
    s.setSection(Section.inbox);
    await t.pumpAndSettle();
    expect(
      t
          .widget<Text>(
            find.descendant(of: _k('inbox-count'), matching: find.byType(Text)),
          )
          .data,
      '2',
    );
    expect(_k('inbox-item-i1'), findsOneWidget);
    expect(_k('inbox-item-i2'), findsOneWidget);
    await t.tap(_k('inbox-filter-captured'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsOneWidget);
    expect(_k('inbox-item-i2'), findsNothing);
  });

  testWidgets('rail badge shows the open count', (t) async {
    await _app(t);
    expect(_k('rail-badge'), findsOneWidget);
    expect(
      t
          .widget<Text>(
            find.descendant(of: _k('rail-badge'), matching: find.byType(Text)),
          )
          .data,
      '2',
    );
  });

  testWidgets('panel: only captured items offer filing; Open and Close', (
    t,
  ) async {
    final s = await _app(t);
    s.setSection(Section.inbox);
    await t.pumpAndSettle();
    expect(_k('inbox-task-i1'), findsOneWidget);
    expect(_k('inbox-note-i1'), findsOneWidget);
    expect(_k('inbox-archive-i1'), findsOneWidget);
    expect(_k('inbox-task-i2'), findsNothing);
    expect(_k('inbox-open-i2'), findsOneWidget);
    expect(_k('inbox-open-i1'), findsNothing); // no target
    await t.tap(_k('inbox-open-i2'));
    await t.pumpAndSettle();
    expect(s.peekUid == 'doc' || s.mainItemUid == 'doc', isTrue);
    await t.tap(_k('inbox-close-i2'));
    await t.pumpAndSettle();
    expect(_ids(s), ['i1']);
  });

  testWidgets('a captured item can be edited before filing', (t) async {
    final s = await _app(t);
    await t.tap(_k('home-inbox-item-i1'));
    await t.pumpAndSettle();
    await t.enterText(_k('capture-edit-title'), 'Call the printer today');
    await t.enterText(_k('capture-edit-body'), 'Ask about the quote');
    await t.tap(_k('capture-edit-save'));
    await t.pumpAndSettle();
    final item = s.inboxOpen.firstWhere((i) => i.uid == 'i1');
    expect(item.title, 'Call the printer today');
    expect(item.body, 'Ask about the quote');
    // An assigned item is not editable here.
    expect(await s.editInboxItem('i2', 'x', ''), isFalse);
  });

  testWidgets('Archive and File as note close a captured item', (t) async {
    final s = await _app(
      t,
      notes: [..._notes, _item('i4', 'Idea for a note', minutesAgo: 1)],
    );
    s.setSection(Section.inbox);
    await t.pumpAndSettle();
    await t.tap(_k('inbox-archive-i1'));
    await t.pumpAndSettle();
    expect(_ids(s), ['i4', 'i2']);
    await t.tap(_k('inbox-note-i4'));
    await t.pumpAndSettle();
    expect(_ids(s), ['i2']);
    expect(s.notes.any((n) => n.summary == 'Idea for a note'), isTrue);
    // The removed button's tooltip leaves with a 300 ms timer (forui).
    await t.pump(const Duration(milliseconds: 400));
  });

  testWidgets('File as task opens the dialog with the title; creating closes', (
    t,
  ) async {
    final s = await _app(t);
    s.setSection(Section.inbox);
    await t.pumpAndSettle();
    await t.tap(_k('inbox-task-i1'));
    await t.pumpAndSettle();
    final titleField = find.descendant(
      of: _k('new-task-title'),
      matching: find.byType(EditableText),
    );
    expect(
      t.widget<EditableText>(titleField).controller.text,
      'Call the printer',
    );
    await t.tap(_k('new-task-add'));
    await t.pumpAndSettle();
    expect(s.tasks.any((k) => k.summary == 'Call the printer'), isTrue);
    expect(_ids(s), ['i2']);
  });

  testWidgets('panel keyboard: j moves over rows, Enter opens the target', (
    t,
  ) async {
    final s = await _app(t);
    s.setSection(Section.inbox);
    await t.pumpAndSettle();
    expect([for (final e in s.nav.rowsOf('inbox')) e.id], ['i2', 'i1']);
    s.nav.focusArea(NavArea.panel, list: 'inbox');
    await t.pump();
    expect(s.nav.cursorId('inbox'), 'i2');
    await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await t.pump();
    expect(s.nav.cursorId('inbox'), 'i1');
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.pump();
    expect(s.nav.cursorId('inbox'), 'i2');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(s.peekUid == 'doc' || s.mainItemUid == 'doc', isTrue);
  });

  testWidgets('Home keyboard: Inbox rows lead the left column', (t) async {
    final s = await pumpTasksApp(
      t,
      size: const Size(1700, 900),
      notes: _notes,
      tasks: [mkTask('a', days: 0)],
    );
    await s.activateTab(null);
    await t.pumpAndSettle();
    expect(s.nav.homeColumns, [
      ['inbox', 'assigned', 'tasks', 'recent'],
      ['calendar'],
    ]);
    final rows = s.nav.rowsOf(KeyNav.homeList);
    expect([for (final e in rows) e.block].take(2), ['inbox', 'inbox']);
    s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
    await t.pump();
    expect(s.nav.cursorId(KeyNav.homeList), 'home-inbox-i2');
    await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await t.pump();
    expect(s.nav.cursorId(KeyNav.homeList), 'home-inbox-i1');
    // j past the card flows into Tasks (Assigned is empty), still in the
    // left column.
    await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await t.pump();
    expect(s.nav.cursorEntry(KeyNav.homeList)?.block, 'tasks');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.pump();
    expect(s.nav.cursorEntry(KeyNav.homeList)?.block, 'calendar');
  });

  for (final w in [320.0, 1280.0]) {
    testWidgets('no overflow at ${w.toInt()} px (Home and panel)', (t) async {
      final s = await _app(
        t,
        size: Size(w, 800),
        notes: [
          ..._notes,
          _item(
            'long',
            'A very long captured thought that must wrap or ellipsize '
                'rather than push the row past the edge',
            minutesAgo: 2,
          ),
        ],
      );
      expect(t.takeException(), isNull);
      s.setSection(Section.inbox);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      s.showHome();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('phone + menu has a Capture entry', (t) async {
    await _app(t, size: const Size(390, 800));
    await t.tap(_k('bar-add'));
    await t.pumpAndSettle();
    expect(_k('add-capture'), findsOneWidget);
    await t.tap(_k('add-capture'));
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('capture-title'),
        matching: find.byType(EditableText),
      ),
      'From the phone',
    );
    await t.tap(_k('capture-add'));
    await t.pumpAndSettle();
    expect(find.text('From the phone'), findsWidgets);
  });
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

final _projNotes = [
  _folder('c', 'Projects', container: true),
  _folder('p', 'Alpha', parent: 'c'),
  _folder('q', 'Beta', parent: 'c'),
  _item('a1', 'In alpha', project: 'p', minutesAgo: 5),
  _item('b1', 'In beta', project: 'q', minutesAgo: 6),
  _item('n1', 'Nowhere', minutesAgo: 7),
  _item('a2', 'Alpha closed', project: 'p', closed: true),
];

void projectTests() {
  group('inbox project', () {
    testWidgets('Home shows the project name; the card keeps every item', (
      t,
    ) async {
      final s = await _app(t, notes: _projNotes);
      expect(_ids(s), ['a1', 'b1', 'n1']);
      expect(t.widget<Text>(_k('home-inbox-project-a1')).data, '· Alpha');
      expect(_k('home-inbox-project-n1'), findsNothing);
    });

    testWidgets('a project Overview has no Inbox block (the user space is '
        'the inbox)', (t) async {
      final s = await _app(t, notes: _projNotes);
      s.openProjectTab('p');
      await t.pumpAndSettle();
      expect(_k('proj-inbox'), findsNothing);
      expect(_k('proj-inbox-item-a1'), findsNothing);
      expect(find.textContaining('Inbox ('), findsNothing);
    });

    testWidgets('capturing in a scoped project files the item there', (
      t,
    ) async {
      final s = await _app(t, notes: _projNotes);
      await s.captureInbox('home one');
      expect(s.inboxOpen.first.projectUid, isNull);
      s.openFolder('p');
      await s.captureInbox('scoped one');
      expect(
        s.inboxOpen.firstWhere((i) => i.title == 'scoped one').projectUid,
        'p',
      );
      await s.captureInbox('explicit', projectUid: 'q');
      expect(
        s.inboxOpen.firstWhere((i) => i.title == 'explicit').projectUid,
        'q',
      );
    });

    testWidgets('setInboxProject files and clears; refuses a non-project', (
      t,
    ) async {
      final s = await _app(t, notes: _projNotes);
      expect(await s.setInboxProject('n1', 'q'), isTrue);
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'n1').projectUid, 'q');
      expect(await s.setInboxProject('n1', null), isTrue);
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'n1').projectUid, isNull);
      expect(await s.setInboxProject('n1', 'c'), isFalse);
      expect(await s.setInboxProject('n1', 'doc'), isFalse);
    });

    testWidgets('the Project row in the panel picks and clears', (t) async {
      final s = await _app(t, notes: _projNotes);
      s.openPanel(Section.inbox);
      await t.pumpAndSettle();
      expect(_k('property-project'), findsWidgets);
      await t.tap(_k('property-project').first);
      await t.pumpAndSettle();
      await t.tap(_k('property-option-project-q'));
      await t.pumpAndSettle();
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'a1').projectUid, 'q');
      await t.tap(_k('property-project').first);
      await t.pumpAndSettle();
      await t.tap(_k('property-option-project-clear'));
      await t.pumpAndSettle();
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'a1').projectUid, isNull);
    });

    testWidgets('Undo of a project delete files its items again', (t) async {
      final s = await _app(t, notes: _projNotes);
      await s.deleteProject('p');
      await t.pumpAndSettle();
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'a1').projectUid, isNull);
      await s.undoBoard(s.pendingUndo!);
      await t.pumpAndSettle();
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'a1').projectUid, 'p');
    });

    testWidgets('deleting a project unassigns its items, open and closed', (
      t,
    ) async {
      final s = await _app(t, notes: _projNotes);
      await s.deleteProject('p');
      await t.pumpAndSettle();
      expect(_ids(s), ['a1', 'b1', 'n1']);
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'a1').projectUid, isNull);
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'b1').projectUid, 'q');
      await s.reopenInboxItem('a2'); // closed before: still unassigned
      expect(s.inboxOpen.firstWhere((i) => i.uid == 'a2').projectUid, isNull);
    });
  });
}
