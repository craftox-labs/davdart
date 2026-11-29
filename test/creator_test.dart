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
  final t0 = DateTime.utc(2026, 11, 29, 1);
  final t1 = DateTime.utc(2026, 11, 29, 2);

  group('creator lines', () {
    test('stamp, read and compare against the viewer', () {
      final l = <String>[];
      expect(creatorOf(l), isNull);
      expect(createdByOther(l, 'tm'), isFalse);
      stampCreator(l, ' @Claude ', 'agent');
      expect(creatorOf(l), 'claude');
      expect(creatorKindOf(l), 'agent');
      expect(createdByOther(l, 'tm'), isTrue);
      // An agent with the viewer's own name is still not the viewer.
      final a = <String>[];
      stampCreator(a, 'tm', 'agent');
      expect(createdByOther(a, 'tm'), isTrue);
      final h = <String>[];
      stampCreator(h, 'tm', 'human');
      expect(createdByOther(h, 'tm'), isFalse);
      expect(createdByOther(h, 'ann'), isTrue);
      // A bad kind falls back to human, an empty name stamps nothing.
      final b = <String>[];
      stampCreator(b, 'x', 'robot');
      expect(creatorKindOf(b), 'human');
      final e = <String>[];
      stampCreator(e, '  ', 'agent');
      expect(e, isEmpty);
    });

    test('survives an ical round trip for note, task and event', () {
      final n = Note(uid: 'n', summary: 'N', created: t0, lastModified: t0);
      stampCreator(n.extraLines, 'claude', 'agent');
      final n2 = parseNote(serializeNote(n));
      expect(creatorOf(n2.extraLines), 'claude');
      expect(creatorKindOf(n2.extraLines), 'agent');

      final t = Task(uid: 't', summary: 'T', created: t0, lastModified: t0);
      stampCreator(t.extraLines, 'claude', 'agent');
      expect(creatorOf(parseTask(serializeTask(t)).extraLines), 'claude');

      final e = Event(
        uid: 'e',
        summary: 'E',
        dtstart: ICalDate.utc(t0),
        created: t0,
        lastModified: t0,
      );
      stampCreator(e.extraLines, 'claude', 'agent');
      final e2 = parseEvent(serializeEvent(e));
      expect(creatorKindOf(e2.extraLines), 'agent');
    });

    test('a server copy with the lines and foreign properties round trips', () {
      const raw = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//x//EN\r\n'
          'BEGIN:VJOURNAL\r\nUID:u1\r\nSUMMARY:S\r\n'
          'X-DAVDART-CREATOR:claude\r\nX-DAVDART-CREATOR-KIND:agent\r\n'
          'X-OTHER:keep\r\nEND:VJOURNAL\r\nEND:VCALENDAR\r\n';
      final n = parseNote(raw);
      expect(creatorOf(n.extraLines), 'claude');
      final again = parseNote(serializeNote(n));
      expect(creatorKindOf(again.extraLines), 'agent');
      expect(again.extraLines.any((l) => l.startsWith('X-OTHER')), isTrue);
    });

    test('three-way merge keeps the creator while the other side edits', () {
      Note mk(String body, DateTime at) {
        final n = Note(
            uid: 'n',
            summary: 'N',
            description: body,
            created: t0,
            lastModified: at);
        stampCreator(n.extraLines, 'claude', 'agent');
        return n;
      }

      final base = mk('a', t0);
      final local = mk('b', t1);
      final remote = mk('a', t1)..summary = 'N2';
      final m = mergeNotes(base, local, remote);
      expect(m.note.description, 'b');
      expect(m.note.summary, 'N2');
      expect(creatorOf(m.note.extraLines), 'claude');

      final tb = Task(uid: 't', summary: 'T', created: t0, lastModified: t0);
      stampCreator(tb.extraLines, 'claude', 'agent');
      final tl = tb.copyWith(summary: 'T2', lastModified: t1);
      final tm = mergeTasks(tb, tl, tb);
      expect(tm.task.summary, 'T2');
      expect(creatorKindOf(tm.task.extraLines), 'agent');
    });
  });

  group('create paths', () {
    late FakeCalDav fake;
    late ItemService items;
    late StringBuffer out, err;

    setUp(() {
      fake = FakeCalDav();
      out = StringBuffer();
      err = StringBuffer();
      items = ItemService(CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: withHome(fake),
      ));
    });

    Future<Map<String, dynamic>> cli(List<String> args,
        {Map<String, String> env = const {}}) async {
      out.clear();
      expect(
        await runCli(
          [...args, '--json'],
          config: {
            'url': FakeCalDav.collection.toString(),
            'user': 'u',
            'password': 'p',
          },
          env: env,
          out: out,
          err: err,
          readStdin: () async => '',
          httpClient: fake.client,
        ),
        0,
        reason: '$err',
      );
      return jsonDecode(out.toString()) as Map<String, dynamic>;
    }

    // The raw stored text of the one created item.
    String stored() => fake.ics.values.last;

    test('service: no creator leaves the item without the lines', () async {
      await items.create(ItemKind.note, 'plain');
      expect(stored(), isNot(contains('X-DAVDART-CREATOR')));
    });

    test('service: creator and kind are written for all three kinds', () async {
      await items.create(ItemKind.note, 'n',
          creator: 'claude', creatorKind: 'agent');
      expect(creatorOf(parseNote(stored()).extraLines), 'claude');
      await items.create(ItemKind.task, 't', creator: 'ann');
      expect(creatorKindOf(parseTask(stored()).extraLines), 'human');
      await items.create(ItemKind.event, 'e',
          start: '2026-12-01T10:00:00Z', creator: 'bot', creatorKind: 'agent');
      expect(creatorKindOf(parseEvent(stored()).extraLines), 'agent');
    });

    test('cli: --as names the creator, --agent marks the kind', () async {
      await cli(['create', 'A', '--kind', 'note', '--as', 'Claude', '--agent']);
      var n = parseNote(stored());
      expect(creatorOf(n.extraLines), 'claude');
      expect(creatorKindOf(n.extraLines), 'agent');
      await cli(['task', 'B'], env: {'DAVDART_ACTOR': 'cod'});
      final t = parseTask(stored());
      expect(creatorOf(t.extraLines), 'cod');
      expect(creatorKindOf(t.extraLines), 'human');
      await cli(['create', 'C', '--kind', 'note']);
      n = parseNote(stored());
      expect(creatorOf(n.extraLines), 'tm');
      expect(createdByOther(n.extraLines, 'tm'), isFalse);
    });

    test('mcp: create records the actor as an agent', () async {
      final server = buildMcpServer(
        items: items,
        groups: {ToolGroup.read, ToolGroup.write},
        defaultWriter: 'maus',
      );
      final c2s = StreamController<List<int>>();
      final s2c = StreamController<List<int>>();
      await server
          .connect(IOStreamTransport(stream: c2s.stream, sink: s2c.sink));
      final client = McpClient(const Implementation(name: 't', version: '1'));
      await client
          .connect(IOStreamTransport(stream: s2c.stream, sink: c2s.sink));
      addTearDown(() async {
        await client.close();
        await server.close();
      });
      Future<void> make(Map<String, dynamic> args) async {
        final r = await client
            .callTool(CallToolRequest(name: 'create', arguments: args));
        expect(r.isError, isFalse);
      }

      await make({'kind': 'note', 'title': 'x', 'actor': 'Claude'});
      var n = parseNote(stored());
      expect(creatorOf(n.extraLines), 'claude');
      expect(creatorKindOf(n.extraLines), 'agent');
      await make({'kind': 'note', 'title': 'y'});
      n = parseNote(stored());
      expect(creatorOf(n.extraLines), 'maus');
      expect(creatorKindOf(n.extraLines), 'agent');
    });
  });
}
