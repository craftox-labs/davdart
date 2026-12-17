import 'package:davdart/davdart.dart';

import 'workspace_stats.dart' show workItems;

/// What Home's Calendar narrows by beyond the calendar's own filter: whether
/// tasks and cards are limited to the viewer's ([mineOnly], events always
/// show) and which workspaces are kept ([spaces], empty for every one).
class HomeCalendarScope {
  const HomeCalendarScope({this.mineOnly = true, this.spaces = const {}});
  final bool mineOnly;
  final Set<String> spaces;

  /// How many settings differ from the default, for the Filter's badge.
  int get active => (mineOnly ? 0 : 1) + (spaces.isEmpty ? 0 : 1);

  HomeCalendarScope copyWith({bool? mineOnly, Set<String>? spaces}) =>
      HomeCalendarScope(
        mineOnly: mineOnly ?? this.mineOnly,
        spaces: spaces ?? this.spaces,
      );
}

/// The items Home's Calendar draws: [events], and dated [tasks] (a dated card
/// is one, built from its header) with the workspace each belongs to.
class HomeCalendarFeed {
  const HomeCalendarFeed({
    required this.events,
    required this.tasks,
    required this.spaceOf,
  });
  final List<Event> events;
  final List<Task> tasks;

  /// The workspace id of an item by uid.
  final Map<String, String> spaceOf;
}

/// Home's Calendar source from the cross-Space lists. A task or card counts
/// when it is assigned to [me] (only with [HomeCalendarScope.mineOnly]; an
/// unassigned one is not mine here, as on My issues); a card needs a due day
/// and is not done. Events are never cut by assignee. Only workspaces for
/// which [visible] holds, and in [HomeCalendarScope.spaces] when that is not
/// empty, are read.
HomeCalendarFeed buildHomeCalendarFeed({
  required Iterable<({String spaceId, Task item})> tasks,
  required Iterable<({String spaceId, Note item})> cards,
  required Iterable<({String spaceId, Event item})> events,
  required String me,
  required HomeCalendarScope scope,
  required bool Function(String spaceId) visible,
}) {
  final who = cleanName(me);
  bool keep(String id) =>
      visible(id) && (scope.spaces.isEmpty || scope.spaces.contains(id));
  bool mine(List<String> lines) => !scope.mineOnly || assigneeOf(lines) == who;
  final spaceOf = <String, String>{};
  final outTasks = <Task>[];
  for (final (:spaceId, :item) in tasks) {
    if (!keep(spaceId) || !mine(item.extraLines)) continue;
    outTasks.add(item);
    spaceOf[item.uid] = spaceId;
  }
  final cardList = [
    for (final c in cards)
      if (keep(c.spaceId) && mine(c.item.extraLines)) c,
  ];
  final due = {
    for (final i in workItems(const [], [for (final c in cardList) c.item]))
      if (i.due != null) i.uid: i.due!,
  };
  for (final (:spaceId, :item) in cardList) {
    final d = due[item.uid];
    if (d == null) continue;
    outTasks.add(
      Task(
        uid: item.uid,
        summary: item.summary,
        due: ICalDate.date(d.year, d.month, d.day),
        extraLines: item.extraLines,
      ),
    );
    spaceOf[item.uid] = spaceId;
  }
  final outEvents = <Event>[];
  for (final (:spaceId, :item) in events) {
    if (!keep(spaceId)) continue;
    outEvents.add(item);
    spaceOf[item.uid] = spaceId;
  }
  return HomeCalendarFeed(events: outEvents, tasks: outTasks, spaceOf: spaceOf);
}
