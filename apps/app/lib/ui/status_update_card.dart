import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import 'card_link.dart';
import '../state/portfolio_rules.dart' show healthLabel, updateTitle;
import 'chips.dart' show HealthPill;
import 'empty_state.dart';
import 'markdown_lite.dart';
import 'parts.dart';
import 'section_card.dart';
import 'segmented.dart';
import 'theme.dart';

/// A project's status update card: the latest update (health, date, author,
/// text), a Post update action and a History of the earlier ones; a muted
/// "Update missing" line when [missing] (open work and no recent update).
/// Keys: `<keyPrefix>` (card), `-post`, `-history`, `-missing`, `-empty`,
/// `-health`, `-body`.
class StatusUpdateCard extends StatelessWidget {
  const StatusUpdateCard({
    super.key,
    required this.state,
    required this.projectUid,
    required this.now,
    required this.missing,
    this.keyPrefix = 'proj-update',
  });
  final AppState state;
  final String projectUid;
  final DateTime now;
  final bool missing;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final all = updatesOf(projectUid, state.updateNotes);
    final latest = all.isEmpty ? null : all.first;
    return SectionCard(
      key: Key(keyPrefix),
      title: updateTitle,
      action: CardLinks(
        children: [
          if (all.length > 1)
            CardLink(
              key: Key('$keyPrefix-history'),
              label: 'History',
              onPress: () => showUpdateHistory(context, state, all, now),
            ),
          if (state.editable)
            CardLink(
              key: Key('$keyPrefix-post'),
              label: 'Post update',
              onPress: () => showPostUpdateDialog(context, state, projectUid),
            ),
        ],
      ),
      children: [
        // One empty-state line: "Update missing" when open work has no
        // recent update (it covers "no updates yet"), else "No updates yet".
        if (latest != null)
          UpdateEntry(
            key: Key('$keyPrefix-latest'),
            state: state,
            note: latest,
            now: now,
          ),
        if (missing)
          EmptyState(EmptyText.updateMissing, key: Key('$keyPrefix-missing'))
        else if (latest == null)
          EmptyState(EmptyText.noUpdates, key: Key('$keyPrefix-empty')),
      ],
    );
  }
}

/// One status update: its health pill, day and author, then its text through
/// the Markdown renderer. The card's latest update and every History row.
class UpdateEntry extends StatelessWidget {
  const UpdateEntry({
    super.key,
    required this.state,
    required this.note,
    required this.now,
  });
  final AppState state;
  final Note note;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final at = note.created ?? note.dtstamp;
    final day = dayLabel(wallDay(wallNow(at)), wallDay(wallNow(now)));
    final text = PlanItem.fromNote(note).text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.rowGap,
      children: [
        Row(
          spacing: t.space.inlineGap,
          children: [
            HealthPill(healthOf(note), key: Key('health-${note.uid}')),
            Flexible(
              child: Text(
                '$day · ${state.updateAuthor(note)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.type.captionStyle.copyWith(color: t.muted),
              ),
            ),
          ],
        ),
        if (text.isNotEmpty) MarkdownLite(text, key: Key('body-${note.uid}')),
      ],
    );
  }
}

/// The History dialog of a project's status updates, newest first.
Future<void> showUpdateHistory(
  BuildContext context,
  AppState state,
  List<Note> updates,
  DateTime now,
) {
  final t = tokensOf(context);
  return showAppDialog(
    context,
    title: 'Status updates',
    width: t.sizes.dialogStandard,
    // The dialog frame scrolls its content, so many updates scroll.
    content: Column(
      key: const Key('update-history'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        for (final n in updates)
          UpdateEntry(
            key: Key('update-history-${n.uid}'),
            state: state,
            note: n,
            now: now,
          ),
      ],
    ),
    actions: const [],
  );
}

/// Posts a status update on [projectUid]: a health choice and the text.
Future<void> showPostUpdateDialog(
  BuildContext context,
  AppState state,
  String projectUid,
) {
  final text = TextEditingController();
  var health = updateHealths.first;
  Future<void> submit(BuildContext ctx) async {
    if (await state.postUpdate(projectUid, health, text.text) && ctx.mounted) {
      Navigator.of(ctx).pop();
    }
  }

  return showAppDialog(
    context,
    title: 'Post update',
    width: tokensOf(context).sizes.dialogStandard,
    content: StatefulBuilder(
      builder: (ctx, setLocal) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: tokensOf(ctx).space.cardGap,
        children: [
          Segmented<String>(
            key: const Key('update-health'),
            fullWidth: true,
            value: health,
            onChanged: (h) => setLocal(() => health = h),
            segments: [
              for (final h in updateHealths)
                Segment(h, healthLabel(h), 'update-health-$h'),
            ],
          ),
          field(
            key: const Key('update-text'),
            controller: text,
            autofocus: true,
            minLines: 4,
            maxLines: 10,
            hint: 'How is the project going? What changed, what is next.',
          ),
        ],
      ),
    ),
    actions: [
      ActionButton('Post', key: const Key('update-post'), onPress: submit),
    ],
  );
}
