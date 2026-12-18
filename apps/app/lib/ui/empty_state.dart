import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';
import 'card_link.dart' show SmallAction;
import 'theme.dart';

/// The wording of the empty states every screen shares, so one state reads
/// the same everywhere: [noMatches] for any filtered list, the rest for a
/// list, board or card that holds nothing.
abstract final class EmptyText {
  static const noMatches = 'No matches';
  static const noNotes = 'No notes';
  static const noNotesCardsHidden =
      'No notes yet. Cards on the Board are hidden here: '
      'Filter > Include cards shows them.';
  static const noProjects = 'No projects yet';
  static const noTasks = 'No tasks yet';
  static const noIssues = 'No issues yet';
  static const nothingComingUp = 'Nothing coming up';
  static const nothingChanged = 'Nothing changed yet';
  static const nothingToday = 'Nothing due or scheduled today';
  static const nothingToSort = 'Nothing to sort';
  static const noProjectsOpened = 'Pin or open a project and it shows here';
  static const nothingOnThisDay = 'Nothing on this day';
  static const noUpdates = 'No updates yet';
  static const updateMissing = 'Update missing';
  static const selectToRead = 'Select an item to read it here';
  static const nothingNeedsAttention = 'Nothing needs attention';
}

/// The one empty (and error) message of a list, board or card: [text] in the
/// muted body colour, centred when it stands in for a whole pane ([centered])
/// and inline-sized when it sits in a card row. [error] colours it with
/// [Tokens.error] for a load failure.
class EmptyState extends StatelessWidget {
  const EmptyState(
    this.text, {
    super.key,
    this.centered = false,
    this.error = false,
    this.large = false,
    this.padding,
    this.actionLabel,
    this.onAction,
    this.actionKey,
  });

  final String text;

  /// An action under the text (a button): what a user can do about it.
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;
  final bool centered;
  final bool error;

  /// Body size for an inline state (a centred one, and any on a phone, is
  /// always body size).
  final bool large;

  /// Defaults to [SpaceTokens.lg] around a centred state and
  /// [SpaceTokens.xs] above and below an inline one.
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // A phone reads body text and presses a full touch target.
    final phone = narrowLayout(context);
    final body = Text(
      text,
      textAlign: centered ? TextAlign.center : null,
      style:
          ((centered || large || phone)
                  ? t.type.bodyStyle
                  : t.type.captionStyle)
              .copyWith(color: error ? t.error : t.muted),
    );
    final padded = Padding(
      padding:
          padding ??
          (centered
              ? EdgeInsets.all(t.space.lg)
              : EdgeInsets.symmetric(vertical: t.space.xs)),
      child: actionLabel == null
          ? body
          : Column(
              crossAxisAlignment: centered
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              spacing: t.space.rowGap,
              children: [
                body,
                SmallAction(
                  key: actionKey,
                  label: actionLabel!,
                  onPress: onAction,
                ),
              ],
            ),
    );
    return centered ? Center(child: padded) : padded;
  }
}
