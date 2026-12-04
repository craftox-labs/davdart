import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a paired Space keeps the calendar path in its Source', () {
    const source = Source(
      account: 'tm',
      collection: 'tm/journal/',
      calendar: 'tm/journal-cal/',
    );
    final info = SpaceInfo('srv-journal', 'Work', source: source);
    expect(info.collection, 'tm/journal/');
    expect(info.calendar, 'tm/journal-cal/');
    expect(info.onServer, isTrue);
    final bound = info.source.withAccount('tm');
    expect(bound.calendar, 'tm/journal-cal/');
    expect(bound.withCalendar(null).calendar, isNull);
    expect(info.source.calendar, 'tm/journal-cal/');
  });

  test('a paired Space supports notes, tasks and events overall', () {
    const source = Source(
      collection: 'tm/journal/',
      calendar: 'tm/journal-cal/',
      components: ComponentSet(notes: true, tasks: false, events: false),
    );
    final info = SpaceInfo('srv-journal', 'Work', source: source);
    expect((info.notes, info.tasks, info.events), (true, true, true));
    // Renaming keeps the calendar path and the project-Space rule.
    final renamed = info.renamed('Studio');
    expect(renamed.name, 'Studio');
    expect(renamed.calendar, 'tm/journal-cal/');
    expect((renamed.notes, renamed.tasks, renamed.events), (true, true, true));
  });

  test('an old catalog without a calendar round-trips unchanged', () {
    const raw = '[{"id":"srv-journal","name":"Work","collection":"tm/journal/",'
        '"notes":false}]';
    final storage = MemoryStorage()..write('davdart.spaces.v1', raw);
    final c = SpaceCatalog(storage);
    expect(c.spaces.single.calendar, isNull);
    c.select(c.spaces.single.id);
    expect(storage.read('davdart.spaces.v1'), raw);
  });

  test('a paired catalog entry loads, saves and renames', () {
    final storage = MemoryStorage();
    storage.write(
      'davdart.spaces.v1',
      '[{"id":"srv-journal","name":"Work",'
          '"collection":"tm/journal/","calendar":"tm/journal-cal/"}]',
    );
    final c = SpaceCatalog(storage);
    expect(c.spaces.single.calendar, 'tm/journal-cal/');
    c.select(c.spaces.single.id);
    expect(
      storage.read('davdart.spaces.v1'),
      contains('"calendar":"tm/journal-cal/"'),
    );
    c.spaces[0] = c.spaces.single.renamed('Studio');
    c.select(c.spaces.single.id);
    final saved = storage.read('davdart.spaces.v1')!;
    expect(saved, contains('"name":"Studio"'));
    expect(saved, contains('"calendar":"tm/journal-cal/"'));
  });
}
