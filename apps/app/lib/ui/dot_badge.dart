import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'theme.dart';

/// The one still dot: a small filled circle in the accent colour, no number,
/// no motion. Marks something unseen without asking for attention. Drawn
/// from the dot size token, so no site hand-builds its own.
class DotBadge extends StatelessWidget {
  const DotBadge({super.key, this.semanticsLabel = 'New'});

  /// What assistive tech reads for the dot. The app has no string table;
  /// the label sits in a plain [Semantics] (no own node), so it merges into
  /// the row's semantics that holds it.
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Semantics(
      label: semanticsLabel,
      child: Container(
        width: t.sizes.unseenDot,
        height: t.sizes.unseenDot,
        decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
      ),
    );
  }
}

/// The dot for item [uid] when [state] holds it as unseen, with the gap that
/// separates it from what is before it in a row; nothing otherwise. Rows put
/// it right after the title.
class UnseenDot extends StatelessWidget {
  const UnseenDot({super.key, required this.state, required this.uid});
  final AppState state;
  final String uid;

  @override
  Widget build(BuildContext context) {
    if (!state.isUnseen(uid)) return const SizedBox.shrink();
    final t = tokensOf(context);
    return Padding(
      padding: EdgeInsets.only(left: t.space.sm),
      child: DotBadge(key: Key('unseen-$uid')),
    );
  }
}
