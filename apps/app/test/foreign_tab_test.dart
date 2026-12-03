import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

/// An app on a catalog with Planning open and seeded with one note, plus an
/// empty Other Space.
({AppState app, SpaceCatalog catalog, SpaceInfo other, MemoryStorage prefs})
_open() {
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(
    prefs,
    planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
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
}
