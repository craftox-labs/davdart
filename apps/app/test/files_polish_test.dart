import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';

import 'catalog_helper.dart';

import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

class _Seed implements NoteSource {
  _Seed([this.skip = const {}]);
  final Set<String> skip;
  @override
  Future<List<Note>> load() async => [
    for (final n in [
      Note(uid: 'f', summary: 'Plans', categories: ['kind-folder']),
      Note(uid: 'g', summary: 'Ideas', categories: ['kind-folder']),
      Note(uid: 'a', summary: 'Alpha', parentUid: 'f', categories: ['red']),
      Note(uid: 'b', summary: 'Beta', categories: ['blue']),
    ])
      if (!skip.contains(n.uid)) n,
  ];
}

AppState _state(MemoryStorage prefs, [Set<String> skip = const {}]) => AppState(
  SpaceNoteSource(
    Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
    seed: _Seed(skip),
  ),
  prefs: prefs,
);

void main() {
  group('folder state', () {
    test('survives a rebuild with the same prefs', () async {
      final prefs = MemoryStorage();
      final a = _state(prefs);
      await a.load();
      expect(a.collapsed, isEmpty);
      a.toggle('f');
      final b = _state(prefs);
      await b.load();
      expect(b.collapsed, {'f'});
      b.toggle('f');
      final c = _state(prefs);
      await c.load();
      expect(c.collapsed, isEmpty);
    });

    test('drops uids that no longer exist', () async {
      final prefs = MemoryStorage();
      final a = _state(prefs);
      await a.load();
      a.toggle('f');
      a.toggle('g');
      final b = _state(prefs, {'g'});
      await b.load();
      expect(b.collapsed, {'f'});
    });

    test('ignores corrupt saved values', () async {
      for (final bad in ['nope', '{"a":1}', '[1,null]']) {
        final prefs = MemoryStorage()
          ..write('davdart.folders.collapsed.v1.default', bad);
        final s = _state(prefs);
        await s.load();
        expect(s.collapsed, isEmpty, reason: bad);
      }
    });

    test('is kept per Space', () async {
      final prefs = MemoryStorage();
      AppState open() {
        final c = catalogWithPlanning(prefs, planningSeed: _Seed());
        return AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
      }

      final s = open();
      await s.load();
      s.toggle('f');
      await s.createSpace('Inbox');
      expect(s.collapsed, isEmpty);
      await s.switchSpace('planning');
      expect(s.collapsed, {'f'});
      final r = open();
      await r.load();
      expect(r.collapsed, {'f'});
    });
  });
}
