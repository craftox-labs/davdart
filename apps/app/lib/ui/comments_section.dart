import 'dart:math' as math;

import 'package:davdart/davdart.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'card_box.dart';
import 'collapsible_section.dart';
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

/// The Comments section of a note or task page: the thread oldest first and a
/// composer at the bottom. Own comments can be edited and deleted.
class CommentsSection extends StatelessWidget {
  const CommentsSection({super.key, required this.state, required this.uid});
  final AppState state;
  final String uid;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final comments = state.commentsFor(uid);
        if (comments.isEmpty && !state.editable) {
          return const SizedBox.shrink();
        }
        final now = DateTime.now();
        return CollapsibleSection(
          key: Key('comments-$uid'),
          id: 'comments-$uid',
          title: 'Comments',
          count: comments.isEmpty ? null : comments.length,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final c in comments)
                Padding(
                  padding: EdgeInsets.only(top: t.space.md),
                  child: CommentRow(
                    key: Key('comment-${c.uid}'),
                    state: state,
                    comment: c,
                    now: now,
                  ),
                ),
              if (state.editable)
                Padding(
                  padding: EdgeInsets.only(top: t.space.lg),
                  child: CommentComposer(
                    key: Key('comment-composer-$uid'),
                    state: state,
                    draftId: uid,
                    onSubmit: (text) => state.addComment(uid, text),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One comment: author with a human or agent mark, relative time, body.
class CommentRow extends StatefulWidget {
  const CommentRow({
    super.key,
    required this.state,
    required this.comment,
    required this.now,
  });
  final AppState state;
  final Comment comment;
  final DateTime now;

  @override
  State<CommentRow> createState() => _CommentRowState();
}

class _CommentRowState extends State<CommentRow> {
  bool _editing = false;

  Future<void> _delete() => showAppDialog(
    context,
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
    final own = widget.state.editable && widget.state.isOwnComment(c);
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

  /// The height the user dragged the field to; null keeps the height the
  /// field takes for its two lines, which the narrow layout gives more room
  /// (touch padding, a larger text scale), so it is measured, not assumed.
  double? _height;
  double _natural = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureNatural());
  }

  void _measureNatural() {
    if (!mounted || _height != null) return;
    final box = _fieldKey.currentContext?.findRenderObject();
    if (box is! RenderBox || box.size.height <= 0) return;
    setState(() => _natural = box.size.height);
  }

  /// The field's height as rendered now. A drag takes its origin from this, so
  /// it adds its delta to what is on screen: the field grows while typing, and
  /// a snapshot from the first frame would pull a long draft back to it.
  double _fieldHeight() {
    final box = _fieldKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.size.height > 0) return box.size.height;
    return _height ?? _natural;
  }

  @override
  void dispose() {
    _saveDraft();
    _controller.removeListener(_changed);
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
              SizedBox(
                key: _fieldKey,
                height: _height,
                child: field(
                  key: const Key('comment-field'),
                  controller: _controller,
                  focusNode: _focus,
                  hint: 'Write a comment, @ to mention',
                  minLines: 2,
                  maxLines: null,
                ),
              ),
              // Drag the field's bottom edge to make it taller; a double-click
              // returns it to its two-line height.
              ResizeHandle.vertical(
                key: const Key('comment-resize'),
                height: _fieldHeight,
                min: _natural,
                max: math.max(t.sizes.commentFieldMax, _natural),
                grow: 1,
                onResize: (h) => setState(() => _height = h),
                onEnd: () {},
                onReset: () => setState(() => _height = null),
              ),
            ],
          ),
        ),
        if (names.isNotEmpty)
          Padding(
            key: const Key('mention-suggestions'),
            padding: EdgeInsets.only(top: t.space.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final n in names)
                  FTappable(
                    key: Key('mention-$n'),
                    onPress: () => _pick(n),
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
          ),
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
