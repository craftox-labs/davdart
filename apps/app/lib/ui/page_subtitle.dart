import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The muted one-line caption under a workspace page's title, saying what the
/// page covers (`ws-subtitle` for tests). Every workspace page uses this one,
/// so the caption's look changes in one place.
class PageSubtitle extends StatelessWidget {
  const PageSubtitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Text(
      text,
      key: const Key('ws-subtitle'),
      style: t.type.captionStyle.copyWith(color: t.muted),
      overflow: TextOverflow.ellipsis,
    );
  }
}
