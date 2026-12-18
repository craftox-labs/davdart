import 'package:flutter/widgets.dart';

import 'chips.dart';
import 'empty_state.dart';
import 'section_card.dart';
import 'status_bar.dart';
import 'count_badge.dart';
import 'theme.dart';

/// A segmented bar of items by status, with a count and share per status:
/// the project Overview's Board progress (its cards). [byStatus] is the count
/// per status word and [total] their sum; [keyPrefix] names the keys
/// (`<p>-by-status`, `<p>-bar`, `<p>-count-<id>`, `<p>-share-<id>`).
class StatusBreakdownCard extends StatelessWidget {
  const StatusBreakdownCard({
    super.key,
    required this.title,
    required this.byStatus,
    required this.total,
    required this.empty,
    required this.keyPrefix,
  });
  final String title;
  final Map<String, int> byStatus;
  final int total;

  /// The line shown when [total] is zero.
  final String empty;
  final String keyPrefix;

  int _percent(int count) => total == 0 ? 0 : (count * 100 / total).round();

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final muted = t.type.bodyStyle.copyWith(color: t.muted);
    final segments = taskStatusSegments(t, byStatus);
    return SectionCard(
      key: Key('$keyPrefix-by-status'),
      title: title,
      children: [
        if (total == 0)
          EmptyState(empty, key: Key('$keyPrefix-by-status-empty'))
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
                  SizedBox(
                    width: t.sizes.shareWidth,
                    child: Text(
                      '${_percent(s.count)}%',
                      key: Key('$keyPrefix-share-${s.id}'),
                      textAlign: TextAlign.end,
                      style: muted,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
