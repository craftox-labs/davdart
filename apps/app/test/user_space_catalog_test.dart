import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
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

String _journal(
  String id,
  String name, {
  String? pairing,
  String? owner,
  bool legacy = false,
}) =>
    '<response><href>/dav/tm/$id/</href><propstat><prop>'
    '<displayname>$name</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
    '</C:supported-calendar-component-set>'
    '${pairing == null ? '' : '<X:calendar>$pairing</X:calendar>'}'
    '${owner == null ? '' : '<X:user>$owner</X:user>'}'
    '${legacy ? '<X:me>1</X:me>' : ''}'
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
    'a flagged paired journal becomes the user space without creating anything',
    () async {
      final body = _listing(
        _journal('mine', 'Mine', pairing: 'mine-cal', owner: 'tm') +
            _calendar('mine-cal', 'Mine calendar'),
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

      final own = c.userSpaceInfo;
      expect(own, isNotNull);
      expect(own!.name, 'Mine');
      expect(own.collection, 'tm/mine/');
      expect(own.calendar, 'tm/mine-cal/');
      expect(own.hidden, isFalse);
      expect(methods.where((m) => m.startsWith('MKCALENDAR')), isEmpty);

      // The old local fallback is an ordinary Space now.
      c.select(own.id);
      c.setHidden(SpaceCatalog.planningId, hidden: true);
      expect(
        c.spaces.firstWhere((s) => s.id == SpaceCatalog.planningId).hidden,
        isTrue,
      );
      // The discovered user space keeps the protections it had as a local fallback.
      c.setHidden(own.id, hidden: true);
      expect(own.hidden, isFalse);
      expect(await c.remove(own.id), isFalse);
      expect(await c.deleteOnServer(own.id, confirmName: 'Mine'), isNotNull);
    },
  );

  test('a legacy me marker still adopts the flagged journal', () async {
    final body = _listing(
      _journal('mine', 'Mine', pairing: 'mine-cal', legacy: true) +
          _calendar('mine-cal', 'Mine calendar'),
    );
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(body, 207);
      }
      return http.Response('', 404);
    });
    final c = _catalog(MemoryStorage(), client);

    await c.signIn('tm', 'pw');

    expect(c.userSpaceInfo!.collection, 'tm/mine/');
  });

  test(
    'an account without a flagged collection creates the pair once',
    () async {
      final methods = <String>[];
      final patches = <String>[];
      final mkBodies = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(_listing(''), 207);
        }
        if (r.method == 'MKCALENDAR') {
          mkBodies.add(r.body);
          return http.Response('', 201);
        }
        if (r.method == 'PROPPATCH') {
          patches.add(r.body);
          return http.Response(_okPatch, 207);
        }
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);

      await c.signIn('tm', 'pw');

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), [
        'MKCALENDAR /dav/tm/tm/',
        'MKCALENDAR /dav/tm/tm-cal/',
      ]);
      expect(mkBodies.first, contains('<d:displayname>tm</d:displayname>'));
      expect(
        mkBodies.last,
        contains('<d:displayname>tm calendar</d:displayname>'),
      );
      expect(patches.join(), contains('<x:calendar>tm-cal</x:calendar>'));
      expect(patches.join(), contains('<x:user>tm</x:user>'));
      expect(c.userSpaceInfo!.collection, 'tm/tm/');
      expect(c.userSpaceInfo!.calendar, 'tm/tm-cal/');
      expect(c.userSpaceInfo!.name, 'tm');

      final made = methods.where((m) => m.startsWith('MKCALENDAR')).length;
      await c.refresh();
      expect(methods.where((m) => m.startsWith('MKCALENDAR')), hasLength(made));
      expect(c.userSpaceInfo!.collection, 'tm/tm/');
    },
  );

  test(
    'a login with capitals and punctuation gives a safe lower-case id',
    () async {
      final methods = <String>[];
      final mkBodies = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND') return http.Response(_listing(''), 207);
        if (r.method == 'MKCALENDAR') {
          mkBodies.add(r.body);
          return http.Response('', 201);
        }
        if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);

      await c.signIn('TM User', 'pw');

      final made = methods.where((m) => m.startsWith('MKCALENDAR')).toList();
      expect(made.first, contains('/tm-user/'));
      expect(made.last, contains('/tm-user-cal/'));
      expect(
        mkBodies.first,
        contains('<d:displayname>TM User</d:displayname>'),
      );
      expect(
        mkBodies.last,
        contains('<d:displayname>TM User calendar</d:displayname>'),
      );
      expect(c.userSpaceInfo!.name, 'TM User');
      expect(c.userSpaceInfo!.collection, endsWith('tm-user/'));
    },
  );

  test(
    'an unflagged pair keeps its name and the user-space pair gets a suffix',
    () async {
      final methods = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(
            _listing(
              _journal('tm', 'tm', pairing: 'tm-cal') +
                  _calendar('tm-cal', 'tm calendar'),
            ),
            207,
          );
        }
        if (r.method == 'MKCALENDAR') return http.Response('', 201);
        if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);

      await c.signIn('tm', 'pw');

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), [
        'MKCALENDAR /dav/tm/tm-me/',
        'MKCALENDAR /dav/tm/tm-me-cal/',
      ]);
      expect(methods.where((m) => m == 'PROPPATCH /dav/tm/tm/'), isEmpty);
      expect(methods.where((m) => m.startsWith('DELETE')), isEmpty);
      expect(c.userSpaceInfo!.collection, 'tm/tm-me/');
      expect(c.userSpaceInfo!.calendar, 'tm/tm-me-cal/');
      expect(c.spaces.map((s) => s.collection), contains('tm/tm/'));
    },
  );

  test('a calendar name in use only moves the new calendar', () async {
    final methods = <String>[];
    final client = MockClient((r) async {
      methods.add('${r.method} ${r.url.path}');
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(_listing(_calendar('tm-cal', 'tm calendar')), 207);
      }
      if (r.method == 'MKCALENDAR') return http.Response('', 201);
      if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
      return http.Response('', 404);
    });
    final c = _catalog(MemoryStorage(), client);

    await c.signIn('tm', 'pw');

    expect(methods.where((m) => m.startsWith('MKCALENDAR')), [
      'MKCALENDAR /dav/tm/tm/',
      'MKCALENDAR /dav/tm/tm-me-cal/',
    ]);
    expect(c.userSpaceInfo!.collection, 'tm/tm/');
    expect(c.userSpaceInfo!.calendar, 'tm/tm-me-cal/');
  });

  test(
    'a marked but unpaired collection is not replaced by a new pair',
    () async {
      final methods = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(
            _listing(_journal('solo', 'Solo', owner: 'tm')),
            207,
          );
        }
        return http.Response('', 404);
      });
      final c = _catalog(MemoryStorage(), client);

      await c.signIn('tm', 'pw');

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), isEmpty);
      expect(c.userSpaceId, SpaceCatalog.planningId);
    },
  );

  test('several flagged journals use the first path', () async {
    final body = _listing(
      _journal('b', 'B', pairing: 'b-cal', owner: 'tm') +
          _calendar('b-cal', 'B calendar') +
          _journal('a', 'A', pairing: 'a-cal', owner: 'tm') +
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

    expect(c.userSpaceInfo!.collection, 'tm/a/');
  });

  test(
    'a user-space journal deleted elsewhere is recreated as the user space',
    () async {
      var body = _listing(
        _journal('tm', 'tm', pairing: 'tm-cal', owner: 'tm') +
            _calendar('tm-cal', 'tm calendar'),
      );
      final methods = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(body, 207);
        }
        if (r.method == 'MKCALENDAR') return http.Response('', 201);
        if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
        return http.Response('', 404);
      });
      final storage = MemoryStorage();
      final c = _catalog(storage, client);
      await c.signIn('tm', 'pw');
      final old = c.userSpaceInfo!;
      expect(old.collection, 'tm/tm/');
      storage.write('sp.${old.id}.davdart.space.v1', 'local note');

      // Another client deleted both halves; discovery no longer sees them,
      // but does see another collection (an empty listing is untrusted).
      body = _listing(_journal('work', 'Work'));
      await c.refresh();

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), [
        'MKCALENDAR /dav/tm/tm/',
        'MKCALENDAR /dav/tm/tm-cal/',
      ]);
      final again = c.userSpaceInfo;
      expect(again, isNotNull);
      expect(again!.id, old.id);
      expect(again.collection, 'tm/tm/');
      expect(again.calendar, 'tm/tm-cal/');
      expect(storage.read('sp.${old.id}.davdart.space.v1'), 'local note');
      expect(c.gone, isEmpty);
    },
  );

  test(
    'a failed user-space recovery keeps the stale Space and its local data',
    () async {
      var body = _listing(
        _journal('tm', 'tm', pairing: 'tm-cal', owner: 'tm') +
            _calendar('tm-cal', 'tm calendar'),
      );
      var allowCreate = true;
      final methods = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(body, 207);
        }
        if (r.method == 'MKCALENDAR') {
          return http.Response('', allowCreate ? 201 : 403);
        }
        if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
        return http.Response('', 404);
      });
      final storage = MemoryStorage();
      final c = _catalog(storage, client);
      await c.signIn('tm', 'pw');
      final old = c.userSpaceInfo!;
      storage.write('sp.${old.id}.davdart.space.v1', 'local note');

      allowCreate = false;
      body = _listing(_journal('work', 'Work'));
      await c.refresh();

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), isNotEmpty);
      expect(c.spaces.any((s) => s.id == old.id), isTrue);
      expect(storage.read('sp.${old.id}.davdart.space.v1'), 'local note');
      expect(c.gone, contains(old.id));
      expect(c.userSpaceId, isNot(old.id));
      expect(c.userSpaceIssue, contains('own workspace'));
    },
  );

  test('a failed user-space creation is not retried by an automatic refresh '
      'for a few minutes', () async {
    var now = DateTime(2026, 12, 4, 10);
    var creates = 0;
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(_listing(_journal('work', 'Work')), 207);
      }
      if (r.method == 'MKCALENDAR') {
        creates++;
        return http.Response('', 403);
      }
      return http.Response('', 404);
    });
    final c = SpaceCatalog(
      MemoryStorage(),
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: client,
      clock: () => now,
    );
    await c.signIn('tm', 'pw');
    expect(creates, 1);

    now = now.add(const Duration(minutes: 1));
    await c.refresh();
    expect(creates, 1);
    expect(c.userSpaceIssue, contains('own workspace'));

    await c.refresh(force: true);
    expect(creates, 2);

    now = now.add(
      SpaceCatalog.userSpaceRetryAfter + const Duration(seconds: 1),
    );
    await c.refresh();
    expect(creates, 3);
  });

  test(
    'a recreated user-space pair makes the next sync resend local items',
    () async {
      var body = _listing(
        _journal('tm', 'tm', pairing: 'tm-cal', owner: 'tm') +
            _calendar('tm-cal', 'tm calendar'),
      );
      final client = MockClient((r) async {
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(body, 207);
        }
        if (r.method == 'MKCALENDAR') return http.Response('', 201);
        if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
        return http.Response('', 404);
      });
      final storage = MemoryStorage();
      final c = _catalog(storage, client);
      await c.signIn('tm', 'pw');
      final old = c.userSpaceInfo!;
      String resync() =>
          storage.read('sp.${old.id}.${SpaceNoteSource.resyncKey}') ?? '';
      expect(resync(), isEmpty);

      body = _listing(_journal('work', 'Work'));
      await c.refresh();

      expect(resync(), isNotEmpty);
    },
  );

  test(
    'a failed user-space creation is reported and never locks a server Space',
    () async {
      final methods = <String>[];
      final client = MockClient((r) async {
        methods.add('${r.method} ${r.url.path}');
        if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
          return http.Response(
            _listing(
              _journal('work', 'Work', pairing: 'work-cal') +
                  _calendar('work-cal', 'Work calendar'),
            ),
            207,
          );
        }
        if (r.method == 'MKCALENDAR') return http.Response('', 403);
        if (r.method == 'PROPPATCH') return http.Response(_okPatch, 207);
        return http.Response('', 404);
      });
      final storage = MemoryStorage();
      final c = SpaceCatalog(
        storage,
        davBase: Uri.parse('https://fake.test/dav/'),
        httpClient: client,
      );

      await c.signIn('tm', 'pw');

      expect(methods.where((m) => m.startsWith('MKCALENDAR')), isNotEmpty);
      expect(c.userSpaceId, isNull);
      expect(storage.read('davdart.me.v1'), '');
      expect(c.userSpaceIssue, contains('own workspace'));

      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.signIn('tm', 'pw');
      expect(s.syncMessage, contains('own workspace'));
    },
  );

  test('signing out restores the local default as the user space', () async {
    final storage = MemoryStorage();
    final body = _listing(
      _journal('mine', 'Mine', pairing: 'mine-cal', owner: 'tm') +
          _calendar('mine-cal', 'Mine calendar'),
    );
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
        return http.Response(body, 207);
      }
      return http.Response('', 404);
    });
    final c = _catalog(storage, client);
    await c.signIn('tm', 'pw');
    final serverUserSpace = c.userSpaceId;
    expect(serverUserSpace, isNot(SpaceCatalog.planningId));

    c.signOut();

    expect(c.userSpaceId, SpaceCatalog.planningId);
    expect(storage.read('davdart.me.v1'), SpaceCatalog.planningId);
    c.select(SpaceCatalog.planningId);
    c.setHidden(serverUserSpace!, hidden: true);
    expect(c.spaces.firstWhere((s) => s.id == serverUserSpace).hidden, isTrue);
  });
}
