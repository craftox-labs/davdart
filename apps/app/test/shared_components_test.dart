import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/page_header.dart';
import 'package:davdart_app/ui/top_tab.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Future<void> _pumpWidget(
  WidgetTester t,
  Widget child, {
  double width = 400,
  double? height,
}) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    FTheme(
      data: buildTheme(Brightness.light, touch: false),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: Size(width, 800)),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: height, child: child),
          ),
        ),
      ),
    ),
  );
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() => personalSections = true);
  tearDown(() => personalSections = false);
  const tokens = Tokens.light;

  group('TopTabPill alone', () {
    testWidgets('is as tall as the pane header and shows icon and label', (
      t,
    ) async {
      await _pumpWidget(
        t,
        TopTabPill(icon: FLucideIcons.house, label: 'Short', onPress: () {}),
        height: tokens.sizes.paneHeader,
      );
      expect(t.getSize(_k('space-chip')).height, tokens.sizes.paneHeader);
      expect(find.text('Short'), findsOneWidget);
      expect(find.byIcon(FLucideIcons.house), findsOneWidget);
      expect(_k('top-title'), findsOneWidget);
    });

    testWidgets('a long label ellipsizes inside the width', (t) async {
      await _pumpWidget(
        t,
        TopTabPill(
          icon: FLucideIcons.house,
          label: 'A very long label that cannot possibly fit in this pill ' * 3,
          onPress: () {},
        ),
        width: 260,
        height: tokens.sizes.paneHeader,
      );
      final text = t.widget<Text>(_k('top-title'));
      expect(text.overflow, TextOverflow.ellipsis);
      expect(text.maxLines, 1);
      expect(t.getSize(_k('space-chip')).width, lessThanOrEqualTo(260));
      expect(t.takeException(), isNull);
    });

    testWidgets('labelKey replaces the default key; a tap calls onPress', (
      t,
    ) async {
      var taps = 0;
      await _pumpWidget(
        t,
        TopTabPill(
          icon: FLucideIcons.house,
          label: 'Named',
          labelKey: const Key('custom-label'),
          onPress: () => taps++,
        ),
        height: tokens.sizes.paneHeader,
      );
      expect(_k('custom-label'), findsOneWidget);
      expect(_k('top-title'), findsNothing);
      await t.tap(_k('space-chip'));
      await t.pump(const Duration(milliseconds: 200));
      expect(taps, 1);
    });
  });

  group('PageHeaderRow alone', () {
    testWidgets('is pane-header tall, with title, switcher and actions', (
      t,
    ) async {
      var compact = false;
      await _pumpWidget(
        t,
        PageHeaderRow(
          title: 'Page',
          textKey: const Key('t'),
          switcher: (c) {
            compact = c;
            return const SizedBox(key: Key('sw'), width: 40, height: 20);
          },
          actions: const [
            SizedBox(key: Key('a1'), width: 30, height: 20),
            SizedBox(key: Key('a2'), width: 30, height: 20),
          ],
        ),
        width: 800,
      );
      expect(t.getSize(_k('page-header')).height, tokens.sizes.paneHeader);
      expect(t.getSize(_k('page-header')).width, 800);
      final title = t.getRect(_k('t'));
      final sw = t.getRect(_k('sw'));
      final a1 = t.getRect(_k('a1'));
      final a2 = t.getRect(_k('a2'));
      expect(title.right, lessThanOrEqualTo(sw.left));
      expect(sw.right, lessThanOrEqualTo(a1.left));
      expect(a1.right, lessThanOrEqualTo(a2.left));
      // Actions sit at the right edge, inside the horizontal padding.
      expect(a2.right, 800 - tokens.space.md);
      // 800 fits the full pill, so the switcher is built with labels.
      expect(compact, isFalse);
    });

    testWidgets('a narrow row builds the switcher compact', (t) async {
      var compact = false;
      await _pumpWidget(
        t,
        PageHeaderRow(
          title: 'Page',
          switcher: (c) {
            compact = c;
            return const SizedBox(key: Key('sw'), width: 40, height: 20);
          },
          actions: const [SizedBox(key: Key('a1'), width: 30, height: 20)],
        ),
        width: 600,
      );
      expect(compact, isTrue);
      expect(t.takeException(), isNull);
    });

    Widget header() => PageHeaderRow(
      switcherFirst: true,
      switcher: (c) => const SizedBox(key: Key('sw'), width: 160, height: 20),
      actions: const [
        SizedBox(key: Key('a1'), width: 32, height: 20),
        SizedBox(key: Key('a2'), width: 170, height: 20),
      ],
    );

    testWidgets('a centred pill leaves the actions their full width '
        'from 530 to 760', (t) async {
      // Widths that centre the pill beside the 202dp of actions.
      final centred = {640.0, 760.0};
      for (final width in [530.0, 560.0, 580.0, 640.0, 760.0]) {
        await _pumpWidget(t, header(), width: width);
        expect(t.takeException(), isNull, reason: '$width');
        final a1 = t.getRect(_k('a1'));
        final a2 = t.getRect(_k('a2'));
        expect(a2.right, width - tokens.space.md, reason: '$width');
        if (width == 530) {
          // Too narrow for the pill: it is dropped, the actions stay.
          expect(find.byKey(const Key('sw')), findsNothing);
          continue;
        }
        final sw = t.getRect(_k('sw'));
        expect(a1.left, greaterThanOrEqualTo(sw.right), reason: '$width');
        expect(sw.left, greaterThanOrEqualTo(0), reason: '$width');
        if (centred.contains(width)) {
          expect(sw.center.dx, closeTo(width / 2, 1), reason: '$width');
        } else {
          expect(sw.center.dx, lessThan(width / 2), reason: '$width');
        }
      }
    });

    testWidgets('the compact layout mirrors in RTL', (t) async {
      for (final width in [580.0, 640.0]) {
        await _pumpWidget(
          t,
          Directionality(textDirection: TextDirection.rtl, child: header()),
          width: width,
        );
        expect(t.takeException(), isNull, reason: '$width');
        final a1 = t.getRect(_k('a1'));
        final a2 = t.getRect(_k('a2'));
        final sw = t.getRect(_k('sw'));
        expect(a2.left, tokens.space.md, reason: '$width');
        expect(sw.left, greaterThanOrEqualTo(a1.right), reason: '$width');
        expect(sw.right, lessThanOrEqualTo(width), reason: '$width');
        if (width == 640) {
          expect(sw.center.dx, closeTo(width / 2, 1));
        } else {
          expect(sw.center.dx, greaterThan(width / 2));
        }
      }
    });

    testWidgets('a long title does not push the actions out', (t) async {
      await _pumpWidget(
        t,
        PageHeaderRow(
          title: 'Long title ' * 30,
          textKey: const Key('t'),
          actions: const [SizedBox(key: Key('a1'), width: 30, height: 20)],
        ),
        width: 300,
      );
      expect(t.getRect(_k('a1')).right, 300 - tokens.space.md);
      expect(
        t.getRect(_k('t')).right,
        lessThanOrEqualTo(t.getRect(_k('a1')).left),
      );
      expect(t.takeException(), isNull);
    });
  });

  group('call sites use the shared widgets', () {
    testWidgets('phone Home: one TopTabPill, no PageHeaderRow', (t) async {
      final s = await pumpTasksApp(t, size: const Size(390, 800));
      expect(s.activeTab, isNull);
      expect(find.byType(TopTabPill), findsOneWidget);
      expect(find.byType(PageHeaderRow), findsNothing);
      expect(
        find.descendant(of: find.byType(TopTabPill), matching: _k('top-title')),
        findsOneWidget,
      );
      expect(t.getSize(_k('space-chip')).height, tokens.sizes.paneHeader);
    });

    testWidgets('phone project page: the same TopTabPill', (t) async {
      final s = await pumpHomeApp(t, size: const Size(390, 800));
      expect(s.mainProjectUid, testProjectUid);
      expect(find.byType(TopTabPill), findsOneWidget);
      expect(find.byType(PageHeaderRow), findsNothing);
      expect(
        t.widget<TopTabPill>(find.byType(TopTabPill)).label,
        s.mainPageTitle,
      );
      expect(t.getSize(_k('space-chip')).height, tokens.sizes.paneHeader);
    });

    testWidgets('phone item page: the same TopTabPill', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n1', summary: 'Item one')],
        size: const Size(390, 800),
      );
      s.openNoteTab('n1');
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(TopTabPill), findsOneWidget);
      expect(find.byType(PageHeaderRow), findsNothing);
      expect(t.widget<TopTabPill>(find.byType(TopTabPill)).label, 'Item one');
    });

    testWidgets('desktop Home: one PageHeaderRow naming the page', (t) async {
      await pumpTasksApp(t);
      expect(find.byType(PageHeaderRow), findsOneWidget);
      expect(find.byType(TopTabPill), findsNothing);
      expect(t.widget<PageHeaderRow>(find.byType(PageHeaderRow)).title, 'Home');
      expect(t.getSize(_k('page-header')).height, tokens.sizes.paneHeader);
    });

    testWidgets('desktop project page: one PageHeaderRow, project title', (
      t,
    ) async {
      final s = await pumpHomeApp(t);
      expect(find.byType(PageHeaderRow), findsOneWidget);
      expect(find.byType(TopTabPill), findsNothing);
      // The project's tab names it, so the header row has no title; the
      // switcher is the page's own row under it.
      final row = t.widget<PageHeaderRow>(find.byType(PageHeaderRow));
      expect(row.title, isNull);
      expect(find.byType(PageSwitcherRow), findsOneWidget);
      expect(s.mainPageTitle, isNotEmpty);
      expect(_k('page-title'), findsNothing);
    });

    testWidgets(
      'desktop header carries the page actions; the switcher sits under it',
      (t) async {
        await pumpHomeApp(t);
        final row = t.widget<PageHeaderRow>(find.byType(PageHeaderRow));
        expect(row.actions, isNotEmpty);
        // The project page's tab pill is the shared switcher row under it.
        expect(
          find.descendant(
            of: find.byType(PageSwitcherRow),
            matching: _k('proj-tabs'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
