import 'dart:convert';
import 'dart:io';

import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

import '../bin/davdart.dart';
import 'support/fake_caldav.dart';

void main() {
  late FakeCalDav fake;
  late StringBuffer out, err;

  setUp(() {
    fake = FakeCalDav();
    out = StringBuffer();
    err = StringBuffer();
  });

  Future<int> cli(
    List<String> args, {
    String stdinText = '',
    Map<String, String> env = const {},
    Map<String, String> extraConfig = const {},
  }) {
    out.clear();
    err.clear();
    return runCli(
      args,
      config: {
        'url': FakeCalDav.collection.toString(),
        'user': 'u',
        'password': 'p',
        ...extraConfig,
      },
      env: env,
      out: out,
      err: err,
      readStdin: () async => stdinText,
      httpClient: fake.client,
    );
  }

  Future<dynamic> jcli(List<String> args, {Map<String, String>? env}) async {
    expect(await cli([...args, '--json'], env: env ?? const {}), 0,
        reason: '$err');
    return jsonDecode(out.toString());
  }

  Future<String> note(String title) async {
    final r = await jcli(['create', title, '--kind', 'note']);
    return r['item']['uid'] as String;
  }

  group('comment', () {
    test('add, list, edit, delete', () async {
      final n = await note('Target');
      final a = await jcli(['comment', 'add', n, 'hello there']);
      expect(a['comment']['author'], 'tm');
      expect(a['comment']['authorKind'], 'human');
      final uid = a['comment']['uid'] as String;

      expect(await cli(['comment', 'list', 'Target']), 0);
      expect(out.toString(), contains(uid));
      expect(out.toString(), contains('hello there'));
      final l = await jcli(['comment', 'list', 'Target']);
      expect(l['target']['uid'], n);
      expect(l['comments'].single['body'], 'hello there');

      expect(await cli(['comment', 'edit', uid, 'changed']), 0, reason: '$err');
      expect((await jcli(['comment', 'list', n]))['comments'].single['body'],
          'changed');
      expect(await cli(['comment', 'delete', uid]), 0, reason: '$err');
      expect((await jcli(['comment', 'list', n]))['comments'], isEmpty);
    });

    test('--as, --agent, --mention and @mentions fan out to the inbox',
        () async {
      final n = await note('Target');
      final a = await jcli([
        'comment',
        'add',
        n,
        'ping @cod',
        '--as',
        'Claude',
        '--agent',
        '--mention',
        'tm,claude',
      ]);
      expect(a['comment']['author'], 'claude');
      expect(a['comment']['authorKind'], 'agent');
      expect((a['notified'] as List).map((i) => i['recipient']).toSet(),
          {'tm', 'claude', 'cod'});
      final inbox = await jcli(['inbox', 'list', '--for', 'cod']);
      expect(inbox['items'].single['reason'], 'mention');
      expect(inbox['items'].single['from'], 'claude');
    });

    test('actor from config, then env, and --as wins', () async {
      final n = await note('T');
      await cli(['comment', 'add', n, 'x'], extraConfig: {'actor': 'cfg'});
      await cli(['comment', 'add', n, 'y'],
          extraConfig: {'actor': 'cfg'}, env: {'DAVDART_ACTOR': 'envname'});
      await cli(['comment', 'add', n, 'z', '--as', 'flag'],
          env: {'DAVDART_ACTOR': 'envname'});
      await cli(['comment', 'add', n, 'w'], env: {'DAVDART_ACTOR': 'envname'});
      final l = await jcli(['comment', 'list', n]);
      expect([for (final c in l['comments']) c['author']],
          ['cfg', 'cfg', 'flag', 'envname']);
    });

    test('edit and delete refuse another author', () async {
      final n = await note('T');
      final a = await jcli(['comment', 'add', n, 'mine', '--as', 'tm']);
      final uid = a['comment']['uid'];
      expect(await cli(['comment', 'edit', uid, 'x', '--as', 'claude']), 1);
      expect(err.toString(), contains('only the author'));
      expect(await cli(['comment', 'delete', uid, '--as', 'claude']), 1);
    });

    test('text from --stdin, usage errors, dry run, --external', () async {
      final n = await note('T');
      expect(
          await cli(['comment', 'add', n, '--stdin'], stdinText: 'from stdin'),
          0,
          reason: '$err');
      expect((await jcli(['comment', 'list', n]))['comments'].single['body'],
          'from stdin');
      expect(await cli(['comment']), 2);
      expect(await cli(['comment', 'bogus']), 2);
      expect(await cli(['comment', 'add', n]), 2);
      expect(await cli(['comment', 'add', 'missing', 'x']), 1);
      final before = fake.ics.length;
      expect(await cli(['comment', 'add', n, 'x', '--dry-run']), 0);
      expect(out.toString(), contains('dry run'));
      expect(fake.ics, hasLength(before));
      expect(await cli(['comment', 'add', 'evt@other', 'x', '--external']), 0,
          reason: '$err');
      expect(
          (await jcli(
              ['comment', 'list', 'evt@other', '--external']))['comments'],
          hasLength(1));
    });

    test('comments never appear in list, overview or get', () async {
      final n = await note('T');
      await cli(['comment', 'add', n, 'x']);
      final l = await jcli(['list', '--kind', 'all']);
      expect(l['total'], 1);
      expect((await jcli(['overview']))['total'], 1);
      await cli(['inbox', 'add', 'cap']);
      expect((await jcli(['list', '--kind', 'all']))['total'], 1);
    });

    test('delete of the target cascades', () async {
      final n = await note('T');
      await cli(['comment', 'add', n, 'x @claude']);
      expect(await cli(['delete', n]), 0, reason: '$err');
      expect(fake.ics.values.where((t) => t.contains('kind-comment')), isEmpty);
      expect((await jcli(['inbox', 'list', '--for', 'claude']))['count'], 0);
    });
  });

  group('inbox', () {
    test('project: add --project, assign, unassign', () async {
      final c = CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: fake.client,
      );
      final t = DateTime.utc(2026, 11, 1);
      await c.putNote(
        Note(
            uid: 'pc',
            summary: 'Projects',
            categories: [folderTag, projectsTag],
            created: t,
            lastModified: t),
        touch: false,
      );
      await c.putNote(
        Note(
            uid: 'p1',
            summary: 'Alpha',
            categories: [folderTag],
            parentUid: 'pc',
            created: t,
            lastModified: t),
        touch: false,
      );
      var r = await jcli(['inbox', 'add', 'x', '--project', 'alpha']);
      expect(r['item']['project'], 'p1');
      final uid = r['item']['uid'];
      r = await jcli(['inbox', 'unassign', uid]);
      expect(r['item'].containsKey('project'), isFalse);
      r = await jcli(['inbox', 'assign', uid, 'Alpha']);
      expect(r['item']['project'], 'p1');
      expect(await cli(['inbox', 'assign', uid, 'nope']), isNot(0));
      expect(await cli(['inbox', 'assign', uid]), isNot(0));
      expect(await cli(['inbox', 'add', 'y', '--project', 'nope']), isNot(0));
      expect(
        await cli(['inbox', 'assign', uid, 'Alpha', '--read-only']),
        3,
      );
    });

    test('add, list, close, open', () async {
      final n = await note('T');
      final a = await jcli([
        'inbox',
        'add',
        'Check this',
        '--body',
        'why',
        '--to',
        'claude',
        '--target',
        n,
        '--as',
        'tm'
      ]);
      expect(a['item']['reason'], 'notify');
      expect(a['item']['recipient'], 'claude');
      expect(a['item']['target'], n);
      final uid = a['item']['uid'] as String;

      final own = await jcli(['inbox', 'add', 'Buy milk']);
      expect(own['item']['reason'], 'captured');
      expect(own['item']['recipient'], 'tm');

      // default list is for the actor
      expect((await jcli(['inbox', 'list']))['count'], 1);
      expect((await jcli(['inbox', 'list', '--for', 'all']))['count'], 2);
      expect(await cli(['inbox', 'list', '--for', 'claude']), 0);
      expect(out.toString(), contains('Check this'));
      expect(out.toString(), contains('notify'));

      expect(await cli(['inbox', 'close', uid]), 0, reason: '$err');
      expect((await jcli(['inbox', 'list', '--for', 'claude']))['count'], 0);
      expect(
          (await jcli(['inbox', 'list', '--for', 'claude', '--all']))['count'],
          1);
      expect(await cli(['inbox', 'open', uid]), 0, reason: '$err');
      expect((await jcli(['inbox', 'list', '--for', 'claude']))['count'], 1);
    });

    test('body from --stdin, purge, usage and refusals', () async {
      expect(await cli(['inbox', 'add', 'T', '--stdin'], stdinText: 'b'), 0);
      expect((await jcli(['inbox', 'list']))['items'].single['body'], 'b');
      expect(await cli(['inbox', 'purge']), 0);
      expect(out.toString(), contains('purged 0'));
      expect(await cli(['inbox']), 2);
      expect(await cli(['inbox', 'bogus']), 2);
      expect(await cli(['inbox', 'add']), 2);
      expect(await cli(['inbox', 'close', 'nope']), 1);
      expect(await cli(['inbox', 'add', 'T', '--target', 'ghost']), 1);
    });

    test('--read-only refuses the writes and allows list', () async {
      final n = await note('T');
      for (final c in [
        ['comment', 'add', n, 'x'],
        ['comment', 'edit', 'u', 'x'],
        ['comment', 'delete', 'u'],
        ['inbox', 'add', 'x'],
        ['inbox', 'close', 'u'],
        ['inbox', 'open', 'u'],
        ['inbox', 'purge'],
      ]) {
        expect(await cli([...c, '--read-only']), 3, reason: c.join(' '));
      }
      expect(fake.ics, hasLength(1));
      expect(await cli(['comment', 'list', n, '--read-only']), 0);
      expect(await cli(['inbox', 'list', '--read-only']), 0);
      expect(
          await cli(['inbox', 'add', 'x'], env: {'DAVDART_READ_ONLY': '1'}), 3);
    });
  });

  group('reserved all and export', () {
    test('@all makes no item and --to all is refused', () async {
      final n = await note('T');
      final a = await jcli(['comment', 'add', n, 'hi @all and @cod']);
      expect((a['notified'] as List).map((i) => i['recipient']), ['cod']);
      expect(await cli(['inbox', 'add', 'x', '--to', 'all']), isNot(0));
      expect((await jcli(['inbox', 'list', '--for', 'all']))['count'], 1);
    });

    test('export keeps threads unless --no-threads', () async {
      final n = await note('T');
      await jcli(['comment', 'add', n, 'hi @cod']);
      final d1 = Directory.systemTemp.createTempSync('exp1');
      final d2 = Directory.systemTemp.createTempSync('exp2');
      addTearDown(() {
        d1.deleteSync(recursive: true);
        d2.deleteSync(recursive: true);
      });
      expect(await cli(['export', d1.path]), 0, reason: '$err');
      expect(d1.listSync(), hasLength(3));
      expect(await cli(['export', d2.path, '--no-threads']), 0, reason: '$err');
      expect(d2.listSync(), hasLength(1));
    });
  });

  test('inbox delete removes one item and respects --read-only', () async {
    final r = await jcli(['inbox', 'add', 'gone soon']);
    final uid = r['item']['uid'];
    expect(await cli(['inbox', 'delete', uid, '--read-only']), 3);
    final d = await jcli(['inbox', 'delete', uid]);
    expect(d['action'], 'delete');
    expect((await jcli(['inbox', 'list', '--all']))['count'], 0);
    expect(await cli(['inbox', 'delete', uid]), isNot(0));
  });
}
