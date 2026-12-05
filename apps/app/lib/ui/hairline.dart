import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The one hairline rule: [BorderTokens.hairline] thick in the divider colour,
/// inset by [inset] on both sides (the rail's item column; 0 spans the width).
class HairlineRule extends StatelessWidget {
  const HairlineRule({super.key, this.inset = 0});

  /// Space kept free at the start and the end.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(horizontal: inset),
      child: Container(height: t.borders.hairline, color: t.divider),
    );
  }
}
