import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

import 'support/fake_paired_home.dart';

Future<McpClient> connect(McpServer server) async {
  final c2s = StreamController<List<int>>();
  final s2c = StreamController<List<int>>();
  await server.connect(IOStreamTransport(stream: c2s.stream, sink: s2c.sink));
  final client = McpClient(const Implementation(name: 't', version: '1'));
  await client.connect(IOStreamTransport(stream: s2c.stream, sink: c2s.sink));
  addTearDown(() async {
    await client.close();
    await server.close();
  });
  return client;
}

Future<(bool, dynamic)> call(
  McpClient c,
  String name, [
  Map<String, dynamic> args = const {},
]) async {
  final r = await c.callTool(CallToolRequest(name: name, arguments: args));
  final text = (r.content.single as TextContent).text;
  return (r.isError, r.isError ? text : jsonDecode(text));
}

Map<String, String> _cfg(FakePairedHome s) => {
      'url': s.journalUrl.toString(),
      'user': 'u',
      'password': 'p',
    };

void main() {
  late FakePairedHome s;

  setUp(() => s = FakePairedHome());

  test('servicesFromConfig reads the pairing once at startup', () async {
    final svc = await pairedServicesFromConfig(
      config: _cfg(s),
      httpClient: s.client,
    );
    expect(svc.items.calendarClient, isNotNull);
    expect(s.log.where((l) => l.startsWith('PROPFIND')), hasLength(1));
    await svc.items.create(ItemKind.note, 'N');
    await svc.items.create(ItemKind.task, 'T');
    expect(s.journal.ics, hasLength(1));
    expect(s.calendar.ics, hasLength(1));
  });

  test('a failed startup pairing read is not silently unpaired', () async {
    for (final (status, body) in [(503, ''), (207, '<not-xml')]) {
      final client = MockClient(
        (_) async => http.Response.bytes(utf8.encode(body), status),
      );
      await expectLater(
        pairedServicesFromConfig(config: _cfg(s), httpClient: client),
        throwsA(
            status == 503 ? isA<CalDavException>() : isA<XmlParserException>()),
      );
    }
  });

  test('collections create with components makes one legacy collection',
      () async {
    final c = await connect(buildMcpServer(
      items: ItemService(CalDavClient(
        collection: s.journalUrl,
        username: 'u',
        password: 'p',
        client: s.client,
      )),
      collections: CollectionService(
        home: s.home,
        username: 'u',
        password: 'p',
        httpClient: s.client,
      ),
      groups: {ToolGroup.read, ToolGroup.admin},
      backupDir: '/tmp/backup',
    ));
    final (failed, result) = await call(c, 'collections', {
      'action': 'create',
      'name': 'Legacy',
      'components': ['VTODO'],
    });
    expect(failed, isFalse, reason: '$result');
    expect(result['action'], 'create');
    expect(s.log.where((l) => l.startsWith('MKCALENDAR')), hasLength(1));
    expect(s.log.where((l) => l.startsWith('PROPPATCH')), isEmpty);
    expect(s.collections, hasLength(3));
  });

  test('collection rename and delete refuse a claimed calendar', () async {
    final c = await connect(buildMcpServer(
      items: ItemService(CalDavClient(
        collection: s.journalUrl,
        username: 'u',
        password: 'p',
        client: s.client,
      )),
      collections: CollectionService(
        home: s.home,
        username: 'u',
        password: 'p',
        httpClient: s.client,
      ),
      groups: {ToolGroup.read, ToolGroup.admin},
      backupDir: '/tmp/backup',
    ));
    for (final (args, error) in [
      (
        {
          'action': 'delete',
          'href': FakePairedHome.calendarPath,
          'confirm': 'Work calendar',
        },
        'journal instead',
      ),
      (
        {
          'action': 'rename',
          'href': FakePairedHome.calendarPath,
          'new_name': 'Renamed',
        },
        'journal instead',
      ),
    ]) {
      final (failed, result) = await call(c, 'collections', args);
      expect(failed, isTrue, reason: '$result');
      expect(result, contains(error));
    }
    expect(s.collections, hasLength(2));
    expect(s.collections[FakePairedHome.calendarPath]?.name, 'Work calendar');
  });

  test('a selected workspace pairing is cached for the server session',
      () async {
    final items = ItemService(
      CalDavClient(
        collection: Uri.parse('https://fake.test/dav/bot/other/'),
        username: 'u',
        password: 'p',
        client: s.client,
      ),
    );
    final c = await connect(buildMcpServer(
      items: items,
      collections: CollectionService(
        home: s.home,
        username: 'u',
        password: 'p',
        httpClient: s.client,
      ),
      groups: {ToolGroup.read, ToolGroup.write},
    ));
    for (final title in ['N', 'M']) {
      final (failed, result) = await call(c, 'create', {
        'collection': 'Work',
        'kind': 'note',
        'title': title,
      });
      expect(failed, isFalse, reason: '$result');
    }
    expect(
      s.log.where((l) => l == 'PROPFIND ${FakePairedHome.journalPath}'),
      hasLength(1),
    );
    expect(s.journal.ics, hasLength(2));
  });

  test('a failed pairing lookup is retried on the next call', () async {
    var failOnce = true;
    var lookups = 0;
    final client = MockClient((r) async {
      if (r.method == 'PROPFIND' && r.url.path == FakePairedHome.journalPath) {
        lookups++;
        if (failOnce) {
          failOnce = false;
          return http.Response('', 503);
        }
      }
      final forwarded = http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes;
      return http.Response.fromStream(await s.client.send(forwarded));
    });
    final items = ItemService(
      CalDavClient(
        collection: Uri.parse('https://fake.test/dav/bot/other/'),
        username: 'u',
        password: 'p',
        client: client,
      ),
    );
    final c = await connect(buildMcpServer(
      items: items,
      collections: CollectionService(
        home: s.home,
        username: 'u',
        password: 'p',
        httpClient: client,
      ),
      groups: {ToolGroup.read, ToolGroup.write},
    ));
    final args = {'collection': 'Work', 'kind': 'note'};

    var (failed, result) = await call(c, 'create', {...args, 'title': 'N'});
    expect(failed, isTrue, reason: '$result');
    (failed, result) = await call(c, 'create', {...args, 'title': 'M'});
    expect(failed, isFalse, reason: '$result');

    expect(lookups, 2);
    expect(s.journal.ics, hasLength(1));
  });

  test('the collection argument finds the journal and its calendar', () async {
    // Configured elsewhere, so `collection: Work` goes through svcFor.
    final items = ItemService(
      CalDavClient(
        collection: Uri.parse('https://fake.test/dav/bot/other/'),
        username: 'u',
        password: 'p',
        client: s.client,
      ),
    );
    final c = await connect(buildMcpServer(
      items: items,
      collections: CollectionService(
        home: s.home,
        username: 'u',
        password: 'p',
        httpClient: s.client,
      ),
      groups: {ToolGroup.read, ToolGroup.write},
    ));
    var (e, r) = await call(c, 'create', {
      'collection': 'Work',
      'kind': 'note',
      'title': 'N',
    });
    expect(e, isFalse, reason: '$r');
    (e, r) = await call(c, 'create', {
      'collection': 'Work',
      'kind': 'task',
      'title': 'T',
    });
    expect(e, isFalse, reason: '$r');
    expect(s.journal.ics, hasLength(1));
    expect(s.calendar.ics, hasLength(1));
    (e, r) = await call(c, 'list', {'collection': 'Work'});
    expect(e, isFalse, reason: '$r');
    expect(r['total'], 2);
    (e, r) = await call(c, 'collections', {'action': 'list'});
    expect(e, isFalse, reason: '$r');
    expect((r['collections'] as List), hasLength(1));
    expect(r['collections'].single['name'], 'Work');
  });

  test('an allowed paired calendar href works as the collection argument',
      () async {
    final home = Uri.parse('https://fake.test${FakePairedHome.homePath}');
    final cs = CollectionService(
        home: home, username: 'u', password: 'p', httpClient: s.client);
    final svc = await pairedServicesFromConfig(
      config: _cfg(s),
      httpClient: s.client,
    );
    await svc.items.create(ItemKind.note, 'N');
    final c = await connect(buildMcpServer(
      items: svc.items,
      collections: cs,
      groups: {ToolGroup.read, ToolGroup.write},
      identity: const AgentIdentity('dana', AgentRole.lead),
      spaces: () => [FakePairedHome.calendarPath],
    ));
    for (final coll in [
      FakePairedHome.calendarPath,
      s.calendarUrl.toString(),
      FakePairedHome.journalPath,
      'Work',
    ]) {
      final (e, r) = await call(c, 'list', {'collection': coll});
      expect(e, isFalse, reason: '$coll: $r');
      expect(r['items'].single['title'], 'N');
    }
    final other = await connect(buildMcpServer(
      items: svc.items,
      collections: cs,
      groups: {ToolGroup.read},
      identity: const AgentIdentity('eve', AgentRole.reader),
      spaces: () => ['/dav/bot/elsewhere/'],
    ));
    final (e, _) =
        await call(other, 'list', {'collection': FakePairedHome.calendarPath});
    expect(e, isTrue);
  });
}
