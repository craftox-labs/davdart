import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';

void main() {
  late FakeCalDav fake;
  late CalDavClient client;
  late ItemService svc;
  var clock = DateTime.utc(2026, 11, 1, 9);

  // Every call to the service clock moves one minute, so created times order.
  DateTime tick() {
    clock = clock.add(const Duration(minutes: 1));
    return clock;
  }

  ItemService serviceAt(DateTime Function() now) => ItemService(
        CalDavClient(
          collection: FakeCalDav.collection,
          username: 'u',
          password: 'p',
          client: fake.client,
        ),
        now: now,
      );

  setUp(() {
    fake = FakeCalDav();
    clock = DateTime.utc(2026, 11, 1, 9);
    client = CalDavClient(
      collection: FakeCalDav.collection,
      username: 'u',
      password: 'p',
      client: fake.client,
    );
    svc = ItemService(client, now: tick);
  });

  Future<String> mk(ItemKind k, String title) async => (await svc.create(
        k,
        title,
        start: k == ItemKind.event ? '2026-12-01' : null,
      ))
          .item
          .uid;

  group('names and mentions', () {
    test('cleanName', () {
      expect(cleanName('@Claude'), 'claude');
      expect(cleanName(' T M! '), 't_m_');
      expect(cleanName('  '), isNull);
      expect(cleanName(null), isNull);
    });
    test('mentionsIn finds @names, not emails, without duplicates', () {
      expect(
        mentionsIn('hi @Claude and @cod, @claude. mail a@b.com or x@y'),
        ['claude', 'cod'],
      );
      expect(mentionsIn('end of sentence @tm.'), ['tm']);
      expect(mentionsIn('no one here'), isEmpty);
    });
  });

  group('storage', () {
    test('a comment note round trips through iCalendar', () async {
      final n = await mk(ItemKind.note, 'Target');
      final r = await svc.addComment(
        n,
        'Line one\nline two, with; punctuation',
        author: 'Claude',
        authorKind: 'agent',
        mentions: ['tm'],
      );
      final raw = fake.ics.values.firstWhere((t) => t.contains('kind-comment'));
      expect(raw, contains('CATEGORIES:kind-comment'));
      expect(raw, contains('RELATED-TO;RELTYPE=PARENT:$n'));
      expect(raw, contains('X-DAVDART-AUTHOR:claude'));
      expect(raw, contains('X-DAVDART-AUTHOR-KIND:agent'));
      expect(raw, contains('X-DAVDART-MENTION:tm'));
      final back = parseNote(raw);
      final c = Comment.fromNote(back);
      expect(c.uid, r.comment.uid);
      expect(c.targetUid, n);
      expect(c.author, 'claude');
      expect(c.authorKind, 'agent');
      expect(c.body, 'Line one\nline two, with; punctuation');
      expect(c.mentions, ['tm']);
      expect(c.created, isNotNull);
      expect(c.edited, isFalse);
      // serialize again: nothing lost
      final again = Comment.fromNote(parseNote(serializeNote(back)));
      expect(again.toJson(), c.toJson());
    });

    test('an inbox note round trips through iCalendar', () async {
      final n = await mk(ItemKind.note, 'Target');
      final i = (await svc.addInboxItem(
        'Look at this, please',
        body: 'body; text',
        recipient: 'tm',
        from: 'claude',
        target: n,
      ))
          .item;
      final raw = fake.ics.values.firstWhere((t) => t.contains('kind-inbox'));
      expect(raw, contains('STATUS:DRAFT'));
      expect(raw, contains('X-DAVDART-RECIPIENT:tm'));
      expect(raw, contains('X-DAVDART-FROM:claude'));
      expect(raw, contains('X-DAVDART-REASON:notify'));
      expect(raw, contains('X-DAVDART-TARGET:$n'));
      final back = InboxItem.fromNote(parseNote(raw));
      expect(
        back.toJson()
          ..remove('href')
          ..remove('etag'),
        i.toJson()
          ..remove('href')
          ..remove('etag'),
      );
      expect(back.closed, isFalse);
      expect(back.title, 'Look at this, please');
    });

    test('a comment on an event uses X-DAVDART-TARGET, not a parent', () async {
      final e = await mk(ItemKind.event, 'Meeting');
      await svc.addComment(e, 'bring slides');
      final raw = fake.ics.values.firstWhere((t) => t.contains('kind-comment'));
      expect(raw, contains('X-DAVDART-TARGET:$e'));
      expect(raw, isNot(contains('RELATED-TO')));
      expect((await svc.listComments('Meeting')).single.targetUid, e);
    });

    test('predicates and isStructuralNote', () {
      final c = Note(uid: 'c', categories: [commentTag]);
      final i = Note(uid: 'i', categories: [inboxTag]);
      expect(isCommentNote(c) && !isInboxNote(c), isTrue);
      expect(isInboxNote(i) && !isCommentNote(i), isTrue);
      expect(isThreadNote(c) && isThreadNote(i), isTrue);
      expect(isThreadNote(Note(uid: 'n')), isFalse);
      expect(isStructuralNote(c) && isStructuralNote(i), isTrue);
    });

    test('merge: a close and an edit of the same inbox note combine', () {
      final base = buildInboxNote(
        uid: 'i',
        title: 'T',
        body: 'b',
        recipient: 'tm',
        from: 'x',
        reason: InboxReason.notify,
        now: DateTime.utc(2026, 11, 1),
      );
      final local = base.copyWith(status: 'FINAL');
      final remote = base.copyWith(summary: 'T2');
      final m = mergeNotes(base, local, remote).note;
      expect(m.status, 'FINAL');
      expect(m.summary, 'T2');
      expect(isInboxNote(m), isTrue);
    });
  });

  group('hidden from listings', () {
    test('comments and inbox items never show in any listing', () async {
      final f = await mk(ItemKind.note, 'Folder');
      final n = await mk(ItemKind.note, 'Note');
      final t = await mk(ItemKind.task, 'Task');
      await svc.addComment(n, 'on note', mentions: ['claude'], author: 'tm');
      await svc.addComment(t, 'on task');
      await svc.addInboxItem('capture', target: n);
      expect(await client.listNotes(), hasLength(6), reason: 'stored');
      final all = await svc.list(includeFolders: true);
      expect(all.items.map((i) => i.title).toSet(), {
        'Folder',
        'Note',
        'Task',
      });
      expect((await svc.list(kind: ItemKind.note)).total, 2);
      expect((await svc.list(tag: commentTag)).total, 0);
      expect((await svc.list(tag: inboxTag)).total, 0);
      expect((await svc.list(under: 'Note')).total, 0);
      final o = await svc.overview();
      expect(o.total, 3);
      expect(o.byKind, {'note': 2, 'task': 1});
      expect(o.byTag, isEmpty);
      expect(o.roots.map((r) => r.title).toSet(), {'Folder', 'Note', 'Task'});
      expect(o.roots.every((r) => r.children.isEmpty), isTrue);
      expect(await svc.board(), isNotNull);
      final cid = (await svc.listComments(n)).single.uid;
      await expectLater(svc.get(cid), throwsA(isA<ItemServiceException>()));
      await expectLater(
        svc.delete(cid),
        throwsA(isA<ItemServiceException>()),
        reason: 'generic delete cannot reach a comment',
      );
      expect(f, isNotEmpty);
    });

    test('the board and status counts leave them out', () async {
      final n = await mk(ItemKind.note, 'Planned');
      await svc.setStatus(n, 'todo');
      await svc.addComment(n, 'hello');
      await svc.addInboxItem('x');
      final cols = await svc.board();
      expect(cols.map((c) => c.$2.length).fold(0, (a, b) => a + b), 1);
      expect((await svc.overview()).byStatus, {'todo': 1});
    });
  });

  group('comments', () {
    test('list is oldest first and per target', () async {
      final a = await mk(ItemKind.task, 'A');
      final b = await mk(ItemKind.note, 'B');
      await svc.addComment(a, 'first', author: 'tm');
      await svc.addComment(b, 'other');
      await svc.addComment('A', 'second', author: 'claude');
      final l = await svc.listComments('A');
      expect(l.map((c) => c.body), ['first', 'second']);
      expect(l.map((c) => c.author), ['tm', 'claude']);
      expect((await svc.listComments(b)).single.body, 'other');
      final th = await svc.getThread('A');
      expect(th.item!.uid, a);
      expect(th.toJson()['comments'], hasLength(2));
    });

    test('default author is tm; kind and body are validated', () async {
      final a = await mk(ItemKind.note, 'A');
      expect((await svc.addComment(a, 'x')).comment.author, 'tm');
      await expectLater(
        svc.addComment(a, '  '),
        throwsA(isA<ItemServiceException>()),
      );
      await expectLater(
        svc.addComment(a, 'x', authorKind: 'robot'),
        throwsA(isA<ItemServiceException>()),
      );
      await expectLater(
        svc.addComment('nothing', 'x'),
        throwsA(isA<ItemServiceException>()),
      );
    });

    test('an external target is used as given', () async {
      final r = await svc.addComment('evt-uid@other', 'hi', external: true);
      expect(r.comment.targetUid, 'evt-uid@other');
      expect(
        (await svc.listComments('evt-uid@other', external: true)).single.body,
        'hi',
      );
      final th = await svc.getThread('evt-uid@other', external: true);
      expect(th.item, isNull);
    });

    test('dry run writes nothing', () async {
      final a = await mk(ItemKind.note, 'A');
      final before = fake.ics.length;
      final r = await svc.addComment(a, 'hi @claude', dryRun: true);
      expect(r.dryRun, isTrue);
      expect(r.notified, hasLength(1));
      expect(fake.ics, hasLength(before));
    });

    test('a save a moment after creation does not read as edited', () {
      final t = DateTime.utc(2026, 11, 1, 9);
      Comment at(Duration d) => Comment(
            uid: 'u',
            targetUid: 't',
            author: 'tm',
            authorKind: 'human',
            body: 'b',
            created: t,
            modified: t.add(d),
          );
      expect(at(const Duration(seconds: 2)).edited, isFalse);
      expect(at(const Duration(minutes: 1)).edited, isTrue);
    });

    test('edit changes the body and marks it edited', () async {
      final a = await mk(ItemKind.note, 'A');
      final c = (await svc.addComment(a, 'old', author: 'tm')).comment;
      final r = await svc.editComment(c.uid, body: 'new', actor: 'tm');
      expect(r.comment.body, 'new');
      expect(r.comment.edited, isTrue);
      expect((await svc.listComments(a)).single.body, 'new');
      expect((await svc.listComments(a)).single.edited, isTrue);
    });

    test('only the author can edit or delete; no actor means no check',
        () async {
      final a = await mk(ItemKind.note, 'A');
      final c = (await svc.addComment(a, 'mine', author: 'tm')).comment;
      await expectLater(
        svc.editComment(c.uid, body: 'x', actor: 'claude'),
        throwsA(isA<ItemServiceException>()),
      );
      await expectLater(
        svc.deleteComment(c.uid, actor: 'claude'),
        throwsA(isA<ItemServiceException>()),
      );
      expect((await svc.listComments(a)).single.body, 'mine');
      await svc.editComment(c.uid, body: 'admin edit');
      await svc.deleteComment(c.uid, actor: 'TM');
      expect(await svc.listComments(a), isEmpty);
    });

    test('unknown comment ids and empty edits are refused', () async {
      await expectLater(
        svc.editComment('nope', body: 'x'),
        throwsA(isA<ItemServiceException>()),
      );
      await expectLater(
        svc.deleteComment('nope'),
        throwsA(isA<ItemServiceException>()),
      );
      final a = await mk(ItemKind.note, 'A');
      final c = (await svc.addComment(a, 'x')).comment;
      await expectLater(
        svc.editComment(c.uid, body: ' '),
        throwsA(isA<ItemServiceException>()),
      );
    });

    test('an edit with no change writes nothing', () async {
      final a = await mk(ItemKind.note, 'A');
      final c = (await svc.addComment(a, 'same')).comment;
      final puts = fake.log.where((l) => l.startsWith('PUT')).length;
      await svc.editComment(c.uid, body: 'same');
      expect(fake.log.where((l) => l.startsWith('PUT')).length, puts);
    });
  });

  group('mentions', () {
    test('one inbox item per recipient, the author too when named', () async {
      final a = await mk(ItemKind.task, 'Fix login');
      final r = await svc.addComment(
        a,
        'Please look, @claude and @COD. cc @tm and @claude',
        author: 'tm',
        mentions: ['cod', '@Helper'],
      );
      expect(r.comment.mentions.toSet(), {'cod', 'helper', 'claude', 'tm'});
      expect(r.notified.map((i) => i.recipient).toSet(), {
        'cod',
        'helper',
        'claude',
        'tm',
      });
      expect(r.notified, hasLength(4));
      for (final i in r.notified) {
        expect(i.reason, InboxReason.mention);
        expect(i.from, 'tm');
        expect(i.targetUid, a);
        expect(i.commentUid, r.comment.uid);
        expect(i.closed, isFalse);
        expect(i.title, contains('Fix login'));
        expect(i.body, contains('Please look'));
      }
      expect(await svc.listInbox(recipient: 'tm'), hasLength(1));
      expect(await svc.listInbox(recipient: 'claude'), hasLength(1));
      expect(await svc.listInbox(), hasLength(4));
    });

    test('a comment with no mentions creates no inbox items', () async {
      final a = await mk(ItemKind.note, 'A');
      final r = await svc.addComment(a, 'plain');
      expect(r.notified, isEmpty);
      expect(await svc.listInbox(), isEmpty);
    });

    test('editing notifies only new recipients', () async {
      final a = await mk(ItemKind.note, 'A');
      final c = (await svc.addComment(a, 'hi @claude', author: 'tm')).comment;
      final r = await svc.editComment(c.uid, body: 'hi @claude and @cod');
      expect(r.notified.map((i) => i.recipient), ['cod']);
      expect(r.comment.mentions.toSet(), {'claude', 'cod'});
      final again = await svc.editComment(c.uid, body: 'hi @claude and @cod!');
      expect(again.notified, isEmpty);
      expect(await svc.listInbox(), hasLength(2));
    });

    test('mentions on an event comment point at the event', () async {
      final e = await mk(ItemKind.event, 'Demo');
      final r = await svc.addComment(e, '@claude prep');
      expect(r.notified.single.targetUid, e);
      expect(r.notified.single.title, contains('Demo'));
    });

    test('deleting a comment closes the inbox items that point at it',
        () async {
      final a = await mk(ItemKind.note, 'A');
      final c = (await svc.addComment(a, '@claude look', author: 'tm')).comment;
      await svc.deleteComment(c.uid, actor: 'tm');
      expect(await svc.listInbox(recipient: 'claude'), isEmpty);
      final all = await svc.listInbox(includeClosed: true);
      expect(all.single.closed, isTrue);
    });
  });

  group('inbox', () {
    test('an app request to an agent (notify, no target) lists and closes',
        () async {
      // What the app files from Home's capture box for `@crx ...`.
      final req = (await svc.addInboxItem(
        'create a project called website',
        from: 'tm',
        recipient: 'crx',
      ))
          .item;
      expect(req.reason, InboxReason.notify);
      expect(req.targetUid, isNull);
      final listed = await svc.listInbox(recipient: 'crx');
      expect([for (final i in listed) i.uid], [req.uid]);
      expect(listed.single.from, 'tm');
      await svc.closeInbox(req.uid);
      expect(await svc.listInbox(recipient: 'crx'), isEmpty);
    });

    test('deleteInbox removes one item, open or closed', () async {
      final a = (await svc.addInboxItem('keep', from: 'tm')).item;
      final b = (await svc.addInboxItem('drop', from: 'tm')).item;
      final c = (await svc.addInboxItem('drop closed', from: 'tm')).item;
      await svc.closeInbox(c.uid);
      final dry = await svc.deleteInbox(b.uid, dryRun: true);
      expect(dry.dryRun, isTrue);
      expect(
        (await svc.listInbox(recipient: 'tm')).map((i) => i.uid),
        contains(b.uid),
      );
      final r = await svc.deleteInbox(b.uid);
      expect(r.action, 'delete');
      expect(r.item.uid, b.uid);
      await svc.deleteInbox(c.uid);
      expect(
        (await svc.listInbox(recipient: 'tm', includeClosed: true)).map(
          (i) => i.uid,
        ),
        [a.uid],
      );
      await expectLater(
        svc.deleteInbox(b.uid),
        throwsA(isA<ItemServiceException>()),
      );
    });

    test('reason follows the recipient', () async {
      final own = (await svc.addInboxItem('buy milk', from: 'tm')).item;
      expect(own.reason, InboxReason.captured);
      expect(own.recipient, 'tm');
      final other = (await svc.addInboxItem(
        'review',
        from: 'claude',
        recipient: 'tm',
      ))
          .item;
      expect(other.reason, InboxReason.notify);
      final given = (await svc.addInboxItem(
        'do it',
        from: 'tm',
        recipient: 'cod',
        reason: InboxReason.assigned,
      ))
          .item;
      expect(given.reason, InboxReason.assigned);
      final dflt = (await svc.addInboxItem('x')).item;
      expect((dflt.from, dflt.recipient), ('tm', 'tm'));
      await expectLater(
        svc.addInboxItem(' '),
        throwsA(isA<ItemServiceException>()),
      );
    });

    test('list filters by recipient, reason and closed, newest first',
        () async {
      final a = (await svc.addInboxItem('a', from: 'tm')).item;
      final b = (await svc.addInboxItem('b', from: 'x', recipient: 'tm')).item;
      final c =
          (await svc.addInboxItem('c', from: 'tm', recipient: 'cod')).item;
      expect((await svc.listInbox()).map((i) => i.uid), [c.uid, b.uid, a.uid]);
      expect((await svc.listInbox(recipient: 'TM')).map((i) => i.uid), [
        b.uid,
        a.uid,
      ]);
      expect(
        (await svc.listInbox(reason: InboxReason.captured)).single.uid,
        a.uid,
      );
      await svc.closeInbox(b.uid);
      expect((await svc.listInbox(recipient: 'tm')).map((i) => i.uid), [a.uid]);
      expect(
        (await svc.listInbox(recipient: 'tm', includeClosed: true)).length,
        2,
      );
    });

    test('close and reopen, idempotent, dry run changes nothing', () async {
      final i = (await svc.addInboxItem('a')).item;
      final dry = await svc.closeInbox(i.uid, dryRun: true);
      expect(dry.item.closed, isTrue);
      expect((await svc.listInbox()).single.closed, isFalse);
      final c = await svc.closeInbox(i.uid);
      expect(c.item.closed, isTrue);
      expect(c.item.toJson()['status'], 'closed');
      expect(c.item.toJson(), contains('closed'));
      final puts = fake.log.where((l) => l.startsWith('PUT')).length;
      await svc.closeInbox(i.uid);
      expect(fake.log.where((l) => l.startsWith('PUT')).length, puts);
      expect(await svc.listInbox(), isEmpty);
      final o = await svc.reopenInbox(i.uid);
      expect(o.item.closed, isFalse);
      expect(await svc.listInbox(), hasLength(1));
      await expectLater(
        svc.closeInbox('nope'),
        throwsA(isA<ItemServiceException>()),
      );
    });

    test('a target must exist unless external', () async {
      await expectLater(
        svc.addInboxItem('x', target: 'ghost'),
        throwsA(isA<ItemServiceException>()),
      );
      final i = (await svc.addInboxItem(
        'x',
        target: 'ghost-uid',
        external: true,
      ))
          .item;
      expect(i.targetUid, 'ghost-uid');
    });

    test('purge removes closed items after 30 days only', () async {
      final a = (await svc.addInboxItem('old closed')).item;
      final b = (await svc.addInboxItem('new closed')).item;
      final c = (await svc.addInboxItem('old open')).item;
      await svc.closeInbox(a.uid);
      // 20 days later: b closed, a still inside the window
      final later = serviceAt(
        () => DateTime.utc(2026, 11, 1, 9).add(const Duration(days: 20)),
      );
      await later.closeInbox(b.uid);
      expect(await later.purgeInbox(), isEmpty);
      // 31 days after a was closed: a goes, b (closed 11 days ago) stays
      final end = serviceAt(
        () => DateTime.utc(2026, 11, 1, 9).add(const Duration(days: 31)),
      );
      final dry = await end.purgeInbox(dryRun: true);
      expect(dry.map((i) => i.uid), [a.uid]);
      expect((await end.listInbox(includeClosed: true)), hasLength(3));
      final gone = await end.purgeInbox();
      expect(gone.map((i) => i.uid), [a.uid]);
      final left = await end.listInbox(includeClosed: true);
      expect(left.map((i) => i.uid).toSet(), {b.uid, c.uid});
      // never an open item, however old
      final far = serviceAt(() => DateTime.utc(2030));
      await far.purgeInbox();
      expect((await far.listInbox(includeClosed: true)).single.uid, c.uid);
    });

    test('closing and adding purge old closed items on the way', () async {
      final a = (await svc.addInboxItem('old')).item;
      await svc.closeInbox(a.uid);
      final later = serviceAt(
        () => DateTime.utc(2026, 11, 1, 9).add(const Duration(days: 45)),
      );
      await later.addInboxItem('fresh');
      final all = await later.listInbox(includeClosed: true);
      expect(all.map((i) => i.title), ['fresh']);
    });
  });

  group('cascade on delete', () {
    test('deleting the target deletes its comments and closes inbox', () async {
      final a = await mk(ItemKind.task, 'Doomed');
      final keep = await mk(ItemKind.note, 'Keep');
      await svc.addComment(a, 'c1 @claude', author: 'tm');
      await svc.addComment(a, 'c2', author: 'tm');
      await svc.addComment(keep, 'stays', author: 'tm');
      await svc.addInboxItem('look', recipient: 'tm', from: 'x', target: a);
      await svc.addInboxItem('other', recipient: 'tm', from: 'x', target: keep);
      final dry = await svc.delete(a, dryRun: true);
      expect(dry.changes, contains('delete 2 comment(s)'));
      expect(dry.changes, contains('close 2 inbox item(s)'));
      expect(await svc.listComments(a), hasLength(2), reason: 'dry run');
      final r = await svc.delete(a);
      expect(r.changes, contains('delete 2 comment(s)'));
      expect(
        (await client.listNotes()).where(isCommentNote),
        hasLength(1),
        reason: 'only the one on Keep is left',
      );
      expect((await svc.listComments(keep)).single.body, 'stays');
      final open = await svc.listInbox();
      expect(open.single.title, 'other');
      final all = await svc.listInbox(includeClosed: true);
      expect(all, hasLength(3));
      expect(all.where((i) => i.closed).map((i) => i.targetUid), [a, a]);
    });

    test('deleting an event deletes its comments', () async {
      final e = await mk(ItemKind.event, 'Gone');
      await svc.addComment(e, 'x');
      await svc.delete(e);
      expect((await client.listNotes()).where(isCommentNote), isEmpty);
    });

    test('a delete without comments reports nothing extra', () async {
      final a = await mk(ItemKind.note, 'Plain');
      final r = await svc.delete(a);
      expect(r.changes, ['delete note "Plain"']);
    });

    test('children are adopted, not treated as comments', () async {
      final p = await mk(ItemKind.note, 'Parent');
      final k =
          (await svc.create(ItemKind.note, 'Kid', parent: 'Parent')).item.uid;
      await svc.addComment(p, 'hi');
      await svc.delete(p);
      expect((await svc.get(k)).parentUid, isNull);
    });
  });
}
