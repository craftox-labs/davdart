import 'package:davdart/davdart.dart';
import 'package:davdart/src/extra_lines.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';

void main() {
  late FakeCalDav fake;
  late CalDavClient client;
  late ItemService svc;
  var clock = DateTime.utc(2026, 11, 1, 9);
  DateTime tick() => clock = clock.add(const Duration(minutes: 1));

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

  Future<void> put(String uid, String title, List<String> cats,
      [String? parent]) async {
    await client.putNote(
      Note(
        uid: uid,
        summary: title,
        categories: cats,
        parentUid: parent,
        created: tick(),
        lastModified: tick(),
      ),
      touch: false,
    );
  }

  setUp(() async {
    await put('pc', 'Projects', [folderTag, projectsTag]);
    await put('p1', 'Alpha', [folderTag], 'pc');
    await put('p2', 'Beta', [folderTag], 'pc');
    await put('plain', 'Plain folder', [folderTag]);
  });

  test('add with a project by title or uid, stored and round-tripped',
      () async {
    final a = (await svc.addInboxItem('one', project: 'alpha')).item;
    expect(a.projectUid, 'p1');
    final b = (await svc.addInboxItem('two', project: 'p2')).item;
    expect(b.projectUid, 'p2');
    final raw = fake.ics.values.firstWhere((t) => t.contains('SUMMARY:one'));
    expect(raw, contains('X-DAVDART-PROJECT:p1'));
    final back = InboxItem.fromNote(parseNote(raw));
    expect(back.projectUid, 'p1');
    expect(back.toJson()['project'], 'p1');
  });

  test('only project folders are accepted', () async {
    await expectLater(
      svc.addInboxItem('x', project: 'Plain folder'),
      throwsA(isA<ItemServiceException>()),
    );
    await expectLater(
      svc.addInboxItem('x', project: 'Projects'),
      throwsA(isA<ItemServiceException>()),
    );
    expect(await svc.listInbox(), isEmpty);
  });

  test('assign, reassign, unassign; dry run changes nothing', () async {
    final i = (await svc.addInboxItem('one')).item;
    expect(i.projectUid, isNull);
    final dry = await svc.assignInbox(i.uid, project: 'Alpha', dryRun: true);
    expect(dry.item.projectUid, 'p1');
    expect((await svc.listInbox()).single.projectUid, isNull);
    expect(
        (await svc.assignInbox(i.uid, project: 'Alpha')).item.projectUid, 'p1');
    expect(
        (await svc.assignInbox(i.uid, project: 'Beta')).item.projectUid, 'p2');
    final u = await svc.assignInbox(i.uid);
    expect(u.action, 'unassign');
    expect(u.item.projectUid, isNull);
    expect((await svc.listInbox()).single.projectUid, isNull);
    await expectLater(
      svc.assignInbox(i.uid, project: 'nope'),
      throwsA(isA<ItemServiceException>()),
    );
  });

  test('the project survives close and reopen', () async {
    final i = (await svc.addInboxItem('one', project: 'Alpha')).item;
    await svc.closeInbox(i.uid);
    await svc.reopenInbox(i.uid);
    expect((await svc.listInbox()).single.projectUid, 'p1');
  });

  test('merge keeps a project assignment made next to a close', () {
    final base = buildInboxNote(
      uid: 'i',
      title: 't',
      body: '',
      recipient: 'tm',
      from: 'tm',
      reason: InboxReason.captured,
      now: DateTime.utc(2026, 11, 1),
    );
    final mine = base.copyWith(status: 'FINAL');
    final theirs = base.copyWith();
    setExtraValue(theirs.extraLines, inboxProjectProperty, 'p1');
    final m = mergeNotes(base, mine, theirs).note;
    final i = InboxItem.fromNote(m);
    expect(i.closed, isTrue);
    expect(i.projectUid, 'p1');
  });

  test('deleting a project unassigns its inbox items, open and closed',
      () async {
    final a = (await svc.addInboxItem('one', project: 'Alpha')).item;
    final b = (await svc.addInboxItem('two', project: 'Beta')).item;
    await svc.closeInbox(a.uid);
    final r = await svc.delete('p1', adoptChildren: false);
    expect(r.changes.join(' '), contains('unassign 1 inbox'));
    final all = {
      for (final i in await svc.listInbox(includeClosed: true)) i.uid: i,
    };
    expect(all[a.uid]!.projectUid, isNull);
    expect(all[a.uid]!.closed, isTrue);
    expect(all[b.uid]!.projectUid, 'p2');
  });
}
