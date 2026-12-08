import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import 'comments_section.dart' show MentionSuggestions;
import 'overflow_tip.dart';
import 'parts.dart';
import 'task_menu.dart';
import 'theme.dart';

// The Inbox card's pieces, shared by Home's Inbox card and the Inbox page
// (`inbox_page.dart`): the row of one open item, the capture box and the
// capture dialogs, and the labels they read an item through.

/// `now`, `5m ago`, `3h ago`, `2d ago`, then the date.
String relativeAgo(DateTime? at, DateTime now) {
  if (at == null) return '';
  final d = now.difference(at);
  if (d.inMinutes < 1) return 'now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inDays < 7) return '${d.inDays}d ago';
  return dayLabel(wallDay(wallNow(at)), now);
}

/// The icon of an item's reason: what put it in the Inbox.
IconData inboxReasonIcon(InboxReason r) => switch (r) {
  InboxReason.captured => FLucideIcons.pencil,
  InboxReason.mention => FLucideIcons.atSign,
  InboxReason.assigned => FLucideIcons.userCheck,
  InboxReason.notify => FLucideIcons.bell,
};

/// The source mark: `Captured`, or who it came from. An assignment you made
/// to yourself is a reminder, so it is not credited to you as somebody else.
String inboxSourceLabel(InboxItem i) => switch (i.reason) {
  InboxReason.captured => 'Captured',
  InboxReason.mention => '@${i.from}',
  InboxReason.assigned =>
    i.from == i.recipient ? 'Reminder' : 'Assigned by ${i.from}',
  InboxReason.notify => i.from,
};

/// Opens the New task dialog with [item]'s title and closes the item once
/// the task is made. An item of another Space switches to that Space first,
/// so the task is made where the item was captured.
Future<void> fileInboxAsTaskDialog(
  BuildContext context,
  AppState state,
  InboxItem item,
) async {
  if (!await state.enterInboxSpace(item) || !context.mounted) return;
  showNewTaskDialog(
    context,
    state,
    personal: true,
    initialTitle: item.title,
    onCreated: (_) => state.closeInboxItem(item.uid),
  );
}

/// The caption of an item: its source, how long ago it came, and the Space it
/// is in (only when there are several), joined with dots.
String inboxCaption(AppState state, InboxItem item, String ago) => [
  inboxSourceLabel(item),
  if (ago.isNotEmpty) ago,
  ?state.inboxSpaceName(item),
].join(' · ');

/// One open inbox item as a card row (Home's Inbox card): reason icon, title,
/// source mark and relative time, and a Close action. [prefix] namespaces the
/// keys.
class InboxEntry extends StatelessWidget {
  const InboxEntry({
    super.key,
    required this.state,
    required this.item,
    required this.now,
    this.prefix = 'inbox',
    this.onOpen,
  });
  final AppState state;
  final InboxItem item;
  final DateTime now;
  final String prefix;

  /// Runs after the target is opened (closes the narrow sheet).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final uid = item.uid;
    final hasTarget = state.inboxHasTarget(item);
    Future<void> open() async {
      // Ctrl or Cmd held opens the target the opposite way, like every other
      // list row (see [AppState.modifierOpenMode]).
      if (await state.openInboxTarget(item, mode: state.modifierOpenMode)) {
        onOpen?.call();
      }
    }

    final captured = item.reason == InboxReason.captured;
    // A captured item has no target: a press edits it instead.
    final canEdit = captured && state.inboxItemEditable(item);
    final ago = relativeAgo(item.created, now);
    final project = state.inboxProjectOf(item);
    final head = Row(
      children: [
        Icon(inboxReasonIcon(item.reason), size: t.icons.md, color: t.muted),
        SizedBox(width: t.space.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OverflowTip(
                item.title.isEmpty ? 'Untitled' : item.title,
                style: t.type.bodyStyle,
              ),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      inboxCaption(state, item, ago),
                      key: Key('$prefix-meta-$uid'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.type.captionStyle.copyWith(color: t.muted),
                    ),
                  ),
                  if (project != null)
                    Flexible(
                      child: Padding(
                        padding: EdgeInsets.only(left: t.space.xs),
                        child: OverflowTip(
                          '· ${project.summary}',
                          tip: project.summary,
                          textKey: Key('$prefix-project-$uid'),
                          style: t.type.captionStyle.copyWith(color: t.muted),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (state.inboxItemEditable(item))
          IconAction(
            key: Key('$prefix-close-$uid'),
            compact: !narrowLayout(context),
            tooltip: 'Close',
            icon: FLucideIcons.check,
            onPress: () => state.closeInboxItem(uid),
          ),
      ],
    );
    final body = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.xs,
        vertical: t.space.xs,
      ),
      child: head,
    );
    return FTappable(
      key: Key('$prefix-item-$uid'),
      behavior: HitTestBehavior.opaque,
      onPress: hasTarget
          ? open
          : canEdit
          ? () => showEditCaptureDialog(context, state, item)
          : null,
      child: body,
    );
  }
}

/// The capture field: one line, with the recipients a leading `@` can
/// complete to listed under it (people and agents,
/// [AppState.captureRecipients]). Shared by the capture box and the phone's
/// capture dialog.
class CaptureField extends StatefulWidget {
  const CaptureField({
    super.key,
    required this.state,
    required this.controller,
    required this.fieldKey,
    required this.onSubmit,
    this.autofocus = false,
    this.prefix = 'capture',
  });
  final AppState state;
  final TextEditingController controller;
  final Key fieldKey;
  final void Function() onSubmit;
  final bool autofocus;

  /// Namespaces the suggestion keys.
  final String prefix;

  @override
  State<CaptureField> createState() => _CaptureFieldState();
}

class _CaptureFieldState extends State<CaptureField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  /// The names the leading `@partial` completes to (none once a space follows
  /// it, or when the text does not start with `@`).
  List<String> get _suggestions {
    final m = RegExp(
      r'^@([A-Za-z0-9._-]*)$',
    ).firstMatch(widget.controller.text);
    if (m == null) return const [];
    final prefix = m.group(1)!.toLowerCase();
    return [
      for (final n in widget.state.captureRecipients)
        if (n.startsWith(prefix) && n != prefix) n,
    ].take(5).toList();
  }

  void _pick(String name) {
    widget.controller.value = TextEditingValue(
      text: '@$name ',
      selection: TextSelection.collapsed(offset: name.length + 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = _suggestions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(
          key: widget.fieldKey,
          controller: widget.controller,
          autofocus: widget.autofocus,
          hint: 'Capture a thought, or @name to ask',
          onSubmit: (_) => widget.onSubmit(),
        ),
        if (names.isNotEmpty)
          MentionSuggestions(
            names: names,
            onPick: _pick,
            keyPrefix: '${widget.prefix}-mention',
          ),
      ],
    );
  }
}

/// The capture box: one line and Add; Enter adds. Cleared once added. A
/// leading `@name ` sends the rest to that recipient instead
/// ([AppState.captureInbox]).
class InboxCapture extends StatefulWidget {
  const InboxCapture({super.key, required this.state, this.prefix = 'inbox'});
  final AppState state;
  final String prefix;

  @override
  State<InboxCapture> createState() => _InboxCaptureState();
}

class _InboxCaptureState extends State<InboxCapture> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final v = _text.text;
    if (v.trim().isEmpty) return;
    // Cleared only once it was written: a failed request keeps its text (the
    // error shows in the app's usual place).
    if (await widget.state.captureInbox(v) && _text.text == v) _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: t.space.sm,
      children: [
        Expanded(
          child: CaptureField(
            state: widget.state,
            controller: _text,
            fieldKey: Key('${widget.prefix}-capture'),
            prefix: widget.prefix,
            onSubmit: _add,
          ),
        ),
        ActionButton(
          'Add',
          key: Key('${widget.prefix}-capture-add'),
          onPress: (_) => _add(),
        ),
      ],
    );
  }
}

/// A dialog with the capture box's one field (the phone's quick capture).
Future<void> showCaptureDialog(BuildContext context, AppState state) {
  final text = TextEditingController();
  Future<void> submit(BuildContext ctx) async {
    final v = text.text;
    if (v.trim().isEmpty) return;
    // The dialog closes only once it was written: a failure keeps the text.
    if (await state.captureInbox(v) && ctx.mounted) Navigator.of(ctx).pop();
  }

  return showAppDialog(
    context,
    title: 'Capture',
    width: tokensOf(context).sizes.dialog,
    content: CaptureField(
      state: state,
      controller: text,
      fieldKey: const Key('capture-title'),
      autofocus: true,
      onSubmit: () => submit(context),
    ),
    actions: [
      ActionButton('Add', key: const Key('capture-add'), onPress: submit),
    ],
  );
}

/// Edits a captured item's title and text, before it is filed as a task or
/// note.
Future<void> showEditCaptureDialog(
  BuildContext context,
  AppState state,
  InboxItem item,
) {
  final title = TextEditingController(text: item.title);
  final body = TextEditingController(text: item.body);
  void submit(BuildContext ctx) {
    if (title.text.trim().isEmpty) return;
    Navigator.of(ctx).pop();
    state.editInboxItem(item.uid, title.text, body.text);
  }

  return showAppDialog(
    context,
    title: 'Edit capture',
    width: tokensOf(context).sizes.dialog,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokensOf(context).space.md,
      children: [
        field(
          key: const Key('capture-edit-title'),
          controller: title,
          autofocus: true,
          hint: 'Title',
          onSubmit: (_) => submit(context),
        ),
        field(
          key: const Key('capture-edit-body'),
          controller: body,
          hint: 'Details',
          minLines: 3,
          maxLines: 8,
        ),
      ],
    ),
    actions: [
      ActionButton(
        'Save',
        key: const Key('capture-edit-save'),
        onPress: submit,
      ),
    ],
  );
}
