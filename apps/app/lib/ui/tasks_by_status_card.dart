import 'package:flutter/widgets.dart';

import '../state/workspace_stats.dart';
import 'chips.dart';
import 'empty_state.dart';
import 'section_card.dart';
import 'status_bar.dart';
import 'count_badge.dart';
import 'theme.dart';

/// A segmented bar of all tasks by status, with a count and share per status.
/// Shared by the workspace Overview and the personal Home; [keyPrefix] names
/// the keys (`<p>-by-status`, `<p>-bar`, `<p>-count-<id>`, `<p>-share-<id>`).
class TasksByStatusCard extends StatelessWidget {
  const TasksByStatusCard({
    super.key,
    required this.stats,
    required this.keyPrefix,
  });
  final WorkspaceStats stats;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final muted = t.type.bodyStyle.copyWith(color: t.muted);
    final segments = taskStatusSegments(t, stats.byStatus);
    return SectionCard(
      key: Key('$keyPrefix-by-status'),
      title: 'Tasks by status',
      children: [
        if (stats.taskTotal == 0)
          EmptyState(EmptyText.noTasks, key: Key('$keyPrefix-by-status-empty'))
        else ...[
          SegmentedBar(segments: segments, keyPrefix: '$keyPrefix-bar'),
          SizedBox(height: t.space.rowGap),
          for (final s in segments)
            Padding(
              padding: EdgeInsets.symmetric(vertical: t.space.rowGap),
              child: Row(
                spacing: t.space.inlineGap,
                children: [
                  StatusDot(null, color: s.color),
                  Expanded(child: Text(s.label, style: t.type.bodyStyle)),
                  CountBadge(
                    s.count,
                    key: Key('$keyPrefix-count-${s.id}'),
                    tone: BadgeTone.value,
                  ),
                  Text(
                    '${stats.percentOf(s.id)}%',
                    key: Key('$keyPrefix-share-${s.id}'),
                    style: muted,
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
