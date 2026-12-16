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

    test('a status header in an updated body makes a note a card', () async {
      final plain = await svc.create(ItemKind.note, 'P', body: 'text');
      final up = await svc.update(plain.item.uid, body: 'status: doing\n\nt2');
      expect(up.item.isCard, isTrue);
      expect(up.item.status, 'doing');
      expect(up.item.tags, contains('status-doing'));
      // A body without the header keeps the card's status.
      final again = await svc.update(plain.item.uid, body: 'only text');
      expect(again.item.isCard, isTrue);
      expect(again.item.status, 'doing');
    });

    test('an unknown status header does not make a card', () async {
      final plain = await svc.create(ItemKind.note, 'Q', body: 'text');
      final up = await svc.update(plain.item.uid, body: 'status: bogus\n\nt');
      expect(up.item.isCard, isFalse);
      expect(up.item.tags, isNot(contains('status-bogus')));
    });

    test('create card, list filters, convert both ways, migrate', () async {
      final c = await svc.create(ItemKind.note, 'Card', card: true);
      expect(c.item.isCard, isTrue);
      expect(c.item.status, cardDefaultStatus);
      expect(c.item.toJson()['kind'], 'card');
      final plain = await svc.create(ItemKind.note, 'Plain');
      // A status makes a note a card.
      final auto = await svc.create(ItemKind.note, 'Auto', status: 'doing');
      expect(auto.item.isCard, isTrue);
      final set = await svc.setStatus(plain.item.uid, 'todo');
      expect(set.changes, contains('kind: note -> card'));
      expect((await svc.get(plain.item.uid)).isCard, isTrue);
      // A card's status cannot be cleared; convert to note clears it.
      await expectLater(
        svc.setStatus(plain.item.uid, null),
        throwsA(isA<ItemServiceException>()),
      );
      final down0 = await svc.convert(plain.item.uid, toCard: false);
      expect(down0.item.status, isNull);
      expect(down0.item.isCard, isFalse);
      expect((await svc.cardCandidates()), isEmpty);
      expect((await svc.list(card: true)).items.length, 2);
      expect(
          (await svc.list(kind: ItemKind.note, card: false))
              .items
              .map((i) => i.uid),
          [plain.item.uid]);
      await expectLater(
        svc.create(ItemKind.task, 'T', card: true),
        throwsA(isA<ItemServiceException>()),
      );

      // A legacy status note (no tag) is a migration candidate.
      await svc.client.putNote(
          Note(uid: 'old', summary: 'Old', description: 'status: doing\n\nx'));
      final dry = await svc.migrateCards(dryRun: true);
      expect(dry.map((i) => i.uid), ['old']);
      expect((await svc.get('old')).isCard, isFalse);
      await svc.migrateCards();
      expect((await svc.get('old')).isCard, isTrue);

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
