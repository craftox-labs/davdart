import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/dot_badge.dart';
import 'package:davdart_app/ui/workspace_avatar.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// Planning (the user space) holds notes a and b; Other holds note x.
Future<
  ({AppState app, SpaceCatalog catalog, SpaceInfo other, MemoryStorage prefs})
>
_open({bool two = true}) async {
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(
    prefs,
    planningSeed: SeedNotes([
      Note(uid: 'a', summary: 'Alpha'),
      Note(uid: 'b', summary: 'Beta'),
    ]),
  );
  final other = c.add('Other');
  await c.sourceFor(other.id).save(Note(uid: 'x', summary: 'Xenon'));
  if (!two) c.spaces.removeWhere((s) => s.id == other.id);
  final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
  await s.load();
  return (app: s, catalog: c, other: other, prefs: prefs);
}

Future<void> _pump(WidgetTester t, AppState s, {Size? size}) async {
  t.view.physicalSize = size ?? const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
}

void main() {
  group('a strip per workspace', () {
    test('shows only its own workspace\'s tabs', () async {
      final o = await _open();
      final s = o.app;
      s.openNoteTab('a');
      expect(s.tabs, [const DocTab.note('a')]);

      expect(await s.switchSpace(o.other.id), isTrue);
      expect(s.tabs, isEmpty);
      s.openNoteTab('x');
      expect(s.tabs.map((t) => t.id), ['x']);

      expect(await s.switchSpace(o.catalog.userSpaceId!), isTrue);
      expect(s.tabs.map((t) => t.id), ['a']);
      expect(s.tabs.single.workspaceId, o.catalog.userSpaceId);
    });

    test('switching back restores the workspace\'s last active tab', () async {
      final o = await _open();
      final s = o.app;
      s.openNoteTab('a');
      s.openNoteTab('b');
      await s.activateTab(const DocTab.note('a'));
      expect(s.activeTab, const DocTab.note('a'));

      await s.switchSpace(o.other.id);
      expect(s.activeTab, isNull);
      await s.switchSpace(o.catalog.userSpaceId!);

      expect(s.tabs.map((t) => t.id), ['a', 'b']);
      expect(s.activeTab, const DocTab.note('a'));
    });

    test(
      'an item of another workspace opens in that workspace\'s strip',
      () async {
        final o = await _open();
        final s = o.app;
        final home = o.catalog.userSpaceId!;
        s.openNoteTab('a');

        expect(await s.openItemIn(o.other.id, 'x'), isTrue);

        expect(s.currentSpaceId, o.other.id);
        expect(s.tabs, [DocTab.note('x', o.other.id)]);
        expect(s.activeTab, DocTab.note('x', o.other.id));
        // The workspace it came from kept its own strip, untouched.
        expect(o.prefs.read('davdart.tabs.v1.$home'), '["n:a"]');
        expect(o.prefs.read('davdart.tabs.v1.${o.other.id}'), '["n:x"]');
      },
    );

    test('a search hit crosses workspaces the same way', () async {
      final o = await _open();
      final s = o.app;
      final hit = SpaceHit(
        o.catalog.spaces.firstWhere((sp) => sp.id == o.other.id),
        Note(uid: 'x', summary: 'Xenon'),
      );
      await s.openHit(hit, mode: OpenMode.peek);
      expect(s.currentSpaceId, o.other.id);
      // Across workspaces a hit is a tab, never a peek.
      expect(s.activeTab, DocTab.note('x', o.other.id));
      expect(s.peekUid, isNull);
    });

    test('a foreign tab left in a strip moves to its owner\'s strip', () async {
      final prefs = MemoryStorage();
      final c = catalogWithPlanning(
        prefs,
        planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
      );
      final other = c.add('Other');
      await c.sourceFor(other.id).save(Note(uid: 'x', summary: 'Xenon'));
      prefs
        ..write('davdart.tabs.v1.planning', '["n:a","#${other.id}#n:x"]')
        ..write('davdart.activetab.v1.planning', 'n:a');
      final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
      await s.load();

      expect(s.tabs, [const DocTab.note('a')]);
      expect(prefs.read('davdart.tabs.v1.planning'), '["n:a"]');
      expect(prefs.read('davdart.tabs.v1.${other.id}'), '["n:x"]');

      await s.switchSpace(other.id);
      expect(s.tabs, [DocTab.note('x', other.id)]);
    });

    test('workspaceHasOpenTabs reads the open strip and saved ones', () async {
      final o = await _open();
      final s = o.app;
      final home = o.catalog.userSpaceId!;
      expect(s.workspaceHasOpenTabs(home), isFalse);
      expect(s.workspaceHasOpenTabs(o.other.id), isFalse);

      await s.openItemIn(o.other.id, 'x');
      expect(s.workspaceHasOpenTabs(o.other.id), isTrue);
      expect(s.workspaceHasOpenTabs(home), isFalse);

      s.openNoteTab('x'); // already open: still one tab
      await s.closeTab(s.tabs.single);
      expect(s.workspaceHasOpenTabs(o.other.id), isFalse);
    });

    test('tab cycling and Back stay inside the active strip', () async {
      final o = await _open();
      final s = o.app;
      s.openNoteTab('a');
      s.openNoteTab('b');
      await s.openItemIn(o.other.id, 'x');
      // Only the open workspace's tabs are in the strip the keys walk.
      expect(s.tabs.map((t) => t.id), ['x']);
      await s.switchSpace(o.catalog.userSpaceId!);
      expect(s.tabs.map((t) => t.id), ['a', 'b']);
    });
  });

  group('workspace clarity cues', () {
    testWidgets('the strip starts with a chip naming the workspace', (t) async {
      final o = await _open();
      await _pump(t, o.app);

      expect(_k('workspace-chip'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('workspace-chip'),
          matching: find.byType(WorkspaceAvatar),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('workspace-chip'),
          matching: find.text('Planning'),
        ),
        findsOneWidget,
      );

      await o.app.openItemIn(o.other.id, 'x');
      await t.pumpAndSettle();
      expect(
        find.descendant(of: _k('workspace-chip'), matching: find.text('Other')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('workspace-chip'),
          matching: find.text('Planning'),
        ),
        findsNothing,
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a single workspace shows no chip', (t) async {
      final o = await _open(two: false);
      await _pump(t, o.app);
      expect(_k('workspace-chip'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a rail avatar carries a dot while its workspace has tabs', (
      t,
    ) async {
      final o = await _open();
      await _pump(t, o.app);
      final avatar = _k('rail-ws-${o.other.id}');
      expect(avatar, findsOneWidget);
      expect(
        find.descendant(of: avatar, matching: find.byType(DotBadge)),
        findsNothing,
      );

      await o.app.openItemIn(o.other.id, 'x');
      await o.app.switchSpace(o.catalog.userSpaceId!);
      await t.pumpAndSettle();
      expect(
        find.descendant(of: avatar, matching: find.byType(DotBadge)),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the phone bar names the workspace under the title', (t) async {
      final o = await _open();
      await _pump(t, o.app, size: const Size(360, 640));
      expect(find.text('Planning'), findsWidgets);
      expect(_k('top-subtitle'), findsOneWidget);
      expect(t.widget<Text>(_k('top-subtitle')).data, 'Planning');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the phone bar has no subtitle with one workspace', (t) async {
      final o = await _open(two: false);
      await _pump(t, o.app, size: const Size(360, 640));
      expect(_k('top-subtitle'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });
  });
}
