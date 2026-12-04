import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../bin/davdart.dart';
import 'support/fake_paired_home.dart';

void main() {
  late FakePairedHome s;
  late StringBuffer out, err;

  setUp(() {
    s = FakePairedHome();
    out = StringBuffer();
    err = StringBuffer();
  });

  Future<int> cli(List<String> args) => runCli(
        args,
        config: {
          'url': s.journalUrl.toString(),
          'user': 'u',
          'password': 'p',
        },
        env: const {'HOME': '/tmp'},
        out: out,
        err: err,
        readStdin: () async => '',
        httpClient: s.client,
      );

  Future<Map<String, dynamic>> jcli(List<String> args) async {
    out.clear();
    expect(await cli([...args, '--json']), 0, reason: '$err');
    return jsonDecode(out.toString()) as Map<String, dynamic>;
  }

  test('the configured workspace routes notes and tasks by component',
      () async {
    await jcli(['create', 'Note', '--kind', 'note']);
    await jcli(['create', 'Task', '--kind', 'task']);
    expect(s.journal.ics, hasLength(1));
    expect(s.calendar.ics, hasLength(1));
    final page = await jcli(['list', '--kind', 'all']);
    expect(page['total'], 2);
    expect(
      (page['items'] as List).map((i) => i['kind']).toSet(),
      {'note', 'task'},
    );
  });

  test('--collection names the journal, never the paired calendar', () async {
    await jcli(['create', 'N', '--kind', 'note', '--collection', 'Work']);
    expect(s.journal.ics, hasLength(1));
    expect(s.calendar.ics, isEmpty);
    err.clear();
    expect(await cli(['list', '--collection', 'Work calendar']), 1);
    expect(err.toString(), contains('no collection'));
    out.clear();
    expect(await cli(['collections', 'list', '--json']), 0);
    final listed = jsonDecode(out.toString()) as List;
    expect(listed, hasLength(1));
    expect(listed.single['name'], 'Work');
  });

  test('a failed pairing read is an error, not legacy mode', () async {
    for (final (status, body, message) in [
      (503, '', '503'),
      (207, '<not-xml', 'XmlParserException'),
    ]) {
      final client = MockClient(
        (_) async => http.Response.bytes(utf8.encode(body), status),
      );
      out.clear();
      err.clear();
      final code = await runCli(
        ['create', 'X', '--kind', 'note'],
        config: {
          'url': s.journalUrl.toString(),
          'user': 'u',
          'password': 'p',
        },
        env: const {'HOME': '/tmp'},
        out: out,
        err: err,
        readStdin: () async => '',
        httpClient: client,
      );
      expect(code, 1, reason: '$err');
      expect(err.toString(), contains(message));
      expect(s.journal.ics, isEmpty);
    }
  });

  test('collection delete refuses a calendar claimed by a journal', () async {
    expect(
      await cli([
        'collections',
        'delete',
        'Work calendar',
        '--confirm',
        'Work calendar',
        '--allow-admin',
      ]),
      1,
    );
    expect(err.toString(), contains('no collection'));
    expect(s.collections, hasLength(2));
  });

  test('collections create --components makes one legacy collection', () async {
    final c = await jcli([
      'collections',
      'create',
      'Legacy',
      '--components',
      'VJOURNAL,VTODO',
      '--allow-admin',
    ]);
    expect(c['action'], 'create');
    expect(c['changes'].single, contains('VJOURNAL, VTODO'));
    expect(
      s.log.where((l) => l.startsWith('MKCALENDAR')),
      hasLength(1),
    );
    expect(s.log.where((l) => l.startsWith('PROPPATCH')), isEmpty);
    expect(s.collections, hasLength(3));
  });

  test('collections create and delete act on the whole pair', () async {
    final c = await jcli(['collections', 'create', 'Next', '--allow-admin']);
    expect(c['action'], 'create-workspace');
    out.clear();
    expect(await cli(['collections', 'list', '--json']), 0);
    expect(jsonDecode(out.toString()), hasLength(2));

    s.journal
      ..ics['n.ics'] = serializeNote(Note(uid: 'n', summary: 'N'))
      ..etags['n.ics'] = '"n1"';
    s.calendar
      ..ics['t.ics'] = serializeTask(Task(uid: 't', summary: 'T'))
      ..etags['t.ics'] = '"t1"';
    final d = await jcli([
      'collections',
      'delete',
      'Work',
      '--confirm',
      'Work',
      '--non-empty',
      '--allow-admin',
    ]);
    expect(d['dryRun'], isFalse);
    expect(d['backups'], hasLength(2));
    expect(s.collections.keys, isNot(contains(FakePairedHome.journalPath)));
    expect(s.collections.keys, isNot(contains(FakePairedHome.calendarPath)));
  });
}
