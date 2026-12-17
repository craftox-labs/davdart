import 'dart:convert';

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
      expect(c.workspaces.single.calendar, info.calendar);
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
    expect(c.workspaces, isEmpty);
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
    expect(c.workspaces.single.calendar, 'tm/abc-cal/');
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

      // Both halves are prepared, backed up and signature-checked first.
      // The calendar is deleted before the journal so a failed journal
      // delete leaves a retryable dangling pairing, never an orphan calendar.
      expect(log.where((l) => l.startsWith('DELETE')), [
        'DELETE /dav/tm/abc-cal/',
        'DELETE /dav/tm/abc/',
      ]);
    },
  );

  test(
    'a refused paired delete leaves both collections on the server',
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

      final err = await c.deleteOnServer(
        'srv-abc',
        confirmName: 'Wrong',
        keepBackup: false,
      );

      expect(err, contains('confirmation'));
      expect(log.where((l) => l.startsWith('DELETE')), isEmpty);
    },
  );

  test('the delete dialog counts items in both halves of a pair', () async {
    const esc = HtmlEscape(HtmlEscapeMode.element);
    final note = serializeNote(Note(uid: 'n', summary: 'Note'));
    final task = serializeTask(Task(uid: 't', summary: 'Task'));
    String resource(String name, String ics) =>
        '<response><href>/dav/tm/abc/$name.ics</href><propstat><prop>'
        '<getetag>"e1"</getetag>'
        '<C:calendar-data>${esc.convert(ics)}</C:calendar-data>'
        '</prop><status>HTTP/1.1 200 OK</status></propstat></response>';
    String report(String body) =>
        '<multistatus xmlns="DAV:" '
        'xmlns:C="urn:ietf:params:xml:ns:caldav">$body</multistatus>';
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(_listing, 207);
      }
      if (r.method == 'REPORT') {
        final comp = r.url.path.endsWith('abc/') ? 'VJOURNAL' : 'VTODO';
        final body = r.body.contains(comp)
            ? resource(
                comp == 'VJOURNAL' ? 'n' : 't',
                comp == 'VJOURNAL' ? note : task,
              )
            : '';
        return http.Response(report(body), 207);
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

    final info = await c.serverCollection('srv-abc');

    expect(info.name, 'Work');
    expect(info.items, 2);
  });

  test('a calendar claimed by another workspace is never deleted', () async {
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
    c.add(
      'My workspace',
    ); // The user space is protected, but its path still counts as a conflict.
    c.spaces.add(SpaceInfo('srv-other', 'Other', collection: 'tm/abc-cal/'));
    c.spaces.add(
      SpaceInfo(
        'srv-abc',
        'Work',
        collection: 'tm/abc/',
        calendar: 'tm/abc-cal/',
      ),
    );

    final err = await c.deleteOnServer(
      'srv-abc',
      confirmName: 'Work',
      keepBackup: false,
    );

    expect(err, contains('Other'));
    expect(log.where((l) => l.startsWith('DELETE')), isEmpty);
  });

  test('a calendar shared with the user space is never renamed', () async {
    final patches = <String>[];
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(_listing, 207);
      }
      if (r.method == 'PROPPATCH') {
        patches.add(r.url.path);
        return http.Response(_okPatch, 207);
      }
      return http.Response('', 404);
    });
    final c = catalog(client)..account = const Account('tm', 'pw');
    final own = c.add('My workspace');
    c.spaces[0] = SpaceInfo(
      own.id,
      own.name,
      collection: 'tm/mine/',
      calendar: 'tm/abc-cal/',
    );
    c.spaces.add(
      SpaceInfo(
        'srv-abc',
        'Work',
        collection: 'tm/abc/',
        calendar: 'tm/abc-cal/',
      ),
    );

    final err = await c.renameSpace('srv-abc', 'Studio');

    expect(err, contains('My workspace'));
    expect(patches, isEmpty);
    expect(c.workspaces.last.name, 'Work');
  });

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
