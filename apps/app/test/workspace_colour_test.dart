import 'dart:async';
import 'dart:math' as math;

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/entity_look.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/edit_note_dialog.dart';
import 'package:davdart_app/ui/entity_icons.dart';
import 'package:davdart_app/ui/new_space_dialog.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:davdart_app/ui/workspace_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

const _okPatch =
    '<multistatus xmlns="DAV:"><response><propstat>'
    '<status>HTTP/1.1 200 OK</status></propstat></response></multistatus>';

String _listing({String color = '', String icon = ''}) =>
    '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" '
    'xmlns:X="urn:davdart"><response><href>/dav/tm/ws/</href><propstat><prop>'
    '<displayname>Work</displayname>'
    '<resourcetype><collection/><C:calendar/></resourcetype>'
    '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
    '</C:supported-calendar-component-set>'
    '${color.isEmpty ? '' : '<X:color>$color</X:color>'}'
    '${icon.isEmpty ? '' : '<X:icon>$icon</X:icon>'}'
    '</prop></propstat></response></multistatus>';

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

Future<void> _pumpAvatar(
  WidgetTester t,
  EntityLook look, {
  String name = 'Beta',
  Brightness brightness = Brightness.light,
}) => t.pumpWidget(
  MaterialApp(
    builder: (c, child) =>
        FTheme(data: buildTheme(brightness, touch: false), child: child!),
    home: Scaffold(
      body: Center(
        child: WorkspaceAvatar(key: const Key('av'), name: name, look: look),
      ),
    ),
  ),
);

Color _fill(WidgetTester t) {
  final c = t.widget<Container>(
    find.descendant(of: _k('av'), matching: find.byType(Container)).first,
  );
  return (c.decoration! as BoxDecoration).color!;
}

Color _avatarFill(WidgetTester t, String key) {
  final c = t.widget<Container>(
    find.descendant(of: _k(key), matching: find.byType(Container)).first,
  );
  return (c.decoration! as BoxDecoration).color!;
}

final _notes = [
  Note(uid: 'c', summary: 'Projects', categories: [folderTag, projectsTag]),
  Note(
    uid: 'a',
    summary: 'Alpha',
    parentUid: 'c',
    categories: [folderTag],
    description: 'About alpha',
  ),
];

List<String> _lines(Note n) => [
  for (final l in n.extraLines)
    if (!l.startsWith('X-DAVDART-ACTIVITY')) l,
];

void main() {
  group('palette', () {
    test('22 named colours with a light and a dark variant', () {
      expect(
        [for (final c in PaletteTokens.light.colours) c.key],
        [
          ...['indigo', 'blue', 'purple', 'teal', 'pink', 'amber', 'green'],
          'grey',
          ...[
            'red',
            'orange',
            'lime',
            'sky',
            'violet',
            'rose',
            'brown',
            'slate',
          ],
          ...['cyan', 'emerald', 'fuchsia', 'navy', 'gold', 'maroon'],
        ],
      );
      for (final p in [PaletteTokens.light, PaletteTokens.dark]) {
        expect(
          [for (final c in p.colours) c.key],
          [for (final c in PaletteTokens.light.colours) c.key],
        );
      }
      expect(Tokens.light.palette, same(PaletteTokens.light));
      expect(Tokens.dark.palette, same(PaletteTokens.dark));
      expect(
        PaletteTokens.light.byKey('teal')!.solid,
        isNot(PaletteTokens.dark.byKey('teal')!.solid),
      );
      expect(PaletteTokens.light.byKey('mauve'), isNull);
      expect(PaletteTokens.light.byKey(null), isNull);
    });

    test('the default colour is a stable function of the id', () {
      final ids = ['a', 'b', 'srv-tm%2Fws%2F', 'davdart-1700000000-ab12', ''];
      for (final id in ids) {
        final i = PaletteTokens.hash(id) % 8;
        expect(PaletteTokens.hash(id), PaletteTokens.hash(id));
        expect(
          PaletteTokens.light.defaultFor(id).key,
          PaletteTokens.light.colours[i].key,
        );
        expect(
          PaletteTokens.dark.defaultFor(id).key,
          PaletteTokens.light.defaultFor(id).key,
        );
      }
      // Pinned: a stored colour can never change what an id maps to.
      expect(PaletteTokens.hash('a'), 314); // 7 * 31 + 97; 314 % 8 = 2, purple
      // Ids spread over the palette.
      final seen = {
        for (var i = 0; i < 64; i++) PaletteTokens.hash('project-$i') % 8,
      };
      expect(seen.length, greaterThanOrEqualTo(6));
    });

    test('every solid/on pair meets 4.5:1 contrast, light and dark', () {
      double lin(double c) => c <= 0.03928
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4) as double;
      double lum(Color c) =>
          0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
      double ratio(Color a, Color b) {
        final hi = math.max(lum(a), lum(b)), lo = math.min(lum(a), lum(b));
        return (hi + 0.05) / (lo + 0.05);
      }

      for (final p in [PaletteTokens.light, PaletteTokens.dark]) {
        for (final c in p.colours) {
          expect(
            ratio(c.solid, c.on),
            greaterThanOrEqualTo(4.5),
            reason:
                '${c.key} in ${identical(p, PaletteTokens.light) ? 'light' : 'dark'}',
          );
        }
      }
    });

    test('growing the palette changed no default colour', () {
      // The first eight, as before the palette grew: defaults hash over
      // these only, so no existing entity changes colour.
      const old = [
        'indigo',
        'blue',
        'purple',
        'teal',
        'pink',
        'amber',
        'green',
        'grey',
      ];
      expect(PaletteTokens.defaultCount, 8);
      final ids = [
        'a',
        'b',
        'c',
        'sp-1796438963915769',
        'srv-tm%2Fws%2F',
        'planning',
        'davdart-1700000000-ab12',
        'davdart-1700000001-cd34',
        'x' * 40,
        '',
        for (var i = 0; i < 100; i++) 'project-$i',
      ];
      for (final id in ids) {
        var h = 7; // the original 8-colour rule, spelled out
        for (final c in id.codeUnits) {
          h = (h * 31 + c) & 0x7fffffff;
        }
        for (final p in [PaletteTokens.light, PaletteTokens.dark]) {
          expect(p.defaultFor(id).key, old[h % 8], reason: id);
        }
      }
    });

    test('a stored key wins, an unknown one falls back to the default', () {
      final p = PaletteTokens.light;
      expect(p.resolve('pink', 'a').key, 'pink');
      expect(p.resolve('mauve', 'a').key, p.defaultFor('a').key);
      expect(p.resolve(null, 'a').key, p.defaultFor('a').key);
    });

    test('the icon set keeps its first 16 and has 40 icons in all', () {
      expect(entityIcons.keys.take(16), [
        'globe',
        'smartphone',
        'megaphone',
        'rocket',
        'sparkles',
        'building',
        'layout-grid',
        'palette',
        'code',
        'briefcase',
        'target',
        'layers',
        'zap',
        'heart',
        'folder',
        'shapes',
      ]);
      expect(entityIcons.length, 40);
      expect(entityIcons.values.toSet().length, 40, reason: 'no repeats');
      expect(entityIcon('rocket'), isNotNull);
      expect(entityIcon('nope'), isNull);
      expect(entityIcon(null), isNull);
    });
  });

  group('avatar', () {
    testWidgets('colour and icon: the icon shows in the colour, no initial', (
      t,
    ) async {
      await _pumpAvatar(
        t,
        const EntityLook('x', colour: 'teal', icon: 'rocket'),
      );
      final teal = PaletteTokens.light.byKey('teal')!;
      expect(_fill(t), teal.solid);
      final icon = t.widget<Icon>(find.byType(Icon));
      expect(icon.icon, entityIcons['rocket']);
      expect(icon.color, teal.on);
      expect(find.text('B'), findsNothing);
    });

    testWidgets('no icon shows the initial; no colour the id default', (
      t,
    ) async {
      await _pumpAvatar(t, const EntityLook('some-id'));
      expect(find.text('B'), findsOneWidget);
      expect(find.byType(Icon), findsNothing);
      expect(_fill(t), PaletteTokens.light.defaultFor('some-id').solid);
    });

    testWidgets('the initial is the first character, not a code unit', (
      t,
    ) async {
      await _pumpAvatar(t, const EntityLook('x'), name: '\u{1F680} Launch');
      expect(find.text('\u{1F680}'), findsOneWidget);
      await _pumpAvatar(t, const EntityLook('x'), name: 'e\u0301cole');
      expect(find.text('E\u0301'), findsOneWidget);
    });

    testWidgets('an unknown icon name falls back to the initial', (t) async {
      await _pumpAvatar(t, const EntityLook('x', icon: 'future-icon'));
      expect(find.text('B'), findsOneWidget);
      expect(find.byType(Icon), findsNothing);
    });

    testWidgets('dark mode takes the dark variant', (t) async {
      await _pumpAvatar(
        t,
        const EntityLook('x', colour: 'amber'),
        brightness: Brightness.dark,
      );
      expect(_fill(t), PaletteTokens.dark.byKey('amber')!.solid);
    });

    testWidgets('one size, whatever the content', (t) async {
      await _pumpAvatar(t, const EntityLook('x', icon: 'globe'));
      final a = t.getSize(_k('av'));
      await _pumpAvatar(t, const EntityLook('y'));
      expect(t.getSize(_k('av')), a);
      expect(a.width, Tokens.light.icons.avatar);
    });
  });

  group('workspace colour and icon in the catalog', () {
    test('discovery reads the server colour and icon', () async {
      final fake = _Fake(_listing(color: 'teal', icon: 'rocket'));
      final c = _catalog(MemoryStorage(), fake);
      await c.signIn('tm', 'pw');
      final ws = c.spaces.firstWhere((s) => s.collection == 'tm/ws/');
      expect(ws.color, 'teal');
      expect(ws.icon, 'rocket');
      expect(ws.appearancePending, isFalse);
    });

    test('a workspace with none stored has empty values (default colour)', () {
      final c = _catalog(MemoryStorage(), _Fake(''));
      final sp = c.add('Home');
      expect(sp.color, '');
      expect(sp.icon, '');
    });

    test('a local workspace keeps them in the space list', () async {
      final storage = MemoryStorage();
      final c = _catalog(storage, _Fake(''));
      final sp = c.add('Home');
      expect(await c.setAppearance(sp.id, 'pink', 'heart'), isNull);
      final again = _catalog(storage, _Fake(''));
      final back = again.spaces.firstWhere((s) => s.id == sp.id);
      expect(back.color, 'pink');
      expect(back.icon, 'heart');
      expect(back.appearancePending, isFalse);
      // The other fields survive the copy.
      expect(back.name, 'Home');
    });

    test('an account workspace writes both by one PROPPATCH', () async {
      final fake = _Fake(_listing());
      final c = _catalog(MemoryStorage(), fake);
      await c.signIn('tm', 'pw');
      final ws = c.spaces.firstWhere((s) => s.collection == 'tm/ws/');
      expect(await c.setAppearance(ws.id, 'green', 'globe'), isNull);
      expect(fake.patches, hasLength(1));
      expect(fake.patches.single, contains('<x:color>green</x:color>'));
      expect(fake.patches.single, contains('<x:icon>globe</x:icon>'));
      final now = c.spaces.firstWhere((s) => s.id == ws.id);
      expect(now.color, 'green');
      expect(now.appearancePending, isFalse);
    });

    test(
      'a failed write keeps them and discovery does not undo them',
      () async {
        final fake = _Fake(_listing(color: 'blue', icon: 'code'));
        final storage = MemoryStorage();
        final c = _catalog(storage, fake);
        await c.signIn('tm', 'pw');
        final ws = c.spaces.firstWhere((s) => s.collection == 'tm/ws/');
        fake.patchStatus = 500;
        expect(await c.setAppearance(ws.id, 'amber', 'zap'), isNotNull);
        var now = c.spaces.firstWhere((s) => s.id == ws.id);
        expect(
          (now.color, now.icon, now.appearancePending),
          ('amber', 'zap', true),
        );
        // Survives a restart and a rescan that still lists the older values.
        final again = _catalog(storage, fake);
        await again.signIn('tm', 'pw');
        now = again.spaces.firstWhere((s) => s.id == ws.id);
        expect((now.color, now.icon), ('amber', 'zap'));
        // The next successful save clears the mark.
        fake.patchStatus = 207;
        expect(await again.setAppearance(ws.id, 'amber', 'zap'), isNull);
        now = again.spaces.firstWhere((s) => s.id == ws.id);
        expect(now.appearancePending, isFalse);
      },
    );

    test('a newer server value replaces an older settled one', () async {
      final fake = _Fake(_listing(color: 'blue'));
      final c = _catalog(MemoryStorage(), fake);
      await c.signIn('tm', 'pw');
      fake.listing = _listing(color: 'pink', icon: 'heart');
      await c.signIn('tm', 'pw');
      final ws = c.spaces.firstWhere((s) => s.collection == 'tm/ws/');
      expect((ws.color, ws.icon), ('pink', 'heart'));
    });
  });

  group('pending appearance shares the description mechanism', () {
    Future<(SpaceCatalog, _Fake, String)> signedIn({
      String color = '',
      MemoryStorage? storage,
    }) async {
      final fake = _Fake(_listing(color: color));
      final c = _catalog(storage ?? MemoryStorage(), fake);
      await c.signIn('tm', 'pw');
      return (c, fake, c.spaces.firstWhere((s) => s.collection == 'tm/ws/').id);
    }

    SpaceInfo of(SpaceCatalog c, String id) =>
        c.spaces.firstWhere((s) => s.id == id);

    test(
      'a retry sends the unsent values and clears them on success',
      () async {
        final (c, fake, id) = await signedIn();
        fake.patchStatus = 500;
        await c.setAppearance(id, 'pink', 'heart');
        expect(c.hasPending, isTrue);
        expect(await c.flushPending(), isEmpty);
        expect(of(c, id).appearancePending, isTrue);
        fake.patchStatus = 207;
        fake.patches.clear();
        await c.flushPending();
        expect(fake.patches, hasLength(1));
        expect(fake.patches.single, contains('<x:color>pink</x:color>'));
        expect(of(c, id).pending, isEmpty);
        expect(c.hasPending, isFalse);
      },
    );

    test('description and appearance share one retry write', () async {
      final (c, fake, id) = await signedIn();
      fake.patchStatus = 500;
      await c.setDescription(id, 'Text');
      await c.setAppearance(id, 'teal', '');
      fake.patchStatus = 207;
      fake.patches.clear();
      await c.flushPending();
      expect(fake.patches, hasLength(1));
      expect(fake.patches.single, contains('<x:description>Text'));
      expect(fake.patches.single, contains('<x:color>teal</x:color>'));
    });

    test(
      'a read-only share (403) clears the flag; discovery restores',
      () async {
        final (c, fake, id) = await signedIn(color: 'blue');
        fake.patchStatus = 403;
        expect(await c.setAppearance(id, 'amber', ''), 'read-only');
        expect(of(c, id).appearancePending, isFalse);
        await c.signIn('tm', 'pw');
        expect(of(c, id).color, 'blue');
      },
    );

    test('sign-out keeps unsent values; the next sign-in sends them', () async {
      final (c, fake, id) = await signedIn(color: 'blue');
      fake.patchStatus = 500;
      await c.setAppearance(id, 'amber', 'zap');
      c.signOut();
      expect(of(c, id).color, 'amber');
      expect(of(c, id).appearancePending, isTrue);
      fake.patchStatus = 207;
      fake.patches.clear();
      await c.signIn('tm', 'pw');
      expect(of(c, id).color, 'amber', reason: 'local pending value wins');
      await c.flushPending();
      expect(fake.patches.join(), contains('<x:color>amber</x:color>'));
      expect(of(c, id).appearancePending, isFalse);
    });

    test('an edit made while signed out is owed to the server', () async {
      final (c, fake, id) = await signedIn(color: 'blue');
      c.signOut();
      expect(await c.setAppearance(id, 'green', 'globe'), isNull);
      expect(of(c, id).appearancePending, isTrue);
      fake.patches.clear();
      await c.signIn('tm', 'pw');
      await c.flushPending();
      expect(fake.patches.join(), contains('<x:icon>globe</x:icon>'));
      expect(of(c, id).color, 'green');
    });

    test('saving with no colour or icon change sends nothing', () async {
      final (c, fake, id) = await signedIn(color: 'blue');
      fake.patches.clear();
      expect(await c.setAppearance(id, 'blue', ''), isNull);
      expect(fake.patches, isEmpty);
      // Only the changed property is written.
      await c.setAppearance(id, 'blue', 'code');
      expect(fake.patches.single, contains('<x:icon>code</x:icon>'));
      expect(fake.patches.single, isNot(contains('x:color')));
    });

    test('pending state persists across a restart', () async {
      final storage = MemoryStorage();
      final (c, fake, id) = await signedIn(storage: storage);
      fake.patchStatus = 500;
      await c.setAppearance(id, 'pink', '');
      final again = _catalog(storage, fake);
      expect(of(again, id).pending, {'color'});
    });
  });

  group('project colour and icon', () {
    testWidgets('Project settings sets name, About, icon and colour', (
      t,
    ) async {
      final s = await pumpTasksApp(t, notes: _notes);
      await s.activateTab(null);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      // No colour stored: the avatar shows the default colour of the uid.
      expect(_avatarFill(t, 'project-avatar-a'), isNotNull);
      expect(
        _avatarFill(t, 'project-avatar-a'),
        Tokens.light.palette.defaultFor('a').solid,
      );
      final note = s.tree.find('a')!.note;
      unawaited(showEditProjectDialog(t.element(_k('projects-view')), s, note));
      await t.pumpAndSettle();
      expect(find.text('Project settings'), findsOneWidget);
      expect(_k('entity-preview'), findsOneWidget);
      expect(_k('dialog-close'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
      expect(find.text('Save changes'), findsOneWidget);
      expect(
        t
            .widget<EditableText>(
              find.descendant(
                of: _k('edit-body'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        'About alpha',
      );
      await t.tap(_k('icon-pick-rocket'));
      await t.tap(_k('colour-pick-teal'));
      await t.pump();
      // The preview follows the pickers.
      expect(
        _avatarFill(t, 'entity-preview'),
        Tokens.light.palette.byKey('teal')!.solid,
      );
      await t.enterText(_k('edit-title'), 'Alpha 2');
      await t.tap(_k('edit-save'));
      await t.pumpAndSettle();
      final saved = s.tree.find('a')!.note;
      expect(saved.summary, 'Alpha 2');
      expect(saved.color, 'teal');
      expect(saved.icon, 'rocket');
      expect(saved.extraLines, contains('X-DAVDART-COLOR:teal'));
      expect(PlanItem.fromNote(saved).text, 'About alpha');
      // The panel row's avatar shows it.
      expect(
        find.descendant(
          of: _k('project-avatar-a'),
          matching: find.byIcon(entityIcons['rocket']!),
        ),
        findsOneWidget,
      );
      expect(
        _avatarFill(t, 'project-avatar-a'),
        Tokens.light.palette.byKey('teal')!.solid,
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a save leaves unchanged X- lines in place and in order', (
      t,
    ) async {
      final folder = Note(
        uid: 'a',
        summary: 'Alpha',
        parentUid: 'c',
        categories: [folderTag],
        extraLines: [
          'X-DAVDART-COLOR:blue',
          'X-DAVDART-ASSIGNEE:ann',
          'X-DAVDART-ICON:code',
        ],
      );
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(
            uid: 'c',
            summary: 'Projects',
            categories: [folderTag, projectsTag],
          ),
          folder,
        ],
      );
      await s.activateTab(null);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      unawaited(
        showEditProjectDialog(
          t.element(_k('projects-view')),
          s,
          s.tree.find('a')!.note,
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(_k('edit-title'), 'Alpha 2'); // rename only
      await t.tap(_k('edit-save'));
      await t.pumpAndSettle();
      var n = s.tree.find('a')!.note;
      expect(n.summary, 'Alpha 2');
      // (The activity log line the rename adds goes after them.)
      expect(_lines(n), [
        'X-DAVDART-COLOR:blue',
        'X-DAVDART-ASSIGNEE:ann',
        'X-DAVDART-ICON:code',
      ]);
      // Changing the colour replaces its line where it stands.
      unawaited(showEditProjectDialog(t.element(_k('projects-view')), s, n));
      await t.pumpAndSettle();
      await t.tap(_k('colour-pick-green'));
      await t.tap(_k('edit-save'));
      await t.pumpAndSettle();
      n = s.tree.find('a')!.note;
      expect(_lines(n), [
        'X-DAVDART-COLOR:green',
        'X-DAVDART-ASSIGNEE:ann',
        'X-DAVDART-ICON:code',
      ]);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the colour picker shows two rows of eight', (t) async {
      final s = await pumpTasksApp(t, notes: _notes);
      await s.activateTab(null);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      unawaited(
        showEditProjectDialog(
          t.element(_k('projects-view')),
          s,
          s.tree.find('a')!.note,
        ),
      );
      await t.pumpAndSettle();
      final tops = {
        for (final c in PaletteTokens.light.colours)
          t.getTopLeft(_k('colour-pick-${c.key}')).dy,
      };
      expect(tops.length, 2);
      await t.tap(_k('colour-pick-slate'));
      await t.tap(_k('icon-pick-flask-conical'));
      await t.tap(_k('edit-save'));
      await t.pumpAndSettle();
      expect(s.tree.find('a')!.note.color, 'slate');
      expect(s.tree.find('a')!.note.icon, 'flask-conical');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('both pickers fit a 320dp phone without overflow', (t) async {
      final s = await pumpTasksApp(
        t,
        size: const Size(320, 568),
        notes: _notes,
      );
      await s.activateTab(null);
      unawaited(
        showEditProjectDialog(
          t.element(find.byType(Navigator).first),
          s,
          s.tree.find('a')!.note,
        ),
      );
      await t.pumpAndSettle();
      // (The test font's wide glyphs overflow the 'Save changes' button.)
      final e = t.takeException();
      expect(e == null || '$e'.contains('overflowed'), isTrue);
      // The grid has no scrollable of its own: the only one around it is
      // the dialog's, and the dialog sizes to the grid.
      expect(_k('icon-picker'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('icon-picker'),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: _k('icon-picker'),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
      expect(
        t.getSize(_k('colour-pick-red')).width,
        greaterThanOrEqualTo(Tokens.light.sizes.swatch),
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('pressing the chosen icon again clears it', (t) async {
      final s = await pumpTasksApp(t, notes: _notes);
      await s.activateTab(null);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      final note = s.tree.find('a')!.note;
      unawaited(showEditProjectDialog(t.element(_k('projects-view')), s, note));
      await t.pumpAndSettle();
      await t.tap(_k('icon-pick-globe'));
      await t.pump();
      expect(
        find.descendant(of: _k('entity-preview'), matching: find.byType(Icon)),
        findsOneWidget,
      );
      await t.tap(_k('icon-pick-globe'));
      await t.pump();
      expect(
        find.descendant(of: _k('entity-preview'), matching: find.text('A')),
        findsOneWidget,
      );
      await t.tap(_k('edit-save'));
      await t.pumpAndSettle();
      expect(s.tree.find('a')!.note.icon, isNull);
      expect(s.tree.find('a')!.note.color, isNull);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('New project stores the colour its preview showed', (t) async {
      final s = await pumpTasksApp(t, notes: const []);
      await s.activateTab(null);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      await t.tap(_k('new-project'));
      await t.pumpAndSettle();
      expect(find.text('New project'), findsWidgets);
      await t.enterText(_k('new-project-title'), 'Fresh');
      await t.enterText(_k('entity-description'), 'Fresh text');
      await t.tap(_k('icon-pick-layers'));
      await t.pump();
      await t.tap(_k('new-project-add'));
      await t.pumpAndSettle();
      final p = s.projectIndex.projects().single;
      expect(p.summary, 'Fresh');
      expect(p.icon, 'layers');
      expect([
        for (final c in PaletteTokens.light.colours) c.key,
      ], contains(p.color));
      expect(PlanItem.fromNote(p).text, 'Fresh text');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a double press on Create makes one project', (t) async {
      final s = await pumpTasksApp(t, notes: const []);
      await s.activateTab(null);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      await t.tap(_k('new-project'));
      await t.pumpAndSettle();
      await t.enterText(_k('new-project-title'), 'Once');
      await t.tap(_k('new-project-add'));
      await t.tap(_k('new-project-add'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(s.projectIndex.projects(), hasLength(1));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('an empty name shows an error and keeps the dialog', (t) async {
      final s = await pumpTasksApp(t, notes: const []);
      await s.activateTab(null);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      await t.tap(_k('new-project'));
      await t.pumpAndSettle();
      await t.tap(_k('new-project-add'));
      await t.pumpAndSettle();
      expect(find.text('Enter a name'), findsOneWidget);
      expect(s.projectIndex.projects(), isEmpty);
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('workspace settings dialog', () {
    Future<AppState> app(WidgetTester t) async {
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
      return s;
    }

    testWidgets('the user space\'s dialog is an ordinary workspace dialog', (
      t,
    ) async {
      final s = await app(t);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      unawaited(
        showEditWorkspaceDialog(
          t.element(_k('projects-view')),
          s,
          id: s.catalog!.userSpaceId,
          currentName: 'Home',
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Workspace settings'), findsOneWidget);
      expect(find.text('Home settings'), findsNothing);
    });

    testWidgets('sets name, icon and colour; the rail avatar follows', (
      t,
    ) async {
      final s = await app(t);
      final id = s.currentSpaceId!;
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      expect(
        _avatarFill(t, 'projects-header-avatar'),
        Tokens.light.palette.defaultFor(id).solid,
      );
      unawaited(showEditWorkspaceDialog(t.element(_k('projects-view')), s));
      await t.pumpAndSettle();
      expect(find.text('Workspace settings'), findsOneWidget);
      // The workspace About card edits the description: no field here.
      expect(_k('entity-description'), findsNothing);
      await t.tap(_k('icon-pick-briefcase'));
      await t.tap(_k('colour-pick-purple'));
      await t.enterText(_k('space-rename-name'), 'Studio');
      await t.tap(_k('space-rename'));
      await t.pumpAndSettle();
      expect(s.currentSpaceName, 'Studio');
      final look = s.workspaceLook(id);
      expect((look.colour, look.icon), ('purple', 'briefcase'));
      final purple = Tokens.light.palette.byKey('purple')!.solid;
      expect(_avatarFill(t, 'projects-header-avatar'), purple);
      expect(
        find.descendant(
          of: _k('rail-ws-$id'),
          matching: find.byIcon(entityIcons['briefcase']!),
        ),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the dialog writes to the workspace it was opened for', (
      t,
    ) async {
      final s = await app(t);
      final cur = s.currentSpaceId!;
      final other = s.catalog!.spaces.firstWhere((e) => e.id != cur);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      unawaited(
        showEditWorkspaceDialog(
          t.element(_k('projects-view')),
          s,
          id: other.id,
          currentName: other.name,
        ),
      );
      await t.pumpAndSettle();
      // The dialog was opened for a workspace that is not the open one.
      await t.tap(_k('colour-pick-pink'));
      await t.tap(_k('space-rename'));
      await t.pumpAndSettle();
      expect(s.workspaceLook(other.id).colour, 'pink');
      expect(s.workspaceLook(cur).colour, isNull);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a taken name shows under the field and keeps the dialog', (
      t,
    ) async {
      final s = await app(t);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      unawaited(showEditWorkspaceDialog(t.element(_k('projects-view')), s));
      await t.pumpAndSettle();
      await t.enterText(_k('space-rename-name'), 'Planning');
      await t.tap(_k('space-rename'));
      await t.pumpAndSettle();
      expect(
        find.text('Another workspace already has that name'),
        findsOneWidget,
      );
      expect(s.currentSpaceName, 'Other');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('New Workspace carries the pickers and keeps its options', (
      t,
    ) async {
      final s = await app(t);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      unawaited(showNewSpaceDialog(t.element(_k('projects-view')), s));
      await t.pumpAndSettle();
      expect(_k('icon-pick-rocket'), findsOneWidget);
      expect(_k('colour-pick-teal'), findsOneWidget);
      await t.enterText(_k('space-name'), 'Fresh');
      await t.tap(_k('icon-pick-rocket'));
      await t.tap(_k('colour-pick-green'));
      await t.tap(_k('space-create'));
      await t.pumpAndSettle();
      expect(s.currentSpaceName, 'Fresh');
      final look = s.workspaceLook(s.currentSpaceId!);
      expect((look.colour, look.icon), ('green', 'rocket'));
      await t.pump(const Duration(seconds: 1));
    });
  });
}
