import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'agenda_card.dart';
import 'empty_state.dart';
import 'section_label.dart';
import 'theme.dart';

/// The picked-day card's own empty caption, when no search or Filter narrows
/// it: a filtered day that keeps nothing says [noMatchesText] instead.
const nothingOnThisDayText = 'Nothing on this day';

/// The one picked-day card: a section label with its action row, then either
/// the shared [EmptyState] or the day's event and task rows, both built by the
/// one shared [AgendaRow]. The Calendar page and the Events panel's day pin
/// share it; the caller keeps the outer box (a card on the Calendar, a plain
/// column in the panel) and supplies the keys and action so each surface keeps
/// its own.
class DayCard extends StatelessWidget {
  const DayCard({
    super.key,
    required this.state,
    required this.label,
    required this.bucket,
    required this.emptyKey,
    required this.eventRowKey,
    required this.taskRowKey,
    this.emptyText = nothingOnThisDayText,
    this.action,
    this.onOpen,
    this.emptyPadding,
  });

  final AppState state;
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
              entry: AgendaEntry.event(o),
              onOpen: onOpen,
            ),
          for (final k in b.tasks)
            AgendaRow(
              key: taskRowKey(k),
              state: state,
              entry: AgendaEntry.task(k.task, k.day),
              onOpen: onOpen,
            ),
        ],
      ],
    );
  }
}
