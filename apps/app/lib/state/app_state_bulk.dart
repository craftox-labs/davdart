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
  /// Cmd keep their meaning: open in the other pane.)
  bool selectClick(String uid) {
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

  /// The ids of the view the keyboard is in: the Tasks panel's rows or Home's
  /// board cards (the cards of an open Board tab), as the lists published
  /// them. Empty elsewhere.
  List<String> viewUids() {
    final area = navListId(this, nav.area);
    final list = area == 'tasks' || area == KeyNav.homeList
        ? area!
        : section == Section.tasks && nav.area == NavArea.panel
        ? 'tasks'
        : navListId(this, NavArea.main) == KeyNav.homeList
        ? KeyNav.homeList
        : section == Section.tasks
        ? 'tasks'
        : null;
    if (list == null) return const [];
    return [
      for (final e in nav.rowsOf(list))
        if (e.uid != null &&
            (list == 'tasks' || e.block?.startsWith('col:') == true))
          e.uid!,
    ];
  }

  // Bulk changes. Each returns how many items changed; the selection clears
  // when the change ran.

  Future<int> bulkSetStatus(String word) => _bulk(
    (n) => 'Moved ${_items(n)} to ${word == 'todo' ? 'to do' : word}',
    (uid) async => switch (findItem(uid)) {
      Task _ => await setTaskStatus(uid, word),
      Note n when !AppState.isFolder(n) => () async {
        await setStatus(uid, word);
        return error == null;
      }(),
      _ => false,
    },
  );

  /// [bucket] is `high`, `medium`, `low`, or null to clear.
  Future<int> bulkSetPriority(String? bucket) => _bulk(
    (n) => bucket == null
        ? 'Cleared priority of ${_items(n)}'
        : 'Set priority of ${_items(n)} to $bucket',
    (uid) async => switch (findItem(uid)) {
      Task _ => await setTaskPriority(uid, _priorityOfBucket(bucket)),
      Note n when !AppState.isFolder(n) => () async {
        await setNotePriority(uid, bucket);
        return error == null;
      }(),
      _ => false,
    },
  );

  static int? _priorityOfBucket(String? b) => switch (b) {
    'high' => 1,
    'medium' => 5,
    'low' => 9,
    _ => null,
  };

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
  Future<int> bulkDelete() => _bulk((n) => 'Deleted ${_items(n)}', (uid) async {
    final item = findItem(uid);
    if (item == null) return false;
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
      if (!await deleteTask(uid)) return false;
    } else {
      await deleteNote(uid);
      if (error != null) return false;
    }
    _undoBatch?.add(() async {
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
    });
    return true;
  });

  String _items(int n) => '$n item${n == 1 ? '' : 's'}';

  /// Runs [op] on a snapshot of the selection, one item at a time, collecting
  /// the undos into one. [label] names the change for the Undo toast.
  Future<int> _bulk(
    String Function(int n) label,
    Future<bool> Function(String uid) op,
  ) async {
    if (_undoBatch != null || !bulk.active) return 0;
    final uids = bulk.ids;
    bulk.clear();
    _bulkChanged();
    final batch = _undoBatch = [];
    var skipped = 0;
    try {
      for (final uid in uids) {
        if (findItem(uid) == null) continue;
        final before = batch.length;
        var ok = false;
        try {
          ok = await op(uid);
        } catch (e) {
          error = '$e';
        }
        if (!ok && batch.length == before) skipped++;
      }
    } finally {
      _undoBatch = null;
    }
    if (batch.isNotEmpty) {
      _postUndo(label(batch.length), () async {
        for (final u in batch.reversed) {
          await u();
        }
      });
    }
    if (skipped > 0) {
      reportNotSaved(
        '$skipped of ${uids.length} item${uids.length == 1 ? '' : 's'} '
        'could not be changed',
      );
    }
    return batch.length;
  }
}
