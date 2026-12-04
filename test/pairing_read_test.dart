import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

String _answer(String pairing) => '''<?xml version="1.0"?>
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

  test('a pairing name with URI punctuation stays a path segment', () async {
    for (final (name, encoded) in [
      ('work:cal', 'work%3Acal'),
      ('work?cal', 'work%3Fcal'),
      ('work#cal', 'work%23cal'),
      ('work%cal', 'work%25cal'),
    ]) {
      final (url, _) = await read(_answer(name));
      expect(
        url,
        Uri.parse('https://proxy.test/dav/bot/$encoded/'),
        reason: name,
      );
    }
  });

  test('a path value keeps only its last segment', () async {
    final (url, _) = await read(_answer('/elsewhere/work-cal/'));
    expect(url, Uri.parse('https://proxy.test/dav/bot/work-cal/'));
  });

  test('an empty property and a missing collection mean unpaired', () async {
    expect((await read(_answer(''))).$1, isNull);
    expect((await read('', status: 404)).$1, isNull);
  });

  test('every other answer or bad XML fails instead of looking unpaired',
      () async {
    for (final status in [401, 403, 405, 429, 500, 503]) {
      await expectLater(
        read(_answer('x-cal'), status: status),
        throwsA(isA<CalDavException>().having(
          (e) => e.statusCode,
          'statusCode',
          status,
        )),
        reason: 'status $status',
      );
    }
    await expectLater(
      read('<not-xml'),
      throwsA(isA<XmlParserException>()),
    );
  });
}
