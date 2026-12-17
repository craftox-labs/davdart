import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a SpaceInfo built from a Source follows the project-Space rule', () {
    // A notes collection is a project Space: tasks and events come on, as
    // the flag constructor and the stored list already do.
    final notes = SpaceInfo(
      'a',
      'A',
      source: const Source(
        collection: 'a/',
        components: ComponentSet(notes: true, tasks: false, events: false),
      ),
    );
    expect(notes.collection, 'a/');
    expect([notes.notes, notes.tasks, notes.events], [true, true, true]);
    // A collection without VJOURNAL keeps just what it advertises.
    final events = SpaceInfo(
      'b',
      'B',
      source: const Source(
        components: ComponentSet(notes: false, tasks: true, events: false),
      ),
    );
    expect([events.notes, events.tasks, events.events], [false, true, false]);
    // Renaming keeps the normalised source.
    final renamed = notes.renamed('Renamed');
    expect([renamed.notes, renamed.tasks, renamed.events], [true, true, true]);
  });

  test(
    'a legacy-shaped spaces.v1 list reads with the same component flags',
    () {
      final m = MemoryStorage();
      m.write(
        'davdart.spaces.v1',
        '[{"id":"a","name":"A"},'
            '{"id":"b","name":"B","collection":"x/"},'
            '{"id":"c","name":"C","notes":false},'
            '{"id":"d","name":"D","notes":true,"events":false}]',
      );
      final c = SpaceCatalog(m);
      expect(
        [for (final s in c.workspaces) (s.notes, s.tasks, s.events)],
        [
          (true, true, true), // no component fields: all three
          (true, true, true), // collection without component fields
          (false, true, true), // tasks/events only collection
          (true, true, true), // a notes Space gets tasks and events too
        ],
      );
    },
  );

  test('re-saving keeps the flat shape an old reader parses', () {
    final m = MemoryStorage();
    m.write('davdart.spaces.v1', '[{"id":"a","name":"A","notes":false}]');
    m.write('davdart.me.v1', 'a');
    final c = SpaceCatalog(m);
    c.select('a'); // forces a re-save of the list
    final saved = jsonDecode(m.read('davdart.spaces.v1')!) as List<dynamic>;
    final a = saved.single as Map<String, dynamic>;
    expect(a['notes'], false);
    expect(a.containsKey('tasks'), isFalse); // true is omitted, as before
    expect(a.containsKey('events'), isFalse);
    expect(a.containsKey('source'), isFalse); // no nested descriptor
    expect(SpaceCatalog(m).spaces.single.notes, isFalse);
  });
}
