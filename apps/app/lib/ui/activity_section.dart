import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'collapsible_section.dart';
import 'dot_badge.dart' show DotBadge;
import '../state/event_rules.dart' show relativeTime;
import 'time_stamp.dart';
import 'empty_state.dart';
import 'item_sections.dart' show ItemSection;
import 'parts.dart';
import 'identity.dart';
import 'theme.dart';

/// The Activity section at the bottom of a task, note, event or project
/// page: who changed what, newest first, folded by default. Each row has the
/// actor (with a human or agent mark), the sentence, the relative time and,
/// for a field change, Revert. A revert of a field that has changed since
/// asks first ("changed since") and only then overrides.
///
/// With [project] the feed covers the item and everything under it and the
/// sentences name the item; otherwise it is the item's own feed ("this").
class ActivitySection extends StatefulWidget {
  const ActivitySection({
    super.key,
    required this.state,
    required this.uid,
    this.project = false,
  });
  final AppState state;
  final String uid;
  final bool project;

  @override
  State<ActivitySection> createState() => _ActivitySectionState();
}

class _ActivitySectionState extends State<ActivitySection> {
  // Folded by default. The feed is only worked out while open.
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final uid = widget.uid;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final entries = !_open
            ? const <ActivityEntry>[]
            : widget.project
            ? state.activityUnder(uid)
            : state.activityFor(uid);
        final now = DateTime.now();
        return CollapsibleSection(
          key: Key('activity-$uid'),
          id: 'activity-$uid',
          title: ItemSection.activity,
          collapsed: !_open,
          onChanged: (c) => setState(() => _open = !c),
          count: entries.isEmpty ? null : entries.length,
          child: !_open
              ? const SizedBox.shrink()
              : ActivityFeed(
                  state: state,
                  uid: uid,
                  project: widget.project,
                  entries: entries,
                  now: now,
                ),
        );
      },
    );
  }
}

/// The entries of an activity feed, newest first (or the empty line): the
/// Activity section's body and the History dialog's content.
class ActivityFeed extends StatelessWidget {
  const ActivityFeed({
    super.key,
    required this.state,
    required this.uid,
    required this.entries,
    required this.now,
    this.project = false,
  });
  final AppState state;
  final String uid;
  final List<ActivityEntry> entries;
  final DateTime now;
  final bool project;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    if (entries.isEmpty) {
      return EmptyState(
        'No changes recorded yet.',
        key: Key('activity-empty-$uid'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in entries)
          Padding(
            padding: EdgeInsets.only(top: t.space.rowGap),
            child: ActivityRow(
              key: Key('activity-row-${e.id}'),
              state: state,
              entry: e,
              now: now,
              named: project,
            ),
          ),
      ],
    );
  }
}

/// The project's History dialog: the edit log of the project and everything
/// under it, with Revert, the same list the Activity section shows on item
/// pages.
Future<void> showHistoryDialog(
  BuildContext context,
  AppState state,
  String uid,
) => showAppDialog(
  context,
  title: 'History',
  width: tokensOf(context).sizes.dialogStandard,
  content: ListenableBuilder(
    listenable: state,
    builder: (context, _) => ActivityFeed(
      key: Key('history-$uid'),
      state: state,
      uid: uid,
      project: true,
      entries: state.activityUnder(uid),
      now: DateTime.now(),
    ),
  ),
  actions: const [],
);

/// One activity entry: the actor mark, the sentence, the relative time and,
/// by default, Revert. A compact card passes `revert: false` (no button, no
/// explanation) and an [onPress] that makes the whole row open the item.
class ActivityRow extends StatelessWidget {
  const ActivityRow({
    super.key,
    required this.state,
    required this.entry,
    required this.now,
    this.named = false,
    this.revert = true,
    this.onPress,
    this.unseen = false,
  });
  final AppState state;
  final ActivityEntry entry;
  final DateTime now;
  final bool named;

  /// Marks the row's item as unseen with the shared dot before the time.
  final bool unseen;

  /// Offer Revert (and say why it is off); false is the compact look.
  final bool revert;

  /// Makes the row pressable (opening its item); null leaves it plain.
  final VoidCallback? onPress;

  Future<void> _revert(BuildContext context) async {
    final r = await state.revertActivity(entry);
    if (r == null || !context.mounted || r.reverted || !r.hasConflict) return;
    final force = await showAppDialog<bool>(
      context,
      destructive: true,
      title: 'Changed since',
      content: Text(
        '${r.conflictText}. Revert anyway and put back the earlier value?',
        key: const Key('activity-conflict-text'),
      ),
      actions: [
        const CancelButton(),
        ActionButton(
          'Revert anyway',
          onPress: (ctx) => Navigator.of(ctx).pop(true),
        ),
      ],
    );
    if (force == true) await state.revertActivity(entry, force: true);
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final agent = entry.actorKind == 'agent';
    final can = revert && entry.revertable && state.editable;
    // Why there is no Revert button (also the row's tooltip).
    final why =
        entry.notRevertableReason ??
        (state.editable ? null : 'this space is read-only');
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: t.space.xs, right: t.space.inlineGap),
          child: IdentityMark(
            key: Key('activity-mark-${entry.id}'),
            agent: agent,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      state.activityText(entry, named: named, now: now),
                      key: Key('activity-sentence-${entry.id}'),
                      style: t.type.bodyStyle,
                    ),
                  ),
                  if (unseen) ...[
                    SizedBox(width: t.space.inlineGap),
                    DotBadge(key: Key('activity-unseen-${entry.id}')),
                  ],
                  SizedBox(width: t.space.inlineGap),
                  TimeStamp(
                    relativeTime(entry.time.toLocal(), now),
                    key: Key('activity-time-${entry.id}'),
                  ),
                ],
              ),
              if (revert &&
                  !can &&
                  (entry.action == 'change' || entry.action == 'revert') &&
                  why != null)
                EmptyState(
                  why,
                  key: Key('activity-why-${entry.id}'),
                  padding: EdgeInsets.zero,
                ),
            ],
          ),
        ),
        if (can)
          touchBox(
            context,
            FButton(
              key: Key('activity-revert-${entry.id}'),
              variant: FButtonVariant.outline,
              size: FButtonSizeVariant.sm,
              mainAxisSize: MainAxisSize.min,
              onPress: () => _revert(context),
              child: const Text('Revert'),
            ),
          ),
      ],
    );
    final tip = !revert || can || why == null
        ? row
        : FTooltip(
            tipBuilder: (_, _) => Text('Revert is off: $why'),
            child: row,
          );
    final go = onPress;
    if (go == null) return tip;
    return FTappable(behavior: HitTestBehavior.opaque, onPress: go, child: tip);
  }
}
