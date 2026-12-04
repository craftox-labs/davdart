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

    test('switching A to B to A brings A\'s own strip back', () async {
      final o = _open();
      final a = o.catalog.current!;
      final b = o.other.id;
      o.prefs
        ..write('davdart.tabs.v1.$a', '["n:a"]')
        ..write('davdart.activetab.v1.$a', 'n:a');
      await o.app.load();
      final s = o.app;
      expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a']);

      expect(await s.switchSpace(b), isTrue);
      expect(s.tabs, isEmpty);
      expect(await s.switchSpace(a), isTrue);

      expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a']);
      expect(s.activeTab, const DocTab.note('a', SpaceCatalog.planningId));
      expect(o.prefs.read('davdart.tabs.v1.$a'), '["n:a"]');
    });

    test(
      'removing another Space leaves the open strip and its own strip alone',
      () async {
        final o = _open(seed: false);
        final a = SpaceCatalog.planningId;
        final b = o.other.id;
        o.prefs
          ..write('davdart.tabs.v1.$a', '["n:a"]')
          ..write('davdart.tabs.v1.$b', '["n:x"]');
        await o.app.load();
        final s = o.app;
        // The open Space's notes never loaded: a full prune would drop 'n:a'.
        expect(s.notes, isEmpty);
        expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a']);

        await s.removeSpace(b);

        expect(s.currentSpaceId, a);
        expect(s.tabs.map((t) => t.codeSavedIn(a)), ['n:a']);
        expect(o.prefs.read('davdart.tabs.v1.$a'), '["n:a"]');
        expect(o.prefs.read('davdart.tabs.v1.$b'), isNull);
      },
    );
  });
}
