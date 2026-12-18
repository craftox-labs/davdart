import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// Taps a tab; the tabs row scrolls in the narrow list column.
Future<void> _tapTab(WidgetTester t, String name) async {
  await t.ensureVisible(_k('inbox-tab-$name'));
  await t.pumpAndSettle();
  await t.tap(_k('inbox-tab-$name'));
}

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

/// The Inbox tile's count on Today.
String _count(WidgetTester t) =>
    t.widget<Text>(_k('home-tile-inbox-value')).data!;

List<String> _ids(AppState s) => [for (final i in s.inboxOpen) i.uid];

void main() {
  projectTests();
  testWidgets('Home card shows the capture box and the newest items', (
    t,
  ) async {
    final s = await _app(t);
    expect(_ids(s), ['i2', 'i1']);
    expect(_k('home-inbox-capture'), findsOneWidget);
    expect(_k('home-inbox-row-i1'), findsOneWidget);
    expect(_k('home-inbox-row-i2'), findsOneWidget);
    expect(_count(t), '2');
  });

  testWidgets('phone: the + button clears the last Inbox row at the end', (
    t,
  ) async {
    await _app(
      t,
      size: const Size(360, 800),
      notes: [for (var n = 0; n < 6; n++) _item('p$n', 'Item $n')],
    );
    await t.drag(_k('home-page'), const Offset(0, -3000));
    await t.pumpAndSettle();
    final fab = t.getRect(_k('bar-add'));
    final more = find.byWidgetPredicate(
      (w) => w.key.toString().startsWith("[<'wt-more-p"),
    );
    expect(more, findsWidgets);
    // The last row's trailing menu sits above the button.
    expect(t.getRect(more.last).bottom, lessThanOrEqualTo(fab.top));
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
    expect(_count(t), '3');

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

  testWidgets('Closing an item updates the Home count', (t) async {
    final s = await _app(t);
    await s.closeInboxItem('i1');
    await t.pumpAndSettle();
    expect(_ids(s), ['i2']);
    expect(_count(t), '1');
    await s.reopenInboxItem('i1');
    await t.pumpAndSettle();
    expect(_ids(s), ['i2', 'i1']);
    expect(_count(t), '2');
  });

  testWidgets(
    'The count link opens the Inbox page, its capture box and toolbar',
    (t) async {
      final s = await _app(t);
      await t.tap(_k('home-inbox-all'));
      await t.pumpAndSettle();
      expect(s.onInboxTab, isTrue);
      expect(_k('ws-page-inbox'), findsOneWidget);
      // The page takes the main area; the panel folded away.
      expect(s.sidebarCollapsed, isTrue);
      expect(t.widget<Text>(_k('page-title')).data, 'Home');
      expect(_k('inbox-item-i1'), findsOneWidget);
      expect(_k('inbox-item-i2'), findsOneWidget);
      // The page's way in is the capture box, above the shared toolbar.
      expect(_k('inbox-page-capture'), findsOneWidget);
      expect(_k('inbox-page-capture-add'), findsOneWidget);
      expect(_k('inbox-search'), findsOneWidget);
      expect(_k('inbox-filter'), findsOneWidget);
    },
  );

  testWidgets('a wide row shows the age once, in its own column', (t) async {
    // Below the split: the table layout with its own age column.
    final s = await _app(t, size: const Size(900, 900));
    s.showInbox();
    await t.pumpAndSettle();
    // Wide: the source is the row's meta and the age its due column, not both.
    expect(t.widget<Text>(_k('inbox-meta-i1')).data, 'Captured');
    expect(
      t
          .widget<Text>(
            find.descendant(
              of: _k('inbox-ago-i1'),
              matching: find.byType(Text),
            ),
          )
          .data,
      '30 min ago',
    );
  });

  testWidgets('the page capture box adds an item at the top', (t) async {
    final s = await _app(t);
    s.showInbox();
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('inbox-page-capture'),
        matching: find.byType(EditableText),
      ),
      'From the page',
    );
    await t.tap(_k('inbox-page-capture-add'));
    await t.pumpAndSettle();
    final added = s.inboxOpen.first;
    expect(added.title, 'From the page');
    expect(added.reason, InboxReason.captured);
    expect(_k('inbox-item-${added.uid}'), findsOneWidget);
    expect(
      t.getTopLeft(_k('inbox-item-${added.uid}')).dy,
      lessThan(t.getTopLeft(_k('inbox-item-i2')).dy),
    );
    // The box starts over, ready for the next one.
    expect(
      t
          .widget<EditableText>(
            find.descendant(
              of: _k('inbox-page-capture'),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      isEmpty,
    );
  });

  testWidgets('tabs count the open items of a kind and narrow the rows', (
    t,
  ) async {
    final s = await _app(t);
    s.showInbox();
    await t.pumpAndSettle();
    String label(String tab) => t
        .widgetList<Text>(
          find.descendant(
            of: _k('inbox-tab-$tab'),
            matching: find.byType(Text),
          ),
        )
        .first
        .data!;
    // The closed i3 is not counted.
    expect(label('all'), 'All 2');
    expect(label('mentions'), 'Mentions 1');
    // A kind with nothing open has no tab.
    expect(_k('inbox-tab-assignments'), findsNothing);
    expect(_k('inbox-tab-requests'), findsNothing);
    expect(label('captured'), 'Captured 1');
    await _tapTab(t, 'captured');
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsOneWidget);
    expect(_k('inbox-item-i2'), findsNothing);
    await _tapTab(t, 'mentions');
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsNothing);
    expect(_k('inbox-item-i2'), findsOneWidget);
    // The search works within the tab; counts do not follow it.
    await t.enterText(
      find.descendant(
        of: _k('inbox-search'),
        matching: find.byType(EditableText),
      ),
      'printer',
    );
    await t.pumpAndSettle();
    expect(_k('inbox-item-i2'), findsNothing);
    expect(_k('inbox-page-no-match'), findsOneWidget);
    expect(label('mentions'), 'Mentions 1');
    await _tapTab(t, 'all');
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsOneWidget);
    expect(_k('inbox-item-i2'), findsNothing);
    // The badge and Home count everything open, whatever the tab.
    expect(s.inboxCount, 2);
  });

  testWidgets('the Filter menu keeps by sender and shows closed items', (
    t,
  ) async {
    final s = await _app(t);
    s.showInbox();
    await t.pumpAndSettle();
    expect(_k('inbox-filter-badge'), findsNothing);
    await t.tap(_k('inbox-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-filter-from-claude'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsNothing);
    expect(_k('inbox-item-i2'), findsOneWidget);
    expect(_k('inbox-filter-badge'), findsOneWidget);
    await t.tap(_k('inbox-filter-from-claude'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsOneWidget);
    // Status All lists the closed item after the open ones.
    expect(_k('inbox-item-i3'), findsNothing);
    await t.tap(_k('inbox-filter-status-all'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-i3'), findsOneWidget);
    // The badge counts a status that is not the default.
    expect(_k('inbox-filter-badge'), findsOneWidget);
    // Done lists only the closed ones.
    await t.tap(_k('inbox-filter-status-done'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-i3'), findsOneWidget);
    expect(_k('inbox-item-i1'), findsNothing);
    expect(_k('inbox-item-i2'), findsNothing);
    await t.tap(_k('inbox-filter-status-open'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-i3'), findsNothing);
    expect(_k('inbox-filter-badge'), findsNothing);
    await t.tap(_k('inbox-filter-status-all'));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(_k('inbox-item-i3')).dy,
      greaterThan(t.getTopLeft(_k('inbox-item-i1')).dy),
    );
    // Counts stay the open ones.
    expect(s.inboxCount, 2);
  });

  testWidgets('the search narrows the rows, and an empty state says why', (
    t,
  ) async {
    final s = await _app(t);
    s.showInbox();
    await t.pumpAndSettle();
    final box = find.descendant(
      of: _k('inbox-search'),
      matching: find.byType(EditableText),
    );
    await t.enterText(box, 'printer');
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsOneWidget);
    expect(_k('inbox-item-i2'), findsNothing);
    await t.enterText(box, 'no such thing');
    await t.pumpAndSettle();
    expect(_k('inbox-item-i1'), findsNothing);
    expect(_k('inbox-item-i2'), findsNothing);
    expect(_k('inbox-page-no-match'), findsOneWidget);
    expect(find.text('No matches'), findsOneWidget);
  });

  testWidgets('an empty Inbox says so', (t) async {
    final s = await _app(
      t,
      notes: [
        Note(uid: 'doc', summary: 'Spec', lastModified: DateTime.now().toUtc()),
      ],
    );
    s.showInbox();
    await t.pumpAndSettle();
    expect(_k('inbox-page-empty'), findsOneWidget);
    expect(find.text('Nothing in your Inbox'), findsOneWidget);
  });

  testWidgets('rail badge shows the open count, and nothing at zero', (
    t,
  ) async {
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
    final s = await _app(
      t,
      notes: [
        Note(uid: 'doc', summary: 'Spec', lastModified: DateTime.now().toUtc()),
        _item('i3', 'Done and closed', minutesAgo: 90, closed: true),
      ],
    );
    expect(s.inboxCount, 0);
    expect(_k('rail-badge'), findsNothing);
  });

  testWidgets('a row menu: open a target, file a capture, close an item', (
    t,
  ) async {
    final s = await _app(t);
    s.showInbox();
    await t.pumpAndSettle();
    // A captured item files; a mentioned one only opens.
    await t.tap(_k('wt-more-i1'));
    await t.pumpAndSettle();
    expect(_k('inbox-menu-task'), findsOneWidget);
    expect(_k('inbox-menu-note'), findsOneWidget);
    expect(_k('inbox-menu-archive'), findsNothing); // Close is the way
    expect(_k('inbox-menu-delete'), findsOneWidget);
    expect(_k('inbox-menu-open'), findsNothing); // no target
    await t.tap(_k('inbox-menu-close'));
    await t.pumpAndSettle();
    expect(_ids(s), ['i2']);
    expect(_k('inbox-item-i1'), findsNothing);

    await t.tap(_k('wt-more-i2'));
    await t.pumpAndSettle();
    expect(_k('inbox-menu-open'), findsOneWidget);
    expect(_k('inbox-menu-task'), findsNothing);
    expect(_k('inbox-menu-note'), findsNothing);
    await t.tap(_k('inbox-menu-open'));
    await t.pumpAndSettle();
    expect(s.peekUid == 'doc' || s.mainItemUid == 'doc', isTrue);
    // The removed button's tooltip leaves with a 300 ms timer (forui).
    await t.pump(const Duration(milliseconds: 400));
  });

  testWidgets('Close and File as note close a captured item', (t) async {
    final s = await _app(
      t,
      notes: [..._notes, _item('i4', 'Idea for a note', minutesAgo: 1)],
    );
    s.showInbox();
    await t.pumpAndSettle();
    await t.tap(_k('wt-more-i1'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-menu-close'));
    await t.pumpAndSettle();
    expect(_ids(s), ['i4', 'i2']);
    await t.tap(_k('wt-more-i4'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-menu-note'));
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
    s.showInbox();
    await t.pumpAndSettle();
    await t.tap(_k('wt-more-i1'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-menu-task'));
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

  testWidgets('page keyboard: j and k move the selection in the split', (
    t,
  ) async {
    final s = await _app(t);
    s.showInbox();
    await t.pumpAndSettle();
    expect(
      [for (final e in s.nav.rowsOf(KeyNav.homeList)) e.id],
      ['inbox-i2', 'inbox-i1'],
    );
    s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
    await t.pump();
    expect(s.nav.cursorId(KeyNav.homeList), 'inbox-i2');
    await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await t.pumpAndSettle();
    expect(s.nav.cursorId(KeyNav.homeList), 'inbox-i1');
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Call the printer');
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.pumpAndSettle();
    expect(s.nav.cursorId(KeyNav.homeList), 'inbox-i2');
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Review the draft');
    // Enter selects too; it does not leave the Inbox.
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(s.onInboxTab, isTrue);
  });

  testWidgets('narrow page keyboard: Enter opens the target', (t) async {
    final s = await _app(t, size: const Size(900, 900));
    s.showInbox();
    await t.pumpAndSettle();
    expect(_k('inbox-detail'), findsNothing);
    s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
    await t.pump();
    expect(s.nav.cursorId(KeyNav.homeList), 'inbox-i2');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(s.peekUid == 'doc' || s.mainItemUid == 'doc', isTrue);
  });

  testWidgets(
    'Home keyboard: the Inbox preview has rows; the first card with rows leads',
    (t) async {
      final s = await pumpTasksApp(
        t,
        size: const Size(1700, 900),
        notes: _notes,
        tasks: [mkTask('a', days: 0)],
      );
      await s.activateTab(null);
      await t.pumpAndSettle();
      expect(s.nav.homeColumns, [
        ['overdue', 'today', 'inbox'],
        ['next', 'projects'],
      ]);
      final rows = s.nav.rowsOf(KeyNav.homeList);
      expect(rows.where((e) => e.block == 'inbox'), hasLength(2));
      s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
      await t.pump();
      expect(s.nav.cursorEntry(KeyNav.homeList)?.block, 'inbox');
    },
  );

  for (final w in [320.0, 1280.0]) {
    testWidgets('no overflow at ${w.toInt()} px (Home and the Inbox page)', (
      t,
    ) async {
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
      s.showInbox();
      await t.pumpAndSettle();
      expect(_k('ws-page-inbox'), findsOneWidget);
      expect(_k('inbox-item-long'), findsOneWidget);
      expect(t.takeException(), isNull);
      s.showHome();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }

  // The page's own geometry: the header, the capture box and the shared
  // toolbar one after the other, the content sharing one left edge.
  for (final w in [1280.0, 360.0]) {
    testWidgets('header and toolbar at ${w.toInt()} px', (t) async {
      final s = await _app(t, size: Size(w, 900));
      s.showInbox();
      await t.pumpAndSettle();
      final header = t.getRect(_k('top-bar'));
      final search = t.getRect(_k('inbox-search'));
      final filter = t.getRect(_k('inbox-filter'));
      final row = t.getRect(_k('inbox-item-i1'));
      // Under its header, the capture box comes first (wide only: the phone
      // captures through the + dialog), then the search and filter, then the
      // rows.
      if (w >= Tokens.wideBreakpoint) {
        final capture = t.getRect(_k('inbox-page-capture'));
        expect(capture.top, greaterThan(header.bottom));
        expect(search.top, greaterThan(capture.bottom));
      } else {
        expect(_k('inbox-page-capture'), findsNothing);
        expect(search.top, greaterThan(header.bottom));
      }
      expect(filter.top, greaterThanOrEqualTo(search.top));
      expect(row.top, greaterThan(search.bottom));
      // One left edge for the page's content.
      if (w < 900) {
        expect(row.left, closeTo(search.left, 1));
      }
      if (w >= Tokens.tableBreakpoint) {
        // Wide: the page names itself in the header row, and the search and
        // the menus share the toolbar's row.
        expect(t.widget<Text>(_k('page-title')).data, 'Home');
        expect(filter.top, closeTo(search.top, 1));
      } else {
        // Narrow: the toolbar stacks, the buttons under the search.
        expect(filter.top, greaterThanOrEqualTo(search.bottom));
        expect(filter.left, closeTo(search.left, 1));
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('phone + menu has a Capture entry', (t) async {
    final s = await _app(t, size: const Size(390, 800));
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
    expect(s.inboxOpen.first.title, 'From the phone');
  });

  testWidgets('phone Inbox page has a + that opens the capture dialog', (
    t,
  ) async {
    final s = await _app(t, size: const Size(390, 800));
    s.showInbox();
    await t.pumpAndSettle();
    expect(_k('inbox-capture-card'), findsNothing);
    await t.tap(_k('inbox-add'));
    await t.pumpAndSettle();
    expect(_k('capture-title'), findsOneWidget);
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
    testWidgets('the Inbox page shows the project name; it keeps every item', (
      t,
    ) async {
      final s = await _app(t, notes: _projNotes);
      expect(_ids(s), ['a1', 'b1', 'n1']);
      s.showInbox();
      await t.pumpAndSettle();
      expect(t.widget<Text>(_k('inbox-meta-a1')).data, contains('Alpha'));
      expect(
        t.widget<Text>(_k('inbox-meta-n1')).data,
        isNot(contains('Alpha')),
      );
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

    testWidgets('the row menu files an item under a project and clears it', (
      t,
    ) async {
      final s = await _app(t, notes: _projNotes);
      s.showInbox();
      await t.pumpAndSettle();
      String? projectOf(String uid) =>
          s.inboxOpen.firstWhere((i) => i.uid == uid).projectUid;
      expect(projectOf('a1'), 'p');
      // The row shows its project (wide: its own column).
      expect(_k('inbox-item-a1'), findsOneWidget);
      await t.tap(_k('wt-more-a1'));
      await t.pumpAndSettle();
      await t.tap(_k('inbox-menu-project'));
      await t.pumpAndSettle();
      await t.tap(_k('inbox-menu-project-q'));
      await t.pumpAndSettle();
      expect(projectOf('a1'), 'q');
      await t.tap(_k('wt-more-a1'));
      await t.pumpAndSettle();
      await t.tap(_k('inbox-menu-project'));
      await t.pumpAndSettle();
      await t.tap(_k('inbox-menu-project-none'));
      await t.pumpAndSettle();
      expect(projectOf('a1'), isNull);
      // The removed submenu rows leave with forui's 300 ms timer.
      await t.pump(const Duration(milliseconds: 400));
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
