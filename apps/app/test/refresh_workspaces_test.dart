import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A server whose Bot collection can be taken away.
class _Server {
  bool bot = true;
  late final http.Client client = MockClient((r) async {
    if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
      String coll(String path, String name) =>
          '<response><href>$path</href><propstat><prop>'
          '<displayname>$name</displayname>'
          '<resourcetype><collection/><C:calendar/></resourcetype>'
          '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
          '<C:comp name="VTODO"/><C:comp name="VEVENT"/>'
          '</C:supported-calendar-component-set></prop></propstat></response>';
      return http.Response(
        '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
        '<response><href>/dav/tm/</href><propstat><prop>'
        '<resourcetype><collection/></resourcetype></prop></propstat>'
        '</response>${coll('/dav/notes/', 'Notes')}'
        '${bot ? coll('/dav/bot/', 'Bot') : ''}</multistatus>',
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

Future<(AppState, SpaceCatalog, _Server)> _open() async {
  final server = _Server();
  final m = MemoryStorage();
  final c = SpaceCatalog(
    m,
    davBase: Uri.parse('https://fake.test/dav/'),
    httpClient: server.client,
  );
  await c.signIn('tm', 'pw');
  final s = AppState(c.sourceFor(c.current!), prefs: m, catalog: c);
  await s.load();
  return (s, c, server);
}

void main() {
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

  testWidgets('the Account header has Refresh; a gone workspace shows a badge '
      'and a visible Remove, even when it is open', (t) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, c, server) =
        await t.runAsync(_open) as (AppState, SpaceCatalog, _Server);
    final bot = c.spaces.firstWhere((e) => e.name == 'Bot');
    await t.runAsync(() => s.switchSpace(bot.id));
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
