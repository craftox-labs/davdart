import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<String> requests = [];

http.Client davClient() => MockClient((r) async {
  requests.add('${r.method} ${r.url.path}');
  if (r.method == 'REPORT') {
    return http.Response(
      '<multistatus xmlns="DAV:"><sync-token>v1</sync-token></multistatus>',
      207,
    );
  }
  return http.Response('', 404);
});

SpaceNoteSource sourceFor(
  Source source,
  Account account,
  KeyValueStorage flags, {
  String? calendarPath,
  bool catalogCalendar = false,
}) => SpaceNoteSource(
  Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
  source: source,
  account: account,
  flags: flags,
  calendarPath: calendarPath,
  catalogCalendar: catalogCalendar,
  davBase: Uri.parse('https://fake.test/dav/'),
  httpClient: davClient(),
);

void main() {
  setUp(() => requests.clear());

  test('connect probes both collections of a paired Space', () async {
    final flags = MemoryStorage();
    const account = Account('tm', 'pw');
    const source = Source(
      collection: 'journal/',
      calendar: 'calendar/',
      account: 'tm',
    );
    final s = sourceFor(source, account, flags);
    await s.connect('journal/', 'tm', 'pw', viaAccount: true);

    expect(requests, ['REPORT /dav/journal/', 'REPORT /dav/calendar/']);
    expect(s.pairedConnected, isTrue);
    expect(
      flags.read(SpaceNoteSource.loginKey),
      contains('"calendar":"calendar/"'),
    );

    await s.sync();
    await s.syncTasks();
    await s.syncEvents();
    expect(requests.skip(2).toList(), [
      'REPORT /dav/journal/',
      'REPORT /dav/calendar/',
      'REPORT /dav/calendar/',
    ]);
  });

  test('a saved paired login restores with its calendar client', () async {
    final flags = MemoryStorage();
    flags.write(
      SpaceNoteSource.loginKey,
      '{"path":"journal/","user":"tm","account":true,'
      '"calendar":"calendar/"}',
    );
    const account = Account('tm', 'pw');
    final s = sourceFor(const Source(collection: 'journal/'), account, flags);
    expect(s.connected, isTrue);
    await s.syncTasks();
    expect(requests, ['REPORT /dav/calendar/']);
  });

  test('the catalog calendar replaces a stale saved login calendar', () async {
    final flags = MemoryStorage();
    flags.write(
      SpaceNoteSource.loginKey,
      '{"path":"journal/","user":"tm","account":true,'
      '"calendar":"old/"}',
    );
    const account = Account('tm', 'pw');
    final s = sourceFor(
      const Source(collection: 'journal/'),
      account,
      flags,
      catalogCalendar: true,
    );

    expect(s.connected, isTrue);
    expect(s.pairedConnected, isFalse);
    expect(flags.read(SpaceNoteSource.loginKey), isNot(contains('calendar')));
  });

  test('a re-pointed calendar resets the old tasks token', () async {
    final flags = MemoryStorage();
    flags.write(
      SpaceNoteSource.loginKey,
      '{"path":"journal/","user":"tm","account":true,'
      '"calendar":"old/"}',
    );
    const account = Account('tm', 'pw');
    final s = sourceFor(
      const Source(collection: 'journal/'),
      account,
      flags,
      calendarPath: 'new/',
      catalogCalendar: true,
    );
    await s.taskStore.setSyncToken('from-old-calendar');
    await s.eventStore.setSyncToken('from-old-calendar');

    expect(s.pairedConnected, isTrue);
    expect(flags.read(SpaceNoteSource.loginKey), contains('new/'));
    await s.syncAll(notes: false, tasks: true, events: true);
    expect(await s.taskStore.getSyncToken(), isNot('from-old-calendar'));
    expect(await s.eventStore.getSyncToken(), isNot('from-old-calendar'));
  });

  test('a legacy Space still uses one client for every component', () async {
    final flags = MemoryStorage();
    const account = Account('tm', 'pw');
    final s = sourceFor(const Source(collection: 'journal/'), account, flags);
    await s.connect('journal/', 'tm', 'pw', viaAccount: true);
    await s.sync();
    await s.syncTasks();
    await s.syncEvents();
    expect(requests, List.filled(4, 'REPORT /dav/journal/'));
    expect(s.pairedConnected, isFalse);
    expect(flags.read(SpaceNoteSource.loginKey), isNot(contains('calendar')));
  });
}
