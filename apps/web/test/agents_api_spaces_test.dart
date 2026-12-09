import 'dart:convert';
import 'dart:io';

import 'package:davdart/agent_registry.dart';
import 'package:davdart_web/agents_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const _login = 'Basic dXNlcjpwdw=='; // throwaway user:pw

String _entry(String path, String name) =>
    '<d:response><d:href>$path</d:href><d:propstat><d:prop>'
    '<d:displayname>$name</d:displayname><d:resourcetype><d:collection/>'
    '<c:calendar/></d:resourcetype><c:supported-calendar-component-set>'
    '<c:comp name="VJOURNAL"/><c:comp name="VTODO"/>'
    '</c:supported-calendar-component-set></d:prop>'
    '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>';

void main() {
  late Directory dir;
  late String file;
  late Handler h;
  late List<String> listings;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('agents_spaces');
    file = '${dir.path}/agents.json';
    listings = [];
    h = agentsApi(
      upstream: Uri.parse('http://radicale:5232'),
      agentsFile: file,
      client: MockClient((r) async {
        if (r.headers['Authorization'] != _login) {
          return http.Response('', 401);
        }
        if (r.url.path == '/user/') {
          listings.add(r.url.path);
          return http.Response(
            '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" '
            'xmlns:c="urn:ietf:params:xml:ns:caldav">'
            '${_entry('/user/c1/', 'Work')}${_entry('/user/c2/', 'Home')}'
            '</d:multistatus>',
            207,
          );
        }
        return http.Response('', 207);
      }),
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Response> call(String method, String path, {Object? body}) async => h(
        Request(method, Uri.parse('http://app/agents-api/$path'), headers: {
          'X-Davdart': '1',
          'Authorization': _login,
          if (body != null) 'Content-Type': 'application/json',
        }, body: body == null ? null : jsonEncode(body)),
      );

  Future<Map<String, dynamic>> j(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  test('create without spaces: legacy, view shows null (all Spaces)', () async {
    final r = await call('POST', 'agents', body: {'name': 'a', 'role': 'reader'});
    expect(r.statusCode, 201);
    expect((await j(r))['spaces'], isNull);
    expect(readAgentEntries(file).single.spaces, isNull);
    expect(listings, isEmpty, reason: 'nothing to validate');
    final g = await j(await call('GET', 'agents'));
    expect(g['agents'][0]['spaces'], isNull);
  });

  test('create with spaces: validated, stored as the server path', () async {
    final r = await call('POST', 'agents', body: {
      'name': 'a',
      'role': 'reader',
      'spaces': ['/user/c1/', 'user/c2', '/dav/user/c1/'],
    });
    expect(r.statusCode, 201, reason: await r.readAsString());
    expect(readAgentEntries(file).single.spaces, ['/user/c1/', '/user/c2/']);
    final g = await j(await call('GET', 'agents/a'));
    expect(g['spaces'], ['/user/c1/', '/user/c2/']);
    expect(jsonEncode(g), isNot(contains('token')));
  });

  test('an unknown Space is refused and nothing is created', () async {
    final r = await call('POST', 'agents',
        body: {'name': 'a', 'role': 'reader', 'spaces': ['/user/nope/']});
    expect(r.statusCode, 400);
    expect((await j(r))['error'], contains('unknown Space'));
    expect(readAgentEntries(file), isEmpty);
    // another user's collection is not in the caller's home either
    final r2 = await call('POST', 'agents',
        body: {'name': 'a', 'role': 'reader', 'spaces': ['/other/c1/']});
    expect(r2.statusCode, 400);
  });

  test('bad shapes are 400: a string, numbers', () async {
    for (final bad in ['all', [1], {'a': 1}]) {
      final r = await call('POST', 'agents',
          body: {'name': 'a', 'role': 'reader', 'spaces': bad});
      expect(r.statusCode, 400, reason: '$bad');
    }
  });

  test('PATCH sets a list, an empty list (no Spaces), and null (all)', () async {
    await call('POST', 'agents', body: {'name': 'a', 'role': 'reader'});
    var r = await call('PATCH', 'agents/a', body: {'spaces': ['/user/c2/']});
    expect(r.statusCode, 200);
    expect((await j(r))['spaces'], ['/user/c2/']);
    r = await call('PATCH', 'agents/a', body: {'spaces': []});
    expect((await j(r))['spaces'], isEmpty);
    expect(readAgentEntries(file).single.spaces, isEmpty);
    final before = listings.length;
    r = await call('PATCH', 'agents/a', body: {'spaces': null});
    expect((await j(r))['spaces'], isNull);
    expect(readAgentEntries(file).single.spaces, isNull);
    expect(listings.length, before, reason: 'empty and null need no listing');
    // a PATCH without the field leaves it alone
    await call('PATCH', 'agents/a', body: {'spaces': ['/user/c1/']});
    r = await call('PATCH', 'agents/a', body: {'role': 'lead'});
    expect((await j(r))['spaces'], ['/user/c1/']);
    r = await call('PATCH', 'agents/zz', body: {'spaces': []});
    expect(r.statusCode, 404);
  });
}
