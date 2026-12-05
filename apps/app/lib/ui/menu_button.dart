import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'chips.dart' show StatusDot;
import 'count_badge.dart';
import 'option_keys.dart';
import 'section_label.dart';
import 'theme.dart';

/// One row of a [ToolbarMenuButton]: a [label] with an optional status [dot]
/// and a check when [checked].
class MenuChoice {
  const MenuChoice(
    this.id,
    this.label, {
    required this.checked,
    required this.onPress,
    this.dot,
  });
  final String id;
  final String label;
  final bool checked;
  final String? dot;
  final VoidCallback onPress;
}

/// A titled run of [MenuChoice] rows.
class MenuSection {
  const MenuSection(this.title, this.choices);
  final String title;
  final List<MenuChoice> choices;
}

/// The one toolbar dropdown (Filter, Group): an outlined button with an icon,
/// a [label] and a count badge when [badge] is above zero, opening a menu of
/// checked [sections]. [closeOnPick] shuts the menu after a row (a single
/// choice); a multi-choice menu stays open. Rows are keyed
/// `<keyName>-<choice id>`.
class ToolbarMenuButton extends StatelessWidget {
  const ToolbarMenuButton({
    super.key,
    required this.keyName,
    required this.icon,
    required this.label,
    required this.sections,
    this.badge = 0,
    this.closeOnPick = false,
  });
  final String keyName;
  final IconData icon;
  final String label;
  final List<MenuSection> sections;
  final int badge;
  final bool closeOnPick;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return KeyPopoverMenu(
      menuAnchor: Alignment.topLeft,
      childAnchor: Alignment.bottomLeft,
      menuBuilder: (ctx, controller, _) => [
        for (final s in sections)
          FItemGroup(
            children: [
              if (sections.length > 1)
                FItem(
                  key: Key('$keyName-title-${s.title}'),
                  enabled: false,
                  title: SectionLabel(s.title),
                ),
              for (final c in s.choices)
                FItem(
                  key: Key('$keyName-${c.id}'),
                  prefix: c.dot == null ? null : StatusDot(c.dot),
                  title: Text(c.label),
                  suffix: c.checked
                      ? Icon(FLucideIcons.check, size: t.icons.md)
                      : null,
                  onPress: () {
                    c.onPress();
                    if (closeOnPick) controller.hide();
                  },
                ),
            ],
          ),
      ],
      builder: (ctx, controller, _) => touchBox(
        ctx,
        FButton(
          key: Key(keyName),
          variant: FButtonVariant.outline,
          size: FButtonSizeVariant.xs,
          mainAxisSize: MainAxisSize.min,
          prefix: Icon(icon),
          onPress: controller.toggle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: t.space.inlineGap,
            children: [
              Text(label),
              if (badge > 0)
                CountBadge(
                  badge,
                  key: Key('$keyName-badge'),
                  tone: BadgeTone.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
