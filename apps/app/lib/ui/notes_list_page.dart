import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';

import 'package:davdart/davdart.dart' show Note, NoteNode;

import '../state/note_list_rules.dart';
import '../state/tag_rules.dart';
import '../theme/tokens.dart';
import 'collapsible_section.dart';
import 'empty_state.dart';
import 'hairline.dart';
import 'list_page_parts.dart';
import 'menu_button.dart';
import 'new_folder_dialog.dart';
import 'new_note_dialog.dart';
import 'drag_drop.dart' show MoveDropTarget;
import 'notes_tree.dart' show notesTreeRows;
import 'note_list_row.dart';
import 'page_layout.dart';
import 'parts.dart' show field, IconAction;
import 'table_head.dart';
import 'theme.dart';
import 'work_item_row.dart' show WorkItemProject;

/// Where a [NotesListPage] reads its notes from: the whole workspace, or the
/// subtree of [folderUid] (a project or a folder in one).
class NotesScope {
  const NotesScope.workspace() : folderUid = null;
  const NotesScope.folder(this.folderUid);
  final String? folderUid;
  bool get workspace => folderUid == null;
}

/// The one main-area notes list: the workspace Notes page, a project's Notes
/// view and Home's Notes view are all this component, differing only in
/// [scope]. Notes are rows (project, updated, the row menu) grouped by
/// Project (workspace only), Folder or None, or shown as the folder Tree
/// (tree rows: indented, collapsible folders, drag to move, the folder menu
/// with New note/folder inside); search and Filter narrow every mode. Built
/// like [WorkspaceTasksPage]; filter, group and the collapsed groups live in
/// the page (a workspace switch starts them over).
class NotesListPage extends StatefulWidget {
  const NotesListPage({
    super.key,
    required this.state,
    this.scope = const NotesScope.workspace(),
    this.now,
  });
  final AppState state;
  final NotesScope scope;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<NotesListPage> createState() => _NotesListPageState();
}

class _NotesListPageState extends State<NotesListPage> {
  final _search = TextEditingController();
  var _filter = const NoteListFilter();
  // The workspace page groups by project; the user's own Space has none, so
  // it starts on folders instead (and offers no Project choice).
  late var _by =
      widget.scope.workspace && widget.state.projectIndex.projects().isNotEmpty
      ? NoteGroupBy.project
      : NoteGroupBy.folder;

  /// The folder the Tree is on (the last one pressed): a new note or folder
  /// from the toolbar goes inside it.
  String? _cursor;
  final _folds = GroupFolds();

  AppState get state => widget.state;
  NotesScope get scope => widget.scope;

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

  /// The Tree's folder, while it still exists as a folder (a stale uid from a
  /// deleted or moved node is dropped).
  String? get _cursorUid {
    final uid = _cursor;
    if (uid == null) return null;
    final n = state.tree.find(uid)?.note;
    return n != null && AppState.isFolder(n) ? uid : null;
  }

  /// Where a new note or folder goes: the Tree's current folder, else the
  /// scope's folder, else the app's own default (null).
  Note? _target() {
    final uid = _cursorUid ?? scope.folderUid;
    final n = uid == null ? null : state.tree.find(uid)?.note;
    return n != null && AppState.isFolder(n) ? n : null;
  }

  String _groupKey(NoteGroup g) => '${_by.name}-${g.id}';

  Widget _build(BuildContext context) {
    final clock = widget.now ?? DateTime.now();
    final ix = state.projectIndex;
    final projects = [
      for (final p in ix.projects())
        (uid: p.uid, name: p.summary.isEmpty ? 'Untitled' : p.summary),
    ];
    final entries = noteListEntries(
      notes: scope.workspace
          ? state.notes
          : state.tree.descendants(scope.folderUid!),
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
    // The keyboard rows, in the order they show; a collapsed group's are out.
    // The Tree publishes its own (see [_tree]).
    state.nav.homeStacked = false;
    state.nav.homeColumns = const [];
    if (_by != NoteGroupBy.tree) {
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
    } else if (entries.isEmpty) {
      // Nothing to show: do not leave the last tree's rows answering keys.
      state.nav.publish(KeyNav.homeList, const []);
    }

    final canAdd = state.supportsNotes && state.editable;
    return PageScroll(
      key: const Key('notes-list'),
      fab: true,
      child: LayoutBuilder(
        builder: (context, c) => _list(
          context,
          projects: projects,
          groups: groups,
          entries: entries,
          total: entries.length,
          wide: c.maxWidth >= Tokens.tableBreakpoint,
          now: clock,
          canAdd: canAdd,
        ),
      ),
    );
  }

  Widget _list(
    BuildContext context, {
    required List<({String uid, String name})> projects,
    required List<NoteGroup> groups,
    required List<NoteListEntry> entries,
    required int total,
    required bool wide,
    required DateTime now,
    required bool canAdd,
  }) {
    final t = tokensOf(context);
    // The tags the scope's own notes carry: the only ones a filter can keep.
    final tags = tagChoices([for (final e in entries) e.tags]);
    final nameOf = {for (final p in projects) p.uid: p.name};
    // No projects (the user's own Space): no Project column or chip.
    final showProject = projects.isNotEmpty;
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
            showProject: showProject,
            navList: KeyNav.homeList,
          ),
        ],
      ],
    );

    final anyOpen = groups.any((g) => !_folds.isCollapsed(_groupKey(g)));
    final Widget? foldAll = _by == NoteGroupBy.tree || groups.isEmpty
        ? null
        : KeyedSubtree(
            key: const Key('wn-fold-all'),
            child: FoldAllButton(
              anyOpen: anyOpen,
              onPress: () => setState(() => _folds.setAll(collapse: anyOpen)),
            ),
          );

    /// The plus at a group header: a note in that folder, or in the project
    /// root (an empty id is the "No folder"/"No project" group: the scope's
    /// own folder, or the top level).
    Widget? groupAdd(NoteGroup g) {
      if (!canAdd || _by == NoteGroupBy.tree) return null;
      final parent = g.id.isEmpty
          ? _target()
          : switch (state.tree.find(g.id)?.note) {
              final n? when AppState.isFolder(n) => n,
              _ => null,
            };
      return IconAction(
        key: Key('wn-group-add-${g.id}'),
        compact: true,
        tooltip: 'New note in ${g.label}',
        icon: FLucideIcons.plus,
        onPress: () => showNewNoteDialog(
          context,
          state,
          under: parent,
          scopeFallback: false,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        _toolbar(context, projects, tags, wide, wide ? null : foldAll, canAdd),
        // The cells stack when narrow: the header goes with the columns.
        if (wide && groups.isNotEmpty && _by != NoteGroupBy.tree)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: t.space.inlineGapTight),
            child: TableHeadRow(
              key: const Key('wn-head'),
              cells: [
                TableHeadCell(
                  'Note',
                  inset: ListLead.widthOf(context),
                  leading: foldAll == null
                      ? null
                      : FoldAllHeadSlot(child: foldAll),
                ),
                if (showProject)
                  TableHeadCell('Project', width: t.sizes.listColProject),
                TableHeadCell('Updated', width: t.sizes.listColDue),
                TableHeadCell('', width: listMoreWidth(context)),
              ],
            ),
          ),
        if (total == 0)
          const EmptyState('No notes yet', key: Key('wn-empty'))
        else if (_by == NoteGroupBy.tree)
          _tree(context, entries)
        else if (groups.isEmpty)
          _emptyRows()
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
              listLead: true,
              collapsed: _folds.isCollapsed(_groupKey(g)),
              onChanged: (c) => setState(() => _folds.set(_groupKey(g), c)),
              trailing: groupAdd(g),
              child: rows(g),
            ),
      ],
    );
  }

  /// Nothing lists while the scope does have notes: a search or a menu Filter
  /// that keeps none is [noMatchesText]; with neither on, the reason is the
  /// list's own default, the notes with a status (the Board's cards) hidden.
  Widget _emptyRows() =>
      _filter.query.trim().isNotEmpty ||
          _filter.projects.isNotEmpty ||
          _filter.tags.isNotEmpty
      ? const EmptyState(noMatchesText, key: Key('wn-no-match'))
      : const EmptyState(
          'No notes. Board items (notes with a status) are hidden: '
          'Include board items in the Filter shows them.',
          key: Key('wn-board-items-hidden'),
        );

  /// The folder Tree: the shared tree rows over this scope's folders and
  /// notes, cut down to what the search and Filter keep. A folder press opens
  /// or closes it and makes it the place new items go; notes open as in the
  /// lists. The top level takes drops (a move to the scope's folder).
  Widget _tree(BuildContext context, List<NoteListEntry> entries) {
    final all = scope.workspace
        ? state.spaceTreeRoots
        : state.tree.find(scope.folderUid!)?.children ?? const <NoteNode>[];
    final byUid = {for (final e in entries) e.uid: e};
    // A search or a menu Filter cuts the tree down to what it keeps. Hiding
    // board items is the list's default view, not a narrowing: it must not
    // prune, or a folder with nothing in it (a new one, say) or one holding
    // only board items would vanish and could not take a note.
    final cut = _filter.query.trim().isNotEmpty || _filter.active > 0;
    final searching = _filter.query.trim().isNotEmpty;
    bool keep(Note n) => AppState.isFolder(n)
        // A folder shows for its own title, not only for what is under it.
        ? searching && _filter.textMatches(n.summary)
        : byUid[n.uid] != null && _filter.matches(byUid[n.uid]!);
    final roots = pruneNoteTree(
      all,
      keep,
      AppState.isFolder,
      // The board-item cut alone must not prune it: an empty folder is still
      // a place to put a note.
      keepEmptyFolders: !cut,
    );
    final rows = <NavEntry>[];
    final body = notesTreeRows(
      context,
      state,
      roots: roots,
      mode: 'page-${scope.folderUid ?? 'workspace'}',
      rows: rows,
      onPick: () {},
      scopeOn: _cursorUid,
      navList: KeyNav.homeList,
      onFolder: (uid) {
        setState(() => _cursor = uid);
        state.toggle(uid);
      },
    );
    state.nav.publish(KeyNav.homeList, rows);
    if (roots.isEmpty) return _emptyRows();
    final tree = Column(
      key: const Key('wn-tree'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: body,
    );
    // Only a folder scope has a root to drop on: on the workspace page a drop
    // off every row would pull a project's note out to the Space root. There
    // the row menu's "Move to…" stays the way to move it.
    return scope.folderUid == null
        ? tree
        : MoveDropTarget(
            key: const Key('wn-drop-root'),
            state: state,
            folderUid: scope.folderUid,
            rounded: false,
            child: tree,
          );
  }

  Widget _toolbar(
    BuildContext context,
    List<({String uid, String name})> projects,
    List<String> tags,
    bool wide,
    Widget? foldAll,
    bool canAdd,
  ) {
    final search = ViewSearch(
      key: const Key('wn-search'),
      nav: state.nav,
      field: (focus) => field(
        controller: _search,
        focusNode: focus,
        hint: 'Search notes',
        prefixIcon: FLucideIcons.search,
        onChange: (v) => setState(() => _filter = _filter.copyWith(query: v)),
      ),
    );
    final filter = ToolbarMenuButton(
      keyName: 'wn-filter',
      icon: FLucideIcons.listFilter,
      label: 'Filter',
      badge: _filter.active,
      sections: [
        MenuSection('Show', [
          MenuChoice(
            'board-items',
            'Include board items',
            checked: _filter.includeBoardItems,
            onPress: () => setState(
              () => _filter = _filter.copyWith(
                includeBoardItems: !_filter.includeBoardItems,
              ),
            ),
          ),
        ]),
        if (scope.workspace && projects.isNotEmpty)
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
        ?tagsSection(
          tags: tags,
          selected: _filter.tags,
          onChanged: (s) => setState(() => _filter = _filter.copyWith(tags: s)),
        ),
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
      stableLabels: [
        for (final b in NoteGroupBy.values)
          if ((scope.workspace && projects.isNotEmpty) ||
              b != NoteGroupBy.project)
            'Group: ${b.label}',
      ],
      sections: [
        MenuSection('Group by', [
          for (final b in NoteGroupBy.values)
            if ((scope.workspace && projects.isNotEmpty) ||
                b != NoteGroupBy.project)
              MenuChoice(
                'by-${b.name}',
                b.label,
                checked: _by == b,
                onPress: () => setState(() {
                  // The Tree's folder does not outlive the grouping.
                  if (b != _by) _cursor = null;
                  _by = b;
                }),
              ),
        ]),
      ],
    );
    final add = !canAdd
        ? null
        : IconAction(
            key: const Key('ws-new-note'),
            outlined: true,
            tooltip: 'New note',
            icon: FLucideIcons.plus,
            onPress: () => showNewNoteDialog(
              context,
              state,
              under: _target(),
              scopeFallback: false,
              personal: _target() == null && createsPersonal(state),
            ),
          );
    return ListToolbar(
      search: search,
      buttons: [
        filter,
        group,
        ?foldAll,
        // Tree mode adds folders as well; the plus adds notes in both modes.
        if (canAdd && _by == NoteGroupBy.tree)
          touchBox(
            context,
            FButton(
              key: const Key('ws-new-folder'),
              mainAxisSize: MainAxisSize.min,
              variant: FButtonVariant.outline,
              prefix: const Icon(FLucideIcons.folderPlus),
              onPress: () => showNewFolderDialog(
                context,
                state,
                under: _target(),
                scopeFallback: false,
              ),
              child: const Text('New folder'),
            ),
          ),
      ],
      action: add,
      wide: wide,
    );
  }
}
