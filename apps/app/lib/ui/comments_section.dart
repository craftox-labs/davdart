import 'dart:math' as math;

import 'package:davdart/davdart.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'card_box.dart';
import 'collapsible_section.dart';
import 'item_sections.dart' show ItemSection;
import 'section_card.dart';
import 'count_badge.dart';
import 'empty_state.dart';
import 'markdown_lite.dart';
import 'parts.dart';
import 'resize_handle.dart';
import 'surface.dart';
import 'theme.dart';

/// "just now", "5 min ago", "3 h ago", "2 d ago", then the date.
String relativeTime(DateTime? at, DateTime now) {
  if (at == null) return '';
  final d = now.difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 30) return '${d.inDays} d ago';
  return at.toLocal().toString().substring(0, 10);
}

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
              child: Surface(
                padding: EdgeInsets.symmetric(
                  horizontal: t.space.md,
                  vertical: t.space.sm,
                ),
                child: Text('@$n', style: t.type.bodyStyle),
              ),
            ),
        ],
      ),
    );
  }
}

/// The Comments section of a note, task or event page and of the Inbox
/// preview: the composer on top, then the thread. A sort button in the header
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
  });
  final AppState state;
  final String uid;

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

  void _flip() {
    setState(() => _newest = !_newest);
    final prefs = widget.state.prefs;
    if (_newest) {
      prefs?.write(CommentsSection.sortPref, 'true');
    } else {
      prefs?.remove(CommentsSection.sortPref);
    }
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
        return CollapsibleSection(
          key: Key('comments-$uid'),
          id: 'comments-$uid',
          title: ItemSection.comments,
          count: comments.isEmpty ? null : comments.length,
          prefs: state.prefs,
          prefKey: 'davdart.comments-collapsed.v1.$uid',
          initiallyCollapsed: widget.initiallyCollapsed,
          trailing: comments.isEmpty
              ? null
              : IconAction(
                  key: Key('comments-sort-$uid'),
                  tooltip: _newest
                      ? 'Newest first (tap for oldest first)'
                      : 'Oldest first (tap for newest first)',
                  icon: _newest
                      ? FLucideIcons.arrowDownWideNarrow
                      : FLucideIcons.arrowUpNarrowWide,
                  onPress: _flip,
                ),
          child: comments.isEmpty && !writable
              ? EmptyState('No comments', key: Key('comments-empty-$uid'))
              : CommentsThread(
                  key: spaceId == null ? null : ValueKey('inbox-thread-$uid'),
                  state: state,
                  uid: uid,
                  spaceId: spaceId,
                  newestFirst: _newest,
                ),
        );
      },
    );
  }
}

/// A project page's Comments card: a plain [SectionCard] (not collapsible)
/// with a count badge in its header and the thread inside, capped to the
/// latest few with a Show all.
class CommentsCard extends StatelessWidget {
  const CommentsCard({super.key, required this.state, required this.uid});
  final AppState state;
  final String uid;

  /// How many of the latest comments show before Show all.
  static const shown = 5;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final comments = state.commentsFor(uid);
      if (comments.isEmpty && !state.editable) return const SizedBox.shrink();
      return SectionCard(
        key: Key('comments-$uid'),
        title: 'Comments',
        action: comments.isEmpty
            ? null
            : CountBadge(comments.length, key: Key('comments-count-$uid')),
        children: [
          CommentsThread(
            key: ValueKey('thread-$uid'),
            state: state,
            uid: uid,
            limit: shown,
          ),
        ],
      );
    },
  );
}

/// A thread of comments, oldest first, with the composer under it. With a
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

  /// Lists the newest comment first (the composer is on top either way).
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
          children: [
            if (state.spaceWritable(spaceId))
              ThreadComposer(state: state, uid: uid, spaceId: spaceId),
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
              Padding(
                padding: EdgeInsets.only(top: t.space.md),
                child: CommentRow(
                  key: Key('comment-${c.uid}'),
                  state: state,
                  comment: c,
                  now: now,
                  readOnly: spaceId != null,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The composer that adds a comment to item [uid], on top of a thread.
/// Nothing in a read-only Space.
class ThreadComposer extends StatelessWidget {
  const ThreadComposer({
    super.key,
    required this.state,
    required this.uid,
    this.spaceId,
  });
  final AppState state;
  final String uid;
  final String? spaceId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => !state.spaceWritable(spaceId)
        ? const SizedBox.shrink()
        : CommentComposer(
            key: Key('comment-composer-$uid'),
            state: state,
            draftId: uid,
            onSubmit: (text) => state.addComment(uid, text, spaceId: spaceId),
          ),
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
      padding: EdgeInsets.all(t.space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // The author and time take the space they need and never push
              // the actions inwards: the actions stay flush with the card's
              // right edge.
              Expanded(
                child: Row(
                  children: [
                    Icon(
                      agent ? FLucideIcons.bot : FLucideIcons.user,
                      key: Key('comment-mark-${c.uid}'),
                      size: t.icons.sm,
                      color: t.muted,
                    ),
                    SizedBox(width: t.space.sm),
                    Flexible(
                      child: Text(
                        c.author,
                        key: Key('comment-author-${c.uid}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.type.semiboldStyle,
                      ),
                    ),
                    SizedBox(width: t.space.md),
                    Flexible(
                      child: Text(
                        c.edited ? '$time (edited)' : time,
                        key: Key('comment-time-${c.uid}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.type.microStyle.copyWith(color: t.muted),
                      ),
                    ),
                  ],
                ),
              ),
              if (own && !_editing) ...[
                IconAction(
                  key: Key('comment-edit-${c.uid}'),
                  compact: !narrowLayout(context),
                  tooltip: 'Edit comment',
                  icon: FLucideIcons.pencil,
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
            CommentComposer(
              key: Key('comment-editor-${c.uid}'),
              state: widget.state,
              initial: c.body,
              submitLabel: 'Save',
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

/// A multi-line field with a Send button; Ctrl/Cmd+Enter sends. Typing `@`
/// offers the known names.
class CommentComposer extends StatefulWidget {
  const CommentComposer({
    super.key,
    required this.state,
    required this.onSubmit,
    this.initial = '',
    this.submitLabel = 'Send',
    this.onCancel,
    this.draftId,
  });
  final AppState state;

  /// Keeps the unsent text under this id (the comment target) in the app
  /// state, so it survives leaving the item. Null for the editor of an
  /// existing comment, which has nothing to keep.
  final String? draftId;

  /// Sends the text; true when it was saved (the field then clears).
  final Future<bool> Function(String text) onSubmit;
  final String initial;
  final String submitLabel;
  final VoidCallback? onCancel;

  @override
  State<CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<CommentComposer> {
  late final _controller = TextEditingController(
    text: widget.initial.isNotEmpty || widget.draftId == null
        ? widget.initial
        : widget.state.commentDraft(widget.draftId!),
  );
  final _focus = FocusNode();
  var _busy = false;

  final _fieldKey = GlobalKey();
  final _oneLineKey = GlobalKey();
  final _twoLineKey = GlobalKey();
  final _oneLineController = TextEditingController();
  final _twoLineController = TextEditingController();

  /// The line count the user dragged the field to, two or more; null keeps
  /// the height the field takes for its own text, up to [_autoLines].
  int? _lines;

  /// The lines the field grows to on its own: past them it scrolls its text
  /// rather than pushing the Send button (and on a phone, everything above it)
  /// off the screen. A drag goes past them.
  static const _autoLines = 6;

  /// The field's two-line height: its floor whatever the draft's length, so a
  /// long draft still drags. Measured from bare twins of the field (see
  /// [_twin]) because the narrow layout gives it more room (touch padding, a
  /// larger text scale), so it is measured, not assumed; unlike the field's
  /// own height it does not follow the text.
  double _floor = 0;

  /// One line of text and the field's padding above and below it, measured the
  /// same way. A drag is in pixels and the field resizes in whole lines: a
  /// field shorter than its text lays the text out past its own box, so the
  /// line count is what makes the text scroll inside the box instead.
  double _line = 0;
  double _pad = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
  }

  void _measure() {
    if (!mounted) return;
    double heightOf(GlobalKey key) {
      final box = key.currentContext?.findRenderObject();
      return box is RenderBox ? box.size.height : 0;
    }

    final one = heightOf(_oneLineKey);
    final two = heightOf(_twoLineKey);
    if (one <= 0 || two <= one) return;
    setState(() {
      _floor = two;
      _line = two - one;
      _pad = 2 * one - two;
    });
  }

  /// The lines a dragged [height] asks for: whole lines, two at least and no
  /// more than fit under [ceiling].
  int _linesFor(double height, double ceiling) {
    if (_line <= 0) return 2;
    final most = math.max(2, ((ceiling - _pad) / _line).floor());
    return ((height - _pad) / _line).round().clamp(2, most);
  }

  /// A bare copy of the field with [lines] lines and no text: laid out, never
  /// painted and never focused, it gives the field's own metrics at this width
  /// and text scale.
  Widget _twin(Key key, TextEditingController controller, int lines) =>
      ExcludeFocus(
        child: Offstage(
          child: field(
            key: key,
            controller: controller,
            minLines: lines,
            maxLines: lines,
          ),
        ),
      );

  /// The field's height as rendered now. A drag takes its origin from this, so
  /// it adds its delta to what is on screen: the field grows while typing, and
  /// a snapshot from the first frame would pull a long draft back to it.
  double _fieldHeight() {
    final box = _fieldKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.size.height > 0) return box.size.height;
    return _floor;
  }

  @override
  void dispose() {
    _saveDraft();
    _controller.removeListener(_changed);
    _oneLineController.dispose();
    _twoLineController.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _saveDraft() {
    final id = widget.draftId;
    if (id != null) widget.state.setCommentDraft(id, _controller.text);
  }

  void _changed() {
    _saveDraft();
    setState(() {});
  }

  List<String> get _suggestions {
    final m = mentionAt(_controller.text, _controller.selection.baseOffset);
    if (m == null) return const [];
    return [
      for (final n in widget.state.mentionNames)
        if (n.startsWith(m.prefix) && n != m.prefix) n,
    ].take(5).toList();
  }

  void _pick(String name) {
    final text = _controller.text;
    final cursor = _controller.selection.baseOffset;
    final m = mentionAt(text, cursor);
    if (m == null) return;
    final end = cursor < 0 || cursor > text.length ? text.length : cursor;
    final next = '${text.substring(0, m.start)}@$name ${text.substring(end)}';
    final at = m.start + name.length + 2;
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: at),
    );
    _focus.requestFocus();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;
    _busy = true;
    final ok = await widget.onSubmit(text);
    _busy = false;
    if (ok && mounted && widget.initial.isEmpty) _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final names = _suggestions;
    final ceiling = t.sizes.commentFieldMax;
    if (_line <= 0) {
      // The twins need a laid-out field: measure after this frame, and again
      // after the first frame that has one (a pane or sheet can start hidden).
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                _send,
            const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KeyedSubtree(
                key: _fieldKey,
                child: field(
                  key: const Key('comment-field'),
                  controller: _controller,
                  focusNode: _focus,
                  hint: 'Write a comment, @ to mention',
                  minLines: _lines ?? 2,
                  maxLines: _lines ?? _autoLines,
                ),
              ),
              // The field's metrics: one line of text and its two-line height.
              _twin(_oneLineKey, _oneLineController, 1),
              _twin(_twoLineKey, _twoLineController, 2),
              // Drag the field's bottom edge to make it taller; a double-click
              // returns it to the height its text takes.
              ResizeHandle.vertical(
                key: const Key('comment-resize'),
                height: _fieldHeight,
                min: math.min(_floor > 0 ? _floor : _fieldHeight(), ceiling),
                max: ceiling,
                grow: 1,
                onResize: (h) => setState(() => _lines = _linesFor(h, ceiling)),
                onEnd: () {},
                onReset: () => setState(() => _lines = null),
              ),
            ],
          ),
        ),
        if (names.isNotEmpty) MentionSuggestions(names: names, onPick: _pick),
        SizedBox(height: t.space.sm),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: t.space.md,
          runSpacing: t.space.sm,
          children: [
            if (widget.onCancel != null)
              FButton(
                key: const Key('comment-cancel'),
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress: widget.onCancel,
                child: const Text('Cancel'),
              ),
            ActionButton(
              widget.submitLabel,
              key: const Key('comment-send'),
              onPress: (_) => _send(),
            ),
          ],
        ),
      ],
    );
  }
}
