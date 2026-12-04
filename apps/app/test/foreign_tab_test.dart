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
  group('a saved tab of another workspace', () {
    test('moves to its owner\'s strip and out of the open one', () async {
      final o = _open();
      final prefs = o.prefs;
      final foreignCode = '#${o.other.id}#n:x';
      prefs
        ..write('davdart.tabs.v1.planning', '["n:a","$foreignCode"]')
        ..write('davdart.activetab.v1.planning', 'n:a');
      await o.app.load();

      final s = o.app;
      expect(s.tabs, [const DocTab.note('a', 'planning')]);
      expect(s.activeTab, const DocTab.note('a', 'planning'));
      expect(s.mainNoteUid, 'a');
      expect(prefs.read('davdart.tabs.v1.planning'), '["n:a"]');
      expect(prefs.read('davdart.tabs.v1.${o.other.id}'), '["n:x"]');
      expect(prefs.read('davdart.activetab.v1.planning'), 'n:a');
    });

    test(
      'is appended to the owner\'s strip unless it is already there',
      () async {
        final o = _open();
        final code = '#${o.other.id}#n:x';
        o.prefs
          ..write('davdart.tabs.v1.planning', '["n:a","$code","$code"]')
          ..write('davdart.tabs.v1.${o.other.id}', '["n:y"]');
        await o.app.load();

        expect(o.prefs.read('davdart.tabs.v1.${o.other.id}'), '["n:y","n:x"]');
      },
    );

    test('whose workspace is gone is dropped', () async {
      final o = _open();
      o.prefs.write(
        'davdart.tabs.v1.planning',
        '["n:a","#deleted-workspace#n:x"]',
      );
      await o.app.load();

      expect(o.app.tabs, [const DocTab.note('a', 'planning')]);
      expect(o.prefs.read('davdart.tabs.v1.planning'), '["n:a"]');
      expect(o.prefs.read('davdart.tabs.v1.deleted-workspace'), isNull);
      expect(o.app.mountedSessionIds, isEmpty);
    });

    test('as the saved active tab leaves Home focused', () async {
      final o = _open();
      final code = '#${o.other.id}#n:x';
      o.prefs
        ..write('davdart.tabs.v1.planning', '["n:a","$code"]')
        ..write('davdart.activetab.v1.planning', code);
      await o.app.load();

      expect(o.app.tabs, hasLength(1));
      expect(o.app.activeTab, isNull);
      expect(o.app.mainNoteUid, isNull);
      expect(o.prefs.read('davdart.activetab.v1.planning'), isNull);
    });

    test('activating a foreign tab opens it in its own workspace', () async {
      final o = _open();
      await o.catalog
          .sourceFor(o.other.id)
          .save(Note(uid: 'x', summary: 'Xenon'));
      await o.app.load();
      final s = o.app;

      await s.activateTab(DocTab.note('x', o.other.id));

      expect(s.currentSpaceId, o.other.id);
      expect(s.activeTab, DocTab.note('x', o.other.id));
      expect(s.tabs, [DocTab.note('x', o.other.id)]);
    });
  });
}
