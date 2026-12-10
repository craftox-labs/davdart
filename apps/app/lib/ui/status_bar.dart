import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';
import 'chips.dart' show statusToneOf;
import 'theme.dart';

/// One slice of a [SegmentedBar]: a task status with its label, colour and
/// count.
class StatusSegment {
  const StatusSegment(this.id, this.label, this.color, this.count);
  final String id, label;
  final Color color;
  final int count;
}

/// The progress bar's slice of a status word: blocked counts as 'doing' (In
/// Progress) and an unknown word as 'todo'. The one counting rule; the colour
/// of each slice is [statusToneOf] of its id.
String statusBarSliceOf(String status) => switch (status) {
  'backlog' || 'todo' || 'doing' || 'review' || 'done' => status,
  'blocked' => 'doing',
  _ => 'todo',
};

/// The fixed status set of the progress bars, from per-status counts.
List<StatusSegment> taskStatusSegments(Tokens t, Map<String, int> by) {
  final counts = <String, int>{};
  for (final e in by.entries) {
    counts.update(
      statusBarSliceOf(e.key),
      (n) => n + e.value,
      ifAbsent: () => e.value,
    );
  }
  StatusSegment seg(String id, String label) =>
      StatusSegment(id, label, statusToneOf(t, id), counts[id] ?? 0);
  return [
    seg('backlog', 'Backlog'),
    seg('todo', 'To Do'),
    seg('doing', 'In Progress'),
    seg('review', 'Review'),
    seg('done', 'Done'),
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
