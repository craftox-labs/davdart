import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/workspace_stats.dart';
import 'package:davdart_app/ui/status_breakdown_card.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:davdart_app/ui/upcoming_card.dart';
import 'package:flutter/material.dart';
import 'package:davdart_app/ui/count_badge.dart' show CountBadge;
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Future<void> _pump(WidgetTester t, Widget card) async {
  t.view.physicalSize = const Size(600, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      builder: (c, child) => FTheme(
        data: buildTheme(Brightness.light, touch: true),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: card)),
    ),
  );
}

WorkspaceStats _stats(List<Task> tasks) => WorkspaceStats.compute(
  projects: const [],
  tasks: tasks,
  notes: const [],
  events: const [],
  projectOf: (_) => null,
  now: DateTime.utc(2026, 12, 5, 12),
);

Widget _card(WorkspaceStats s) => StatusBreakdownCard(
  title: 'Board progress',
  byStatus: s.byStatus,
  total: s.taskTotal,
  empty: 'No cards yet',
  keyPrefix: 'x',
);

Task _task(String uid, String status) =>
    Task(uid: uid, summary: uid, status: status);

void main() {
  testWidgets('by status: counts, shares and keys follow the prefix', (
    t,
  ) async {
    final s = _stats([
      _task('a', 'NEEDS-ACTION'),
      _task('b', 'COMPLETED'),
      _task('c', 'COMPLETED'),
      _task('d', 'COMPLETED'),
    ]);
    await _pump(t, _card(s));
    expect(find.byKey(const Key('x-by-status')), findsOneWidget);
    expect(
      t.widget<CountBadge>(find.byKey(const Key('x-count-done'))).count,
      3,
    );
    expect(t.widget<Text>(find.byKey(const Key('x-share-done'))).data, '75%');
  });

  testWidgets('by status: no tasks shows the shared empty state', (t) async {
    await _pump(t, _card(_stats([])));
    expect(find.byKey(const Key('x-by-status-empty')), findsOneWidget);
  });

  testWidgets('upcoming: rows open their item; empty state without items', (
    t,
  ) async {
    final day = DateTime.utc(2026, 12, 6);
    final item = UpcomingItem(
      uid: 'u1',
      title: 'Ship it',
      isEvent: false,
      day: day,
      at: day,
    );
    UpcomingItem? opened;
    await _pump(
      t,
      UpcomingCard(
        keyPrefix: 'up',
        items: [item],
        now: DateTime.utc(2026, 12, 5, 12),
        onOpen: (i) => opened = i,
      ),
    );
    await t.tap(find.byKey(Key('up-${item.id}')));
    await t.pump(const Duration(seconds: 1));
    expect(opened?.uid, 'u1');
    await _pump(
      t,
      UpcomingCard(
        keyPrefix: 'up',
        items: const [],
        now: DateTime.utc(2026, 12, 5, 12),
        onOpen: (_) {},
      ),
    );
    expect(find.byKey(const Key('up-empty')), findsOneWidget);
  });
}
