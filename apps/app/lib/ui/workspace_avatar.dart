import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'overflow_tip.dart';
import 'theme.dart';

/// The small tokens-based avatar for a workspace: its initial in a round
/// accent chip. Shared by any place that names a workspace with an avatar;
/// [name] is also the text's semantics label, so the initial reads as the
/// workspace rather than as a lone letter.
class WorkspaceAvatar extends StatelessWidget {
  const WorkspaceAvatar({super.key, required this.name, this.size});

  /// The workspace's name; the first character is shown.
  final String name;

  /// Chip side; the rail icon size when null.
  final double? size;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final text = name.trim();
    final initial = text.isEmpty ? '?' : text.substring(0, 1).toUpperCase();
    return Container(
      width: size ?? t.icons.rail,
      height: size ?? t.icons.rail,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
      child: Text(
        initial,
        semanticsLabel: name,
        style: t.type.labelStyle.copyWith(color: t.onAccent),
      ),
    );
  }
}

/// The workspace a strip belongs to: the rail's [WorkspaceAvatar] and the
/// name, cut with an [OverflowTip]. It sits at the start of a workspace's tab
/// strip, so which workspace's tabs are shown is never in doubt.
class WorkspaceChip extends StatelessWidget {
  const WorkspaceChip({super.key, required this.name});

  final String name;

  /// The chip's own width for [name] (the strip sizes its row with it).
  static double widthFor(BuildContext context, String name) {
    final t = tokensOf(context);
    final label = TextPainter(
      text: TextSpan(text: name, style: t.type.captionStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final inset = t.space.chipInset;
    final gap = t.space.inlineGap;
    final avatar = t.icons.rail;
    return math.min(
      inset * 2 + avatar + gap + label.width.ceilToDouble(),
      t.sizes.tabMax,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space.chipInset),
      child: Row(
        spacing: t.space.inlineGap,
        children: [
          WorkspaceAvatar(name: name),
          Expanded(
            child: OverflowTip(
              name,
              textKey: const Key('workspace-chip-name'),
              style: t.type.captionStyle.copyWith(color: t.fg),
            ),
          ),
        ],
      ),
    );
  }
}
