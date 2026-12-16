import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';

Note _n(String uid, {List<String> tags = const [], String? status}) => Note(
      uid: uid,
      summary: uid,
      categories: List.of(tags),
      description: status == null ? '' : 'status: $status\n\nx',
    );

void main() {
  test('isCard and migration candidates', () {
    final notes = [
      _n('work', status: 'todo'),
      _n('ref'),
      _n('done-card', tags: [cardTag], status: 'done'),
      _n('folder', tags: [folderTag], status: 'todo'),
      _n('comment', tags: [commentTag], status: 'todo'),
      _n('inbox', tags: [inboxTag], status: 'todo'),
      _n('view', tags: [viewTag], status: 'todo'),
      _n('tagged', tags: ['status-doing']),
    ];
    expect(isCard(notes[2]), isTrue);
    expect(isCard(notes[0]), isFalse);
    expect(
      cardMigrationCandidates(notes).map((n) => n.uid),
      ['work', 'tagged'],
    );
    expect(applyCardMigration(notes).length, 2);
    expect(isCard(notes[0]), isTrue);
    expect(cardMigrationCandidates(notes), isEmpty);
  });

  test('linked task progress', () {
    Task t(String uid, String? parent, String status) =>
        Task(uid: uid, summary: uid, parentUid: parent, status: status);
    final tasks = [
      t('a', 'c', 'COMPLETED'),
      t('b', 'c', 'NEEDS-ACTION'),
      t('x', 'c', 'CANCELLED'),
      t('o', 'other', 'COMPLETED'),
    ];
    final p = cardTaskProgress('c', tasks);
    expect((p.done, p.total, p.label), (1, 2, '1/2'));
    expect(cardTaskProgress('none', tasks).label, isNull);
  });

  group('service', () {
    late ItemService svc;
    setUp(() {
      svc = ItemService(CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: FakeCalDav().client,
      ));
    });

    test('create card, list filters, convert both ways, migrate', () async {
      final c = await svc.create(ItemKind.note, 'Card', card: true);
      expect(c.item.isCard, isTrue);
      expect(c.item.status, cardDefaultStatus);
      expect(c.item.toJson()['kind'], 'card');
      final plain = await svc.create(ItemKind.note, 'Plain');
      final work = await svc.create(ItemKind.note, 'Work', status: 'doing');
      expect(
          (await svc.list(card: true)).items.map((i) => i.uid), [c.item.uid]);
      final notes = await svc.list(kind: ItemKind.note, card: false);
      expect(notes.items.map((i) => i.uid).toSet(),
          {plain.item.uid, work.item.uid});
      await expectLater(
        svc.create(ItemKind.task, 'T', card: true),
        throwsA(isA<ItemServiceException>()),
      );

      final dry = await svc.migrateCards(dryRun: true);
      expect(dry.map((i) => i.uid), [work.item.uid]);
      expect((await svc.get(work.item.uid)).isCard, isFalse);
      await svc.migrateCards();
      expect((await svc.get(work.item.uid)).isCard, isTrue);

      final up = await svc.convert(plain.item.uid, toCard: true);
      expect(up.item.isCard, isTrue);
      expect(up.item.status, cardDefaultStatus);
      final down = await svc.convert(plain.item.uid, toCard: false);
      expect(down.item.isCard, isFalse);
      expect(down.item.tags, isNot(contains(cardTag)));
      await expectLater(
        svc.setTags(plain.item.uid, add: [cardTag]),
        throwsA(isA<ItemServiceException>()),
      );
    });
  });
}
