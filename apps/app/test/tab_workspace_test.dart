import 'package:davdart_app/state/tab_state.dart';
import 'package:flutter_test/flutter_test.dart';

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
  });
}
