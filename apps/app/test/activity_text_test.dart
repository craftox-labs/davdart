import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/event_rules.dart';
import 'package:flutter_test/flutter_test.dart';

ActivityEntry _change(String field, String? o, String? n) => ActivityEntry(
  id: 'a',
  time: DateTime.utc(2026, 12, 1),
  actor: 'tm',
  actorKind: 'human',
  uid: 'u',
  itemKind: 'task',
  title: 'T',
  action: 'change',
  changes: [ActivityChange(field, o, n)],
);

void main() {
  final now = DateTime(2026, 12, 18);

  test('dates read as day labels, not ISO text', () {
    expect(activityValueLabel('due', '20261208', now), 'Tue 8 Dec');
    expect(
      activityValueLabel('start', '20261208T093000Z', now),
      'Tue 8 Dec, 09:30',
    );
    expect(activityValueLabel('title', 'x', now), 'x');
    final s = activitySentence(
      _change('due', '20261208', '20261218'),
      valueOf: (f, v) => activityValueLabel(f, v, now),
    );
    expect(s, 'tm changed due from Tue 8 Dec to Fri 18 Dec');
  });

  test('a parent reads as its title, else "a folder" in the app', () {
    final e = _change('parent', null, 'davdart-1-abc');
    expect(
      activitySentence(e, labelOf: (_) => 'Alpha'),
      'tm moved this under "Alpha"',
    );
    expect(
      activitySentence(e, labelOf: (_) => null),
      'tm moved this under a folder',
    );
    // Without a lookup (CLI, MCP) the uid stays, so an agent knows the folder.
    expect(activitySentence(e), 'tm moved this under davdart-1-abc');
  });
}
