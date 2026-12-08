import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'card_box.dart';
import 'comments_section.dart' show CommentsThread;
import 'empty_state.dart';
import 'inbox_card.dart';
import 'markdown_lite.dart';
import 'menu_button.dart';
import 'parts.dart';
import 'property/property_defs.dart';
import 'section_card.dart';
import 'theme.dart';

/// The right pane of the Inbox page's split view: the selected inbox item
/// (who, why, text, Space, time) with its actions, and under it a preview of
/// the item it points to (task, note or event, in any Space) with its
/// comment thread, so a reply, a status change or a close happens without
/// leaving the Inbox. [onCloseAndNext] closes the item and moves the
/// selection on; null when there is no next to go to.
class InboxDetail extends StatelessWidget {
  const InboxDetail({
    super.key,
    required this.state,
    required this.uid,
    required this.now,
    this.onCloseAndNext,
  });
  final AppState state;
  final String uid;
  final DateTime now;
  final Future<void> Function()? onCloseAndNext;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final item = state.inboxItemById(uid);
      if (item == null) {
        return const EmptyState(
          'This item is gone',
          key: Key('inbox-detail-gone'),
        );
      }
      final t = tokensOf(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.cardGap,
        children: [
          _head(context, item),
          if (item.targetUid != null) _target(context, item),
        ],
      );
    },
  );

  Widget _head(BuildContext context, InboxItem item) {
    final t = tokensOf(context);
    final captured = item.reason == InboxReason.captured;
    final editable = state.inboxItemEditable(item);
    final hasTarget = state.inboxHasTarget(item);
    final ago = relativeAgo(item.created, now);
    return CardBox(
      key: const Key('inbox-detail'),
      padding: cardPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.rowGap,
        children: [
          Row(
            spacing: t.space.inlineGap,
            children: [
              Icon(
                inboxReasonIcon(item.reason),
                size: t.icons.md,
                color: t.muted,
              ),
              Expanded(
                child: Text(
                  item.title.isEmpty ? 'Untitled' : item.title,
                  key: const Key('inbox-detail-title'),
                  style: t.type.titleStyle,
                ),
              ),
            ],
          ),
          Text(
            [
              inboxCaption(state, item, ago),
              if (item.closed) 'Closed',
            ].join(' · '),
            key: const Key('inbox-detail-meta'),
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
          if (item.body.trim().isNotEmpty)
            KeyedSubtree(
              key: const Key('inbox-detail-body'),
              child: MarkdownLite(item.body),
            ),
          if (editable)
            Wrap(
              spacing: t.space.inlineGap,
              runSpacing: t.space.rowGap,
              children: [
                if (item.closed)
                  ActionButton(
                    'Reopen',
                    key: const Key('inbox-detail-reopen'),
                    onPress: (_) => state.reopenInboxItem(item.uid),
                  )
                else ...[
                  ActionButton(
                    'Close',
                    key: const Key('inbox-detail-close'),
                    onPress: (_) => state.closeInboxItem(item.uid),
                  ),
                  if (onCloseAndNext != null)
                    ActionButton(
                      'Close and next',
                      key: const Key('inbox-detail-close-next'),
                      onPress: (_) => onCloseAndNext!(),
                    ),
                ],
                if (hasTarget)
                  ActionButton(
                    'Open in place',
                    key: const Key('inbox-detail-open'),
                    onPress: (_) => state.openInboxTarget(
                      item,
                      mode: state.modifierOpenMode,
                    ),
                  ),
                if (captured && !item.closed) ...[
                  ActionButton(
                    'Edit',
                    key: const Key('inbox-detail-edit'),
                    onPress: (c) => showEditCaptureDialog(c, state, item),
                  ),
                  ActionButton(
                    'File as task…',
                    key: const Key('inbox-detail-task'),
                    onPress: (c) => fileInboxAsTaskDialog(c, state, item),
                  ),
                  ActionButton(
                    'File as note',
                    key: const Key('inbox-detail-note'),
                    onPress: (_) => state.fileInboxAsNote(item.uid),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _target(BuildContext context, InboxItem item) {
    final t = tokensOf(context);
    final target = state.inboxTargetOf(item);
    if (target == null) {
      return const EmptyState(
        'What this points to is gone',
        key: Key('inbox-target-gone'),
      );
    }
    final kind = switch (target.kind) {
      InboxTargetKind.note => 'Note',
      InboxTargetKind.task => 'Task',
      InboxTargetKind.event => 'Event',
    };
    final status = target.status;
    final facts = [
      if (target.when.isNotEmpty) target.when,
      if (target.place.isNotEmpty) target.place,
    ].join(' · ');
    return SectionCard(
      key: Key('inbox-target-${target.uid}'),
      title: kind,
      children: [
        Text(
          target.title.isEmpty ? 'Untitled' : target.title,
          key: const Key('inbox-target-title'),
          style: t.type.titleStyle,
        ),
        if (status != null)
          Align(
            alignment: Alignment.centerLeft,
            child: _statusControl(target, status),
          ),
        if (facts.isNotEmpty)
          Text(
            facts,
            key: const Key('inbox-target-facts'),
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
        if (target.body.trim().isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: t.space.rowGap),
            child: KeyedSubtree(
              key: const Key('inbox-target-body'),
              child: MarkdownLite(target.body),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(top: t.space.cardGap),
          child: Text(
            'Comments',
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
        ),
        CommentsThread(
          key: ValueKey('inbox-thread-${target.uid}'),
          state: state,
          uid: target.uid,
          spaceId: target.spaceId,
        ),
      ],
    );
  }

  /// The task's status as the shared menu button: the choice moves the task
  /// in its own Space.
  Widget _statusControl(InboxTarget target, String status) {
    if (!state.spaceWritable(target.spaceId, tasks: true)) {
      return Text(statusWordOf(status), key: const Key('inbox-target-status'));
    }
    return ToolbarMenuButton(
      keyName: 'inbox-target-status',
      icon: Props.status.icon,
      label: statusWordOf(status),
      closeOnPick: true,
      sections: [
        MenuSection('Status', [
          for (final (word, label) in statusWords)
            MenuChoice(
              word,
              label,
              dot: word,
              checked: word == status,
              onPress: () {
                if (word == 'done' && target.blocked) return;
                state.setTaskStatusIn(target.spaceId, target.uid, word);
              },
            ),
        ]),
      ],
    );
  }
}
