import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';

ActivityEntry _e(
  String action, {
  List<ActivityChange> changes = const [],
  String? detail,
  String actor = 'claude',
  String id = 'x',
}) =>
    ActivityEntry(
      id: id,
      time: DateTime.utc(2026, 11, 29),
      actor: actor,
      actorKind: 'agent',
      uid: 'u1',
      itemKind: 'task',
      title: 'Fix login',
      action: action,
      changes: changes,
      detail: detail,
    );

void main() {
  group('sentence builder', () {
    test('field phrases', () {
      expect(
        _e('change', changes: [const ActivityChange('status', 'todo', 'doing')])
            .sentence,
        'claude changed status from todo to doing',
      );
      expect(
        _e('change', actor: 'tm', changes: [
          const ActivityChange('due', null, '20261203'),
        ]).sentence,
        'tm set due to 2026-12-03',
      );
      expect(
        _e('change', actor: 'cod', changes: [
          const ActivityChange('assignee', null, 'claude'),
        ]).sentence,
        'cod assigned this to claude',
      );
      expect(
        _e('change', changes: [const ActivityChange('due', '20261203', null)])
            .sentence,
        'claude cleared due (was 2026-12-03)',
      );
      expect(
        _e('change', changes: [const ActivityChange('tags', 'a', 'a,b')])
            .sentence,
        'claude added tags b',
      );
      expect(
        _e('change', changes: [
          const ActivityChange('status', 'todo', 'doing'),
          const ActivityChange('priority', null, '1'),
        ]).namedSentence,
        'claude changed status from todo to doing on "Fix login" and '
        'set priority to 1 on "Fix login"',
      );
    });

    test('actions', () {
      expect(_e('create').sentence, 'claude created this task');
      expect(_e('create').namedSentence, 'claude created task "Fix login"');
      expect(_e('delete', detail: 'and moved 2 child(ren) up').sentence,
          'claude deleted this task and moved 2 child(ren) up');
      expect(_e('comment').sentence, 'claude commented on this');
      expect(
          _e('bulk', detail: 'moved 3 items').sentence, 'claude moved 3 items');
    });

    test('json round trip', () {
      final a = _e('change', changes: [
        const ActivityChange('parent', 'a', 'b', newLabel: 'Folder B'),
      ]);
      final b = ActivityEntry.fromJson(a.toJson());
      expect(b.sentence, a.sentence);
      expect(b.sentence, 'claude moved this under "Folder B"');
      expect(b.revertable, isTrue);
    });
  });

  test('a parent change with no label keeps the uid for CLI and MCP', () {
    final a = _e('change', changes: [
      const ActivityChange('parent', 'a', 'folder-uid'),
    ]);
    expect(a.sentence, 'claude moved this under folder-uid');
  });

  group('trail lines', () {
    ActivityEntry mk(String id, int min,
            {String title = 'T', String actor = 'tm'}) =>
        ActivityEntry(
          id: id,
          time: DateTime.utc(2026, 11, 29, 10, min),
          actor: actor,
          actorKind: 'human',
          uid: 'u',
          itemKind: 'task',
          title: title,
          action: 'change',
          changes: [ActivityChange('title', 'a|b\\c\nd', title)],
        );

    test('round trip and escaping (bar, backslash, newline, unicode)', () {
      final lines = <String>['X-OTHER:keep'];
      addActivityEntry(lines, mk('e1', 1, title: 'Tåsk | "q" \\ end\nline'));
      expect(lines.first, 'X-OTHER:keep');
      expect(lines.last, isNot(contains('\n')));
      final e = activityOf(lines, 'u').single;
      expect(e.changes.single.oldValue, 'a|b\\c\nd');
      expect(e.changes.single.newValue, 'Tåsk | "q" \\ end\nline');
      expect(e.actor, 'tm');
      expect(e.sentence, startsWith('tm renamed this from'));
    });

    test('cap keeps the newest 20, oldest dropped', () {
      final lines = <String>[];
      for (var i = 0; i < 25; i++) {
        addActivityEntry(lines, mk('e${i.toString().padLeft(2, '0')}', i));
      }
      final es = activityOf(lines, 'u');
      expect(es, hasLength(activityTrailCap));
      expect(es.first.id, 'e05');
      expect(es.last.id, 'e24');
    });

    test('merge: two devices adding entries keep both, capped, no dupes', () {
      final local = <String>[];
      final remote = <String>[];
      for (var i = 0; i < 12; i++) {
        addActivityEntry(local, mk('c$i', i));
        addActivityEntry(remote, mk('r$i', i, actor: 'claude'));
      }
      addActivityEntry(remote, mk('c0', 0)); // same id on both sides
      final merged = <String>[];
      mergeActivityLines(merged, local, remote);
      final es = activityOf(merged, 'u');
      expect(es, hasLength(20));
      expect(es.map((e) => e.id).toSet(), hasLength(20));
      expect(es.where((e) => e.actor == 'claude'), isNotEmpty);
      expect(es.where((e) => e.actor == 'tm'), isNotEmpty);
      // small case: both kept
      final l2 = <String>[], r2 = <String>[];
      addActivityEntry(l2, mk('a', 1));
      addActivityEntry(r2, mk('b', 2, actor: 'cod'));
      final m2 = <String>[];
      mergeActivityLines(m2, l2, r2);
      expect(activityOf(m2, 'u').map((e) => e.id), ['a', 'b']);
    });

    test('sync merge of a note keeps both sides trails', () {
      Note n(String id, int min, String actor, {String title = 'N'}) {
        final x = Note(uid: 'u', summary: title);
        addActivityEntry(x.extraLines, mk(id, min, actor: actor));
        return x;
      }

      final base = Note(uid: 'u', summary: 'N');
      final local = n('l1', 1, 'tm', title: 'N');
      final remote = n('r1', 2, 'claude', title: 'N2');
      final r = mergeNotes(base, local, remote);
      expect(activityOf(r.note.extraLines, 'u').map((e) => e.id), ['l1', 'r1']);
    });
  });

  group('merge keeps other extra lines', () {
    ActivityEntry mk(String id, int min, String actor) => ActivityEntry(
          id: id,
          time: DateTime.utc(2026, 11, 29, 10, min),
          actor: actor,
          actorKind: 'human',
          uid: 'u',
          itemKind: 'note',
          title: 'N',
          action: 'change',
          changes: const [ActivityChange('status', 'a', 'b')],
        );

    // base has an assignee and a creator; one side changes the assignee
    // (and adds an entry), the other only adds an entry. Either side may win.
    for (final localWins in [true, false]) {
      test(
          'assignee survives an activity-only change on the other side '
          '(${localWins ? 'local' : 'remote'} newer)', () {
        final t0 = DateTime.utc(2026, 11, 29, 9);
        Note mkNote(DateTime at) => Note(
              uid: 'u',
              summary: 'N',
              lastModified: at,
            );
        final base = mkNote(t0);
        setAssigneeLine(base.extraLines, 'claude');
        stampCreator(base.extraLines, 'tm', 'human');
        final assignSide = base.copyWith(
            lastModified: t0.add(Duration(minutes: localWins ? 5 : 1)));
        setAssigneeLine(assignSide.extraLines, 'cod');
        addActivityEntry(assignSide.extraLines, mk('a1', 1, 'tm'));
        final activitySide = base.copyWith(
            lastModified: t0.add(Duration(minutes: localWins ? 1 : 5)));
        addActivityEntry(activitySide.extraLines, mk('b1', 2, 'claude'));
        final r = localWins
            ? mergeNotes(base, assignSide, activitySide)
            : mergeNotes(base, activitySide, assignSide);
        expect(assigneeOf(r.note.extraLines), 'cod');
        expect(creatorOf(r.note.extraLines), 'tm');
        expect(activityOf(r.note.extraLines, 'u').map((e) => e.id).toSet(),
            {'a1', 'b1'});
        // and with the sides swapped between local and remote
        final r2 = localWins
            ? mergeNotes(base, activitySide, assignSide)
            : mergeNotes(base, assignSide, activitySide);
        expect(assigneeOf(r2.note.extraLines), 'cod');
        expect(r2.conflicts, isEmpty);
      });
    }

    test('tasks and events too', () {
      final t0 = DateTime.utc(2026, 11, 29, 9);
      final bt = Task(uid: 'u', summary: 'T', lastModified: t0);
      setAssigneeLine(bt.extraLines, 'claude');
      final a = bt.copyWith(lastModified: t0.add(const Duration(minutes: 3)));
      setAssigneeLine(a.extraLines, 'cod');
      addActivityEntry(a.extraLines, mk('a1', 1, 'tm'));
      final b = bt.copyWith(lastModified: t0.add(const Duration(minutes: 1)));
      addActivityEntry(b.extraLines, mk('b1', 2, 'claude'));
      for (final r in [mergeTasks(bt, a, b), mergeTasks(bt, b, a)]) {
        expect(assigneeOf(r.task.extraLines), 'cod');
        expect(activityOf(r.task.extraLines, 'u'), hasLength(2));
      }
      final be = Event(
          uid: 'u',
          summary: 'E',
          dtstart: const ICalDate('20261201', ';VALUE=DATE'),
          lastModified: t0);
      setAssigneeLine(be.extraLines, 'claude');
      final ea = be.copyWith(lastModified: t0.add(const Duration(minutes: 3)));
      setAssigneeLine(ea.extraLines, 'cod');
      addActivityEntry(ea.extraLines, mk('a1', 1, 'tm'));
      final eb = be.copyWith(lastModified: t0.add(const Duration(minutes: 1)));
      addActivityEntry(eb.extraLines, mk('b1', 2, 'claude'));
      for (final r in [mergeEvents(be, ea, eb), mergeEvents(be, eb, ea)]) {
        expect(assigneeOf(r.event.extraLines), 'cod');
        expect(activityOf(r.event.extraLines, 'u'), hasLength(2));
      }
    });

    test('both sides add entries and the cap holds', () {
      final t0 = DateTime.utc(2026, 11, 29, 9);
      final base = Note(uid: 'u', summary: 'N', lastModified: t0);
      final l = base.copyWith(lastModified: t0.add(const Duration(minutes: 9)));
      final r = base.copyWith(lastModified: t0.add(const Duration(minutes: 8)));
      for (var i = 0; i < 15; i++) {
        addActivityEntry(l.extraLines, mk('l$i', i, 'tm'));
        addActivityEntry(r.extraLines, mk('r$i', i, 'claude'));
      }
      final m = mergeNotes(base, l, r).note;
      final es = activityOf(m.extraLines, 'u');
      expect(es, hasLength(activityTrailCap));
      expect(es.map((e) => e.id).toSet(), hasLength(activityTrailCap));
    });

    test('clock skew: the device keeps its own newest entries', () {
      // The other device's clock runs a day ahead and filled the trail.
      final remote = <String>[];
      for (var i = 0; i < 20; i++) {
        addActivityEntry(
          remote,
          ActivityEntry(
            id: 'r$i',
            time: DateTime.utc(2026, 11, 30, 10, i),
            actor: 'claude',
            actorKind: 'agent',
            uid: 'u',
            itemKind: 'note',
            title: 'N',
            action: 'change',
            changes: const [ActivityChange('status', 'a', 'b')],
          ),
        );
      }
      // This device (clock behind) adds an entry on a copy of that trail.
      final local = List<String>.of(remote);
      addActivityEntry(local, mk('mine', 1, 'tm'));
      expect(activityOf(local, 'u').map((e) => e.id), contains('mine'));
      expect(activityOf(local, 'u'), hasLength(20));
      // Merging with the remote trail keeps the local entries too: the
      // rule is oldest-first by (time, id), except this device's entries
      // (local on a merge) are never the ones dropped.
      final merged = <String>[];
      mergeActivityLines(merged, local, remote);
      expect(activityOf(merged, 'u').map((e) => e.id), contains('mine'));
      expect(activityOf(merged, 'u'), hasLength(20));
    });
  });

  group('ItemService trail on the item', () {
    late FakeCalDav fake;
    late ItemService svc;
    var t = DateTime.utc(2026, 11, 29, 10);

    setUp(() {
      fake = FakeCalDav();
      t = DateTime.utc(2026, 11, 29, 10);
      svc = ItemService(
        CalDavClient(
          collection: FakeCalDav.collection,
          username: 'u',
          password: 'p',
          client: fake.client,
        ),
        actor: 'tm',
        now: () => t = t.add(const Duration(seconds: 1)),
      );
    });

    Future<String> task(String title) async =>
        (await svc.create(ItemKind.task, title, creator: 'tm')).item.uid;

    Future<List<ActivityEntry>> hist(String uid) =>
        svc.history(uid: uid, limit: 50);

    test('every write kind adds one entry, written with the item', () async {
      final f = await svc.create(ItemKind.note, 'Folder', folder: true);
      final id = await task('A');
      await svc.setStatus(id, 'doing', writer: 'claude');
      await svc.setDue(id, '2026-12-03');
      await svc.setPriority(id, 1);
      await svc.setTags(id, add: ['x']);
      await svc.update(id, title: 'A2', body: 'text');
      await svc.move(id, f.item.uid);
      await svc.setAssignee(id, 'claude', actor: 'cod');
      final s = [for (final e in (await hist(id)).reversed) e.sentence];
      expect(s, [
        'tm created this task',
        'claude changed status from todo to doing',
        'tm set due to 2026-12-03',
        'tm set priority to 1',
        'tm added tags x',
        'tm renamed this from "A" to "A2" and edited the description of this',
        'tm moved this under "Folder"',
        'cod assigned this to claude',
      ]);
      // it is on the item (same resource), so any client sees it
      final ics = fake.ics.values.firstWhere((v) => v.contains('SUMMARY:A2'));
      expect(ics, contains('X-DAVDART-ACTIVITY:'));
      expect(RegExp('X-DAVDART-ACTIVITY').allMatches(ics).length, 8);
      expect((await hist(id)).first.actorKind, 'human');
    });

    test('odd characters survive the iCalendar round trip', () async {
      final id = await task('A');
      final odd = 'Ünï | "q" \\ ; , end ${'x' * 120}';
      await svc.update(id, title: odd);
      final e = (await hist(id)).first;
      expect(e.changes.single.newValue, odd);
      expect(e.sentence, contains(odd));
    });

    test('dry run and no-op write nothing', () async {
      final id = await task('A');
      await svc.setStatus(id, 'doing', dryRun: true);
      await svc.setStatus(id, 'todo');
      expect(await hist(id), hasLength(1));
    });

    test('a repair on a repeat assignee writes no entry', () async {
      final id = await task('A');
      await svc.setAssignee(id, 'claude', actor: 'cod');
      expect(await hist(id), hasLength(2));
      // A lost close leaves an item open; the same name again repairs it.
      final stale = await svc.addInboxItem(
        'Stale',
        recipient: 'claude',
        from: 'tm',
        reason: InboxReason.assigned,
        target: id,
      );
      final r = await svc.setAssignee(id, 'claude', actor: 'cod');
      expect(r.changes, isEmpty);
      expect(r.inboxClosed.single.uid, stale.item.uid);
      expect(await hist(id), hasLength(2));
      // update with the same assignee runs the same plan and stays flat.
      await svc.update(id, assignee: 'claude', actor: 'cod');
      expect(await hist(id), hasLength(2));
      // The closed reminder carries no trail of its own either.
      final ics = fake.ics.values.firstWhere(
        (v) => v.contains('SUMMARY:Stale'),
        orElse: () => '',
      );
      expect(ics, isNotEmpty);
      expect(ics, isNot(contains('X-DAVDART-ACTIVITY')));
    });

    test('history filters by actor and limit across items', () async {
      final a = await task('A');
      final b = await task('B');
      await svc.setStatus(a, 'doing', writer: 'claude');
      await svc.setStatus(b, 'doing', writer: 'claude');
      expect((await svc.history(actor: 'claude')).length, 2);
      expect((await svc.history(limit: 1)).length, 1);
      expect((await svc.history(uid: a, actor: 'claude')).length, 1);
    });

    test('revert restores, conflicts, forces', () async {
      final id = await task('A');
      await svc.setStatus(id, 'doing', writer: 'claude');
      final e = (await hist(id)).first;
      expect(e.revertable, isTrue);
      final r = await svc.revert(e.id, actor: 'tm');
      expect(r.reverted, isTrue);
      expect((await svc.get(id)).status, 'todo');
      final last = (await hist(id)).first;
      expect(last.sentence,
          'tm reverted a change: changed status from doing to todo');
      expect(last.revertOf, e.id);

      await svc.setStatus(id, 'doing');
      await svc.setStatus(id, 'blocked');
      final old = (await hist(id)).firstWhere(
        (x) => x.sentence.endsWith('from todo to doing') && x.revertOf == null,
      );
      final c = await svc.revert(old.id);
      expect(c.reverted, isFalse);
      expect(c.conflictText, 'changed since: status is now blocked');
      expect((await svc.get(id)).status, 'blocked');
      expect((await svc.revert(old.id, force: true)).reverted, isTrue);
      expect((await svc.get(id)).status, 'todo');
    });

    test('revert body, tags, parent, due', () async {
      final folder =
          (await svc.create(ItemKind.note, 'F', folder: true)).item.uid;
      final id = await task('A');
      await svc.update(id, body: 'one');
      await svc.update(id, body: 'two');
      await svc.setTags(id, add: ['x', 'y']);
      await svc.move(id, folder);
      await svc.setDue(id, '2026-12-03');
      for (final e in (await hist(id)).where((e) => e.action == 'change')) {
        expect((await svc.revert(e.id, force: true)).reverted, isTrue);
      }
      final d = await svc.get(id);
      expect(d.body, '');
      expect(d.tags.where((x) => !x.startsWith('status-')), isEmpty);
      expect(d.parentUid, isNull);
      expect(d.due, isNull);
    });

    test('revert of an assignee re-syncs the inbox like an assign', () async {
      final id =
          (await svc.create(ItemKind.task, 'A', assignee: 'claude')).item.uid;
      await svc.setAssignee(id, 'cod');
      expect((await svc.listInbox(recipient: 'cod')), hasLength(1));
      expect((await svc.listInbox(recipient: 'claude')), isEmpty,
          reason: 'closed on reassignment');
      final e = (await hist(id)).first;
      expect((await svc.revert(e.id)).reverted, isTrue);
      expect((await svc.get(id)).assignee, 'claude');
      expect(await svc.listInbox(recipient: 'cod'), isEmpty);
      expect(await svc.listInbox(recipient: 'claude'), hasLength(1));
    });

    test('revert of a task start works', () async {
      final id = (await svc.create(ItemKind.task, 'A')).item.uid;
      final task = await svc.get(id);
      expect(task.start, isNull);
      final key = fake.ics.keys.single;
      fake.ics[key] = fake.ics[key]!
          .replaceFirst('END:VTODO', 'DTSTART:20261201T090000Z\r\nEND:VTODO');
      final ev = await svc.setStatus(id, 'doing');
      expect(ev.changes, isNotEmpty);
      // record a start change by editing it through the stamper path
      final e = ActivityEntry(
        id: 'z',
        time: DateTime.utc(2026, 11, 29),
        actor: 'tm',
        actorKind: 'human',
        uid: id,
        itemKind: 'task',
        title: 'A',
        action: 'change',
        changes: const [
          ActivityChange('start', '20261120T080000Z', '20261201T090000Z')
        ],
      );
      final raw = Task(
          uid: 'x', summary: 'x', dtstart: const ICalDate('20261201T090000Z'));
      restoreActivityField(raw, 'start', e.changes.single.oldValue);
      expect(raw.dtstart?.value, '20261120T080000Z');
    });

    test('a long value is clipped and not revertable, with a reason', () async {
      final id = await task('A');
      await svc.update(id, body: 'x' * 1500);
      final e = (await hist(id)).first;
      expect(e.revertable, isFalse);
      expect(e.notRevertableReason, 'too long to revert here');
      final c = e.changes.single;
      expect(c.newValue!.length, activityValueMax);
      expect(c.newLength, 1500);
      expect(c.newHash, hasLength(8));
      expect(
          RegExp('X-DAVDART-ACTIVITY[^\\r\\n]*')
              .allMatches(fake.ics.values.single)
              .every((m) => m.group(0)!.length < 900),
          isTrue);
      expect(() => svc.revert(e.id), throwsA(isA<ItemServiceException>()));
    });

    test('create entries are not revertable; deleted item has no trail',
        () async {
      final id = await task('A');
      final c = (await hist(id)).single;
      expect(c.revertable, isFalse);
      await svc.delete(id);
      expect(await hist(id), isEmpty);
      expect(() => svc.revert(c.id), throwsA(isA<ItemServiceException>()));
    });

    test('event start with TZID: revert restores the full TZID date', () async {
      final ev =
          await svc.create(ItemKind.event, 'Meet', start: '2026-12-01T09:00');
      final uid = ev.item.uid;
      final key = fake.ics.keys.single;
      fake.ics[key] = fake.ics[key]!.replaceAll(
        RegExp(r'DTSTART[^\r\n]*:20261201T090000'),
        'DTSTART;TZID=Asia/Bangkok:20261201T090000',
      );
      await svc.update(uid, start: '2026-12-02T10:00');
      final e = (await hist(uid)).first;
      expect(e.changes.single.oldValue, '20261201T090000;TZID=Asia/Bangkok');
      expect(e.sentence, contains('from 2026-12-01 09:00'));
      expect((await svc.revert(e.id)).reverted, isTrue);
      expect(
          fake.ics[key], contains('DTSTART;TZID=Asia/Bangkok:20261201T090000'));
    });
  });
}
