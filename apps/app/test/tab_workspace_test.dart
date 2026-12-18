import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Note _folder(String uid, String name) =>
    Note(uid: uid, summary: name, categories: [folderTag]);

/// The planning Space's notes: a folder with a note in it, and a loose note.
final _notes = [
  _folder('f', 'Plans'),
  Note(uid: 'a', summary: 'Alpha', parentUid: 'f'),
  Note(uid: 'b', summary: 'Beta'),
];

/// An app on a catalog with the legacy Planning Space open, loading [_notes].
Future<AppState> _app(MemoryStorage prefs) async {
  final c = catalogWithPlanning(prefs, planningSeed: SeedNotes(_notes));
  final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
  await s.load();
  return s;
}

void main() {
  group('a tab code carries its workspace', () {
    test('round-trips with and without a workspace', () {
      const plain = DocTab.note('a');
      expect(plain.code, 'n:a');
      final back = DocTab.parse(plain.code)!;
      expect(back, plain);
      expect(back.workspaceId, isNull);

      const owned = DocTab.note('a', 'planning');
      expect(owned.code, 'n:a');
      expect(owned.taggedCode, '#planning#n:a');
      final again = DocTab.parse(owned.taggedCode)!;
      expect(again, owned);
      expect(again.kind, TabKind.note);
      expect(again.id, 'a');
      expect(again.workspaceId, 'planning');
      // A plain code carries no workspace: it loads as the open one's.
      expect(DocTab.parse(owned.code)!.workspaceId, isNull);
    });

    test('a uid may hold the separators; the tag is found by its marker', () {
      // A uid is free text; a code's kind marker and '#' only mean something at
      // the front of the code, where a uid never sits.
      const t = DocTab.task('a#b:c');
      expect(DocTab.parse(t.code), t);
      final tagged = t.withWorkspace('w-1');
      final back = DocTab.parse(tagged.taggedCode)!;
      expect(back.id, 'a#b:c');
      expect(back.workspaceId, 'w-1');
      expect(DocTab.parse('n:'), isNull);
      expect(DocTab.parse('q:y'), isNull);
      expect(DocTab.parse('#planning#'), isNull);
    });

    test('a tab differing only in workspace is the same tab', () {
      // An item's uid belongs to one collection, so the strip never holds
      // the same page twice (per the spike: drafts and tabs key by uid).
      expect(const DocTab.note('a', 'planning'), const DocTab.note('a'));
      expect(
        const DocTab.note('a').hashCode,
        const DocTab.note('a', 'w').hashCode,
      );
    });

    test('a strip keeps each tab\'s workspace through a save and load', () {
      final l = TabList()
        ..add(const DocTab.note('a', 'planning'))
        ..add(const DocTab.view('v'))
        ..add(const DocTab.project('p', 'other'));
      final back = TabList()..decode(l.encode());
      expect(back.tabs.map((t) => '${t.kind.name}/${t.id}/${t.workspaceId}'), [
        'note/a/planning',
        'view/v/null',
        'project/p/other',
      ]);
      expect(back.encode(), l.encode());
    });

    test(
      'a strip saves its own tabs plain and another workspace\'s tagged',
      () {
        final l = TabList()
          ..add(const DocTab.note('a', 'planning'))
          ..add(const DocTab.note('b', 'other'))
          ..add(const DocTab.note('c'));
        // Saved under the open workspace's key: its own tab needs no tag, so
        // existing saved strips keep exactly their old contents.
        expect(
          l.encode(ownWorkspace: 'planning'),
          '["n:a","#other#n:b","n:c"]',
        );
        expect(
          const DocTab.note('a', 'planning').codeSavedIn('planning'),
          'n:a',
        );
        expect(
          const DocTab.note('a', 'planning').codeSavedIn('other'),
          '#planning#n:a',
        );
        // With no catalog there is no workspace to own a tab.
        expect(
          [for (final t in l.tabs) t.codeSavedIn(null)],
          ['#planning#n:a', '#other#n:b', 'n:c'],
        );
      },
    );

    test('a strip saved before workspaces loads untagged, then adopts one', () {
      final l = TabList()..decode('["n:a","p:x"]');
      expect(l.tabs.every((t) => t.workspaceId == null), isTrue);
      l.adoptWorkspace('planning');
      expect(l.tabs.map((t) => t.workspaceId), ['planning', 'planning']);
      // A tab that already names its workspace keeps it.
      l.add(const DocTab.note('b', 'other'));
      l.adoptWorkspace('planning');
      expect(l.tabs.last.workspaceId, 'other');
      // No workspace (a fixed source, no catalog) leaves the tabs alone.
      final plain = TabList()..decode('["n:a"]');
      plain.adoptWorkspace(null);
      expect(plain.tabs.single.workspaceId, isNull);
    });

    test('a reorder keeps the workspace of the tab it moves', () {
      final l = TabList()
        ..add(const DocTab.note('a', 'planning'))
        ..add(const DocTab.note('b', 'other'))
        ..add(const DocTab.note('c', 'planning'));
      // A drag hands over a parsed code, which carries no workspace; the strip
      // still keeps the tab it held.
      final dragged = DocTab.parse(const DocTab.note('b', 'other').code)!;
      expect(dragged.workspaceId, isNull);
      expect(l.move(dragged, 0), isTrue);
      expect(
        [for (final t in l.tabs) '${t.id}/${t.workspaceId}'],
        ['b/other', 'a/planning', 'c/planning'],
      );
      expect(l.encode(ownWorkspace: 'planning'), '["#other#n:b","n:a","n:c"]');
    });
  });

  group('a legacy saved strip', () {
    test('loads as the open workspace\'s and saves back unchanged', () async {
      final prefs = MemoryStorage()
        ..write('davdart.tabs.v1.planning', '["n:a"]')
        ..write('davdart.activetab.v1.planning', 'n:a');
      final s = await _app(prefs);

      expect(s.tabs.single.workspaceId, 'planning');
      expect(s.activeTab!.workspaceId, 'planning');
      expect(s.mainNoteUid, 'a');
      // Same keys, same contents: the tag is only written for a tab of
      // another workspace.
      expect(prefs.read('davdart.tabs.v1.planning'), '["n:a"]');
      expect(prefs.read('davdart.activetab.v1.planning'), 'n:a');
      expect(s.sessionFor(s.activeTab!), same(s.session));
    });
  });

  group('tab routing', () {
    test('a tab opened here belongs to the open workspace', () async {
      final s = await _app(MemoryStorage());
      s.openNoteTab('a');
      expect(s.activeTab!.workspaceId, 'planning');
      expect(s.sessionFor(s.activeTab!), same(s.session));
      expect(s.sessionFor(null), same(s.session));
      expect(s.sessionFor(const DocTab.note('b')), same(s.session));
    });

    test(
      'the peek, its fold and the view live on the tab\'s session',
      () async {
        final s = await _app(MemoryStorage());
        s.openNoteTab('a');
        final owner = s.sessionFor(s.activeTab!);
        expect(owner, same(s.session));

        s.peekUid = 'b';
        expect(owner.peekUid, 'b');
        expect(s.peekUid, 'b');
        s.setPeekCollapsed(true);
        expect(owner.peekCollapsed, isTrue);
        s.setView(ViewMode.list);
        expect(owner.view, ViewMode.list);
        expect(s.view, ViewMode.list);
        // Home is the open workspace's page, so it reads the same session.
        s.showHome();
        expect(s.sessionFor(null), same(owner));
        // The peek belongs to the page it was opened on: Home closes it.
        expect(s.peekUid, isNull);
      },
    );

    test(
      'a page\'s scope is booked with the session that owns the tab',
      () async {
        final s = await _app(MemoryStorage());
        s.openFolder('f');
        expect(s.scopeUid, 'f');
        s.openNoteTab('a');
        final t = s.activeTab!;
        // The owning session holds the page's scope and the open Space's
        // scope is the one the page shows.
        expect(s.sessionFor(t).scopeUid, 'f');
        expect(s.sessionFor(t), same(s.session));
        // Leaving Home booked Home's scope on Home, in the open session.
        expect(s.sessionFor(t).pageScope[null], 'f');
        s.showHome();
        // Home is the whole workspace.
        expect(s.scopeUid, isNull);
        // The tab's own scope was booked with the tab.
        expect(s.session.pageScope[t], 'f');
      },
    );

    test(
      'a tab of another workspace reads that workspace\'s session',
      () async {
        final prefs = MemoryStorage();
        final c = catalogWithPlanning(prefs, planningSeed: SeedNotes(_notes));
        final other = c.add('Other');
        final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
        await s.load();

        s.peekUid = 'b';
        s.setView(ViewMode.list);
        final foreign = DocTab.note('b', other.id);
        final theirs = s.sessionFor(foreign);
        expect(theirs, isNot(same(s.session)));
        expect(theirs.peekUid, isNull);
        expect(theirs.peekCollapsed, isFalse);
        expect(theirs.view, ViewMode.board);
        expect(theirs.pageScope, isEmpty);
        // The same tab asked for twice is the same session (mounted once).
        expect(s.sessionFor(foreign.withWorkspace(other.id)), same(theirs));
        // An unknown workspace is the open one's, never a new session.
        expect(s.sessionFor(const DocTab.note('b', 'gone')), same(s.session));
      },
    );
  });
}
