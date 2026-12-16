import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

SpaceCatalog pairedCatalog(MemoryStorage storage, [Account? account]) {
  final c = SpaceCatalog(storage);
  c.spaces.add(
    SpaceInfo(
      'srv-journal',
      'Work',
      collection: 'journal/',
      calendar: 'journal-cal/',
    ),
  );
  c.current = 'srv-journal';
  if (account != null) c.account = account;
  return c;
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

  test('sourceFor passes the calendar path and sign-out clears it', () {
    final storage = MemoryStorage();
    storage.write(
      'sp.srv-journal.davdart.server.v1',
      '{"path":"journal/","user":"tm","account":true,'
          '"calendar":"journal-cal/"}',
    );
    final c = pairedCatalog(storage, const Account('tm', 'pw'));

    expect(c.sourceFor('srv-journal').calendar, 'journal-cal/');

    c.signOut();

    expect(c.spaces.single.calendar, isNull);
    expect(c.sourceFor('srv-journal').calendar, isNull);
    expect(storage.read('sp.srv-journal.davdart.server.v1'), '');
  });

  test('all sections and the Projects index use the paired stores', () async {
    final storage = MemoryStorage();
    final c = pairedCatalog(storage);
    final src = c.sourceFor('srv-journal');
    await src.save(
      Note(
        uid: 'projects',
        summary: 'Projects',
        categories: const [folderTag, projectsTag],
      ),
    );
    await src.save(
      Note(
        uid: 'p',
        summary: 'Ship',
        parentUid: 'projects',
        categories: const [folderTag],
      ),
    );
    await src.saveTask(
      Task(uid: 't', summary: 'Do', parentUid: 'p', status: 'NEEDS-ACTION'),
    );
    await src.saveEvent(
      Event(
        uid: 'e',
        summary: 'Meet',
        parentUid: 'p',
        dtstart: ICalDate('20261201T100000Z', ''),
      ),
    );
    final s = AppState(
      filesLooseIntoGeneral: false,
      src,
      prefs: storage,
      catalog: c,
    );
    await s.load();

    for (final section in [
      Section.notes,
      Section.tasks,
      Section.events,
      Section.projects,
    ]) {
      expect(s.supportsSection(section), isTrue, reason: '$section');
    }
    expect(s.notes.map((n) => n.uid), contains('p'));
    expect(s.tasks.map((t) => t.uid), ['t']);
    expect(s.events.map((e) => e.uid), ['e']);

    final index = s.session.projectIndex;
    expect(index.projects().map((n) => n.uid), ['p']);
    expect(index.tasksOf('p').map((t) => t.uid), ['t']);
    expect(index.lastChangedOf('p'), isNotNull);

    s
      ..setSection(Section.tasks)
      ..setSection(Section.events)
      ..setSection(Section.projects);
    expect(s.section, Section.projects);
  });

  test(
    'moving a legacy item into a paired Space saves all three kinds',
    () async {
      final storage = MemoryStorage();
      final c = SpaceCatalog(storage);
      final from = c.add('Legacy');
      final target = SpaceInfo(
        'srv-journal',
        'Work',
        collection: 'journal/',
        calendar: 'journal-cal/',
      );
      c.spaces.add(target);
      final s = AppState(
        filesLooseIntoGeneral: false,
        c.sourceFor(from.id),
        prefs: storage,
        catalog: c,
      );
      await s.load();
      await s.addNote('Root');
      final root = s.notes.single.uid;
      await s.addTask('Task', parentUid: root);
      await s.addEvent('Meet', start: DateTime.utc(2026, 12, 1, 9));
      final event = s.events.single.uid;

      // A note moves with its tasks; an event is its own move root.
      expect(await s.moveToSpace(root, target.id), 2);
      await s.switchSpace(from.id);
      expect(await s.moveToSpace(event, target.id), 1);

      await s.switchSpace(target.id);
      expect(s.notes.map((n) => n.uid), isNot(contains(root)));
      expect(s.events.map((e) => e.uid), isNot(contains(event)));
      expect(s.notes.map((n) => n.summary), ['Root']);
      expect(s.tasks.map((t) => t.summary), ['Task']);
      expect(s.events.map((e) => e.summary), ['Meet']);
    },
  );
}
