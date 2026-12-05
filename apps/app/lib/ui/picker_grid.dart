import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The one grid of the icon and colour pickers: as many columns as cells of
/// at least [SizeTokens.swatch] fit the width (at most
/// [SizeTokens.swatchColumns]), then the cells stretch so each row spans edge
/// to edge. Cells are square, and the gap ([SizeTokens.swatchGap]) is the same
/// between columns and between rows. A short last row keeps the columns above.
/// Each child fills its cell.
class PickerGrid extends StatelessWidget {
  const PickerGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final s = tokensOf(context).sizes;
    return LayoutBuilder(
      builder: (context, box) {
        final cols = s.swatchesPerRow(box.maxWidth);
        final cell = (box.maxWidth - s.swatchGap * (cols - 1)) / cols;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: s.swatchGap,
          children: [
            for (var i = 0; i < children.length; i += cols)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: s.swatchGap,
                children: [
                  for (final c in children.skip(i).take(cols))
                    SizedBox(width: cell, height: cell, child: c),
                ],
              ),
          ],
        );
      },
    );
  }
}
