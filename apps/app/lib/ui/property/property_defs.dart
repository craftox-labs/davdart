import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../state/app_state.dart' show boardOrder;
import '../../state/event_rules.dart' show eventStatusWords;
import 'option_picker.dart';

export '../../state/task_rules.dart' show priorityOfBucket;

/// One property of an item: its [id] (keys and sheet names), the row [label]
/// and its [icon]. Rows, menus, dialogs and cards all read these, so renaming
/// a property or changing its icon is one edit here.
class PropertyDef {
  const PropertyDef(this.id, this.label, this.icon, {this.date = false});
  final String id;
  final String label;
  final IconData icon;

  /// A date property: its empty prompt says "Add", the others "Set".
  final bool date;

  /// The menu entry that edits it ("Set status").
  String get setLabel => 'Set ${label.toLowerCase()}';

  /// The phone chip's prompt while the property has no value ("Set status",
  /// "Add due").
  String get emptyLabel => date ? 'Add ${label.toLowerCase()}' : setLabel;
}

/// Every property the pickers edit.
abstract final class Props {
  static const status = PropertyDef('status', 'Status', FLucideIcons.circleDot);
  static const priority = PropertyDef(
    'priority',
    'Priority',
    FLucideIcons.flag,
  );
  static const due = PropertyDef(
    'due',
    'Due',
    FLucideIcons.calendar,
    date: true,
  );
  static const start = PropertyDef(
    'start',
    'Start',
    FLucideIcons.calendarRange,
  );
  static const labels = PropertyDef('tags', 'Labels', FLucideIcons.tag);
  static const parent = PropertyDef(
    'parent',
    'Belongs to',
    FLucideIcons.folderKanban,
  );

  static const assignee = PropertyDef(
    'assignee',
    'Assignee',
    FLucideIcons.user,
  );

  static const project = PropertyDef(
    'project',
    'Project',
    FLucideIcons.folderKanban,
  );

  static const when = PropertyDef('when', 'When', FLucideIcons.calendar);
  static const repeats = PropertyDef('repeats', 'Repeats', FLucideIcons.repeat);
  static const where = PropertyDef('where', 'Where', FLucideIcons.mapPin);
  static const completed = PropertyDef(
    'completed',
    'Completed',
    FLucideIcons.check,
  );

  /// The menu and command entry that moves an item under another one.
  static const moveLabel = 'Move to project…';
  static const moveIcon = FLucideIcons.folderInput;

  /// The label of the "no value" row of the priority picker.
  static const noPriority = 'No priority';
  static const noStatus = 'No status';
  static const noProject = 'No project';
  static const noAssignee = 'Unassigned';
}

/// The task board statuses as (board word, shown word).
const statusWords = [
  ('backlog', 'Backlog'),
  ('todo', 'To do'),
  ('doing', 'Doing'),
  ('blocked', 'Blocked'),
  ('review', 'Review'),
  ('done', 'Done'),
  ('canceled', 'Canceled'),
];

/// [statusWords] a list's Status filter offers: every status but 'canceled',
/// whose items no list shows (so choosing it could only empty the page).
final filterStatusWords = [
  for (final e in statusWords)
    if (e.$1 != 'canceled') e,
];

/// The label a board status shows everywhere ('Doing' for `doing`, ...).
String statusWordOf(String? status) => statusWords
    .firstWhere(
      (e) => e.$1 == status,
      orElse: () => (status ?? '', status ?? ''),
    )
    .$2;

/// Priority as the three buckets the pickers offer (RFC 5545: 1-4 high,
/// 5 medium, 6-9 low, 0 or none).
String priorityBucket(int? p) => p == null || p <= 0
    ? 'none'
    : p <= 4
    ? 'high'
    : p == 5
    ? 'medium'
    : 'low';

/// The label a priority bucket shows ('High'); stored words stay lowercase.
String priorityText(String bucket) => bucket == 'none'
    ? Props.noPriority
    : bucket[0].toUpperCase() + bucket.substring(1);

/// The status choices of a task; `done` is off while [blocked] holds it back.
List<PickerOption<String>> taskStatusOptions({bool blocked = false}) => [
  for (final e in statusWords)
    PickerOption(e.$1, e.$2, dot: e.$1, enabled: !(e.$1 == 'done' && blocked)),
];

/// The status choices of a note (the board columns), without a "none" row.
List<PickerOption<String>> noteStatusOptions() => [
  for (final s in boardOrder) PickerOption(s, statusWordOf(s), dot: s),
];

/// The priority choices (high, medium, low) with each bucket mapped to the
/// picker's value type by [valueOf]; "none" is the picker's clear row.
List<PickerOption<T>> priorityOptions<T>(T Function(String bucket) valueOf) => [
  for (final b in const ['high', 'medium', 'low'])
    PickerOption(valueOf(b), priorityText(b), icon: Props.priority.icon),
];

/// The event status choices: none, confirmed, tentative, cancelled.
List<PickerOption<String>> eventStatusOptions() => [
  for (final (word, label) in eventStatusWords)
    PickerOption(
      word,
      label,
      icon: switch (word) {
        'CONFIRMED' => FLucideIcons.circleCheck,
        'TENTATIVE' => FLucideIcons.circleDot,
        'CANCELLED' => FLucideIcons.x,
        _ => FLucideIcons.circle,
      },
    ),
];
