import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

import '../bin/davdart.dart';
import 'support/fake_caldav.dart';

Note _u(String uid, String parent, DateTime at, {String health = 'on-track'}) =>
    Note(
      uid: uid,
      summary: uid,
      categories: [updateTag],
      parentUid: parent,
      created: at,
      description: 'health: $health\n\ntext',
    );

void main() {
  test('parseHealth is tolerant, unknown is null', () {
    expect(parseHealth('on-track'), 'on-track');
    expect(parseHealth('On Track'), 'on-track');
    expect(parseHealth('ontrack'), 'on-track');
    expect(parseHealth(' AT_RISK (scope)'), 'at-risk');
    expect(parseHealth('off track'), 'off-track');
    expect(parseHealth('fine'), isNull);
    expect(parseHealth(null), isNull);
    expect(formatUpdateBody('at risk', 'x'), 'health: at-risk\n\nx');
    expect(() => formatUpdateBody('nope', 'x'), throwsFormatException);
  });

  test('latest, updatesOf and staleness', () {
    final t = DateTime.utc(2026, 12, 1);
    final notes = [
      _u('old', 'p', t),
      _u('new', 'p', t.add(const Duration(days: 5)), health: 'at risk'),
      _u('other', 'q', t.add(const Duration(days: 9))),
      Note(
        uid: 'plain',
        parentUid: 'p',
        created: t.add(const Duration(days: 20)),
      ),
    ];
    expect(updatesOf('p', notes).map((n) => n.uid), ['new', 'old']);
    final latest = latestUpdate('p', notes)!;
    expect(latest.uid, 'new');
    expect(healthOf(latest), 'at-risk');
    expect(latestUpdate('none', notes), isNull);
    final now = t.add(const Duration(days: 19));
    expect(updateMissing(latest, now), isFalse);
    expect(updateMissing(latest, now.add(const Duration(days: 1))), isTrue);
    expect(updateMissing(null, now), isTrue);
    expect(updateMissing(null, now, hasOpenWork: false), isFalse);
    expect(updateMissing(latest, now, after: const Duration(days: 7)), isTrue);
  });

  test('an update is structural and never a migration candidate', () {
    final n = _u('u', 'p', DateTime.utc(2026, 12, 1))
      ..description = 'status: todo\nhealth: on-track\n\nx';
    expect(isUpdate(n), isTrue);
    expect(isStructuralNote(n), isTrue);
    expect(cardMigrationCandidates([n]), isEmpty);
  });

  group('cli', () {
    late FakeCalDav fake;
    late StringBuffer out, err;
    setUp(() {
      fake = FakeCalDav();
      out = StringBuffer();
      err = StringBuffer();
    });
    Future<int> cli(List<String> args) => runCli(
          args,
          config: {
            'url': FakeCalDav.collection.toString(),
            'user': 'u',
            'password': 'p',
          },
          env: const {},
          out: out,
          err: err,
          readStdin: () async => 'from stdin',
          httpClient: fake.client,
        );
    Future<Map<String, dynamic>> jcli(List<String> args) async {
      out.clear();
      expect(await cli([...args, '--json']), 0, reason: '$err');
      return jsonDecode(out.toString()) as Map<String, dynamic>;
    }

    Future<void> seedProject() async {
      final c = CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: fake.client,
      );
      final t = DateTime.utc(2026, 11, 1);
      for (final (uid, name, cats, parent) in [
        ('pc', 'Projects', [folderTag, projectsTag], null),
        ('p1', 'Proj', [folderTag], 'pc'),
      ]) {
        await c.putNote(
          Note(
            uid: uid,
            summary: name,
            categories: cats,
            parentUid: parent,
            created: t,
            lastModified: t,
          ),
          touch: false,
        );
      }
    }

    test('an update needs a project as parent', () async {
      await seedProject();
      await cli(['create', 'Plain', '--kind', 'note', '--folder']);
      expect(
        await cli([
          'create',
          'U',
          '--kind',
          'update',
          '--under',
          'Plain',
          '--health',
          'on-track',
        ]),
        isNot(0),
      );
      expect(err.toString(), contains('project'));
    });

    test('updates stay out of overview counts; delete takes them along',
        () async {
      await seedProject();
      await cli(['create', 'Plain', '--kind', 'note', '--under', 'Proj']);
      final before = (await jcli(['overview']))['total'];
      await cli([
        'create',
        'U',
        '--kind',
        'update',
        '--under',
        'Proj',
        '--health',
        'on-track',
      ]);
      final o = await jcli(['overview']);
      expect(o['total'], before);
      expect(out.toString(), isNot(contains('"U"')));
      expect(await cli(['delete', 'Proj']), 0);
      expect(await cli(['get', 'U']), isNot(0), reason: 'deleted with project');
      expect(await cli(['list', '--kind', 'update']), 0);
      expect(out.toString(), isNot(contains('U ')));
    });

    test('create, list, get round trip and exclusions', () async {
      await seedProject();
      expect(
        await cli(['create', 'U0', '--kind', 'update', '--under', 'Proj']),
        isNot(0),
        reason: 'health required',
      );
      expect(
        await cli([
          'create',
          'U1',
          '--kind',
          'update',
          '--under',
          'Proj',
          '--health',
          'sideways',
        ]),
        isNot(0),
      );
      expect(err.toString(), contains('on-track'));
      final c = await jcli([
        'create',
        'U1',
        '--kind',
        'update',
        '--under',
        'Proj',
        '--health',
        'on track',
        '--body',
        'all good',
      ]);
      expect((c['item'] as Map)['kind'], 'update');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await jcli([
        'create',
        'U2',
        '--kind',
        'update',
        '--under',
        'Proj',
        '--health',
        'at-risk',
        '--stdin',
      ]);
      await cli(['create', 'Plain', '--kind', 'note', '--under', 'Proj']);
      out.clear();
      expect(await cli(['list', '--kind', 'update', '--under', 'Proj']), 0);
      final lines = out.toString().trim().split('\n');
      expect(lines.length, 2);
      expect(lines.first, contains('U2'));
      expect(lines.first, contains('at-risk'));
      expect(lines.last, contains('on-track'));
      out.clear();
      await cli(['list']);
      expect(out.toString(), contains('Plain'));
      expect(out.toString(), isNot(contains('U1')));
      out.clear();
      await cli(['list', '--kind', 'card']);
      expect(out.toString(), isNot(contains('U1')));
      out.clear();
      expect(await cli(['get', 'U2']), 0);
      expect(out.toString(), contains('kind: update'));
      expect(out.toString(), contains('health: at-risk'));
      expect(out.toString(), contains('from stdin'));
    });
  });
}
