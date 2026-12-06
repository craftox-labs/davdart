import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/key_nav.dart';
import 'count_badge.dart';
import 'empty_state.dart';
import 'key_nav_ui.dart';
import 'overflow_tip.dart';
import 'property/option_picker.dart';
import 'property/property_defs.dart';
import 'property/property_picker.dart';
import 'parts.dart';
import 'segmented.dart';
import 'side_panel.dart';
import 'task_menu.dart';
import 'motion.dart';
import 'theme.dart';

/// The Inbox panel's filter: every open item, only the ones captured here, or
/// only those other people or agents addressed to you.
enum InboxFilter { all, captured, forMe }

/// Whether [item] shows under [filter].
bool inboxMatches(InboxItem item, InboxFilter filter) => switch (filter) {
  InboxFilter.all => true,
  InboxFilter.captured => item.reason == InboxReason.captured,
  InboxFilter.forMe => item.reason != InboxReason.captured,
};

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
/// the task is made.
void fileInboxAsTaskDialog(
  BuildContext context,
  AppState state,
  InboxItem item,
) => showNewTaskDialog(
  context,
  state,
  personal: true,
  initialTitle: item.title,
  onCreated: (_) => state.closeInboxItem(item.uid),
);

/// One open inbox item: reason icon, title, source mark and relative time,
/// and a Close action. With [actions] (the panel) a second line carries Open
/// and, for a captured item, File as task, File as note and Archive.
/// [prefix] namespaces the keys, so Home and the panel can show it together.
class InboxEntry extends StatelessWidget {
  const InboxEntry({
    super.key,
    required this.state,
    required this.item,
    required this.now,
    this.prefix = 'inbox',
    this.actions = false,
    this.onOpen,
  });
  final AppState state;
  final InboxItem item;
  final DateTime now;
  final String prefix;
  final bool actions;

  /// Runs after the target is opened (closes the narrow sheet).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final uid = item.uid;
    final hasTarget =
        item.targetUid != null && state.findItem(item.targetUid!) != null;
    Future<void> open() async {
      // Ctrl or Cmd held opens the target the opposite way, like every other
      // list row (see [AppState.modifierOpenMode]).
      if (await state.openInboxTarget(item, mode: state.modifierOpenMode)) {
        onOpen?.call();
      }
    }

    final captured = item.reason == InboxReason.captured;
    // A captured item has no target: a press edits it instead.
    final canEdit = captured && state.inboxEditable;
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
                      ago.isEmpty
                          ? inboxSourceLabel(item)
                          : '${inboxSourceLabel(item)} · $ago',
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
        if (state.inboxEditable)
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
    final tap = FTappable(
      key: Key('$prefix-item-$uid'),
      behavior: HitTestBehavior.opaque,
      onPress: hasTarget
          ? open
          : canEdit
          ? () => showEditCaptureDialog(context, state, item)
          : null,
      child: body,
    );
    if (!actions || !state.inboxEditable) return tap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tap,
        Padding(
          padding: EdgeInsets.only(left: t.space.xs),
          child: Wrap(
            spacing: t.space.xs,
            children: [
              if (hasTarget)
                IconAction(
                  key: Key('$prefix-open-$uid'),
                  compact: !narrowLayout(context),
                  tooltip: 'Open',
                  icon: FLucideIcons.externalLink,
                  onPress: open,
                ),
              if (captured) ...[
                EditAction(
                  key: Key('$prefix-edit-$uid'),
                  compact: !narrowLayout(context),
                  onPress: () => showEditCaptureDialog(context, state, item),
                ),
                if (state.tasksEditable)
                  IconAction(
                    key: Key('$prefix-task-$uid'),
                    compact: !narrowLayout(context),
                    tooltip: 'File as task',
                    icon: FLucideIcons.listPlus,
                    onPress: () => fileInboxAsTaskDialog(context, state, item),
                  ),
                IconAction(
                  key: Key('$prefix-note-$uid'),
                  compact: !narrowLayout(context),
                  tooltip: 'File as note',
                  icon: FLucideIcons.filePlus,
                  onPress: () => state.fileInboxAsNote(uid),
                ),
                IconAction(
                  key: Key('$prefix-archive-$uid'),
                  compact: !narrowLayout(context),
                  tooltip: 'Archive',
                  icon: FLucideIcons.archive,
                  onPress: () => state.archiveInboxItem(uid),
                ),
              ],
            ],
          ),
        ),
        if (state.projectsByRecent.isNotEmpty) InboxProjectRow(state, item),
      ],
    );
  }
}

/// The Project property row of an inbox item: the shared row and option
/// picker, with "No project" to take it out of its project.
class InboxProjectRow extends StatelessWidget {
  const InboxProjectRow(this.state, this.item, {super.key});
  final AppState state;
  final InboxItem item;

  @override
  Widget build(BuildContext context) {
    final current = state.inboxProjectOf(item);
    return PropertyPicker<String>(
      id: Props.project.id,
      uid: item.uid,
      state: state,
      icon: Props.project.icon,
      label: Props.project.label,
      text: current?.summary,
      placeholder: Props.noProject,
      picker: (context, control, apply) => OptionPicker<String>(
        id: Props.project.id,
        value: current?.uid,
        clearable: true,
        clearLabel: Props.noProject,
        onPick: (v) {
          control.hide();
          apply(v);
        },
        options: [
          for (final p in state.projectsByRecent)
            PickerOption(p.uid, p.summary, icon: FLucideIcons.folderKanban),
        ],
      ),
      onPick: (v) => state.setInboxProject(item.uid, v),
    );
  }
}

/// The capture box: one line and Add; Enter adds. Cleared once added.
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

  void _add() {
    final v = _text.text;
    if (v.trim().isEmpty) return;
    _text.clear();
    widget.state.captureInbox(v);
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: t.space.sm,
      children: [
        Expanded(
          child: field(
            key: Key('${widget.prefix}-capture'),
            controller: _text,
            hint: 'Capture a thought',
            onSubmit: (_) => _add(),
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

/// A dialog with the capture box's one field (the panel's + and the phone's
/// quick capture).
Future<void> showCaptureDialog(BuildContext context, AppState state) {
  final text = TextEditingController();
  void submit(BuildContext ctx) {
    final v = text.text;
    if (v.trim().isEmpty) return;
    Navigator.of(ctx).pop();
    state.captureInbox(v);
  }

  return showAppDialog(
    context,
    title: 'Capture',
    width: tokensOf(context).sizes.dialog,
    content: field(
      key: const Key('capture-title'),
      controller: text,
      autofocus: true,
      hint: 'Capture a thought',
      onSubmit: (_) => submit(context),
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

/// The Inbox's filter and its open items: the All | Captured | For me
/// segmented picker and the list. The side panel ([InboxPanel]) and the Inbox
/// page ([WorkspaceInboxPage]) are both this body; [capture] adds the capture
/// box above the filter, [prefix] namespaces the row keys and [navList] names
/// the keyboard list. A row opens its target; Close takes it out of the list;
/// a captured item can also be filed as a task or note, or archived.
/// [onOpen] runs after an open, to close the narrow sheet.
class InboxBody extends StatefulWidget {
  const InboxBody({
    super.key,
    required this.state,
    this.now,
    this.onOpen,
    this.capture = false,
    this.prefix = 'inbox',
    this.navList = 'inbox',
  });
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;
  final VoidCallback? onOpen;

  /// Show the capture box above the filter (the page's way in; the panel has
  /// its + in the frame's actions).
  final bool capture;
  final String prefix;
  final String navList;

  @override
  State<InboxBody> createState() => _InboxBodyState();
}

class _InboxBodyState extends State<InboxBody> {
  var _filter = InboxFilter.all;
  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final narrow = narrowLayout(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final clock = widget.now ?? DateTime.now();
        final all = state.inboxOpen;
        final shown = [
          for (final i in all)
            if (inboxMatches(i, _filter)) i,
        ];
        state.nav.publish(widget.navList, [
          for (final i in shown)
            NavEntry(
              i.uid,
              open: (mode) async {
                if (await state.openInboxTarget(i, mode: mode)) {
                  widget.onOpen?.call();
                }
              },
            ),
        ]);
        final seg = Segmented<InboxFilter>(
          fullWidth: narrow,
          value: _filter,
          onChanged: (v) => setState(() => _filter = v),
          segments: [
            for (final (l, v) in [
              ('All', InboxFilter.all),
              ('Captured', InboxFilter.captured),
              ('For me', InboxFilter.forMe),
            ])
              Segment(v, l, '${widget.prefix}-filter-${v.name}'),
          ],
        );
        return Column(
          key: Key('${widget.prefix}-view'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                t.space.pagePaddingH,
                t.space.pagePaddingTop,
                t.space.pagePaddingH,
                t.space.rowGap,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: t.space.rowGap,
                children: [
                  if (widget.capture && state.inboxEditable)
                    InboxCapture(state: state, prefix: widget.prefix),
                  narrow
                      ? seg
                      : Align(alignment: Alignment.centerLeft, child: seg),
                ],
              ),
            ),
            Expanded(
              child: InsertScope(
                enabled: !state.loading,
                ids: [for (final i in shown) i.uid],
                child: ListView(
                  scrollCacheExtent: navCacheExtent,
                  padding: EdgeInsets.fromLTRB(
                    t.space.pagePaddingH,
                    0,
                    t.space.pagePaddingH,
                    t.space.pagePaddingBottom,
                  ),
                  children: [
                    if (all.isEmpty)
                      EmptyState(
                        'Nothing in your Inbox',
                        key: Key('${widget.prefix}-empty'),
                      )
                    else if (shown.isEmpty)
                      EmptyState(
                        'Nothing here',
                        key: Key('${widget.prefix}-no-match'),
                      ),
                    ...motionRowList([
                      for (final i in shown)
                        MotionRow(
                          i.uid,
                          ValueKey('ins-${widget.prefix}-${i.uid}'),
                          NavRow(
                            key: ValueKey('nav-${widget.prefix}-${i.uid}'),
                            nav: state.nav,
                            list: widget.navList,
                            id: i.uid,
                            child: InboxEntry(
                              state: state,
                              item: i,
                              now: clock,
                              prefix: widget.prefix,
                              actions: true,
                              onOpen: widget.onOpen,
                            ),
                          ),
                        ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The Inbox side panel: the shared [InboxBody] under its frame, with the
/// count beside the title and a capture dialog behind the +.
class InboxPanel extends StatefulWidget {
  const InboxPanel({super.key, required this.state, this.onPick, this.now});
  final AppState state;
  final VoidCallback? onPick;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<InboxPanel> createState() => _InboxPanelState();
}

class _InboxPanelState extends State<InboxPanel> {
  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final all = state.inboxOpen;
        return SidePanelFrame(
          title: Row(
            children: [
              const SidePanelTitle('Inbox'),
              SizedBox(width: t.space.sm),
              if (all.isNotEmpty)
                CountBadge(
                  all.length,
                  key: const Key('inbox-count'),
                  tone: BadgeTone.accent,
                ),
            ],
          ),
          actions: state.inboxEditable
              ? IconAction(
                  compact: true,
                  key: const Key('inbox-new'),
                  tooltip: 'Capture',
                  icon: FLucideIcons.plus,
                  onPress: () {
                    widget.onPick?.call();
                    showCaptureDialog(context, state);
                  },
                )
              : null,
          body: InboxBody(state: state, now: widget.now, onOpen: widget.onPick),
        );
      },
    );
  }
}

/// The Inbox page: the user space's Inbox in the main area (the rail's Inbox),
/// the shared [InboxBody] with the capture box. The Inbox round polishes it.
class WorkspaceInboxPage extends StatelessWidget {
  const WorkspaceInboxPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) => InboxBody(
    key: const Key('ws-page-inbox'),
    state: state,
    now: now,
    capture: true,
    prefix: 'inbox-page',
    navList: KeyNav.homeList,
  );
}
