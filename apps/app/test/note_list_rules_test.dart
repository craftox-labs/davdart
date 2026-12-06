import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/note_list_rules.dart';
import 'package:flutter_test/flutter_test.dart';

NoteListEntry _e(
  String uid, {
  String? project,
  String? parent,
  DateTime? at,
  String? title,
}) => NoteListEntry(
  note: Note(
    uid: uid,
    summary: title ?? uid,
    parentUid: parent,
    lastModified: at,
  ),
  projectUid: project,
);

String _name(String uid) => 'Folder $uid';

void main() {
  final entries = [
    _e('a', project: 'p1', parent: 'f2', at: DateTime.utc(2026, 1, 2)),
    _e('b', project: 'p2', parent: 'f1', at: DateTime.utc(2026, 1, 3)),
    _e('c', at: DateTime.utc(2026, 1, 1), title: 'Zed'),
    _e('d', project: 'p1', parent: 'f2'),
  ];
  const projects = [(uid: 'p1', name: 'One'), (uid: 'p2', name: 'Two')];

  test('latest change first, undated last', () {
    // Tree is not grouped here: its rows come from the folder tree, so every
    // filtered row is one group in page order.
    final g = groupNoteEntries(
      entries,
      by: NoteGroupBy.tree,
      filter: const NoteListFilter(),
      projects: projects,
      folderName: _name,
    );
    expect([for (final e in g.single.entries) e.uid], ['b', 'a', 'c', 'd']);
  });

  test('project groups follow the project order, no project last', () {
    final g = groupNoteEntries(
      entries,
      by: NoteGroupBy.project,
      filter: const NoteListFilter(),
      projects: projects,
      folderName: _name,
    );
    expect([for (final x in g) x.id], ['p1', 'p2', '']);
    expect(g.last.label, 'No project');
  });

  test('folder groups sort by name, the top level last', () {
    final g = groupNoteEntries(
      entries,
      by: NoteGroupBy.folder,
      filter: const NoteListFilter(),
      projects: projects,
      folderName: _name,
    );
    expect([for (final x in g) x.id], ['f1', 'f2', '']);
    expect(g.last.label, 'No folder');
  });

  test('search and project filter narrow; empty groups are left out', () {
    final g = groupNoteEntries(
      entries,
      by: NoteGroupBy.project,
      filter: const NoteListFilter(query: 'ZED'),
      projects: projects,
      folderName: _name,
    );
    expect([for (final x in g) x.id], ['']);
    final f = const NoteListFilter(projects: {'p2'});
    expect(f.active, 1);
    expect(
      [
        for (final e in entries)
          if (f.matches(e)) e.uid,
      ],
      ['b'],
    );
    expect(const NoteListFilter(projects: {''}).matches(entries[2]), isTrue);
  });

  test('the search reads the note body too, not just its title', () {
    final e = NoteListEntry(
      note: Note(
        uid: 'x',
        summary: 'Title',
        description: 'notes about the meeting',
      ),
      projectUid: null,
    );
    expect(const NoteListFilter(query: 'meeting').matches(e), isTrue);
    expect(const NoteListFilter(query: 'TITLE').matches(e), isTrue);
    expect(const NoteListFilter(query: 'nothing').matches(e), isFalse);
  });

  test('a folder is kept when its own title matches', () {
    final docs = NoteNode(
      Note(uid: 'docs', summary: 'Docs', categories: const ['kind-folder']),
    );
    final spec = NoteNode(Note(uid: 'spec', summary: 'Spec'));
    spec.parent = docs;
    docs.children.add(spec);
    final out = pruneNoteTree(
      [docs],
      (n) => n.summary == 'Docs',
      (n) => n.summary == 'Docs',
    );
    expect(out.map((n) => n.note.uid), ['docs']);
    expect(out.single.children, isEmpty);
  });
}
