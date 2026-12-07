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

  test('a tag filter keeps notes carrying any selected tag', () {
    final tagged = [
      NoteListEntry(
        note: Note(uid: 'x', summary: 'X', categories: ['home']),
        projectUid: 'p1',
      ),
      NoteListEntry(
        note: Note(uid: 'y', summary: 'Y', categories: ['work']),
        projectUid: 'p2',
      ),
      NoteListEntry(
        note: Note(uid: 'z', summary: 'Z'),
        projectUid: 'p1',
      ),
    ];
    List<String> ids(NoteListFilter f) => [
      for (final e in tagged)
        if (f.matches(e)) e.uid,
    ];
    expect(ids(const NoteListFilter()), ['x', 'y', 'z']);
    expect(ids(const NoteListFilter(tags: {'home'})), ['x']);
    expect(ids(const NoteListFilter(tags: {'home', 'work'})), ['x', 'y']);
    expect(ids(const NoteListFilter(tags: {'missing'})), isEmpty);
    // The app's own markers are not tags.
    expect(
      NoteListEntry(
        note: Note(uid: 'q', summary: 'Q', categories: ['status-todo', 'x']),
        projectUid: null,
      ).tags,
      ['x'],
    );
    expect({for (final e in tagged) ...e.tags}, {'home', 'work'});
    expect(const NoteListFilter(tags: {'home'}).active, 1);
    expect(
      const NoteListFilter(tags: {'home'}).copyWith(tags: const {}).tags,
      isEmpty,
    );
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

  group('board items', () {
    NoteListEntry status(String uid, {String word = 'todo'}) => NoteListEntry(
      note: Note(
        uid: uid,
        summary: uid,
        parentUid: 'fz',
        description: 'status: $word\n\nbody',
      ),
      projectUid: null,
    );

    test('a note with a status is a board item; a plain note is not', () {
      expect(isBoardItem(status('w').note), isTrue);
      expect(isBoardItem(_e('plain').note), isFalse);
      // A status line among body text is body text, not a header.
      expect(
        isBoardItem(
          Note(uid: 'x', summary: 'x', description: 'text\nstatus: todo'),
        ),
        isFalse,
      );
    });

    test('they are out of the rows by default; the filter adds them', () {
      final rows = [status('w'), _e('n')];
      const off = NoteListFilter();
      expect(
        [
          for (final e in rows)
            if (off.matches(e)) e.uid,
        ],
        ['n'],
      );
      expect(off.active, 0);
      const on = NoteListFilter(includeBoardItems: true);
      expect(
        [
          for (final e in rows)
            if (on.matches(e)) e.uid,
        ],
        ['w', 'n'],
      );
      // The toggle counts as a menu filter, so the toolbar badge shows it.
      expect(on.active, 1);
      // Search and project filters still narrow it.
      const narrow = NoteListFilter(
        includeBoardItems: true,
        query: 'w',
        projects: {NoteListFilter.noProject},
      );
      expect(
        [
          for (final e in rows)
            if (narrow.matches(e)) e.uid,
        ],
        ['w'],
      );
      expect(narrow.active, 2);
    });

    test('grouped rows leave them out unless they are included', () {
      final rows = [status('w'), _e('n')];
      List<String> grouped(NoteListFilter f) => [
        for (final g in groupNoteEntries(
          rows,
          by: NoteGroupBy.folder,
          filter: f,
          projects: const [],
          folderName: _name,
        ))
          for (final e in g.entries) e.uid,
      ];
      expect(grouped(const NoteListFilter()), ['n']);
      expect(grouped(const NoteListFilter(includeBoardItems: true)), [
        'w',
        'n',
      ]);
    });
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
