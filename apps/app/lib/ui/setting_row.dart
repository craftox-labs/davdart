import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'surface.dart';
import 'theme.dart';

/// The one row of a settings list: the [icon], the [label] with its
/// [description] under it (wrapping, never cut), and a visible [control] at
/// the right edge, vertically on the label's line. A row with [onTap] is one
/// tap target: the whole row (hover fill, focusable) acts, the control is its
/// look. Choices use [SettingSelect], flags a checkbox, a command
/// [SettingChevron]. A null [onTap] is a plain row (the control, if any, takes
/// its own taps).
class SettingRow extends StatefulWidget {
  const SettingRow({
    super.key,
    required this.icon,
    required this.label,
    this.description,
    this.control,
    this.onTap,
    this.checked,
  });

  final IconData icon;
  final String label;
  final String? description;
  final Widget? control;
  final VoidCallback? onTap;

  /// The row's checked state when it is a toggle (read out with the row).
  final bool? checked;

  @override
  State<SettingRow> createState() => _SettingRowState();
}

class _SettingRowState extends State<SettingRow> {
  var _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final body = t.type.bodyStyle;
    final line = (body.fontSize ?? 0) * (body.height ?? 1);
    final minHeight = narrowLayout(context)
        ? t.property.rowHeightTouch
        : t.property.rowHeight;
    final description = widget.description;
    final control = widget.control;
    final row = Surface(
      hovered: widget.onTap != null && _hover,
      radius: t.property.rowRadius,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: t.space.inlineGapTight),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The icon and the control are centred on the label's line.
              SizedBox(
                height: line,
                width: t.sizes.listGlyph,
                child: Icon(
                  widget.icon,
                  size: t.property.labelIcon,
                  color: t.muted,
                ),
              ),
              SizedBox(width: t.space.inlineGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.label, style: body),
                    if (description != null)
                      ExcludeSemantics(
                        child: Text(
                          description,
                          style: t.type.captionStyle.copyWith(color: t.muted),
                        ),
                      ),
                  ],
                ),
              ),
              if (control != null) ...[
                SizedBox(width: t.space.inlineGap),
                // At least the label's line, never less than the control
                // needs (a select taller than the line is not clipped).
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: line),
                  child: Center(child: control),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (widget.onTap == null) return row;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: FTappable(
        onPress: widget.onTap,
        semanticsHint: widget.description,
        semanticsChecked: widget.checked,
        child: row,
      ),
    );
  }
}

/// The look of a choice setting's control: the current value and a chevron in
/// a bordered box, like a select. Drawn inert: the row around it opens the
/// picker.
class SettingSelect extends StatelessWidget {
  const SettingSelect(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: narrowLayout(context) ? t.property.rowHeight : 0,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(t.radii.control),
          border: Border.all(color: t.divider),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: t.space.chipPaddingH,
            vertical: t.space.chipPaddingV,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, style: t.type.bodyStyle),
              SizedBox(width: t.space.inlineGapTight),
              Icon(FLucideIcons.chevronDown, size: t.icons.sm, color: t.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// The control of a setting that opens something: a muted chevron.
class SettingChevron extends StatelessWidget {
  const SettingChevron({super.key});

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Icon(FLucideIcons.chevronRight, size: t.icons.md, color: t.muted);
  }
}
