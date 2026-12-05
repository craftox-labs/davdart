import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:http/http.dart' as http;

import 'key_value_storage.dart';

/// Where the app gets notes from. The dev build reads the board server's
/// read-only feed; the real app will read a local Space.
abstract class NoteSource {
  Future<List<Note>> load();
}

/// Notes from the JSON feed at `/api/notes` on the same origin.
class ApiNoteSource implements NoteSource {
  ApiNoteSource({Uri? url, http.Client? client})
    : url = url ?? Uri.base.resolve('/api/notes'),
      _client = client ?? http.Client();

  final Uri url;
  final http.Client _client;

  @override
  Future<List<Note>> load() async {
    final r = await _client.get(url);
    if (r.statusCode != 200) {
      throw Exception('Notes feed answered ${r.statusCode}');
    }
    return parseNotesJson(utf8.decode(r.bodyBytes));
  }
}

/// Reads the feed, skipping entries that are not usable (no uid, bad date)
/// instead of failing the whole load.
List<Note> parseNotesJson(String body) {
  DateTime? date(Object? v) => v is String ? DateTime.tryParse(v) : null;
  final out = <Note>[];
  final seen = <String>{};
  for (final j in jsonDecode(body) as List<dynamic>) {
    if (j is! Map<String, dynamic>) continue;
    final uid = j['uid'];
    if (uid is! String || uid.isEmpty || !seen.add(uid)) continue;
    out.add(
      Note(
        uid: uid,
        summary: (j['title'] as String?) ?? '',
        description: (j['body'] as String?) ?? '',
        categories: [for (final t in (j['tags'] as List<dynamic>? ?? [])) '$t'],
        status: j['status'] as String?,
        parentUid: j['parent'] as String?,
        created: date(j['created']),
        lastModified: date(j['modified']),
      ),
    );
  }
  return out;
}

/// The source of an app with no Space open: no notes, read-only.
class EmptyNoteSource implements NoteSource {
  const EmptyNoteSource();
  @override
  Future<List<Note>> load() async => const [];
}

/// A source the app can also write to.
abstract class EditableNoteSource implements NoteSource {
  Future<Note> save(Note note);
  Future<void> delete(String uid);
}

/// One component's part of a combined sync. An error here is kept per
/// component so the app can show the same message it showed when that
/// component had its own request and its own try/catch.
class ComponentSyncOutcome {
  const ComponentSyncOutcome({this.report, this.error});

  final SyncReport? report;
  final Object? error;

  bool get failed => error != null;
}

/// The three components' outcomes from one sync pass. A null outcome means
/// that component was not asked to sync.
class SpaceSyncOutcome {
  const SpaceSyncOutcome({this.notes, this.tasks, this.events});

  final ComponentSyncOutcome? notes;
  final ComponentSyncOutcome? tasks;
  final ComponentSyncOutcome? events;
}

/// Notes held in a local [Space]. Edits go through the Space (and so the sync
/// engine), never to the network, until a server is connected. The first time
/// the Space is empty and a [seed] source is given, its notes are copied in
/// once; [flags] remembers that (and the server login) across restarts, so
/// deleting every note does not bring the seed back.
/// The server login shared by every account Space on this device.
class Account {
  const Account(this.user, this.password);
  final String user;
  final String password;
}

/// [href] as a path relative to the proxy root [base], the form
/// [SpaceNoteSource.connect] accepts.
String davPath(Uri base, Uri href) => href.path.startsWith(base.path)
    ? href.path.substring(base.path.length)
    : href.path.replaceFirst(RegExp('^/+'), '');

/// A collection offered in the Connect dialog.
class FoundCollection {
  const FoundCollection(
    this.name,
    this.path, {
    this.notes = true,
    this.tasks = true,
    this.events = true,
    this.calendarHref,
    this.calendarMissing = false,
    this.isUserSpace = false,
    this.userSpaceOwner,
    this.description = '',
    this.color = '',
    this.icon = '',
  });
  final String name;
  final String path;

  /// Which components (VJOURNAL, VTODO, VEVENT) the server collection takes.
  final bool notes, tasks, events;

  /// The paired calendar path, when the journal collection claims one.
  final String? calendarHref;

  /// True when the claimed calendar was not among the discovered collections.
  final bool calendarMissing;

  /// True when the journal carries the server's user-space marker.
  final bool isUserSpace;

  /// Owner username from that marker, null when the collection is not a user
  /// space.
  final String? userSpaceOwner;

  /// The workspace description from the collection's DAVDART property.
  final String description;

  /// The workspace colour key and icon name from the DAVDART properties
  /// (empty when absent).
  final String color, icon;
}

class SpaceNoteSource implements EditableNoteSource {
  SpaceNoteSource(
    this.space, {
    Source? source,
    this.account,
    this.seed,
    this.flags,
    Uri? davBase,
    this.httpClient,
    String? calendarPath,

    /// The catalog, not a saved login, decides this Space's pairing. Its
    /// value wins when the server moves or removes the pair.
    bool catalogCalendar = false,
    TaskStore? taskStore,
    EventStore? eventStore,
  }) : source = source ?? Source(account: account?.user),
       calendar = calendarPath ?? source?.calendar,
       davBase = davBase ?? Uri.base.resolve('/dav/'),
       taskStore = taskStore ?? MemoryTaskStore(),
       eventStore = eventStore ?? MemoryEventStore() {
    final saved = flags?.read(loginKey);
    if (saved != null && saved.isNotEmpty) {
      try {
        final j = jsonDecode(saved) as Map<String, dynamic>;
        // An account Space keeps no password of its own: it borrows the
        // account's, and goes back to local when that is signed out.
        final pw = j['account'] == true
            ? account!.password
            : j['password'] as String;
        final user = j['account'] == true
            ? this.source.account ?? account!.user
            : j['user'] as String;
        _login = (j['path'] as String, user);
        final client = _clientFor(j['path'] as String, user, pw);
        var savedCalendar = j['calendar'] is String
            ? j['calendar'] as String
            : calendar;
        if (catalogCalendar && savedCalendar != calendar) {
          // The catalog saw the server's current pairing. Rewrite the login
          // and drop the old collection's sync bases before the next sync.
          _calendarChanged = true;
          final updated = Map<String, dynamic>.from(j);
          if (calendar == null) {
            updated.remove('calendar');
          } else {
            updated['calendar'] = calendar;
          }
          flags?.write(loginKey, jsonEncode(updated));
          savedCalendar = calendar;
        }
        final calClient = savedCalendar == null
            ? null
            : _clientFor(savedCalendar, user, pw);
        space.connectExisting(client);
        _paired = calClient != null;
        _useCalendarClient(calClient ?? client);
      } catch (_) {
        flags?.write(loginKey, '');
      }
    }
  }

  final Space space;

  /// The Space's source: its account, collection, component set and kind in
  /// one descriptor, shared with the CLI and MCP server.
  final Source source;

  /// The signed-in account's credential (user and password) this Space
  /// borrows, or null for a local Space. The user name is also
  /// [source.account]; the password lives here once per device.
  final Account? account;

  /// The Space's tasks (VTODO in the same collection as its notes).
  final TaskStore taskStore;
  TaskSyncEngine? _taskEngine;
  CalDavClient? _taskClient;
  CalDavClient? _calClient;
  bool _paired = false;
  bool _calendarChanged = false;

  void _useTaskClient(CalDavClient? c) {
    _taskClient = c;
    _taskEngine = null;
  }

  /// True while tasks and events are pointed at a separate calendar client.
  bool get pairedConnected => _paired && _calClient != null;

  /// Points tasks and events at the paired calendar; legacy Spaces use the
  /// journal client for all three, exactly as before.
  void _useCalendarClient(CalDavClient? c) {
    _calClient = c;
    _useTaskClient(c);
    _useEventClient(c);
  }

  // Local edits never touch the network, so the offline engine's client is
  // a placeholder (same as Space does for notes).
  TaskSyncEngine get _tasks => _taskEngine ??= TaskSyncEngine(
    _taskClient ??
        CalDavClient(
          collection: Uri.parse('http://localhost/'),
          username: '',
          password: '',
        ),
    taskStore,
  );

  Future<List<Task>> loadTasks() => _tasks.tasks();

  /// Who is writing (the app user), so every save of a note, task or event
  /// adds its change to the item's own activity trail. Set by the app state.
  ActivityStamper? get stamper => space.stamper;
  set stamper(ActivityStamper? v) => space.stamper = v;

  Future<Task> saveTask(Task t) async {
    final st = stamper;
    if (st != null) {
      final before = (await taskStore.get(t.uid))?.local;
      t = t.copyWith();
      st.stamp(before, t, t.extraLines);
    }
    return _tasks.save(t);
  }

  Future<void> deleteTask(String uid) => _tasks.delete(uid);

  /// Syncs the tasks with the server; null for a local Space. Independent of
  /// the notes' [sync]: callers run both and treat a task failure as
  /// non-fatal.
  Future<SyncReport?> syncTasks() async {
    if (_taskClient == null) return null;
    return _tasks.sync();
  }

  Future<List<Revision>> taskRevisions(String uid) => taskStore.revisions(uid);

  // Writes only when there is something to clear, so a Space without tasks
  // never gets a tasks key.
  Future<void> _clearTaskToken() async {
    if (await taskStore.getSyncToken() != null) {
      await taskStore.setSyncToken(null);
    }
  }

  /// Like [Space.attach] for tasks: every task counts as not yet on the
  /// server, so the first sync sends them and merges by UID.
  Future<void> _attachTasks({bool keepDeleted = false}) async {
    for (final s in await taskStore.all()) {
      if (keepDeleted && s.deleted) continue;
      s.base = null;
      s.local.href = null;
      s.local.etag = null;
      s.dirty = !s.deleted;
      if (s.deleted) {
        await taskStore.remove(s.local.uid);
      } else {
        await taskStore.put(s.local.uid, s);
      }
    }
    await _clearTaskToken();
  }

  /// The Space's events (VEVENT in the same collection as its notes).
  final EventStore eventStore;
  EventSyncEngine? _eventEngine;
  CalDavClient? _eventClient;

  void _useEventClient(CalDavClient? c) {
    _eventClient = c;
    _eventEngine = null;
  }

  EventSyncEngine get _events => _eventEngine ??= EventSyncEngine(
    _eventClient ??
        CalDavClient(
          collection: Uri.parse('http://localhost/'),
          username: '',
          password: '',
        ),
    eventStore,
  );

  Future<List<Event>> loadEvents() => _events.events();
  Future<Event> saveEvent(Event e) async {
    final st = stamper;
    if (st != null) {
      final before = (await eventStore.get(e.uid))?.local;
      e = e.copyWith();
      st.stamp(before, e, e.extraLines);
    }
    return _events.save(e);
  }

  Future<void> deleteEvent(String uid) => _events.delete(uid);

  /// Syncs the events with the server; null for a local Space. Independent of
  /// the notes' and tasks' sync: a failure here is non-fatal for them.
  Future<SyncReport?> syncEvents() async {
    if (_eventClient == null) return null;
    return _events.sync();
  }

  Future<List<Revision>> eventRevisions(String uid) =>
      eventStore.revisions(uid);

  Future<void> _clearEventToken() async {
    if (await eventStore.getSyncToken() != null) {
      await eventStore.setSyncToken(null);
    }
  }

  /// Like [Space.attach] for events: every event counts as not yet on the
  /// server, so the first sync sends them and merges by UID.
  Future<void> _attachEvents({bool keepDeleted = false}) async {
    for (final s in await eventStore.all()) {
      if (keepDeleted && s.deleted) continue;
      s.base = null;
      s.local.href = null;
      s.local.etag = null;
      s.dirty = !s.deleted;
      if (s.deleted) {
        await eventStore.remove(s.local.uid);
      } else {
        await eventStore.put(s.local.uid, s);
      }
    }
    await _clearEventToken();
  }

  /// The read-only seed whose notes are copied in once, when the Space
  /// starts empty and [flags] has not remembered the seeding.
  final NoteSource? seed;
  final KeyValueStorage? flags;

  /// For tests: the HTTP client the server connection uses.
  final http.Client? httpClient;

  /// Where the board server's `/dav/` proxy lives (same origin as the app).
  final Uri davBase;
  bool _seeded = false;
  (String, String)? _login;

  static const _seededKey = 'davdart.seeded.v1';
  static const loginKey = 'davdart.server.v1';
  static const lastServerKey = 'davdart.lastserver.v1';

  /// Set by the catalog when it adopts a recreated, empty collection pair for
  /// this Space. The next sync counts every local item as not yet on the
  /// server, so a full listing re-uploads them instead of reading their
  /// absence as remote deletions. Items another device deleted before the
  /// recreating device synced them are sent back too.
  static const resyncKey = 'davdart.resync.v1';

  bool get connected => _login != null;

  /// An account Space that has not synced yet and must attach first.
  bool get needsFirstConnect =>
      _login == null && source.account != null && source.collection != null;

  Future<void> connectAccount() => connect(
    source.collection!,
    source.account!,
    account!.password,
    viaAccount: true,
    calendarPath: calendar,
  );

  /// The paired calendar collection path, or null for a legacy one-collection
  /// Space. Notes stay on [source.collection].
  final String? calendar;

  /// The server collection path and user, when connected.
  String? get serverLabel =>
      _login == null ? null : '${_login!.$2} @ ${_login!.$1}';

  CalDavClient _clientFor(String path, String user, String password) =>
      CalDavClient(
        collection: davBase.resolve(path.replaceFirst(RegExp('^/+'), '')),
        username: user,
        password: password,
        client: httpClient,
      );

  /// Collections the login can see, by name, as paths [connect] accepts.
  Future<List<FoundCollection>> discover(String user, String password) async {
    final found = await CalDavClient.discover(
      davBase.resolve('${Uri.encodeComponent(user)}/'),
      username: user,
      password: password,
      client: httpClient,
    );
    return [
      for (final c in found)
        if (c.holdsNotes || c.holdsTasks || c.holdsEvents)
          FoundCollection(
            c.name,
            davPath(davBase, c.href),
            notes: c.holdsNotes,
            tasks: c.holdsTasks,
            events: c.holdsEvents,
            isUserSpace: c.isUserSpace,
            userSpaceOwner: c.userSpace,
            description: c.description,
            color: c.color,
            icon: c.icon,
          ),
    ];
  }

  /// Checks the login against the server, then attaches this Space to it.
  /// Throws (and changes nothing) if the server refuses.
  ///
  /// With [replaceLocal] the local notes are dropped first, so the Space
  /// becomes a copy of the server's (nothing local is sent).
  Future<void> connect(
    String path,
    String user,
    String password, {
    bool replaceLocal = false,
    bool viaAccount = false,
    String? calendarPath,
  }) async {
    final client = _clientFor(path, user, password);
    if (source.components.notes) {
      await client.listNotes();
    } else if (source.components.tasks) {
      await client.listTasks();
    } else {
      await client.listEvents();
    }
    final calPath = calendarPath ?? calendar;
    final calClient = calPath == null
        ? null
        : _clientFor(calPath, user, password);
    if (calClient != null) {
      // A paired calendar is checked before anything is attached or dropped.
      if (source.components.tasks) {
        await calClient.listTasks();
      } else {
        await calClient.listEvents();
      }
    }
    flags?.write(resyncKey, '');
    if (replaceLocal) {
      for (final n in await space.store.all()) {
        await space.store.remove(n.local.uid);
      }
      for (final t in await taskStore.all()) {
        await taskStore.remove(t.local.uid);
      }
      await _clearTaskToken();
      for (final e in await eventStore.all()) {
        await eventStore.remove(e.local.uid);
      }
      await _clearEventToken();
      _markSeeded();
    }
    // Reconnecting to the collection this Space last synced with keeps the
    // sync bases, so notes deleted on the server meanwhile are removed here
    // instead of being sent back, and edits made while offline merge normally.
    final same =
        !replaceLocal &&
        flags?.read(lastServerKey) == client.collection.toString();
    if (same) {
      space.connectExisting(client);
    } else {
      await space.attach(client);
      await _attachTasks();
      await _attachEvents();
    }
    _paired = calClient != null;
    _useCalendarClient(calClient ?? client);
    flags?.write(lastServerKey, client.collection.toString());
    _login = (path, user);
    flags?.write(
      loginKey,
      jsonEncode({
        'path': path,
        'user': user,
        if (viaAccount) 'account': true else 'password': password,
        if (calPath != null) 'calendar': calPath,
      }),
    );
  }

  Future<void> disconnect() async {
    flags?.write(resyncKey, '');
    await space.detach();
    _paired = false;
    _calClient = null;
    _useTaskClient(null);
    await _clearTaskToken();
    _useEventClient(null);
    await _clearEventToken();
    _login = null;
    flags?.write(loginKey, '');
  }

  Future<SyncReport?> sync() => space.sync();

  /// One sync pass for the requested components. When they all share the
  /// attached client and one non-empty sync token, one REPORT is fetched and
  /// its response is applied by each component's engine in turn. Otherwise
  /// the three single-component entry points are used exactly as before:
  /// an initial (null) token, a token mismatch or a missing shared client
  /// makes one shared request unsafe.
  ///
  /// Fetch failures hit every requested component; an apply or push failure
  /// is isolated to the component whose store raised it. Per-component
  /// reports and errors are returned rather than thrown so callers can keep
  /// their existing messages and continue loading the other components.
  Future<SpaceSyncOutcome> syncAll({
    required bool notes,
    required bool tasks,
    required bool events,
  }) async {
    if (!connected || (!notes && !tasks && !events)) {
      return const SpaceSyncOutcome();
    }
    final client0 = space.client;
    if (client0 != null && (flags?.read(resyncKey) ?? '').isNotEmpty) {
      await space.attach(client0);
      await _attachTasks();
      await _attachEvents();
      flags?.write(resyncKey, '');
      _calendarChanged = false;
    }
    if (_calendarChanged) {
      // Tokens belong to the old calendar. Without this a full listing on
      // the new one looks like remote deletions of every local task/event.
      // Local items also count as unsynced, so those missing from the new
      // calendar are uploaded rather than dropped. Pending local deletions
      // are left as they were (unchanged behaviour): they are not sent to
      // the new calendar, and one the new calendar holds is restored.
      // Merging against an empty base can also bring back a field another
      // device cleared there.
      await _attachTasks(keepDeleted: true);
      await _attachEvents(keepDeleted: true);
      _calendarChanged = false;
    }
    if (pairedConnected) {
      return _syncPaired(notes: notes, tasks: tasks, events: events);
    }
    final client = space.client;
    final token =
        client != null &&
            identical(client, _taskClient) &&
            identical(client, _eventClient)
        ? await _commonToken(notes: notes, tasks: tasks, events: events)
        : null;
    if (client == null || token == null) {
      return _syncSeparately(notes: notes, tasks: tasks, events: events);
    }

    late SyncBundle bundle;
    String? usedToken = token;
    try {
      // The retry sits inside the catch boundary on purpose: a second
      // rejection or a transport error on it is the same per-component
      // failure as a failure on the first request.
      try {
        bundle = await client.syncAll(
          syncToken: token,
          notes: notes,
          tasks: tasks,
          events: events,
        );
      } on SyncTokenInvalid {
        usedToken = null;
        bundle = await client.syncAll(
          notes: notes,
          tasks: tasks,
          events: events,
        );
      }
    } catch (e) {
      final failed = ComponentSyncOutcome(error: e);
      return SpaceSyncOutcome(
        notes: notes ? failed : null,
        tasks: tasks ? failed : null,
        events: events ? failed : null,
      );
    }
    final empty =
        notes &&
        tasks &&
        events &&
        _noItems(bundle.notes.changed, bundle.notes.unparsableHrefs) &&
        _noItems(bundle.tasks.changed, bundle.tasks.unparsableHrefs) &&
        _noItems(bundle.events.changed, bundle.events.unparsableHrefs);
    return SpaceSyncOutcome(
      notes: notes
          ? await _applied(
              () => space.applyFetchedAndPush(
                bundle.notes,
                tokenUsed: usedToken,
                collectionEmpty: empty,
              ),
            )
          : null,
      tasks: tasks
          ? await _applied(
              () => _tasks.applyFetchedAndPush(
                bundle.tasks,
                tokenUsed: usedToken,
                collectionEmpty: empty,
              ),
            )
          : null,
      events: events
          ? await _applied(
              () => _events.applyFetchedAndPush(
                bundle.events,
                tokenUsed: usedToken,
                collectionEmpty: empty,
              ),
            )
          : null,
    );
  }

  /// Paired Spaces use two fetches: the journal for notes, the calendar for
  /// tasks and events. Each pass has its own store token and its own deleted
  /// hrefs, so a deletion in one collection can never reach the other's
  /// store. The shared-token shortcut is only safe within the calendar pass.
  Future<SpaceSyncOutcome> _syncPaired({
    required bool notes,
    required bool tasks,
    required bool events,
  }) async {
    final journal = space.client;
    final calendar = _calClient;
    if (journal == null || calendar == null) {
      final failed = ComponentSyncOutcome(error: StateError('Not connected'));
      return SpaceSyncOutcome(
        notes: notes ? failed : null,
        tasks: tasks ? failed : null,
        events: events ? failed : null,
      );
    }

    ComponentSyncOutcome? noteOutcome;
    if (notes) {
      final token = await _commonToken(
        notes: true,
        tasks: false,
        events: false,
      );
      noteOutcome = await _applied(() async {
        late SyncResult fetched;
        var usedToken = token;
        try {
          fetched = await journal.sync(syncToken: token);
        } on SyncTokenInvalid {
          usedToken = null;
          fetched = await journal.sync();
        }
        return space.applyFetchedAndPush(
          fetched,
          tokenUsed: usedToken,
          collectionEmpty: _noItems(fetched.changed, fetched.unparsableHrefs),
        );
      });
    }

    final calendarToken = await _commonToken(
      notes: false,
      tasks: tasks,
      events: events,
    );
    var usedToken = calendarToken;
    SyncBundle? bundle;
    Object? calendarError;
    try {
      try {
        bundle = await calendar.syncAll(
          syncToken: calendarToken,
          notes: false,
          tasks: tasks,
          events: events,
        );
      } on SyncTokenInvalid {
        usedToken = null;
        bundle = await calendar.syncAll(
          notes: false,
          tasks: tasks,
          events: events,
        );
      }
    } catch (e) {
      calendarError = e;
    }
    if (bundle == null) {
      final failed = ComponentSyncOutcome(error: calendarError);
      return SpaceSyncOutcome(
        notes: noteOutcome,
        tasks: tasks ? failed : null,
        events: events ? failed : null,
      );
    }
    final empty =
        tasks &&
        events &&
        _noItems(bundle.tasks.changed, bundle.tasks.unparsableHrefs) &&
        _noItems(bundle.events.changed, bundle.events.unparsableHrefs);
    return SpaceSyncOutcome(
      notes: noteOutcome,
      tasks: tasks
          ? await _applied(
              () => _tasks.applyFetchedAndPush(
                bundle!.tasks,
                tokenUsed: usedToken,
                collectionEmpty: empty,
              ),
            )
          : null,
      events: events
          ? await _applied(
              () => _events.applyFetchedAndPush(
                bundle!.events,
                tokenUsed: usedToken,
                collectionEmpty: empty,
              ),
            )
          : null,
    );
  }

  static bool _noItems(List<Object?> changed, List<String> unparsable) =>
      changed.isEmpty && unparsable.isEmpty;

  Future<String?> _commonToken({
    required bool notes,
    required bool tasks,
    required bool events,
  }) async {
    try {
      final tokens = <String?>[];
      if (notes) tokens.add(await space.store.getSyncToken());
      if (tasks) tokens.add(await taskStore.getSyncToken());
      if (events) tokens.add(await eventStore.getSyncToken());
      final shared = tokens
          .map((t) => t == null || t.isEmpty ? null : t)
          .toSet();
      // A null token means full listing. Let each store do its own deletion
      // detection instead of assuming the three local bases agree.
      if (shared.length != 1 || shared.single == null) return null;
      return shared.single;
    } catch (_) {
      // A store that cannot read its token must not abort a whole pass; the
      // separate path still isolates each component's read failure.
      return null;
    }
  }

  Future<ComponentSyncOutcome> _applied(
    Future<SyncReport?> Function() apply,
  ) async {
    try {
      return ComponentSyncOutcome(report: await apply());
    } catch (e) {
      return ComponentSyncOutcome(error: e);
    }
  }

  Future<SpaceSyncOutcome> _syncSeparately({
    required bool notes,
    required bool tasks,
    required bool events,
  }) async {
    return SpaceSyncOutcome(
      notes: notes ? await _applied(sync) : null,
      tasks: tasks ? await _applied(syncTasks) : null,
      events: events ? await _applied(syncEvents) : null,
    );
  }

  bool get _wasSeeded => _seeded || flags?.read(_seededKey) == '1';

  void _markSeeded() {
    _seeded = true;
    flags?.write(_seededKey, '1');
  }

  @override
  Future<List<Note>> load() async {
    var notes = await space.notes();
    if (notes.isNotEmpty) {
      _markSeeded();
    } else if (seed != null && !_wasSeeded) {
      for (final n in await seed!.load()) {
        await space.save(n);
      }
      _markSeeded();
      notes = await space.notes();
    }
    return notes;
  }

  @override
  Future<Note> save(Note note) => space.save(note);

  @override
  Future<void> delete(String uid) => space.delete(uid);

  /// How many notes have local changes the server has not received yet
  /// (0 when not connected: a local Space has no server copy to lag behind).
  Future<int> unsyncedCount() async => connected ? localChangeCount() : 0;

  /// Entries with local changes (edited, created or deleted since the last
  /// sync), counted from the stores, so it works without a connection (a
  /// Space that is not open has none).
  Future<int> localChangeCount() async {
    var n = 0;
    for (final e in await space.store.all()) {
      if (e.dirty || e.deleted) n++;
    }
    for (final e in await taskStore.all()) {
      if (e.dirty || e.deleted) n++;
    }
    for (final e in await eventStore.all()) {
      if (e.dirty || e.deleted) n++;
    }
    return n;
  }

  /// All items held on this device (notes, tasks, events), not counting
  /// those deleted locally: what removing the Space from this device drops.
  Future<int> localItemCount() async {
    var n = 0;
    for (final e in await space.store.all()) {
      if (!e.deleted) n++;
    }
    for (final e in await taskStore.all()) {
      if (!e.deleted) n++;
    }
    for (final e in await eventStore.all()) {
      if (!e.deleted) n++;
    }
    return n;
  }

  /// Earlier versions kept when a sync merge had to pick a winner.
  Future<List<Revision>> revisions(String uid) => space.store.revisions(uid);
}
