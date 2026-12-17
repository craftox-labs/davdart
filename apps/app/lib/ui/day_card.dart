import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/home_calendar_rules.dart';
import 'agenda_card.dart';
import 'empty_state.dart';
import 'section_label.dart';
import 'theme.dart';

/// The one picked-day card: a section label with its action row, then either
/// the shared [EmptyState] or the day's event and task rows, both built by the
/// one shared [AgendaRow]. The Calendar page supplies the outer box (its
/// card), the keys and the action.
class DayCard extends StatelessWidget {
  const DayCard({
    super.key,
    required this.state,
    required this.label,
    required this.bucket,
    required this.emptyKey,
    required this.eventRowKey,
    required this.taskRowKey,
    this.emptyText = EmptyText.nothingOnThisDay,
    this.action,
    this.onOpen,
    this.emptyPadding,
    this.feed,
  });

  final AppState state;

  /// Home's Calendar source, when the day holds several workspaces' items.
  final HomeCalendarFeed? feed;
  final String label;
  final DayBucket? bucket;
  final String emptyText;
  final Key emptyKey;
  final Key Function(EventOccurrence) eventRowKey;
  final Key Function(TaskOccurrence) taskRowKey;
  final Widget? action;
  final VoidCallback? onOpen;

  /// The empty caption's padding; the default is [EmptyState]'s inline gap.
  final EdgeInsets? emptyPadding;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final b = bucket;
    final empty = b == null || b.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(label, upper: false, action: action),
        SizedBox(height: t.space.rowGap),
        if (empty)
          EmptyState(emptyText, key: emptyKey, padding: emptyPadding)
        else ...[
          for (final o in b.events)
            AgendaRow(
              key: eventRowKey(o),
              state: state,
              feed: feed,
              entry: AgendaEntry.event(o),
              onOpen: onOpen,
            ),
          for (final k in b.tasks)
            AgendaRow(
              key: taskRowKey(k),
              state: state,
              feed: feed,
              entry: AgendaEntry.task(k.task, k.day),
              onOpen: onOpen,
            ),
        ],
      ],
    );
  }
}
