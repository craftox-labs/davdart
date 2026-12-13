import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _inbox(
  String uid,
  String title, {
  String recipient = 'tm',
  String from = 'cod',
  InboxReason reason = InboxReason.mention,
  String? target,
  int minutesAgo = 5,
}) => buildInboxNote(
  uid: uid,
  title: title,
  body: '',
  recipient: recipient,
  from: from,
  reason: reason,
  targetUid: target,
  now: DateTime.now().toUtc().subtract(Duration(minutes: minutesAgo)),
);

/// The user Space (Planning) is open; Craftox is a second Space holding
/// whatever [seed] saves into it, written to its store while it is not open
/// (as a sync from the server does).
Future<({AppState s, SpaceCatalog c, String other})> _two({
  Future<void> Function(SpaceNoteSource src)? seed,
}) async {
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage);
  final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
  await s.load();
  await s.createSpace('Craftox');
  final other = c.current!;
  await s.switchSpace(SpaceCatalog.planningId);
  if (seed != null) await seed(c.sourceFor(other));
  await s.refreshOtherSpaces();
  return (s: s, c: c, other: other);
}

/// The user Space (Planning) takes no notes, so it cannot hold requests.
void _noNotesAtHome(SpaceCatalog c) {
  final at = c.spaces.indexWhere((x) => x.id == SpaceCatalog.planningId);
  c.spaces[at] = SpaceInfo(SpaceCatalog.planningId, 'Planning', notes: false);
}

/// An app state whose captures fail while [fail] is set.
class _FailingCapture extends AppState {
  _FailingCapture(super.source, {super.prefs});
  bool fail = true;
  @override
  Future<bool> captureInbox(
    String title, {
    String body = '',
    String? projectUid,
  }) async => !fail;
}

List<String> _ids(AppState s) => [for (final i in s.inboxOpen) i.uid];

Future<List<Note>> _stored(SpaceCatalog c, String id) => c.sourceFor(id).load();

void main() {
  group('parseCapture', () {
    test('a leading @name splits the recipient from the text', () {
      final r = parseCapture('@crx create a project called website');
      expect(r.to, 'crx');
      expect(r.text, 'create a project called website');
    });

    test('plain text, a lone @name and @all stay plain captures', () {
      expect(parseCapture('buy stamps').to, isNull);
      expect(parseCapture('buy stamps @crx').to, isNull);
      expect(parseCapture('@crx').to, isNull);
      expect(parseCapture('@crx   ').text, '@crx');
      expect(parseCapture('@all hello').to, isNull);
    });

    test('the name is cleaned like a mention', () {
      expect(parseCapture('@CRX. do it').to, 'crx');
    });
  });

  group('the inbox covers every Space', () {
    test('items of another Space are listed, counted and labelled', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(_inbox('x1', 'Review the plan', minutesAgo: 10));
        },
      );
      final s = r.s;
      await (s.source as EditableNoteSource).save(
        _inbox('p1', 'Mine here', minutesAgo: 30),
      );
      await s.load();
      await s.refreshOtherSpaces();
      expect(_ids(s), ['x1', 'p1']);
      expect(s.inboxCount, 2);
      final byId = {for (final i in s.inboxOpen) i.uid: i};
      expect(s.inboxSpaceName(byId['x1']!), 'Craftox');
      expect(s.inboxSpaceName(byId['p1']!), 'Planning');
      expect(s.inboxInOpenSpace(byId['x1']!), isFalse);
      expect(s.inboxInOpenSpace(byId['p1']!), isTrue);
    });

    test('an item for someone else is not listed', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(_inbox('x1', 'For crx', recipient: 'crx'));
        },
      );
      expect(_ids(r.s), isEmpty);
    });

    test('no label with a single Space', () async {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      await (s.source as EditableNoteSource).save(_inbox('p1', 'Mine'));
      await s.load();
      expect(s.inboxSpaceName(s.inboxOpen.single), isNull);
    });

    test('closing an item of another Space writes there', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(_inbox('x1', 'Review the plan'));
        },
      );
      final s = r.s;
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      await s.closeInboxItem('x1');
      expect(_ids(s), isEmpty);
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      final stored = (await _stored(
        r.c,
        r.other,
      )).firstWhere((n) => n.uid == 'x1');
      expect(InboxItem.fromNote(stored).closed, isTrue);
      await s.reopenInboxItem('x1');
      expect(_ids(s), ['x1']);
    });

    test('editing a captured item of another Space writes there', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(
            _inbox('x1', 'Old', from: 'tm', reason: InboxReason.captured),
          );
        },
      );
      expect(await r.s.editInboxItem('x1', 'New title', 'More'), isTrue);
      final stored = (await _stored(
        r.c,
        r.other,
      )).firstWhere((n) => n.uid == 'x1');
      expect(stored.summary, 'New title');
      expect(stored.description, 'More');
    });

    test('opening the target of another Space switches to it', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(Note(uid: 'doc', summary: 'Spec'));
          await src.save(_inbox('x1', 'Look at this', target: 'doc'));
        },
      );
      final s = r.s;
      final item = s.inboxOpen.single;
      expect(s.inboxHasTarget(item), isTrue);
      expect(await s.openInboxTarget(item), isTrue);
      expect(s.currentSpaceId, r.other);
      expect(s.tree.find('doc'), isNotNull);
      // The Space just left is now the other one: the item is still listed.
      expect(_ids(s), ['x1']);
      expect(s.inboxInOpenSpace(s.inboxOpen.single), isTrue);
    });

    test('an item whose target is gone has no target', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(_inbox('x1', 'Gone', target: 'nope'));
        },
      );
      expect(r.s.inboxHasTarget(r.s.inboxOpen.single), isFalse);
      expect(await r.s.openInboxTarget(r.s.inboxOpen.single), isFalse);
    });

    test('a close made during a refresh is not undone by it', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(_inbox('x1', 'Review the plan'));
        },
      );
      final s = r.s;
      final refresh = s.refreshOtherSpaces();
      final close = s.closeInboxItem('x1');
      await Future.wait([refresh, close]);
      expect(_ids(s), isEmpty);
      await s.refreshOtherSpaces();
      expect(_ids(s), isEmpty);
    });

    test('a gone Space is left out; a hidden one stays', () async {
      final r = await _two(
        seed: (src) async {
          await src.save(_inbox('x1', 'Review the plan'));
        },
      );
      final s = r.s;
      r.c.setHidden(r.other, hidden: true);
      await s.refreshOtherSpaces();
      expect(_ids(s), ['x1']);
      r.c.markGone(r.other);
      await s.refreshOtherSpaces();
      expect(_ids(s), isEmpty);
      expect(s.snapshotOf(r.other), isNull);
    });

    test('the Space left stays listed while the next one loads', () async {
      final r = await _two();
      final s = r.s;
      await (s.source as EditableNoteSource).save(_inbox('p1', 'Mine here'));
      await s.load();
      expect(_ids(s), ['p1']);
      await s.switchSpace(r.other);
      expect(_ids(s), ['p1']);
      expect(s.inboxInOpenSpace(s.inboxOpen.single), isFalse);
    });
  });

  group('assigned to me in every Space', () {
    test('tasks, notes and events of another Space are included', () async {
      final r = await _two(
        seed: (src) async {
          final t = Task(uid: 'xt', summary: 'Ship it');
          setAssigneeLine(t.extraLines, 'tm');
          await src.saveTask(t);
          final other = Task(uid: 'xt2', summary: 'Not mine');
          setAssigneeLine(other.extraLines, 'crx');
          await src.saveTask(other);
          final n = Note(uid: 'xn', summary: 'Write up');
          setAssigneeLine(n.extraLines, 'tm');
          await src.save(n);
          final soon = DateTime.now().add(const Duration(days: 3));
          final e = Event(
            uid: 'xe',
            summary: 'Kickoff',
            dtstart: ICalDate.date(soon.year, soon.month, soon.day),
            dtend: ICalDate.date(soon.year, soon.month, soon.day + 1),
          );
          setAssigneeLine(e.extraLines, 'tm');
          await src.saveEvent(e);
        },
      );
      final s = r.s;
      expect(s.assignedToMeTasks, isEmpty); // the open Space has none
      final tasks = s.assignedToMeTasksAll;
      expect([for (final x in tasks) x.item.uid], ['xt']);
      expect(tasks.single.spaceId, r.other);
      expect([for (final x in s.assignedToMeNotesAll) x.item.uid], ['xn']);
      expect(
        [for (final x in s.assignedToMeEventsAll()) x.item.event.uid],
        ['xe'],
      );
    });
  });

  group('capture routing', () {
    test('@name files a request in the user Space from any Space', () async {
      final r = await _two();
      final s = r.s;
      await s.switchSpace(r.other);
      expect(s.isUserSpaceMounted, isFalse);
      await s.captureInbox('@crx create a project called website');
      // Nothing landed in the Space in scope...
      expect(s.inboxOpen, isEmpty);
      expect(s.session.inboxNotes, isEmpty);
      // ...the request is in the user's own Space, addressed to crx.
      final stored = (await _stored(
        r.c,
        SpaceCatalog.planningId,
      )).where(isInboxNote).single;
      final item = InboxItem.fromNote(stored);
      expect(item.recipient, 'crx');
      expect(item.from, 'tm');
      expect(item.reason, InboxReason.notify);
      expect(item.targetUid, isNull);
      expect(item.title, 'create a project called website');
      expect(item.closed, isFalse);
      // It is not mine: it does not show in my inbox.
      expect(s.inboxCount, 0);
    });

    test('@name from the user Space files it there', () async {
      final r = await _two();
      final s = r.s;
      await s.captureInbox('@crx do the thing');
      final item = InboxItem.fromNote(
        (await _stored(r.c, SpaceCatalog.planningId)).singleWhere(isInboxNote),
      );
      expect(item.recipient, 'crx');
      expect(item.reason, InboxReason.notify);
    });

    test('a plain capture is unchanged: for me, in the open Space', () async {
      final r = await _two();
      final s = r.s;
      await s.switchSpace(r.other);
      await s.captureInbox('buy stamps');
      final item = s.inboxOpen.single;
      expect(item.title, 'buy stamps');
      expect(item.recipient, 'tm');
      expect(item.from, 'tm');
      expect(item.reason, InboxReason.captured);
      expect(s.session.inboxNotes, hasLength(1));
      expect(
        (await _stored(r.c, SpaceCatalog.planningId)).where(isInboxNote),
        isEmpty,
      );
    });

    test('@me and my own name are a plain capture of the text', () async {
      final r = await _two();
      expect(await r.s.captureInbox('@me remember this'), isTrue);
      expect(await r.s.captureInbox('@tm and this'), isTrue);
      final titles = {for (final i in r.s.inboxOpen) i.title};
      expect(titles, {'remember this', 'and this'});
      expect(
        r.s.inboxOpen.every((i) => i.reason == InboxReason.captured),
        isTrue,
      );
    });

    test('a failed request returns false with the error set', () async {
      final r = await _two();
      final s = r.s;
      _noNotesAtHome(r.c);
      await s.switchSpace(r.other);
      s.error = null;
      expect(await s.captureInbox('@crx do it'), isFalse);
      expect(s.error, isNotNull);
      expect(await s.captureInbox('   '), isFalse);
      expect(await s.captureInbox('plain'), isTrue);
    });

    test('a request is listed by the core inbox reading', () async {
      final r = await _two();
      await r.s.captureInbox('@crx do the thing');
      final item = InboxItem.fromNote(
        (await _stored(r.c, SpaceCatalog.planningId)).singleWhere(isInboxNote),
      );
      // What the CLI and MCP read: the toJson of the same item.
      expect(item.toJson()['recipient'], 'crx');
      expect(item.toJson()['status'], 'open');
      expect(item.toJson().containsKey('target'), isFalse);
    });
  });

  group('the UI', () {
    Future<AppState> pump(WidgetTester t, AppState s) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await s.activateTab(null);
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('the Inbox page shows other Spaces\' items with the Space name '
        'and the rail badge counts them', (t) async {
      final r = await t.runAsync(
        () => _two(
          seed: (src) async {
            await src.save(_inbox('x1', 'Review the plan', minutesAgo: 10));
            final tk = Task(uid: 'xt', summary: 'Ship it');
            setAssigneeLine(tk.extraLines, 'tm');
            await src.saveTask(tk);
          },
        ),
      );
      final s = await pump(t, r!.s);
      // Home counts them; the page lists them.
      expect(find.text('1 open'), findsOneWidget);
      expect(_k('home-inbox-item-x1'), findsNothing);
      expect(_k('home-assigned-task-xt'), findsOneWidget);
      await t.tap(_k('home-inbox-all'));
      await t.pumpAndSettle();
      expect(_k('inbox-item-x1'), findsOneWidget);
      expect(
        t.widget<Text>(_k('inbox-meta-x1')).data,
        '@cod · 10 min ago · Craftox',
      );
      expect(s.inboxCount, 1);
      expect(t.widget<SectionButton>(_k('rail-inbox')).badge, 1);
      // Closing from the page does not leave the Space in view.
      await s.closeInboxItem('x1');
      await t.pumpAndSettle();
      expect(s.currentSpaceId, SpaceCatalog.planningId);
      expect(_k('inbox-item-x1'), findsNothing);
    });

    testWidgets('the capture box suggests recipients after a leading @', (
      t,
    ) async {
      final r = await t.runAsync(() => _two());
      final s = await pump(t, r!.s);
      final box = find.descendant(
        of: _k('home-inbox-capture'),
        matching: find.byType(EditableText),
      );
      await t.enterText(box, '@c');
      await t.pumpAndSettle();
      expect(_k('home-inbox-mention-suggestions'), findsOneWidget);
      expect(_k('home-inbox-mention-claude'), findsOneWidget);
      expect(_k('home-inbox-mention-cod'), findsOneWidget);
      expect(_k('home-inbox-mention-tm'), findsNothing);
      await t.tap(_k('home-inbox-mention-cod'));
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(box).controller.text, '@cod ');
      expect(_k('home-inbox-mention-suggestions'), findsNothing);
      // Typing the request and Add sends it to cod, not to my inbox.
      await t.enterText(box, '@cod set up the website');
      await t.tap(_k('home-inbox-capture-add'));
      await t.pumpAndSettle();
      expect(s.inboxCount, 0);
      expect(
        (await t.runAsync(() => _stored(r.c, SpaceCatalog.planningId)))!
            .where(isInboxNote)
            .map((n) => InboxItem.fromNote(n).recipient),
        ['cod'],
      );
    });

    testWidgets('a capture that fails keeps the typed text', (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = _FailingCapture(
        SpaceNoteSource(
          Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
        ),
        prefs: MemoryStorage(),
      );
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      final box = find.descendant(
        of: _k('home-inbox-capture'),
        matching: find.byType(EditableText),
      );
      await t.enterText(box, '@crx do it');
      await t.tap(_k('home-inbox-capture-add'));
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(box).controller.text, '@crx do it');
      s.fail = false;
      await t.tap(_k('home-inbox-capture-add'));
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(box).controller.text, isEmpty);
    });

    testWidgets('Enter in the capture box sends an @name request', (t) async {
      final r = await t.runAsync(() => _two());
      final s = await pump(t, r!.s);
      final box = find.descendant(
        of: _k('home-inbox-capture'),
        matching: find.byType(EditableText),
      );
      await t.enterText(box, '@crx hello there');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(s.inboxCount, 0);
      final held = s.session.inboxNotes.values.map(InboxItem.fromNote);
      expect(held.single.recipient, 'crx');
    });
  });
}
