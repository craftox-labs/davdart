import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'theme.dart';
import 'time_stamp.dart';

/// The one mark of who acted: a human or an agent glyph at the one identity
/// size. Comments, Activity and the agent list all draw it, so the same
/// person or agent reads the same everywhere.
class IdentityMark extends StatelessWidget {
  const IdentityMark({super.key, required this.agent});
  final bool agent;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Icon(
      agent ? FLucideIcons.bot : FLucideIcons.user,
      semanticLabel: agent ? 'agent' : 'human',
      size: t.icons.sm,
      color: t.muted,
    );
  }
}

/// The one author line: [IdentityMark], the name in the semibold style (it
/// takes the room left and ellipsises), then an optional [TimeStamp] at the
/// right end and [trailing] widgets (actions) after it.
class AuthorLine extends StatelessWidget {
  const AuthorLine({
    super.key,
    required this.name,
    required this.agent,
    this.time,
    this.markKey,
    this.nameKey,
    this.timeKey,
    this.trailing = const [],
  });
  final String name;
  final bool agent;
  final String? time;
  final Key? markKey;
  final Key? nameKey;
  final Key? timeKey;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Row(
      spacing: t.space.inlineGap,
      children: [
        IdentityMark(key: markKey, agent: agent),
        Expanded(
          child: Text(
            name,
            key: nameKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.semiboldStyle,
          ),
        ),
        if (time != null) TimeStamp(time!, key: timeKey),
        ...trailing,
      ],
    );
  }
}
