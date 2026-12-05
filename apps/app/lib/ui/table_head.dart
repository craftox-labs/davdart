import 'package:flutter/widgets.dart';

import 'hairline.dart';
import 'theme.dart';

/// One column of a [TableHeadRow]: its [label] and fixed [width] (none: it
/// takes the rest). [inset] indents the label inside its cell (a column whose
/// rows start with an icon).
class TableHeadCell {
  const TableHeadCell(this.label, {this.width, this.inset, this.leading});
  final String label;
  final double? width;
  final double? inset;

  /// A control in the [inset] space before the label (left-aligned).
  final Widget? leading;
}

/// The one table header: muted caption labels in the table's column widths
/// ([SizeTokens.tableHead] high, [SizeTokens.tableColGap] apart), over a
/// hairline. Used by the Portfolio and the workspace Tasks list; the rows
/// below lay their cells out in the same widths.
class TableHeadRow extends StatelessWidget {
  const TableHeadRow({super.key, required this.cells});
  final List<TableHeadCell> cells;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    Widget cell(TableHeadCell c) {
      Widget label = Text(c.label, style: muted, maxLines: 1);
      if (c.inset != null) {
        label = Row(
          children: [
            SizedBox(
              width: c.inset,
              child: c.leading == null
                  ? null
                  : Align(alignment: Alignment.centerLeft, child: c.leading),
            ),
            Expanded(child: label),
          ],
        );
      }
      return c.width == null
          ? Expanded(child: label)
          : SizedBox(width: c.width, child: label);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: t.sizes.tableHead,
          child: Row(
            spacing: t.sizes.tableColGap,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [for (final c in cells) cell(c)],
          ),
        ),
        const HairlineRule(),
      ],
    );
  }
}
