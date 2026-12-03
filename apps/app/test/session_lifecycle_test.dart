import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

/// A source whose note read waits for the test to let it finish.
class _GatedNotes extends SpaceNoteSource {
  _GatedNotes(super.space);
  final gate = Completer<void>();
  var loads = 0;

  @override
  Future<List<Note>> load() async {
    loads++;
    await gate.future;
    return [Note(uid: 'late', summary: 'Late')];
  }
}

/// A source whose task read waits for the test to let it finish.
class _GatedTasks extends SpaceNoteSource {
  _GatedTasks(super.space);
  final gate = Completer<void>();

  @override
  Future<List<Task>> loadTasks() async {
    await gate.future;
    return [Task(uid: 'late', summary: 'Late task')];
  }
}

Space _space(String id, String name) =>
    Space(SpaceConfig(id: id, name: name), MemoryNoteStore());

/// An app on a catalog with Planning open (seeded with one note by default),
/// plus an empty Other Space.
({AppState app, SpaceCatalog catalog, SpaceInfo other, MemoryStorage prefs})
_open({bool seed = true}) {
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(
    prefs,
    planningSeed: seed ? SeedNotes([Note(uid: 'a', summary: 'Alpha')]) : null,
  );
  final other = c.add('Other');
  final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
  return (app: s, catalog: c, other: other, prefs: prefs);
}

void main() {
  group('a restored tab of another workspace', () {
    test('is kept and reads its own workspace, not the open one', () async {
      final o = _open();
      final prefs = o.prefs;
      final foreignCode = '#${o.other.id}#n:x';
      prefs
        ..write('davdart.tabs.v1.planning', '["n:a","$foreignCode"]')
        ..write('davdart.activetab.v1.planning', 'n:a');
      await o.app.load();

      final s = o.app;
      // Planning has no note 'x', so a tab checked against the open Space
      // would be pruned; its own workspace is not loaded, so it is kept.
      expect(s.tabs, [
        const DocTab.note('a', 'planning'),
        DocTab.note('x', o.other.id),
      ]);
      expect(s.activeTab, const DocTab.note('a', 'planning'));
      expect(s.mainNoteUid, 'a');
      expect(s.mountedSessionIds, {o.other.id});
      // Saved back exactly as it came: the foreign tab keeps its tag.
      expect(prefs.read('davdart.tabs.v1.planning'), '["n:a","$foreignCode"]');
      expect(prefs.read('davdart.activetab.v1.planning'), 'n:a');

      final tab = s.tabs.last;
      final theirs = s.sessionFor(tab);
      expect(theirs, isNot(same(s.session)));
      expect(theirs.workspaceId, o.other.id);
      // The page's title comes from the workspace that owns it, once it has
      // something to read.
      expect(s.tabTitle(tab), '');
      theirs.applyNotes([Note(uid: 'x', summary: 'Xenon')]);
      expect(s.tabTitle(tab), 'Xenon');
      // The open Space still has no such note.
      expect(s.mainNoteUid, 'a');
      expect(s.tree.find('x'), isNull);
    });

    test('whose workspace is gone is dropped', () async {
      final o = _open();
      o.prefs.write(
        'davdart.tabs.v1.planning',
        '["n:a","#deleted-workspace#n:x"]',
      );
      await o.app.load();

      expect(o.app.tabs, [const DocTab.note('a', 'planning')]);
      expect(o.prefs.read('davdart.tabs.v1.planning'), '["n:a"]');
      expect(o.app.mountedSessionIds, isEmpty);
    });

    test('as the saved active tab leaves Home focused', () async {
      final o = _open();
      final code = '#${o.other.id}#n:x';
      o.prefs
        ..write('davdart.tabs.v1.planning', '["n:a","$code"]')
        ..write('davdart.activetab.v1.planning', code);
      await o.app.load();

      // The main pane is the open workspace's: the tab stays in the strip,
      // Home keeps the focus.
      expect(o.app.tabs, hasLength(2));
      expect(o.app.activeTab, isNull);
      expect(o.app.mainNoteUid, isNull);
      expect(o.prefs.read('davdart.activetab.v1.planning'), isNull);
    });

    test('is not shown in the main pane while another Space is open', () async {
      final o = _open();
      final code = '#${o.other.id}#n:x';
      o.prefs.write('davdart.tabs.v1.planning', '["n:a","$code"]');
      await o.app.load();
      final s = o.app;
      final foreign = s.tabs.last;

      await s.activateTab(foreign);

      // Nothing moved: no crash, no foreign page, no scope booked into the
      // foreign session.
      expect(s.activeTab, isNull);
      expect(s.scopeUid, isNull);
      expect(s.session.pageScope.containsKey(foreign), isFalse);
      expect(s.sessionFor(foreign).pageScope, isEmpty);
    });
  });

  group('the session lifecycle', () {
    test('a Space switch drops its idle sessions', () async {
      final o = _open();
      await o.app.load();
      final s = o.app;
      final theirs = s.sessionFor(DocTab.note('x', o.other.id));
      theirs
        ..peekUid = 'x'
        ..peekCollapsed = true
        ..view = ViewMode.list;
      expect(s.mountedSessionIds, {o.other.id});

      expect(await s.switchSpace(o.other.id), isTrue);

      // Every idle session went; the open session now has Other's source.
      expect(s.mountedSessionIds, isEmpty);
      expect(s.source, isNot(same(theirs.source)));
      expect(s.peekUid, isNull);
      expect(s.peekCollapsed, isFalse);
      expect(s.tabs, isEmpty);
      expect(s.session.activePage, isNull);
      // Only Home's own booking is left; the old strip's pages are not.
      expect(s.session.pageScope.keys, [null]);

      // A lookup mounts a fresh one: the dropped session's page state is not
      // carried over.
      final again = s.sessionFor(
        const DocTab.note('a', SpaceCatalog.planningId),
      );
      expect(again, isNot(same(theirs)));
      expect(again.workspaceId, SpaceCatalog.planningId);
      expect(again.peekUid, isNull);
      expect(again.peekCollapsed, isFalse);
      expect(again.view, ViewMode.board);
      expect(again.pageScope, isEmpty);
      expect(again.tabs.tabs, isEmpty);
      expect(again.tabsLoaded, isFalse);
    });

    test('a late read of a dropped session leaves a fresh one empty', () async {
      final o = _open();
      final third = o.catalog.add('Third');
      await o.app.load();
      final s = o.app;
      final theirs = s.sessionFor(DocTab.note('x', o.other.id));
      final gated = _GatedTasks(_space('other', 'Other'));
      theirs.source = gated;
      final run = theirs.loadTasks(
        gated,
        supportsTasks: () => true,
        setTasks: theirs.applyTasks,
        dropCaches: () {},
      );
      await Future<void>.delayed(Duration.zero);

      // A and C are open in turn; Other's idle session goes on each switch.
      expect(await s.switchSpace(third.id), isTrue);
      final fresh = s.sessionFor(DocTab.note('x', o.other.id));
      expect(fresh, isNot(same(theirs)));
      gated.gate.complete();
      await run;

      // The late read lands in the dropped object, not in the one mounted
      // again under Other's id, and not in the open Space.
      expect(theirs.tasks.single.uid, 'late');
      expect(fresh.tasks, isEmpty);
      expect(fresh.taskError, isNull);
      expect(s.tasks, isEmpty);
      expect(s.taskError, isNull);
    });

    test('a Space switch ignores the old Space\'s late write', () async {
      final o = _open();
      await o.app.load();
      final s = o.app;
      final gated = _GatedNotes(_space('gated', 'Gated'));
      s.source = gated;
      var applied = 0;
      final run = s.session.editNotes(
        (editable) async {
          await editable.save(Note(uid: 'late', summary: 'Late'));
        },
        apply: (loaded) {
          applied++;
          expect(loaded.single.uid, 'late');
        },
      );
      await Future<void>.delayed(Duration.zero);
      // The write has happened; the read that follows it is still gated.
      expect(gated.loads, 1);
      expect(applied, 0);

      expect(await s.switchSpace(o.other.id), isTrue);
      gated.gate.complete();

      // session.stale caught the gated read: nothing of the old Space was
      // written here.
      expect(await run, isFalse);
      expect(applied, 0);
      expect(s.notes, isEmpty);
      expect(s.error, isNull);
    });

    test('switching A to B to A brings A\'s strip back with its tag', () async {
      final o = _open();
      final a = o.catalog.current!;
      final b = o.other.id;
      final foreign = '#$b#n:x';
      o.prefs
        ..write('davdart.tabs.v1.$a', '["n:a","$foreign"]')
        ..write('davdart.activetab.v1.$a', 'n:a');
      await o.app.load();
      final s = o.app;
      expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a', foreign]);

      expect(await s.switchSpace(b), isTrue);
      expect(s.tabs, isEmpty);
      expect(await s.switchSpace(a), isTrue);

      expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a', foreign]);
      expect(s.tabs.last.workspaceId, b);
      expect(s.activeTab, const DocTab.note('a', SpaceCatalog.planningId));
      expect(o.prefs.read('davdart.tabs.v1.$a'), '["n:a","$foreign"]');
    });

    test(
      'removing another Space prunes only its tabs from the open strip',
      () async {
        final o = _open(seed: false);
        final third = o.catalog.add('Third');
        final a = SpaceCatalog.planningId;
        final b = o.other.id;
        final c = third.id;
        final bTab = '#$b#n:x';
        final cTab = '#$c#n:y';
        o.prefs.write('davdart.tabs.v1.$a', '["n:a","$bTab","$cTab"]');
        await o.app.load();
        final s = o.app;
        // The open Space's notes never loaded: a full prune would drop 'n:a'.
        expect(s.notes, isEmpty);
        expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a', bTab, cTab]);

        await s.removeSpace(b);

        expect(s.currentSpaceId, a);
        expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a', cTab]);
        expect(o.prefs.read('davdart.tabs.v1.$a'), '["n:a","$cTab"]');
      },
    );
  });
}
