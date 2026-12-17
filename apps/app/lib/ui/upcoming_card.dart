import 'package:flutter/widgets.dart';

import '../state/event_rules.dart';
import '../state/workspace_stats.dart';
import 'empty_state.dart';
import 'home_board.dart' show eventKindIcon, kindIcon;
import 'parts.dart' show ItemRow;
import 'section_card.dart';
import 'section_label.dart';

/// The next events and due tasks as one card. Shared by the workspace
/// Overview (with the project each belongs to) and the personal Home. Rows are
/// keyed `<keyPrefix>-<id>`; [wrap] lets a page add its keyboard-row chrome
/// around each row.
class UpcomingCard extends StatelessWidget {
  const UpcomingCard({
    super.key,
    required this.items,
    required this.now,
    required this.keyPrefix,
    required this.onOpen,
    this.wrap,
    this.action,
    this.title = 'Upcoming',
    this.groupByDay = false,
  });
  final List<UpcomingItem> items;
  final DateTime now;
  final String keyPrefix;
  final void Function(UpcomingItem item) onOpen;

  /// Wraps a row (given the item and the row built for it); null leaves it.
  final Widget Function(UpcomingItem item, Widget row)? wrap;

  /// Optional header action, e.g. a 'See all' link.
  final Widget? action;

  /// The card's heading.
  final String title;

  /// Puts a day heading above each day's rows (the rows then leave the day
  /// out of their note).
  final bool groupByDay;

  @override
  Widget build(BuildContext context) {
    final today = wallDay(wallNow(now));
    return SectionCard(
      key: Key(keyPrefix),
      title: title,
      action: action,
      children: [
        if (items.isEmpty)
          EmptyState(EmptyText.nothingComingUp, key: Key('$keyPrefix-empty'))
        else
          for (final (n, i) in items.indexed) ...[
            if (groupByDay && (n == 0 || items[n - 1].day != i.day))
              SectionLabel(dayLabel(i.day, today), upper: false),
            () {
              final row = ItemRow(
                key: wrap == null ? Key('$keyPrefix-${i.id}') : null,
                icon: i.isEvent
                    ? eventKindIcon
                    : kindIcon(!i.isCard, card: i.isCard),
                title: i.title,
                note: [
                  if (!groupByDay) dayLabel(i.day, today),
                  if (i.timed) timeLabel(i.at),
                  ?i.project,
                ].join(' · '),
                onPress: () => onOpen(i),
              );
              return wrap == null ? row : wrap!(i, row);
            }(),
          ],
      ],
    );
  }
}
