import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'catalog_helper.dart';

void main() {
  test('storage is never landed on, labelled or targeted', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    final item = buildInboxNote(
      uid: 'x1',
      title: 'Look',
      body: '',
      recipient: s.inboxActor,
      from: 'cod',
      reason: InboxReason.mention,
      targetUid: 't',
      now: DateTime.now().toUtc(),
    );
    final src = c.sourceFor(systemId) as EditableNoteSource;
    await src.save(item);
    await src.save(Note(uid: 't', summary: 'Target'));
    await s.createSpace('Work');
    await s.refreshOtherSpaces();

    expect(await s.switchSpace(systemId), isFalse);
    expect(s.currentSpaceId, isNot(systemId));
    expect(s.spaceName(systemId), isNull);
    final i = s.inboxOpen.single;
    expect(s.inboxSpaceName(i), isNull);
    expect(s.inboxHasTarget(i), isFalse);
    expect(await s.openInboxTargetInContext(i), isFalse);
    expect(await s.enterInboxSpace(i), isTrue);
    expect(s.currentSpaceId, isNot(systemId));
    s.dispose();
  });

  test('the last visible workspace is never hidden', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    expect(
      await s.setSpaceHidden(SpaceCatalog.planningId, hidden: true),
      isNull,
    );
    expect(c.workspaces.single.hidden, isFalse);
    await s.createSpace('Work');
    final to = await s.setSpaceHidden(s.currentSpaceId!, hidden: true);
    expect(to, SpaceCatalog.planningId);
    expect(c.isSystemSpace(s.currentSpaceId!), isFalse);
    s.dispose();
  });

  test('a lost prefs key does not list the system Space', () {
    final storage = MemoryStorage();
    catalogWithPlanning(storage);
    storage.remove('davdart.me.v1');
    final c = SpaceCatalog(storage);
    expect(c.workspaces.map((s) => s.id), [SpaceCatalog.planningId]);
    expect(c.userSpaceId, systemId);
  });

  test('the old system id list is adopted onto records, then dropped', () {
    final storage = MemoryStorage()
      ..write(
        'davdart.spaces.v1',
        '[{"id":"p","name":"P"},{"id":"s","name":"Inbox"}]',
      )
      ..write('davdart.me.v1', 's')
      ..write('davdart.systemspaces.v1', '["s","old"]');
    final c = SpaceCatalog(storage);
    expect(c.spaces.firstWhere((s) => s.id == 's').system, isTrue);
    expect(storage.read('davdart.systemspaces.v1'), isNull);
  });

  group('one-time move of a first local user space', () {
    SpaceCatalog legacy(MemoryStorage m) =>
        catalogWithPlanning(m, legacy: true);

    test('with other items it stays a workspace and storage is made', () async {
      final m = MemoryStorage();
      final c = legacy(m);
      await (c.sourceFor(SpaceCatalog.planningId) as EditableNoteSource).save(
        Note(uid: 'n', summary: 'Mine'),
      );
      expect(await c.migrateUserSpace(), isTrue);
      expect(c.workspaces.map((s) => s.id), [SpaceCatalog.planningId]);
      expect(c.userSpaceId, isNot(SpaceCatalog.planningId));
      expect(c.userSpaceInfo!.system, isTrue);
      expect(await c.migrateUserSpace(), isFalse);
    });

    test('with nothing else it is hidden as storage', () async {
      final c = legacy(MemoryStorage());
      expect(await c.migrateUserSpace(), isTrue);
      expect(c.workspaces, isEmpty);
      expect(c.userSpaceId, SpaceCatalog.planningId);
    });
  });

  test(
    'no local Inbox is made when the server has a marker without a pair',
    () async {
      final client = MockClient((r) async {
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(
            '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" '
            'xmlns:X="urn:davdart"><response><href>/dav/tm/me/</href>'
            '<propstat><prop><displayname>Me</displayname>'
            '<resourcetype><collection/><C:calendar/></resourcetype>'
            '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
            '</C:supported-calendar-component-set><X:user>tm</X:user>'
            '</prop></propstat></response></multistatus>',
            207,
          );
        }
        return http.Response('', 404);
      });
      final storage = MemoryStorage();
      final c = SpaceCatalog(
        storage,
        davBase: Uri.parse('https://fake.test/dav/'),
        httpClient: client,
      );
      await c.signIn('tm', 'pw');
      expect(
        c.spaces.any((s) => s.name == SpaceCatalog.systemSpaceName),
        isFalse,
      );
    },
  );
}
