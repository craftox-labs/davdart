import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../state/app_state.dart';
import '../../state/parent_targets.dart';
import '../option_keys.dart';
import '../parts.dart';
import '../theme.dart';
import 'option_picker.dart';

/// Where an item lives, in a picker: the projects first, so a pick is one row.
///
/// A search field, then "No project (personal)", then the Space's projects
/// (the ones opened most recently first) with their folder in muted text. Once
/// a search term is typed, the matching folders and sub-tasks join the list
/// (indented, marked by kind) so an item can still be put under any note or
/// task. The targets come from [parentTargets], so the rules about what may
/// contain what stay in one place.
/// At most this many search matches are listed; refine the search for more.
const parentPickerMaxMatches = 30;

class ParentPropertyPicker extends StatefulWidget {
  const ParentPropertyPicker({
    super.key,
    required this.id,
    required this.state,
    required this.uid,
    required this.onPick,
    this.currentParent,
    this.exclude = const {},
  });

  /// Names the rows' and field's keys (`property-parent-<id>-...`).
  final String id;
  final AppState state;

  /// The item being moved: the picker cannot offer itself or its subtree.
  final String uid;
  final Future<bool> Function(String?) onPick;

  /// The parent the item has now (a note draft's unsaved one, wrapped so that
  /// a null — the top level — is a value too). Null: the item's parent in the
  /// tree.
  final (String?,)? currentParent;

  /// Items that move together with it (a bulk): they and everything under
  /// them are not offered.
  final Set<String> exclude;

  @override
  State<ParentPropertyPicker> createState() => _ParentPropertyPickerState();
}

class _ParentPropertyPickerState extends State<ParentPropertyPicker> {
  final _search = TextEditingController();
  var _query = '';
  // The tree is walked on the first search and again only when the state's
  // project index (rebuilt after every change) is a new one, not per keystroke.
  List<ParentTarget>? _targets;
  Object? _targetsFor;

  /// The search matches: names starting with [q] first, then names with a
  /// word starting with it, then the rest, each in tree order.
  List<ParentTarget> _match(String q) {
    final index = widget.state.projectIndex;
    if (_targets == null || !identical(_targetsFor, index)) {
      _targets = parentTargets(
        widget.state,
        forUid: widget.uid,
        exclude: widget.exclude,
      );
      _targetsFor = index;
    }
    final rank = <int, List<ParentTarget>>{0: [], 1: [], 2: []};
    for (final p in _targets!) {
      if (p.uid == null || p.kind == ParentKind.top) continue;
      final l = p.label.toLowerCase();
      if (!l.contains(q)) continue;
      final r = l.startsWith(q)
          ? 0
          : l.contains(RegExp('[\\s\\-_/]${RegExp.escape(q)}'))
          ? 1
          : 2;
      rank[r]!.add(p);
    }
    return [...rank[0]!, ...rank[1]!, ...rank[2]!];
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final state = widget.state;
    final q = _query.trim().toLowerCase();
    // The row the item sits in is the one marked: its own parent, not the
    // project of whatever that parent is under.
    final (parentUid,) =
        widget.currentParent ?? (parentUidOfItem(state, widget.uid),);
    final projects = [
      for (final p in state.projectsByRecent)
        if (!excludedParentTarget(state, p.uid, widget.exclude)) p,
    ];
    // Only a search shows the folders and sub-tasks: the projects are the
    // everyday answer, the tree is the exception.
    final matches = q.isEmpty ? const <ParentTarget>[] : _match(q);
    final others = matches.take(parentPickerMaxMatches).toList();
    final folderOf = {
      for (final p in projects)
        p.uid: p.parentUid == null
            ? null
            : state.tree.find(p.parentUid!)?.note.summary,
    };
    // One entry per row, in order: the keyboard cursor runs over them.
    final rows =
        <
          ({
            String key,
            String label,
            String? hint,
            IconData icon,
            int depth,
            bool selected,
            String? uid,
          })
        >[
          (
            key: 'top',
            label: 'Personal (top level)',
            hint: null,
            icon: FLucideIcons.circleUser,
            depth: 0,
            selected: parentUid == null,
            uid: null,
          ),
          for (final p in projects)
            (
              key: p.uid,
              label: p.summary,
              hint: folderOf[p.uid],
              icon: FLucideIcons.folderKanban,
              depth: 0,
              selected: parentUid == p.uid,
              uid: p.uid,
            ),
          for (final o in others)
            (
              key: o.uid!,
              label: o.label,
              hint: switch (o.kind) {
                ParentKind.folder => 'folder',
                ParentKind.task => 'task',
                ParentKind.note || ParentKind.top => null,
              },
              icon: switch (o.kind) {
                ParentKind.folder => FLucideIcons.folder,
                ParentKind.task => FLucideIcons.circleCheck,
                ParentKind.note || ParentKind.top => FLucideIcons.fileText,
              },
              depth: o.depth,
              selected: o.uid == parentUid,
              uid: o.uid,
            ),
        ];
    return OptionKeys(
      count: rows.length,
      initial: rows.indexWhere((r) => r.selected),
      onSelect: (i) => widget.onPick(rows[i].uid),
      builder: (context, cursor) => Padding(
        padding: EdgeInsets.all(t.property.formPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.property.searchGap,
          children: [
            field(
              key: Key('property-parent-${widget.id}-search'),
              controller: _search,
              hint: 'Search notes, folders and tasks…',
              prefixIcon: FLucideIcons.search,
              onChange: (v) => setState(() => _query = v),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: t.property.pickerListMaxHeight,
              ),
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount:
                    rows.length + (matches.length > others.length ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i == rows.length) {
                    return Padding(
                      key: Key('property-parent-${widget.id}-more'),
                      padding: EdgeInsets.symmetric(
                        horizontal: t.property.pickerRowPadding,
                        vertical: t.property.searchGap,
                      ),
                      child: Text(
                        'Showing ${others.length} of ${matches.length}, '
                        'keep typing to narrow',
                        style: t.type.captionStyle.copyWith(color: t.muted),
                      ),
                    );
                  }
                  final r = rows[i];
                  return PickerRow(
                    key: Key('property-parent-${widget.id}-${r.key}'),
                    label: r.label,
                    hint: r.hint,
                    icon: r.icon,
                    depth: r.depth,
                    selected: r.selected,
                    cursor: i == cursor,
                    onPress: () => widget.onPick(r.uid),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The project [uid] sits in, or null when it sits outside every project.
Note? projectOfItem(AppState state, String uid) =>
    state.projectIndex.projectOf(uid);

/// The uid of the item [uid] sits in now (a note, a task or an event), or null
/// at the top level.
String? parentUidOfItem(AppState state, String uid) =>
    switch (state.findItem(uid)) {
      Note n => n.parentUid,
      Task t => t.parentUid,
      Event e => e.parentUid,
      _ => null,
    };

/// The value a Project row shows: what the item really sits in (a parent
/// task, a project, a folder or note outside every project), or 'Personal'.
String projectRowValue(AppState state, String uid) => state.belongsToOf(uid);

/// The project value for a parent choice being edited (a note draft, whose
/// parent is not saved yet): the project of [parentUid], its own name when it
/// is not in a project, or 'Personal' when there is none.
String projectValueFor(AppState state, String? parentUid) {
  if (parentUid == null) return 'Personal';
  return state.projectIndex.projectOf(parentUid)?.summary ??
      state.tree.find(parentUid)?.note.summary ??
      switch (state.findItem(parentUid)) {
        Task t => t.summary,
        Event e => e.summary,
        _ => null,
      } ??
      'Personal';
}
