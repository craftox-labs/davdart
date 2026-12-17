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
    this.comments = const [],
  });

  /// The snapshot of an open [session] (the Space it holds when it is left).
  factory SpaceSnapshot.of(String spaceId, WorkspaceSession s) => SpaceSnapshot(
    spaceId,
    notes: s.notes,
    tasks: s.tasks,
    events: s.events,
    inbox: Map.of(s.inboxNotes),
    comments: [
      for (final n in s.threadNotes)
        if (isCommentNote(n)) n,
    ],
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
        if (!isViewNote(n) && !isThreadNote(n) && !isUpdate(n)) n,
    ],
    tasks: tasks,
    events: events,
    inbox: {
      for (final n in loaded)
        if (isInboxNote(n)) n.uid: n,
    },
    comments: [
      for (final n in loaded)
        if (isCommentNote(n)) n,
    ],
  );

  final String spaceId;
  final List<Note> notes;
  final List<Task> tasks;
  final List<Event> events;
  final Map<String, Note> inbox;

  /// The comment notes (the threads of this Space's items).
  final List<Note> comments;

  late final ProjectIndex projectIndex = ProjectIndex(notes, tasks, events);

  /// Whether this Space holds an item (note, task or event) with [uid].
  bool has(String uid) =>
      notes.any((n) => n.uid == uid) ||
      tasks.any((t) => t.uid == uid) ||
      events.any((e) => e.uid == uid);
}

/// The kind of item an inbox item points to.
enum InboxTargetKind { note, task, event }

/// What an inbox item's target looks like to the Inbox page's preview: its
/// own Space (a null [spaceId] is the open one) and the fields shown.
class InboxTarget {
  const InboxTarget({
    required this.kind,
    required this.uid,
    required this.spaceId,
    required this.title,
    this.body = '',
    this.status,
    this.blocked = false,
    this.when = '',
    this.place = '',
  });
  final InboxTargetKind kind;
  final String uid;
  final String? spaceId;
  final String title;
  final String body;

  /// A task's board status word.
  final String? status;

  /// A task that cannot be completed (a repeating one).
  final bool blocked;

  /// An event's time and place.
  final String when;
  final String place;
}

/// An item assigned to the user, with the Space it lives in.
typedef AssignedIn<T> = ({String spaceId, T item});

/// One project of Today's dock.
typedef DockProject = ({
  String spaceId,
  String uid,
  String name,
  EntityLook look,
  bool pinned,
  bool unseen,
  int open,
  int overdue,
});

/// A leading `@name ` of a capture, split from the text after it: [to] is the
/// recipient (cleaned), null for a plain capture.
({String? to, String text}) parseCapture(String input) {
  final raw = input.trim();
  final m = RegExp(r'^@([A-Za-z0-9][A-Za-z0-9._-]*)\s+(\S[\s\S]*)$')
      .firstMatch(raw);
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

  /// The tabs open in Space [id]: the live strip for the open one, the saved
  /// strip for any other (nothing is loaded for it). For the phone's tab grid.
  List<DocTab> openTabsOf(String id) {
    if (id == currentSpaceId) return tabs;
    final saved = prefs?.read(WorkspaceSession.stripKeyFor(id));
    if (saved == null) return const [];
    final list = TabList()
      ..decode(saved)
      ..adoptWorkspace(id);
    return List.unmodifiable(list.tabs);
  }

  /// The title of [t] in Space [id]: read from the open session, or from the
  /// snapshot of a Space that is not open. Empty when unknown.
  String tabTitleIn(String id, DocTab t) {
    if (id == currentSpaceId) return tabTitle(t);
    final snap = _others[id];
    if (snap == null) return '';
    return switch (t.kind) {
      TabKind.note || TabKind.project =>
        snap.notes.where((n) => n.uid == t.id).firstOrNull?.summary ?? '',
      TabKind.task =>
        snap.tasks.where((k) => k.uid == t.id).firstOrNull?.summary ?? '',
      TabKind.event =>
        snap.events.where((e) => e.uid == t.id).firstOrNull?.summary ?? '',
      TabKind.view => '',
    };
  }

  /// Closes tab [t] of Space [id]: through [closeTab] for the open Space, by
  /// editing the saved strip for another (it has no unsaved edits here).
  Future<void> closeTabIn(String? id, DocTab t) async {
    if (id == null || id == currentSpaceId) return closeTab(t);
    final store = prefs;
    final key = WorkspaceSession.stripKeyFor(id);
    final saved = store?.read(key);
    if (store == null || saved == null) return;
    final list = TabList()
      ..decode(saved)
      ..adoptWorkspace(id);
    if (!list.tabs.contains(t)) return;
    list.remove(t);
    if (list.tabs.isEmpty) {
      store.remove(key);
    } else {
      store.write(key, list.encode(ownWorkspace: id));
    }
    notifyListeners();
  }

  /// True when the workspaces on this device are more than one, so a workspace
  /// label says something.
  bool get hasManySpaces => spaces.length > 1;

  /// The name of Space [id], or null when it is unknown or system storage
  /// (never shown as a workspace, so it has no label).
  String? spaceName(String id) {
    final c = catalog;
    if (c == null || c.isSystemSpace(id)) return null;
    return c.spaces.where((s) => s.id == id).firstOrNull?.name;
  }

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

  /// Every task of every Space (the open one's own, then the others'
  /// snapshots), each with its Space id: the My work Tasks view's source.
  List<AssignedIn<Task>> get allTasksAll => [
    for (final t in tasks) (spaceId: currentSpaceId ?? '', item: t),
    for (final s in _others.values)
      for (final t in s.tasks) (spaceId: s.spaceId, item: t),
  ];

  /// Every card (a note tagged kind-card) of every Space with its Space id:
  /// what My issues lists beside the tasks.
  List<AssignedIn<Note>> get allCardsAll => [
    for (final n in notes)
      if (isCard(n)) (spaceId: currentSpaceId ?? '', item: n),
    for (final s in _others.values)
      for (final n in s.notes)
        if (isCard(n)) (spaceId: s.spaceId, item: n),
  ];

  /// Opens project [uid] of Space [spaceId] as a tab, switching to that Space
  /// first when it is not the open one.
  Future<void> openProjectIn(String spaceId, String uid) async {
    if (spaceId != currentSpaceId && !await switchSpace(spaceId)) return;
    openProjectTab(uid);
  }

  /// Opens task, card or event [uid] of Space [spaceId] (null: the open one)
  /// the way a click on it does: a click in the open Space, a switch to the
  /// other Space first as every cross-Space open does.
  Future<void> clickItemIn(
    String? spaceId,
    String uid, {
    required bool event,
  }) async {
    // '' is the open Space too (the snapshots' tag when there is no catalog).
    if (spaceId == null || spaceId.isEmpty || spaceId == currentSpaceId) {
      return event ? clickEvent(uid) : clickTask(uid);
    }
    await openItemIn(spaceId, uid);
  }

  /// Every event of every Space with its Space id (Today's agenda).
  List<AssignedIn<Event>> get allEventsAll => [
    for (final e in events) (spaceId: currentSpaceId ?? '', item: e),
    for (final s in _others.values)
      for (final e in s.events) (spaceId: s.spaceId, item: e),
  ];

  /// The dock's projects (see [dockOrder]): pinned first, then the recents
  /// of every Space, each with its Space, look, unseen mark and counts.
  List<DockProject> dockProjects(DateTime now) {
    final here = currentSpaceId ?? '';
    final indexes = {
      here: projectIndex,
      for (final e in otherProjectIndexes.entries) e.key: e.value,
    };
    // Prefs name the open Space by its catalog id; the snapshots by [here].
    String space(String id) => id == _spaceKey ? here : id;
    Note? find(DockKey k) {
      final ix = indexes[k.spaceId];
      if (ix == null || !ix.isProject(k.uid)) return null;
      return ix.projects().where((p) => p.uid == k.uid).firstOrNull;
    }

    final pins = [
      for (final p in pinnedProjects) (spaceId: space(p.spaceId), uid: p.uid),
    ];
    final order = dockOrder(
      pins: pins,
      recents: {for (final e in _recents.entries) space(e.key): e.value},
      live: (k) => find(k) != null,
    );
    final sources = {
      here: (tasks: tasks, notes: notes),
      for (final s in _others.values)
        s.spaceId: (tasks: s.tasks, notes: s.notes),
    };
    final out = <DockProject>[];
    for (final k in order) {
      final p = find(k)!;
      final ix = indexes[k.spaceId]!;
      final src = sources[k.spaceId]!;
      final items = workItems(src.tasks, [
        for (final n in src.notes)
          if (isCard(n)) n,
      ]).where((i) => ix.projectOf(i.uid)?.uid == k.uid);
      final row = ProjectRow.of(k.uid, p.summary, items, now);
      out.add((
        spaceId: k.spaceId,
        uid: k.uid,
        name: p.summary.isEmpty ? 'Untitled' : p.summary,
        look: projectLook(p),
        pinned: pins.contains(k),
        unseen: k.spaceId == here && isUnseen(k.uid),
        open: row.open,
        overdue: row.overdue,
      ));
    }
    return out;
  }

  /// The project index of each Space other than the open one, from its
  /// snapshot, by Space id.
  Map<String, ProjectIndex> get otherProjectIndexes => {
    for (final s in _others.values)
      s.spaceId: ProjectIndex(s.notes, s.tasks, s.events),
  };

  /// The title of every card note of every Space, by uid (a task's parent
  /// shows its card's title).
  Map<String, String> get cardTitlesAll => {
    for (final n in notes)
      if (isCard(n)) n.uid: n.summary,
    for (final s in _others.values)
      for (final n in s.notes)
        if (isCard(n)) n.uid: n.summary,
  };

  // ---- Inbox writes in another Space ----

  /// Saves [n] into Space [id] (which is not the open one) through its own
  /// source, rebuilds its snapshot and starts a sync of it. Sets [error] and
  /// returns false when the write fails.
  Future<bool> _saveInOther(String id, Note n) =>
      _writeInOther(id, (src) => src.save(n));

  /// Runs [write] on the source of Space [id] (which is not the open one),
  /// rebuilds its snapshot and starts a sync of it. Sets [error] and returns
  /// false when the write fails.
  Future<bool> _writeInOther(
    String id,
    Future<void> Function(SpaceNoteSource src) write,
  ) async {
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
          await write(src);
        } on StorageWriteException catch (e) {
          error = '$e';
        }
        final prev = _others[id];
        var tasks = prev?.tasks ?? const <Task>[];
        var events = prev?.events ?? const <Event>[];
        try {
          tasks = await src.loadTasks();
        } catch (_) {}
        try {
          events = await src.loadEvents();
        } catch (_) {}
        _others[id] = SpaceSnapshot.load(
          id,
          await src.load(),
          tasks: tasks,
          events: events,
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

  // ---- The Inbox page's preview of a target in any Space ----

  /// What inbox [item] points to, read from its own Space (the open one or a
  /// snapshot); null when it has no target or the target is gone.
  InboxTarget? inboxTargetOf(InboxItem item) {
    final uid = item.targetUid;
    if (uid == null) return null;
    final id = _inboxHome(item.uid)?.spaceId;
    final Note? note;
    final Task? task;
    final Event? event;
    if (id == null) {
      note = tree.find(uid)?.note;
      task = note == null ? taskById(uid) : null;
      event = note == null && task == null ? eventById(uid) : null;
    } else {
      final s = _others[id];
      if (s == null) return null;
      note = s.notes.where((n) => n.uid == uid).firstOrNull;
      task = s.tasks.where((k) => k.uid == uid).firstOrNull;
      event = s.events.where((e) => e.uid == uid).firstOrNull;
    }
    if (note != null) {
      return InboxTarget(
        kind: InboxTargetKind.note,
        uid: uid,
        spaceId: id,
        title: note.summary,
        body: note.description,
      );
    }
    if (task != null) {
      return InboxTarget(
        kind: InboxTargetKind.task,
        uid: uid,
        spaceId: id,
        title: task.summary,
        body: task.description,
        status: task.boardStatus,
        blocked: taskCompletionBlocker(task) != null,
      );
    }
    if (event != null) {
      return InboxTarget(
        kind: InboxTargetKind.event,
        uid: uid,
        spaceId: id,
        title: event.summary,
        body: event.description,
        when: eventWhen(event),
        place: event.location,
      );
    }
    return null;
  }

  /// The inbox item [uid], open or closed, from any Space; null once it is
  /// gone (purged).
  InboxItem? inboxItemById(String uid) {
    final n = _inboxHome(uid)?.note;
    return n == null ? null : InboxItem.fromNote(n);
  }

  /// Whether Space [spaceId] (null: the open one) takes writes: it is known,
  /// its collection takes notes (and tasks, with [tasks]). Every Space's
  /// source is writable; what a Space cannot take is its components.
  bool spaceWritable(String? spaceId, {bool tasks = false}) {
    if (spaceId == null) return tasks ? tasksEditable : editable;
    final c = catalog;
    final info = c?.spaces.where((s) => s.id == spaceId).firstOrNull;
    if (c == null || info == null || !info.notes) return false;
    return !tasks || info.tasks;
  }

  /// Moves task [uid] of Space [spaceId] (null: the open one) to board status
  /// [word]; `done` follows the repeating-task rule of [setTaskStatus]. In
  /// another Space the task is read again from its own source right before
  /// the write, so only the status changes, not fields edited since the
  /// snapshot was taken.
  Future<bool> setTaskStatusIn(String? spaceId, String uid, String word) async {
    if (spaceId == null) return setTaskStatus(uid, word);
    if (!spaceWritable(spaceId, tasks: true)) return false;
    error = null;
    var blocked = false;
    _TaskStatusState? before;
    String? title;
    String? beforeWord;
    Task? before_;
    final setAt = DateTime.now();
    final ok = await _writeInOther(spaceId, (src) async {
      final t = (await src.loadTasks()).where((k) => k.uid == uid).firstOrNull;
      if (t == null) throw StateError('the task is gone');
      if (word == 'done' && taskCompletionBlocker(t) != null) {
        blocked = true;
        return;
      }
      before = _TaskStatusState(t);
      title = t.summary;
      beforeWord = t.boardStatus;
      before_ = t;
      await src.saveTask(t.copyWith()..setBoardStatus(word, setAt));
    });
    final prev = before;
    if (ok && !blocked && prev != null && beforeWord != word) {
      final setState = _TaskStatusState(
        before_!.copyWith()..setBoardStatus(word, setAt),
      );
      _postUndo('Moved "$title" to $word', () async {
        if (!spaceWritable(spaceId, tasks: true)) {
          reportNotSaved(
            'Undo skipped: that Space is read-only or unavailable',
          );
          return;
        }
        error = null;
        var note = '';
        await _writeInOther(spaceId, (src) async {
          final t = (await src.loadTasks())
              .where((k) => k.uid == uid)
              .firstOrNull;
          if (t == null) {
            note = 'Undo skipped: "$title" no longer exists';
          } else if (t.status != setState.status ||
              t.completed != setState.completed) {
            note = 'Undo skipped: "$title" changed since';
          } else {
            final copy = t.copyWith();
            prev.applyTo(copy);
            await src.saveTask(copy);
          }
        });
        if (note.isNotEmpty) reportNotSaved(note);
      });
    }
    return ok && !blocked;
  }

  /// Applies [change] to inbox note [snap] and saves it: in the open Space to
  /// the copy held, in another Space to the note read again from its own
  /// source, so fields changed since the snapshot survive.
  Future<bool> _changeInboxNote(
    String? spaceId,
    Note snap,
    Note Function(Note base) change,
  ) {
    if (spaceId == null) return _saveInboxNote(null, change(snap));
    error = null;
    return _writeInOther(spaceId, (src) async {
      final base = (await src.load())
          .where((n) => n.uid == snap.uid)
          .firstOrNull;
      if (base == null) throw StateError('the item is gone');
      await src.save(change(base));
    });
  }

  /// Adds a comment on [targetUid] in Space [spaceId] (which is not the open
  /// one): the comment and one inbox item per `@mention`, written to that
  /// Space's own source.
  Future<bool> _addCommentInOther(
    String spaceId,
    String targetUid,
    String body,
  ) async {
    final text = body.trim();
    final snap = _others[spaceId];
    if (text.isEmpty || snap == null || !spaceWritable(spaceId)) return false;
    final who = cleanName(actorName) ?? 'tm';
    final now = DateTime.now().toUtc();
    final to = [for (final m in mentionsIn(text)) m];
    final uid = newUid();
    final isEvent = snap.events.any((e) => e.uid == targetUid);
    final title =
        snap.notes.where((n) => n.uid == targetUid).firstOrNull?.summary ??
        snap.tasks.where((k) => k.uid == targetUid).firstOrNull?.summary ??
        snap.events.where((e) => e.uid == targetUid).firstOrNull?.summary ??
        targetUid;
    error = null;
    return _writeInOther(spaceId, (src) async {
      await src.save(
        buildCommentNote(
          uid: uid,
          targetUid: targetUid,
          asParent: !isEvent,
          author: who,
          authorKind: 'human',
          body: text,
          mentions: to,
          now: now,
        ),
      );
      for (final r in to) {
        await src.save(
          buildInboxNote(
            uid: newUid(),
            title: '@$who mentioned you on "$title"',
            body: text,
            recipient: r,
            from: who,
            reason: InboxReason.mention,
            targetUid: targetUid,
            commentUid: uid,
            now: now,
          ),
        );
      }
    });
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
