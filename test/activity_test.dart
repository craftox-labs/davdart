import 'dart:io';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_history.dart';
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

  group('ItemService activity', () {
    late FakeCalDav fake;
    late MemoryActivityStore store;
    late ItemService svc;
    var t = DateTime.utc(2026, 11, 29, 10);

    setUp(() {
      fake = FakeCalDav();
      store = MemoryActivityStore();
      t = DateTime.utc(2026, 11, 29, 10);
      svc = ItemService(
        CalDavClient(
          collection: FakeCalDav.collection,
          username: 'u',
          password: 'p',
          client: fake.client,
        ),
        activity: store,
        actor: 'tm',
        now: () => t = t.add(const Duration(seconds: 1)),
      );
    });

    Future<String> task(String title) async =>
        (await svc.create(ItemKind.task, title, creator: 'tm')).item.uid;

    test('every write kind records one entry with actor', () async {
      final f = await svc.create(ItemKind.note, 'Folder', folder: true);
      final id = await task('A');
      await svc.setStatus(id, 'doing', writer: 'claude');
      await svc.setDue(id, '2026-12-03');
      await svc.setPriority(id, 1);
      await svc.setTags(id, add: ['x']);
      await svc.update(id, title: 'A2', body: 'text');
      await svc.move(id, f.item.uid);
      await svc.setAssignee(id, 'claude', actor: 'cod');
      await svc.addComment(id, 'hi', author: 'cod');
      final es = await store.read(uid: id, limit: 50);
      final s = [for (final e in es.reversed) e.sentence];
      expect(s, [
        'tm created this task',
        'claude changed status from todo to doing',
        'tm set due to 2026-12-03',
        'tm set priority to 1',
        'tm added tags x',
        'tm renamed this from "A" to "A2" and edited the description of this',
        'tm moved this under "Folder"',
        'cod assigned this to claude',
        'cod commented on this',
      ]);
      expect(es.last.actorKind, 'human');
      await svc.delete(id);
      expect((await store.read(uid: id, limit: 1)).single.sentence,
          'tm deleted this task with 1 comment(s)');
    });

    test('dry run and no-op write nothing', () async {
      final id = await task('A');
      await svc.setStatus(id, 'doing', dryRun: true);
      await svc.setStatus(id, 'todo');
      expect(await store.read(uid: id), hasLength(1));
    });

    test('bulk delete is one line; rank is one line', () async {
      final f = (await svc.create(ItemKind.note, 'F', folder: true)).item.uid;
      for (final n in ['k1', 'k2']) {
        await svc.create(ItemKind.task, n, parent: f);
      }
      await svc.delete(f);
      final es = await store.read(uid: f, limit: 10);
      expect(es.first.sentence,
          'tm deleted this folder and moved 2 child(ren) up');
      expect(es.where((e) => e.action == 'delete'), hasLength(1));
    });

    test('revert restores, conflicts, forces', () async {
      final id = await task('A');
      await svc.setStatus(id, 'doing', writer: 'claude');
      final e = (await store.read(uid: id, limit: 1)).single;
      expect(e.revertable, isTrue);
      final r = await svc.revert(e.id, actor: 'tm');
      expect(r.reverted, isTrue);
      expect((await svc.get(id)).status, 'todo');
      final last = (await store.read(uid: id, limit: 1)).single;
      expect(last.sentence,
          'tm reverted a change: changed status from doing to todo');
      expect(last.revertOf, e.id);

      // moved on: conflict, nothing written
      await svc.setStatus(id, 'doing');
      await svc.setStatus(id, 'blocked');
      final c = await svc.revert(
        (await store.read(uid: id, limit: 50))
            .firstWhere((x) =>
                x.sentence.endsWith('from todo to doing') &&
                x.revertOf == null &&
                x.actor == 'tm')
            .id,
      );
      expect(c.reverted, isFalse);
      expect(c.hasConflict, isTrue);
      expect(c.conflictText, 'changed since: status is now blocked');
      expect((await svc.get(id)).status, 'blocked');
      final f = await svc.revert(c.entry.id, force: true);
      expect(f.reverted, isTrue);
      expect((await svc.get(id)).status, 'todo');
    });

    test('revert body, tags, parent, due, assignee', () async {
      final folder =
          (await svc.create(ItemKind.note, 'F', folder: true)).item.uid;
      final id = await task('A');
      await svc.update(id, body: 'one');
      await svc.update(id, body: 'two');
      await svc.setTags(id, add: ['x', 'y']);
      await svc.move(id, folder);
      await svc.setDue(id, '2026-12-03');
      final es = await store.read(uid: id, limit: 50);
      for (final e in es.where((e) => e.action == 'change')) {
        expect((await svc.revert(e.id, force: true)).reverted, isTrue);
      }
      final d = await svc.get(id);
      expect(d.body, '');
      expect(d.tags.where((x) => !x.startsWith('status-')), isEmpty);
      expect(d.parentUid, isNull);
      expect(d.due, isNull);
    });

    test('deleted, comment entries are not revertable', () async {
      final id = await task('A');
      await svc.addComment(id, 'hi');
      final c = (await store.read(uid: id, limit: 1)).single;
      expect(c.revertable, isFalse);
      expect(() => svc.revert(c.id), throwsA(isA<ItemServiceException>()));
      await svc.delete(id);
      final d = (await store.read(uid: id, limit: 1)).single;
      expect(() => svc.revert(d.id),
          throwsA(predicate((e) => '$e'.contains('deleted item'))));
    });
  });

  group('history file store', () {
    test('round trip through the JSONL history', () async {
      final dir = Directory.systemTemp.createTempSync('act');
      addTearDown(() => dir.deleteSync(recursive: true));
      final s = HistoryActivityStore(HistoryLog('${dir.path}/h.jsonl'),
          collection: '/c/');
      await s.add(_e('change',
          changes: [const ActivityChange('status', 'todo', 'doing')]));
      await s.add(_e('create', actor: 'tm', id: 'y'));
      expect(
          (await s.read(actor: 'tm')).single.sentence, 'tm created this task');
      expect(await s.read(uid: 'u1'), hasLength(2));
      expect(await s.read(uid: 'nope'), isEmpty);
      expect((await s.byId('x'))?.changes.single.newValue, 'doing');
    });
  });
}
