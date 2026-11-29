import 'dart:async';

import 'popover_track.dart';

import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/note_drag.dart';
import '../state/event_rules.dart';
import '../state/task_rules.dart';
import 'collapsible_section.dart';
import 'key_nav_ui.dart';
import 'panel_tags_drawer.dart';
import 'parts.dart';
import 'segmented.dart';
import 'side_panel.dart';
import 'task_menu.dart';
import 'task_parts.dart';
import 'motion.dart';
import 'theme.dart';

/// The Tasks side panel section: every task of the Space in collapsible
/// groups (Overdue, Today, Upcoming, No date, Completed), with filters for status, tag and parent folder. A row opens the task
/// like a note (peek or main, per the open setting). [onPick] runs after an
/// open, to close the narrow sheet.
class TasksPanel extends StatefulWidget {
  const TasksPanel({super.key, required this.state, this.onPick, this.now});
  final AppState state;
  final VoidCallback? onPick;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<TasksPanel> createState() => _TasksPanelState();
}

class _TasksPanelState extends State<TasksPanel> {
  AppState get state => widget.state;
  VoidCallback? get onPick => widget.onPick;
  DateTime? get now => widget.now;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final clock = now ?? DateTime.now();
        final keep = {for (final k in state.filteredPersonalTasks) k.uid};
        List<Task> pick(List<Task> l) => [
          for (final k in l)
            if (keep.contains(k.uid)) k,
        ];
        final open = pick(state.personalOpenTasks(clock));
        final today = wallDay(wallNow(clock));
        final overdue = [
          for (final k in open)
            if (isTaskOverdue(k, clock)) k,
        ];
        final due = [
          for (final k in open)
            if (!isTaskOverdue(k, clock) &&
                taskDueDay(k) != null &&
                taskDueDay(k) == today)
              k,
        ];
        final upcoming = [
          for (final k in open)
            if (!isTaskOverdue(k, clock) &&
                taskDueDay(k) != null &&
                taskDueDay(k) != today)
              k,
        ];
        final undated = [
          for (final k in open)
            if (k.due == null || taskDueDay(k) == null) k,
        ];
        final closed = [
          ...pick(state.completedTasks()),
          for (final k in state.filteredPersonalTasks)
            if (k.isCancelled) k,
        ];
        final f = state.taskFilter;
        final groups = <(String, String, List<Task>)>[
          if (f != TaskFilter.completed) ...[
            ('overdue', 'Overdue', overdue),
            ('today', 'Today', due),
            ('upcoming', 'Upcoming', upcoming),
            ('no-date', 'No date', undated),
          ],
          if (f != TaskFilter.open) ('completed', 'Completed', closed),
        ];
        final shown = [for (final g in groups) ...g.$3];
        state.nav.publish('tasks', [
          for (final g in groups)
            for (final k in g.$3)
              NavEntry(
                k.uid,
                uid: k.uid,
                hidden: () => state.taskGroupCollapsed(g.$1),
                open: (mode) async {
                  await state.openNote(k.uid, mode: mode);
                  onPick?.call();
                },
              ),
        ]);
        return SidePanelFrame(
          title: const SidePanelTitle('Tasks'),
          actions: state.tasksEditable
              ? IconAction(
                  compact: true,
                  key: const Key('new-task'),
                  tooltip: 'New task',
                  icon: FLucideIcons.plus,
                  onPress: () {
                    onPick?.call();
                    showNewTaskDialog(context, state, personal: true);
                  },
                )
              : null,
          body: PanelTagsDrawer(
            keyPrefix: 'tasks-tags',
            tags: state.taskTags,
            selected: state.taskTagFilter,
            onSelect: state.setTaskTagFilter,
            expanded: state.taskTagsExpanded,
            onExpandedChange: state.setTaskTagsOpen,
            body: Column(
              key: const Key('tasks-view'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    t.space.lg,
                    t.space.md,
                    t.space.lg,
                    t.space.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: t.space.md,
                    children: [_Filters(state: state)],
                  ),
                ),
                Expanded(
                  child: InsertScope(
                    enabled: !state.loading,
                    ids: [
                      for (final g in groups)
                        for (final k in g.$3) k.uid,
                    ],
                    child: ListView(
                      scrollCacheExtent: navCacheExtent,
                      padding: EdgeInsets.fromLTRB(
                        t.space.lg,
                        0,
                        t.space.lg,
                        t.space.huge,
                      ),
                      children: [
                        if (state.tasks.isEmpty)
                          _Note('No tasks yet', key: const Key('tasks-empty'))
                        else if (shown.isEmpty)
                          _Note(
                            'No tasks match',
                            key: const Key('tasks-no-match'),
                          ),
                        for (final g in groups)
                          HoldGroup(
                            key: ValueKey('tasks-group-${g.$1}'),
                            empty: g.$3.isEmpty,
                            canHold: !state.taskGroupCollapsed(g.$1),
                            builder: (onIdle) => Padding(
                              padding: EdgeInsets.only(top: t.space.md),
                              child: CollapsibleSection(
                                id: 'tasks-${g.$1}',
                                title: g.$2,
                                upper: false,
                                count: g.$3.length,
                                collapsed: state.taskGroupCollapsed(g.$1),
                                onChanged: (c) =>
                                    state.setTaskGroupCollapsed(g.$1, c),
                                headerPadding: EdgeInsets.all(t.space.xs),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    ...motionRowList(
                                      onIdle: onIdle,
                                      [
                                        for (final k in g.$3)
                                          MotionRow(
                                            k.uid,
                                            ValueKey('ins-tasks-${k.uid}'),
                                            NavRow(
                                              key: ValueKey(
                                                'nav-tasks-${k.uid}',
                                              ),
                                              nav: state.nav,
                                              list: 'tasks',
                                              id: k.uid,
                                              child: TaskRow(
                                                key: Key('task-row-${k.uid}'),
                                                state: state,
                                                task: k,
                                                now: clock,
                                                showTags: true,
                                                source: NoteDragSource.list,
                                                onOpen: onPick,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A task group that stays mounted while its last row fades out, then goes:
/// [builder] gets the callback its [MotionRows] calls once nothing is left.
/// Collapsed groups (nothing mounted to animate) and motion off drop at once.
class HoldGroup extends StatefulWidget {
  const HoldGroup({
    super.key,
    required this.empty,
    required this.builder,
    this.canHold = true,
  });
  final bool empty, canHold;
  final Widget Function(VoidCallback onIdle) builder;

  @override
  State<HoldGroup> createState() => _HoldGroupState();
}

class _HoldGroupState extends State<HoldGroup> {
  bool _hold = false;
  Timer? _safety;

  @override
  void didUpdateWidget(HoldGroup old) {
    super.didUpdateWidget(old);
    if (!widget.empty) {
      _idle();
    } else if (!old.empty && widget.canHold && !motionOff(context)) {
      _hold = true;
      // Safety net: never stay longer than the leave takes plus a little.
      _safety?.cancel();
      _safety = Timer(tokensOf(context).motion.medium * 2, _idle);
    }
  }

  void _idle() {
    _safety?.cancel();
    _safety = null;
    if (!_hold) return;
    _hold = false;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _safety?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.empty && !_hold ? const SizedBox.shrink() : widget.builder(_idle);
}

class _Note extends StatelessWidget {
  const _Note(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Padding(
      padding: EdgeInsets.all(t.space.md),
      child: Text(text, style: t.type.captionStyle.copyWith(color: t.muted)),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // Folders (any depth) the scope filter can pick, indented like the tree.
    final folders = <(String, String, int)>[];
    void walk(List<NoteNode> nodes, int depth) {
      for (final n in nodes) {
        if (AppState.isFolder(n.note)) {
          folders.add((n.note.uid, n.note.summary, depth));
        }
        walk(n.children, depth + 1);
      }
    }

    walk(state.tree.roots, 0);
    final folder = state.scopeUid;
    final narrow = narrowLayout(context);
    // One shared segmented control everywhere; phones span the full width.
    final row = Segmented<TaskFilter>(
      fullWidth: narrow,
      value: state.taskFilter,
      onChanged: state.setTaskFilter,
      segments: [
        for (final (l, v) in [
          ('Open', TaskFilter.open),
          ('All', TaskFilter.all),
          ('Completed', TaskFilter.completed),
        ])
          Segment(v, l, 'tasks-filter-${v.name}'),
      ],
    );
    return Wrap(
      spacing: t.space.md,
      runSpacing: t.space.md,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        narrow ? SizedBox(width: double.infinity, child: row) : row,
        if (folders.isNotEmpty)
          SizedBox(
            // Phones: the folder selector spans the content width.
            width: narrow ? double.infinity : t.sizes.statusField,
            child: TrackPopover(
              builder: (_, pc) => FSelect<String>.rich(
                popoverControl: pc,
                key: const Key('tasks-folder-filter'),
                format: (v) => v.isEmpty
                    ? 'Everywhere'
                    : folders.where((e) => e.$1 == v).firstOrNull?.$2 ?? v,
                control: FSelectControl.lifted(
                  value: folder != null && folders.any((e) => e.$1 == folder)
                      ? folder
                      : '',
                  onChange: (v) =>
                      state.openFolder(v == null || v.isEmpty ? null : v),
                ),
                children: [
                  FSelectItem<String>(
                    title: const Text('Everywhere'),
                    value: '',
                  ),
                  for (final e in folders)
                    FSelectItem<String>(
                      title: Text(e.$2, overflow: TextOverflow.ellipsis),
                      prefix: SizedBox(width: e.$3 * t.sizes.folderIndent),
                      value: e.$1,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
