import 'dart:convert';
import 'dart:io';

import 'package:davdart/agent_registry.dart';
import 'package:davdart_web/agents_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const _login = 'Basic dXNlcjpwdw=='; // throwaway user:pw

void main() {
  late Directory dir;
  late String file;
  late Handler h;
  late int upstreamCalls;
  var now = DateTime.utc(2026, 1, 1);

  Handler build() => agentsApi(
        upstream: Uri.parse('http://radicale:5232'),
        agentsFile: file,
        mcpUrl: 'https://mcp.test/mcp',
        clock: () => now,
        client: MockClient((r) async {
          upstreamCalls++;
          expect(r.method, 'PROPFIND');
          return http.Response(
              '', r.headers['Authorization'] == _login ? 207 : 401);
        }),
      );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('agents_api');
    file = '${dir.path}/agents.json';
    upstreamCalls = 0;
    h = build();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Response> call(String method, String path,
      {Object? body,
      Map<String, String>? headers,
      bool csrf = true,
      bool login = true})  async {
    final hd = <String, String>{
      if (csrf) 'X-Davdart': '1',
      if (login) 'Authorization': _login,
      if (body != null) 'Content-Type': 'application/json',
      ...?headers,
    };
    return await h(Request(method, Uri.parse('http://app/agents-api/$path'),
        headers: hd, body: body == null ? null : jsonEncode(body)));
  }

  Future<Map<String, dynamic>> j(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  test('CSRF: missing X-Davdart is 403, wrong content type is 403', () async {
    expect((await call('GET', 'agents', csrf: false)).statusCode, 403);
    expect(upstreamCalls, 0);
    final r = await h(Request('POST', Uri.parse('http://app/agents-api/agents'),
        headers: {'X-Davdart': '1', 'Authorization': _login},
        body: '{"name":"a","role":"reader"}'));
    expect(r.statusCode, 403);
    final r2 = await h(Request(
        'PATCH', Uri.parse('http://app/agents-api/agents/a'),
        headers: {
          'X-Davdart': '1',
          'Authorization': _login,
          'Content-Type': 'text/plain'
        },
        body: '{}'));
    expect(r2.statusCode, 403);
  });

  test('auth: no or wrong login is 401, good login passes', () async {
    expect((await call('GET', 'agents', login: false)).statusCode, 401);
    expect(
        (await call('GET', 'agents', headers: {'Authorization': 'Basic eDp5'}))
            .statusCode,
        401);
    expect((await call('GET', 'agents')).statusCode, 200);
  });

  test('failed logins are rate limited per IP, then recover', () async {
    for (var i = 0; i < 60; i++) {
      expect((await call('GET', 'agents', login: false)).statusCode, 401);
    }
    final before = upstreamCalls;
    expect((await call('GET', 'agents', login: false)).statusCode, 429);
    expect(upstreamCalls, before);
    now = now.add(const Duration(minutes: 2));
    expect((await call('GET', 'agents', login: false)).statusCode, 401);
  });

  test('failures for one username do not block another', () async {
    String b(String u) => 'Basic ${base64.encode(utf8.encode('$u:bad'))}';
    for (var i = 0; i < 60; i++) {
      await call('GET', 'agents', headers: {'Authorization': b('a')});
    }
    expect(
        (await call('GET', 'agents', headers: {'Authorization': b('a')}))
            .statusCode,
        429);
    expect(
        (await call('GET', 'agents', headers: {'Authorization': b('b')}))
            .statusCode,
        401);
    expect((await call('GET', 'agents')).statusCode, 200);
  });

  test('reserved names and the caller login are refused on create', () async {
    for (final n in ['tm', 'all', 'system', 'admin', '-x', '.a', '_a']) {
      expect((await call('POST', 'agents', body: {'name': n, 'role': 'reader'}))
              .statusCode,
          400,
          reason: n);
    }
    // caller is "user" (from _login); also in the reserved set, so use a
    // different login by faking the upstream.
    final other = agentsApi(
        upstream: Uri.parse('http://radicale:5232'),
        agentsFile: file,
        client: MockClient((r) async => http.Response('', 207)));
    final auth = 'Basic ${base64.encode(utf8.encode('Dana:pw'))}';
    final r = await other(Request(
        'POST', Uri.parse('http://app/agents-api/agents'),
        headers: {
          'X-Davdart': '1',
          'Authorization': auth,
          'Content-Type': 'application/json'
        },
        body: jsonEncode({'name': 'dana', 'role': 'reader'})));
    expect(r.statusCode, 400);
    expect(readAgentEntries(file), isEmpty);
  });

  test('encoded path is decoded once: %2561 is not "a"', () async {
    await call('POST', 'agents', body: {'name': 'a', 'role': 'reader'});
    expect((await call('DELETE', 'agents/%2561')).statusCode, 400);
    expect(readAgentEntries(file), hasLength(1));
    expect((await call('DELETE', 'agents/%61')).statusCode, 204);
  });

  test('upstream down is 502', () async {
    final down = agentsApi(
        upstream: Uri.parse('http://radicale:5232'),
        agentsFile: file,
        client: MockClient((r) async => throw http.ClientException('x')));
    final r = await down(Request(
        'GET', Uri.parse('http://app/agents-api/agents'),
        headers: {'X-Davdart': '1', 'Authorization': _login}));
    expect(r.statusCode, 502);
  });

  test('create, list (no token), conflict, no-store', () async {
    final r =
        await call('POST', 'agents', body: {'name': 'crx', 'role': 'lead'});
    expect(r.statusCode, 201);
    expect(r.headers['cache-control'], 'no-store');
    final b = await j(r);
    expect(b['name'], 'crx');
    expect(b['role'], 'lead');
    expect(b['mcpUrl'], 'https://mcp.test/mcp');
    final token = b['token'] as String;
    expect(token.length, greaterThan(30));
    expect(FileAgentRegistry(file).lookup(token)?.name, 'crx');
    expect(File(file).readAsStringSync(), isNot(contains(token)));

    final l = await call('GET', 'agents');
    expect(l.statusCode, 200);
    final text = await l.readAsString();
    expect(text, isNot(contains(token)));
    final list = (jsonDecode(text) as Map)['agents'] as List;
    expect(list.single['name'], 'crx');
    expect(list.single['webhook'], isNull);
    expect(list.single['created'], isNotNull);
    // the lookup above was an authenticated request
    expect(DateTime.tryParse(list.single['lastSeen'] as String), isNotNull);

    expect(
        (await call('POST', 'agents', body: {'name': 'crx', 'role': 'reader'}))
            .statusCode,
        409);
  });

  test('create validation: name, role, shape', () async {
    for (final b in <Object?>[
      {'name': 'Bad Name', 'role': 'reader'},
      {'name': '', 'role': 'reader'},
      {'name': 'x', 'role': 'admin'},
      {'name': 'x'},
      {'role': 'reader'},
      {'name': 5, 'role': 'reader'},
      [1],
    ]) {
      expect((await call('POST', 'agents', body: b)).statusCode, 400,
          reason: '$b');
    }
    final bad = await h(Request(
        'POST', Uri.parse('http://app/agents-api/agents'),
        headers: {
          'X-Davdart': '1',
          'Authorization': _login,
          'Content-Type': 'application/json'
        },
        body: '{nope'));
    expect(bad.statusCode, 400);
    expect((await j(bad))['error'], isNotNull);
  });

  test('PATCH role and webhook; secret once, never in list', () async {
    await call('POST', 'agents', body: {'name': 'a', 'role': 'reader'});
    var r = await call('PATCH', 'agents/a', body: {'role': 'contributor'});
    expect(r.statusCode, 200);
    expect((await j(r))['role'], 'contributor');

    r = await call('PATCH', 'agents/a', body: {
      'webhook': {'url': 'https://hook.test/x?y=1'}
    });
    expect(r.statusCode, 200);
    final b = await j(r);
    final secret = b['webhookSecret'] as String;
    expect(secret.length, greaterThan(30));
    expect(b['webhook'], {'url': 'https://hook.test/x?y=1', 'hasSecret': true});
    expect(b['role'], 'contributor');
    final entry = readAgentEntries(file).single;
    expect(entry.webhook, 'https://hook.test/x?y=1');
    expect(entry.webhookSecret, secret);

    final list = await (await call('GET', 'agents')).readAsString();
    expect(list, isNot(contains(secret)));
    expect(list, contains('"hasSecret":true'));

    await call('PATCH', 'agents/a', body: {'role': 'lead'});
    expect(readAgentEntries(file).single.webhookSecret, secret);
    r = await call('PATCH', 'agents/a', body: {'webhook': null});
    final c = await j(r);
    expect(c['webhook'], isNull);
    expect(c.containsKey('webhookSecret'), isFalse);
    expect(readAgentEntries(file).single.webhook, isNull);
    expect(readAgentEntries(file).single.webhookSecret, isNull);
  });

  test('PATCH validation and 404', () async {
    await call('POST', 'agents', body: {'name': 'a', 'role': 'reader'});
    for (final u in [
      'ftp://h/x',
      'javascript:alert(1)',
      'https://u:p@h/x',
      'https://u@h/x',
      'not a url',
      '/relative',
      'https:///x',
    ]) {
      expect(
          (await call('PATCH', 'agents/a', body: {
            'webhook': {'url': u}
          }))
              .statusCode,
          400,
          reason: u);
    }
    expect((await call('PATCH', 'agents/a', body: {'webhook': 'x'})).statusCode,
        400);
    expect((await call('PATCH', 'agents/a', body: {'role': 'root'})).statusCode,
        400);
    expect(
        (await call('PATCH', 'agents/Bad!', body: {'role': 'lead'})).statusCode,
        400);
    expect(
        (await call('PATCH', 'agents/zz', body: {'role': 'lead'})).statusCode,
        404);
    expect((await call('PATCH', 'agents/a', body: [1])).statusCode, 400);
    expect(readAgentEntries(file).single.webhook, isNull);
  });

  test('http webhook is allowed', () async {
    await call('POST', 'agents', body: {'name': 'a', 'role': 'reader'});
    final r = await call('PATCH', 'agents/a', body: {
      'webhook': {'url': 'http://127.0.0.1:9/hook'}
    });
    expect(r.statusCode, 200);
  });

  test('rotate: new token works, old stops', () async {
    final t1 = (await j(await call('POST', 'agents',
        body: {'name': 'a', 'role': 'reader'})))['token'] as String;
    final reg = FileAgentRegistry(file);
    expect(reg.lookup(t1)?.name, 'a');
    final r = await call('POST', 'agents/a/rotate');
    expect(r.statusCode, 200);
    expect(r.headers['cache-control'], 'no-store');
    final rj = await j(r);
    expect(rj['mcpUrl'], 'https://mcp.test/mcp');
    final t2 = rj['token'] as String;
    expect(t2, isNot(t1));
    expect(reg.lookup(t1), isNull);
    expect(reg.lookup(t2)?.name, 'a');
    expect((await call('POST', 'agents/zz/rotate')).statusCode, 404);
  });

  test('delete revokes; second delete is 404', () async {
    final t = (await j(await call('POST', 'agents',
        body: {'name': 'a', 'role': 'reader'})))['token'] as String;
    final reg = FileAgentRegistry(file);
    final r = await call('DELETE', 'agents/a');
    expect(r.statusCode, 204);
    expect(reg.lookup(t), isNull);
    expect((await call('DELETE', 'agents/a')).statusCode, 404);
    expect((await j(await call('GET', 'agents')))['agents'], isEmpty);
  });

  test('routing: unknown path 404, wrong method 405', () async {
    expect((await call('GET', 'nope')).statusCode, 404);
    expect((await call('PUT', 'agents')).statusCode, 405);
    expect((await call('GET', 'agents/a/rotate')).statusCode, 405);
    expect((await call('POST', 'agents/a/other')).statusCode, 404);
  });

  test('two concurrent creates both persist', () async {
    final rs = await Future.wait([
      call('POST', 'agents', body: {'name': 'a', 'role': 'reader'}),
      call('POST', 'agents', body: {'name': 'b', 'role': 'lead'}),
    ]);
    expect(rs.map((r) => r.statusCode), [201, 201]);
    expect(readAgentEntries(file).map((e) => e.name).toSet(), {'a', 'b'});
    final same = await Future.wait([
      call('POST', 'agents', body: {'name': 'c', 'role': 'reader'}),
      call('POST', 'agents', body: {'name': 'c', 'role': 'reader'}),
    ]);
    expect(same.map((r) => r.statusCode).toList()..sort(), [201, 409]);
  });

  test('registry loader ignores unknown fields and keeps webhook fields', () {
    final entries = parseAgentEntries(jsonEncode({
      'agents': [
        {
          'name': 'a',
          'role': 'reader',
          'sha256': 'a' * 64,
          'extra': 1,
          'webhook': 'https://h/x',
          'webhookSecret': 's',
        }
      ]
    }));
    expect(entries.single.webhook, 'https://h/x');
    expect(
        () => parseAgentEntries(jsonEncode({
              'agents': [
                {
                  'name': 'a',
                  'role': 'reader',
                  'sha256': 'a' * 64,
                  'webhook': 5
                }
              ]
            })),
        throwsFormatException);
  });

  test('localMcpUrl is the public address on loopback over plain http', () {
    expect(
      localMcpUrl('https://tm-serve.tailf6fba0.ts.net:8766/mcp'),
      'http://127.0.0.1:8766/mcp',
    );
    expect(localMcpUrl('not a url'), 'http://127.0.0.1:8766/mcp');
  });
}
