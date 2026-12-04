import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

String _answer(String pairing) =>
    '''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"
    xmlns:x="urn:davdart">
 <d:response><d:href>/dav/bot/journal/</d:href><d:propstat><d:prop>
  <d:displayname>Work</d:displayname><d:resourcetype><d:collection/>
  <c:calendar/></d:resourcetype><x:calendar>$pairing</x:calendar>
 </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''';

void main() {
  final journal = Uri.parse('https://proxy.test/dav/bot/journal');

  Future<(Uri?, http.Request)> read(String answer, {int status = 207}) {
    late http.Request seen;
    final client = MockClient((r) async {
      seen = r;
      return http.Response.bytes(utf8.encode(answer), status);
    });
    return CalDavClient.readPairing(
      journal,
      username: 'u',
      password: 'p',
      client: client,
    ).then((v) => (v, seen));
  }

  test('reads the calendar name and resolves it beside the journal', () async {
    final (url, req) = await read(_answer('work-cal'));
    expect(url, Uri.parse('https://proxy.test/dav/bot/work-cal/'));
    expect(req.method, 'PROPFIND');
    expect(req.url.path, '/dav/bot/journal/');
    expect(req.headers['Depth'], '0');
    expect(
      req.headers['Authorization'],
      'Basic ${base64.encode(utf8.encode('u:p'))}',
    );
    expect((req as dynamic).body, contains('<x:calendar/>'));
  });

  test('a path value keeps only its last segment', () async {
    final (url, _) = await read(_answer('/elsewhere/work-cal/'));
    expect(url, Uri.parse('https://proxy.test/dav/bot/work-cal/'));
  });

  test(
    'empty property, CalDAV calendar resourcetype and refusals are unpaired',
    () async {
      expect((await read(_answer(''))).$1, isNull);
      final (unsupported, _) = await read(_answer('x-cal'), status: 405);
      expect(unsupported, isNull);
    },
  );
}
