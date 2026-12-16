import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// Planning (the user space) plus workspaces Other and Third.
Future<AppState> _app(WidgetTester t, {Size? size}) async {
  t.view.physicalSize = size ?? const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(
    prefs,
    planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
  );
  c.add('Other');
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
  setUp(() => personalSections = true);
  tearDown(() => personalSections = false);
  testWidgets(
    'the rail has the same children in the user space and a workspace',
    (t) async {
      final s = await _app(t);
      final inUser = _railKeys(t);
      expect(s.isUserSpaceMounted, isTrue);
      final other = s.catalog!.spaces.firstWhere((e) => e.name == 'Other');
      await s.switchSpace(other.id);
      await t.pumpAndSettle();
      expect(s.isUserSpaceMounted, isFalse);
      final inWorkspace = _railKeys(t);
      expect(inWorkspace, inUser);
      expect(inUser, contains('rail-ws-${other.id}'));
      expect(inUser, contains('rail-new-workspace'));
      expect(inUser, contains('rail-group-divider'));
      expect(inUser, isNot(contains('rail-projects')));
      // Order: personal group, divider, avatars, plus.
      expect(
        inUser.indexOf('rail-events') < inUser.indexOf('rail-group-divider') &&
            inUser.indexOf('rail-group-divider') <
                inUser.indexOf('rail-ws-${other.id}') &&
            inUser.indexOf('rail-ws-${other.id}') <
                inUser.indexOf('rail-new-workspace'),
        isTrue,
      );
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('only the highlight moves between workspaces', (t) async {
    final s = await _app(t);
    final other = s.catalog!.spaces.firstWhere((e) => e.name == 'Other');
    final third = s.catalog!.spaces.firstWhere((e) => e.name == 'Third');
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
      final third = s.catalog!.spaces.firstWhere((e) => e.name == 'Third');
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
    'a hairline divider, inset to the item column, splits the groups',
    (t) async {
      final s = await _app(t);
      final tk = Tokens.light;
      final rule = t.getRect(
        find.descendant(
          of: _k('rail-group-divider'),
          matching: find.byType(Container),
        ),
      );
      final rail = t.getRect(_k('icon-rail'));
      final events = t.getRect(_k('rail-events'));
      final first = t.getRect(
        _k(
          'rail-ws-${s.catalog!.spaces.firstWhere((e) => e.name == 'Other').id}',
        ),
      );
      expect(rule.top, greaterThanOrEqualTo(events.bottom));
      expect(rule.bottom, lessThanOrEqualTo(first.top));
      expect(rule.height, tk.borders.hairline);
      // Inset to the item column: neither edge to edge nor wider than an item.
      expect(rule.left, greaterThan(rail.left));
      expect(rule.width, tk.sizes.railItem);
      expect(rule.center.dx, rail.center.dx);
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'a workspace Overview uses the dashboard glyph, never the house',
    (t) async {
      final s = await _app(t);
      // Personal Home keeps the house.
      expect(
        find.descendant(
          of: _k('tab-home'),
          matching: find.byIcon(FLucideIcons.house),
        ),
        findsOneWidget,
      );
      final other = s.catalog!.spaces.firstWhere((e) => e.name == 'Other');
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
