import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

import 'support/fake_paired_home.dart';

CollectionService _svc(FakePairedHome s) => CollectionService(
      home: s.home,
      username: 'u',
      password: 'p',
      httpClient: s.client,
      now: () => DateTime.utc(2026, 12, 4),
    );

void main() {
  test('list folds the claimed calendar into its journal workspace', () async {
    final s = FakePairedHome();
    final all = await _svc(s).list();
    expect(all.map((c) => c.name), ['Work']);
    expect(all.single.calendarHref, s.calendarUrl);
    expect(all.single.holdsNotes, isTrue);
  });

  test('createWorkspace makes both collections and writes the pairing',
      () async {
    final s = FakePairedHome(seed: false);
    final c = await _svc(s).createWorkspace('New', id: 'new');
    expect(c.action, 'create-workspace');
    expect(c.href, Uri.parse('https://fake.test/dav/bot/new/'));
    expect(
      s.log.where((l) => l.startsWith('MKCALENDAR')),
      hasLength(2),
    );
    expect(s.log.where((l) => l.startsWith('PROPPATCH')), hasLength(1));
    final listed = await _svc(s).list();
    expect(listed.single.name, 'New');
    expect(
      listed.single.calendarHref,
      Uri.parse('https://fake.test/dav/bot/new-cal/'),
    );
  });

  test('createWorkspace rolls back a failed pair', () async {
    final s = FakePairedHome(seed: false)..failMkCalendarAt = 2;
    // Fail the second MKCALENDAR: the journal must not be left behind.
    await expectLater(
      _svc(s).createWorkspace('New'),
      throwsA(isA<CalDavException>()),
    );
    expect(s.collections, isEmpty);
    expect(s.log.where((l) => l.startsWith('DELETE')), hasLength(1));
  });

  test('a failed create surfaces its rollback error and leftover', () async {
    for (final (failAt, leftover) in [
      (1, '/dav/bot/new-cal/'),
      (2, '/dav/bot/new/'),
    ]) {
      final s = FakePairedHome(seed: false)
        ..failPropPatchAt = 1
        ..failDeleteAt = failAt;
      await expectLater(
        () => _svc(s).createWorkspace('New', id: 'new'),
        throwsA(isA<CollectionSafetyException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('rollback failed'),
            contains('503'),
            contains(leftover),
          ),
        )),
      );
      expect(s.collections.keys, {leftover});
    }
  });

  test('a dry run creates nothing; rename touches the journal name', () async {
    final s = FakePairedHome();
    final c = await _svc(s).createWorkspace('X', dryRun: true);
    expect(c.dryRun, isTrue);
    expect(s.log, isEmpty);
    final r = await _svc(s).rename(s.journalUrl, 'Renamed');
    expect(r.changes.single, contains('"Work" -> "Renamed"'));
    expect(s.collections[FakePairedHome.journalPath]?.name, 'Renamed');
    expect(s.collections[FakePairedHome.calendarPath]?.name, 'Work calendar');
  });

  test('delete backs up and removes both halves of the pair', () async {
    final s = FakePairedHome();
    s.journal
      ..ics['n.ics'] = serializeNote(Note(uid: 'n', summary: 'N'))
      ..etags['n.ics'] = '"n1"';
    s.calendar
      ..ics['t.ics'] = serializeTask(Task(uid: 't', summary: 'T'))
      ..etags['t.ics'] = '"t1"';
    final maps = <Map<String, String>>[];
    final r = await _svc(s).delete(
      s.journalUrl,
      confirmName: 'Work',
      backupDir: '/tmp/backup',
      allowNonEmpty: true,
      backupWriter: (dir, files) {
        maps.add(files);
        return files.length;
      },
    );
    expect(r.changes, contains('delete collection "Work"'));
    expect(r.changes, contains('delete collection "Work calendar"'));
    expect(r.itemCount, 2);
    expect(r.backupPaths, hasLength(2));
    expect(
      r.backupPaths!.any((p) => p.split('/').last.startsWith('j-cal-')),
      isTrue,
    );
    expect(maps.fold<int>(0, (n, m) => n + m.length), 2);
    expect(s.collections, isEmpty);
    expect(
      s.log.where((l) => l.startsWith('DELETE')).toSet(),
      {
        'DELETE ${FakePairedHome.journalPath}',
        'DELETE ${FakePairedHome.calendarPath}',
      },
    );
  });

  test('both halves are backed up and checked before either is deleted',
      () async {
    final s = FakePairedHome();
    s.journal
      ..ics['n.ics'] = serializeNote(Note(uid: 'n', summary: 'N'))
      ..etags['n.ics'] = '"n1"';
    s.calendar
      ..ics['t.ics'] = serializeTask(Task(uid: 't', summary: 'T'))
      ..etags['t.ics'] = '"t1"';
    var writes = 0;
    await expectLater(
      () => _svc(s).delete(
        s.journalUrl,
        confirmName: 'Work',
        backupDir: '/tmp/backup',
        allowNonEmpty: true,
        backupWriter: (dir, files) {
          if (++writes == 2) throw StateError('backup disk full');
          return files.length;
        },
      ),
      throwsA(isA<Exception>()),
    );
    expect(writes, 2);
    expect(s.log.where((l) => l.startsWith('DELETE')), isEmpty);
    expect(s.collections.keys,
        containsAll([FakePairedHome.journalPath, FakePairedHome.calendarPath]));
    expect(s.collections[FakePairedHome.journalPath]!.pairing, 'j-cal');
  });

  test('a calendar changing during either backup deletes nothing', () async {
    final s = FakePairedHome();
    s.calendar
      ..ics['t.ics'] = serializeTask(Task(uid: 't', summary: 'T'))
      ..etags['t.ics'] = '"t1"';
    await expectLater(
      () => _svc(s).delete(
        s.journalUrl,
        confirmName: 'Work',
        backupDir: '/tmp/backup',
        allowNonEmpty: true,
        backupWriter: (dir, files) {
          if (dir.contains('j-cal')) {
            s.calendar.external(
                'late.ics', serializeTask(Task(uid: 'late', summary: 'L')));
          }
          return files.length;
        },
      ),
      throwsA(isA<CollectionSafetyException>().having(
        (e) => e.message,
        'message',
        contains('changed while it was being backed up'),
      )),
    );
    expect(s.log.where((l) => l.startsWith('DELETE')), isEmpty);
    expect(s.collections.keys, contains(FakePairedHome.calendarPath));
  });

  test('a journal whose calendar is already gone can be deleted', () async {
    final s = FakePairedHome()..collections.remove(FakePairedHome.calendarPath);
    final r = await _svc(s).delete(
      s.journalUrl,
      confirmName: 'Work',
      backupDir: '/tmp/backup',
      backupWriter: (dir, files) => files.length,
    );
    expect(
      r.changes.join('\n'),
      contains('is already gone; deleting only the journal'),
    );
    expect(s.collections, isEmpty);
  });

  test('a shared but missing calendar does not block journal cleanup',
      () async {
    final s = FakePairedHome();
    s.addSharedJournal('/dav/bot/second/', 'Second', 'j-cal');
    s.collections.remove(FakePairedHome.calendarPath);
    await _svc(s).delete(
      s.journalUrl,
      confirmName: 'Work',
      backupDir: '/tmp/backup',
    );
    expect(s.collections.keys, {'/dav/bot/second/'});
  });

  test('a failed calendar delete leaves the pairing intact', () async {
    final s = FakePairedHome()..failDeleteAt = 1;
    await expectLater(
      () => _svc(s).delete(
        s.journalUrl,
        confirmName: 'Work',
        backupDir: '/tmp/backup',
      ),
      throwsA(isA<CollectionSafetyException>().having(
        (e) => e.message,
        'message',
        contains(FakePairedHome.journalPath),
      )),
    );
    expect(s.collections.keys, contains(FakePairedHome.calendarPath));
    expect(s.collections[FakePairedHome.journalPath]!.pairing, 'j-cal');
    expect(
      s.log.where((l) => l.startsWith('DELETE')).toSet(),
      {'DELETE ${FakePairedHome.calendarPath}'},
    );
  });

  test('a failed journal delete reports the remaining dangling pairing',
      () async {
    final s = FakePairedHome()..failDeleteAt = 2;
    await expectLater(
      () => _svc(s).delete(
        s.journalUrl,
        confirmName: 'Work',
        backupDir: '/tmp/backup',
      ),
      throwsA(isA<CollectionSafetyException>().having(
        (e) => e.message,
        'message',
        allOf(
            contains(FakePairedHome.journalPath), contains('dangling pairing')),
      )),
    );
    expect(s.collections.keys, {FakePairedHome.journalPath});
    expect(s.collections[FakePairedHome.journalPath]!.pairing, 'j-cal');
  });

  test('a calendar claimed by another journal is never touched', () async {
    final s = FakePairedHome();
    s.addSharedJournal('/dav/bot/second/', 'Second', 'j-cal');
    await expectLater(
      () => _svc(s).delete(
        s.journalUrl,
        confirmName: 'Work',
        backupDir: '/tmp/backup',
      ),
      throwsA(isA<CollectionSafetyException>().having(
        (e) => e.message,
        'message',
        contains('another journal'),
      )),
    );
    expect(s.log.where((l) => l.startsWith('DELETE')), isEmpty);
    expect(s.collections, hasLength(3));
  });

  test('delete a pair needs the journal name', () async {
    final s = FakePairedHome();
    expect(
      () => _svc(s).delete(
        s.journalUrl,
        confirmName: 'Work calendar',
        backupDir: '/tmp/backup',
      ),
      throwsA(isA<CollectionSafetyException>()),
    );
    expect(s.collections, hasLength(2));
  });
}
