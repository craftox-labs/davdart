import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:mcp_dart/mcp_dart.dart' hide Task;
import 'package:test/test.dart';

import '../bin/davdart.dart';
import 'support/fake_caldav.dart';
import 'support/fake_dav_server.dart';

void main() {
  late FakeCalDav fake;
  late CalDavClient client;
  late ItemService svc;
  var clock = DateTime.utc(2026, 11, 29, 9);
  DateTime tick() => clock = clock.add(const Duration(minutes: 1));

  setUp(() {
    fake = FakeCalDav();
    clock = DateTime.utc(2026, 11, 29, 9);
    client = CalDavClient(
      collection: FakeCalDav.collection,
      username: 'u',
      password: 'p',
      client: withHome(fake),
    );
    svc = ItemService(client, now: tick);
  });

  group('assignee lines', () {
    test('set, read, clear, validate, mine rule', () {
      final l = <String>[];
      expect(assigneeOf(l), isNull);
      expect(assignedToMe(l, 'tm'), isTrue);
      setAssigneeLine(l, ' @Claude ');
      expect(l, ['X-DAVDART-ASSIGNEE:claude']);
      expect(assigneeOf(l), 'claude');
      expect(assignedToMe(l, 'tm'), isFalse);
      setAssigneeLine(l, 'tm');
      expect(assignedToMe(l, 'tm'), isTrue);
      setAssigneeLine(l, null);
      expect(l, isEmpty);
      expect(validAssignee('  @Cod '), 'cod');
      expect(validAssignee('  '), isNull);
      expect(() => validAssignee('a b'), throwsFormatException);
      expect(() => validAssignee('none'), throwsFormatException);
      // `all` is a listing, never a person.
      expect(() => validAssignee('all'), throwsFormatException);
      expect(() => validAssignee(' @All '), throwsFormatException);
    });

    test('survives a parse and serialize round trip on all kinds', () {
      final n = Note(uid: 'n', summary: 'N');
      final t = Task(uid: 't', summary: 'T');
      final e = Event(
        uid: 'e',
        summary: 'E',
        dtstart: parseWhen('2026-11-30T10:00'),
      );
      for (final l in [n.extraLines, t.extraLines, e.extraLines]) {
        setAssigneeLine(l, 'claude');
      }
      expect(assigneeOf(parseNote(serializeNote(n)).extraLines), 'claude');
      expect(assigneeOf(parseTask(serializeTask(t)).extraLines), 'claude');
      expect(assigneeOf(parseEvent(serializeEvent(e)).extraLines), 'claude');
    });

    test('merge: an assignee set on one side survives a concurrent edit', () {
      final base = Task(uid: 't', summary: 'T');
      final local = base.copyWith(summary: 'T2');
      final remote = base.copyWith();
      setAssigneeLine(remote.extraLines, 'cod');
      final m = mergeTasks(base, local, remote).task;
      expect(m.summary, 'T2');
      expect(assigneeOf(m.extraLines), 'cod');
    });
  });

  group('service', () {
    test('create with an assignee for each kind; stored and listed', () async {
      final n = (await svc.create(ItemKind.note, 'N', assignee: 'Claude')).item;
      final t = (await svc.create(ItemKind.task, 'T', assignee: 'cod')).item;
      final e = (await svc.create(ItemKind.event, 'E',
              start: '2026-11-30T10:00', assignee: 'claude'))
          .item;
      await svc.create(ItemKind.task, 'Free');
      expect(n.assignee, 'claude');
      expect(t.toJson()['assignee'], 'cod');
      expect(e.assignee, 'claude');
      expect((await svc.get(n.uid)).assignee, 'claude');
      expect((await svc.list(assignee: 'claude')).items.map((i) => i.title),
          ['N', 'E']);
      final all = await svc.list(assignee: 'claude', kind: ItemKind.event);
      expect(all.items.map((i) => i.title), ['E']);
      expect(
          (await svc.list(assignee: 'none', kind: ItemKind.task))
              .items
              .map((i) => i.title),
          ['Free']);
      expect(() => svc.create(ItemKind.note, 'x', assignee: 'a b'),
          throwsA(isA<ItemServiceException>()));
    });

    test('assign opens an inbox item from the actor, closes on reassign',
        () async {
      final t = (await svc.create(ItemKind.task, 'Fix it')).item;
      final a = await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      expect(a.item.assignee, 'claude');
      expect(a.changes.single, 'assignee: - -> claude');
      final i = a.inbox.single;
      expect(i.recipient, 'claude');
      expect(i.from, 'tm');
      expect(i.reason, InboxReason.assigned);
      expect(i.targetUid, t.uid);
      expect(i.closed, isFalse);
      expect(i.title, '@tm assigned you "Fix it"');

      // Same value again: nothing new.
      final same = await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      expect(same.changes, isEmpty);
      expect(same.inbox, isEmpty);
      expect(await svc.listInbox(recipient: 'claude'), hasLength(1));

      final r = await svc.setAssignee(t.uid, 'cod', actor: 'tm');
      expect(r.inboxClosed.single.recipient, 'claude');
      expect(r.inbox.single.recipient, 'cod');
      expect(await svc.listInbox(recipient: 'claude'), isEmpty);
      expect(await svc.listInbox(recipient: 'cod'), hasLength(1));

      final u = await svc.setAssignee(t.uid, null, actor: 'tm');
      expect(u.item.assignee, isNull);
      expect(u.inboxClosed.single.recipient, 'cod');
      expect(u.inbox, isEmpty);
      expect(await svc.listInbox(), isEmpty);
      // Closed items stay (undo window).
      expect(await svc.listInbox(includeClosed: true), hasLength(2));
    });

    test('assigning to yourself opens one, once, and closes on unassign',
        () async {
      final t = (await svc.create(ItemKind.task, 'Mine')).item;
      final a = await svc.setAssignee(t.uid, 'tm', actor: 'tm');
      expect(a.item.assignee, 'tm');
      final i = a.inbox.single;
      expect(i.recipient, 'tm');
      expect(i.from, 'tm');
      expect(i.reason, InboxReason.assigned);
      expect(i.targetUid, t.uid);
      expect(i.closed, isFalse);
      // Neutral: a reminder for myself is not a message from somebody else.
      expect(i.title, 'Assigned to yourself: Mine');
      expect(await svc.listInbox(recipient: 'tm'), hasLength(1));

      // The same name again does not duplicate it.
      final same = await svc.setAssignee(t.uid, 'tm', actor: 'tm');
      expect(same.inbox, isEmpty);
      expect(await svc.listInbox(recipient: 'tm'), hasLength(1));

      // From claude to claude as well, through the writer: the earlier
      // assignee's item closes and the self-assignment opens one.
      final b = await svc.setAssignee(t.uid, 'claude', writer: 'claude');
      expect(b.inbox.single.recipient, 'claude');
      expect(b.inboxClosed.single.recipient, 'tm');
      expect(await svc.listInbox(recipient: 'claude'), hasLength(1));
      expect(await svc.listInbox(recipient: 'tm'), isEmpty);

      final u = await svc.setAssignee(t.uid, null, actor: 'claude');
      expect(u.inboxClosed.single.recipient, 'claude');
      expect(u.inbox, isEmpty);
      expect(await svc.listInbox(), isEmpty);
      expect(await svc.listInbox(includeClosed: true), hasLength(2));
    });

    test('create assigned to the creator opens its own reminder', () async {
      final c = await svc.create(ItemKind.task, 'Mine too',
          creator: 'claude', assignee: 'claude');
      final i = c.inbox.single;
      expect(i.recipient, 'claude');
      expect(i.from, 'claude');
      expect(i.title, 'Assigned to yourself: Mine too');
      expect(i.targetUid, c.item.uid);
      // Assigning the same name again adds nothing.
      final a = await svc.setAssignee(c.item.uid, 'claude', writer: 'claude');
      expect(a.changes, isEmpty);
      expect(a.inbox, isEmpty);
      expect(await svc.listInbox(recipient: 'claude'), hasLength(1));
    });

    test('the sender defaults to the writer; create uses the creator',
        () async {
      final t = (await svc.create(ItemKind.task, 'T',
              creator: 'claude', creatorKind: 'agent', assignee: 'tm'))
          .item;
      final i = (await svc.listInbox(recipient: 'tm')).single;
      expect(i.from, 'claude');
      expect(i.targetUid, t.uid);
      final c = await svc.setAssignee(t.uid, 'cod', writer: 'tm');
      expect(c.inbox.single.from, 'tm');
      expect(c.inboxClosed.single.recipient, 'tm');
    });

    test('the inbox item is filed in the item\'s project', () async {
      Future<void> put(String uid, String title, List<String> cats,
          [String? parent]) async {
        await client.putNote(
          Note(
              uid: uid,
              summary: title,
              categories: cats,
              parentUid: parent,
              created: tick(),
              lastModified: tick()),
          touch: false,
        );
      }

      await put('pc', 'Projects', [folderTag, projectsTag]);
      await put('p1', 'Alpha', [folderTag], 'pc');
      final inP =
          (await svc.create(ItemKind.task, 'In project', parent: 'p1')).item;
      final loose = (await svc.create(ItemKind.task, 'Loose')).item;
      final a = await svc.setAssignee(inP.uid, 'claude', actor: 'tm');
      expect(a.inbox.single.projectUid, 'p1');
      final b = await svc.setAssignee(loose.uid, 'claude', actor: 'tm');
      expect(b.inbox.single.projectUid, isNull);
      // A dry-run create is not saved yet, but still resolves its project.
      final d = await svc.create(ItemKind.task, 'Planned',
          parent: 'p1', assignee: 'claude', dryRun: true);
      expect(d.inbox.single.projectUid, 'p1');
      expect(await svc.listInbox(recipient: 'claude'), hasLength(2));
    });

    test('two open items for the new assignee: all but one close', () async {
      final t = (await svc.create(ItemKind.task, 'Twice')).item;
      // Open items for claude as two concurrent writers leave them.
      for (var i = 0; i < 2; i++) {
        await svc.addInboxItem('Reminder',
            recipient: 'claude',
            from: 'tm',
            reason: InboxReason.assigned,
            target: t.uid);
      }
      expect(await svc.listInbox(recipient: 'claude'), hasLength(2));
      // Assigning to claude keeps the first and closes the other.
      final a = await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      expect(a.inbox, isEmpty);
      expect(a.inboxClosed.single.recipient, 'claude');
      expect(await svc.listInbox(recipient: 'claude'), hasLength(1));
      // Unassigning closes the one that is left.
      final u = await svc.setAssignee(t.uid, null, actor: 'tm');
      expect(u.inboxClosed.single.recipient, 'claude');
      expect(await svc.listInbox(recipient: 'claude'), isEmpty);
    });

    test('the same name again repairs a lost close', () async {
      final t = (await svc.create(ItemKind.task, 'Repair')).item;
      await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      // What a failed close and two writers leave behind: an open item for
      // another name, and a second one for claude.
      for (final e in [('cod', 'Stale'), ('claude', 'Reminder')]) {
        await svc.addInboxItem(
          e.$2,
          recipient: e.$1,
          from: 'tm',
          reason: InboxReason.assigned,
          target: t.uid,
        );
      }
      expect(await svc.listInbox(recipient: 'claude'), hasLength(2));
      // Assigning the same name again changes nothing, but closes them both
      // and keeps one for claude.
      final a = await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      expect(a.changes, isEmpty);
      expect(a.inbox, isEmpty);
      expect(a.inboxClosed, hasLength(2));
      expect(await svc.listInbox(recipient: 'claude'), hasLength(1));
      expect(await svc.listInbox(recipient: 'cod'), isEmpty);
      // Nothing left to repair: no write.
      final b = await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      expect(b.inbox, isEmpty);
      expect(b.inboxClosed, isEmpty);
      // A reminder closed by hand stays closed.
      await svc
          .closeInbox((await svc.listInbox(recipient: 'claude')).single.uid);
      final c = await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      expect(c.inbox, isEmpty);
      expect(await svc.listInbox(recipient: 'claude'), isEmpty);
      // update with the same assignee runs the same repair.
      await svc.addInboxItem(
        'Stale again',
        recipient: 'cod',
        from: 'tm',
        reason: InboxReason.assigned,
        target: t.uid,
      );
      final d = await svc.update(t.uid, assignee: 'claude', actor: 'tm');
      expect(d.changes, isEmpty);
      expect(d.inboxClosed.single.recipient, 'cod');
      expect(await svc.listInbox(recipient: 'cod'), isEmpty);
    });

    test('update takes an assignee; empty clears; dry run writes nothing',
        () async {
      final n = (await svc.create(ItemKind.note, 'N')).item;
      final d = await svc.update(n.uid,
          assignee: 'claude', actor: 'tm', dryRun: true);
      expect(d.inbox.single.recipient, 'claude');
      expect(await svc.listInbox(), isEmpty);
      expect((await svc.get(n.uid)).assignee, isNull);
      final u =
          await svc.update(n.uid, title: 'N2', assignee: 'claude', actor: 'tm');
      expect(u.item.assignee, 'claude');
      expect(u.item.title, 'N2');
      expect(u.inbox, hasLength(1));
      final c = await svc.update(n.uid, assignee: '', actor: 'tm');
      expect(c.item.assignee, isNull);
      expect(c.inboxClosed, hasLength(1));
      expect((await svc.update(n.uid, assignee: null)).changes, isEmpty);
    });

    test('the alias me is the acting person', () async {
      final c = await svc.create(ItemKind.task, 'T',
          creator: 'claude', assignee: 'me');
      expect(c.item.assignee, 'claude');
      // `me` in create is the creator: the item is their own reminder.
      final own = c.inbox.single;
      expect(own.recipient, 'claude');
      expect(own.from, 'claude');
      final a = await svc.setAssignee(c.item.uid, 'me', actor: 'cod');
      expect(a.item.assignee, 'cod');
      expect(a.inbox.single.recipient, 'cod');
      expect(a.inboxClosed.single.recipient, 'claude');
      // `me` in update is the actor as well.
      final u = await svc.update(c.item.uid, assignee: 'me', actor: 'tm');
      expect(u.item.assignee, 'tm');
      expect(u.inbox.single.recipient, 'tm');
      expect(u.inboxClosed.single.recipient, 'cod');
    });

    test('deleting the item closes its assigned inbox item', () async {
      final t = (await svc.create(ItemKind.task, 'Gone')).item;
      await svc.setAssignee(t.uid, 'claude', actor: 'tm');
      await svc.delete(t.uid);
      expect(await svc.listInbox(recipient: 'claude'), isEmpty);
    });
  });

  group('assign plan (the one rule both surfaces follow)', () {
    InboxItem it(
      String uid, {
      String who = 'claude',
      String target = 't',
      bool closed = false,
      InboxReason reason = InboxReason.assigned,
    }) =>
        InboxItem(
          uid: uid,
          title: 'x',
          recipient: who,
          from: 'tm',
          reason: reason,
          targetUid: target,
          closed: closed,
        );

    test('closes the old assignee and every new one but the first', () {
      final plan = planAssignInbox(
        items: [
          it('old', who: 'tm'),
          it('keep', who: 'claude'),
          it('extra', who: 'claude'),
          it('closed', who: 'claude', closed: true),
          it('other', who: 'claude', target: 'other-item'),
          it('noted', who: 'claude', reason: InboxReason.mention),
        ],
        targetUid: 't',
        prev: 'tm',
        next: 'claude',
      );
      expect(plan.close, ['old', 'extra']);
      expect(plan.kept, 'keep');
      expect(plan.open, isFalse);
      expect(plan.isEmpty, isFalse);
    });

    test('opens for a new assignee; nothing for a clear, all or no change', () {
      final open = planAssignInbox(
          items: const [], targetUid: 't', prev: null, next: 'claude');
      expect(open.open, isTrue);
      expect(open.kept, isNull);
      final clear = planAssignInbox(
          items: [it('a')], targetUid: 't', prev: 'claude', next: null);
      expect(clear.close, ['a']);
      expect(clear.open, isFalse);
      final all = planAssignInbox(
          items: const [], targetUid: 't', prev: null, next: reservedRecipient);
      expect(all.isEmpty, isTrue);
      final same = planAssignInbox(
          items: [it('a')], targetUid: 't', prev: 'claude', next: 'claude');
      expect(same.isEmpty, isTrue);
      expect(same.kept, 'a');
    });

    test('the same name again closes a stale one and duplicates', () {
      final fix = planAssignInbox(
        items: [
          it('keep', who: 'claude'),
          it('dup', who: 'claude'),
          it('stale', who: 'cod'),
          it('closedStale', who: 'cod', closed: true),
          it('other', who: 'cod', target: 'other-item'),
        ],
        targetUid: 't',
        prev: 'claude',
        next: 'claude',
      );
      expect(fix.close, ['dup', 'stale']);
      expect(fix.kept, 'keep');
      expect(fix.open, isFalse);
      // A hand-closed reminder is not reopened by a repeat assignment.
      final closedOnly = planAssignInbox(
        items: [it('gone', who: 'claude', closed: true)],
        targetUid: 't',
        prev: 'claude',
        next: 'claude',
      );
      expect(closedOnly.isEmpty, isTrue);
      // Unassigning twice clears anything left open.
      final none = planAssignInbox(
        items: [it('left', who: 'cod')],
        targetUid: 't',
        prev: null,
        next: null,
      );
      expect(none.close, ['left']);
      expect(none.open, isFalse);
    });

    test('a self-assignment reads as a reminder, not as a message from you',
        () {
      expect(
        assignNoticeTitle(actor: 'tm', recipient: 'claude', itemTitle: 'Fix'),
        '@tm assigned you "Fix"',
      );
      expect(
        assignNoticeTitle(actor: 'tm', recipient: 'tm', itemTitle: 'Fix'),
        'Assigned to yourself: Fix',
      );
    });
  });

  group('cli', () {
    late StringBuffer out, err;
    setUp(() {
      out = StringBuffer();
      err = StringBuffer();
    });

    Future<int> cli(List<String> args, {Map<String, String>? env}) {
      out.clear();
      err.clear();
      return runCli(
        args,
        config: {
          'url': FakeCalDav.collection.toString(),
          'user': 'u',
          'password': 'p',
        },
        env: env ?? const {},
        out: out,
        err: err,
        readStdin: () async => '',
        httpClient: fake.client,
      );
    }

    Future<dynamic> jcli(List<String> args) async {
      expect(await cli([...args, '--json']), 0, reason: '$err');
      return jsonDecode(out.toString());
    }

    test('create --assignee, update, assign, unassign, list, get', () async {
      final c = await jcli(
          ['create', 'Task one', '--kind', 'task', '--assignee', 'claude']);
      final uid = c['item']['uid'] as String;
      expect(c['item']['assignee'], 'claude');
      expect(c['inbox'].single['recipient'], 'claude');
      expect(c['inbox'].single['from'], 'tm');

      expect(await cli(['get', uid]), 0);
      expect(await cli(['list', '--kind', 'task', '--assignee', 'claude']), 0);
      expect(out.toString(), contains(uid));
      expect(await cli(['list', '--kind', 'task', '--assignee', 'cod']), 0);
      expect(out.toString(), isNot(contains(uid)));

      final a = await jcli(['assign', uid, 'cod', '--as', 'claude']);
      expect(a['item']['assignee'], 'cod');
      expect(a['inboxClosed'].single['recipient'], 'claude');
      expect(a['inbox'].single['from'], 'claude');

      expect(await cli(['get', uid, '--kind', 'task']), 0);
      expect(await cli(['assign', uid, 'cod']), 0);
      expect(out.toString(), contains('assignee cod'));
      expect(await cli(['unassign', uid]), 0, reason: '$err');
      expect(await cli(['show', 'Task one']), 0);

      final u = await jcli(['update', uid, '--assignee', 'claude']);
      expect(u['item']['assignee'], 'claude');
      final n = await jcli(['update', uid, '--assignee', 'none']);
      expect(n['item'].containsKey('assignee'), isFalse);

      expect(await cli(['assign', uid, 'a b']), 1);
      expect(err.toString(), contains('assignee'));
      // `all` is a listing, not a name, on every write path.
      expect(await cli(['assign', uid, 'all']), 1);
      expect(err.toString(), contains('everyone in an inbox listing'));
      expect(await cli(['update', uid, '--assignee', '@all']), 1);
      expect(err.toString(), contains('everyone in an inbox listing'));
      expect(
          await cli(['create', 'Nope', '--kind', 'task', '--assignee', 'all']),
          1);
      expect(err.toString(), contains('everyone in an inbox listing'));
      expect(await cli(['assign', uid]), 2);
    });

    test(
        'assign to yourself opens an inbox item, once, and closes on '
        'unassign', () async {
      final c = await jcli(['create', 'Mine', '--kind', 'task']);
      final uid = c['item']['uid'] as String;
      final a = await jcli(['assign', uid, 'tm']);
      expect(a['inbox'].single['recipient'], 'tm');
      expect(a['inbox'].single['from'], 'tm');
      expect(a['inbox'].single['reason'], 'assigned');
      expect(a['inbox'].single['title'], 'Assigned to yourself: Mine');
      final again = await jcli(['assign', uid, 'tm']);
      expect(again['inbox'] ?? const [], isEmpty);
      expect(again['changes'], isEmpty);
      expect((await jcli(['inbox', 'list']))['count'], 1);
      expect(await cli(['unassign', uid]), 0, reason: '$err');
      expect((await jcli(['inbox', 'list']))['count'], 0);
    });

    test('assign is a write: read-only refuses it', () async {
      final c = await jcli(['create', 'N', '--kind', 'note']);
      final uid = c['item']['uid'] as String;
      expect(await cli(['assign', uid, 'x', '--read-only']), 3);
      expect(await cli(['unassign', uid, '--read-only']), 3);
    });

    test('inbox assign (a project) is untouched', () async {
      final r = await jcli(['inbox', 'add', 'cap']);
      expect(r['item']['uid'], isNotNull);
    });
  });

  group('mcp', () {
    Future<McpClient> connect(McpServer server) async {
      final c2s = StreamController<List<int>>();
      final s2c = StreamController<List<int>>();
      await server
          .connect(IOStreamTransport(stream: c2s.stream, sink: s2c.sink));
      final c = McpClient(const Implementation(name: 't', version: '1'));
      await c.connect(IOStreamTransport(stream: s2c.stream, sink: c2s.sink));
      addTearDown(() async {
        await c.close();
        await server.close();
      });
      return c;
    }

    Future<(bool, dynamic)> call(McpClient c, String name,
        [Map<String, dynamic> args = const {}]) async {
      final r = await c.callTool(CallToolRequest(name: name, arguments: args));
      final text = (r.content.single as TextContent).text;
      return (r.isError, r.isError ? text : jsonDecode(text));
    }

    test('create, update, clear and list by assignee', () async {
      final c = await connect(buildMcpServer(
        items: svc,
        groups: {ToolGroup.read, ToolGroup.write},
        defaultWriter: 'claude',
      ));
      final (e1, m1) = await call(c, 'create', {
        'kind': 'task',
        'title': 'Do it',
        'assignee': 'tm',
        'actor': 'claude',
      });
      expect(e1, isFalse, reason: '$m1');
      expect(m1['item']['assignee'], 'tm');
      expect(m1['inbox'].single['recipient'], 'tm');
      expect(m1['inbox'].single['from'], 'claude');
      final uid = m1['item']['uid'] as String;

      final (e2, m2) = await call(c, 'update', {'id': uid, 'assignee': 'cod'});
      expect(e2, isFalse, reason: '$m2');
      expect(m2['item']['assignee'], 'cod');
      expect(m2['inboxClosed'].single['recipient'], 'tm');
      expect(m2['inbox'].single['from'], 'claude');

      final (_, l) = await call(c, 'list', {'assignee': 'cod'});
      expect((l['items'] as List).single['uid'], uid);
      final (_, none) = await call(c, 'list', {'assignee': 'none'});
      expect(none['items'], isEmpty);

      final (e3, m3) = await call(c, 'update', {'id': uid, 'assignee': ''});
      expect(e3, isFalse, reason: '$m3');
      expect(m3['item'].containsKey('assignee'), isFalse);
      expect(m3['inboxClosed'], hasLength(1));

      final (e4, m4) = await call(c, 'update', {'id': uid, 'assignee': 'a b'});
      expect(e4, isTrue);
      expect(m4, contains('assignee'));

      // `me` is the actor: an assignment to myself opens a reminder too.
      final (e5, m5) = await call(c, 'update', {
        'id': uid,
        'assignee': 'me',
        'actor': 'claude',
      });
      expect(e5, isFalse, reason: '$m5');
      expect(m5['item']['assignee'], 'claude');
      expect(m5['inbox'].single['recipient'], 'claude');
      expect(m5['inbox'].single['from'], 'claude');
    });
  });
}
