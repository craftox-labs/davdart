import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_caldav.dart';

class _FakeCollection {
  _FakeCollection(this.path, this.name, this.components);
  final String path;
  String name;
  final List<String> components;
  String? pairing;
}

/// In-memory DAV home with a paired journal/calendar workspace. PROPFIND
/// advertises the pairing property; typed REPORTs and resource writes go to
/// the two [FakeCalDav] collections. MKCALENDAR, PROPPATCH and collection
/// DELETE mutate the listing, so collection operations can be tested too.
class FakePairedHome {
  FakePairedHome({this.seed = true, this.name = 'Work'}) {
    if (seed) {
      final j = _add(journalPath, name, const ['VJOURNAL']);
      final c = _add(calendarPath, '$name calendar', const ['VTODO', 'VEVENT']);
      j.pairing = c.path.split('/').where((s) => s.isNotEmpty).last;
    }
    client = MockClient(_handle);
  }

  final bool seed;
  final String name;
  final log = <String>[];

  /// When set, the nth MKCALENDAR, PROPPATCH or collection DELETE (1-based)
  /// is refused.
  int failMkCalendarAt = 0;
  int failPropPatchAt = 0;
  int failDeleteAt = 0;
  int _mkCalendarCount = 0;
  int _patchCount = 0;
  int _deleteCount = 0;
  final collections = <String, _FakeCollection>{};
  late final http.Client client;

  static const homePath = '/dav/bot/';
  static const journalPath = '/dav/bot/j/';
  static const calendarPath = '/dav/bot/j-cal/';

  final journal = FakeCalDav();
  final calendar = FakeCalDav();

  Uri get home => Uri.parse('https://fake.test$homePath');
  Uri get journalUrl => Uri.parse('https://fake.test$journalPath');
  Uri get calendarUrl => Uri.parse('https://fake.test$calendarPath');

  _FakeCollection _add(String path, String name, List<String> components) {
    final c = _FakeCollection(path, name, components);
    collections[path] = c;
    return c;
  }

  /// Adds another journal that claims the same calendar.
  void addSharedJournal(String path, String name, String pairing) {
    _add(path, name, const ['VJOURNAL']).pairing = pairing;
  }

  static final _esc = HtmlEscape(HtmlEscapeMode.element);

  static String _unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  String _entry(_FakeCollection c) =>
      '<d:response><d:href>${c.path}</d:href><d:propstat><d:prop>'
      '<d:displayname>${_esc.convert(c.name)}</d:displayname>'
      '<d:resourcetype><d:collection/><c:calendar/></d:resourcetype>'
      '<c:supported-calendar-component-set>'
      '${[for (final x in c.components) '<c:comp name="$x"/>'].join()}'
      '</c:supported-calendar-component-set>'
      '${c.pairing == null ? '' : '<x:calendar>${c.pairing}</x:calendar>'}'
      '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
      '</d:response>';

  http.Response _ms(String inner) => http.Response.bytes(
        utf8.encode(
          '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" '
          'xmlns:c="urn:ietf:params:xml:ns:caldav" '
          'xmlns:x="urn:davdart">$inner</d:multistatus>',
        ),
        207,
      );

  Future<http.Response> _handle(http.Request r) async {
    log.add('${r.method} ${r.url.path}');
    final path = r.url.path.endsWith('/') ? r.url.path : '${r.url.path}/';
    if (r.method == 'PROPFIND') {
      if (path == homePath) return _ms(collections.values.map(_entry).join());
      final c = collections[path];
      return c == null ? http.Response('', 404) : _ms(_entry(c));
    }
    if (r.method == 'MKCALENDAR') {
      if (++_mkCalendarCount == failMkCalendarAt) {
        return http.Response('', 403);
      }
      final name = RegExp(r'<d:displayname>(.*?)</d:displayname>')
              .firstMatch(r.body)
              ?.group(1) ??
          '';
      final comps = [
        for (final m in RegExp(r'<c:comp name="(.*?)"/>').allMatches(r.body))
          m.group(1)!,
      ];
      _add(path, _unescape(name), comps);
      return http.Response('', 201);
    }
    if (r.method == 'PROPPATCH') {
      if (++_patchCount == failPropPatchAt) return http.Response('', 503);
      final c = collections[path];
      if (c == null) return http.Response('', 404);
      final pairing = RegExp(r'<x:calendar>(.*?)</x:calendar>')
          .firstMatch(r.body)
          ?.group(1);
      if (pairing != null) c.pairing = pairing;
      final display = RegExp(r'<d:displayname>(.*?)</d:displayname>')
          .firstMatch(r.body)
          ?.group(1);
      if (display != null) c.name = _unescape(display);
      return _ms('<d:response><d:propstat><d:status>HTTP/1.1 200 OK'
          '</d:status></d:propstat></d:response>');
    }
    if (r.method == 'DELETE' && collections.containsKey(path)) {
      if (++_deleteCount == failDeleteAt) return http.Response('', 500);
      collections.remove(path);
      return http.Response('', 204);
    }
    if (path.startsWith(journalPath) || path == journalPath) {
      return _forward(journal, r, journalPath);
    }
    if (path.startsWith(calendarPath) || path == calendarPath) {
      return _forward(calendar, r, calendarPath);
    }
    return http.Response('', 405);
  }

  Future<http.Response> _forward(
      FakeCalDav fake, http.Request r, String dir) async {
    final res = await fake.respond(r);
    return http.Response(
      res.body.replaceAll('/dav/c/', dir),
      res.statusCode,
      headers: res.headers,
    );
  }
}
