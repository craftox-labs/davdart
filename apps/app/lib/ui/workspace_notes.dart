import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/note_list_rules.dart';
import '../theme/tokens.dart';
import 'collapsible_section.dart';
import 'empty_state.dart';
import 'hairline.dart';
import 'list_page_parts.dart';
import 'menu_button.dart';
import 'new_note_dialog.dart';
import 'note_list_row.dart';
import 'page_layout.dart';
import 'parts.dart' show field;
import 'table_head.dart';
import 'theme.dart';
import 'work_item_row.dart' show WorkItemProject;

/// The workspace Notes page: every note across all projects (and the loose
/// ones) as one list, grouped by project by default, with search and Filter
/// and Group menus. Built like [WorkspaceTasksPage]; filter, group and the
/// collapsed groups live in the page (a workspace switch starts them over).
class WorkspaceNotesPage extends StatefulWidget {
  const WorkspaceNotesPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<WorkspaceNotesPage> createState() => _WorkspaceNotesPageState();
}

class _WorkspaceNotesPageState extends State<WorkspaceNotesPage> {
  final _search = TextEditingController();
  var _filter = const NoteListFilter();
  var _by = NoteGroupBy.project;
  final _folds = GroupFolds();

  AppState get state => widget.state;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  String _groupKey(NoteGroup g) => '${_by.name}-${g.id}';

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = widget.now ?? DateTime.now();
    final ix = state.projectIndex;
    final projects = [
      for (final p in ix.projects())
        (uid: p.uid, name: p.summary.isEmpty ? 'Untitled' : p.summary),
    ];
    final entries = noteListEntries(
      notes: state.notes,
      isFolder: AppState.isFolder,
      projectOf: (uid) => ix.projectOf(uid)?.uid,
    );
    final groups = groupNoteEntries(
      entries,
      by: _by,
      filter: _filter,
      projects: projects,
      folderName: (uid) {
        final n = state.tree.find(uid)?.note.summary ?? '';
        return n.isEmpty ? 'Untitled' : n;
      },
    );
    final n = projects.length;

    // The keyboard rows, in the order they show; a collapsed group's are out.
    state.nav.homeStacked = false;
    state.nav.homeColumns = const [];
    state.nav.publish(KeyNav.homeList, [
      for (final g in groups)
        for (final e in g.entries)
          NavEntry(
            NoteListRow.navIdOf(e.uid),
            uid: e.uid,
            open: (mode) async {
              await state.openNote(e.uid, mode: mode);
            },
            hidden: () => _folds.isCollapsed(_groupKey(g)),
          ),
    ]);

    final canAdd = state.supportsNotes && state.editable;
    return PageScroll(
      key: const Key('ws-page-notes'),
      fab: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.cardGap,
        children: [
          Row(
            spacing: t.space.inlineGap,
            children: [
              Expanded(
                child: Text(
                  'Every note across $n ${n == 1 ? 'project' : 'projects'}',
                  key: const Key('ws-subtitle'),
                  style: t.type.captionStyle.copyWith(color: t.muted),
                ),
              ),
              if (canAdd)
                touchBox(
                  context,
                  FButton(
                    key: const Key('ws-new-note'),
                    mainAxisSize: MainAxisSize.min,
                    prefix: const Icon(FLucideIcons.plus),
                    onPress: () => showNewNoteDialog(
                      context,
                      state,
                      personal: createsPersonal(state),
                    ),
                    child: const Text('New note'),
                  ),
                ),
            ],
          ),
          // No card: the list sits on the page. The cells stack when the
          // page's content is narrower than [Tokens.tableBreakpoint].
          LayoutBuilder(
            builder: (context, c) => _list(
              context,
              projects: projects,
              groups: groups,
              total: entries.length,
              wide: c.maxWidth >= Tokens.tableBreakpoint,
              now: clock,
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(
    BuildContext context, {
    required List<({String uid, String name})> projects,
    required List<NoteGroup> groups,
    required int total,
    required bool wide,
    required DateTime now,
  }) {
    final t = tokensOf(context);
    final nameOf = {for (final p in projects) p.uid: p.name};
    WorkItemProject? projectOf(NoteListEntry e) {
      final uid = e.projectUid;
      if (uid == null) return null;
      return (name: nameOf[uid] ?? 'Untitled', look: state.projectLookOf(uid));
    }

    Widget rows(NoteGroup g) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, e) in g.entries.indexed) ...[
          if (i > 0) const HairlineRule(),
          NoteListRow(
            key: ValueKey('wn-${e.uid}'),
            state: state,
            entry: e,
            wide: wide,
            now: now,
            project: projectOf(e),
            navList: KeyNav.homeList,
          ),
        ],
      ],
    );

    final anyOpen = groups.any((g) => !_folds.isCollapsed(_groupKey(g)));
    final Widget? foldAll = _by == NoteGroupBy.none || groups.isEmpty
        ? null
        : KeyedSubtree(
            key: const Key('wn-fold-all'),
            child: FoldAllButton(
              anyOpen: anyOpen,
              onPress: () => setState(() => _folds.setAll(collapse: anyOpen)),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        _toolbar(context, projects, wide, wide ? null : foldAll),
        // The cells stack when narrow: the header goes with the columns.
        if (wide && groups.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: t.space.inlineGapTight),
            child: TableHeadRow(
              key: const Key('wn-head'),
              cells: [
                TableHeadCell(
                  'Note',
                  inset: t.sizes.listLead,
                  leading: foldAll == null
                      ? null
                      : FoldAllHeadSlot(child: foldAll),
                ),
                TableHeadCell('Project', width: t.sizes.listColProject),
                TableHeadCell('Updated', width: t.sizes.listColDue),
                TableHeadCell('', width: t.sizes.listColMore),
              ],
            ),
          ),
        if (total == 0)
          const EmptyState('No notes yet', key: Key('wn-empty'))
        else if (groups.isEmpty)
          const EmptyState('No matches', key: Key('wn-no-match'))
        else if (_by == NoteGroupBy.none)
          rows(groups.single)
        else
          for (final g in groups)
            CollapsibleSection(
              key: Key('wn-group-${_groupKey(g)}'),
              id: 'wn-group-${_groupKey(g)}',
              title: g.label,
              upper: false,
              count: g.entries.length,
              headerPadding: EdgeInsets.symmetric(
                horizontal: t.space.inlineGapTight,
              ),
              collapsed: _folds.isCollapsed(_groupKey(g)),
              onChanged: (c) => setState(() => _folds.set(_groupKey(g), c)),
              child: rows(g),
            ),
      ],
    );
  }

  Widget _toolbar(
    BuildContext context,
    List<({String uid, String name})> projects,
    bool wide,
    Widget? foldAll,
  ) {
    final search = field(
      key: const Key('wn-search'),
      controller: _search,
      hint: 'Search notes',
      prefixIcon: FLucideIcons.search,
      onChange: (v) => setState(() => _filter = _filter.copyWith(query: v)),
    );
    final filter = ToolbarMenuButton(
      keyName: 'wn-filter',
      icon: FLucideIcons.listFilter,
      label: 'Filter',
      badge: _filter.active,
      sections: [
        MenuSection('Project', [
          for (final (uid, name) in [
            for (final p in projects) (p.uid, p.name),
            (NoteListFilter.noProject, 'No project'),
          ])
            MenuChoice(
              'project-${uid.isEmpty ? 'none' : uid}',
              name,
              checked: _filter.projects.contains(uid),
              onPress: () => setState(
                () => _filter = _filter.copyWith(
                  projects: flipped(_filter.projects, uid),
                ),
              ),
            ),
        ]),
        if (_filter.active > 0)
          MenuSection('Reset', [
            MenuChoice(
              'clear',
              'Clear filters',
              checked: false,
              onPress: () => setState(
                () => _filter = NoteListFilter(query: _filter.query),
              ),
            ),
          ]),
      ],
    );
    final group = ToolbarMenuButton(
      keyName: 'wn-group',
      icon: FLucideIcons.layers,
      label: 'Group: ${_by.label}',
      closeOnPick: true,
      sections: [
        MenuSection('Group by', [
          for (final b in NoteGroupBy.values)
            MenuChoice(
              'by-${b.name}',
              b.label,
              checked: _by == b,
              onPress: () => setState(() => _by = b),
            ),
        ]),
      ],
    );
    return ListToolbar(
      search: search,
      buttons: [filter, group, ?foldAll],
      wide: wide,
    );
  }
}
