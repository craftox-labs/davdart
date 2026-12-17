import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'activity_section.dart' show ActivityRow;
import 'empty_state.dart';
import 'section_card.dart';

/// One extra row of a [RecentActivityCard]: something that happened at [at]
/// that the activity log has no entry for (an item without history, a
/// comment), already laid out as a [row].
typedef RecentExtra = ({DateTime at, Widget row});

/// What changed, newest first: [entries] (who did what, as compact
/// [ActivityRow]s, each opening its item) merged on time with [extras], at
/// most [limit] rows. The one card behind the project Overview's Recent
/// activity (its own feed) and the workspace Overview's (every project's);
/// rows are keyed `<keyPrefix>-act-<id>`, the empty line `<keyPrefix>-empty`.
/// [action] is the header's links (History, Comment). With [markUnseen] a row
/// whose item is unseen carries the dot.
class RecentActivityCard extends StatelessWidget {
  const RecentActivityCard({
    super.key,
    required this.state,
    required this.entries,
    required this.now,
    required this.keyPrefix,
    this.extras = const [],
    this.action,
    this.limit = 6,
    this.markUnseen = false,
    this.title = 'Recent activity',
  });
  final AppState state;
  final List<ActivityEntry> entries;
  final List<RecentExtra> extras;
  final DateTime now;
  final String keyPrefix;
  final Widget? action;
  final int limit;
  final bool markUnseen;
  final String title;

  @override
  Widget build(BuildContext context) {
    final rows = <RecentExtra>[
      for (final e in entries)
        (
          at: e.time,
          row: ActivityRow(
            key: Key('$keyPrefix-act-${e.id}'),
            state: state,
            entry: e,
            now: now,
            named: true,
            revert: false,
            unseen: markUnseen && state.isUnseen(e.uid),
            onPress: () => state.clickNote(e.uid),
          ),
        ),
      ...extras,
    ]..sort((a, b) => b.at.compareTo(a.at));
    return SectionCard(
      key: Key(keyPrefix),
      title: title,
      action: action,
      children: [
        if (rows.isEmpty)
          EmptyState(EmptyText.nothingChanged, key: Key('$keyPrefix-empty'))
        else
          for (final r in rows.take(limit)) r.row,
      ],
    );
  }
}
