import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'property/assignee_property_picker.dart' show assigneeLabel;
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

/// A small muted `@name` after an item's title when the item is assigned to
/// someone other than the user; nothing for the user's own and unassigned
/// items. Rows put it right after [UnseenDot]; it takes what room is left
/// and ellipsises. Must sit directly in a row.
class AssigneeLabel extends StatelessWidget {
  const AssigneeLabel({
    super.key,
    required this.state,
    required this.uid,
    this.name,
  });
  final AppState state;
  final String uid;

  /// The assignee, when the item is not the open Space's (so [state] cannot
  /// find it); null reads the open Space's item by [uid].
  final String? name;

  @override
  Widget build(BuildContext context) {
    final item = name == null ? state.findItem(uid) : null;
    final who = name ?? (item == null ? null : state.assigneeOfItem(item));
    if (who == null || who == state.meName) return const SizedBox.shrink();
    final t = tokensOf(context);
    return Flexible(
      child: Padding(
        padding: EdgeInsets.only(left: t.space.sm),
        child: AssigneeName(who, key: Key('assignee-$uid')),
      ),
    );
  }
}

/// The one presentation of an assignee: `@name`, muted, one line. The board
/// card, the list rows and the Tasks view's Assignee column all draw it.
class AssigneeName extends StatelessWidget {
  const AssigneeName(this.name, {super.key, this.me});
  final String name;

  /// The viewer's own name: an assignee equal to it reads "Me", as on the
  /// item's page.
  final String? me;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Semantics(
      label: 'Assigned to $name',
      excludeSemantics: true,
      child: Text(
        assigneeLabel(name, me ?? '') ?? '',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.type.captionStyle.copyWith(color: t.muted),
      ),
    );
  }
}
