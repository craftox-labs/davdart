import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/portfolio_rules.dart';
import 'package:davdart_app/state/workspace_stats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Note _update(String uid, String project, String health, DateTime at) => Note(
  uid: uid,
  summary: 'Status update',
  parentUid: project,
  categories: [updateTag],
  description: formatUpdateBody(health, 'x'),
  created: at,
);

void main() {
  final now = DateTime.utc(2026, 12, 17, 12);
  final proj = Note(
    uid: 'p',
    summary: 'P',
    description: 'due: 2027-01-31\n\nabout',
  );
  final card = Note(
    uid: 'c',
    summary: 'card',
    categories: [cardTag],
    description: 'status: done',
  );
  final card2 = Note(
    uid: 'c2',
    summary: 'card2',
    categories: [cardTag],
    description: 'status: todo\ndue: 2026-12-01',
  );
  final items = workItems([mkTask('t', days: 3)], [card, card2]);
  String? inP(String uid) => 'p';

  test('portfolio: card progress, own due, latest health, stale', () {
    final fresh = _update(
      'u1',
      'p',
      'at-risk',
      now.subtract(const Duration(days: 2)),
    );
    final e = buildPortfolio(
      projects: [proj],
      items: items,
      updates: [
        fresh,
        _update('u0', 'p', 'on-track', now.subtract(const Duration(days: 40))),
      ],
      projectOf: inP,
      now: now,
    ).single;
    expect((e.cardsDone, e.cardsTotal), (1, 2));
    expect(e.due, DateTime.utc(2027, 1, 31));
    expect((e.health, e.stale), ('at-risk', false));
    expect(e.row.overdue, 1);

    final old = buildPortfolio(
      projects: [proj],
      items: items,
      updates: [
        _update('u0', 'p', 'on-track', now.subtract(const Duration(days: 40))),
      ],
      projectOf: inP,
      now: now,
    ).single;
    expect((old.health, old.stale), ('on-track', true));
    expect(
      buildPortfolio(
        projects: [proj],
        items: items,
        updates: const [],
        projectOf: inP,
        now: now,
      ).single.health,
      isNull,
    );
  });

  test('attention: overdue and unassigned open items in projects only', () {
    final a = attentionOf(
      items: items,
      projectOf: (uid) => uid == 't' ? null : 'p',
      assigneeOf: (uid) => uid == 'c2' ? 'tm' : null,
      now: now,
    );
    expect(a.overdue.map((i) => i.uid), ['c2']);
    // t is in no project, c is done, c2 is assigned.
    expect(a.unassigned, isEmpty);
    expect(cardsByStatus(items), {'done': 1, 'todo': 1});
    expect(overdueByProject(items, inP, now), {'p': 1});
  });
}
