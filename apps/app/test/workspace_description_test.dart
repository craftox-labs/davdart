import 'dart:async';

import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/about_card.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/new_space_dialog.dart';
import 'package:davdart_app/ui/parts.dart' show EditAction;
import 'package:davdart_app/ui/workspace_avatar.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'catalog_helper.dart';

const _okPatch =
    '<multistatus xmlns="DAV:"><response><propstat>'
    '<status>HTTP/1.1 200 OK</status></propstat></response></multistatus>';

String _listing({String description = ''}) =>
    '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" '
    'xmlns:X="urn:davdart"><response><href>/dav/tm/ws/</href><propstat><prop>'
    '<displayname>Work</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
    '</C:supported-calendar-component-set>'
    '${description.isEmpty ? '' : '<X:description>$description</X:description>'}'
    '</prop></propstat></response></multistatus>';

Finder _k(String k) => find.byKey(Key(k));

/// A fake server: [listing] answers the PROPFIND, PROPPATCH bodies are
/// recorded, and [patchStatus] decides whether the write goes through.
class _Fake {
  _Fake(this.listing);
  String listing;
  int patchStatus = 207;
  final patches = <String>[];

  http.Client get client => MockClient((r) async {
    if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
      return http.Response(listing, 207);
    }
    if (r.method == 'PROPPATCH') {
      patches.add(r.body);
      return http.Response(patchStatus == 207 ? _okPatch : '', patchStatus);
    }
    return http.Response('', 404);
  });
}

SpaceCatalog _catalog(MemoryStorage storage, _Fake fake) => catalogWithPlanning(
  storage,
  davBase: Uri.parse('https://fake.test/dav/'),
  httpClient: fake.client,
);

void main() {
  group('workspace description in the catalog', () {
    test('discovery reads the server description', () async {
      final fake = _Fake(_listing(description: 'Client site'));
      final c = _catalog(MemoryStorage(), fake);
      await c.signIn('tm', 'pw');
      final ws = c.spaces.firstWhere((s) => s.collection == 'tm/ws/');
      expect(ws.description, 'Client site');
      expect(ws.descriptionPending, isFalse);
    });

    test('a local workspace keeps it in the space list', () {
      final storage = MemoryStorage();
      final c = _catalog(storage, _Fake(''));
      final sp = c.add('Home');
      c.setDescription(sp.id, '  Notes about home \n');
      expect(
        c.spaces.firstWhere((s) => s.id == sp.id).description,
        'Notes about home',
      );
      final again = _catalog(storage, _Fake(''));
      expect(
        again.spaces.firstWhere((s) => s.id == sp.id).description,
        'Notes about home',
      );
    });

    test('an account workspace writes it by PROPPATCH', () async {
      final fake = _Fake(_listing());
      final c = _catalog(MemoryStorage(), fake);
      await c.signIn('tm', 'pw');
      final ws = c.spaces.firstWhere((s) => s.collection == 'tm/ws/');
      final err = await c.setDescription(ws.id, 'Fish & chips');
      expect(err, isNull);
      expect(
        fake.patches.last,
        contains('<x:description>Fish &amp; chips</x:description>'),
      );
      final now = c.spaces.firstWhere((s) => s.id == ws.id);
      expect(now.description, 'Fish & chips');
      expect(now.descriptionPending, isFalse);
    });

    test(
      'a failed write keeps the text and discovery does not undo it',
      () async {
        final fake = _Fake(_listing(description: 'Old'));
        final storage = MemoryStorage();
        final c = _catalog(storage, fake);
        await c.signIn('tm', 'pw');
        final ws = c.spaces.firstWhere((s) => s.collection == 'tm/ws/');
        fake.patchStatus = 500;
        final err = await c.setDescription(ws.id, 'New text');
        expect(err, isNotNull);
        var now = c.spaces.firstWhere((s) => s.id == ws.id);
        expect(now.description, 'New text');
        expect(now.descriptionPending, isTrue);
        // The unsent text survives a restart and a rescan of the server.
        final again = _catalog(storage, fake);
        await again.signIn('tm', 'pw');
        now = again.spaces.firstWhere((s) => s.id == ws.id);
        expect(now.description, 'New text');
        // The next successful save clears the mark.
        fake.patchStatus = 207;
        expect(await again.setDescription(ws.id, 'New text'), isNull);
        now = again.spaces.firstWhere((s) => s.id == ws.id);
        expect(now.descriptionPending, isFalse);
      },
    );
  });

  group('pending descriptions', () {
    test('sign-out keeps an unsent text and the next sign-in sends it, '
        'whatever the server holds', () async {
      for (final server in ['', 'Server text']) {
        final fake = _Fake(_listing(description: server));
        final c = _catalog(MemoryStorage(), fake);
        await c.signIn('tm', 'pw');
        final id = c.spaces.firstWhere((s) => s.collection == 'tm/ws/').id;
        fake.patchStatus = 500;
        await c.setDescription(id, 'Unsent');
        c.signOut();
        var sp = c.spaces.firstWhere((s) => s.id == id);
        expect(sp.description, 'Unsent', reason: 'kept at sign-out');
        expect(sp.descriptionPending, isTrue);
        fake.patchStatus = 207;
        fake.patches.clear();
        await c.signIn('tm', 'pw');
        sp = c.spaces.firstWhere((s) => s.id == id);
        expect(sp.description, 'Unsent', reason: 'local pending text wins');
        await c.flushPending();
        expect(fake.patches.join(), contains('Unsent'));
        sp = c.spaces.firstWhere((s) => s.id == id);
        expect(sp.descriptionPending, isFalse);
      }
    });

    test(
      'a retry sends the pending text and clears the flag only on success',
      () async {
        final fake = _Fake(_listing());
        final c = _catalog(MemoryStorage(), fake);
        await c.signIn('tm', 'pw');
        final id = c.spaces.firstWhere((s) => s.collection == 'tm/ws/').id;
        fake.patchStatus = 500;
        await c.setDescription(id, 'Later');
        expect(await c.flushPending(), isEmpty);
        expect(
          c.spaces.firstWhere((s) => s.id == id).descriptionPending,
          isTrue,
        );
        fake.patchStatus = 207;
        await c.flushPending();
        expect(
          c.spaces.firstWhere((s) => s.id == id).descriptionPending,
          isFalse,
        );
      },
    );

    test('a read-only share (403) clears the flag and says so', () async {
      final fake = _Fake(_listing(description: 'Server'));
      final c = _catalog(MemoryStorage(), fake);
      await c.signIn('tm', 'pw');
      final id = c.spaces.firstWhere((s) => s.collection == 'tm/ws/').id;
      fake.patchStatus = 403;
      expect(await c.setDescription(id, 'Mine'), 'read-only');
      expect(
        c.spaces.firstWhere((s) => s.id == id).descriptionPending,
        isFalse,
      );
      // The next discovery brings the server's text back.
      await c.signIn('tm', 'pw');
      expect(c.spaces.firstWhere((s) => s.id == id).description, 'Server');
    });
  });

  group('About card', () {
    Future<List<String>> pumpCard(
      WidgetTester t, {
      String text = '',
      bool editable = true,
      bool fail = false,
    }) async {
      final saved = <String>[];
      var current = text;
      late StateSetter set;
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => FTheme(
            data: buildTheme(Brightness.light, touch: false),
            child: child!,
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) {
                set = setState;
                return AboutCard(
                  keyPrefix: 'ab',
                  text: current,
                  editable: editable,
                  onSave: (v) async {
                    saved.add(v);
                    if (!fail) set(() => current = v);
                  },
                );
              },
            ),
          ),
        ),
      );
      return saved;
    }

    testWidgets('empty shows the placeholder, text replaces it', (t) async {
      await pumpCard(t);
      expect(_k('ab-placeholder'), findsOneWidget);
      expect(find.text('Add a description'), findsOneWidget);
      await pumpCard(t, text: 'Hello');
      expect(_k('ab-placeholder'), findsNothing);
      expect(
        find.descendant(of: _k('ab-text'), matching: find.text('Hello')),
        findsOneWidget,
      );
      expect(find.text('About'.toUpperCase()), findsOneWidget);
    });

    testWidgets('Edit opens a field; Save sends the text', (t) async {
      final saved = await pumpCard(t, text: 'Hello');
      await t.tap(_k('ab-edit'));
      await t.pump();
      expect(_k('ab-field'), findsOneWidget);
      expect(_k('ab-edit'), findsNothing);
      await t.enterText(find.byType(EditableText), 'Line one\nLine two');
      await t.tap(_k('ab-save'));
      await t.pumpAndSettle();
      expect(saved, ['Line one\nLine two']);
      expect(_k('ab-field'), findsNothing);
      expect(
        find.descendant(
          of: _k('ab-text'),
          matching: find.text('Line one Line two'),
        ),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('Edit is the shared pencil EditAction', (t) async {
      await pumpCard(t, text: 'Hello');
      expect(find.byType(EditAction), findsOneWidget);
      expect(find.byIcon(FLucideIcons.pencil), findsOneWidget);
      expect(find.byType(WorkspaceAvatar), findsNothing);
    });

    testWidgets('Cancel drops the edit', (t) async {
      final saved = await pumpCard(t, text: 'Hello');
      await t.tap(_k('ab-edit'));
      await t.pump();
      await t.enterText(find.byType(EditableText), 'Changed');
      await t.tap(_k('ab-cancel'));
      await t.pump();
      expect(saved, isEmpty);
      expect(
        find.descendant(of: _k('ab-text'), matching: find.text('Hello')),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('read-only shows no Edit button', (t) async {
      await pumpCard(t, text: 'Hello', editable: false);
      expect(_k('ab-edit'), findsNothing);
    });
  });

  group('saving into the right workspace', () {
    test(
      'Save goes to the workspace id it was given, not the open one',
      () async {
        final storage = MemoryStorage();
        final c = catalogWithPlanning(storage);
        final a = c.add('A');
        final b = c.add('B');
        final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
        await s.load();
        await s.switchSpace(b.id);
        await s.setWorkspaceDescription('for A', id: a.id);
        expect(c.spaces.firstWhere((x) => x.id == a.id).description, 'for A');
        expect(c.spaces.firstWhere((x) => x.id == b.id).description, '');
      },
    );

    testWidgets('a switch mid-edit cancels the draft; B stays untouched', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final a = c.add('A');
      final b = c.add('B');
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      await s.switchSpace(a.id);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      await t.tap(_k('ws-about-edit'));
      await t.pump();
      await t.enterText(find.byType(EditableText).first, 'half typed');
      await s.switchSpace(b.id);
      await t.pumpAndSettle();
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      // The editor of A is gone; B shows its own empty About card.
      expect(_k('ws-about-field'), findsNothing);
      expect(_k('ws-about-placeholder'), findsOneWidget);
      expect(c.spaces.firstWhere((x) => x.id == a.id).description, '');
      expect(c.spaces.firstWhere((x) => x.id == b.id).description, '');
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('About card on the workspace Overview', () {
    testWidgets('a local workspace keeps the edited text', (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final other = c.add('Other');
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      await s.switchSpace(other.id);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      expect(_k('ws-about-placeholder'), findsOneWidget);
      await t.tap(_k('ws-about-edit'));
      await t.pump();
      await t.enterText(find.byType(EditableText).first, 'About us');
      await t.tap(_k('ws-about-save'));
      await t.pumpAndSettle();
      expect(s.currentDescription, 'About us');
      expect(
        find.descendant(
          of: _k('ws-about-text'),
          matching: find.text('About us'),
        ),
        findsOneWidget,
      );
      // A heading first in the text sits flush under the card title row.
      await s.setWorkspaceDescription('# Heading\n\nBody');
      await t.pumpAndSettle();
      // The stat tiles come first, About below them.
      expect(
        t.getRect(_k('ws-tile-projects')).bottom,
        lessThan(t.getRect(_k('ws-about')).top),
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the settings dialog edits it and the About card shows it', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final other = c.add('Other');
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      await s.switchSpace(other.id);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      expect(_k('ws-about-placeholder'), findsOneWidget);
      unawaited(showEditWorkspaceDialog(t.element(_k('ws-about')), s));
      await t.pumpAndSettle();
      await t.enterText(_k('space-rename-description'), '  From settings ');
      await t.tap(_k('space-rename'));
      await t.pumpAndSettle();
      expect(s.currentDescription, 'From settings');
      expect(
        c.spaces.firstWhere((x) => x.id == other.id).description,
        'From settings',
      );
      expect(
        find.descendant(
          of: _k('ws-about-text'),
          matching: find.text('From settings'),
        ),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 1));
    });
  });
}
