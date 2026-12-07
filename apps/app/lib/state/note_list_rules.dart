import 'package:davdart/davdart.dart';

import 'tag_rules.dart';
import 'text_search.dart';

/// How the workspace Notes page groups its rows.
enum NoteGroupBy {
  project('Project'),
  folder('Folder'),
  tree('Tree');

  const NoteGroupBy(this.label);
  final String label;
}

/// One row of the Notes page: a [note] with the project it sits under (null
/// when it is in none).
class NoteListEntry {
  const NoteListEntry({required this.note, required this.projectUid});
  final Note note;
  final String? projectUid;

  String get uid => note.uid;
  String get title => note.summary;

  /// The note's user-facing tags (no `status-`/`kind-` markers).
  List<String> get tags => plainTags(note.categories);

  /// The folder the note sits directly in; empty at the top level.
  String get folderUid => note.parentUid ?? '';

  /// When the note last changed (or was created), for the Updated column.
  DateTime? get updated => note.lastModified ?? note.created;
}

/// Whether [n] is a board item: a note whose header carries a status, so it
/// shows as a card on the Board and a row on the Tasks page. The one
/// definition, as the Board itself reads it (see AppState.homeItemsIn).
bool isBoardItem(Note n) => PlanItem.fromNote(n).status != null;

/// The Notes page's filter. An empty set filters nothing; [projects] holds a
/// project uid, or [noProject] for the notes in none; [tags] holds tag names
/// and keeps a note carrying any of them.
class NoteListFilter {
  const NoteListFilter({
    this.query = '',
    this.projects = const {},
    this.tags = const {},
    this.includeBoardItems = false,
  });
  static const noProject = '';

  final String query;
  final Set<String> projects;
  final Set<String> tags;

  /// Whether the notes that carry a status (the Board's cards) list too. Off
  /// by default: they already show on the Board and the Tasks page.
  final bool includeBoardItems;

  /// How many menu filters are on (the search is not one).
  int get active =>
      (projects.isEmpty ? 0 : 1) +
      (tags.isEmpty ? 0 : 1) +
      (includeBoardItems ? 1 : 0);

  NoteListFilter copyWith({
    String? query,
    Set<String>? projects,
    Set<String>? tags,
    bool? includeBoardItems,
  }) => NoteListFilter(
    query: query ?? this.query,
    projects: projects ?? this.projects,
    tags: tags ?? this.tags,
    includeBoardItems: includeBoardItems ?? this.includeBoardItems,
  );

  /// Whether [text] holds the search query (the shared matcher).
  bool textMatches(String text) => matchesSearch(query, title: text);

  /// The search reads the note's title and its body, as the panel's does.
  bool matches(NoteListEntry e) {
    if (!includeBoardItems && isBoardItem(e.note)) return false;
    if (!textMatches(e.title) && !textMatches(e.note.description)) return false;
    if (projects.isNotEmpty && !projects.contains(e.projectUid ?? noProject)) {
      return false;
    }
    return keepsTags(tags, e.tags);
  }
}

/// A group of rows under a heading; [id] keys it (a project or folder uid).
class NoteGroup {
  const NoteGroup(this.id, this.label, this.entries);
  final String id, label;
  final List<NoteListEntry> entries;
}

/// Every note of the workspace (folders are not notes here), each with its
/// project.
List<NoteListEntry> noteListEntries({
  required Iterable<Note> notes,
  required bool Function(Note) isFolder,
  required String? Function(String uid) projectOf,
}) => [
  for (final n in notes)
    if (!isFolder(n)) NoteListEntry(note: n, projectUid: projectOf(n.uid)),
];

/// Rows in page order: latest change first, then by title.
int compareNoteEntries(NoteListEntry a, NoteListEntry b) {
  final x = a.updated, y = b.updated;
  if (x != y) {
    if (x == null) return 1;
    if (y == null) return -1;
    final c = y.compareTo(x);
    if (c != 0) return c;
  }
  return a.title.toLowerCase().compareTo(b.title.toLowerCase());
}

/// [entries] filtered by [filter] and split into groups by [by]; empty groups
/// are left out. [projects] fixes the order of the project groups,
/// [folderName] names a folder group (folders sort by name, notes in none
/// last under [noFolderLabel]). [NoteGroupBy.tree] is not grouped here: its
/// rows come from the folder tree, so the filtered rows are one group.
List<NoteGroup> groupNoteEntries(
  Iterable<NoteListEntry> entries, {
  required NoteGroupBy by,
  required NoteListFilter filter,
  required List<({String uid, String name})> projects,
  required String Function(String folderUid) folderName,
  String noFolderLabel = 'No folder',
  String noProjectLabel = 'No project',
}) {
  final rows = entries.where(filter.matches).toList()..sort(compareNoteEntries);
  if (by == NoteGroupBy.tree) {
    return rows.isEmpty ? const [] : [NoteGroup('all', 'All', rows)];
  }
  final project = by == NoteGroupBy.project;
  String idOf(NoteListEntry e) =>
      project ? e.projectUid ?? NoteListFilter.noProject : e.folderUid;
  final keyed = project
      ? [
          for (final p in projects) (p.uid, p.name),
          (NoteListFilter.noProject, noProjectLabel),
        ]
      : () {
          final ids = {for (final e in rows) idOf(e)}.toList();
          ids.sort((a, b) {
            if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
            return folderName(a)
                .toLowerCase()
                .compareTo(folderName(b).toLowerCase());
          });
          return [
            for (final id in ids)
              (id, id.isEmpty ? noFolderLabel : folderName(id)),
          ];
        }();
  return [
    for (final (id, label) in keyed)
      if (rows.any((e) => idOf(e) == id))
        NoteGroup(id, label, [
          for (final e in rows)
            if (idOf(e) == id) e,
        ]),
  ];
}

/// [roots] cut down to the notes [keep] accepts and the folders that lead to
/// them, or whose own note [keep] accepts (copies; the tree itself is
/// untouched). Folders with nothing kept below them and no match of their
/// own are dropped, unless [keepEmptyFolders] is set: the view's default
/// (notes with a status hidden) is not a narrowing, so a folder with nothing
/// to list still shows and can take a new note.
List<NoteNode> pruneNoteTree(
  List<NoteNode> roots,
  bool Function(Note) keep,
  bool Function(Note) isFolder, {
  bool keepEmptyFolders = false,
}) {
  NoteNode? cut(NoteNode n) {
    final kids = [for (final c in n.children) ?cut(c)];
    final drop = isFolder(n.note)
        ? kids.isEmpty && !keep(n.note) && !keepEmptyFolders
        : !keep(n.note);
    if (drop) return null;
    final copy = NoteNode(n.note);
    for (final k in kids) {
      k.parent = copy;
      copy.children.add(k);
    }
    return copy;
  }

  return [for (final r in roots) ?cut(r)];
}
