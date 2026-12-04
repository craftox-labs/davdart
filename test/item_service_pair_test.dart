import 'package:davdart/davdart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';

/// Routes the journal to [journal] and `/dav/cal/` to [calendar], rewriting
/// the fake's `/dav/c/` hrefs so each client sees its own collection.
http.Client _paired(FakeCalDav journal, FakeCalDav calendar) =>
    MockClient((r) async {
      if (r.url.path.startsWith('/dav/cal/')) {
        final res = await calendar.respond(r);
        return http.Response(
          res.body.replaceAll('/dav/c/', '/dav/cal/'),
          res.statusCode,
          headers: res.headers,
        );
      }
      return journal.respond(r);
    });

void main() {
  late FakeCalDav journal, calendar;
  late CalDavClient journalClient, calendarClient;
  late ItemService svc;

  setUp(() {
    journal = FakeCalDav();
    calendar = FakeCalDav();
    final http = _paired(journal, calendar);
    journalClient = CalDavClient(
      collection: FakeCalDav.collection,
      username: 'u',
      password: 'p',
      client: http,
    );
    calendarClient = CalDavClient(
      collection: Uri.parse('https://fake.test/dav/cal'),
      username: 'u',
      password: 'p',
      client: http,
    );
    svc = ItemService(
      journalClient,
      calendarClient: calendarClient,
      now: () => DateTime.utc(2026, 12, 4),
    );
  });

  Future<String> mk(
    ItemKind kind,
    String title, {
    String? parent,
    List<String> tags = const [],
    bool folder = false,
  }) async {
    final r = await svc.create(kind, title,
        parent: parent,
        tags: tags,
        folder: folder,
        start: kind == ItemKind.event ? '2026-12-04' : null);
    return r.item.uid;
  }

  test('notes stay on the journal; tasks and events use the calendar',
      () async {
    final n = await mk(ItemKind.note, 'Note');
    final t = await mk(ItemKind.task, 'Task');
    final ev = await mk(ItemKind.event, 'Event');
    expect(journal.ics.keys, [n.icsName]);
    expect(calendar.ics.keys, [t.icsName, ev.icsName]);
    final page = await svc.list();
    expect(page.items.map((i) => i.kind).toSet(), {
      ItemKind.note,
      ItemKind.task,
      ItemKind.event,
    });
    expect((await svc.get(t)).href, startsWith('/dav/cal/'));
    expect((await svc.get(n)).href, startsWith('/dav/c/'));
    expect((await svc.list(kind: ItemKind.task)).total, 1);
  });

  test('edits and conflict retries go to the client that holds the item',
      () async {
    final n = await mk(ItemKind.note, 'Note');
    final t = await mk(ItemKind.task, 'Task');
    journal.log.clear();
    calendar.log.clear();
    await svc.update(n, title: 'Note 2');
    expect(journal.log, contains('PUT ${n.icsName}'));
    expect(calendar.log.where((l) => l.startsWith('PUT')), isEmpty);

    // Another writer lands between the listing and the PUT on the calendar.
    final paired = _paired(journal, calendar);
    var fired = false;
    final hooked = MockClient((req) async {
      if (!fired &&
          req.method == 'PUT' &&
          req.url.path.startsWith('/dav/cal/')) {
        fired = true;
        calendar.external(
          t.icsName,
          serializeTask(Task(
            uid: t,
            summary: 'Task elsewhere',
            dtstamp: DateTime.utc(2026, 12, 1),
          )),
        );
      }
      final again = http.Request(req.method, req.url)..body = req.body;
      again.headers.addAll(req.headers);
      return http.Response.fromStream(await paired.send(again));
    });
    final conflicted = ItemService(
      CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: hooked,
      ),
      calendarClient: CalDavClient(
        collection: Uri.parse('https://fake.test/dav/cal'),
        username: 'u',
        password: 'p',
        client: hooked,
      ),
    );
    journal.log.clear();
    calendar.log.clear();
    final r = await conflicted.update(t, body: 'merged body');
    expect(r.item.body, 'merged body');
    expect(calendar.log.where((l) => l == 'PUT ${t.icsName}'), hasLength(2));
    expect(journal.log.where((l) => l.startsWith('PUT')), isEmpty);
  });

  test('parent links and project assignment cross the two collections',
      () async {
    final container =
        await mk(ItemKind.note, 'Projects', folder: true, tags: [projectsTag]);
    final project =
        await mk(ItemKind.note, 'P', parent: container, folder: true);
    final t = await mk(ItemKind.task, 'T', parent: project);
    final r = await svc.setAssignee(t, 'bob', writer: 'tm');
    expect(r.inbox.single.projectUid, project);
    expect((await svc.get(t)).parentUid, project);
    expect((await svc.move(t, project)).item.uid, t);

    final c = await svc.addComment(t, 'hello', author: 'alice');
    expect((await svc.getThread(t)).comments.single.uid, c.comment.uid);
    expect(journal.ics.keys, contains(c.comment.uid.icsName));
    expect(calendar.ics.keys, isNot(contains(c.comment.uid.icsName)));
  });

  test('delete removes a calendar task and its journal comments', () async {
    final t = await mk(ItemKind.task, 'T');
    await svc.addComment(t, 'hello', author: 'alice');
    final r = await svc.delete(t);
    expect(r.item.uid, t);
    expect(calendar.ics, isEmpty);
    expect(journal.ics.keys, isEmpty);
    expect(r.changes, contains('delete 1 comment(s)'));
  });

  test('legacy service still uses one client for every kind', () async {
    final legacy = ItemService(journalClient);
    final t = (await legacy.create(ItemKind.task, 'T')).item.uid;
    final e = (await legacy.create(ItemKind.event, 'E', start: '2026-12-04'))
        .item
        .uid;
    expect(journal.ics.keys, containsAll([t.icsName, e.icsName]));
    expect(calendar.ics, isEmpty);
  });
}

extension on String {
  String get icsName => '$this.ics';
}
