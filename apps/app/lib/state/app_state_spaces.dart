part of 'app_state.dart';

/// What the open Space was last known to hold, for a Space that is NOT open:
/// its notes, tasks and events and its inbox notes. Home's Inbox, the Inbox
/// page, the rail badge and "Assigned to me" read these next to the open
/// Space's own session, so they cover every Space. Read-only data: writes go
/// to the Space's source and the snapshot is rebuilt from it.
class SpaceSnapshot {
  SpaceSnapshot(
    this.spaceId, {
    required this.notes,
    required this.tasks,
    required this.events,
    required this.inbox,
  });

  /// The snapshot of an open [session] (the Space it holds when it is left).
  factory SpaceSnapshot.of(String spaceId, WorkspaceSession s) =>
      SpaceSnapshot(
        spaceId,
        notes: s.notes,
        tasks: s.tasks,
        events: s.events,
        inbox: Map.of(s.inboxNotes),
      );

  /// Splits a note [loaded] list the way a session does: content notes, and
  /// inbox notes by uid.
  factory SpaceSnapshot.load(
    String spaceId,
    List<Note> loaded, {
    List<Task> tasks = const [],
    List<Event> events = const [],
  }) => SpaceSnapshot(
    spaceId,
    notes: [
      for (final n in loaded)
        if (!isViewNote(n) && !isThreadNote(n)) n,
    ],
    tasks: tasks,
    events: events,
    inbox: {
      for (final n in loaded)
        if (isInboxNote(n)) n.uid: n,
    },
  );

  final String spaceId;
  final List<Note> notes;
  final List<Task> tasks;
  final List<Event> events;
  final Map<String, Note> inbox;

  late final ProjectIndex projectIndex = ProjectIndex(notes, tasks, events);

  /// Whether this Space holds an item (note, task or event) with [uid].
  bool has(String uid) =>
      notes.any((n) => n.uid == uid) ||
      tasks.any((t) => t.uid == uid) ||
      events.any((e) => e.uid == uid);
}

/// An item assigned to the user, with the Space it lives in.
typedef AssignedIn<T> = ({String spaceId, T item});

/// A leading `@name ` of a capture, split from the text after it: [to] is the
/// recipient (cleaned), null for a plain capture.
({String? to, String text}) parseCapture(String input) {
  final raw = input.trim();
  final m = RegExp(
    r'^@([A-Za-z0-9][A-Za-z0-9._-]*)\s+(\S[\s\S]*)$',
  ).firstMatch(raw);
  if (m == null) return (to: null, text: raw);
  final to = cleanName(m.group(1)!.replaceAll(RegExp(r'[._-]+$'), ''));
  if (to == null || to == reservedRecipient) return (to: null, text: raw);
  return (to: to, text: m.group(2)!.trim());
}

/// Cross-Space reads and writes: the Spaces other than the open one, loaded
/// from their own stores the way search does ([AppState.searchAllSpaces]), and
/// the inbox writes that must reach a Space without opening it.
extension CrossSpace on AppState {
  /// The ids of the Spaces held as snapshots (every Space but the open one,
  /// once loaded).
  @visibleForTesting
  Set<String> get otherSpaceIds => _others.keys.toSet();

  /// The snapshot of Space [id] (null for the open Space or an unloaded one).
  SpaceSnapshot? snapshotOf(String id) => _others[id];

  /// True when the Spaces on this device are more than one, so a Space label
  /// says something.
  bool get hasManySpaces => spaces.length > 1;

  /// The name of Space [id], or null when it is unknown.
  String? spaceName(String id) =>
      spaces.where((s) => s.id == id).firstOrNull?.name;

  /// Reloads the snapshots of the Spaces other than the open one (all, or only
  /// [only]) from their local stores. With [sync] a Space that has a server
  /// first syncs its three components, so items written there (by an agent)
  /// arrive. Runs one at a time; a Space that cannot be read keeps its old
  /// snapshot.
  Future<void> refreshOtherSpaces({
    bool sync = false,
    Set<String>? only,
  }) async {
    final c = catalog;
    if (c == null) return;
    // A Space the server no longer has (gone) is left out, as the rail does
    // (the user's own Space excepted). A hidden one is only off the rail: it
    // stays in, like in search.
    bool gone(String id) => c.gone.contains(id) && id != c.userSpaceId;
    await _lockOthers(() async {
      final cur = c.current;
      _others.removeWhere(
        (id, _) => id == cur || gone(id) || !c.spaces.any((s) => s.id == id),
      );
      for (final info in List.of(c.spaces)) {
        if (info.id == cur ||
            gone(info.id) ||
            (only != null && !only.contains(info.id))) {
          continue;
        }
        if (c.current != cur) break; // another Space was opened meanwhile
        if (!c.spaces.any((s) => s.id == info.id)) continue; // just removed
        final src = c.sourceFor(info.id);
        if (sync && src.connected) {
          try {
            await src.syncAll(
              notes: info.notes,
              tasks: info.tasks,
              events: info.events,
            );
          } catch (_) {
            // an unreachable server leaves the local copy as it was
          }
        }
        List<Note>? loaded;
        var tasks = _others[info.id]?.tasks ?? const <Task>[];
        var events = _others[info.id]?.events ?? const <Event>[];
        try {
          loaded = await src.load();
        } catch (_) {}
        try {
          tasks = await src.loadTasks();
        } catch (_) {}
        try {
          events = await src.loadEvents();
        } catch (_) {}
        if (c.current != cur) break;
        if (loaded == null || !c.spaces.any((s) => s.id == info.id)) continue;
        _others[info.id] = SpaceSnapshot.load(
          info.id,
          loaded,
          tasks: tasks,
          events: events,
        );
      }
      _notifySpaces();
    });
  }

  /// Runs [body] as the only cross-Space read or write: a refresh and an
  /// inbox write never overlap, so an older read cannot replace a newer
  /// write. Errors are swallowed (best effort: the old snapshot stays).
  Future<void> _lockOthers(Future<void> Function() body) async {
    while (_othersBusy != null) {
      await _othersBusy;
    }
    final done = Completer<void>();
    _othersBusy = done.future;
    try {
      await body();
    } catch (_) {
      // whatever was read stays, the rest keeps its old snapshot
    } finally {
      _othersBusy = null;
      done.complete();
    }
  }

  /// Keeps the Space about to be left as a snapshot, so its items do not
  /// vanish from Home while the next Space loads.
  void _stashOpenSpace() {
    final id = session.workspaceId;
    if (id != null && session.notesLoaded) {
      _others[id] = SpaceSnapshot.of(id, session);
    }
  }

  // ---- Assigned to me, in every Space ----

  /// Open tasks assigned to [meName] in every Space, in task order.
  List<AssignedIn<Task>> get assignedToMeTasksAll {
    final out = <AssignedIn<Task>>[
      for (final t in assignedToMeTasks)
        (spaceId: currentSpaceId ?? '', item: t),
      for (final s in _others.values)
        for (final t in s.tasks)
          if (!t.isClosed && assigneeOf(t.extraLines) == meName)
            (spaceId: s.spaceId, item: t),
    ];
    final now = DateTime.now();
    return out..sort((a, b) => compareTasks(a.item, b.item, now));
  }

  /// Notes assigned to [meName] in every Space, newest change first.
  List<AssignedIn<Note>> get assignedToMeNotesAll {
    final out = <AssignedIn<Note>>[
      for (final n in assignedToMeNotes)
        (spaceId: currentSpaceId ?? '', item: n),
      for (final s in _others.values)
        for (final n in s.notes)
          if (!AppState.isFolder(n) &&
              !isPersonalContainer(n) &&
              assigneeOf(n.extraLines) == meName)
            (spaceId: s.spaceId, item: n),
    ];
    DateTime at(Note n) => n.lastModified ?? n.dtstamp;
    return out..sort((a, b) => at(b.item).compareTo(at(a.item)));
  }

  /// The next occurrence of each event assigned to [meName] in every Space,
  /// soonest first (see [AppState.assignedToMeEvents]).
  List<AssignedIn<EventOccurrence>> assignedToMeEventsAll([DateTime? now]) {
    final today = wallDay(wallNow(now ?? DateTime.now()));
    final out = <AssignedIn<EventOccurrence>>[
      for (final o in assignedToMeEvents(now))
        (spaceId: currentSpaceId ?? '', item: o),
      for (final s in _others.values)
        for (final e in s.events)
          if (!e.isCancelled && assigneeOf(e.extraLines) == meName)
            if (AppState._nextEventOccurrence(e, today) case final o?)
              (spaceId: s.spaceId, item: o),
    ];
    return out..sort((a, b) => a.item.start.compareTo(b.item.start));
  }

  // ---- Inbox writes in another Space ----

  /// Saves [n] into Space [id] (which is not the open one) through its own
  /// source, rebuilds its snapshot and starts a sync of it. Sets [error] and
  /// returns false when the write fails.
  Future<bool> _saveInOther(String id, Note n) async {
    final c = catalog;
    if (c == null || !c.spaces.any((s) => s.id == id)) return false;
    final src = c.sourceFor(id);
    src.stamper = _stamper;
    var ok = true;
    // Under the refresh's lock, so an older read of the Space that is still
    // in flight cannot land after this write.
    await _lockOthers(() async {
      try {
        try {
          await src.save(n);
        } on StorageWriteException catch (e) {
          error = '$e';
        }
        final prev = _others[id];
        _others[id] = SpaceSnapshot.load(
          id,
          await src.load(),
          tasks: prev?.tasks ?? const [],
          events: prev?.events ?? const [],
        );
      } catch (e) {
        error = 'Save failed: $e';
        ok = false;
      }
      _notifySpaces();
    });
    if (!ok) return false;
    if (src.connected) unawaited(refreshOtherSpaces(sync: true, only: {id}));
    return error == null;
  }

  /// Where inbox item [uid] lives: the open Space (a null id) or another one.
  ({String? spaceId, Note note})? _inboxHome(String uid) {
    final here = _inboxNotes[uid];
    if (here != null) return (spaceId: null, note: here);
    for (final s in _others.values) {
      final n = s.inbox[uid];
      if (n != null) return (spaceId: s.spaceId, note: n);
    }
    return null;
  }

  Future<bool> _saveInboxNote(String? spaceId, Note n) async {
    if (spaceId == null) {
      error = null;
      await _save(n);
      return error == null;
    }
    error = null;
    return _saveInOther(spaceId, n);
  }
}
