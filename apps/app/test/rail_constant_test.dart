import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:davdart_app/ui/space_switcher.dart' show switcherSpaces;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// Planning (the user space, never listed) plus workspaces Other and Third,
/// with Other open.
Future<AppState> _app(WidgetTester t, {Size? size}) async {
  t.view.physicalSize = size ?? const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(
    prefs,
    planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
  );
  c.select(c.add('Other').id);
  c.add('Third');
  final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
  await s.load();
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return s;
}

/// The keys of every rail item, in order, plus the divider.
List<String> _railKeys(WidgetTester t) {
  final rail = find.byKey(const Key('icon-rail'));
  final items = find.descendant(
    of: rail,
    matching: find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('rail-'),
    ),
  );
  final out = <(String, double)>[
    for (final e in items.evaluate())
      (
        (e.widget.key! as ValueKey<String>).value,
        (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
      ),
  ];
  // The active tab, count badge and tab dot come and go with the highlight
  // and the data; every item and the divider are what must not change.
  const state = {'rail-tab', 'rail-badge', 'rail-dot'};
  return [
    for (final (k, _) in out)
      if (!state.contains(k)) k,
  ];
}

void main() {
  testWidgets(
    'the rail has the same children in every workspace; the user space is not one',
    (t) async {
      final s = await _app(t);
      final inOther = _railKeys(t);
      final other = s.catalog!.workspaces.firstWhere((e) => e.name == 'Other');
      final third = s.catalog!.workspaces.firstWhere((e) => e.name == 'Third');
      await s.switchSpace(third.id);
      await t.pumpAndSettle();
      expect(_railKeys(t), inOther);
      expect(inOther, contains('rail-ws-${other.id}'));
      expect(inOther, contains('rail-new-workspace'));
      expect(inOther, isNot(contains('rail-group-divider')));
      expect(inOther, isNot(contains('rail-projects')));
      // Order: Home, avatars, plus.
      expect(
        inOther.indexOf('rail-home') < inOther.indexOf('rail-ws-${other.id}') &&
            inOther.indexOf('rail-ws-${other.id}') <
                inOther.indexOf('rail-new-workspace'),
        isTrue,
      );
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('the user space is system storage: not listed, still the Inbox', (
    t,
  ) async {
    final s = await _app(t);
    final user = s.catalog!.userSpaceId!;
    expect(s.catalog!.current, isNot(user));
    expect(_k('rail-ws-$user'), findsNothing);
    expect(s.spaces.map((e) => e.id), isNot(contains(user)));
    expect(switcherSpaces(s).map((e) => e.id), isNot(contains(user)));
    // A request still lands in the user space, from the open workspace.
    expect(await s.sendInboxRequest('crx', 'check the build'), isTrue);
    final stored = await s.catalog!.sourceFor(user).load();
    expect(stored.where(isInboxNote), hasLength(1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('only the highlight moves between workspaces', (t) async {
    final s = await _app(t);
    final other = s.catalog!.workspaces.firstWhere((e) => e.name == 'Other');
    final third = s.catalog!.workspaces.firstWhere((e) => e.name == 'Third');
    bool lit(String id) => t.widget<SectionButton>(_k('rail-ws-$id')).active;
    await s.switchSpace(other.id);
    s.setSection(Section.projects);
    await t.pumpAndSettle();
    expect(lit(other.id), isTrue);
    expect(lit(third.id), isFalse);
    // The open workspace's own avatar opens its panel again.
    s.setSidebarCollapsed(true);
    await t.pumpAndSettle();
    await t.tap(_k('rail-ws-${other.id}'));
    await t.pumpAndSettle();
    expect(s.section, Section.projects);
    expect(_k('projects-view'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'the + sits under the last avatar, the same size, and opens New',
    (t) async {
      final s = await _app(t);
      final third = s.catalog!.workspaces.firstWhere((e) => e.name == 'Third');
      final avatar = t.getRect(_k('rail-ws-${third.id}'));
      final plus = t.getRect(_k('rail-new-workspace'));
      expect(plus.top, greaterThanOrEqualTo(avatar.bottom));
      expect(plus.size, avatar.size);
      expect(plus.left, avatar.left);
      expect(
        t.widget<RailButton>(_k('rail-new-workspace')).label,
        'New workspace',
      );
      expect(find.byIcon(FLucideIcons.plus), findsWidgets);
      await t.tap(_k('rail-new-workspace'));
      await t.pumpAndSettle();
      expect(find.text('New Workspace'), findsOneWidget);
      expect(_k('space-create'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'a workspace Overview uses the dashboard glyph, never the house',
    (t) async {
      final s = await _app(t);
      // Global Home shows no workspace tab strip at all.
      if (s.showsGlobalHome) expect(_k('tab-home'), findsNothing);
      final other = s.catalog!.workspaces.firstWhere((e) => e.name == 'Other');
      await s.switchSpace(other.id);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: _k('tab-home'),
          matching: find.byIcon(FLucideIcons.layoutDashboard),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('tab-home'),
          matching: find.byIcon(FLucideIcons.house),
        ),
        findsNothing,
      );
      // The panel's Overview entry shows the same glyph.
      expect(
        find.descendant(
          of: _k('projects-all'),
          matching: find.byIcon(FLucideIcons.layoutDashboard),
        ),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 1));
    },
  );
}
