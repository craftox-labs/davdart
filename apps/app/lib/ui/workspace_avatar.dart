import 'package:flutter/widgets.dart';

import '../state/entity_look.dart';
import 'entity_icons.dart';
import 'overflow_tip.dart';
import 'theme.dart';

/// The one avatar for a workspace or project: a round chip of
/// [IconTokens.avatar] (one size everywhere, no size parameter) in the
/// entity's palette colour, showing its icon when it has one and its initial
/// otherwise. Shared by any place that names a workspace or project with an
/// avatar; [name] is also the semantics label, so the glyph reads as the
/// entity rather than as a lone letter or icon.
class WorkspaceAvatar extends StatelessWidget {
  const WorkspaceAvatar({super.key, required this.name, required this.look});

  /// The entity's name; its first character is shown when there is no icon.
  final String name;

  /// Its id (default colour), chosen colour and icon.
  final EntityLook look;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final colour = t.palette.resolve(look.colour, look.id);
    final icon = entityIcon(look.icon);
    final text = name.trim();
    final initial = text.isEmpty ? '?' : text.characters.first.toUpperCase();
    return Container(
      width: t.icons.avatar,
      height: t.icons.avatar,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: colour.solid, shape: BoxShape.circle),
      child: icon != null
          ? Icon(icon, size: t.icons.sm, color: colour.on, semanticLabel: name)
          : Text(
              initial,
              semanticsLabel: name,
              style: t.type.labelStyle.copyWith(color: colour.on),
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
    required this.look,
    this.text,
    this.title,
    this.style,
    this.trailing = const [],
    this.avatarKey,
  }) : assert(text != null || title != null);

  /// The name the avatar takes its initial from.
  final String name;

  /// The avatar's colour and icon.
  final EntityLook look;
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
        WorkspaceAvatar(key: avatarKey, name: name, look: look),
        SizedBox(width: t.space.avatarGap),
        Expanded(
          child: title ?? OverflowTip(text!, style: style ?? t.type.bodyStyle),
        ),
        ...trailing,
      ],
    );
  }
}
