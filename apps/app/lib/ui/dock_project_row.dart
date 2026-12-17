import 'package:flutter/widgets.dart';

import '../state/app_state.dart' show DockProject;
import 'dot_badge.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

/// A dock project: avatar and name, then its workspace (with several), the
/// unseen dot, and the open and overdue counts.
class DockProjectRow extends StatelessWidget {
  const DockProjectRow({super.key, required this.p, required this.workspace});
  final DockProject p;
  final String workspace;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    return AvatarTitle(
      p.name,
      look: p.look,
      text: p.name,
      avatarKey: Key('home-project-avatar-${p.uid}'),
      trailing: [
        if (p.unseen)
          Padding(
            padding: EdgeInsets.only(left: t.space.inlineGap),
            child: DotBadge(key: Key('home-project-unseen-${p.uid}')),
          ),
        if (workspace.isNotEmpty) ...[
          SizedBox(width: t.space.inlineGap),
          Flexible(
            child: Text(
              workspace,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          ),
        ],
        SizedBox(width: t.space.inlineGap),
        Text('${p.open} open', style: muted),
        if (p.overdue > 0) ...[
          SizedBox(width: t.space.inlineGap),
          Text(
            '${p.overdue} overdue',
            style: muted.copyWith(color: t.dangerTone),
          ),
        ],
      ],
    );
  }
}
