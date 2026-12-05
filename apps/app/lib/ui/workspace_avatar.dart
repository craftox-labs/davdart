import 'package:flutter/widgets.dart';

import 'overflow_tip.dart';
import 'theme.dart';

/// The one avatar for a workspace or project: its initial in a round accent
/// chip of [IconTokens.avatar] (one size everywhere, no size parameter). Shared by any place that names a workspace with an avatar;
/// [name] is also the text's semantics label, so the initial reads as the
/// workspace rather than as a lone letter.
class WorkspaceAvatar extends StatelessWidget {
  const WorkspaceAvatar({super.key, required this.name});

  /// The workspace's name; the first character is shown.
  final String name;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final text = name.trim();
    final initial = text.isEmpty ? '?' : text.substring(0, 1).toUpperCase();
    return Container(
      width: t.icons.avatar,
      height: t.icons.avatar,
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

/// An avatar followed by its title on one line, [SpaceTokens.avatarGap]
/// apart: the one pairing for workspace headers, project rows and table rows.
/// The title is [text] (one ellipsised line in [style], the body style by
/// default) or a ready [title] widget; [trailing] sits after it.
class AvatarTitle extends StatelessWidget {
  const AvatarTitle(
    this.name, {
    super.key,
    this.text,
    this.title,
    this.style,
    this.trailing = const [],
    this.avatarKey,
  }) : assert(text != null || title != null);

  /// The name the avatar takes its initial from.
  final String name;
  final String? text;
  final Widget? title;
  final TextStyle? style;
  final List<Widget> trailing;
  final Key? avatarKey;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Row(
      children: [
        WorkspaceAvatar(key: avatarKey, name: name),
        SizedBox(width: t.space.avatarGap),
        Expanded(
          child: title ?? OverflowTip(text!, style: style ?? t.type.bodyStyle),
        ),
        ...trailing,
      ],
    );
  }
}
