import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/inbox_view.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/ui/card_box.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// Taps a tab, scrolling it into view first (the row can scroll on a phone).
Future<void> _tapTab(WidgetTester t, String name) async {
  await t.ensureVisible(_k('inbox-tab-$name'));
  await t.pumpAndSettle();
  await t.tap(_k('inbox-tab-$name'));
}

Note _item(
  String uid,
  String title, {
  String body = '',
  InboxReason reason = InboxReason.mention,
  String from = 'claude',
  String? target,
  int minutesAgo = 5,
}) => buildInboxNote(
  uid: uid,
  title: title,
  body: body,
  recipient: 'tm',
  from: from,
  reason: reason,
  targetUid: target,
  now: DateTime.now().toUtc().subtract(Duration(minutes: minutesAgo)),
);

/// Four items in the open Space: a task, a note and an event target, and a
/// request with no target (newest first: r, e, n, k).
List<Note> _notes() => [
  Note(
    uid: 'doc',
    summary: 'Spec',
    description: 'The spec text',
    lastModified: DateTime.now().toUtc(),
  ),
  _item('k', 'Look at the task', target: 'tk', minutesAgo: 40),
  _item('n', 'Look at the note', target: 'doc', minutesAgo: 30),
  _item('e', 'Look at the event', target: 'ev', minutesAgo: 20),
  _item(
    'r',
    '@crx do the thing',
    body: 'Please do it',
    reason: InboxReason.notify,
    from: 'tm',
    minutesAgo: 10,
  ),
];

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1280, 900),
}) async {
  final s = await pumpTasksApp(
    t,
    size: size,
    notes: _notes(),
    tasks: [mkTask('tk', summary: 'Ship it', description: 'Do the thing')],
    events: [
      mkEvent('ev', summary: 'Standup', days: 0, hour: 9, location: 'Room 4'),
    ],
  );
  s.showPersonalPage(Section.inbox);
  await t.pumpAndSettle();
  return s;
}

Future<void> _select(WidgetTester t, String uid) async {
  await t.tap(_k('inbox-item-$uid'));
  await t.pumpAndSettle();
}

Future<void> _reply(WidgetTester t, String text) async {
  await t.enterText(_k('comment-field'), text);
  await t.tap(_k('comment-send'));
  await t.pumpAndSettle();
}

void main() {
  setUp(() {
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    workspaceListPages = false;
    projectCalendarTab = false;
  });

  testWidgets('card insets: comment content and body text share one left x; '
      'a headerless card pads top and bottom alike', (t) async {
    await _app(t);
    await _select(t, 'k');
    await _reply(t, 'a note');
    final body = t.getTopLeft(find.text('Do the thing')).dx;
    final mark = find.byWidgetPredicate(
      (w) => w.key is Key && '${w.key}'.contains('comment-mark-'),
    );
    final text = t.getTopLeft(find.text('a note')).dx;
    expect(t.getTopLeft(mark.first).dx, closeTo(body, 0.5));
    expect(text, closeTo(body, 0.5));
    // Body card: no more space under the last line than the card's inset.
    await _select(t, 'r');
    final head = t.getRect(_k('inbox-detail'));
    // The tallest thing in the title row is its action button.
    final first = t.getRect(_k('inbox-detail-delete'));
    final last = t.getRect(find.text('Please do it'));
    expect(first.top - head.top, closeTo(head.bottom - last.bottom, 3));
  });

  testWidgets('wide: selecting an item shows it and its target on the right', (
    t,
  ) async {
    final s = await _app(t);
    expect(_k('inbox-detail-empty'), findsOneWidget);
    await _select(t, 'k');
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the task');
    expect(
      t.widget<Text>(_k('inbox-detail-meta')).data,
      '@claude · 40 min ago',
    );
    expect(t.widget<Text>(_k('inbox-target-title')).data, 'Ship it');
    expect(_k('inbox-target-body'), findsOneWidget);
    expect(find.text('Do the thing'), findsOneWidget);
    expect(_k('inbox-target-status'), findsOneWidget);
    // Selecting did not navigate.
    expect(s.onInboxTab, isTrue);
    await _select(t, 'e');
    expect(t.widget<Text>(_k('inbox-target-title')).data, 'Standup');
    expect(t.widget<Text>(_k('inbox-target-facts')).data, contains('Room 4'));
    expect(_k('inbox-target-status'), findsNothing);
    await _select(t, 'n');
    expect(t.widget<Text>(_k('inbox-target-title')).data, 'Spec');
    expect(find.text('The spec text'), findsOneWidget);
  });

  testWidgets('split layout: list in a card, narrow left, capture inside', (
    t,
  ) async {
    await _app(t);
    final search = t.getRect(_k('inbox-search'));
    final capture = t.getRect(_k('inbox-page-capture'));
    final list = t.getRect(_k('inbox-split-list'));
    final detail = t.getRect(_k('inbox-split-detail'));
    // The search leads; the capture box heads the left column above the rows.
    final tabs = t.getRect(_k('inbox-tabs'));
    final empty = t.getRect(_k('inbox-detail-empty'));
    // Left column, top to bottom: the capture card, then the list card with
    // the search and Filter row, the tabs and the rows.
    expect(capture.left, greaterThanOrEqualTo(list.left));
    expect(capture.right, lessThanOrEqualTo(list.right));
    expect(search.top, greaterThan(capture.bottom));
    expect(search.left, greaterThanOrEqualTo(list.left));
    expect(t.getRect(_k('inbox-filter')).top, closeTo(search.top, 1));
    expect(tabs.top, greaterThan(search.bottom));
    expect(t.getRect(_k('inbox-item-k')).top, greaterThan(tabs.bottom));
    // The right pane starts at the top of the page, level with the capture.
    expect(detail.top, closeTo(t.getRect(_k('inbox-capture-card')).top, 1));
    expect(empty.top, greaterThanOrEqualTo(detail.top));
    // Shared split (Tokens.splitSideSpan/splitMainSpan): list 4 of 12, item pane
    // 8, so the pane is wider than twice the list.
    expect(detail.width, greaterThan(list.width * 2));
    // With nothing selected the right pane is a card too.
    expect(_k('inbox-detail-empty'), findsOneWidget);
    expect(
      find.ancestor(
        of: _k('inbox-detail-empty'),
        matching: find.byType(CardBox),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: _k('inbox-item-k'), matching: find.byType(CardBox)),
      findsOneWidget,
    );
  });

  testWidgets(
    'only the kinds with open items get a tab; all fit in the list column',
    (t) async {
      await _app(t);
      // The fixture holds mentions and a request: no Assigned or Captured.
      expect(_k('inbox-tab-all'), findsOneWidget);
      expect(_k('inbox-tab-mentions'), findsOneWidget);
      expect(_k('inbox-tab-requests'), findsOneWidget);
      expect(_k('inbox-tab-assignments'), findsNothing);
      expect(_k('inbox-tab-captured'), findsNothing);
      // Text tabs with their counts, content-sized, inside the list column.
      expect(find.text('Mentions 3'), findsOneWidget);
      expect(find.text('Requests 1'), findsOneWidget);
      final list = t.getRect(_k('inbox-split-list'));
      for (final n in ['all', 'mentions', 'requests']) {
        final r = t.getRect(_k('inbox-tab-$n'));
        expect(r.left, greaterThanOrEqualTo(list.left), reason: n);
        expect(r.right, lessThanOrEqualTo(list.right), reason: n);
      }
      expect(
        t.getRect(_k('inbox-tab-all')).width,
        lessThan(t.getRect(_k('inbox-tab-mentions')).width),
      );
      // Never a sideways scroll in the tabs.
      expect(
        find.descendant(
          of: _k('inbox-split-list'),
          matching: find.byWidgetPredicate(
            (w) =>
                w is SingleChildScrollView &&
                w.scrollDirection == Axis.horizontal,
          ),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'a kind that empties loses its tab and the selection falls back',
    (t) async {
      final s = await _app(t);
      await _tapTab(t, 'requests');
      await t.pumpAndSettle();
      expect(_k('inbox-item-r'), findsOneWidget);
      expect(_k('inbox-item-e'), findsNothing);
      await s.closeInboxItem('r');
      await t.pumpAndSettle();
      expect(_k('inbox-tab-requests'), findsNothing);
      // Back on All, which lists what is left.
      expect(_k('inbox-item-e'), findsOneWidget);
    },
  );

  testWidgets('too narrow for the labels, the kinds become icons with counts', (
    t,
  ) async {
    await _app(t, size: const Size(320, 800));
    expect(find.text('All 4'), findsOneWidget);
    expect(find.text('Mentions 3'), findsNothing);
    final mentions = _k('inbox-tab-mentions');
    expect(
      find.descendant(of: mentions, matching: find.text('3')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mentions, matching: find.byType(Icon)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _k('inbox-tab-requests'), matching: find.text('1')),
      findsOneWidget,
    );
    // Still a working tab.
    await t.tap(_k('inbox-tab-requests'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-r'), findsOneWidget);
    expect(_k('inbox-item-e'), findsNothing);
  });

  testWidgets('a request without a target shows its text and its actions', (
    t,
  ) async {
    final s = await _app(t);
    await _select(t, 'r');
    expect(find.text('Please do it'), findsOneWidget);
    expect(_k('inbox-target-title'), findsNothing);
    expect(_k('inbox-detail-open'), findsNothing);
    expect(_k('inbox-detail-close'), findsOneWidget);
    // A captured thought also files as a task or note, or is edited.
    await s.captureInbox('Buy stamps');
    await t.pumpAndSettle();
    final cap = s.inboxOpen.firstWhere((i) => i.title == 'Buy stamps');
    await _select(t, cap.uid);
    expect(_k('inbox-detail-edit'), findsOneWidget);
    expect(_k('inbox-detail-task'), findsOneWidget);
    expect(_k('inbox-detail-note'), findsOneWidget);
  });

  testWidgets('task target: reply and change status without leaving', (
    t,
  ) async {
    final s = await _app(t);
    await _select(t, 'k');
    await _reply(t, 'on it @cod');
    expect(s.commentsFor('tk').map((c) => c.body), ['on it @cod']);
    expect(find.text('on it @cod'), findsOneWidget);
    await t.tap(_k('inbox-target-status'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-target-status-doing'));
    await t.pumpAndSettle();
    expect(s.taskById('tk')!.boardStatus, 'doing');
    expect(
      find.descendant(
        of: _k('inbox-target-status'),
        matching: find.text('Doing'),
      ),
      findsOneWidget,
    );
    expect(s.onInboxTab, isTrue);
  });

  testWidgets('note and event targets take a reply without leaving', (t) async {
    final s = await _app(t);
    await _select(t, 'n');
    await _reply(t, 'note reply');
    expect(s.commentsFor('doc').map((c) => c.body), ['note reply']);
    await _select(t, 'e');
    await _reply(t, 'event reply');
    expect(s.commentsFor('ev').map((c) => c.body), ['event reply']);
    expect(find.text('event reply'), findsOneWidget);
    expect(s.onInboxTab, isTrue);
  });

  testWidgets('Close then Reopen from the pane; Open in place navigates', (
    t,
  ) async {
    final s = await _app(t);
    await _select(t, 'n');
    await t.tap(_k('inbox-detail-close'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1)); // tooltip hide timer
    expect([for (final i in s.inboxOpen) i.uid], isNot(contains('n')));
    expect(_k('inbox-item-n'), findsNothing);
    // Still shown on the right, as closed, with Reopen.
    expect(t.widget<Text>(_k('inbox-detail-meta')).data, contains('Closed'));
    await t.tap(_k('inbox-detail-reopen'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1)); // tooltip hide timer
    expect([for (final i in s.inboxOpen) i.uid], contains('n'));
    await t.tap(_k('inbox-detail-open'));
    await t.pumpAndSettle();
    expect(s.peekUid, 'doc');
  });

  testWidgets('Open in place goes to the view of the kind, with a peek', (
    t,
  ) async {
    // Wide enough for the split to survive the peek.
    final s = await _app(t, size: const Size(1900, 900));
    await _select(t, 'k');
    await t.tap(_k('inbox-detail-open'));
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.tasks);
    expect(s.peekUid, 'tk');
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    await _select(t, 'n');
    await t.tap(_k('inbox-detail-open'));
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.notes);
    expect(s.peekUid, 'doc');
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    await _select(t, 'e');
    await t.tap(_k('inbox-detail-open'));
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.calendar);
    expect(s.peekUid, 'ev');
  });

  testWidgets('Open in place goes into the item\'s project', (t) async {
    final s = await pumpTasksApp(
      t,
      size: const Size(1900, 900),
      notes: [
        Note(
          uid: 'c',
          summary: 'Projects',
          categories: [folderTag, projectsTag],
        ),
        Note(
          uid: 'p',
          summary: 'Alpha',
          parentUid: 'c',
          categories: [folderTag],
        ),
        Note(uid: 'pn', summary: 'Plan', parentUid: 'p'),
        Note(
          uid: 'pb',
          summary: 'Release',
          parentUid: 'p',
          description: 'status: doing\n\nx',
          categories: [cardTag],
        ),
        _item('ib', 'Board note in project', target: 'pb'),
        _item('ik', 'Task in project', target: 'pk'),
        _item('in', 'Note in project', target: 'pn'),
        _item('ie', 'Event in project', target: 'pe'),
      ],
      tasks: [mkTask('pk', parent: 'p')],
      events: [mkEvent('pe', summary: 'Meet', days: 1, parent: 'p')],
    );
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    for (final (inbox, uid, tab) in [
      ('ik', 'pk', ProjectTab.tasks),
      ('in', 'pn', ProjectTab.notes),
      // A note with a board status is a Board card, not just a note.
      ('ib', 'pb', ProjectTab.board),
      ('ie', 'pe', ProjectTab.calendar),
    ]) {
      await _select(t, inbox);
      await t.tap(_k('inbox-detail-open'));
      await t.pumpAndSettle();
      expect(s.mainProjectUid, 'p', reason: uid);
      expect(s.mainProjectTab, tab, reason: uid);
      expect(s.peekUid, uid);
      s.showPersonalPage(Section.inbox);
      await t.pumpAndSettle();
    }
  });

  testWidgets('a loose note with a board status is not opened in Notes', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      size: const Size(1900, 900),
      notes: [
        Note(
          uid: 'lb',
          summary: 'Loose card',
          description: 'status: todo\n\nx',
          categories: [cardTag],
        ),
        _item('il', 'Loose card', target: 'lb'),
      ],
    );
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    await _select(t, 'il');
    await t.tap(_k('inbox-detail-open'));
    await t.pumpAndSettle();
    expect(s.workspacePage, WorkspacePage.overview);
    expect(s.peekUid, 'lb');
  });

  testWidgets('the actions sit at the top right of the item card', (t) async {
    await _app(t);
    await _select(t, 'k');
    final card = t.getRect(_k('inbox-detail'));
    final title = t.getRect(_k('inbox-detail-title'));
    final close = t.getRect(_k('inbox-detail-close'));
    final open = t.getRect(_k('inbox-detail-delete'));
    expect(close.center.dy, closeTo(title.center.dy, title.height));
    expect(open.right, lessThan(card.right));
    expect(open.right, greaterThan(card.right - 60));
    expect(close.left, greaterThan(title.left));
  });

  testWidgets('Status Done lists the closed items, newest closed first', (
    t,
  ) async {
    final s = await _app(t);
    // Nothing closed yet.
    await t.tap(_k('inbox-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-filter-status-done'));
    await t.pumpAndSettle();
    expect(find.text('Nothing done yet'), findsOneWidget);
    await t.tap(_k('inbox-filter-status-open'));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      for (final u in ['r', 'e', 'n', 'k']) {
        await s.closeInboxItem(u);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await t.pumpAndSettle();
    expect(_k('inbox-page-empty'), findsOneWidget);
    await t.tap(_k('inbox-filter-status-done'));
    await t.pumpAndSettle();
    expect(_k('inbox-page-empty'), findsNothing);
    expect(_k('inbox-item-k'), findsOneWidget);
    expect(_k('inbox-item-r'), findsOneWidget);
    // The last closed is first.
    expect(
      t.getTopLeft(_k('inbox-item-k')).dy,
      lessThan(t.getTopLeft(_k('inbox-item-r')).dy),
    );
    // Counts and the badge stay the open ones: none.
    expect(s.inboxCount, 0);
  });

  testWidgets('filters are built from the listed items and can be cleared', (
    t,
  ) async {
    final s = await _app(t);
    await t.tap(_k('inbox-filter'));
    await t.pumpAndSettle();
    expect(_k('inbox-filter-from-claude'), findsOneWidget);
    await t.tap(_k('inbox-filter-from-claude'));
    await t.pumpAndSettle();
    expect(_k('inbox-item-r'), findsNothing);
    // claude's items all close: the sender is no longer offered, and its
    // choice is dropped instead of leaving an empty list.
    for (final u in ['e', 'n', 'k']) {
      await s.closeInboxItem(u);
    }
    await t.pumpAndSettle();
    expect(_k('inbox-item-r'), findsOneWidget);
    expect(_k('inbox-filter-badge'), findsNothing);
    // The menu is still open.
    expect(_k('inbox-filter-from-claude'), findsNothing);
    expect(_k('inbox-filter-status-all'), findsOneWidget);
    // Under Status All the sender is offered again.
    await t.tap(_k('inbox-filter-status-all'));
    await t.pumpAndSettle();
    expect(_k('inbox-filter-from-claude'), findsOneWidget);
    await t.tap(_k('inbox-filter'));
    await t.pumpAndSettle();
    // A tab with nothing offers to clear the filters.
    await t.enterText(
      find.descendant(
        of: _k('inbox-search'),
        matching: find.byType(EditableText),
      ),
      'nothing like this',
    );
    await t.pumpAndSettle();
    expect(_k('inbox-page-no-match'), findsOneWidget);
    await t.tap(_k('inbox-clear-filters'));
    await t.pumpAndSettle();
    expect(_k('inbox-page-no-match'), findsNothing);
    expect(_k('inbox-item-r'), findsOneWidget);
    expect(_k('inbox-item-e'), findsNothing); // Status was cleared too
  });

  testWidgets('the pane follows the list when a tab or the search moves on', (
    t,
  ) async {
    await _app(t);
    await _select(t, 'k');
    await _tapTab(t, 'requests');
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('inbox-detail-title')).data, '@crx do the thing');
    await _tapTab(t, 'all');
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('inbox-search'),
        matching: find.byType(EditableText),
      ),
      'nothing like this',
    );
    await t.pumpAndSettle();
    expect(_k('inbox-detail-title'), findsNothing);
    expect(_k('inbox-detail-empty'), findsOneWidget);
  });

  testWidgets('Delete asks, removes the item and selects the next', (t) async {
    final s = await _app(t);
    await _select(t, 'e');
    await t.tap(_k('inbox-detail-delete'));
    await t.pumpAndSettle();
    expect(_k('inbox-delete-confirm'), findsOneWidget);
    // Cancelling keeps it.
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect([for (final i in s.inboxOpen) i.uid], ['r', 'e', 'n', 'k']);
    await t.tap(_k('inbox-detail-delete'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-delete-confirm'));
    await t.pumpAndSettle();
    expect([for (final i in s.inboxOpen) i.uid], ['r', 'n', 'k']);
    expect(s.inboxItemById('e'), isNull);
    // The item that took its place is shown.
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the note');
    // The target stays; only the notice went.
    expect(s.eventById('ev'), isNotNull);
    // From the row menu, for a request (no target) too.
    await t.tap(_k('wt-more-r'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-menu-delete'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-delete-confirm'));
    await t.pumpAndSettle();
    expect([for (final i in s.inboxOpen) i.uid], ['n', 'k']);
    await t.pump(const Duration(milliseconds: 400));
  });

  testWidgets('leaving the Inbox and coming back finds it as it was', (
    t,
  ) async {
    final s = await _app(t);
    await _tapTab(t, 'mentions');
    await t.tap(_k('inbox-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-filter-status-all'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5)); // close the menu
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('inbox-search'),
        matching: find.byType(EditableText),
      ),
      'Look at the',
    );
    await t.pumpAndSettle();
    await _select(t, 'n');
    s.setMyWorkTab(MyWorkTab.today);
    await t.pumpAndSettle();
    expect(_k('ws-page-inbox'), findsNothing);
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    expect(s.inboxView.tab, InboxTab.mentions);
    expect(s.inboxView.status, InboxStatus.all);
    expect(
      t
          .widget<EditableText>(
            find.descendant(
              of: _k('inbox-search'),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      'Look at the',
    );
    // Only the mentions listed, the same item in the pane, the filter badge.
    expect(_k('inbox-item-r'), findsNothing);
    expect(_k('inbox-item-k'), findsOneWidget);
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the note');
    expect(_k('inbox-filter-badge'), findsOneWidget);
  });

  testWidgets('tab visibility and counts follow the Status', (t) async {
    final s = await _app(t);
    await t.runAsync(() async {
      for (final u in ['n', 'k', 'r']) {
        await s.closeInboxItem(u);
      }
    });
    await t.pumpAndSettle();
    // Open: one mention is left, no request.
    expect(find.text('All 1'), findsOneWidget);
    expect(find.text('Mentions 1'), findsOneWidget);
    expect(_k('inbox-tab-requests'), findsNothing);
    await t.tap(_k('inbox-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-filter-status-done'));
    await t.pumpAndSettle();
    expect(find.text('All 3'), findsOneWidget);
    expect(find.text('Mentions 2'), findsOneWidget);
    expect(find.text('Requests 1'), findsOneWidget);
    await t.tap(_k('inbox-filter-status-all'));
    await t.pumpAndSettle();
    expect(find.text('All 4'), findsOneWidget);
    expect(find.text('Mentions 3'), findsOneWidget);
    expect(find.text('Requests 1'), findsOneWidget);
    // The badge source and Home's count stay open-only.
    expect(s.inboxCount, 1);
  });

  testWidgets('a remembered kind that is all closed stays under Done', (
    t,
  ) async {
    final s = await _app(t);
    await t.runAsync(() async {
      for (final u in ['e', 'n', 'k']) {
        await s.closeInboxItem(u);
      }
    });
    await t.pumpAndSettle();
    await t.tap(_k('inbox-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('inbox-filter-status-done'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await _tapTab(t, 'mentions');
    await t.pumpAndSettle();
    expect(_k('inbox-item-n'), findsOneWidget);
    s.setMyWorkTab(MyWorkTab.today);
    await t.pumpAndSettle();
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    expect(s.inboxView.tab, InboxTab.mentions);
    expect(find.text('Mentions 3'), findsOneWidget);
    expect(_k('inbox-item-n'), findsOneWidget);
  });

  testWidgets('a selection purged while away gives way on return', (t) async {
    final s = await _app(t);
    await _select(t, 'n');
    s.setMyWorkTab(MyWorkTab.today);
    await t.pumpAndSettle();
    await s.deleteInboxItem('n');
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    expect(_k('inbox-detail-gone'), findsNothing);
    // The first listed item takes its place.
    expect(t.widget<Text>(_k('inbox-detail-title')).data, '@crx do the thing');
  });

  testWidgets('a remembered kind with nothing open falls back to All', (
    t,
  ) async {
    final s = await _app(t);
    await _tapTab(t, 'requests');
    s.setMyWorkTab(MyWorkTab.today);
    await t.pumpAndSettle();
    await s.closeInboxItem('r');
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    expect(_k('inbox-tab-requests'), findsNothing);
    expect(_k('inbox-item-e'), findsOneWidget);
    expect(s.inboxView.tab, InboxTab.all);
  });

  testWidgets('disconnect and sign-out clear how the Inbox was left', (
    t,
  ) async {
    final s = await _app(t);
    await _tapTab(t, 'mentions');
    await _select(t, 'n');
    expect(s.inboxView.isDefault, isFalse);
    await t.runAsync(s.disconnect);
    expect(s.inboxView.isDefault, isTrue);
  });

  testWidgets('Close and next advances within the selected tab', (t) async {
    final s = await _app(t);
    // r is a request, e, n and k are mentions: the Mentions tab is e, n, k.
    await _tapTab(t, 'mentions');
    await t.pumpAndSettle();
    expect(_k('inbox-item-r'), findsNothing);
    await _select(t, 'k');
    await t.tap(_k('inbox-detail-close-next'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1)); // tooltip hide timer
    // Never the request, which is in another tab.
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the note');
    await t.tap(_k('inbox-detail-close-next'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1)); // tooltip hide timer
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the event');
    expect([for (final i in s.inboxOpen) i.uid], ['r', 'e']);
    expect(_k('inbox-detail-close-next'), findsNothing);
  });

  testWidgets('Close and next selects the next open item', (t) async {
    final s = await _app(t);
    expect([for (final i in s.inboxOpen) i.uid], ['r', 'e', 'n', 'k']);
    await _select(t, 'e');
    await t.tap(_k('inbox-detail-close-next'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1)); // tooltip hide timer
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the note');
    // At the end of the list it steps back.
    await _select(t, 'k');
    await t.tap(_k('inbox-detail-close-next'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1)); // tooltip hide timer
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the note');
    expect([for (final i in s.inboxOpen) i.uid], ['r', 'n']);
    await t.tap(_k('inbox-detail-close-next'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1)); // tooltip hide timer
    expect(t.widget<Text>(_k('inbox-detail-title')).data, '@crx do the thing');
    // The last open item has no next: only Close.
    expect(_k('inbox-detail-close-next'), findsNothing);
  });

  testWidgets('narrow and phone: a tap navigates, the item page opens, goes '
      'back and leaves on delete', (t) async {
    final s = await _app(t, size: const Size(900, 900));
    expect(_k('inbox-detail-empty'), findsNothing);
    await _select(t, 'n');
    expect(_k('inbox-detail'), findsNothing);
    expect(s.peekUid == 'doc' || s.mainItemUid == 'doc', isTrue);
    // One boot: return to the Inbox list for the phone states.
    Future<void> back() async {
      s.showPersonalPage(Section.inbox);
      s.peekUid = null;
      await t.pumpAndSettle();
    }

    t.view.physicalSize = const Size(390, 800);
    await back();
    // A tap opens the item in the shell body.
    await _select(t, 'n');
    expect(_k('inbox-detail-page'), findsOneWidget);
    expect(_k('inbox-detail'), findsOneWidget);
    // It sits inside the shell chrome.
    expect(_k('top-bar'), findsOneWidget);
    expect(_k('mobile-bar'), findsOneWidget);
    // Open in place leaves the page for the target.
    await t.tap(_k('inbox-detail-open'));
    await t.pumpAndSettle();
    expect(_k('inbox-detail-page'), findsNothing);
    expect(s.peekUid == 'doc' || s.mainItemUid == 'doc', isTrue);
    await back();
    // The item page goes back with the bar's Back, to the list.
    await _select(t, 'n');
    expect(_k('inbox-detail-page'), findsOneWidget);
    await t.tap(_k('bar-back'));
    await t.pumpAndSettle();
    expect(_k('inbox-detail-page'), findsNothing);
    expect(_k('ws-page-inbox'), findsOneWidget);
    // It leaves when the item is deleted.
    await _select(t, 'n');
    expect(_k('inbox-detail-page'), findsOneWidget);
    await t.runAsync(() => s.deleteInboxItem('n'));
    await t.pumpAndSettle();
    expect(_k('inbox-detail-page'), findsNothing);
    expect(_k('ws-page-inbox'), findsOneWidget);
  });

  testWidgets('selection moves on when a sync purges the selected item', (
    t,
  ) async {
    final s = await _app(t);
    await _select(t, 'e');
    final src = s.source as EditableNoteSource;
    await t.runAsync(() async {
      await src.delete('e');
      await s.load();
    });
    await t.pumpAndSettle();
    expect(_k('inbox-detail-gone'), findsNothing);
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the note');
    await t.runAsync(() async {
      for (final u in ['r', 'n', 'k']) {
        await src.delete(u);
      }
      await s.load();
    });
    await t.pumpAndSettle();
    expect(_k('inbox-detail-gone'), findsNothing);
    expect(_k('inbox-detail-empty'), findsOneWidget);
  });

  testWidgets('keyboard j and k step through the items in the split', (
    t,
  ) async {
    final s = await _app(t);
    s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
    await t.pump();
    for (final key in [
      LogicalKeyboardKey.keyJ,
      LogicalKeyboardKey.keyJ,
      LogicalKeyboardKey.keyK,
    ]) {
      await t.sendKeyEvent(key);
      await t.pumpAndSettle();
    }
    // r, e, n, k: down twice, up once is the second.
    expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Look at the event');
  });

  group('a target in another Space', () {
    Future<({AppState s, SpaceCatalog c, String other})> two(
      WidgetTester t,
    ) async {
      final r = await t.runAsync(() async {
        final storage = MemoryStorage();
        final c = catalogWithPlanning(storage);
        final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
        await s.load();
        await s.createSpace('Craftox');
        final other = c.current!;
        await s.switchSpace(SpaceCatalog.planningId);
        final src = c.sourceFor(other);
        await src.save(
          Note(
            uid: 'xdoc',
            summary: 'Far doc',
            description: 'Far text',
            lastModified: DateTime.now().toUtc(),
          ),
        );
        await src.save(_item('xn', 'Far note', target: 'xdoc', minutesAgo: 3));
        await src.save(_item('xk', 'Far task', target: 'xtk', minutesAgo: 2));
        await src.save(_item('xe', 'Far event', target: 'xev', minutesAgo: 1));
        await src.saveTask(mkTask('xtk', summary: 'Far task body'));
        await src.saveEvent(mkEvent('xev', summary: 'Far standup', days: 1));
        await s.refreshOtherSpaces();
        return (s: s, c: c, other: other);
      });
      final r2 = r!;
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(DavdartApp(state: r2.s));
      await t.pumpAndSettle();
      r2.s.showPersonalPage(Section.inbox);
      await t.pumpAndSettle();
      return r2;
    }

    testWidgets('the pane previews, comments and changes status there', (
      t,
    ) async {
      final r = await two(t);
      final s = r.s;
      await _select(t, 'xk');
      expect(t.widget<Text>(_k('inbox-target-title')).data, 'Far task body');
      await t.tap(_k('inbox-target-status'));
      await t.pumpAndSettle();
      await t.tap(_k('inbox-target-status-done'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      expect(s.snapshotOf(r.other)!.tasks.single.boardStatus, 'done');
      final stored = await t.runAsync(() => r.c.sourceFor(r.other).loadTasks());
      expect(stored!.single.boardStatus, 'done');

      await _reply(t, 'far reply @cod');
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      expect(find.text('far reply @cod'), findsOneWidget);
      final notes = await t.runAsync(() => r.c.sourceFor(r.other).load());
      final comment = notes!.singleWhere(isCommentNote);
      expect(comment.description, 'far reply @cod');
      expect(Comment.fromNote(comment).targetUid, 'xtk');
      // The mention reached the Space the target is in.
      expect(
        notes
            .where(isInboxNote)
            .map(InboxItem.fromNote)
            .any((i) => i.recipient == 'cod' && i.targetUid == 'xtk'),
        isTrue,
      );
      // Nothing was written to the open Space.
      expect(s.commentsFor('xtk'), isEmpty);
    });

    testWidgets('note and event targets of the other Space take replies', (
      t,
    ) async {
      final r = await two(t);
      final s = r.s;
      await _select(t, 'xn');
      expect(find.text('Far text'), findsOneWidget);
      await _reply(t, 'to the note');
      await _select(t, 'xe');
      expect(t.widget<Text>(_k('inbox-target-title')).data, 'Far standup');
      await _reply(t, 'to the event');
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      final notes = await t.runAsync(() => r.c.sourceFor(r.other).load());
      expect(
        notes!.where(isCommentNote).map((n) => Comment.fromNote(n).targetUid),
        unorderedEquals(['xdoc', 'xev']),
      );
      expect(
        s.commentsFor('xev', spaceId: r.other).single.body,
        'to the event',
      );
    });

    testWidgets('Close and next crosses Spaces; Open in place goes there', (
      t,
    ) async {
      final r = await two(t);
      final s = r.s;
      await _select(t, 'xe');
      await t.tap(_k('inbox-detail-close-next'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1)); // tooltip hide timer
      expect(t.widget<Text>(_k('inbox-detail-title')).data, 'Far task');
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      await t.tap(_k('inbox-detail-open'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, r.other);
      expect(s.workspacePage, WorkspacePage.tasks);
      expect(s.peekUid, 'xtk');
    });

    testWidgets('the Space filter keeps one Space; the badge counts all', (
      t,
    ) async {
      final r = await two(t);
      final s = r.s;
      await t.runAsync(() async {
        await (s.source as EditableNoteSource).save(
          _item('home1', 'Mine here', target: null),
        );
        await s.load();
        await s.refreshOtherSpaces();
      });
      await t.pumpAndSettle();
      expect(_k('inbox-item-home1'), findsOneWidget);
      expect(_k('inbox-item-xk'), findsOneWidget);
      await t.tap(_k('inbox-filter'));
      await t.pumpAndSettle();
      await t.tap(_k('inbox-filter-space-${r.other}'));
      await t.pumpAndSettle();
      expect(_k('inbox-item-home1'), findsNothing);
      expect(_k('inbox-item-xk'), findsOneWidget);
      // Unfiltered count and the combined tab count.
      expect(s.inboxCount, 4);
      expect(find.text('All 4'), findsOneWidget);
      await _tapTab(t, 'mentions');
      await t.pumpAndSettle();
      expect(_k('inbox-item-xk'), findsOneWidget);
    });

    testWidgets('a board note of another Space opens on its Board view', (
      t,
    ) async {
      final r = await two(t);
      final s = r.s;
      await t.runAsync(() async {
        final src = r.c.sourceFor(r.other);
        await src.save(
          Note(
            uid: 'xb',
            summary: 'Far card',
            description: 'status: doing\n\nx',
            categories: [cardTag],
            lastModified: DateTime.now().toUtc(),
          ),
        );
        await src.save(_item('xi', 'Far card', target: 'xb'));
        await s.refreshOtherSpaces();
      });
      await t.pumpAndSettle();
      await _select(t, 'xi');
      await t.tap(_k('inbox-detail-open'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, r.other);
      expect(s.workspacePage, WorkspacePage.overview);
      expect(s.peekUid, 'xb');
    });

    testWidgets('Delete removes the item from its own Space, even if gone', (
      t,
    ) async {
      final r = await two(t);
      final s = r.s;
      await _select(t, 'xn');
      await t.tap(_k('inbox-detail-delete'));
      await t.pumpAndSettle();
      await t.tap(_k('inbox-delete-confirm'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      expect(s.inboxItemById('xn'), isNull);
      final notes = await t.runAsync(() => r.c.sourceFor(r.other).load());
      expect(notes!.where((n) => n.uid == 'xn'), isEmpty);
      expect(notes.where((n) => n.uid == 'xk'), isNotEmpty);
      // Already deleted over there since the snapshot: still a success.
      await t.runAsync(() => r.c.sourceFor(r.other).delete('xk'));
      expect(await t.runAsync(() => s.deleteInboxItem('xk')), isTrue);
      expect(s.inboxItemById('xk'), isNull);
    });

    testWidgets('a delete that fails says so', (t) async {
      final r = await two(t);
      final reasons = <String>[];
      r.s.onNotSaved = reasons.add;
      await _select(t, 'xn');
      await t.tap(_k('inbox-detail-delete'));
      await t.pumpAndSettle();
      // The Space stops taking writes while the dialog is open.
      final at = r.c.spaces.indexWhere((x) => x.id == r.other);
      r.c.spaces[at] = SpaceInfo(r.other, 'Craftox', notes: false);
      await t.tap(_k('inbox-delete-confirm'));
      await t.pumpAndSettle();
      expect(reasons, ['could not delete']);
      expect(r.s.inboxItemById('xn'), isNotNull);
    });

    testWidgets('a stale snapshot does not clobber fields changed since', (
      t,
    ) async {
      final r = await two(t);
      final s = r.s;
      // A source holds its own copy of the stores: take a fresh one per use.
      SpaceNoteSource src() => r.c.sourceFor(r.other);
      // Changed in the Space after the snapshot was taken.
      await t.runAsync(() async {
        final k = (await src().loadTasks()).single;
        await src().saveTask(k.copyWith(description: 'edited elsewhere'));
        final n = (await src().load()).firstWhere((n) => n.uid == 'xk');
        await src().save(n.copyWith(description: 'new request text'));
      });
      expect(s.snapshotOf(r.other)!.tasks.single.description, isEmpty);
      final ok = await t.runAsync(
        () => s.setTaskStatusIn(r.other, 'xtk', 'doing'),
      );
      expect(ok, isTrue, reason: '${s.error}');
      await t.runAsync(() => s.closeInboxItem('xk'));
      final task = (await t.runAsync(() => src().loadTasks()))!.single;
      expect(task.boardStatus, 'doing');
      // The write posted an Undo that restores the other Space's task.
      await t.runAsync(() => s.undoBoard(s.pendingUndo!));
      final back = (await t.runAsync(() => src().loadTasks()))!.single;
      expect(back.boardStatus, isNot('doing'));
      expect(back.description, 'edited elsewhere');
      await t.runAsync(() => s.setTaskStatusIn(r.other, 'xtk', 'doing'));
      expect(task.description, 'edited elsewhere');
      final item = (await t.runAsync(() => src().load()))!
          .firstWhere((n) => n.uid == 'xk');
      expect(item.description, 'new request text');
      expect(InboxItem.fromNote(item).closed, isTrue);
      // A task that is gone from its Space is an error, not a write.
      await t.runAsync(() => src().deleteTask('xtk'));
      expect(
        await t.runAsync(() => s.setTaskStatusIn(r.other, 'xtk', 'done')),
        isFalse,
      );
      expect(s.error, isNotNull);
    });

    testWidgets('a Space that takes no notes hides the actions', (t) async {
      final r = await two(t);
      final at = r.c.spaces.indexWhere((x) => x.id == r.other);
      r.c.spaces[at] = SpaceInfo(r.other, 'Craftox', notes: false);
      expect(r.s.spaceWritable(r.other), isFalse);
      await _select(t, 'xk');
      expect(_k('inbox-target-title'), findsOneWidget);
      expect(_k('comment-composer-xtk'), findsNothing);
      // The Comments section stays, saying there are none.
      expect(_k('comments-xtk'), findsOneWidget);
      expect(_k('comments-empty-xtk'), findsOneWidget);
      expect(_k('inbox-target-status'), findsOneWidget);
      expect(_k('inbox-target-status-doing'), findsNothing);
      expect(_k('inbox-detail-close'), findsNothing);
      expect(_k('inbox-detail-close-next'), findsNothing);
    });
  });

  group('phone Back through a live Inbox detail', () {
    const size = Size(390, 800);

    testWidgets('detail to detail to list to Home', (t) async {
      final s = await _app(t, size: size);
      await _select(t, 'n');
      expect(s.shownInboxDetail, 'n');
      expect(s.canNavBack, isTrue);
      // Another detail opened from the first (state-level: one chain).
      s.openInboxDetail('k');
      await t.pumpAndSettle();
      expect(s.shownInboxDetail, 'k');
      expect(s.navHistory.entries.last.inboxUid, 'n');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.shownInboxDetail, 'n');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.shownInboxDetail, isNull);
      expect(s.onInboxTab, isTrue);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.atHomePlace, isTrue);
    });

    testWidgets('an item opened from a detail returns to that uid', (t) async {
      final s = await _app(t, size: size);
      await _select(t, 'n');
      await t.tap(_k('inbox-detail-open'));
      await t.pumpAndSettle();
      expect(s.activeTab, isNotNull);
      expect(s.navBack(), isTrue);
      await t.pumpAndSettle();
      expect(s.activeTab, isNull);
      expect(s.shownInboxDetail, 'n');
    });

    testWidgets('system back and canNavBack agree', (t) async {
      final s = await _app(t, size: size);
      await s.openNote('doc');
      await t.pumpAndSettle();
      // Menu to the Inbox page: the item is stacked, the page is not Home.
      s.showPersonalPage(Section.inbox);
      await t.pumpAndSettle();
      expect(s.canNavBack, isTrue);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.note('doc'));
    });

    testWidgets('growing to wide clears the stack', (t) async {
      final s = await _app(t, size: size);
      await _select(t, 'n');
      expect(s.navHistory.isEmpty, isFalse);
      t.view.physicalSize = const Size(1280, 900);
      await t.pumpAndSettle();
      expect(s.navHistory.isEmpty, isTrue);
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      expect(s.navHistory.isEmpty, isTrue);
    });
  });
}
