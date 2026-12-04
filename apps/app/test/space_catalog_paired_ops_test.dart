import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _okPatch =
    '<multistatus xmlns="DAV:"><response><propstat>'
    '<status>HTTP/1.1 200 OK</status></propstat></response></multistatus>';
const _emptyReport = '<multistatus xmlns="DAV:"/>';
const _listing =
    '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" '
    'xmlns:X="urn:davdart">'
    '<response><href>/dav/tm/abc/</href><propstat><prop>'
    '<displayname>Work</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<X:calendar>abc-cal</X:calendar></prop></propstat></response>'
    '<response><href>/dav/tm/abc-cal/</href><propstat><prop>'
    '<displayname>Work calendar</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '</prop></propstat></response></multistatus>';

SpaceCatalog catalog(http.Client client) => SpaceCatalog(
  MemoryStorage(),
  davBase: Uri.parse('https://fake.test/dav/'),
  httpClient: client,
  backupDir: '/tmp/davdart-test',
);

void main() {
  test(
    'creating a paired workspace writes both collections and the pairing',
    () async {
      final log = <String>[];
      final patches = <String>[];
      final client = MockClient((r) async {
        log.add('${r.method} ${r.url.path}');
        if (r.method == 'MKCALENDAR') return http.Response('', 201);
        if (r.method == 'PROPPATCH') {
          patches.add(r.body);
          return http.Response(_okPatch, 207);
        }
        return http.Response('', 404);
      });
      final c = catalog(client)..account = const Account('tm', 'pw');

      final info = await c.addOnServer('Work');

      expect(log.where((l) => l.startsWith('MKCALENDAR')), hasLength(2));
      expect(
        log.any(
          (l) => l.startsWith('MKCALENDAR /dav/tm/') && l.contains('-cal/'),
        ),
        isTrue,
      );
      expect(patches, hasLength(1));
      expect(patches.single, contains('<x:calendar>'));
      expect(info.calendar, isNotNull);
      expect(info.calendar, endsWith('-cal/'));
      expect(c.spaces.single.calendar, info.calendar);
    },
  );

  test('a failed pairing rolls both new collections back', () async {
    final log = <String>[];
    final client = MockClient((r) async {
      log.add('${r.method} ${r.url.path}');
      if (r.method == 'MKCALENDAR') return http.Response('', 201);
      if (r.method == 'PROPPATCH') {
        return http.Response(
          '<multistatus xmlns="DAV:"><response><propstat>'
          '<status>HTTP/1.1 403 Forbidden</status></propstat></response>'
          '</multistatus>',
          207,
        );
      }
      if (r.method == 'DELETE') return http.Response('', 204);
      return http.Response('', 404);
    });
    final c = catalog(client)..account = const Account('tm', 'pw');

    await expectLater(c.addOnServer('Work'), throwsA(isA<CalDavException>()));

    expect(log.where((l) => l.startsWith('MKCALENDAR')), hasLength(2));
    expect(log.where((l) => l.startsWith('DELETE')), hasLength(2));
    expect(c.spaces, isEmpty);
  });

  test('renaming changes both display names and keeps the pairing', () async {
    final patches = <({String path, String body})>[];
    final client = MockClient((r) async {
      if (r.method == 'PROPPATCH') {
        patches.add((path: r.url.path, body: r.body));
        return http.Response(_okPatch, 207);
      }
      return http.Response('', 404);
    });
    final c = catalog(client)..account = const Account('tm', 'pw');
    c.spaces.add(
      SpaceInfo(
        'srv-abc',
        'Work',
        collection: 'tm/abc/',
        calendar: 'tm/abc-cal/',
      ),
    );

    expect(await c.renameSpace('srv-abc', 'Studio'), isNull);

    expect(patches.map((p) => p.path), ['/dav/tm/abc-cal/', '/dav/tm/abc/']);
    expect(patches.first.body, contains('Studio calendar'));
    expect(patches.last.body, contains('Studio'));
    expect(c.spaces.single.calendar, 'tm/abc-cal/');
  });

  test(
    'deleting a paired workspace removes the calendar and the journal',
    () async {
      final log = <String>[];
      final client = MockClient((r) async {
        log.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(_listing, 207);
        }
        if (r.method == 'REPORT') return http.Response(_emptyReport, 207);
        if (r.method == 'DELETE') return http.Response('', 204);
        return http.Response('', 404);
      });
      final c = catalog(client)..account = const Account('tm', 'pw');
      c.spaces.add(
        SpaceInfo(
          'srv-abc',
          'Work',
          collection: 'tm/abc/',
          calendar: 'tm/abc-cal/',
        ),
      );

      expect(
        await c.deleteOnServer(
          'srv-abc',
          confirmName: 'Work',
          keepBackup: false,
        ),
        isNull,
      );

      expect(log.where((l) => l.startsWith('DELETE')), [
        'DELETE /dav/tm/abc-cal/',
        'DELETE /dav/tm/abc/',
      ]);
    },
  );

  test('a calendar-only Space stays a single unpaired collection', () async {
    final log = <String>[];
    final client = MockClient((r) async {
      log.add('${r.method} ${r.url.path}');
      return http.Response('', r.method == 'MKCALENDAR' ? 201 : 404);
    });
    final c = catalog(client)..account = const Account('tm', 'pw');

    final info = await c.addOnServer('Cal', notes: false);

    expect(info.calendar, isNull);
    expect(log.where((l) => l.startsWith('MKCALENDAR')), hasLength(1));
    expect(log.where((l) => l.startsWith('PROPPATCH')), isEmpty);
  });
}
