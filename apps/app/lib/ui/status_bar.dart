import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';
import 'theme.dart';

/// One slice of a [SegmentedBar]: a task status with its label, colour and
/// count.
class StatusSegment {
  const StatusSegment(this.id, this.label, this.color, this.count);
  final String id, label;
  final Color color;
  final int count;
}

/// The fixed status set of the progress bars, from per-status counts: blocked
/// counts as In Progress and an unknown word as To Do.
List<StatusSegment> taskStatusSegments(Tokens t, Map<String, int> by) {
  const known = {'backlog', 'todo', 'doing', 'blocked', 'review', 'done'};
  final other = by.entries
      .where((e) => !known.contains(e.key))
      .fold(0, (a, e) => a + e.value);
  return [
    StatusSegment('backlog', 'Backlog', t.muted, by['backlog'] ?? 0),
    StatusSegment('todo', 'To Do', t.statusTodo, (by['todo'] ?? 0) + other),
    StatusSegment(
      'doing',
      'In Progress',
      t.statusDoing,
      (by['doing'] ?? 0) + (by['blocked'] ?? 0),
    ),
    StatusSegment('review', 'Review', t.statusReview, by['review'] ?? 0),
    StatusSegment('done', 'Done', t.statusDone, by['done'] ?? 0),
  ];
}

/// The thin bar split by [segments] in proportion to their counts (empty
/// slices are not drawn). Each slice is keyed `<keyPrefix>-<id>`.
class SegmentedBar extends StatelessWidget {
  const SegmentedBar({
    super.key,
    required this.segments,
    required this.keyPrefix,
  });
  final List<StatusSegment> segments;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(t.radii.small),
      child: Row(
        children: [
          for (final s in segments)
            if (s.count > 0)
              Expanded(
                flex: s.count,
                child: Container(
                  key: Key('$keyPrefix-${s.id}'),
                  height: t.sizes.progressBar,
                  color: s.color,
                ),
              ),
        ],
      ),
    );
  }
}
