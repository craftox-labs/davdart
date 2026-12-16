import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'catalog_helper.dart';

class _Seed implements NoteSource {
  @override
  Future<List<Note>> load() async => [
    Note(uid: 'a', summary: 'Alpha', description: 'Alpha body'),
  ];
}

AppState _app(SpaceCatalog c, MemoryStorage m) => AppState(
  c.current == null ? const EmptyNoteSource() : c.sourceFor(c.current!),
  prefs: m,
  catalog: c,
);

void main() {
  setUp(() {
    workspaceListPages = true;
    AppState.filesLooseIntoGeneral = false;
    projectCalendarTab = true;
  });
  tearDown(() {
    workspaceListPages = false;
    AppState.filesLooseIntoGeneral = true;
    projectCalendarTab = false;
  });

  group('catalog', () {
    test('a new install has no Space and no current one', () {
      final c = SpaceCatalog(MemoryStorage(), planningSeed: _Seed());
      expect(c.spaces, isEmpty);
      expect(c.current, isNull);
      expect(c.currentInfo, isNull);
    });

    test('an install with legacy data keeps Planning listed', () {
      final m = MemoryStorage()..write('davdart.space.v1', '{"notes":{}}');
      final c = SpaceCatalog(m);
      expect(c.spaces.map((s) => s.id), [SpaceCatalog.planningId]);
      expect(c.current, SpaceCatalog.planningId);
    });

    test('a stored list without Planning does not bring it back', () {
      final m = MemoryStorage()
        ..write('davdart.space.v1', '{"notes":{}}')
        ..write('davdart.spaces.v1', '[{"id":"sp-1","name":"One"}]');
      final c = SpaceCatalog(m);
      expect(c.spaces.map((s) => s.id), ['sp-1']);
      expect(c.current, 'sp-1');
    });

    test('an empty stored list stays empty', () {
      final m = MemoryStorage()
        ..write('davdart.space.v1', '{"notes":{}}')
        ..write('davdart.spaces.v1', '[]');
      expect(SpaceCatalog(m).spaces, isEmpty);
    });

    test('removing an ordinary Space removes only its own keys', () async {
      final m = MemoryStorage();
      final c = catalogWithPlanning(m);
      final a = c.add('A');
      final b = c.add('B');
      for (final k in [
        'davdart.space.v1',
        'davdart.seeded.v1',
        'davdart.server.v1',
        'davdart.lastserver.v1',
        'davdart.section.v1',
        'sp.${a.id}.davdart.space.v1',
        'sp.${a.id}.davdart.seeded.v1',
        'sp.${b.id}.davdart.space.v1',
      ]) {
        m.write(k, 'x');
      }
      await c.remove(a.id);
      expect(m.keys.where((k) => k.startsWith('sp.${a.id}.')), isEmpty);
      expect(m.read('sp.${b.id}.davdart.space.v1'), 'x');
      expect(
        m.read('davdart.space.v1'),
        'x',
      ); // the user space (Planning) untouched
      expect(m.read('davdart.section.v1'), 'x');
      expect(await c.remove(SpaceCatalog.planningId), isFalse);
      for (final k in SpaceCatalog.legacyKeys) {
        expect(m.read(k), 'x', reason: k); // the user space keeps its own keys
      }
      expect(m.read('davdart.section.v1'), 'x'); // not a Space key
      expect(m.read('sp.${b.id}.davdart.space.v1'), 'x');
      expect(m.read('davdart.spaces.v1'), contains('planning'));
      expect(c.spaces.map((s) => s.id), contains(SpaceCatalog.planningId));
    });

    test(
      'an ordinary Space id that is a prefix of another keeps the other keys',
      () async {
        final m = MemoryStorage();
        final c = SpaceCatalog(m);
        final own = c.add('My workspace');
        final a = c.add('A');
        // Same dotted prefix: id "<a>.x" has keys under "sp.<a>.x.".
        final longId = '${a.id}.x';
        m.write(
          'davdart.spaces.v1',
          '[{"id":"${own.id}","name":"My workspace"},'
              '{"id":"${a.id}","name":"A"},{"id":"$longId","name":"L"}]',
        );
        final c2 = SpaceCatalog(m);
        expect(c2.userSpaceId, own.id);
        m.write('sp.$longId.davdart.space.v1', 'keep');
        m.write('sp.${a.id}.davdart.space.v1', 'gone');
        m.write('sp.${own.id}.davdart.space.v1', 'mine');
        await c2.remove(a.id);
        expect(m.read('sp.$longId.davdart.space.v1'), 'keep');
        expect(m.read('sp.${a.id}.davdart.space.v1'), isNull);
        expect(m.read('sp.${own.id}.davdart.space.v1'), 'mine');
      },
    );

    test(
      'removing an open ordinary Space opens the next, else the previous',
      () async {
        final c = catalogWithPlanning(MemoryStorage());
        final a = c.add('A');
        final b = c.add('B');
        expect(c.userSpaceId, SpaceCatalog.planningId);
        c.select(a.id);
        await c.remove(a.id);
        expect(c.current, b.id); // the next
        c.select(b.id);
        await c.remove(b.id);
        expect(
          c.current,
          SpaceCatalog.planningId,
        ); // no next: the user space, the previous
        expect(await c.remove(SpaceCatalog.planningId), isFalse);
        expect(c.current, SpaceCatalog.planningId); // the user space stays open
        expect(c.spaces.map((s) => s.id), [SpaceCatalog.planningId]);
      },
    );
  });

  group('state', () {
    test(
      'delete an ordinary Space: the user space opens with its notes',
      () async {
        final m = MemoryStorage();
        final c = catalogWithPlanning(m, planningSeed: _Seed());
        final s = _app(c, m);
        await s.load();
        await s.createSpace('Other');
        final other = c.spaces.firstWhere((e) => e.name == 'Other');
        await s.switchSpace(SpaceCatalog.planningId);
        expect(s.notes, hasLength(1));
        await s.switchSpace(other.id);
        await s.addNote('Other body');
        expect(s.notes, hasLength(1));
        await s.deleteSpace();
        expect(s.spaces.map((e) => e.name), ['Planning']);
        expect(s.currentSpaceName, 'Planning');
        expect(s.noSpace, isFalse);
        expect(s.notes.map((n) => n.summary), ['Alpha']);
        expect(m.keys.where((k) => k.startsWith('sp.${other.id}.')), isEmpty);
        expect(c.userSpaceId, SpaceCatalog.planningId);
        expect(
          m.read('davdart.seeded.v1'),
          '1',
        ); // the user space's legacy flag stays
        await s.deleteSpace(); // the user space cannot be removed
        expect(s.currentSpaceName, 'Planning');
        expect(s.notes.map((n) => n.summary), ['Alpha']);
      },
    );

    test('delete the last ordinary Space: the user space remains, then create another', () async {
      final m = MemoryStorage();
      final c = SpaceCatalog(m);
      final s = _app(c, m);
      await s.load();
      expect(s.noSpace, isTrue); // no Space yet: the first-run screen
      await s.createSpace(
        'First',
      ); // the first local Space becomes the user space
      final first = s.currentSpaceId!;
      expect(s.noSpace, isFalse);
      expect(s.currentSpaceName, 'First');
      expect(c.userSpaceId, first);
      await s.createSpace('Second');
      final second = s.currentSpaceId!;
      await s.addNote('x');
      expect(s.notes, isNotEmpty);
      await s.deleteSpace();
      expect(s.noSpace, isFalse);
      expect(s.currentSpaceName, 'First');
      expect(s.notes, isEmpty);
      expect(s.editable, isTrue);
      expect(m.keys.where((k) => k.startsWith('sp.$second.')), isEmpty);
      expect(c.userSpaceId, first);
      expect(
        c.spaces.map((e) => e.id),
        contains(first),
      ); // the user space stays
      expect(m.read('davdart.me.v1'), first);
      await s.deleteSpace(); // the user space is protected: no error, no change
      expect(s.currentSpaceName, 'First');
      expect(s.noSpace, isFalse);
      expect(c.spaces.map((e) => e.id), contains(first));
      await s.createSpace('Again');
      expect(s.currentSpaceName, 'Again');
    });

    test('signing in with no Spaces loads the account Spaces', () async {
      final client = MockClient((r) async {
        if (r.method == 'PROPFIND') {
          return http.Response(
            '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
            '<response><href>/dav/tm/</href><propstat><prop>'
            '<resourcetype><collection/></resourcetype></prop></propstat></response>'
            '<response><href>/dav/c/</href><propstat><prop>'
            '<displayname>Work</displayname>'
            '<resourcetype><collection/><C:calendar/></resourcetype>'
            '</prop></propstat></response></multistatus>',
            207,
          );
        }
        return http.Response('', 404);
      });
      final m = MemoryStorage();
      final c = SpaceCatalog(
        m,
        davBase: Uri.parse('https://fake.test/dav/'),
        httpClient: client,
      );
      final s = _app(c, m);
      await s.load();
      expect(s.noSpace, isTrue);
      await s.signIn('tm', 'pw');
      expect(s.noSpace, isFalse);
      expect(s.currentSpaceName, 'Work');
      expect(s.source, isNot(isA<EmptyNoteSource>()));
    });

    test('unsynced count warns about edits not saved', () async {
      final m = MemoryStorage();
      final c = SpaceCatalog(m);
      final s = _app(c, m);
      await s.createSpace('One');
      await s.addNote('n');
      expect(await s.unsyncedInCurrent(), 0);
    });
  });

  group('first-run screen', () {
    for (final size in const [
      Size(320, 700),
      Size(880, 900),
      Size(1280, 900),
    ]) {
      testWidgets('shows at $size without exceptions', (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final m = MemoryStorage();
        final s = _app(SpaceCatalog(m), m);
        await t.pumpWidget(DavdartApp(state: s));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Create your first workspace'), findsOneWidget);
        expect(find.byKey(const Key('first-run-new')), findsOneWidget);
        expect(find.byKey(const Key('first-run-sign-in')), findsOneWidget);
        // Every sidebar section builds with no Space.
        if (size.width >= 880) {
          for (final id in const [
            'rail-search',
            'rail-account',
            'rail-settings',
            'rail-notes',
          ]) {
            final f = find.byKey(Key(id));
            if (f.evaluate().isEmpty) continue;
            await t.tap(f);
            await t.pumpAndSettle();
            expect(t.takeException(), isNull, reason: id);
          }
          await t.tap(find.byKey(const Key('rail-account')));
          await t.pumpAndSettle();
          expect(find.text('New Workspace…'), findsOneWidget);
          expect(find.text('Delete this workspace…'), findsNothing);
          expect(t.takeException(), isNull);
        }
        // Create the first Space from the screen.
        await t.tap(find.byKey(const Key('first-run-new')));
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const Key('space-name')), 'Mine');
        await t.tap(find.byKey(const Key('space-create')));
        await t.pumpAndSettle();
        expect(s.currentSpaceName, 'Mine');
        expect(find.text('Create your first workspace'), findsNothing);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('deleting the open ordinary Space returns to the user space', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final m = MemoryStorage();
      final c = catalogWithPlanning(m, planningSeed: _Seed());
      final s = _app(c, m);
      await s.createSpace('Other');
      await s.load();
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('rail-account')));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete this workspace…'));
      await t.pumpAndSettle();
      expect(find.textContaining('never deleted'), findsOneWidget);
      await t.tap(find.byKey(const Key('space-delete')));
      await t.pumpAndSettle();
      expect(find.text('Create your first workspace'), findsNothing);
      expect(s.currentSpaceName, 'Planning');
      expect(s.noSpace, isFalse);
      expect(t.takeException(), isNull);
    });

    testWidgets('a signed-in user-space pair is listed under the username', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final client = MockClient((r) async {
        if (r.method == 'PROPFIND') {
          return http.Response(
            '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"/>',
            207,
          );
        }
        if (r.method == 'MKCALENDAR') return http.Response('', 201);
        if (r.method == 'PROPPATCH') {
          return http.Response(
            '<multistatus xmlns="DAV:"><response><propstat>'
            '<status>HTTP/1.1 200 OK</status></propstat></response></multistatus>',
            207,
          );
        }
        if (r.method == 'REPORT') {
          return http.Response('<multistatus xmlns="DAV:"/>', 207);
        }
        return http.Response('', 404);
      });
      final m = MemoryStorage();
      final c = SpaceCatalog(
        m,
        davBase: Uri.parse('https://fake.test/dav/'),
        httpClient: client,
      );
      final s = _app(c, m);
      await s.load();
      await s.signIn('tm', 'pw');
      final own = c.userSpaceInfo!;
      await s.switchSpace(own.id);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('rail-account')));
      await t.pumpAndSettle();

      expect(s.currentSpaceName, 'tm');
      // The user space is named in the rail and listed in Account.
      expect(find.byKey(Key('space-${own.id}')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
