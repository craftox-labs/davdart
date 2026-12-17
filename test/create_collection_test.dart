import 'package:xml/xml.dart';
import 'package:davdart/davdart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'createCollection sends MKCALENDAR with the name and VJOURNAL',
    () async {
      late http.Request seen;
      final client = MockClient((r) async {
        seen = r;
        return http.Response('', 201);
      });
      final url = await CalDavClient.createCollection(
        Uri.parse('http://h/dav/bot'),
        'Work & <play>',
        username: 'bot',
        password: 'pw',
        client: client,
        id: 'abc',
      );
      expect(url.toString(), 'http://h/dav/bot/abc/');
      expect(seen.method, 'MKCALENDAR');
      expect(seen.url, url);
      expect(seen.body, contains('Work &amp; &lt;play>'));
      expect(seen.body, contains('VJOURNAL'));
      expect(seen.body, contains('VTODO'));
      expect(seen.body, contains('VEVENT'));
    },
  );

  test('createCollection reports a refusal', () async {
    final client = MockClient((_) async => http.Response('', 403));
    expect(
      () => CalDavClient.createCollection(
        Uri.parse('http://h/dav/bot/'),
        'x',
        username: 'bot',
        password: 'pw',
        client: client,
      ),
      throwsA(isA<CalDavException>()),
    );
  });

  test('random ids differ', () async {
    final urls = <String>{};
    final client = MockClient((r) async {
      urls.add(r.url.path);
      return http.Response('', 201);
    });
    for (var i = 0; i < 3; i++) {
      await CalDavClient.createCollection(
        Uri.parse('http://h/dav/bot/'),
        'x',
        username: 'bot',
        password: 'pw',
        client: client,
      );
    }
    expect(urls, hasLength(3));
  });

  test('renameCollection sends PROPPATCH with the new name', () async {
    late http.Request seen;
    final client = MockClient((r) async {
      seen = r;
      return http.Response(
        '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>',
        207,
      );
    });
    await CalDavClient.renameCollection(
      Uri.parse('http://h/dav/bot/abc'),
      'New <n>',
      username: 'bot',
      password: 'pw',
      client: client,
    );
    expect(seen.method, 'PROPPATCH');
    expect(seen.url.path, '/dav/bot/abc/');
    expect(seen.body, contains('New &lt;n>'));
  });

  test(
    'setPairing writes only the calendar name in the DAVDART property',
    () async {
      late http.Request seen;
      final client = MockClient((r) async {
        seen = r;
        return http.Response(
          '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>',
          207,
        );
      });
      await CalDavClient.setPairing(
        Uri.parse('http://h/dav/bot/872f44ec-0001/'),
        Uri.parse('http://proxy/dav/bot/872f44ec-0001-cal/'),
        username: 'bot',
        password: 'pw',
        client: client,
      );
      expect(seen.method, 'PROPPATCH');
      expect(seen.url.path, '/dav/bot/872f44ec-0001/');
      expect(seen.body, contains('xmlns:x="urn:davdart"'));
      expect(seen.body, contains('<x:calendar>872f44ec-0001-cal</x:calendar>'));
      expect(seen.body, isNot(contains('/dav/bot/')));
    },
  );

  test('setUserSpace writes the DAVDART user marker', () async {
    late http.Request seen;
    final client = MockClient((r) async {
      seen = r;
      return http.Response(
        '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>',
        207,
      );
    });
    await CalDavClient.setUserSpace(
      Uri.parse('http://h/dav/bot/me/'),
      username: 'bot',
      password: 'pw',
      client: client,
    );
    expect(seen.method, 'PROPPATCH');
    expect(seen.url.path, '/dav/bot/me/');
    expect(seen.body, contains('xmlns:x="urn:davdart"'));
    expect(seen.body, contains('<x:user>bot</x:user>'));
    expect(seen.body, isNot(contains('<x:me>')));
  });

  test('setDescription writes the DAVDART description', () async {
    late http.Request seen;
    final client = MockClient((r) async {
      seen = r;
      return http.Response(
        '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>',
        207,
      );
    });
    await CalDavClient.setDescription(
      Uri.parse('http://h/dav/bot/ws/'),
      'Fish & <chips>',
      username: 'bot',
      password: 'pw',
      client: client,
    );
    expect(seen.method, 'PROPPATCH');
    expect(seen.url.path, '/dav/bot/ws/');
    expect(seen.body, contains('xmlns:x="urn:davdart"'));
    expect(
      seen.body,
      contains('<x:description>Fish &amp; &lt;chips></x:description>'),
    );
  });

  test(
      'a multi-line description with pipes survives the PROPPATCH body and '
      'the discovery parse', () async {
    const text = '# Title\n\n| a | b |\n|---|---|\n| <x> | Fish & chips |\n\n'
        '2 < 3 and "quoted"';
    late http.Request seen;
    await CalDavClient.setDescription(
      Uri.parse('http://h/dav/bot/ws/'),
      text,
      username: 'bot',
      password: 'pw',
      client: MockClient((r) async {
        seen = r;
        return http.Response(
          '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>',
          207,
        );
      }),
    );
    // What the server stores is the parsed element text of that body.
    final stored = XmlDocument.parse(seen.body)
        .descendantElements
        .firstWhere((e) => e.name.local == 'description')
        .innerText;
    expect(stored, text);
    final listing =
        '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
        '<response><href>/dav/bot/ws/</href><propstat><prop>'
        '<resourcetype><collection/><C:calendar/></resourcetype>'
        '<X:description xmlns:X="urn:davdart">${text.replaceAll('&', '&amp;').replaceAll('<', '&lt;')}</X:description>'
        '</prop></propstat></response></multistatus>';
    final found = await CalDavClient.discover(
      Uri.parse('http://h/dav/bot/'),
      username: 'bot',
      password: 'pw',
      client: MockClient((_) async => http.Response(listing, 207)),
    );
    expect(found.single.description, text);
  });

  test('setAppearance writes colour and icon in one PROPPATCH', () async {
    var calls = 0;
    late http.Request seen;
    final client = MockClient((r) async {
      calls++;
      seen = r;
      return http.Response(
        '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>',
        207,
      );
    });
    await CalDavClient.setAppearance(
      Uri.parse('http://h/dav/bot/ws/'),
      color: 'teal',
      icon: '',
      username: 'bot',
      password: 'pw',
      client: client,
    );
    expect(calls, 1);
    expect(seen.method, 'PROPPATCH');
    expect(seen.body, contains('xmlns:x="urn:davdart"'));
    expect(seen.body, contains('<x:color>teal</x:color>'));
    // An empty value is written, which clears the property.
    expect(
        seen.body, anyOf(contains('<x:icon></x:icon>'), contains('<x:icon/>')));
  });

  test('setPairing reports a refused property', () async {
    final client = MockClient(
      (_) async => http.Response(
        '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 403 Forbidden</status></propstat></response></multistatus>',
        207,
      ),
    );
    expect(
      () => CalDavClient.setPairing(
        Uri.parse('http://h/dav/bot/journal/'),
        Uri.parse('http://h/dav/bot/cal/'),
        username: 'bot',
        password: 'pw',
        client: client,
      ),
      throwsA(isA<CalDavException>()),
    );
  });

  test('renameCollection reports a refused property', () async {
    final client = MockClient(
      (_) async => http.Response(
        '<multistatus xmlns="DAV:"><response><propstat><status>HTTP/1.1 403 Forbidden</status></propstat></response></multistatus>',
        207,
      ),
    );
    expect(
      () => CalDavClient.renameCollection(
        Uri.parse('http://h/dav/bot/abc/'),
        'x',
        username: 'bot',
        password: 'pw',
        client: client,
      ),
      throwsA(isA<CalDavException>()),
    );
  });
}
