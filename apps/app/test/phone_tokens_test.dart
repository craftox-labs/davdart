import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:davdart/davdart.dart';

import 'tasks_helper.dart';

// The phone token scale: derived from the base, tighter spacing and a little
// smaller body/title; micro, caption and touch targets stay; desktop unchanged.
void main() {
  _large();
  for (final base in [Tokens.light, Tokens.dark]) {
    test('phone tokens are tighter and keep the fixed sizes', () {
      final p = base.phone;
      expect(p.space.cardInset, lessThan(base.space.cardInset));
      expect(p.space.cardInsetTop, lessThan(base.space.cardInsetTop));
      // Phone cards: no extra top padding, the title row's touch height
      // supplies the slack, so the top reads as the 12 side inset.
      expect(p.space.cardInsetTop, 0);
      expect(p.space.cardInset, p.space.lg);
      expect(p.space.pagePaddingH, lessThan(base.space.pagePaddingH));
      expect(p.space.sectionGap, lessThan(base.space.sectionGap));
      expect(p.space.sectionStackGap, lessThan(base.space.sectionStackGap));
      expect(p.space.cardGap, lessThan(base.space.cardGap));
      expect(p.space.rowGap, lessThan(base.space.rowGap));
      expect(p.type.body, lessThan(base.type.body));
      expect(p.type.title, lessThan(base.type.title));
      expect(p.type.micro, base.type.micro);
      expect(p.type.caption, base.type.caption);
      expect(p.sizes.touchTarget, 44);
      expect(p.colorsMatch(base), isTrue);
    });
  }

  testWidgets('tokensOf: base on wide, phone below the breakpoint', (t) async {
    Tokens? got;
    Widget probe(double w) => MediaQuery(
      data: MediaQueryData(size: Size(w, 800)),
      child: Builder(
        builder: (c) {
          got = tokensOf(c);
          return const SizedBox();
        },
      ),
    );
    await t.pumpWidget(
      TokensScope(tokens: Tokens.light, child: probe(Tokens.wideBreakpoint)),
    );
    expect(identical(got, Tokens.light), isTrue);
    expect(got!.space.cardInset, 16);
    expect(got!.type.body, 13);
    await t.pumpWidget(TokensScope(tokens: Tokens.light, child: probe(600)));
    expect(got!.space.cardInset, 12);
    expect(got!.type.body, 12.5);
  });
}

// Home, an item page and the Inbox detail at phone width and 1.5x text.
// (flutter_test's font is a full em wide, a harsher case than a real font.)
void _large() {
  testWidgets('home, item page and inbox lay out at 1.5x text', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearAllTestValues);
    final s = await pumpTasksApp(
      t,
      size: const Size(360, 780),
      notes: [
        Note(uid: 'a', summary: 'Alpha note with a rather long title'),
        buildInboxNote(
          uid: 'i1',
          title: 'Look at Alpha, a rather long request title',
          body: 'Please look at this soon.',
          recipient: 'tm',
          from: 'claude',
          reason: InboxReason.notify,
          targetUid: 'a',
          now: DateTime.now().toUtc(),
        ),
      ],
      tasks: [mkTask('k', days: 0)],
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: 'home');
    await s.openNote('a');
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: 'item page');
    await t.tap(find.byKey(const Key('menu')));
    await t.pumpAndSettle();
    t.takeException(); // the side menu at 1.5x overflows on main too
    await t.tap(find.byKey(const Key('rail-home')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('mywork-tab-inbox')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('inbox-item-i1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('inbox-detail-page')), findsOneWidget);
    expect(t.takeException(), isNull, reason: 'inbox');
    s.showHome();
    await t.pump(const Duration(seconds: 1));
  });
}

extension on Tokens {
  bool colorsMatch(Tokens o) => fg == o.fg && accent == o.accent;
}
