import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../chips.dart';
import '../option_keys.dart';
import '../surface.dart';
import '../theme.dart';

/// One choice of a picker: its [value], the row [label], an optional [icon] or
/// status [dot] (`backlog`, `doing`, ...), whether it can be picked and a
/// [hint] after the label.
class PickerOption<T> {
  const PickerOption(
    this.value,
    this.label, {
    this.icon,
    this.dot,
    this.enabled = true,
    this.hint,
  });
  final T value;
  final String label;
  final IconData? icon;
  final String? dot;
  final bool enabled;
  final String? hint;
}

/// One row of a picker: touch-sized, with a dot or icon, the label and a check
/// on the selected one. Tapping it picks it (when [enabled]).
class PickerRow extends StatefulWidget {
  const PickerRow({
    super.key,
    required this.label,
    this.icon,
    this.dot,
    this.selected = false,
    this.enabled = true,
    this.hint,
    this.depth = 0,
    this.cursor = false,
    this.onPress,
  });

  /// The keyboard cursor is on this row (see [OptionKeys]).
  final bool cursor;
  final String label;
  final IconData? icon;
  final String? dot;
  final bool selected;
  final bool enabled;
  final String? hint;

  /// Tree depth: the row starts this many [SizeTokens.folderIndent]s in.
  final int depth;
  final VoidCallback? onPress;

  @override
  State<PickerRow> createState() => _PickerRowState();
}

class _PickerRowState extends State<PickerRow> {
  var _hover = false;

  @override
  void didUpdateWidget(PickerRow old) {
    super.didUpdateWidget(old);
    // The keyboard cursor arrived: keep it in view in a scrolling list.
    if (widget.cursor && !old.cursor) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Scrollable.maybeOf(context)?.position.ensureVisible(
            context.findRenderObject()!,
            duration: Duration.zero,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final on = widget.enabled && widget.onPress != null;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        selected: widget.selected,
        button: true,
        child: FTappable(
          onPress: on ? widget.onPress : null,
          child: KeyCursor(
            on: widget.cursor,
            child: Surface(
              hovered: on && _hover,
              child: SizedBox(
                height: t.property.pickerRowHeight,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: t.property.pickerRowPadding,
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: widget.depth * t.property.pickerIndent),
                      if (widget.dot != null)
                        StatusDot(widget.dot)
                      else if (widget.icon != null)
                        Icon(
                          widget.icon,
                          size: t.property.pickerIcon,
                          color: widget.enabled ? t.muted : t.faint,
                        ),
                      SizedBox(width: t.property.pickerRowGap),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.type.bodyStyle.copyWith(
                            color: widget.enabled ? null : t.faint,
                          ),
                        ),
                      ),
                      if (widget.hint != null) ...[
                        SizedBox(width: t.property.pickerHintGap),
                        Text(
                          widget.hint!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.type.captionStyle.copyWith(color: t.muted),
                        ),
                      ],
                      if (widget.selected) ...[
                        SizedBox(width: t.property.pickerHintGap),
                        Icon(
                          FLucideIcons.check,
                          size: t.property.pickerIcon,
                          color: t.accent,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A single-select list of [options] in a picker: the status, priority or
/// other word fields of an item. With [clearable] a "Clear" row picks null.
/// [id] names the rows' keys (`property-option-<id>-<value>`).
class OptionPicker<T> extends StatelessWidget {
  const OptionPicker({
    super.key,
    required this.id,
    required this.options,
    this.value,
    required this.onPick,
    this.clearable = false,
    this.clearLabel = 'Clear',
  });
  final String id;
  final List<PickerOption<T>> options;
  final T? value;
  final ValueChanged<T?> onPick;
  final bool clearable;
  final String clearLabel;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // The options, then the Clear row: the keyboard cursor runs over them.
    final current = value == null
        ? (clearable ? options.length : -1)
        : options.indexWhere((o) => o.value == value);
    return OptionKeys(
      count: options.length + (clearable ? 1 : 0),
      initial: current,
      enabled: (i) => i >= options.length || options[i].enabled,
      onSelect: (i) => onPick(i < options.length ? options[i].value : null),
      builder: (context, cursor) => Padding(
        padding: EdgeInsets.all(t.property.pickerPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, o) in options.indexed)
              PickerRow(
                key: Key('property-option-$id-${o.value}'),
                label: o.label,
                icon: o.icon,
                dot: o.dot,
                hint: o.hint,
                enabled: o.enabled,
                selected: o.value == value,
                cursor: i == cursor,
                onPress: o.enabled ? () => onPick(o.value) : null,
              ),
            if (clearable)
              PickerRow(
                key: Key('property-option-$id-clear'),
                label: clearLabel,
                icon: FLucideIcons.x,
                selected: value == null,
                cursor: cursor == options.length,
                onPress: () => onPick(null),
              ),
          ],
        ),
      ),
    );
  }
}
