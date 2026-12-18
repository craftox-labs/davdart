import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/entity_look.dart';
import '../state/home_calendar_rules.dart';
import '../theme/tokens.dart';
import 'entity_icons.dart';
import 'overflow_tip.dart';
import 'theme.dart';

/// The palette colour of [look]: its stored key, else the default of its
/// stable id. The one place an entity look becomes a colour, so the avatar's
/// fill and anything else that colours by entity (a calendar entry by its
/// project) cannot disagree.
PaletteColour paletteOfLook(Tokens t, EntityLook look) =>
    t.palette.resolve(look.colour, look.id);

/// The palette colour of the project [uid] is filed under, or null when the
/// item is outside any project (the neutral tone stays its own).
PaletteColour? projectColourOf(AppState state, Tokens t, String uid) {
  final project = state.projectIndex.projectOf(uid);
  return project == null
      ? null
      : paletteOfLook(t, state.projectLookOf(project.uid));
}

/// The palette colour of the workspace item [uid] belongs to in Home's
/// Calendar [feed]: the same tone as the workspace's avatar.
PaletteColour? feedColourOf(
  AppState state,
  HomeCalendarFeed feed,
  Tokens t,
  String uid,
) {
  final space = feed.spaceOf[uid];
  return space == null ? null : paletteOfLook(t, state.workspaceLook(space));
}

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
    final colour = paletteOfLook(t, look);
    final icon = entityIcon(look.icon);
    final text = name.trim();
    final initial = text.isEmpty ? '?' : text.characters.first.toUpperCase();
    // No name and no icon yet: the '?' is a muted placeholder, not a colour.
    final blank = text.isEmpty && icon == null;
    return Container(
      width: t.icons.avatar,
      height: t.icons.avatar,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: blank ? t.cardBorder : colour.solid,
        shape: BoxShape.circle,
      ),
      child: icon != null
          ? Icon(icon, size: t.icons.sm, color: colour.on, semanticLabel: name)
          : Text(
              initial,
              semanticsLabel: name,
              style: t.type.labelStyle.copyWith(
                color: blank ? t.muted : colour.on,
              ),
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
    this.compact = false,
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

  /// For a meta line under a row title: the pairing is as wide as its content
  /// (the title ellipsises only when the line is full) and the title is the
  /// caption size, so a project chip and the time after it share one line.
  /// The avatar stays the one avatar size.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final label =
        title ??
        OverflowTip(
          text!,
          style: style ?? (compact ? t.type.captionStyle : t.type.bodyStyle),
        );
    return Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        WorkspaceAvatar(key: avatarKey, name: name, look: look),
        SizedBox(width: t.space.avatarGap),
        compact ? Flexible(child: label) : Expanded(child: label),
        ...trailing,
      ],
    );
  }
}
