part of 'app_state.dart';

/// Bulk actions: a selection of notes and tasks and one change applied to all
/// of it. Every item goes through the same per-item method a single change
/// uses (one write each), and the whole change is ONE Undo: while a bulk runs,
/// [AppState._postUndo] collects the item undos instead of posting them, and
/// one combined [BoardUndo] is posted at the end.
extension BulkActions on AppState {
  /// Whether selection mode is on (something is picked).
  bool get selecting => bulk.active;
  int get selectedCount => bulk.count;
  List<String> get selectedUids => bulk.ids;
  bool isSelected(String uid) => bulk.contains(uid);

  /// Whether [uid] can be picked: a task, or a note that is not a folder.
  bool selectable(String uid) => switch (findItem(uid)) {
    Task _ => tasksEditable,
    Note n => editable && !AppState.isFolder(n),
    _ => false,
  };

  /// Toggles [uid] in the selection (ignored when it is not selectable).
  void toggleSelected(String uid) {
    if (!bulk.contains(uid) && !selectable(uid)) return;
    bulk.toggle(uid);
    _bulkChanged();
  }

  /// A click on a row or card: with Shift held, or while selecting, it picks
  /// the item instead of opening it. True when the click was taken. (Ctrl or
  /// Cmd keep their meaning: open in the other pane, pick or no pick.)
  bool selectClick(String uid) {
    if (modifierOpenMode != null) return false;
    if (!selecting && !HardwareKeyboard.instance.isShiftPressed) return false;
    toggleSelected(uid);
    return true;
  }

  /// The long-press handler of a row on a phone: enters selection mode with
  /// the item picked; null where the item cannot be picked (the menu stays).
  VoidCallback? touchSelect(String uid) =>
      selectable(uid) ? () => toggleSelected(uid) : null;

  /// Picks every selectable id of [uids] (Select all in view).
  void selectAll(Iterable<String> uids) {
    if (bulk.addAll(uids.where(selectable))) _bulkChanged();
  }

  void clearSelection() {
    if (bulk.clear()) _bulkChanged();
  }

  /// The ids of the view the keyboard is in: the Tasks page's rows or Home's
  /// board cards (the cards of an open Board tab), as the lists published
  /// them.
  List<String> viewUids() {
    final area = navListId(this, nav.area);
    // The main list is the current page's: its task rows count on the Tasks
    // page, its board columns on Home.
    final tasksPage =
        navListId(this, NavArea.main) == KeyNav.homeList &&
        workspacePage == WorkspacePage.tasks;
    final list = area == KeyNav.homeList || tasksPage ? KeyNav.homeList : null;
    if (list == null) return const [];
    return [
      for (final e in nav.rowsOf(list))
        if (e.uid != null && (tasksPage || e.block?.startsWith('col:') == true))
          e.uid!,
    ];
  }

  // Bulk changes. Each returns how many items changed; the selection clears
  // when the change ran.

  Future<int> bulkSetStatus(String word) => _bulk(
    (n) => 'Moved ${_items(n)} to ${word == 'todo' ? 'to do' : word}',
    (uid) async {
      final item = findItem(uid);
      // Done refuses a task it cannot complete and sets no error, so say why
      // here: the notice names it instead of a skip with no reason.
      final blocked = word == 'done' && item is Task
          ? taskCompletionBlocker(item)
          : null;
      if (blocked != null) {
        error = blocked;
        return false;
      }
      return switch (item) {
        Task _ => await setTaskStatus(uid, word),
        Note n when !AppState.isFolder(n) => () async {
          await setStatus(uid, word);
          return error == null;
        }(),
        _ => false,
      };
    },
  );

  /// [bucket] is `high`, `medium`, `low`, or null to clear.
  Future<int> bulkSetPriority(String? bucket) => _bulk(
    (n) => bucket == null
        ? 'Cleared priority of ${_items(n)}'
        : 'Set priority of ${_items(n)} to $bucket',
    (uid) async => switch (findItem(uid)) {
      Task _ => await setTaskPriority(uid, priorityOfBucket(bucket)),
      Note n when !AppState.isFolder(n) => () async {
        await setNotePriority(uid, bucket);
        return error == null;
      }(),
      _ => false,
    },
  );

  /// [name] null or empty clears; `me` is the user's own name. Assigning to
  /// someone else opens their inbox item, as a single assignment does.
  Future<int> bulkAssign(String? name) => _bulk(
    (n) => name == null || name.isEmpty
        ? 'Unassigned ${_items(n)}'
        : 'Assigned ${_items(n)} to @${name == 'me' ? meName : name}',
    (uid) => setAssignee(uid, name),
  );

  /// Moves every picked item under [parentUid] (null: the top level).
  Future<int> bulkMove(String? parentUid) => _bulk(
    (n) => 'Moved ${_items(n)}',
    (uid) async => switch (findItem(uid)) {
      Task _ => await setTaskParent(uid, parentUid),
      Note _ => await setNoteParent(uid, parentUid),
      _ => false,
    },
  );

  /// Deletes every picked item (the page asks first). Undo puts the items
  /// back with their comments, and the items that moved up go back under
  /// them.
  Future<int> bulkDelete() => _bulk((n) => 'Deleted ${_items(n)}', (
    uid,
  ) async {
    final undo = await _deleteItem(uid);
    if (undo == null) return false;
    _undoBatch?.add(undo);
    return true;
  });

  /// Deletes ONE task or note by [uid] (the dialog asks first) and posts the
  /// Undo toast. The user's bulk selection is left alone.
  Future<bool> deleteOne(String uid) async {
    // A bulk run owns its one combined Undo: a single delete joining the
    // batch would be counted, dropped or left without an Undo of its own.
    if (_undoBatch != null) return false;
    final title = switch (findItem(uid)) {
      Task t => t.summary,
      Note n => n.summary,
      _ => null,
    };
    if (title == null) return false;
    final src = source;
    final undo = await _deleteItem(uid);
    // A failed write can leave the item unchanged and still return true (see
    // `_runBulk`), and a Space opened meanwhile owns its own items: neither
    // gets an Undo.
    if (undo == null || error != null || session.stale(src)) return false;
    _postUndo('Deleted "$title"', () async {
      // The toast can outlive the Space it was posted in.
      if (session.stale(src)) return;
      await undo();
    });
    return true;
  }

  /// Deletes [uid] and returns the undo that puts it back with its comments
  /// and the items that moved up; null when it did not go.
  Future<Future<void> Function()?> _deleteItem(String uid) async {
    final item = findItem(uid);
    if (item == null) return null;
    final isTask = item is Task;
    final parent = isTask ? item.parentUid : (item as Note).parentUid;
    final copy = isTask ? item.copyWith() : (item as Note).copyWith();
    final kids = <String>[
      for (final k in tasks)
        if (k.parentUid == uid) k.uid,
      for (final n in notes)
        if (n.parentUid == uid) n.uid,
    ];
    final thread = [
      for (final n in _threadNotes)
        if (isCommentNote(n) && Comment.fromNote(n).targetUid == uid)
          n.copyWith(),
    ];
    error = null;
    if (isTask) {
      if (!await deleteTask(uid)) return null;
    } else {
      await deleteNote(uid);
      if (error != null) return null;
    }
    return () async {
      if (isTask) {
        if (_taskById(uid) == null) {
          await _taskEdit((src) => src.saveTask(copy as Task));
        }
      } else if (tree.find(uid) == null) {
        await _edit((src) => src.save(copy as Note));
      }
      final have = {for (final n in _threadNotes) n.uid};
      final lost = [
        for (final n in thread)
          if (!have.contains(n.uid)) n,
      ];
      if (lost.isNotEmpty) {
        await _edit((src) async {
          for (final n in lost) {
            await src.save(n);
          }
        });
      }
      // Only the ones still sitting where the delete put them. A note under
      // a task is saved directly: the notes tree cannot hold it.
      for (final k in kids) {
        switch (findItem(k)) {
          case Task t when t.parentUid == parent:
            await _restoreItem(k, setParent: true, parentUid: uid);
          case Note n when n.parentUid == parent:
            await _edit((src) => src.save(n.copyWith(parentUid: uid)));
          default:
        }
      }
    };
  }

  String _items(int n) => '$n item${n == 1 ? '' : 's'}';

  /// Runs [op] on a snapshot of the selection, one item at a time, collecting
  /// the undos into one. [label] names the change for the Undo toast.
  Future<int> _bulk(
    String Function(int n) label,
    Future<bool> Function(String uid) op,
  ) async {
    if (_undoBatch != null || !bulk.active) return 0;
    final started = source;
    final n = await session.holdSyncing((_) => _runBulk(label, op));
    // The per-op syncs ran into the hold and only set `syncAgain`: run the
    // one pass they asked for now, and consume the flag so the next pass does
    // not repeat it.
    // A Space opened meanwhile owns its own flag and passes: leave them be.
    if (!session.stale(started) && connected) {
      session.syncAgain = false;
      unawaited(sync());
    }
    return n;
  }

  Future<int> _runBulk(
    String Function(int n) label,
    Future<bool> Function(String uid) op,
  ) async {
    final uids = bulk.ids;
    bulk.clear();
    _bulkChanged();
    final batch = _undoBatch = [];
    var skipped = 0;
    String? reason;
    try {
      for (final uid in uids) {
        // Gone since it was picked (a sync, another window): nothing to do,
        // but it is still counted, so no pick is dropped in silence.
        if (findItem(uid) == null) {
          skipped++;
          continue;
        }
        error = null;
        final mark = batch.length;
        var ok = false;
        try {
          ok = await op(uid);
        } catch (e) {
          error = '$e';
        }
        // A failed write can leave the item unchanged and still return true
        // (see `_taskEdit`: a store that only kept it in memory), so the error
        // is what says it did not go. The undo it posted goes with it: the
        // item counts once, as skipped, not as changed.
        if (!ok || error != null) {
          if (batch.length > mark) batch.removeRange(mark, batch.length);
          skipped++;
          reason ??= error;
        }
      }
    } finally {
      _undoBatch = null;
    }
    error = reason;
    if (batch.isNotEmpty) _postUndo(label(batch.length), () => _undoAll(batch));
    if (skipped > 0) {
      // The first reason a change did not go, so a skip is not silent.
      reportNotSaved(
        '$skipped of ${_items(uids.length)} could not be changed'
        '${reason == null ? '' : ': $reason'}',
      );
    }
    return batch.length;
  }

  /// Runs one change's item undos, newest first, and reports the items that
  /// could not be put back instead of stopping at the first: the rest of the
  /// change still goes back.
  Future<void> _undoAll(List<Future<void> Function()> undos) async {
    var failed = 0;
    String? reason;
    for (final u in undos.reversed) {
      error = null;
      try {
        await u();
      } catch (e) {
        error = '$e';
      }
      if (error != null) {
        failed++;
        reason ??= error;
      }
    }
    error = reason;
    if (failed > 0) {
      reportNotSaved(
        '$failed of ${_items(undos.length)} could not be restored',
      );
    }
  }
}
