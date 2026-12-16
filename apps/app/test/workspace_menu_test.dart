import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// Planning (the user space) plus workspaces Other and Third; Third is open.
Future<(AppState, String, String)> _app(WidgetTester t) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(
    prefs,
    planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
  );
  final other = c.add('Other');
  final third = c.add('Third');
  final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
  await s.load();
  await s.switchSpace(third.id);
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  s.setSection(Section.projects);
  await t.pumpAndSettle();
  return (s, other.id, third.id);
}

/// The ws-menu item keys on screen for [id], in order of appearance.
List<String> _items(WidgetTester t, String id) => [
  for (final a in ['settings', 'refresh', 'hide', 'remove', 'delete-server'])
    if (_k('ws-menu-$a-$id').evaluate().isNotEmpty) a,
];

void main() {
  setUp(() {
    personalSections = true;
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    personalSections = false;
    workspaceListPages = false;
    projectCalendarTab = false;
  });
  testWidgets('the menu opens from the panel header, the page header and a '
      'rail avatar with the same items', (t) async {
    final (s, other, third) = await _app(t);
    // (b) the panel header's ⋯ (the open workspace: no hide or remove).
    await t.tap(_k('ws-menu-panel-$third'));
    await t.pumpAndSettle();
    final fromPanel = _items(t, third);
    expect(fromPanel, ['settings', 'refresh']);
    await t.tapAt(const Offset(1300, 880));
    await t.pumpAndSettle();
    // (c) the workspace page header's ⋯.
    s.showWorkspacePage(WorkspacePage.overview);
    await t.pumpAndSettle();
    await t.tap(_k('ws-menu-$third'));
    await t.pumpAndSettle();
    expect(_items(t, third), fromPanel);
    await t.tapAt(const Offset(1300, 880));
    await t.pumpAndSettle();
    // (a) a right-click on another workspace's rail avatar.
    final mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.addPointer(location: t.getCenter(_k('rail-ws-$other')));
    await mouse.down(t.getCenter(_k('rail-ws-$other')));
    await mouse.up();
    await t.pumpAndSettle();
    // Another workspace also offers hide and remove.
    expect(_items(t, other), ['settings', 'refresh', 'hide', 'remove']);
    // Settings opens the dialog for THAT workspace, not the open one.
    await t.tap(_k('ws-menu-settings-$other'));
    await t.pumpAndSettle();
    expect(find.text('Workspace settings'), findsOneWidget);
    expect(find.text('Other'), findsWidgets);
    expect(_k('space-rename-name'), findsOneWidget);
    expect(
      t.widget<EditableText>(find.byType(EditableText).first).controller.text,
      'Other',
    );
    await t.tap(_k('dialog-close'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the user space offers only Settings and Refresh', (t) async {
    final (s, _, _) = await _app(t);
    final user = s.catalog!.userSpaceId!;
    await s.switchSpace(user);
    await t.pumpAndSettle();
    // The user space's Overview is Home (no page header menu); its personal
    // pages carry the workspace menu like any other workspace's.
    await t.tap(_k('rail-tasks'));
    await t.pumpAndSettle();
    expect(_k('ws-page-tasks'), findsOneWidget);
    await t.tap(_k('ws-menu-$user'));
    await t.pumpAndSettle();
    expect(_items(t, user), ['settings', 'refresh']);
    await t.pump(const Duration(seconds: 1));
  });
}
