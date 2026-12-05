import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The muted dash a table cell shows when it has no value (no due date, no
/// priority, no project).
class EmptyCell extends StatelessWidget {
  const EmptyCell({super.key});

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Text('—', style: t.type.bodyStyle.copyWith(color: t.muted));
  }
}
