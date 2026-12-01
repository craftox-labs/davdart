// The performance baseline the budgets in
// docs/2026-11-30-architecture-multi-org.md (Update 9) are measured against:
// cold start, Home's data, a project tab switch and ItemService.list, on a
// synthetic Space of 1,600 notes plus tasks, events, comments and revisions.
// Numbers are written up in docs/2026-12-01-perf-baseline.md.
//
// Opt-in: the normal suite skips the `perf` tag (apps/app/dart_test.yaml).
//
//   cd apps/app && flutter test --run-skipped test/perf
//
// These are VM numbers, not browser numbers: the app is not laid out or
// painted here, so the widget part of a tab switch and the paint part of
// Home's first paint are not in them. What is measured is the state work
// each of those needs, plus the storage parse in front of it.
// ignore_for_file: avoid_print

@Tags(['perf'])
library;

import 'dart:convert';
import 'dart:math';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/persistent_event_store.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:davdart_app/data/persistent_task_store.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../test/support/fake_caldav.dart';

/// Notes proper (60 of them folders); the shape a Space of this size has.
const nNotes = 1600;

/// Notes in the projects layer carry a project, a folder below it or a chain.
const nProjects = 12;
const nLooseFolders = 23;

/// Extra records, so the sizes match a Space in use.
const nComments = 240;
const nInbox = 40;
const nOpenInbox = 30;
const nTasks = 500;
const nEvents = 350;
const nRevisions = 150;

/// Cold runs; the tables report the median sample of each step.
const runs = 5;

/// Repeats per run for the steps cheap enough to sample often.
const repeats = 10;

/// The budgets (Update 9). Home's covers paint as well, so for the data part
/// it is an upper bound, not a pass mark.
const budgetMs = <String, double>{
  'cold start (stores + AppState.load)': 2000,
  'tab switch (state work)': 100,
  'Home data': 300,
};

const _statuses = [
  'backlog',
  'todo',
  'doing',
  'blocked',
  'review',
  'done',
  'canceled',
];
const _oddStatuses = ['waiting', 'someday', 'wip'];
const _priorities = ['high', 'medium', 'low'];

final _rnd = Random(11);
final _start = DateTime.utc(2026, 12, 1, 9);
String _pick(List<String> l) => l[_rnd.nextInt(l.length)];

// ---------------------------------------------------------------- the data

/// The synthetic Space: 1,600 notes (12 projects under one Projects container,
/// loose folders and notes), comment notes on some of them, inbox items,
/// tasks, events and revisions, all shaped like what the app writes.
class _Data {
  _Data() {
    _folders();
    _content();
    _comments();
    _inbox();
    _tasks();
    _events();
    _revisions();
  }

  final notes = <Note>[];
  final tasks = <Task>[];
  final events = <Event>[];
  final revisions = <Revision>[];

  /// The project uids, the ones a tab can open.
  final projects = <String>[];

  final _depth = <String, int>{};

  /// Parents a note may hang off: the projects layer and everything loose.
  final _projectParents = <String>[];
  final _looseParents = <String>[];

  static bool _inProjectsLayer(String uid) =>
      uid == 'pr' || (uid.startsWith('p') && uid.length > 1);

  void _folders() {
    _note('pr', 'Projects', folder: true, projects: true);
    for (var p = 0; p < nProjects; p++) {
      final uid = 'p$p';
      _note(
        uid,
        'Project $p',
        parent: 'pr',
        folder: true,
        status: _pick(_statuses),
      );
      projects.add(uid);
      for (var f = 0; f < 2; f++) {
        _note('$uid.f$f', 'Area $f of project $p', parent: uid, folder: true);
      }
    }
    for (var i = 0; i < nLooseFolders; i++) {
      // A few nested folders, so the tree has depth on the loose side too.
      final parent = i < 4 || _looseParents.isEmpty
          ? null
          : _pick(_looseParents);
      _note('lf$i', 'Folder $i', parent: parent, folder: true);
    }
  }

  void _content() {
    var i = 0;
    while (notes.length < nNotes) {
      // Most work happens per project; the rest is loose, Personal material.
      final inProject = notes.length % 5 < 3;
      final parents = inProject ? _projectParents : _looseParents;
      final parent = i++ % 7 == 0 || parents.isEmpty
          ? null
          : parents[_rnd.nextInt(parents.length)];
      final odd = _rnd.nextInt(10) == 0;
      final status = odd
          ? _pick(_oddStatuses)
          : _rnd.nextInt(5) == 0
          ? null
          : _pick(_statuses);
      _note(
        'n${notes.length}',
        'Note ${notes.length} under ${parent ?? 'top'}',
        parent: parent,
        status: status,
        priority: _rnd.nextInt(3) == 0 ? _pick(_priorities) : null,
        body:
            'Body of note ${notes.length}, the first line of it. '
            '${'The rest of the body follows here. ' * 4}'
            '\n\nA second paragraph with a list:\n'
            '- first point\n- second point\n',
        tags: _rnd.nextInt(10) < 6 ? ['t${_rnd.nextInt(8)}'] : const [],
        assignee: _rnd.nextInt(8) == 0 ? 'mk' : null,
      );
    }
  }

  void _comments() {
    for (var c = 0; c < nComments; c++) {
      final target = notes[_rnd.nextInt(notes.length)].uid;
      final body = c % 3 == 0
          ? 'Comment $c: @mk could you check this one before Friday?'
          : 'Comment $c: looks right to me, thanks.';
      notes.add(
        buildCommentNote(
          uid: 'c$c',
          targetUid: target,
          asParent: true,
          author: c.isEven ? 'tm' : 'mk',
          authorKind: 'human',
          body: body,
          mentions: mentionsIn(body),
          now: _start.add(Duration(minutes: c)),
        ),
      );
    }
  }

  void _inbox() {
    for (var k = 0; k < nInbox; k++) {
      final n = Note(
        uid: 'i$k',
        summary: 'Inbox item $k',
        description: 'Something captured on the way, item $k.',
        categories: [inboxTag],
        status: k < nOpenInbox ? 'DRAFT' : 'FINAL',
        created: _start.subtract(Duration(hours: k)),
        lastModified: _start.subtract(Duration(hours: k)),
      );
      setExtraValues(n.extraLines, inboxRecipientProperty, ['tm']);
      setExtraValues(n.extraLines, inboxFromProperty, [k.isEven ? 'tm' : 'mk']);
      setExtraValues(n.extraLines, inboxReasonProperty, [
        _pick(['captured', 'assigned', 'mention', 'notify']),
      ]);
      notes.add(n);
    }
  }

  void _tasks() {
    // A third hang off a note, as filed tasks do.
    final parents = [..._projectParents, ..._looseParents];
    for (var i = 0; i < nTasks; i++) {
      final parent = i % 3 == 0 && parents.isNotEmpty
          ? parents[_rnd.nextInt(parents.length)]
          : null;
      final due = switch (i % 5) {
        0 => ICalDate.date(2026, 11, 20 + _rnd.nextInt(9)),
        1 => ICalDate.date(2026, 12, 1 + _rnd.nextInt(10)),
        _ => null,
      };
      final t = Task(
        uid: 'k$i',
        summary: 'Task $i',
        description: 'Task body $i, with a line of what it needs.\n',
        categories: _rnd.nextInt(10) < 7 ? ['t${_rnd.nextInt(8)}'] : <String>[],
        status: 'NEEDS-ACTION',
        priority: _rnd.nextInt(3) == 0 ? 1 + _rnd.nextInt(9) : null,
        due: due,
        parentUid: parent,
        created: _start.subtract(Duration(minutes: i)),
        lastModified: _start.subtract(Duration(minutes: i)),
      );
      if (_rnd.nextInt(8) == 0) setAssigneeLine(t.extraLines, 'mk');
      // Done this week, so Home's tile counts them.
      t.setBoardStatus(
        i % 6 == 0 ? 'done' : _pick(_statuses),
        i % 6 == 0 ? _start.add(Duration(minutes: i)) : _start,
      );
      tasks.add(t);
    }
  }

  void _events() {
    String two(int v) => v.toString().padLeft(2, '0');
    for (var i = 0; i < nEvents; i++) {
      final day = 1 + i % 28;
      final hour = 8 + i % 10;
      final tz = i.isEven ? ';TZID=Europe/Berlin' : '';
      events.add(
        Event(
          uid: 'e$i',
          summary: 'Event $i',
          description: 'Event body $i',
          location: i.isEven ? 'Room ${i % 9}' : '',
          categories: ['t${_rnd.nextInt(8)}'],
          dtstart: ICalDate('202612${two(day)}T${two(hour)}0000', tz),
          dtend: ICalDate('202612${two(day)}T${two(hour + 1)}0000', tz),
          parentUid: i % 4 == 0 && _projectParents.isNotEmpty
              ? _pick(_projectParents)
              : null,
          created: _start.subtract(Duration(minutes: i)),
          lastModified: _start.subtract(Duration(minutes: i)),
        ),
      );
    }
  }

  void _revisions() {
    for (var i = 0; i < nRevisions; i++) {
      revisions.add(
        Revision(
          uid: notes[_rnd.nextInt(notes.length)].uid,
          at: _start.subtract(Duration(hours: i)),
          reason: 'merge',
          summary: 'Earlier title $i',
          body:
              'The version this note had before a merge picked the other '
              'side.\n\n${'Body line of the old copy. ' * 3}',
        ),
      );
    }
  }

  void _note(
    String uid,
    String summary, {
    String? parent,
    bool folder = false,
    bool projects = false,
    String? status,
    String? priority,
    String body = '',
    List<String> tags = const [],
    String? assignee,
  }) {
    final d = parent == null ? 0 : (_depth[parent] ?? 0) + 1;
    _depth[uid] = d;
    final head = [
      if (priority != null) 'priority: $priority',
      if (status != null) 'status: $status',
    ];
    final n = Note(
      uid: uid,
      summary: summary,
      description: head.isEmpty ? body : '${head.join('\n')}\n\n$body',
      categories: [
        if (folder) folderTag,
        if (projects) projectsTag,
        if (status != null && _statuses.contains(status)) 'status-$status',
        ...tags,
      ],
      parentUid: parent,
      created: _start.add(Duration(minutes: notes.length)),
      lastModified: _start.add(Duration(minutes: notes.length)),
      href: '/dav/c/$uid.ics',
      etag: '"e$uid"',
    );
    if (assignee != null) setAssigneeLine(n.extraLines, assignee);
    notes.add(n);
    if (!projects && d < 4) {
      (_inProjectsLayer(uid) ? _projectParents : _looseParents).add(uid);
    }
  }

  /// The stores as one saved string each, as a browser or a file holds them:
  /// notes with their revisions, tasks, events.
  ({String notes, String tasks, String events}) saved() {
    final noteStore = MemoryNoteStore();
    for (final n in notes) {
      noteStore.put(n.uid, StoredNote(local: n, base: n.copyWith()));
    }
    for (final r in revisions) {
      noteStore.addRevision(r);
    }
    final taskStore = MemoryTaskStore();
    for (final t in tasks) {
      taskStore.put(t.uid, StoredTask(local: t, base: t.copyWith()));
    }
    final eventStore = MemoryEventStore();
    for (final e in events) {
      eventStore.put(e.uid, StoredEvent(local: e, base: e.copyWith()));
    }
    return (
      notes: jsonEncode(noteStore.toJson()),
      tasks: jsonEncode(taskStore.toJson()),
      events: jsonEncode(eventStore.toJson()),
    );
  }
}

// -------------------------------------------------------------- measuring

final _samples = <String, List<double>>{};

void _record(String name, int microseconds) =>
    (_samples[name] ??= <double>[]).add(microseconds / 1000);

T _timed<T>(String name, T Function() body) {
  final w = Stopwatch()..start();
  final r = body();
  w.stop();
  _record(name, w.elapsedMicroseconds);
  return r;
}

Future<T> _timedAsync<T>(String name, Future<T> Function() body) async {
  final w = Stopwatch()..start();
  final r = await body();
  w.stop();
  _record(name, w.elapsedMicroseconds);
  return r;
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// The storage an installed Space has: the saved text of notes, tasks and
/// events. Rebuilt per run, so every run parses it from the string.
MemoryStorage _storage(({String notes, String tasks, String events}) s) =>
    MemoryStorage()
      ..write('davdart.space.v1', s.notes)
      ..write('tasks.v1', s.tasks)
      ..write('events.v1', s.events);

AppState _appState(
  ({
    PersistentNoteStore notes,
    PersistentTaskStore tasks,
    PersistentEventStore events,
  })
  stores,
  MemoryStorage prefs,
) => AppState(
  SpaceNoteSource(
    Space(SpaceConfig(id: 'perf', name: 'Perf'), stores.notes),
    taskStore: stores.tasks,
    eventStore: stores.events,
  ),
  prefs: prefs,
);

/// What HomePage reads on its first frame (apps/app/lib/ui/home_page.dart):
/// the tile counts, the loose lists and the inbox card.
int _home(AppState s, DateTime now) {
  var n = 0;
  final open = s.personalOpenTasks(now);
  n += open.length;
  n += s.personalOverdue(now).length;
  n += s.personalDoneThisWeek(now).length;
  n += s.projectIndex.projects().length;
  final personal = s.personalContainer?.uid;
  bool loose(String uid) => !s.inProjectsLayer(uid);
  for (final t in open) {
    if (loose(t.uid) && s.isMine(t)) n++;
  }
  for (final note in s.notes) {
    if (!AppState.isFolder(note) &&
        note.uid != personal &&
        loose(note.uid) &&
        s.isMine(note)) {
      n++;
    }
  }
  for (final e in s.events) {
    if (loose(e.uid) && s.isMine(e)) n++;
  }
  n += s.inboxOpen.length;
  return n;
}

/// What the project page reads after a tab switch (project_overview.dart):
/// its sections' lists, its counts and its inbox.
int _projectPage(AppState s, String uid, DateTime now) {
  final stats = s.projectIndex.statsOf(uid);
  final counts = s.projectTaskCounts(uid, now);
  return s.openTasks(now).length +
      s.notesInScope.length +
      s.scopedTasks.length +
      s.scopedEvents.length +
      s.inboxOfProject(uid).length +
      stats.total +
      counts.total;
}

void main() {
  test('perf baseline: the state work behind the budgets', () async {
    final setup = Stopwatch()..start();
    final data = _Data();
    final saved = data.saved();
    final sizes =
        'notes ${(saved.notes.length / 1024).round()} KiB, '
        'tasks ${(saved.tasks.length / 1024).round()} KiB, '
        'events ${(saved.events.length / 1024).round()} KiB';
    final now = _start;
    final prefs = MemoryStorage();
    expect(data.notes.length, nNotes + nComments + nInbox);
    expect(data.tasks.length, nTasks);
    expect(data.events.length, nEvents);
    expect(data.projects.length, nProjects);

    // The collection ItemService reads, the same items over CalDAV.
    final fake = FakeCalDav();
    for (final n in data.notes) {
      fake.external('${n.uid}.ics', serializeNote(n));
    }
    for (final t in data.tasks) {
      fake.external('${t.uid}.ics', serializeTask(t));
    }
    for (final e in data.events) {
      fake.external('${e.uid}.ics', serializeEvent(e));
    }
    final svc = ItemService(
      CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: fake.client,
      ),
    );
    setup.stop();

    for (var run = 0; run < runs; run++) {
      // Cold start: the stores as the app opens them, then the first load.
      final cold = Stopwatch()..start();
      final s = _storage(saved);
      final stores = _timed('store open: notes + tasks + events', () {
        final notes = PersistentNoteStore(s);
        final tasks = PersistentTaskStore(s, key: 'tasks.v1');
        final events = PersistentEventStore(s, key: 'events.v1');
        return (notes: notes, tasks: tasks, events: events);
      });
      final state = _appState(stores, prefs);
      await _timedAsync('AppState.load (first pump)', state.load);
      cold.stop();
      _record('cold start (stores + AppState.load)', cold.elapsedMicroseconds);
      // Comment and inbox notes are loaded but are not content notes.
      expect(state.notes.length, nNotes);
      expect(state.tasks.length, nTasks);
      expect(state.events.length, nEvents);
      expect(state.inboxOpen.length, nOpenInbox);

      // Home, recomputed as it is on every rebuild.
      for (var i = 0; i < repeats; i++) {
        final n = _timed('Home data', () => _home(state, now));
        expect(n, greaterThan(0));
      }

      // A project tab switch: the scope moves, then the page's data.
      state.openProjectTab(data.projects[0]);
      state.openProjectTab(data.projects[1]);
      for (var i = 0; i < repeats; i++) {
        final uid = data.projects[i % 2];
        final tab = state.tabs.firstWhere((t) => t.id == uid);
        final w = Stopwatch()..start();
        await state.activateTab(tab);
        final n = _projectPage(state, uid, now);
        w.stop();
        _record('tab switch (state work)', w.elapsedMicroseconds);
        expect(n, greaterThan(0));
      }

      // One edit through the persistent store: everything is serialized
      // again (the storage finding in Update 10).
      final edit = state.notes
          .firstWhere((n) => !AppState.isFolder(n))
          .copyWith();
      edit.description = '${edit.description}\nEdited in the benchmark.';
      await _timedAsync(
        'store save after one edit',
        () => stores.notes.put(edit.uid, StoredNote(local: edit, base: edit)),
      );

      // The core's read of the same set over CalDAV.
      final page = await _timedAsync(
        'ItemService.list (500)',
        () => svc.list(limit: 500),
      );
      expect(page.items.length, 500);
      await _timedAsync(
        'ItemService.list(under: a project)',
        () => svc.list(under: data.projects[0], limit: 500),
      );
      state.dispose();
    }

    _print(setup, sizes);
  }, timeout: const Timeout(Duration(minutes: 10)));
}

void _print(Stopwatch setup, String sizes) {
  final w = _samples.keys.map((k) => k.length).reduce(max);
  final budgetW = budgetMs.values
      .map((b) => b.round().toString().length)
      .reduce(max);
  final out = StringBuffer()
    ..writeln('')
    ..writeln(
      'perf baseline: VM, no browser, $runs runs '
      '($repeats repeats for the cheap steps), median ms',
    )
    ..writeln(
      'data: $nNotes notes ($nProjects projects, '
      '${nLooseFolders + nProjects * 3 + 1} folders), $nComments comment '
      'notes, $nInbox inbox notes, $nTasks tasks, $nEvents events, '
      '$nRevisions revisions',
    )
    ..writeln('saved: $sizes')
    ..writeln('setup ${(setup.elapsedMicroseconds / 1000).round()} ms')
    ..writeln('')
    ..writeln(
      '${'step'.padRight(w)}  median     min     max'
      '${'budget'.padLeft(budgetW + 3)}',
    );
  for (final e in _samples.entries) {
    final v = e.value;
    final median = _median(v);
    final budget = budgetMs[e.key];
    out.writeln(
      '${e.key.padRight(w)}  ${median.toStringAsFixed(1).padLeft(6)}  '
      '${v.reduce(min).toStringAsFixed(1).padLeft(6)}  '
      '${v.reduce(max).toStringAsFixed(1).padLeft(6)}'
      '${budget == null ? '' : '${budget.round()}'.padLeft(budgetW + 3)}'
      '${budget == null
          ? ''
          : median > budget
          ? '  OVER'
          : '  ok'}',
    );
  }
  out.writeln('');
  // One print: the test reporter keeps multi-line output together.
  print(out.toString());
}
