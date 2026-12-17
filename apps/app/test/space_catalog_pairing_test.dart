import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _header =
    '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" '
    'xmlns:X="urn:davdart">';
const _journal =
    '<response><href>/dav/tm/abc/</href><propstat><prop>'
    '<displayname>Work</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
    '</C:supported-calendar-component-set>';
const _calendar =
    '<response><href>/dav/tm/abc-cal/</href><propstat><prop>'
    '<displayname>Work calendar</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VTODO"/>'
    '<C:comp name="VEVENT"/></C:supported-calendar-component-set>'
    '</prop></propstat></response>';

const _soloUserSpace =
    '<response><href>/dav/tm/solo/</href><propstat><prop>'
    '<displayname>Solo</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<X:me>1</X:me></prop></propstat></response>';

http.Client _server(String body) => MockClient((r) async {
  if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
    return http.Response(body, 207);
  }
  return http.Response('', 404);
});

SpaceCatalog _catalog(MemoryStorage storage, http.Client client) =>
    SpaceCatalog(
      storage,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: client,
    );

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
    const raw =
        '[{"id":"srv-journal","name":"Work","collection":"tm/journal/",'
        '"notes":false,"system":true}]';
    final storage = MemoryStorage()
      ..write('davdart.spaces.v1', raw)
      ..write('davdart.me.v1', 'srv-journal');
    final c = SpaceCatalog(storage);
    expect(c.workspaces, isEmpty);
    expect(c.spaces.single.calendar, isNull);
    c.select('srv-journal');
    expect(storage.read('davdart.spaces.v1'), raw);
  });

  test('sign-in folds a claimed calendar into one workspace', () async {
    final body =
        _header +
        _journal +
        '<X:calendar>abc-cal</X:calendar>'
            '</prop></propstat></response>' +
        _calendar +
        '</multistatus>';
    final c = _catalog(MemoryStorage(), _server(body));
    await c.signIn('tm', 'pw');

    expect(c.workspaces.map((s) => s.name), ['Work']);
    final work = c.workspaces.single;
    expect(work.collection, 'tm/abc/');
    expect(work.calendar, 'tm/abc-cal/');
    expect((work.notes, work.tasks, work.events), (true, true, true));
    expect(c.gone, isEmpty);
  });

  test('sign-in follows the server when the pairing changed', () async {
    final storage = MemoryStorage();
    storage.write(
      'davdart.spaces.v1',
      '[{"id":"srv-tm%2Fabc%2F","name":"Work",'
          '"collection":"tm/abc/","calendar":"tm/old-cal/"}]',
    );
    final body =
        _header +
        _journal +
        '</prop></propstat></response>' +
        _calendar +
        '</multistatus>';
    final c = _catalog(storage, _server(body));
    await c.signIn('tm', 'pw');

    expect(c.workspaces.map((s) => s.name), ['Work', 'Work calendar']);
    expect(c.workspaces.first.calendar, isNull);
    expect(c.workspaces.last.calendar, isNull);
  });

  test('refresh adopts a pairing that appears on the server', () async {
    final storage = MemoryStorage();
    storage.write(
      'davdart.spaces.v1',
      '[{"id":"srv-tm%2Fabc%2F","name":"Work",'
          '"collection":"tm/abc/","notes":false}]',
    );
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(
          '$_header$_journal<X:calendar>abc-cal</X:calendar>'
          '</prop></propstat></response>$_calendar$_soloUserSpace</multistatus>',
          207,
        );
      }
      return http.Response('', 404);
    });
    final c = _catalog(storage, client);
    c.account = const Account('tm', 'pw');

    await c.refresh();

    final work = c.workspaces.singleWhere((s) => s.collection == 'tm/abc/');
    expect(work.calendar, 'tm/abc-cal/');
    expect((work.notes, work.tasks, work.events), (true, true, true));
  });

  test('refresh follows a calendar re-pointed on the server', () async {
    final storage = MemoryStorage();
    storage.write(
      'davdart.spaces.v1',
      '[{"id":"srv-tm%2Fabc%2F","name":"Work",'
          '"collection":"tm/abc/","calendar":"tm/old-cal/"}]',
    );
    const newCal =
        '<response><href>/dav/tm/new-cal/</href><propstat><prop>'
        '<displayname>New calendar</displayname>'
        '<resourcetype><collection/><C:calendar/></resourcetype>'
        '<C:supported-calendar-component-set><C:comp name="VTODO"/>'
        '<C:comp name="VEVENT"/></C:supported-calendar-component-set>'
        '</prop></propstat></response>';
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(
          '$_header$_journal<X:calendar>new-cal</X:calendar>'
          '</prop></propstat></response>$newCal$_soloUserSpace</multistatus>',
          207,
        );
      }
      return http.Response('', 404);
    });
    final c = _catalog(storage, client);
    c.account = const Account('tm', 'pw');

    await c.refresh();

    final work = c.workspaces.singleWhere((s) => s.collection == 'tm/abc/');
    expect(work.calendar, 'tm/new-cal/');
  });

  test('refresh applies a changed component set', () async {
    final storage = MemoryStorage();
    storage.write(
      'davdart.spaces.v1',
      '[{"id":"srv-tm%2Fabc%2F","name":"Work",'
          '"collection":"tm/abc/","notes":false,"tasks":false,'
          '"events":false}]',
    );
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(
          '$_header<response><href>/dav/tm/abc/</href><propstat><prop>'
          '<displayname>Work</displayname>'
          '<resourcetype><collection/><C:calendar/></resourcetype>'
          '<C:supported-calendar-component-set><C:comp name="VTODO"/>'
          '</C:supported-calendar-component-set>'
          '</prop></propstat></response>$_soloUserSpace</multistatus>',
          207,
        );
      }
      return http.Response('', 404);
    });
    final c = _catalog(storage, client);
    c.account = const Account('tm', 'pw');

    await c.refresh();

    final work = c.workspaces.singleWhere((s) => s.collection == 'tm/abc/');
    expect((work.notes, work.tasks, work.events), (false, true, false));
  });

  test(
    'a paired workspace is not gone when only its calendar disappears',
    () async {
      var body =
          _header +
          _journal +
          '<X:calendar>abc-cal</X:calendar>'
              '</prop></propstat></response>' +
          _calendar +
          '</multistatus>';
      final client = MockClient((r) async {
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(body, 207);
        }
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);
      await c.signIn('tm', 'pw');
      final id = c.workspaces.single.id;

      body =
          _header +
          _journal +
          '<X:calendar>abc-cal</X:calendar>'
              '</prop></propstat></response>' +
          '</multistatus>';
      await c.refresh();

      // The journal is still on the server: never flagged or removable; the
      // missing calendar is a separate note.
      expect(c.gone, isEmpty);
      expect(c.calendarMissing, {id});
      expect(c.workspaces.single.calendar, 'tm/abc-cal/');
    },
  );

  test(
    'a calendar later claimed by another journal is absorbed, not gone',
    () async {
      final storage = MemoryStorage();
      storage.write(
        'davdart.spaces.v1',
        '[{"id":"srv-tm%2Fabc-cal%2F","name":"Calendar",'
            '"collection":"tm/abc-cal/"}]',
      );
      final body =
          '$_header$_journal<X:calendar>abc-cal</X:calendar>'
          '</prop></propstat></response>$_calendar</multistatus>';
      final c = _catalog(storage, _server(body));

      await c.signIn('tm', 'pw');

      // It still exists on the server as part of the journal's workspace.
      expect(c.gone, isEmpty);
      expect(c.absorbed.keys, {'srv-tm%2Fabc-cal%2F'});
      expect(c.workspaces.map((s) => s.name), contains('Calendar'));
    },
  );

  test('a paired catalog entry loads, saves and renames', () {
    final storage = MemoryStorage();
    storage.write(
      'davdart.spaces.v1',
      '[{"id":"srv-journal","name":"Work",'
          '"collection":"tm/journal/","calendar":"tm/journal-cal/"}]',
    );
    final c = SpaceCatalog(storage);
    expect(c.workspaces.single.calendar, 'tm/journal-cal/');
    c.select(c.workspaces.single.id);
    expect(
      storage.read('davdart.spaces.v1'),
      contains('"calendar":"tm/journal-cal/"'),
    );
    c.spaces[0] = c.workspaces.single.renamed('Studio');
    c.select(c.workspaces.single.id);
    final saved = storage.read('davdart.spaces.v1')!;
    expect(saved, contains('"name":"Studio"'));
    expect(saved, contains('"calendar":"tm/journal-cal/"'));
  });
}
