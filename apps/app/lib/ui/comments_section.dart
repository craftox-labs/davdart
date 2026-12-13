import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart' show relativeTime;
import 'card_box.dart';
import 'collapsible_section.dart';
import 'composer.dart';
import 'mobile_nav.dart' show commentTarget;
import 'item_sections.dart' show ItemSection;
import 'section_card.dart';
import 'empty_state.dart';
import 'markdown_lite.dart';
import 'menu_row.dart';
import 'parts.dart';
import 'identity.dart';
import 'theme.dart';

/// The `@partial` the cursor is in at the end of [text] up to [cursor], or
/// null. Returns the start of the `@` and the partial name.
({int start, String prefix})? mentionAt(String text, int cursor) {
  final end = cursor < 0 || cursor > text.length ? text.length : cursor;
  final m = RegExp(r'(?<![\w@.])@([A-Za-z0-9._-]*)$')
      .firstMatch(text.substring(0, end));
  if (m == null) return null;
  return (start: m.start, prefix: m.group(1)!.toLowerCase());
}

/// The `@name` completions under a text field, one tappable row each.
/// [keyPrefix] namespaces the keys (`mention-suggestions`, `mention-<name>`).
class MentionSuggestions extends StatelessWidget {
  const MentionSuggestions({
    super.key,
    required this.names,
    required this.onPick,
    this.keyPrefix = 'mention',
  });
  final List<String> names;
  final void Function(String name) onPick;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Padding(
      key: Key('$keyPrefix-suggestions'),
      padding: EdgeInsets.only(top: t.space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final n in names)
            FTappable(
              key: Key('$keyPrefix-$n'),
              onPress: () => onPick(n),
              child: MenuRow(kind: MenuRowKind.mention, label: '@$n'),
            ),
        ],
      ),
    );
  }
}

/// The Comments section of a note, task or event page and of the Inbox
/// preview: the composer, then the header and thread. A sort button in the header
/// flips between oldest first (the default) and newest first; the choice is
/// kept in the prefs for every item. Own comments can be edited and deleted.
class CommentsSection extends StatefulWidget {
  const CommentsSection({
    super.key,
    required this.state,
    required this.uid,
    this.initiallyCollapsed = false,
    this.spaceId,
    this.showEmpty = false,
    this.limit,
    this.boxed = false,
    this.title,
  });
  final AppState state;
  final String uid;

  /// The item's title for the phone's Comment dialog when the item is in
  /// another Space (the open Space's own item is found from the place).
  final String? title;

  /// Caps the thread to the latest [limit] comments with a Show all row (a
  /// project page, where Comments is one block among many).
  final int? limit;

  /// Sits the section in a dashboard card (the project page's card grid).
  final bool boxed;

  /// Keeps the section (with a "No comments" line) when there are none and
  /// the Space is read-only, instead of leaving it out (the Inbox preview).
  final bool showEmpty;

  /// The Space the item lives in when it is not the open one (the Inbox's
  /// preview); see [CommentsThread.spaceId].
  final String? spaceId;

  /// Starts collapsed when nothing saved says otherwise; the choice is kept
  /// per item.
  final bool initiallyCollapsed;

  /// The pref that holds the order ('true' for newest first).
  static const sortPref = 'davdart.comments-newest-first.v1';

  @override
  State<CommentsSection> createState() => _CommentsSectionState();
}

class _CommentsSectionState extends State<CommentsSection> {
  late bool _newest =
      widget.state.prefs?.read(CommentsSection.sortPref) == 'true';
  late bool _collapsed = _initialCollapsed();

  String get _prefKey => 'davdart.comments-collapsed.v1.${widget.uid}';

  /// The saved state when there is one, else [CommentsSection.initiallyCollapsed].
  bool _initialCollapsed() {
    final saved = widget.state.prefs?.read(_prefKey);
    return saved == null || saved.isEmpty
        ? widget.initiallyCollapsed
        : saved == 'true';
  }

  @override
  void didUpdateWidget(CommentsSection old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _collapsed = _initialCollapsed();
  }

  /// Collapses or expands the thread (the composer stays) and keeps the
  /// choice per item.
  void _setCollapsed(bool v) {
    setState(() => _collapsed = v);
    final prefs = widget.state.prefs;
    if (v) {
      prefs?.write(_prefKey, 'true');
    } else {
      prefs?.remove(_prefKey);
    }
  }

  void _flip() {
    setState(() => _newest = !_newest);
    final prefs = widget.state.prefs;
    if (_newest) {
      prefs?.write(CommentsSection.sortPref, 'true');
    } else {
      prefs?.remove(CommentsSection.sortPref);
    }
  }

  /// The item's title when the phone comments through the header's + (the
  /// inline field is hidden there), else null.
  String? _phoneAddTitle(BuildContext context, bool writable) {
    if (!writable || !narrowLayout(context)) return null;
    if (widget.spaceId != null) return widget.title;
    final target = commentTarget(widget.state);
    return target != null && target.uid == widget.uid ? target.title : null;
  }

  /// The header's actions: the sort flip (with comments) and, on the phone,
  /// the + that opens the Comment dialog (the inline field is hidden there).
  Widget? _trailing(BuildContext context, bool hasComments, bool writable) {
    final addTitle = _phoneAddTitle(context, writable);
    final add = addTitle != null;
    if (!hasComments && !add) return null;
    final t = tokensOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasComments)
          IconAction(
            key: Key('comments-sort-${widget.uid}'),
            tooltip: _newest
                ? 'Newest first (tap for oldest first)'
                : 'Oldest first (tap for newest first)',
            icon: _newest
                ? FLucideIcons.arrowDownWideNarrow
                : FLucideIcons.arrowUpNarrowWide,
            onPress: _flip,
          ),
        if (add) ...[
          if (hasComments) SizedBox(width: t.space.inlineGap),
          IconAction(
            key: Key('comments-add-${widget.uid}'),
            tooltip: 'Add comment',
            icon: FLucideIcons.plus,
            onPress: () => showCommentDialog(
              context,
              widget.state,
              widget.uid,
              addTitle,
              spaceId: widget.spaceId,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final uid = widget.uid;
    final spaceId = widget.spaceId;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final comments = state.commentsFor(uid, spaceId: spaceId);
        final writable = spaceId == null
            ? state.editable
            : state.spaceWritable(spaceId);
        if (comments.isEmpty && !writable && !widget.showEmpty) {
          return const SizedBox.shrink();
        }
        final section = CollapsibleSection(
          key: Key('comments-$uid'),
          id: 'comments-$uid',
          title: ItemSection.comments,
          count: comments.isEmpty ? null : comments.length,
          collapsed: _collapsed,
          onChanged: _setCollapsed,
          trailing: _trailing(context, comments.isNotEmpty, writable),
          // The phone comments through the header's + (and the FAB's Comment)
          // dialog ([showCommentDialog]); the inline field is for wide
          // layouts.
          pinned: writable && _phoneAddTitle(context, writable) == null
              ? ThreadComposer(
                  state: state,
                  uid: uid,
                  spaceId: spaceId,
                  onSent: () {
                    if (_collapsed) _setCollapsed(false);
                  },
                )
              : null,
          child: comments.isEmpty
              ? (writable && _phoneAddTitle(context, writable) == null
                    ? null
                    : EmptyState(
                        'No comments',
                        key: Key('comments-empty-$uid'),
                      ))
              : CommentsThread(
                  key: spaceId == null ? null : ValueKey('inbox-thread-$uid'),
                  state: state,
                  uid: uid,
                  spaceId: spaceId,
                  newestFirst: _newest,
                  limit: widget.limit,
                ),
        );
        return widget.boxed
            ? CardBox(
                key: Key('comments-card-$uid'),
                padding: cardPadding(context),
                child: section,
              )
            : section;
      },
    );
  }
}

/// A thread of comments, oldest first. With a
/// [limit] only the latest [limit] show and a Show all row opens the rest.
class CommentsThread extends StatefulWidget {
  const CommentsThread({
    super.key,
    required this.state,
    required this.uid,
    this.limit,
    this.spaceId,
    this.newestFirst = false,
  });
  final AppState state;
  final String uid;
  final int? limit;

  /// Lists the newest comment first.
  final bool newestFirst;

  /// The Space the item lives in when it is not the open one (the Inbox page's
  /// preview): comments are read from and sent to that Space, and its rows
  /// are read-only.
  final String? spaceId;

  @override
  State<CommentsThread> createState() => _CommentsThreadState();
}

class _CommentsThreadState extends State<CommentsThread> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final state = widget.state;
    final uid = widget.uid;
    final spaceId = widget.spaceId;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final all = state.commentsFor(uid, spaceId: spaceId);
        final cap = widget.limit;
        final hidden = cap == null || _all ? 0 : all.length - cap;
        final shown = hidden > 0 ? all.sublist(all.length - cap!) : all;
        final comments = widget.newestFirst ? shown.reversed.toList() : shown;
        final now = DateTime.now();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.md,
          children: [
            if (hidden > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: FButton(
                  key: Key('comments-show-all-$uid'),
                  variant: FButtonVariant.ghost,
                  size: FButtonSizeVariant.xs,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => setState(() => _all = true),
                  child: Text('Show all ${all.length}'),
                ),
              ),
            for (final c in comments)
              CommentRow(
                key: Key('comment-${c.uid}'),
                state: state,
                comment: c,
                now: now,
                readOnly: spaceId != null,
              ),
          ],
        );
      },
    );
  }
}

/// The composer that adds a comment to item [uid], above a thread.
/// Nothing in a read-only Space.
class ThreadComposer extends StatelessWidget {
  const ThreadComposer({
    super.key,
    required this.state,
    required this.uid,
    this.spaceId,
    this.onSent,
  });
  final AppState state;
  final String uid;
  final String? spaceId;

  /// Called after a comment was saved.
  final VoidCallback? onSent;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => !state.spaceWritable(spaceId)
        ? const SizedBox.shrink()
        : Composer(
            key: Key('comment-composer-$uid'),
            fieldKey: const Key('comment-field'),
            sendKey: const Key('comment-send'),
            hint: 'Write a comment, @ to mention',
            submitLabel: 'Send',
            initialText: state.commentDraft(uid),
            onChanged: (text) => state.setCommentDraft(uid, text),
            mentionNames: () => state.mentionNames,
            onSubmit: (text) async {
              final ok = await state.addComment(uid, text, spaceId: spaceId);
              if (ok) onSent?.call();
              return ok;
            },
          ),
  );
}

/// A dialog with a comment field for item [uid] titled [title] (the phone's
/// + menu entry): the same [Composer] and mentions as [ThreadComposer], the
/// same draft and the same [AppState.addComment].
Future<void> showCommentDialog(
  BuildContext context,
  AppState state,
  String uid,
  String title, {
  String? spaceId,
}) {
  final text = TextEditingController(text: state.commentDraft(uid));
  Future<void> submit(BuildContext ctx) async {
    final v = text.text;
    if (v.trim().isEmpty) return;
    // Closes only once it was saved: a failure keeps the text.
    if (await state.addComment(uid, v, spaceId: spaceId)) {
      // The sent text is no longer a draft (the inline composer clears it the
      // same way when it sends).
      state.setCommentDraft(uid, '');
      if (ctx.mounted) Navigator.of(ctx).pop();
    }
  }

  return showAppDialog(
    context,
    title: 'Comment',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokensOf(context).space.rowGap,
      children: [
        Text(
          title,
          key: const Key('comment-dialog-target'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: paneTitleStyle(tokensOf(context), muted: true),
        ),
        Composer(
          controller: text,
          fieldKey: const Key('comment-dialog-field'),
          hint: 'Write a comment, @ to mention',
          onChanged: (v) => state.setCommentDraft(uid, v),
          maxLines: 6,
          autofocus: true,
          mentionNames: () => state.mentionNames,
          onSubmit: (_) async {
            await submit(context);
            return false;
          },
        ),
      ],
    ),
    actions: [
      ActionButton(
        'Send',
        key: const Key('comment-dialog-send'),
        onPress: submit,
      ),
    ],
  );
}

/// One comment: author with a human or agent mark, relative time, body.
class CommentRow extends StatefulWidget {
  const CommentRow({
    super.key,
    required this.state,
    required this.comment,
    required this.now,
    this.readOnly = false,
  });
  final AppState state;
  final Comment comment;
  final DateTime now;

  /// No edit or delete: the comment is of another Space.
  final bool readOnly;

  @override
  State<CommentRow> createState() => _CommentRowState();
}

class _CommentRowState extends State<CommentRow> {
  bool _editing = false;

  Future<void> _delete() => showAppDialog(
    context,
    destructive: true,
    title: 'Delete comment?',
    content: const Text('This comment will be deleted.'),
    actions: [
      const CancelButton(),
      ActionButton(
        'Delete',
        key: const Key('comment-delete-confirm'),
        onPress: (ctx) {
          Navigator.of(ctx).pop();
          widget.state.deleteComment(widget.comment.uid);
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final c = widget.comment;
    final own =
        !widget.readOnly &&
        widget.state.editable &&
        widget.state.isOwnComment(c);
    final agent = c.authorKind == 'agent';
    final time = relativeTime(c.created, widget.now);
    return CardBox(
      padding: cardPadding(context, headless: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AuthorLine(
            name: c.author,
            agent: agent,
            time: c.edited ? '$time (edited)' : time,
            markKey: Key('comment-mark-${c.uid}'),
            nameKey: Key('comment-author-${c.uid}'),
            timeKey: Key('comment-time-${c.uid}'),
            trailing: [
              if (own && !_editing) ...[
                EditAction(
                  key: Key('comment-edit-${c.uid}'),
                  compact: !narrowLayout(context),
                  tooltip: 'Edit comment',
                  onPress: () => setState(() => _editing = true),
                ),
                IconAction(
                  key: Key('comment-delete-${c.uid}'),
                  compact: !narrowLayout(context),
                  tooltip: 'Delete comment',
                  icon: FLucideIcons.trash2,
                  onPress: _delete,
                ),
              ],
            ],
          ),
          SizedBox(height: t.space.xs),
          if (_editing)
            Composer(
              key: Key('comment-editor-${c.uid}'),
              fieldKey: const Key('comment-field'),
              sendKey: const Key('comment-send'),
              cancelKey: const Key('comment-cancel'),
              hint: 'Write a comment, @ to mention',
              submitLabel: 'Save',
              initialText: c.body,
              clearOnSend: false,
              mentionNames: () => widget.state.mentionNames,
              onCancel: () => setState(() => _editing = false),
              onSubmit: (text) async {
                final ok = await widget.state.editComment(c.uid, text);
                if (ok && mounted) setState(() => _editing = false);
                return ok;
              },
            )
          else
            MarkdownLite(c.body),
        ],
      ),
    );
  }
}
