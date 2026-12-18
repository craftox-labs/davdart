import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../theme/tokens.dart';
import 'surface.dart';
import 'theme.dart';

/// Where a [MenuRow] sits; each place keeps its own height, padding and
/// corner, all read from the tokens.
enum MenuRowKind {
  /// A property or option picker row: touch-sized, check on the chosen one.
  picker,

  /// A command palette result: roomy, with the space name and the key hint.
  command,

  /// An @-mention suggestion under a comment box.
  mention,
}

/// The one selectable row of the popup menus, pickers, the command palette and
/// the mention list: an optional [leading] mark, the [label], an optional
/// [detail] and [hint] in caption text and a check when [checked], on the
/// shared [Surface] fill ([selected] for the keyboard or palette cursor,
/// [hovered] for the pointer). Callers own the tap target, the hover state and
/// the keys, so anchors and keyboard handling stay where they are.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.label,
    this.kind = MenuRowKind.picker,
    this.leading,
    this.detail,
    this.detailKey,
    this.hint,
    this.checked = false,
    this.selected = false,
    this.hovered = false,
    this.enabled = true,
    this.labelColor,
    this.indent = 0,
  });

  final String label;
  final MenuRowKind kind;

  /// A status dot or icon before the label.
  final Widget? leading;

  /// Muted caption right after the label (the palette's space name).
  final String? detail;
  final Key? detailKey;

  /// Muted caption after the label, before the check.
  final String? hint;
  final bool checked, selected, hovered, enabled;

  /// Overrides the label colour (the palette's foreground).
  final Color? labelColor;

  /// Tree depth: the row starts this many picker indents in.
  final int indent;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final picker = kind == MenuRowKind.picker;
    final hintGap = picker ? t.property.pickerHintGap : t.space.menuRowPad;
    final content = Row(
      children: [
        if (picker) SizedBox(width: indent * t.property.pickerIndent),
        ?leading,
        if (picker) SizedBox(width: t.property.pickerRowGap),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.bodyStyle.copyWith(
              color: enabled ? labelColor : t.faint,
            ),
          ),
        ),
        if (detail != null) ...[
          SizedBox(width: t.space.inlineGap),
          Text(
            detail!,
            key: detailKey,
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
        ],
        if (hint != null) ...[
          SizedBox(width: hintGap),
          Text(
            hint!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
        ],
        if (checked) ...[
          SizedBox(width: hintGap),
          Icon(
            FLucideIcons.check,
            size: t.property.pickerIcon,
            color: t.accent,
          ),
        ],
      ],
    );
    return switch (kind) {
      MenuRowKind.picker => Surface(
        hovered: hovered,
        selected: selected,
        child: SizedBox(
          height: t.property.pickerRowHeight,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: t.property.pickerRowPadding,
            ),
            child: content,
          ),
        ),
      ),
      MenuRowKind.command => Surface(
        selected: selected,
        hovered: hovered,
        radius: t.radii.control,
        padding: EdgeInsets.all(t.space.menuRowPad),
        child: content,
      ),
      MenuRowKind.mention => Surface(
        selected: selected,
        hovered: hovered,
        padding: EdgeInsets.symmetric(
          horizontal: t.space.menuRowPad,
          vertical: t.space.menuRowPadV,
        ),
        child: content,
      ),
    };
  }
}

/// One action row of a popup menu (note, task and event menus): a muted icon
/// before the label; pressing it closes the menu through [c], runs [act], then
/// [afterOpen] (the menu's own follow-up, when it has one). A [destructive]
/// row (delete, remove) takes the destructive colour.
FItem menuActionItem(
  Tokens t,
  FPopoverController c,
  String label,
  IconData icon,
  VoidCallback? act, {
  Key? key,
  VoidCallback? afterOpen,
  bool enabled = true,
  Widget? subtitle,
  Widget? suffix,
  bool destructive = false,
}) => FItem(
  key: key,
  enabled: enabled,
  prefix: Icon(
    icon,
    size: t.icons.md,
    color: destructive ? t.destructive : t.muted,
  ),
  title: Text(
    label,
    style: destructive ? t.type.bodyStyle.copyWith(color: t.destructive) : null,
  ),
  subtitle: subtitle,
  suffix: suffix,
  onPress: act == null
      ? null
      : () {
          c.hide();
          act();
          afterOpen?.call();
        },
);

/// forui's FItem vertical padding for its touch and desktop variants (forui
/// internals, mirrored here; if forui changes them the sheet rows drift).
const _foruiItemPadTouch = 12.5, _foruiItemPadDesktop = 6.5;

/// A sheet's menu rows at a full touch target: forui's item is the body text
/// line between a vertical padding that depends on the platform (touch or
/// desktop variant), so the shortfall to [SizeTokens.touchTarget] is split
/// over the padding. Taller rows (an avatar title) just gain the same.
FItemGroupStyleDelta sheetRowStyle(Tokens t) {
  final body = t.type.bodyStyle;
  final line = (body.fontSize ?? 0) * (body.height ?? 1);
  final padded =
      line + 2 * (isTouchPlatform ? _foruiItemPadTouch : _foruiItemPadDesktop);
  final extra = math.max(0.0, (t.sizes.touchTarget - padded) / 2);
  final pad = EdgeInsetsGeometryDelta.add(
    EdgeInsets.symmetric(vertical: extra),
  );
  return FItemGroupStyleDelta.delta(
    itemStyles: .delta([
      .all(
        .delta(
          contentStyle: .delta(suffixedPadding: pad, unsuffixedPadding: pad),
        ),
      ),
    ]),
  );
}
