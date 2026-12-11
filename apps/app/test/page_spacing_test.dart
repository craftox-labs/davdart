import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

/// Spacing roles across page families: the roles are aliases on the scale
/// (`tokens.dart`), so a page's padding is asserted through them, not numbers.
/// The two risks the roles change carried: panel bottom padding dropped from
/// `huge` to the page role, and board columns now sit `pagePaddingH` in.
final _t = Tokens.light;
final _p = Tokens.light.phone;

Finder _k(String k) => find.byKey(Key(k));

Note _inbox(String uid, String title, {int minutesAgo = 5}) => buildInboxNote(
  uid: uid,
  title: title,
  body: '',
  recipient: 'tm',
  from: 'tm',
  reason: InboxReason.captured,
  now: DateTime.now().toUtc().subtract(Duration(minutes: minutesAgo)),
);

/// Enough rows that the Inbox page scrolls at any test width, plus a
/// project for the Overview page.
List<Note> _seed() => [
  Note(uid: 'doc', summary: 'Spec', lastModified: DateTime.now().toUtc()),
  for (var i = 0; i < 20; i++) _inbox('i$i', 'Row number $i', minutesAgo: i),
  Note(
    uid: 'proj-container',
    summary: 'Projects',
    categories: const [folderTag, projectsTag],
  ),
  Note(
    uid: 'proj',
    summary: 'Test project',
    parentUid: 'proj-container',
    categories: const [folderTag],
  ),
];

Future<AppState> _app(WidgetTester t, Size size) async {
  final s = await pumpTasksApp(t, size: size, notes: _seed());
  await s.activateTab(null);
  await t.pumpAndSettle();
  return s;
}

/// The rows of the Inbox list, in list order.
Finder _inboxRows() => find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith('nav-inbox-'),
);

EdgeInsets _scrollPadding(WidgetTester t, String key) =>
    t
            .widget<SingleChildScrollView>(
              find.descendant(
                of: _k(key),
                matching: find.byType(SingleChildScrollView),
              ),
            )
            .padding
        as EdgeInsets;

void main() {
  testWidgets('home scroll uses the page roles and leaves room for the fab', (
    t,
  ) async {
    await _app(t, const Size(390, 800));
    expect(
      _scrollPadding(t, 'home-page'),
      EdgeInsets.fromLTRB(
        _p.space.pagePaddingH,
        _p.space.pagePaddingTop,
        _p.space.pagePaddingH,
        _p.space.pagePaddingBottom + _t.sizes.fabClearance,
      ),
    );
    // No fab over a narrow board page, so no extra room under it.
    expect(find.byKey(const Key('bar-add')), findsOneWidget);
  });

  testWidgets('project overview scroll uses the page roles', (t) async {
    final s = await _app(t, const Size(390, 800));
    s.openProjectTab('proj');
    await t.pumpAndSettle();
    final p = _scrollPadding(t, 'overview-page');
    expect(p.left, _p.space.pagePaddingH);
    expect(p.right, _p.space.pagePaddingH);
    expect(p.top, _p.space.pagePaddingTop);
    expect(p.bottom, _p.space.pagePaddingBottom + _t.sizes.fabClearance);
  });

  testWidgets('the Inbox page scroll uses the page roles', (t) async {
    // Below the split view, which scrolls its two panes instead.
    final s = await _app(t, const Size(900, 900));
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    expect(
      _scrollPadding(t, 'ws-page-inbox'),
      EdgeInsets.fromLTRB(
        _t.space.pagePaddingH,
        _t.space.pagePaddingTop,
        _t.space.pagePaddingH,
        // No fab room on wide (the + is the phone's).
        _t.space.pagePaddingBottom,
      ),
    );
    // The list ends one page padding above the pane.
    await t.drag(_k('ws-page-inbox'), const Offset(0, -3000));
    await t.pumpAndSettle();
    final last = t.getRect(_inboxRows().last);
    final view = t.getRect(_k('ws-page-inbox'));
    expect(view.bottom - last.bottom, closeTo(_t.space.pagePaddingBottom, 1));
  });

  testWidgets('the Inbox page last row clears the mobile bar on a phone', (
    t,
  ) async {
    final s = await _app(t, const Size(390, 800));
    s.showPersonalPage(Section.inbox);
    await t.pumpAndSettle();
    await t.drag(_k('ws-page-inbox'), const Offset(0, -3000));
    await t.pumpAndSettle();
    final last = t.getRect(_inboxRows().last);
    final bar = t.getRect(_k('mobile-bar'));
    expect(last.bottom, lessThanOrEqualTo(bar.top));
    // The fab sits over the page's clearance, not over the last row.
    expect(_k('bar-add'), findsOneWidget);
  });
}
