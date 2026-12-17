import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../theme/tokens.dart';
import '../state/project_status.dart';
import 'theme.dart';

/// The colour of a priority bucket ('high', 'medium', 'low'; anything else is
/// no priority): red, orange, cool slate. Shared by every card's priority mark.
Color priorityColorOf(Tokens t, String bucket) => switch (bucket) {
  'high' => t.error,
  'medium' => t.warning,
  'low' => t.priorityLow,
  _ => t.muted,
};

/// The one status word to colour map: chips, dots, groups and the progress
/// bar all read it. 'backlog', no status and an unknown word are muted;
/// 'blocked' is the only status in [Tokens.statusBlocked].
Color statusToneOf(Tokens t, String? status) => switch (status) {
  'done' => t.statusDone,
  'doing' => t.statusDoing,
  'blocked' => t.statusBlocked,
  'review' => t.statusReview,
  'todo' => t.statusTodo,
  _ => t.muted,
};

/// The one small round marker: a status colour, or any token colour through
/// [color] (a kind mark rather than a status, as in the calendar's day cells).
/// [size] overrides [SizeTokens.statusDot] for denser places; [hollow] draws
/// the tone as a hairline ring instead of a fill.
class StatusDot extends StatelessWidget {
  const StatusDot(
    this.status, {
    super.key,
    this.color,
    this.size,
    this.hollow = false,
  });
  final String? status;
  final Color? color;
  final double? size;
  final bool hollow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final dot = size ?? t.sizes.statusDot;
    final c = color ?? statusToneOf(t, status);
    return Container(
      width: dot,
      height: dot,
      decoration: BoxDecoration(
        color: hollow ? null : c,
        shape: BoxShape.circle,
        border: hollow ? Border.all(color: c, width: t.borders.hairline) : null,
      ),
    );
  }
}

/// The one project status pill: a small outlined pill with a coloured dot and
/// the status label. The dot is muted before work starts, [Tokens.statusDoing]
/// in progress and [Tokens.statusDone] when done.
class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});
  final ProjectStatus status;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return StatusWordPill(status.label, switch (status) {
      ProjectStatus.noTasks || ProjectStatus.notStarted => t.muted,
      ProjectStatus.inProgress => t.statusDoing,
      ProjectStatus.done => t.statusDone,
    });
  }
}

/// The label of a project health word (`on-track`, `at-risk`, `off-track`);
/// null (no update) reads "No update".
String healthLabel(String? health) => switch (health) {
  'on-track' => 'On track',
  'at-risk' => 'At risk',
  'off-track' => 'Off track',
  _ => 'No update',
};

/// The one project health pill: [healthLabel] with a dot in the status colour
/// (on track as doing, at risk as amber, off track as danger; muted for no
/// update). Shared by the Portfolio, the project header and its update card.
class HealthPill extends StatelessWidget {
  const HealthPill(this.health, {super.key});
  final String? health;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return StatusWordPill(healthLabel(health), switch (health) {
      'on-track' => t.statusDoing,
      'at-risk' => t.statusTodo,
      'off-track' => t.dangerTone,
      _ => t.muted,
    });
  }
}

/// The outlined pill of a status word: a dot in [color] and the [label]. The
/// one body of [StatusPill] (a project's health) and of a task or note's board
/// status.
class StatusWordPill extends StatelessWidget {
  const StatusWordPill(this.label, this.color, {super.key});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FBadge(
      variant: FBadgeVariant.outline,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: t.space.inlineGap,
        children: [
          StatusDot(null, color: color),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

/// The one small caption chip: [label] in [color] inside the chip padding and
/// corner radius, outlined in [border] and/or filled with [fill]. A due date,
/// an overdue mark and a danger count all draw it, so they share one shape.
class LabelChip extends StatelessWidget {
  const LabelChip(
    this.label, {
    super.key,
    required this.color,
    this.border,
    this.fill,
  });
  final String label;
  final Color color;
  final Color? border;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.chipPaddingH,
        vertical: t.space.chipPaddingV,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(t.radii.small),
        border: border == null ? null : Border.all(color: border!),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: t.type.captionStyle.copyWith(color: color),
      ),
    );
  }
}

class TagChip extends StatelessWidget {
  const TagChip(
    this.label, {
    super.key,
    this.selected = false,
    this.fieldCorners = false,
  });
  final String label;

  /// The card corner radius in place of forui's pill, for a chip that sits
  /// beside a field and must share its corners.
  final bool fieldCorners;

  /// Filled in the accent tone: the tag is on (a picker's checkable chip).
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FBadge(
      variant: selected ? FBadgeVariant.secondary : FBadgeVariant.outline,
      style: !fieldCorners || selected
          ? const FBadgeStyleDelta.context()
          : FBadgeStyleDelta.delta(
              decoration: DecorationDelta.shapeDelta(
                shape: RoundedSuperellipseBorder(
                  side: BorderSide(
                    color: context.theme.colors.border,
                    width: t.borders.hairline,
                  ),
                  borderRadius: BorderRadius.circular(t.radii.card),
                ),
              ),
            ),
      child: Text(label),
    );
  }
}

/// Short label for a note: its item id when it has one, else its title.
String noteLabel(Note n) => PlanItem.fromNote(n).itemId ?? n.summary;
