import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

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
    this.onLeave,
  });
  final AppState state;
  final String uid;
  final DateTime now;
  final Future<void> Function()? onCloseAndNext;

  /// Runs once Open in place has moved the app to the item's target: the
  /// phone's detail page closes on it.
  final VoidCallback? onLeave;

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
    final editable = state.inboxItemEditable(item);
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
              if (editable && !narrowLayout(context))
                _actions(context, item),
            ],
          ),
          if (editable && narrowLayout(context)) _actions(context, item),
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
        ],
      ),
    );
  }

  /// The item's actions as icon buttons, aligned right on the title row.
  Widget _actions(BuildContext context, InboxItem item) {
    final t = tokensOf(context);
    final captured = item.reason == InboxReason.captured;
    final hasTarget = state.inboxHasTarget(item);
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: t.space.inlineGap,
      children: [
        if (item.closed)
          IconAction(
            key: const Key('inbox-detail-reopen'),
            tooltip: 'Reopen',
            icon: FLucideIcons.undo2,
            onPress: () => state.reopenInboxItem(item.uid),
          )
        else ...[
          IconAction(
            key: const Key('inbox-detail-close'),
            tooltip: 'Close',
            icon: FLucideIcons.check,
            onPress: () => state.closeInboxItem(item.uid),
          ),
          if (onCloseAndNext != null)
            IconAction(
              key: const Key('inbox-detail-close-next'),
              tooltip: 'Close and next',
              icon: FLucideIcons.skipForward,
              onPress: () => onCloseAndNext!(),
            ),
        ],
        if (hasTarget)
          IconAction(
            key: const Key('inbox-detail-open'),
            tooltip: 'Open in place',
            icon: FLucideIcons.externalLink,
            onPress: () async {
              if (await state.openInboxTargetInContext(item)) onLeave?.call();
            },
          ),
        if (captured && !item.closed) ...[
          EditAction(
            key: const Key('inbox-detail-edit'),
            onPress: () => showEditCaptureDialog(context, state, item),
          ),
          IconAction(
            key: const Key('inbox-detail-task'),
            tooltip: 'File as task',
            icon: FLucideIcons.listPlus,
            onPress: () => fileInboxAsTaskDialog(context, state, item),
          ),
          IconAction(
            key: const Key('inbox-detail-note'),
            tooltip: 'File as note',
            icon: FLucideIcons.filePlus,
            onPress: () => state.fileInboxAsNote(item.uid),
          ),
        ],
        IconAction(
          key: const Key('inbox-detail-delete'),
          tooltip: 'Delete',
          icon: FLucideIcons.trash2,
          onPress: () => confirmDeleteInbox(context, state, item),
        ),
      ],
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

/// The phone's version of the split view's right pane: the item on a page of
/// its own, with a back button. It leaves by itself (once) when the item is
/// gone (deleted) or after Open in place.
class InboxDetailPage extends StatefulWidget {
  const InboxDetailPage({super.key, required this.state, required this.uid});
  final AppState state;
  final String uid;

  @override
  State<InboxDetailPage> createState() => _InboxDetailPageState();
}

class _InboxDetailPageState extends State<InboxDetailPage> {
  var _left = false;

  /// Removes this page's own route, once: a dialog open above it stays, and
  /// a second call (a double tap, the item vanishing as the Space switches)
  /// does nothing.
  void _leave() {
    if (_left || !mounted) return;
    _left = true;
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FScaffold(
      key: const Key('inbox-detail-page'),
      header: FHeader.nested(
        title: const Text('Inbox'),
        prefixes: [FHeaderAction.back(onPress: _leave)],
      ),
      child: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          // Deleted from here (or elsewhere): nothing left to show.
          if (widget.state.inboxItemById(widget.uid) == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _leave());
          }
          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: t.space.pagePaddingH,
              vertical: t.space.pagePaddingTop,
            ),
            child: InboxDetail(
              state: widget.state,
              uid: widget.uid,
              now: DateTime.now(),
              onLeave: _leave,
            ),
          );
        },
      ),
    );
  }
}

/// Shows inbox item [uid] on its own page (the phone's tap on a row).
Future<void> openInboxDetailPage(
  BuildContext context,
  AppState state,
  String uid,
) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    pageBuilder: (_, _, _) => InboxDetailPage(state: state, uid: uid),
  ),
);
