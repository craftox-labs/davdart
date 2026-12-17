import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/workspace_avatar.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A server whose Bot collection can be taken away.
class _Server {
  bool bot = true;
  bool down = false;
  bool botReport404 = false;
  bool paired = false; // Notes is paired with the Cal calendar
  bool calExists = true;
  bool calReport404 = false;
  bool newcomer = false; // a collection created elsewhere since sign-in
  bool wiped = false; // only a brand-new collection is listed
  bool truncated = false; // the home's own response says 507
  bool partial = false; // Bot answers 403 instead of being listed
  late final http.Client client = MockClient((r) async {
    if (down) return http.Response('', 401);
    if ((botReport404 || !bot) && r.url.path.startsWith('/dav/tm/bot/')) {
      return http.Response('', 404);
    }
    if ((calReport404 || !calExists) &&
        r.url.path.startsWith('/dav/tm/cal/') &&
        r.method != 'PROPFIND') {
      return http.Response('', 404);
    }
    if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
      String coll(String path, String name, {String extra = ''}) =>
          '<response><href>$path</href><propstat><prop>'
          '<displayname>$name</displayname>$extra'
          '<resourcetype><collection/><C:calendar/></resourcetype>'
          '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
          '<C:comp name="VTODO"/><C:comp name="VEVENT"/>'
          '</C:supported-calendar-component-set></prop></propstat></response>';
      return http.Response(
        '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
        '<response><href>/dav/tm/</href><propstat><prop>'
        '<resourcetype><collection/></resourcetype></prop></propstat>'
        '${truncated ? '<status>HTTP/1.1 507 Insufficient Storage</status>' : ''}'
        '</response>${wiped ? coll('/dav/tm/fresh/', 'Fresh') : ''}'
        '${wiped ? '' : coll('/dav/tm/notes/', 'Notes', extra: paired ? '<x:calendar xmlns:x="urn:davdart">cal</x:calendar>' : '')}'
        '${paired && calExists ? coll('/dav/tm/cal/', 'Cal') : ''}'
        '${newcomer ? coll('/dav/tm/new/', 'Personal') : ''}'
        '${bot && !wiped ? coll('/dav/tm/bot/', 'Bot') : ''}'
        '${partial ? '<response><href>/dav/tm/bot/</href><propstat><prop/><status>HTTP/1.1 403 Forbidden</status></propstat></response>' : ''}'
        '</multistatus>',
        207,
      );
    }
    if (r.method == 'REPORT') {
      return http.Response(
        '<multistatus xmlns="DAV:"><sync-token>t1</sync-token></multistatus>',
        207,
      );
    }
    return http.Response('', 404);
  });
}

Future<(AppState, SpaceCatalog, _Server)> _open([MemoryStorage? mem]) async {
  final server = _Server();
  final m = mem ?? MemoryStorage();
  final c = SpaceCatalog(
    m,
    davBase: Uri.parse('https://fake.test/dav/'),
    httpClient: server.client,
  );
  await c.signIn('tm', 'pw');
  final s = AppState(c.sourceFor(c.current!), prefs: m, catalog: c);
  await s.load();
  await s.discovery;
  return (s, c, server);
}

void main() {
  testWidgets('clickItemIn with the empty Space tag opens in the open Space', (
    t,
  ) async {
    final space = Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore());
    final src = SpaceNoteSource(space, seed: _NoNotes());
    await t.runAsync(
      () => src.saveEvent(
        Event(uid: 'e1', summary: 'E', dtstart: ICalDate.date(2026, 12, 20)),
      ),
    );
    final s = AppState(src, prefs: MemoryStorage());
    await t.runAsync(s.load);
    await t.runAsync(() => s.clickItemIn('', 'e1', event: true));
    expect(s.peekUid == 'e1' || s.mainEventUid == 'e1', isTrue);
  });

  test('a collection created elsewhere is found on load, no Refresh', () async {
    final (s, c, server) = await _open();
    server.newcomer = true;
    // A fresh app start: its first load looks, a later one waits its turn.
    final s2 = AppState(
      c.sourceFor(c.current!),
      prefs: MemoryStorage(),
      catalog: c,
    );
    await s2.load();
    await s2.discovery;
    await s2.refreshOtherSpaces(only: <String>{});
    final fresh = c.spaces.firstWhere((e) => e.name == 'Personal');
    expect(s2.snapshotOf(fresh.id), isNotNull);
  });

  test('discovery racing a Refresh adds the collection once', () async {
    final (_, c, server) = await _open();
    server.newcomer = true;
    await Future.wait([c.discover(), c.refresh()]);
    expect(c.spaces.where((e) => e.collection == 'tm/new/'), hasLength(1));
  });

  test('discovery that meets a sign-out adds nothing', () async {
    final (_, c, server) = await _open();
    server.newcomer = true;
    final found = c.discover();
    c.signOut();
    await found;
    expect(c.spaces.any((e) => e.collection == 'tm/new/'), isFalse);
  });

  test('discovery never changes the open workspace', () async {
    final (_, c, server) = await _open();
    server.newcomer = true;
    c.current = null;
    await c.discover();
    expect(c.current, isNull);
  });

  test('automatic discovery does not bring back a removed workspace', () async {
    final (s, c, server) = await _open();
    server.newcomer = true;
    await s.refreshSpaces();
    final fresh = c.spaces.firstWhere((e) => e.name == 'Personal');
    await s.removeSpace(fresh.id);
    await c.discover();
    bool back() => c.spaces.any((e) => e.collection == fresh.collection);
    expect(back(), isFalse);
    await s.refreshSpaces();
    expect(back(), isTrue);
  });

  test(
    'a collection created elsewhere is loaded as a snapshot on Refresh',
    () async {
      final (s, c, server) = await _open();
      server.newcomer = true;
      await s.refreshSpaces();
      // Refresh starts the new Space's first read; an empty pass waits for it.
      await s.refreshOtherSpaces(only: <String>{});
      final fresh = c.spaces.firstWhere((e) => e.name == 'Personal');
      expect(s.snapshotOf(fresh.id), isNotNull);
    },
  );

  test(
    'Refresh reports up to date, then the workspace no longer there',
    () async {
      final (s, c, server) = await _open();
      await s.refreshSpaces();
      expect(s.spacesResult, startsWith('Up to date'));
      expect(s.refreshingSpaces, isFalse);
      server.bot = false;
      await s.refreshSpaces();
      expect(s.spacesResult, contains('1 no longer on the server'));
      final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
      expect(c.gone, contains(bot.id));
      // The workspace and its local copy stay until the user removes it.
      expect(c.spaces.any((e) => e.id == bot.id), isTrue);
    },
  );

  test('a hand-connected workspace is flagged too, and it persists', () async {
    final m = MemoryStorage();
    final (s, c, server) = await _open(m);
    final hand = c.add('Hand');
    m.write(
      'sp.${hand.id}.${SpaceNoteSource.loginKey}',
      '{"path":"tm/ghost/","user":"tm"}',
    );
    await s.refreshSpaces();
    expect(c.gone, contains(hand.id));
    // Restart: the flag is still there, before any new discovery.
    final again = SpaceCatalog(
      m,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: server.client,
    );
    expect(again.gone, contains(hand.id));
    // A local workspace with no server path is never flagged.
    final local = c.add('Local');
    await s.refreshSpaces();
    expect(c.gone, isNot(contains(local.id)));
  });

  test('the flag clears when discovery sees the collection again', () async {
    final m = MemoryStorage();
    final (s, c, server) = await _open(m);
    server.bot = false;
    await s.refreshSpaces();
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    expect(c.gone, contains(bot.id));
    server.bot = true;
    await s.refreshSpaces();
    expect(c.gone, isNot(contains(bot.id)));
    final again = SpaceCatalog(
      m,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: server.client,
    );
    expect(again.gone, isEmpty);
  });

  test('a failing discovery changes nothing', () async {
    final m = MemoryStorage();
    final (s, c, server) = await _open(m);
    server.bot = false;
    await s.refreshSpaces();
    final before = {...c.gone};
    expect(before, isNotEmpty);
    server.bot = true;
    server.down = true;
    await s.refreshSpaces();
    expect(s.spacesResult, startsWith('Could not refresh'));
    expect(c.gone, before);
    expect(m.read('davdart.gone.v1'), contains(before.first));
  });

  test(
    'a sync that meets a 404 marks the workspace not on the server',
    () async {
      final (s, c, server) = await _open();
      final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
      await s.switchSpace(bot.id);
      // Let the sync the switch started finish, then fail the next one.
      while (s.syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      server.botReport404 = true;
      await s.sync();
      expect(c.gone, contains(bot.id));
      expect(s.syncMessage, isNot(startsWith('Synced')));
      expect(s.currentIsGone, isTrue);
    },
  );

  test('a partial listing marks nothing', () async {
    final (s, c, server) = await _open();
    server.bot = false;
    server.partial = true; // Bot answers 403: unknown, not absent
    await s.refreshSpaces();
    expect(c.gone, isEmpty);
    expect(s.spacesResult, contains('Could not read every collection'));
  });

  test('reaching a hidden workspace shows it again', () async {
    final (s, c, _) = await _open();
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    c.setHidden(bot.id, hidden: true);
    expect(c.spaces.firstWhere((e) => e.id == bot.id).hidden, isTrue);
    await s.switchSpace(bot.id);
    expect(c.spaces.firstWhere((e) => e.id == bot.id).hidden, isFalse);
  });

  test('a truncated home listing (507) marks nothing', () async {
    final (s, c, server) = await _open();
    server.bot = false;
    server.truncated = true;
    await s.refreshSpaces();
    expect(c.gone, isEmpty);
    expect(s.spacesResult, contains('Could not read every collection'));
  });

  test('a wiped server is a mass loss: no bulk removal', () async {
    final (s, c, server) = await _open();
    server.wiped = true; // only a brand-new collection is listed
    await s.refreshSpaces();
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    expect(c.gone, contains(bot.id));
    expect(c.massLoss, isTrue);
    expect(s.goneSuspect, isTrue);
    // A normal single loss is not suspect.
    server.wiped = false;
    server.bot = false;
    await s.refreshSpaces();
    expect(c.massLoss, isFalse);
  });

  test('the mass-loss guard survives a restart', () async {
    final m = MemoryStorage();
    final (s, c, server) = await _open(m);
    server.wiped = true; // only 'Fresh' is listed
    await s.refreshSpaces();
    expect(c.massLoss, isTrue);
    final again = SpaceCatalog(
      m,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: server.client,
    );
    expect(again.massLoss, isTrue);
    final s2 = AppState(
      again.sourceFor(again.current!),
      prefs: m,
      catalog: again,
    );
    await s2.load();
    await s2.confirmGone(); // a rescan sees Fresh as known and present
    expect(s2.goneSuspect, isTrue);
    final ids = [for (final x in s2.removableGone) x.id];
    expect(await s2.removeGoneSpaces(ids), 0);
  });

  test('the guard stays on after one per-row remove and a rescan', () async {
    final (s, c, server) = await _open();
    server.wiped = true;
    await s.refreshSpaces();
    expect(c.massLoss, isTrue);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    await s.removeSpace(bot.id);
    await s.confirmGone();
    expect(s.goneSuspect, isTrue);
    // And it drops once the vanished ones are back.
    server.wiped = false;
    await s.confirmGone();
    expect(s.goneSuspect, isFalse);
  });

  test(
    'empty listing, then only a recreated collection: stays suspect',
    () async {
      final (s, c, server) = await _open();
      server.wiped = true;
      await s.refreshSpaces();
      await s.confirmGone();
      await s.confirmGone();
      expect(s.goneSuspect, isTrue);
      expect(c.gone, isNotEmpty);
    },
  );

  test(
    'removeGoneSpaces skips a flag cleared since the list was shown',
    () async {
      final (s, c, _) = await _open();
      final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
      c.markGone(bot.id);
      final ids = [bot.id];
      c.clearGone(bot.id); // a sync saw the collection meanwhile
      expect(await s.removeGoneSpaces(ids), 0);
      expect(c.spaces.any((e) => e.id == bot.id), isTrue);
    },
  );

  test('a paired calendar is never not-on-server or removable', () async {
    final m = MemoryStorage();
    final (s, c, server) = await _open(m);
    server.paired = true;
    final cal = c.add('CalOnly');
    m.write(
      'sp.${cal.id}.${SpaceNoteSource.loginKey}',
      '{"path":"tm/cal/","user":"tm"}',
    );
    await s.refreshSpaces();
    expect(c.gone, isNot(contains(cal.id)));
    expect(c.absorbed[cal.id], 'Notes');
    expect(s.removableGone.map((e) => e.id), isNot(contains(cal.id)));
  });

  test('a missing paired calendar is not a missing journal', () async {
    final (s, c, server) = await _open();
    server.paired = true;
    await s.refreshSpaces();
    server.calExists = false;
    await s.refreshSpaces();
    final notes = c.spaces.firstWhere((e) => e.name == 'Notes');
    expect(c.gone, isNot(contains(notes.id)));
    expect(c.calendarMissing, contains(notes.id));
  });

  test('a paired calendar 404 in sync does not flag the workspace', () async {
    final (s, c, server) = await _open();
    server.paired = true;
    await s.refreshSpaces();
    final notes = c.spaces.firstWhere((e) => e.name == 'Notes');
    await s.switchSpace(notes.id);
    while (s.syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    server.calReport404 = true;
    await s.sync();
    expect(c.gone, isNot(contains(notes.id)));
  });

  test('a successful sync clears a stale flag', () async {
    final (s, c, server) = await _open();
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    await s.switchSpace(bot.id);
    while (s.syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    c.markGone(bot.id);
    expect(c.gone, contains(bot.id));
    await s.sync();
    expect(c.gone, isNot(contains(bot.id)));
    expect(server.bot, isTrue);
  });

  testWidgets('a wiped server offers no bulk Remove, and a single Remove '
      'warns the copy may be the last', (t) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, server) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    server.wiped = true;
    await t.pumpWidget(DavdartApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(s.refreshSpaces);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('workspaces-remove-gone')), findsNothing);
    expect(find.byKey(const Key('workspaces-suspect')), findsOneWidget);
    // The per-row Remove stays, with a warning.
    await t.runAsync(() async {
      await t.tap(find.byKey(Key('space-remove-${bot.id}')));
    });
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pump(const Duration(milliseconds: 400));
    final text = t
        .widget<Text>(find.byKey(const Key('space-remove-text')))
        .data!;
    expect(text, contains('may be the last one'));
    expect(text, contains('item'));
    expect(text, contains('check the server'));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a single Remove rescans: a stale flag removes nothing', (
    t,
  ) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, _) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    c.markGone(bot.id); // the server still has Bot
    await t.pumpWidget(DavdartApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(() async {
      await t.tap(find.byKey(Key('space-remove-${bot.id}')));
    });
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('space-remove-confirm')), findsNothing);
    expect(c.spaces.any((e) => e.id == bot.id), isTrue);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Remove n rescans first: nothing goes on a stale flag or a '
      'failed check', (t) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, server) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    c.markGone(bot.id); // flagged, but the server still has it
    await t.pumpWidget(DavdartApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('workspaces-remove-gone')));
    });
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('remove-gone-confirm')), findsNothing);
    expect(c.spaces.any((e) => e.id == bot.id), isTrue);
    // The rescan also cleared the stale flag.
    expect(c.gone, isNot(contains(bot.id)));
    // A failed check removes nothing either.
    c.markGone(bot.id);
    server.down = true;
    await t.runAsync(() => s.confirmGone());
    expect(await t.runAsync(() => s.confirmGone()), isNull);
    expect(c.spaces.any((e) => e.id == bot.id), isTrue);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Remove n shows unsynced changes and removes only the list '
      'shown', (t) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, server) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    await t.runAsync(
      () => c.sourceFor(bot.id).save(Note(uid: 'n1', summary: 'Mine')),
    );
    server.bot = false;
    await t.pumpWidget(DavdartApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(s.refreshSpaces);
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('workspaces-remove-gone')));
    });
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pump(const Duration(milliseconds: 400));
    final text = t
        .widget<Text>(find.byKey(const Key('remove-gone-text')))
        .data!;
    expect(text, contains('Bot (1 item, 1 not synced)'));
    expect(text, contains('Warning'));
    // A workspace flagged while the dialog is open is not in its list.
    final extra = c.add('Extra');
    c.markGone(extra.id);
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('remove-gone-confirm')));
    });
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(c.spaces.any((e) => e.id == bot.id), isFalse);
    expect(c.spaces.any((e) => e.id == extra.id), isTrue);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Remove n cleans up the workspaces not on the server', (t) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, server) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    server.bot = false;
    await t.pumpWidget(DavdartApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(s.refreshSpaces);
    await t.pump(const Duration(milliseconds: 400));
    expect(
      find.descendant(
        of: find.byKey(const Key('workspaces-result')),
        matching: find.textContaining('1 no longer on the server'),
      ),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('workspaces-remove-gone')));
    await t.pump(const Duration(milliseconds: 400));
    final text = t
        .widget<Text>(find.byKey(const Key('remove-gone-text')))
        .data!;
    expect(text, contains('Bot'));
    expect(text, contains('Nothing on the server is touched'));
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('remove-gone-confirm')));
    });
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(c.spaces.any((e) => e.id == bot.id), isFalse);
    expect(find.byKey(const Key('workspaces-remove-gone')), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the Projects panel header shows the workspace avatar', (
    t,
  ) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, _) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    s.setSection(Section.projects);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    final avatar = find.byKey(const Key('projects-header-avatar'));
    expect(avatar, findsOneWidget);
    expect(t.widget<WorkspaceAvatar>(avatar).name, s.currentSpaceName);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the Account header has Refresh; a gone workspace shows a badge '
      'and a visible Remove, even when it is open', (t) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, server) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    await t.runAsync(() async {
      await s.switchSpace(bot.id);
      while (s.syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    server.bot = false;
    await t.pumpWidget(DavdartApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('workspaces-scan')), findsNothing);
    await t.runAsync(() async {
      await s.refreshSpaces();
    });
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('workspaces-result')), findsOneWidget);
    expect(find.byKey(Key('space-gone-${bot.id}')), findsOneWidget);
    expect(s.currentSpaceId, bot.id); // still the open one
    await t.tap(find.byKey(Key('space-remove-${bot.id}')));
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('space-remove-confirm')));
    });
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(c.spaces.any((e) => e.id == bot.id), isFalse);
    expect(s.currentSpaceId, isNot(bot.id)); // left the removed one
    await t.pump(const Duration(seconds: 1));
  });
}

class _NoNotes implements NoteSource {
  @override
  Future<List<Note>> load() async => const [];
}
