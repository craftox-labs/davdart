import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

void main() {
  group('ComponentSet', () {
    test('defaults to every component', () {
      const s = ComponentSet();
      expect((s.notes, s.tasks, s.events), (true, true, true));
      expect(s.hasAll, isTrue);
    });

    test('tracks which components a collection lacks', () {
      const s = ComponentSet(notes: false);
      expect((s.notes, s.tasks, s.events), (false, true, true));
      expect(s.hasAll, isFalse);
    });

    test('is a value type', () {
      expect(const ComponentSet(), const ComponentSet());
      expect(
        const ComponentSet(notes: false),
        const ComponentSet(notes: false),
      );
      expect(const ComponentSet(notes: false), isNot(const ComponentSet()));
    });
  });

  group('Source', () {
    test('defaults to a local caldav source holding every component', () {
      const s = Source();
      expect(s.kind, SourceKind.caldav);
      expect(s.account, isNull);
      expect(s.collection, isNull);
      expect(s.components, const ComponentSet());
      expect(s.onServer, isFalse);
    });

    test('describes a server collection with an account', () {
      const s = Source(
        account: 'tm',
        collection: 'craftox/',
        components: ComponentSet(notes: false),
      );
      expect(s.onServer, isTrue);
      expect(s.account, 'tm');
      expect(s.components.notes, isFalse);
    });

    test('a paired source carries the calendar path as a value', () {
      const a = Source(
        collection: 'tm/journal/',
        calendar: 'tm/journal-cal/',
        account: 'tm',
      );
      expect(a.calendar, 'tm/journal-cal/');
      expect(a.withAccount('other').calendar, 'tm/journal-cal/');
      expect(a, isNot(const Source(collection: 'tm/journal/', account: 'tm')));
    });

    test('withAccount rebinds the account and keeps the rest', () {
      const s = Source(
        kind: SourceKind.icsFeed,
        collection: 'feed.ics',
        components: ComponentSet(tasks: false),
      );
      final bound = s.withAccount('tm');
      expect(bound.account, 'tm');
      expect(bound.kind, SourceKind.icsFeed);
      expect(bound.collection, 'feed.ics');
      expect(bound.components, const ComponentSet(tasks: false));
      expect(s.account, isNull);
    });

    test('is a value type', () {
      const a = Source(collection: 'x/', account: 'tm');
      const b = Source(collection: 'x/', account: 'tm');
      expect(a, b);
      expect(a, isNot(const Source(collection: 'x/')));
      expect(a, isNot(const Source(collection: 'y/', account: 'tm')));
    });
  });

  group('SourceKind', () {
    test('parses its two names', () {
      expect(SourceKind.parse('caldav'), SourceKind.caldav);
      expect(SourceKind.parse('icsFeed'), SourceKind.icsFeed);
      expect(SourceKind.parse(' icsFeed '), SourceKind.icsFeed);
    });

    test('rejects anything else', () {
      expect(() => SourceKind.parse('feed'), throwsFormatException);
    });
  });
}
