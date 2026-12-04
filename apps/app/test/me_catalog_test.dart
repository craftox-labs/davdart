import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'catalog_helper.dart';

const _okPatch =
    '<multistatus xmlns="DAV:"><response><propstat>'
    '<status>HTTP/1.1 200 OK</status></propstat></response></multistatus>';

String _listing(String entries) =>
    '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" '
    'xmlns:X="urn:davdart">$entries</multistatus>';

String _journal(String id, String name, {String? pairing, bool me = false}) =>
    '<response><href>/dav/tm/$id/</href><propstat><prop>'
    '<displayname>$name</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
    '</C:supported-calendar-component-set>'
    '${pairing == null ? '' : '<X:calendar>$pairing</X:calendar>'}'
    '${me ? '<X:me>1</X:me>' : ''}'
    '</prop></propstat></response>';

String _calendar(String id, String name) =>
    '<response><href>/dav/tm/$id/</href><propstat><prop>'
    '<displayname>$name</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VTODO"/>'
    '<C:comp name="VEVENT"/></C:supported-calendar-component-set>'
    '</prop></propstat></response>';

SpaceCatalog _catalog(MemoryStorage storage, http.Client client) =>
    catalogWithPlanning(
      storage,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: client,
    );

void main() {
  test(
    'a flagged paired journal becomes Me without creating anything',
    () async {
      final body = _listing(
        _journal('me', 'Me', pairing: 'me-cal', me: true) +
            _calendar('me-cal', 'Me calendar'),
      );
      final methods = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(body, 207);
        }
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);

      await c.signIn('tm', 'pw');

      final me = c.meInfo;
      expect(me, isNotNull);
      expect(me!.name, 'Me');
      expect(me.collection, 'tm/me/');
      expect(me.calendar, 'tm/me-cal/');
      expect(me.hidden, isFalse);
      expect(methods.where((m) => m.startsWith('MKCALENDAR')), isEmpty);

      // The old local fallback is an ordinary Space now.
      c.select(me.id);
      c.setHidden(SpaceCatalog.planningId, hidden: true);
      expect(
        c.spaces.firstWhere((s) => s.id == SpaceCatalog.planningId).hidden,
        isTrue,
      );
      // The discovered Me keeps the protections it had as a local fallback.
      c.setHidden(me.id, hidden: true);
      expect(me.hidden, isFalse);
      expect(await c.remove(me.id), isFalse);
      expect(await c.deleteOnServer(me.id, confirmName: 'Me'), isNotNull);
    },
  );

  test(
    'an account without a flagged collection creates the pair once',
    () async {
      final methods = <String>[];
      final patches = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(_listing(''), 207);
        }
        if (r.method == 'MKCALENDAR') return http.Response('', 201);
        if (r.method == 'PROPPATCH') {
          patches.add(r.body);
          return http.Response(_okPatch, 207);
        }
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);

      await c.signIn('tm', 'pw');

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), [
        'MKCALENDAR /dav/tm/me/',
        'MKCALENDAR /dav/tm/me-cal/',
      ]);
      expect(patches.join(), contains('<x:calendar>me-cal</x:calendar>'));
      expect(patches.join(), contains('<x:me>1</x:me>'));
      expect(c.meInfo!.collection, 'tm/me/');
      expect(c.meInfo!.calendar, 'tm/me-cal/');
      expect(c.meInfo!.name, 'Me');

      final made = methods.where((m) => m.startsWith('MKCALENDAR')).length;
      await c.refresh();
      expect(methods.where((m) => m.startsWith('MKCALENDAR')), hasLength(made));
      expect(c.meInfo!.collection, 'tm/me/');
    },
  );

  test('an already existing pair is found, not duplicated', () async {
    final methods = <String>[];
    final client = MockClient((r) async {
      methods.add('${r.method} ${r.url.path}');
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(_listing(_journal('work', 'Work')), 207);
      }
      if (r.method == 'MKCALENDAR') return http.Response('', 405);
      if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
      return http.Response('', 404);
    });
    final c = _catalog(MemoryStorage(), client);

    await c.signIn('tm', 'pw');

    expect(methods.where((m) => m.startsWith('MKCALENDAR')), hasLength(2));
    expect(methods.where((m) => m.startsWith('DELETE')), isEmpty);
    expect(c.meInfo!.collection, 'tm/me/');
    expect(c.meInfo!.calendar, 'tm/me-cal/');
  });

  test(
    'a marked but unpaired collection is not replaced by a new pair',
    () async {
      final methods = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(
            _listing(_journal('solo', 'Solo', me: true)),
            207,
          );
        }
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);

      await c.signIn('tm', 'pw');

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), isEmpty);
      expect(c.meId, SpaceCatalog.planningId);
    },
  );

  test('several flagged journals use the first path', () async {
    final body = _listing(
      _journal('b', 'B', pairing: 'b-cal', me: true) +
          _calendar('b-cal', 'B calendar') +
          _journal('a', 'A', pairing: 'a-cal', me: true) +
          _calendar('a-cal', 'A calendar'),
    );
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(body, 207);
      }
      return http.Response('', 404);
    });
    final c = _catalog(MemoryStorage(), client);

    await c.signIn('tm', 'pw');

    expect(c.meInfo!.collection, 'tm/a/');
  });

  test('signing out restores the local default as Me', () async {
    final storage = MemoryStorage();
    final body = _listing(
      _journal('me', 'Me', pairing: 'me-cal', me: true) +
          _calendar('me-cal', 'Me calendar'),
    );
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(body, 207);
      }
      return http.Response('', 404);
    });
    final c = _catalog(storage, client);
    await c.signIn('tm', 'pw');
    final serverMe = c.meId;
    expect(serverMe, isNot(SpaceCatalog.planningId));

    c.signOut();

    expect(c.meId, SpaceCatalog.planningId);
    expect(storage.read('davdart.me.v1'), SpaceCatalog.planningId);
    c.select(SpaceCatalog.planningId);
    c.setHidden(serverMe!, hidden: true);
    expect(c.spaces.firstWhere((s) => s.id == serverMe).hidden, isTrue);
  });
}
