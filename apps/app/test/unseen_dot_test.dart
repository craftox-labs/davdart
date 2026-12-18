import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_action.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/palette_model.dart';
import 'package:davdart_app/state/palette_recents.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/state/seen_store.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

List<String> _by(String name, String kind) => [
  'X-DAVDART-CREATOR:$name',
  'X-DAVDART-CREATOR-KIND:$kind',
];

Note _note(String uid, {List<String> extra = const []}) =>
    Note(uid: uid, summary: 'Note $uid', extraLines: extra);

Task _task(String uid, {List<String> extra = const []}) => Task(
  uid: uid,
  summary: 'Task $uid',
  extraLines: extra,
  lastModified: DateTime.now().toUtc(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SeenStore', () {
    test('keeps a capped set per Space and prunes vanished uids', () {
      final m = MemoryStorage();
      final s = SeenStore(m);
      expect(s.add('a', ['x', 'y']), isTrue);
      expect(s.add('a', ['x']), isFalse);
      expect(SeenStore(m).of('a'), {'x', 'y'});
      expect(SeenStore(m).of('b'), isEmpty);
      s.prune('a', (u) => u == 'y');
      expect(SeenStore(m).of('a'), {'y'});
      s.add('c', [for (var i = 0; i < SeenStore.cap + 10; i++) 'u$i']);
      final c = SeenStore(m).of('c');
      expect(c.length, SeenStore.cap);
      expect(c.contains('u0'), isFalse);
      expect(c.contains('u${SeenStore.cap + 9}'), isTrue);
    });

    test('a damaged value reads as empty', () {
      final m = MemoryStorage()..write(SeenStore.keyFor('a'), '{nope');
      expect(SeenStore(m).of('a'), isEmpty);
    });
  });

  group('seen set limits', () {
    test('dead uids are dropped before the cap applies', () {
      final s = SeenStore(MemoryStorage());
      final live = {for (var i = 0; i < SeenStore.cap - 5; i++) 'l$i'};
      final dead = [for (var i = 0; i < 50; i++) 'dead$i'];
      // Dead ones sit between the live ones and the new uid; without the
      // prune-first order the oldest live uids would be trimmed.
      s.add('a', [
        ...live,
        ...dead,
        'new',
      ], alive: (u) => u == 'new' || live.contains(u));
      expect(s.of('a').length, live.length + 1);
      expect(live.every(s.of('a').contains), isTrue);
      expect(s.of('a').any((u) => u.startsWith('dead')), isFalse);
    });

    test('uids to keep survive the cap (mark all with more than the cap)', () {
      final s = SeenStore(MemoryStorage());
      final all = [for (var i = 0; i < SeenStore.cap + 100; i++) 'u$i'];
      s.add('a', all, keep: all.toSet());
      expect(s.of('a').length, all.length);
    });
  });

  group('the blue dot', () {
    testWidgets('browsing own items never fills the seen set', (t) async {
      final m = MemoryStorage();
      final s = await pumpTasksApp(
        t,
        notes: [
          _note('mine'),
          _note('theirs', extra: _by('claude', 'agent')),
        ],
        prefs: m,
      );
      await s.openNote('mine');
      await t.pumpAndSettle();
      expect(SeenStore(m).of('default'), isEmpty);
      await s.openNote('theirs');
      await t.pumpAndSettle();
      expect(SeenStore(m).of('default'), {'theirs'});
    });

    testWidgets('a partial load does not make the seen set forget', (t) async {
      final m = MemoryStorage()
        ..write(SeenStore.keyFor('default'), '["t-gone"]');
      final s = await pumpTasksApp(
        t,
        notes: [_note('n1', extra: _by('claude', 'agent'))],
        prefs: m,
      );
      // Pretend tasks have not loaded: nothing may be pruned.
      s.debugMarkTasksUnloaded();
      s.markSeen('n1');
      expect(SeenStore(m).of('default'), {'t-gone', 'n1'});
    });

    testWidgets('shows on items made by someone else, not on mine', (t) async {
      final s = await pumpHomeApp(
        t,
        notes: [
          _note('n-agent', extra: _by('claude', 'agent')),
          _note('n-old'),
          _note('n-me', extra: _by('tm', 'human')),
        ],
        tasks: [
          // A child task of n-agent: a task row (the notes' own tasks) is
          // where a task's dot shows on a page.
          Task(
            uid: 't-agent',
            summary: 'Task t-agent',
            parentUid: 'n-agent',
            extraLines: _by('claude', 'agent'),
            lastModified: DateTime.now().toUtc(),
          ),
          _task('t-old'),
        ],
        events: [
          mkEvent('e-agent')..extraLines.addAll(_by('cod', 'human')),
          mkEvent('e-old', summary: 'Old event'),
        ],
      );
      expect(s.unseenUids, {'n-agent', 't-agent', 'e-agent'});
      expect(s.isUnseen('n-old'), isFalse);
      expect(s.isUnseen('n-me'), isFalse);

      // A project's Notes tab tree rows carry the dots.
      s.setProjectTab(testProjectUid, ProjectTab.notes);
      await t.pumpAndSettle();
      await t.tap(_k('wn-group'));
      await t.pumpAndSettle();
      await t.tap(_k('wn-group-by-tree'));
      await t.pumpAndSettle();
      expect(_k('unseen-n-agent'), findsOneWidget);
      expect(_k('unseen-n-old'), findsNothing);
      expect(_k('unseen-n-me'), findsNothing);

      // The calendar's agenda rows too.
      s.showWorkspacePage(WorkspacePage.calendar);
      await t.pumpAndSettle();
      expect(_k('unseen-e-agent'), findsWidgets);
      expect(_k('unseen-e-old'), findsNothing);

      // A task row's dot: the note's own task list, in the note's detail.
      s.openNoteTab('n-agent');
      await t.pumpAndSettle();
      expect(_k('unseen-t-agent'), findsWidgets);
      expect(_k('unseen-t-old'), findsNothing);
    });

    testWidgets('no dot, no rail dot, no badge change without any', (t) async {
      final s = await pumpTasksApp(t, notes: [_note('a')], tasks: [_task('b')]);
      expect(s.unseenUids, isEmpty);
      expect(s.sectionHasUnseen(Section.tasks), isFalse);
      expect(_k('rail-dot'), findsNothing);
    });

    testWidgets('the rail marks only the sections that hold one', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [_task('t-agent', extra: _by('claude', 'agent'))],
      );
      expect(s.sectionHasUnseen(Section.tasks), isTrue);
      expect(s.sectionHasUnseen(Section.notes), isFalse);
      expect(s.sectionHasUnseen(Section.events), isFalse);
      expect(s.sectionHasUnseen(Section.inbox), isFalse);
      // It never touches the inbox count.
      expect(s.inboxCount, 0);
    });

    testWidgets('opening the item clears its dot', (t) async {
      final s = await pumpHomeApp(
        t,
        notes: [_note('n1', extra: _by('claude', 'agent'))],
        tasks: [_task('t1', extra: _by('claude', 'agent'))],
      );
      s.setProjectTab(testProjectUid, ProjectTab.notes);
      await t.pumpAndSettle();
      await t.tap(_k('wn-group'));
      await t.pumpAndSettle();
      await t.tap(_k('wn-group-by-tree'));
      await t.pumpAndSettle();
      expect(_k('unseen-n1'), findsOneWidget);
      await s.openNote('n1');
      await t.pumpAndSettle();
      expect(s.isUnseen('n1'), isFalse);
      expect(_k('unseen-n1'), findsNothing);
      expect(s.isUnseen('t1'), isTrue);
      expect(s.sectionHasUnseen(Section.notes), isFalse);
      expect(s.sectionHasUnseen(Section.tasks), isTrue);
    });

    testWidgets('Mark as read and Mark all as read clear it', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          _note('n1', extra: _by('claude', 'agent')),
          _note('n2', extra: _by('claude', 'agent')),
        ],
        tasks: [_task('t1', extra: _by('claude', 'agent'))],
      );
      final mark = buildActions(s).firstWhere((a) => a.id == 'item.mark-read');
      final all = buildActions(s).firstWhere((a) => a.id == 'seen.mark-all');
      expect(all.enabled(s), isTrue);
      s.markSeen('n1');
      expect(s.unseenUids, {'n2', 't1'});
      // Mark as read is only offered for an item that has a dot.
      expect(mark.enabled(s), isFalse);
      await s.openNote('n2');
      await t.pumpAndSettle();
      expect(s.unseenUids, {'t1'});
      all.run(ActionContext(s, t.element(find.byType(Shell))));
      await t.pumpAndSettle();
      expect(s.unseenUids, isEmpty);
      expect(
        buildActions(s).firstWhere((a) => a.id == 'seen.mark-all').enabled(s),
        isFalse,
      );
    });

    testWidgets('the context menu offers Mark as read on a dotted row', (
      t,
    ) async {
      final s = await pumpHomeApp(
        t,
        notes: [_note('n1', extra: _by('claude', 'agent'))],
      );
      s.setProjectTab(testProjectUid, ProjectTab.notes);
      await t.pumpAndSettle();
      await t.tap(_k('wn-group'));
      await t.pumpAndSettle();
      await t.tap(_k('wn-group-by-tree'));
      await t.pumpAndSettle();
      await t.tap(_k('nav-notes-n1'), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(_k('menu-mark-read'), findsOneWidget);
      await t.tap(_k('menu-mark-read'));
      await t.pumpAndSettle();
      expect(s.isUnseen('n1'), isFalse);
      expect(_k('unseen-n1'), findsNothing);
    });

    testWidgets('seen state is per device', (t) async {
      final extra = _by('claude', 'agent');
      final dev1 = MemoryStorage();
      var s = await pumpTasksApp(
        t,
        notes: [_note('n1', extra: extra)],
        prefs: dev1,
      );
      await s.openNote('n1');
      await t.pumpAndSettle();
      expect(s.isUnseen('n1'), isFalse);
      // The same device after a restart still has it seen.
      await t.pumpWidget(const SizedBox());
      s = await pumpTasksApp(
        t,
        notes: [_note('n1', extra: extra)],
        prefs: dev1,
      );
      expect(s.isUnseen('n1'), isFalse);
      // Another device (other prefs) sees the dot.
      await t.pumpWidget(const SizedBox());
      s = await pumpTasksApp(
        t,
        notes: [_note('n1', extra: extra)],
        prefs: MemoryStorage(),
      );
      expect(s.isUnseen('n1'), isTrue);
    });

    testWidgets('a gone item is forgotten', (t) async {
      final m = MemoryStorage();
      final s = await pumpTasksApp(
        t,
        notes: [
          _note('n1', extra: _by('claude', 'agent')),
          _note('n2', extra: _by('claude', 'agent')),
        ],
        prefs: m,
      );
      m.write(SeenStore.keyFor('s'), '["ghost"]');
      final fresh = SeenStore(m);
      expect(fresh.of('s'), {'ghost'});
      fresh.prune('s', (u) => s.findItem(u) != null);
      expect(fresh.of('s'), isEmpty);
    });
  });

  group('palette recent items', () {
    test('the store keeps the newest first, per Space', () {
      final r = RecentItems(MemoryStorage());
      for (final u in ['a', 'b', 'c', 'a']) {
        r.add('s1', u);
      }
      r.add('s2', 'z');
      expect(r.read('s1'), ['a', 'c', 'b']);
      expect(r.read('s2'), ['z']);
    });

    testWidgets('empty query lists opened items, newest first, skipping gone '
        'and the open one', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [_note('n1'), _note('n2'), _note('n3')],
        tasks: [_task('t1')],
      );
      for (final u in ['n1', 't1', 'n2', 'n3']) {
        await s.openNote(u);
        await t.pumpAndSettle();
      }
      List<String> recent() => [
        for (final e in paletteEntries(s, buildActions(s), ''))
          if (e.group == paletteRecentItems) e.uid!,
      ];
      // n3 is open now, so it is left out of the list.
      expect(recent(), ['n2', 't1', 'n1']);
      // Selecting one opens it like a search hit.
      final hit = paletteEntries(
        s,
        buildActions(s),
        '',
      ).firstWhere((e) => e.group == paletteRecentItems);
      await hit.run(ActionContext(s, t.element(find.byType(Shell))));
      await t.pumpAndSettle();
      expect(s.openItemUid, 'n2');
      expect(recent().first, 'n3');
    });

    testWidgets('an item peeked beside a main item is remembered too', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [_note('n1'), _note('n2'), _note('n3')],
      );
      await s.openNote('n1', mode: OpenMode.main);
      await t.pumpAndSettle();
      await s.openNote('n2', mode: OpenMode.peek);
      await t.pumpAndSettle();
      await s.openNote('n3', mode: OpenMode.peek);
      await t.pumpAndSettle();
      expect(s.mainItemUid, 'n1');
      expect(s.recentItemUids(), containsAll(['n2']));
      expect(s.recentItemUids(), isNot(contains('n1')));
    });

    testWidgets('persists in the prefs and caps at eight', (t) async {
      final m = MemoryStorage();
      final notes = [for (var i = 0; i < 12; i++) _note('n$i')];
      final s = await pumpTasksApp(t, notes: notes, prefs: m);
      for (final n in notes) {
        await s.openNote(n.uid);
        await t.pumpAndSettle();
      }
      // n11 is open: the eight before it.
      expect(s.recentItemUids(), [for (var i = 10; i > 2; i--) 'n$i']);
      expect(RecentItems(m).read('default').first, 'n11');
    });

    testWidgets('Ctrl+K keys and filtering work as before with the new rows', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [_note('n1'), _note('n2')],
        tasks: [_task('t1')],
      );
      await s.openNote('n1');
      await t.pumpAndSettle();
      await s.openNote('n2');
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump(const Duration(milliseconds: 50));
      expect(_k('palette'), findsOneWidget);
      expect(_k('palette-row-n1'), findsOneWidget);
      // Typing filters to actions and item hits only.
      await t.enterText(_k('palette-field'), 'Note n1');
      await t.pump(const Duration(milliseconds: 50));
      expect(_k('palette-row-n1'), findsOneWidget);
      expect(_k('palette-row-item.delete'), findsNothing);
      await t.enterText(_k('palette-field'), '');
      await t.pump(const Duration(milliseconds: 50));
      // Down then Enter picks the second row and closes the palette.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(_k('palette'), findsNothing);
    });

    testWidgets(
      'an open item adds actions after the global ones, delete last',
      (t) async {
        final s = await pumpTasksApp(
          t,
          tasks: [_task('t1', extra: _by('claude', 'agent'))],
        );
        var rows = paletteEntries(s, buildActions(s), '');
        expect(rows.where((e) => e.group == 'This item'), isEmpty);
        await s.openNote('t1');
        await t.pumpAndSettle();
        rows = paletteEntries(s, buildActions(s), '');
        final ids = [
          for (final e in rows)
            if (e.group == 'This item') e.id,
        ];
        expect(ids, contains('item.edit'));
        expect(ids, contains('task.toggle'));
        expect(ids, contains('item.delete'));
        // Items and commands first, the item's own actions after them, the
        // destructive one last.
        expect(rows.last.group, 'This item');
        expect(rows.last.id, 'item.delete');
        // Not repeated further down.
        expect(rows.where((e) => e.id == 'item.delete'), hasLength(1));
        // A query still ranks the same: no context group, no recent items.
        final q = paletteEntries(s, buildActions(s), 'delete');
        expect(q.where((e) => e.group == 'This item'), isEmpty);
        expect(q.first.id, 'item.delete');
      },
    );
  });
}
