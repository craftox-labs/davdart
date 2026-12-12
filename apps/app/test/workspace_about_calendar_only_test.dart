import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'catalog_helper.dart';

const _listing =
    '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" '
    'xmlns:X="urn:davdart"><response><href>/dav/tm/cal/</href><propstat><prop>'
    '<displayname>Cal</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VEVENT"/>'
    '<C:comp name="VTODO"/></C:supported-calendar-component-set>'
    '<X:description>Hello cal</X:description>'
    '</prop></propstat></response></multistatus>';

void main() {
  for (final width in [1280.0, 400.0]) {
    testWidgets('calendar-only workspace: About card shows the description '
        'that settings edits (${width.toInt()}dp)', (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(
        storage,
        davBase: Uri.parse('https://fake.test/dav/'),
        httpClient: MockClient(
          (r) async => r.method == 'PROPFIND' && r.url.path == '/dav/tm/'
              ? http.Response(_listing, 207)
              : http.Response('', 404),
        ),
      );
      await c.signIn('tm', 'pw');
      final sp = c.spaces.firstWhere((s) => s.collection == 'tm/cal/');
      expect(sp.notes, isFalse);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      await s.switchSpace(sp.id);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('ws-about-placeholder')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('ws-about-text')),
          matching: find.text('Hello cal'),
        ),
        findsOneWidget,
      );
      // Settings edits the same text.
      expect(s.workspaceDescription(sp.id), 'Hello cal');
      await t.pump(const Duration(seconds: 1));
    });
  }
}
