import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:http/http.dart' as http;

import 'collection_backup_native.dart'
    if (dart.library.js_interop) 'collection_backup_web.dart'
    as backup;
import 'key_value_storage.dart';
import 'item_store.dart';
import 'note_source.dart';
import 'persistent_store.dart';
import 'persistent_event_store.dart';
import 'persistent_task_store.dart';

class SpaceInfo {
  SpaceInfo(
    this.id,
    this.name, {
    Source? source,
    String? collection,
    String? calendar,
    bool notes = true,
    bool tasks = true,
    bool events = true,
    this.hidden = false,
    this.system = false,
    this.description = '',
    this.color = '',
    this.icon = '',
    this.pending = const {},
  }) : // A Space that takes notes (VJOURNAL) is a project Space: it gets
       // tasks and events too, whatever the collection advertises. A paired
       // Space takes notes from the journal and tasks/events from the
       // calendar, so it has all three overall.
       source = _project(
         source == null
             ? Source(
                 collection: collection,
                 calendar: calendar,
                 components: ComponentSet(
                   notes: notes,
                   tasks: tasks || notes,
                   events: events || notes,
                 ),
               )
             : calendar != null && calendar != source.calendar
             ? source.withCalendar(calendar)
             : source,
       );

  /// [s] with the same project-Space rule the flag constructor applies.
  static Source _project(Source s) {
    final c = s.components;
    final tasks = c.tasks || c.notes, events = c.events || c.notes;
    if (tasks == c.tasks && events == c.events) return s;
    return Source(
      kind: s.kind,
      account: s.account,
      collection: s.collection,
      calendar: s.calendar,
      components: ComponentSet(notes: c.notes, tasks: tasks, events: events),
    );
  }

  final String id;
  final String name;

  /// Hidden from the rail but still listed in the Workspaces panel. The
  /// active Space is always shown there, whatever this says.
  final bool hidden;

  SpaceInfo withHidden(bool value) => _copy(hidden: value);

  /// Marks system storage for the Inbox and captures: never listed as a
  /// workspace. The mark lives on the record, so a lost prefs key cannot turn
  /// the Space into a visible workspace.
  final bool system;

  SpaceInfo withSystem(bool value) => _copy(system: value);

  /// The same Space under another id (repairs of clashing ids only).
  SpaceInfo withId(String value) => _copy(id: value);

  /// What the workspace is about (the Overview's About card). On the server
  /// it is the journal collection's `{urn:davdart}description`; a local
  /// workspace keeps it here only.
  final String description;

  /// The workspace's palette colour key (`teal`; empty for the id's default
  /// colour) and icon name (empty for the initial). On the server they are
  /// the journal collection's `{urn:davdart}color` and `{urn:davdart}icon`; a
  /// local workspace keeps them here only.
  final String color, icon;

  /// The synced properties (`description`, `color`, `icon`) whose last edit
  /// has not reached the server: discovery keeps their local values instead
  /// of the server's older ones, and every sync pass resends them.
  final Set<String> pending;

  /// The names of the synced properties, in write order.
  static const props = ['description', 'color', 'icon'];

  bool get descriptionPending => pending.contains('description');
  bool get appearancePending =>
      pending.contains('color') || pending.contains('icon');

  /// The value of synced property [name].
  String prop(String name) => switch (name) {
    'description' => description,
    'color' => color,
    _ => icon,
  };

  /// This Space with the synced properties in [values] set; each is marked
  /// unsent when [pending] is true, else settled.
  SpaceInfo withProps(Map<String, String> values, {bool pending = false}) =>
      _copy(
        description: values['description'],
        color: values['color'],
        icon: values['icon'],
        pending: {
          for (final n in this.pending)
            if (!values.containsKey(n)) n,
          if (pending) ...values.keys,
        },
      );

  SpaceInfo _copy({
    String? id,
    String? name,
    Source? source,
    bool? hidden,
    bool? system,
    String? description,
    String? color,
    String? icon,
    Set<String>? pending,
  }) => SpaceInfo(
    id ?? this.id,
    name ?? this.name,
    source: source ?? this.source,
    hidden: hidden ?? this.hidden,
    system: system ?? this.system,
    description: description ?? this.description,
    color: color ?? this.color,
    icon: icon ?? this.icon,
    pending: pending ?? this.pending,
  );

  /// The Space's collection, component set and kind in one descriptor.
  /// [Source.account] is left null here: the account is device-level and
  /// applied when the catalog hands out a [SpaceNoteSource]. The component
  /// set follows the project-Space rule above whatever way it was built.
  final Source source;

  /// Which components the Space's server collection takes. A collection
  /// with no VJOURNAL (events and tasks only) has no Notes section, and
  /// keeps just what it advertises. With VJOURNAL all three are on. Local
  /// Spaces and new Spaces take all three.
  bool get notes => source.components.notes;
  bool get tasks => source.components.tasks;
  bool get events => source.components.events;

  SpaceInfo renamed(String n) => _copy(name: n);

  /// The server collection (path under /dav/) of an account Space; null for
  /// a local Space.
  String? get collection => source.collection;

  /// The paired calendar collection (path under /dav/); null for a Space
  /// that keeps all three components in one collection.
  String? get calendar => source.calendar;
  bool get onServer => source.onServer;
}

/// Storage whose keys all start with [prefix].
class PrefixedStorage implements KeyValueStorage {
  PrefixedStorage(this.inner, this.prefix, {this.dead});
  final KeyValueStorage inner;
  final String prefix;

  /// When this returns true the storage ignores writes (its Space was
  /// deleted while a save or sync was still running).
  final bool Function()? dead;
  @override
  String? read(String key) => inner.read('$prefix$key');
  @override
  bool write(String key, String value) {
    if (dead?.call() ?? false) return true;
    return inner.write('$prefix$key', value);
  }

  @override
  void remove(String key) => inner.remove('$prefix$key');
  @override
  Iterable<String> get keys => [
    for (final k in inner.keys)
      if (k.startsWith(prefix)) k.substring(prefix.length),
  ];
}

/// The Spaces on this device and which one is open. The legacy `planning`
/// Space, if this device has one, keeps its original unprefixed storage keys
/// (and is seeded from the board feed once); every other Space is local,
/// empty to start, and has its own keys. A new install has no Space at all
/// ([current] is null) until the user creates one or signs in.
class SpaceCatalog {
  SpaceCatalog(
    this.storage, {
    this.planningSeed,
    this.davBase,
    this.httpClient,
    this.backupDir,
    this.items,
  }) {
    _loadAccount();
    _load();
    unawaited(pendingRecordCleanup);
  }

  final KeyValueStorage storage;
  final NoteSource? planningSeed;
  final Uri? davBase;
  final http.Client? httpClient;

  /// Where a native backup goes; null means the device default.
  final String? backupDir;

  /// The per-item backend the Spaces' stores persist into (web: IndexedDB).
  /// When null the [storage] itself is used, one record per key, so tests and
  /// native keep round-tripping through the same storage instance.
  final ItemStore? items;
  late final ItemStore _itemStore = items ?? KeyValueItemStore(storage);

  static const planningId = 'planning';
  static const _accountKey = 'davdart.account.v1';
  static const _userSpaceKey = 'davdart.me.v1';
  static const _goneKey = 'davdart.gone.v1';
  static const _removedKey = 'davdart.removed.v1';

  /// Collection paths of Spaces the user removed from this device: automatic
  /// discovery leaves them out; an explicit Refresh clears the record and
  /// brings them back.
  Set<String> get _removedPaths {
    try {
      final raw = storage.read(_removedKey);
      if (raw == null || raw.isEmpty) return {};
      return {for (final p in jsonDecode(raw) as List) p as String};
    } catch (_) {
      return {};
    }
  }

  void _saveRemovedPaths(Set<String> v) =>
      storage.write(_removedKey, jsonEncode(v.toList()));

  /// Adds collections created elsewhere since the last look, quietly: no
  /// user-space work, nothing marked gone, nothing removed or hidden Spaces
  /// brought back, and any error leaves the local values as they were.
  /// Returns the new Spaces' ids.
  Future<Set<String>> discover() async {
    final a = account;
    if (a == null) return {};
    try {
      var partial = false;
      final found = await _discover(
        a.user,
        a.password,
        onPartial: () => partial = true,
      );
      if (partial || found.isEmpty) return {};
      // A listing that lacks every server-backed workspace is suspect (a wiped
      // server): only an explicit Refresh looks at it.
      final backed = [
        for (final s in spaces)
          if (s.id != userSpaceId && serverPathOf(s) != null) serverPathOf(s)!,
      ];
      final listed = {for (final f in found) _norm(f.path)};
      if (backed.isNotEmpty && backed.every((p) => !listed.contains(p))) {
        return {};
      }
      final removed = _removedPaths;
      return await _exclusive(() async {
        // Signed out, or into another account, while the listing was coming.
        if (account?.user != a.user) return <String>{};
        final known = {for (final s in spaces) s.id};
        await _addFound([
          for (final f in found)
            if (!f.isUserSpace &&
                (!removed.contains(f.path) ||
                    spaces.any((s) => s.collection == f.path)))
              f,
        ], keepCurrent: true);
        _save();
        return {
          for (final s in spaces)
            if (!known.contains(s.id)) s.id,
        };
      });
    } catch (_) {
      return {};
    }
  }

  static const _massKey = 'davdart.gone.mass.v1';

  /// The signed-in server account, if any. Its collections are the account
  /// Spaces; its password lives here once, not in every Space.
  Account? account;

  void _loadAccount() {
    try {
      final raw = storage.read(_accountKey);
      if (raw == null || raw.isEmpty) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      account = Account(j['user'] as String, j['password'] as String);
    } catch (_) {
      account = null;
    }
  }

  Uri get _davBase => davBase ?? Uri.base.resolve('/dav/');
  static const _listKey = 'davdart.spaces.v1';
  static const _currentKey = 'davdart.currentspace.v1';

  final List<SpaceInfo> spaces = [];
  final Set<String> _deleted = {};
  String? current;

  String? _userSpaceId;

  /// Why the account's user-space pair could not be made, for the caller to show.
  /// Cleared as soon as a user space is chosen.
  String? userSpaceIssue;

  /// An empty stored user-space key means "no user space yet, do not pick an arbitrary
  /// server Space": the last attempt to make the pair failed.
  bool _userSpaceUnresolved = false;

  /// Discovery adds account Spaces before the user space is resolved. No default may be
  /// written in that window, or a failed user-space creation locks in an ordinary
  /// server Space for good.
  bool _deferUserSpace = false;

  /// The user's own Space: system storage for the Inbox and captures, never
  /// listed as a workspace. Offline it is a dedicated Space (marked
  /// [SpaceInfo.system]) made with the first workspace; a signed-in account's
  /// flagged user-space collection overrides that on discovery. Null only
  /// before the first Space exists (the first-run screen).
  String? get userSpaceId => _userSpaceId;

  /// The pre-marker store of system Space ids. Read once to mark those Spaces
  /// on their records, then dropped (which also prunes ids of Spaces gone).
  static const _systemKey = 'davdart.systemspaces.v1';

  void _adoptLegacySystemIds() {
    final raw = storage.read(_systemKey);
    if (raw == null) return;
    try {
      final ids = {for (final id in jsonDecode(raw) as List<dynamic>) '$id'};
      for (var i = 0; i < spaces.length; i++) {
        if (ids.contains(spaces[i].id) && !spaces[i].system) {
          spaces[i] = spaces[i].withSystem(true);
        }
      }
    } catch (_) {}
    storage.remove(_systemKey);
  }

  /// Whether [id] is system storage (the user space or a marked Space): it is
  /// never listed, landed on or labelled as a workspace.
  bool isSystemSpace(String id) =>
      id == _userSpaceId || spaces.any((s) => s.id == id && s.system);

  /// The Spaces a person sees as workspaces: every Space but the user space
  /// and the system Spaces.
  List<SpaceInfo> get workspaces => [
    for (final s in spaces)
      if (s.id != _userSpaceId && !s.system) s,
  ];

  /// The Space to open when none is chosen: the first workspace, else the
  /// user space (nothing else exists).
  String? get _landingId => (workspaces.firstOrNull ?? spaces.firstOrNull)?.id;

  /// A Space id no existing Space has. The clock alone is not enough: on the
  /// web it ticks in milliseconds, so the system Space and the first
  /// workspace, made in one go, got the same id.
  String _newId() {
    var t = DateTime.now().microsecondsSinceEpoch;
    while (spaces.any((s) => s.id == 'sp-$t')) {
      t++;
    }
    return 'sp-$t';
  }

  /// Repairs lists saved with that clash. The workspace keeps the shared id,
  /// since its items are stored under it, and loses the system mark it took
  /// from the user space; the system Space moves to a fresh id (captures
  /// made before the repair stay with the workspace). Any other repeat gets a
  /// fresh id.
  void _repairDuplicateIds() {
    var changed = false;
    for (final id in {for (final s in spaces) s.id}) {
      final at = [
        for (var i = 0; i < spaces.length; i++)
          if (spaces[i].id == id) i,
      ];
      if (at.length < 2) continue;
      bool isSys(SpaceInfo s) =>
          s.system && s.name == systemSpaceName && s.collection == null;
      final sys = at.where((i) => isSys(spaces[i])).firstOrNull;
      for (final i in at) {
        if (i == sys) {
          spaces[i] = spaces[i].withId(_newId());
          if (storage.read(_userSpaceKey) == id) {
            storage.write(_userSpaceKey, spaces[i].id);
          }
        } else if (sys != null && i == at.firstWhere((j) => j != sys)) {
          spaces[i] = spaces[i].withSystem(false);
        } else if (i != at.first) {
          spaces[i] = spaces[i].withId(_newId()).withSystem(false);
        }
      }
      changed = true;
    }
    if (changed) _save();
  }

  /// Name of the dedicated system Space; it is never shown.
  static const systemSpaceName = 'Inbox';

  /// Makes the dedicated user space. Never a visible "My workspace".
  void _addSystemSpace() {
    final info = SpaceInfo(
      _newId(),
      systemSpaceName,
      system: true,
    );
    spaces.add(info);
    _chooseUserSpace(info.id);
  }

  SpaceInfo? get userSpaceInfo {
    final id = _userSpaceId;
    if (id == null) return null;
    for (final s in spaces) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Makes [id] the user space and keeps it on the rail. The old fallback is
  /// just an ordinary Space now: it keeps its hidden flag and can be removed.
  void _chooseUserSpace(String id) {
    final i = spaces.indexWhere((s) => s.id == id);
    _userSpaceId = id;
    _userSpaceUnresolved = false;
    userSpaceIssue = null;
    storage.write(_userSpaceKey, id);
    // The user space is system storage whatever it was: the mark survives a
    // lost prefs key and a later sign-out.
    if (i >= 0 && !spaces[i].system) spaces[i] = spaces[i].withSystem(true);
    _save();
  }

  void _load() {
    try {
      final raw = storage.read(_listKey);
      if (raw != null && raw.isNotEmpty) {
        for (final j in jsonDecode(raw) as List<dynamic>) {
          if (j is Map && j['id'] is String && j['name'] is String) {
            spaces.add(
              SpaceInfo(
                j['id'] as String,
                j['name'] as String,
                collection: j['collection'] is String
                    ? j['collection'] as String
                    : null,
                calendar: j['calendar'] is String
                    ? j['calendar'] as String
                    : null,
                notes: j['notes'] != false,
                tasks: j['tasks'] != false,
                events: j['events'] != false,
                hidden: j['hidden'] == true,
                system: j['system'] == true,
                description: j['description'] is String
                    ? j['description'] as String
                    : '',
                color: j['color'] is String ? j['color'] as String : '',
                icon: j['icon'] is String ? j['icon'] as String : '',
                pending: {
                  if (j['pending'] is List)
                    for (final n in j['pending'] as List)
                      if (n is String && SpaceInfo.props.contains(n)) n,
                  if (j['descriptionPending'] == true) 'description',
                },
              ),
            );
          }
        }
      }
    } catch (_) {
      // Keep the unreadable value for recovery instead of overwriting it.
      final raw = storage.read(_listKey);
      if (raw != null) storage.write('$_listKey.unreadable', raw);
      _unreadable = true;
      spaces.clear();
    }
    final stored = storage.read(_listKey);
    final hadList = stored != null && stored.isNotEmpty && !_unreadable;
    // No stored list: an install from before the catalog has its Planning
    // Space in the unprefixed keys; a new install has nothing and no Space.
    if (!hadList && hasLegacyData && !spaces.any((s) => s.id == planningId)) {
      spaces.insert(0, SpaceInfo(planningId, 'Planning'));
      _planningRecreated = true;
    }
    final c = storage.read(_currentKey);
    if (c != null && spaces.any((s) => s.id == c)) {
      current = c;
    }
    _repairDuplicateIds();
    _adoptLegacySystemIds();
    final storedUserSpace = storage.read(_userSpaceKey);
    if (storedUserSpace != null && storedUserSpace.isNotEmpty) {
      final at = spaces.indexWhere((s) => s.id == storedUserSpace);
      if (at >= 0) {
        _userSpaceId = storedUserSpace;
        // An account's pair is system storage too, marked on its record.
        if (!spaces[at].system && spaces[at].collection != null) {
          spaces[at] = spaces[at].withSystem(true);
        }
      } else if (account != null) {
        // Signed in: discovery decides (a marked pair, or a new one), so no
        // stray local Space is made meanwhile.
        _userSpaceUnresolved = true;
      } else {
        // A stored user space that vanished outside the app is re-created as
        // system storage, never as a visible workspace.
        _addSystemSpace();
      }
    } else if (storedUserSpace != null) {
      _userSpaceUnresolved = true;
    } else if (spaces.isNotEmpty) {
      // Key lost or an install from before it: a marked system Space serves
      // again; else (signed out) a dedicated one is made. Never an existing
      // workspace, and never before discovery while signed in.
      final legacy = _defaultUserSpaceId();
      if (legacy != null) {
        _userSpaceId = legacy;
        storage.write(_userSpaceKey, legacy);
      } else if (account == null) {
        _addSystemSpace();
      }
    }
    // Never open on the user space while a workspace exists.
    if (current == null || current == _userSpaceId) current = _landingId;
    _loadGone();
  }

  bool _unreadable = false;

  /// Whether this session re-created the Planning Space for an install that
  /// predates the catalog, so its records may be those of a removed Space.
  bool _planningRecreated = false;

  static const _pendingKey = 'davdart.recordcleanup.v1';

  /// Ids whose per-item records may still be stored although the Space is gone
  /// (a failed delete, or a write that landed after the removal listed the
  /// keys). Persisted so a later session finishes the job, and only ever holds
  /// ids this device removed, never one another tab has just created.
  late final Set<String> _pendingIds = _readPending();

  Set<String> _readPending() {
    try {
      final raw = storage.read(_pendingKey);
      if (raw == null || raw.isEmpty) return {};
      return {
        for (final id in jsonDecode(raw) as List<dynamic>)
          if (id is String) id,
      };
    } catch (_) {
      return {};
    }
  }

  void _writePending() =>
      storage.write(_pendingKey, jsonEncode(_pendingIds.toList()));

  /// Finishes the record cleanups an earlier session could not, for the Spaces
  /// that are still gone. Awaited by tests, best effort in the app.
  late final Future<void> pendingRecordCleanup = _retryPendingRecordCleanup();

  Future<void> _retryPendingRecordCleanup() async {
    for (final id in _pendingIds.toList()) {
      final live = spaces.any((s) => s.id == id);
      // A Space that is live again is in use: its records are its own, except
      // for Planning, which this session re-created for an old install.
      if (live && !(id == planningId && _planningRecreated)) {
        _pendingIds.remove(id);
        _writePending();
        continue;
      }
      await _removeItemRecordsBestEffort(id, _recordPrefix(id));
    }
  }

  /// The per-Space key prefix: Planning keeps the unprefixed keys.
  static String _recordPrefix(String id) => id == planningId ? '' : 'sp.$id.';

  /// The unprefixed keys the legacy Planning Space stores its own data in.
  static const legacyKeys = [
    'davdart.space.v1',
    'davdart.seeded.v1',
    'davdart.server.v1',
    'davdart.lastserver.v1',
  ];

  /// The legacy Planning Space's task keys (unprefixed, like its notes).
  /// Not part of [legacyKeys]: tasks alone never make Planning appear.
  static const legacyTaskKeys = [
    'davdart.tasks.v1',
    'davdart.tasks.v1.unreadable',
  ];

  /// The legacy Planning Space's event keys (same rule as the task keys).
  static const legacyEventKeys = [
    'davdart.events.v1',
    'davdart.events.v1.unreadable',
  ];

  bool get hasLegacyData => legacyKeys.any((k) {
    final v = storage.read(k);
    return v != null && v.isNotEmpty;
  });

  /// The default user space: a local Space already marked as system storage.
  /// Any other Space is a workspace someone made, never taken as system
  /// storage; a dedicated one is made instead.
  String? _defaultUserSpaceId() {
    for (final s in spaces) {
      if (s.system && s.collection == null) return s.id;
    }
    return null;
  }

  /// One-time move for an offline install whose stored user space is its
  /// first local Space (the old default): if that Space holds anything but
  /// inbox items it stays an ordinary visible workspace and a dedicated
  /// system Space takes over the inbox; if it holds nothing else, hiding it
  /// as system storage is fine. Idempotent: the user space is marked system
  /// afterwards, so nothing runs again. Returns true when anything changed.
  Future<bool> migrateUserSpace() async {
    final id = _userSpaceId;
    if (id == null) return false;
    final at = spaces.indexWhere((s) => s.id == id);
    if (at < 0 || spaces[at].system || spaces[at].collection != null) {
      return false;
    }
    final src = sourceFor(id);
    var other = false;
    try {
      other =
          (await src.load()).any(
            (n) => !isInboxNote(n) && !isStructuralNote(n),
          ) ||
          (await src.loadTasks()).isNotEmpty ||
          (await src.loadEvents()).isNotEmpty;
    } catch (_) {
      // Unreadable: keep it visible rather than hide data.
      other = true;
    }
    if (other) {
      _addSystemSpace();
    } else {
      spaces[at] = spaces[at].withSystem(true);
      _save();
    }
    return true;
  }

  /// A fallback that was on this device before sign-in: safe to keep when
  /// the account's user-space pair cannot be made.
  String? _defaultLocalUserSpaceId() => _defaultUserSpaceId();

  void _save() {
    if (_userSpaceUnresolved && _userSpaceId == null)
      storage.write(_userSpaceKey, '');
    if (_userSpaceId == null &&
        spaces.isNotEmpty &&
        account == null &&
        !_deferUserSpace &&
        !_userSpaceUnresolved) {
      final legacy = _defaultUserSpaceId();
      if (legacy != null) {
        _userSpaceId = legacy;
        storage.write(_userSpaceKey, legacy);
      } else {
        _addSystemSpace();
      }
    }
    storage.write(
      _listKey,
      jsonEncode([
        for (final s in spaces)
          {
            'id': s.id,
            'name': s.name,
            if (s.collection != null) 'collection': s.collection,
            if (s.calendar != null) 'calendar': s.calendar,
            if (!s.notes) 'notes': false,
            if (!s.tasks) 'tasks': false,
            if (!s.events) 'events': false,
            if (s.hidden) 'hidden': true,
            if (s.system) 'system': true,
            if (s.description.isNotEmpty) 'description': s.description,
            if (s.color.isNotEmpty) 'color': s.color,
            if (s.icon.isNotEmpty) 'icon': s.icon,
            if (s.pending.isNotEmpty) 'pending': s.pending.toList(),
          },
      ]),
    );
    storage.write(_currentKey, current ?? '');
  }

  /// Hides Space [id] from the rail, or shows it again. The active Space
  /// cannot be hidden: it is the fixed Projects entry.
  void setHidden(String id, {required bool hidden}) {
    final i = spaces.indexWhere((s) => s.id == id);
    if (i < 0 || id == userSpaceId || (hidden && id == current)) return;
    if (spaces[i].hidden == hidden) return;
    spaces[i] = spaces[i].withHidden(hidden);
    _save();
  }

  SpaceInfo? get currentInfo {
    for (final s in spaces) {
      if (s.id == current) return s;
    }
    return null;
  }

  String _unique(String name) {
    var n = name.trim();
    final base = n;
    // The unlisted user space does not take a name from a workspace.
    for (var i = 2; workspaces.any((s) => s.name == n); i++) {
      n = '$base $i';
    }
    return n;
  }

  /// Adds a local Space named [name] and returns it.
  SpaceInfo add(String name) {
    final info = SpaceInfo(
      _newId(),
      _unique(name),
    );
    spaces.add(info);
    _save();
    return info;
  }

  /// Checks the login, remembers it, and adds a Space for every note
  /// collection the user has that is not here yet. Returns how many were
  /// added. Throws, changing nothing, if the server refuses.
  Future<int> signIn(String user, String password) async {
    final cur = account;
    if (cur != null && cur.user != user) {
      throw StateError('Sign out of ${cur.user} first');
    }
    var partial = false;
    final found = await _discover(
      user,
      password,
      onPartial: () => partial = true,
    );
    account = Account(user, password);
    gone.clear();
    _massLossIds = {};
    massLoss = false;
    _saveGone();
    userSpaceIssue = null;
    storage.write(
      _accountKey,
      jsonEncode({'user': user, 'password': password}),
    );
    _deferUserSpace = true;
    try {
      final before = {for (final s in spaces) s.id};
      final added = await _exclusive(() => _addFound(found));
      _updateGone(found, partial, before);
      return added + await _resolveUserSpace(found, account!);
    } finally {
      _deferUserSpace = false;
      _save();
    }
  }

  /// Finds collections created elsewhere since sign-in.
  ///
  /// Only user actions call this (buttons, palette), so a failed user-space
  /// creation is retried once per request and needs no backoff.
  Future<int> refresh() async {
    final a = account;
    if (a == null) return 0;
    var partial = false;
    final found = await _discover(
      a.user,
      a.password,
      onPartial: () => partial = true,
    );
    _lastPartial = partial;
    userSpaceIssue = null;
    _deferUserSpace = true;
    try {
      final before = {for (final s in spaces) s.id};
      final added = await _exclusive(() => _addFound(found));
      if (!partial) _saveRemovedPaths({});
      _updateGone(found, partial, before);
      return added + await _resolveUserSpace(found, a);
    } finally {
      _deferUserSpace = false;
      _save();
    }
  }

  /// A paired Space is gone when its journal is gone or the calendar it
  /// claims is no longer on the server. An empty listing is not trusted as
  /// "everything was deleted", so it leaves [gone] alone.
  bool _updateGone(
    List<FoundCollection> found,
    bool partial, [
    Set<String>? before,
  ]) {
    // Not trusted as "everything was deleted" (empty), nor when some listed
    // collection answered with an error (partial): change nothing.
    if (found.isEmpty || partial) return false;
    final here = {
      for (final f in found) ...[
        _norm(f.path),
        if (f.calendarHref != null) _norm(f.calendarHref!),
      ],
    };
    final journals = {for (final f in found) _norm(f.path): f};
    // A calendar another journal has claimed is no longer its own Space: it
    // is part of that workspace (never "not on the server", never removable).
    final claimed = {
      for (final f in found)
        if (f.calendarHref != null) _norm(f.calendarHref!): f.name,
    };
    gone.clear();
    absorbed.clear();
    calendarMissing.clear();
    for (final s in spaces) {
      final path = serverPathOf(s);
      if (path == null) continue;
      if (claimed.containsKey(path)) {
        absorbed[s.id] = claimed[path]!;
      } else if (!here.contains(path)) {
        gone.add(s.id);
      } else if (s.calendar != null &&
          journals[path]?.calendarMissing == true) {
        calendarMissing.add(s.id);
      }
    }
    // A listing that lacks every server-backed workspace (a wiped or empty
    // server, a user space just recreated) is suspect: bulk removal is off.
    final known = [
      for (final s in spaces)
        if (serverPathOf(s) != null &&
            s.id != userSpaceId &&
            (before == null || before.contains(s.id)))
          s.id,
    ];
    if (known.isNotEmpty && known.every(gone.contains)) {
      _massLossIds = {...known};
    } else {
      // Removed workspaces no longer count; if one of the rest is back the
      // server recovered.
      final live = _massLossIds.where((id) => spaces.any((s) => s.id == id));
      _massLossIds = live.every(gone.contains) ? {...live} : {};
    }
    massLoss = _massLossIds.isNotEmpty && _massLossIds.every(gone.contains);
    _saveGone();
    return true;
  }

  /// The last successful listing lacked ALL server-backed workspaces other
  /// than the user space: the server may have lost data, so only an explicit
  /// per-workspace Remove is offered. Rebuilt from the saved ids on start.
  bool massLoss = false;

  /// The workspaces that vanished together; the suspicion holds while all
  /// of them stay missing (a later rescan sees the new collections only).
  Set<String> _massLossIds = {};

  /// Spaces whose collection is now the paired calendar of another workspace
  /// (id to that workspace's name). Not saved.
  final Map<String, String> absorbed = {};

  /// Journal Spaces whose paired calendar is gone from the server while the
  /// journal is still there. Not saved; shown as a sync note, not removable.
  final Set<String> calendarMissing = {};

  bool _lastPartial = false;

  /// The last discovery listed some collection only as an error answer, so
  /// nothing was judged missing.
  bool get lastListingPartial => _lastPartial;

  /// Looks at the server again and returns the ids of Spaces still missing
  /// from a successful, complete listing; null when the check could not be
  /// made (no account, offline, refused, partial listing). Updates [gone].
  Future<Set<String>?> rescanGone() async {
    final a = account;
    if (a == null) return null;
    try {
      var partial = false;
      final found = await _discover(
        a.user,
        a.password,
        onPartial: () => partial = true,
      );
      if (!_updateGone(found, partial)) return null;
      return {...gone};
    } catch (_) {
      return null;
    }
  }

  /// A Space the server is reachable for again: its flag goes.
  void clearGone(String id) {
    if (gone.remove(id)) _saveGone();
  }

  /// The normalised server path a Space is backed by: its account collection,
  /// or the path it was connected to by hand when that lies under the signed-in
  /// account's home (the one place discovery lists). Null for a local Space.
  String? serverPathOf(SpaceInfo s) {
    final c = s.collection;
    if (c != null) return _norm(c);
    final a = account;
    final hand = _connectedPath(s.id);
    if (a == null || hand == null) return null;
    return hand.startsWith('${_norm(a.user)}/') ? hand : null;
  }

  /// Marks Space [id] as not on the server (a sync met a 404 on its
  /// collection). Kept until a later discovery sees the collection again.
  void markGone(String id) {
    if (!spaces.any((s) => s.id == id) || !gone.add(id)) return;
    _saveGone();
  }

  void _saveGone() {
    storage.write(_goneKey, jsonEncode(gone.toList()));
    storage.write(_massKey, jsonEncode(_massLossIds.toList()));
  }

  void _loadGone() {
    gone.clear();
    try {
      final raw = storage.read(_goneKey);
      if (raw == null || raw.isEmpty || account == null) return;
      for (final id in jsonDecode(raw) as List) {
        if (id is String && spaces.any((s) => s.id == id)) gone.add(id);
      }
      final mass = storage.read(_massKey);
      if (mass != null && mass.isNotEmpty) {
        _massLossIds = {
          for (final id in jsonDecode(mass) as List)
            if (id is String && spaces.any((s) => s.id == id)) id,
        };
        massLoss = _massLossIds.isNotEmpty && _massLossIds.every(gone.contains);
      }
    } catch (_) {}
  }

  /// Ids of account Spaces whose collection the last refresh did not find on
  /// the server (deleted there). Not saved; the Space and its local copy stay
  /// until the user removes it, as it may hold unsynced notes.
  final Set<String> gone = {};

  Future<List<FoundCollection>> _discover(
    String user,
    String password, {
    void Function()? onPartial,
  }) async {
    final found = await CalDavClient.discover(
      _davBase.resolve('${Uri.encodeComponent(user)}/'),
      username: user,
      password: password,
      client: httpClient,
      onPartial: onPartial,
    );
    final all = [
      for (final c in found)
        if (c.holdsNotes || c.holdsTasks || c.holdsEvents)
          FoundCollection(
            c.name,
            davPath(_davBase, c.href),
            notes: c.holdsNotes,
            tasks: c.holdsTasks,
            events: c.holdsEvents,
            calendarHref: c.calendarHref == null
                ? null
                : davPath(_davBase, c.calendarHref!),
            isUserSpace: c.isUserSpace,
            userSpaceOwner: c.userSpace,
            description: c.description,
            color: c.color,
            icon: c.icon,
          ),
    ];
    final byPath = {for (final f in all) _norm(f.path): f};
    final claimed = {
      for (final f in all)
        if (f.calendarHref != null) _norm(f.calendarHref!),
    };
    final out = <FoundCollection>[];
    for (final f in all) {
      // A calendar a journal has claimed is part of that workspace, not a
      // second one. The journal's own display name is the one shown.
      if (claimed.contains(_norm(f.path))) continue;
      final calPath = f.calendarHref;
      if (calPath == null) {
        out.add(f);
        continue;
      }
      final cal = byPath[_norm(calPath)];
      if (cal == null) {
        out.add(
          FoundCollection(
            f.name,
            f.path,
            notes: f.notes,
            tasks: f.tasks,
            events: f.events,
            calendarHref: calPath,
            calendarMissing: true,
            isUserSpace: f.isUserSpace,
            userSpaceOwner: f.userSpaceOwner,
            description: f.description,
            color: f.color,
            icon: f.icon,
          ),
        );
        continue;
      }
      out.add(
        FoundCollection(
          f.name,
          f.path,
          notes: f.notes,
          tasks: f.tasks || cal.tasks,
          events: f.events || cal.events,
          calendarHref: calPath,
          isUserSpace: f.isUserSpace,
          userSpaceOwner: f.userSpaceOwner,
          description: f.description,
          color: f.color,
          icon: f.icon,
        ),
      );
    }
    return out;
  }

  static String _norm(String p) {
    var n = p.replaceAll(RegExp('^/+'), '').replaceAll(RegExp('/+\$'), '');
    try {
      n = Uri.decodeFull(n); // 'a%20b' and 'a b' name the same collection
    } catch (_) {}
    return n;
  }

  KeyValueStorage _scoped(String id) =>
      id == planningId ? storage : PrefixedStorage(storage, 'sp.$id.');

  /// Clears the records of [id] when this device removed a Space with that id
  /// and the cleanup never finished, so a re-created Space starts empty.
  Future<void> _clearIfPending(String id) async {
    if (!_pendingIds.contains(id)) return;
    await _removeItemRecordsBestEffort(id, _recordPrefix(id));
  }

  /// The per-item store for Space [id], ignoring writes once it is deleted.
  ItemStore _guardedItems(String id) =>
      GuardedItemStore(_itemStore, dead: () => _deleted.contains(id));

  /// The collection path a local Space was connected to by hand, if any.
  String? _connectedPath(String id) {
    try {
      final raw = _scoped(id).read(SpaceNoteSource.loginKey);
      if (raw == null || raw.isEmpty) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return j['path'] is String ? _norm(j['path'] as String) : null;
    } catch (_) {
      return null;
    }
  }

  /// The server's display name wins; a name another Space already uses stays.
  void _applyName(int i, String serverName) {
    final n = serverName.trim();
    final s = spaces[i];
    if (n.isEmpty || n == s.name) return;
    if (spaces.any((o) => o.id != s.id && o.name == n)) return;
    spaces[i] = s.renamed(n);
  }

  /// The server's component set and pairing win, like its name. A pairing
  /// that appears or moves on the server is adopted here too, so devices
  /// never split tasks and events between the journal and a stale calendar.
  void _applyComponents(int i, FoundCollection f) {
    final s = spaces[i];
    final source = Source(
      kind: s.source.kind,
      account: s.source.account,
      collection: s.source.collection,
      calendar: f.calendarHref,
      components: ComponentSet(
        notes: f.notes,
        // A journal Space is a project Space: it takes tasks and events too,
        // whatever its collection advertises.
        tasks: f.tasks || f.notes,
        events: f.events || f.notes,
      ),
    );
    final updated = s._copy(source: source);
    if (updated.source != s.source) spaces[i] = updated;
  }

  /// The server's description, colour and icon win, each unless a local
  /// edit of it has not reached the server yet (then the local value is kept,
  /// never lost to an older one).
  void _applyProps(int i, FoundCollection f) {
    final s = spaces[i];
    final served = {
      'description': f.description,
      'color': f.color,
      'icon': f.icon,
    };
    final take = {
      for (final e in served.entries)
        if (!s.pending.contains(e.key) && s.prop(e.key) != e.value)
          e.key: e.value,
    };
    if (take.isNotEmpty) spaces[i] = s.withProps(take);
  }

  Completer<void>? _addBusy;

  /// Runs [f] when no other add is running: discovery, Refresh and sign-in
  /// never run [_addFound] at once, so a collection is never added twice.
  Future<T> _exclusive<T>(Future<T> Function() f) async {
    while (_addBusy != null) {
      await _addBusy!.future;
    }
    final mine = _addBusy = Completer<void>();
    try {
      return await f();
    } finally {
      _addBusy = null;
      mine.complete();
    }
  }

  Future<int> _addFound(
    List<FoundCollection> found, {
    bool keepCurrent = false,
  }) async {
    var added = 0;
    for (final f in found) {
      final id = 'srv-${Uri.encodeComponent(f.path)}';
      final have = spaces.indexWhere((s) => s.collection == f.path);
      if (have >= 0) {
        _applyName(have, f.name);
        _applyComponents(have, f);
        _applyProps(have, f);
        continue;
      }
      // A local copy left by an earlier sign-out, or a Space connected to
      // this collection by hand: link it instead of adding a duplicate.
      var at = spaces.indexWhere((s) => s.id == id);
      if (at < 0) {
        at = spaces.indexWhere(
          (s) => s.collection == null && _connectedPath(s.id) == _norm(f.path),
        );
        if (at >= 0) _adoptLogin(spaces[at].id);
      }
      if (at >= 0) {
        final local = spaces[at];
        final served = {
          'description': f.description,
          'color': f.color,
          'icon': f.icon,
        };
        String keep(String n, String server) =>
            local.pending.contains(n) || server.isEmpty
            ? local.prop(n)
            : server;
        spaces[at] = SpaceInfo(
          spaces[at].id,
          spaces[at].name,
          collection: f.path,
          calendar: f.calendarHref,
          notes: f.notes,
          tasks: f.tasks,
          events: f.events,
          hidden: spaces[at].hidden,
          system: spaces[at].system,
          // Per property: an unsent local value wins and is sent; else the
          // server's, and a local value the empty server lacks is sent too.
          description: keep('description', f.description),
          color: keep('color', f.color),
          icon: keep('icon', f.icon),
          pending: {
            for (final n in SpaceInfo.props)
              if (local.pending.contains(n) ||
                  (served[n]!.isEmpty && local.prop(n).isNotEmpty))
                n,
          },
        );
        _applyName(at, f.name);
        added++;
        continue;
      }
      // The id is derived from the collection path, so a Space removed earlier
      // for the same collection gets it back: its old records must not be
      // loaded as live data, so clear them before its stores exist. The id
      // stops being dead only after that, so a save or sync of the removed
      // Space that is still running is ignored instead of writing records the
      // clear does not know about.
      await _clearIfPending(id);
      _deleted.remove(id);
      spaces.add(
        SpaceInfo(
          id,
          _unique(f.name),
          collection: f.path,
          calendar: f.calendarHref,
          notes: f.notes,
          tasks: f.tasks,
          events: f.events,
          description: f.description,
          color: f.color,
          icon: f.icon,
        ),
      );
      added++;
    }
    if (!keepCurrent && (current == null || current == _userSpaceId)) {
      current = _landingId;
    }
    _save();
    return added;
  }

  /// The flagged paired journal with the lowest path, when discovery saw one.
  FoundCollection? _flaggedUserSpace(List<FoundCollection> found) {
    final flagged =
        found
            .where((f) => f.isUserSpace && f.notes && f.calendarHref != null)
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    return flagged.firstOrNull;
  }

  /// A local Space from before sign-in is a safe user-space fallback; a server
  /// Space found by discovery is not, until its pair is known to exist.
  ///
  /// With [keepUnresolved] (a server marker exists that is not a usable
  /// pair) and no local system Space, the user space stays unresolved: no
  /// stray local Space is made behind the server's back.
  void _fallbackLocalUserSpace({bool keepUnresolved = false}) {
    if (_userSpaceId != null || _userSpaceUnresolved) return;
    final local = _defaultLocalUserSpaceId();
    if (local != null) {
      _chooseUserSpace(local);
    } else if (keepUnresolved) {
      _userSpaceUnresolved = true;
    }
  }

  /// Discovery's marker decides the user space. Without one, an account gets
  /// its own user-space pair once; a local Space keeps being the fallback
  /// while signed out.
  Future<int> _resolveUserSpace(List<FoundCollection> found, Account a) async {
    // Owner matching waits for per-person logins; any flagged journal is adopted.
    final flagged = _flaggedUserSpace(found);
    if (flagged != null) {
      final at = spaces.indexWhere((s) => s.collection == flagged.path);
      if (at >= 0) {
        _chooseUserSpace(spaces[at].id);
      } else {
        _fallbackLocalUserSpace(keepUnresolved: true);
      }
      return 0;
    }
    // A marker on something that is not a paired journal still means a
    // user-space collection exists: never create a second one behind its back.
    if (found.any((f) => f.isUserSpace)) {
      _fallbackLocalUserSpace(keepUnresolved: true);
      return 0;
    }
    final added = await _createUserSpacePair(a, found);
    _fallbackLocalUserSpace();
    return added;
  }

  /// Leaves the user space unset (and tells the caller why) when the account pair could
  /// not be made, instead of silently locking an unrelated Space in.
  void _userSpaceCreationFailed(Object error) {
    userSpaceIssue = 'Could not set up storage for your inbox: $error';
    // A user space that still exists (the dedicated system Space, or the
    // legacy Planning one) keeps serving; nothing unrelated is locked in.
    final cur = _userSpaceId;
    if (cur != null && !gone.contains(cur)) return;
    final local = _defaultLocalUserSpaceId();
    if (local != null) {
      _chooseUserSpace(local);
    } else {
      _addSystemSpace();
    }
    // The message must survive the successful choice of a fallback.
    userSpaceIssue = 'Could not set up storage for your inbox: $error';
  }

  /// The collection id for an account's user-space pair: the login name, lower-case
  /// with everything outside DAV-safe characters replaced by dashes.
  static String _userSpaceCollectionId(String user) {
    final id = user.toLowerCase().replaceAll(RegExp(r'[^a-z0-9._-]'), '-');
    return id.isEmpty || id == '.' || id == '..' ? 'account' : id;
  }

  /// Creates the account's user-space journal and calendar under their own names,
  /// sets both properties and records the pair. Collections already on the
  /// server without the marker are left alone; the pair moves to the
  /// account-name suffixed paths instead. Returns how many workspaces were
  /// newly listed.
  Future<int> _createUserSpacePair(
    Account a,
    List<FoundCollection> found,
  ) async {
    // Discovery can miss a marker written while it was reading. Another
    // device's flagged pair always wins over a second one.
    if (found.any((f) => f.isUserSpace)) return 0;
    final home = _service(a).home;
    final base = _userSpaceCollectionId(a.user);
    var journalId = base;
    var calendarId = '$base-cal';
    final taken = <String>{
      for (final f in found) ...[
        _norm(f.path),
        if (f.calendarHref != null) _norm(f.calendarHref!),
      ],
    };
    if (taken.contains(_norm(davPath(_davBase, home.resolve('$journalId/'))))) {
      journalId = '$base-me';
      calendarId = '$base-me-cal';
    } else if (taken.contains(
      _norm(davPath(_davBase, home.resolve('$calendarId/'))),
    )) {
      calendarId = '$base-me-cal';
    }
    final journal = home.resolve('$journalId/');
    final calendar = home.resolve('$calendarId/');
    final journalPath = davPath(_davBase, journal);
    final calPath = davPath(_davBase, calendar);

    // A pair made by this device and still on the server keeps its local
    // Space: reapply the properties instead of making another one. A pair
    // deleted elsewhere must be recreated, not left flagged as the user space forever.
    final existing = spaces.indexWhere((s) => s.collection == journalPath);
    final stillThere = found.any((f) => _norm(f.path) == _norm(journalPath));
    // An empty listing is not trusted as "everything was deleted": keep
    // the local pair then, as discovery does for ordinary Spaces.
    if (existing >= 0 && (found.isEmpty || stillThere)) {
      final linked = spaces[existing].calendar;
      final cal = linked == null ? calendar : _davBase.resolve(linked);
      await _ignoreServerError(
        () => CalDavClient.setPairing(
          journal,
          cal,
          username: a.user,
          password: a.password,
          client: httpClient,
        ),
      );
      await _ignoreServerError(
        () => CalDavClient.setUserSpace(
          journal,
          username: a.user,
          password: a.password,
          client: httpClient,
        ),
      );
      _chooseUserSpace(spaces[existing].id);
      return 0;
    }
    // A stale local Space at this path is never removed here: it may hold
    // the only copy of unsynced notes. When the pair below is recreated at
    // the same path, _addFound adopts it in place; if creation fails it stays
    // a (gone) workspace for the user to remove through the normal prompt.

    // Recovery only: the stale Space's local items must be sent again, not
    // read as deleted by a sync that races the creation. Written before the
    // first collection exists; if creation fails the flag only makes the next
    // sync re-attach, which is harmless.
    final stale = spaces.indexWhere((s) => s.collection == journalPath);
    if (stale >= 0) {
      _scoped(spaces[stale].id).write(SpaceNoteSource.resyncKey, '1');
    }
    var createdJournal = false;
    var createdCalendar = false;
    try {
      await CalDavClient.createCollection(
        home,
        a.user,
        username: a.user,
        password: a.password,
        client: httpClient,
        id: journalId,
        components: const ['VJOURNAL', 'VTODO', 'VEVENT'],
      );
      createdJournal = true;
      await CalDavClient.createCollection(
        home,
        '${a.user} calendar',
        username: a.user,
        password: a.password,
        client: httpClient,
        id: calendarId,
        components: const ['VTODO', 'VEVENT'],
      );
      createdCalendar = true;
      await CalDavClient.setPairing(
        journal,
        calendar,
        username: a.user,
        password: a.password,
        client: httpClient,
      );
      await CalDavClient.setUserSpace(
        journal,
        username: a.user,
        password: a.password,
        client: httpClient,
      );
    } catch (e) {
      if (createdCalendar) {
        await _ignoreServerError(
          () => CalDavClient.deleteCollection(
            calendar,
            username: a.user,
            password: a.password,
            client: httpClient,
          ),
        );
      }
      if (createdJournal) {
        await _ignoreServerError(
          () => CalDavClient.deleteCollection(
            journal,
            username: a.user,
            password: a.password,
            client: httpClient,
          ),
        );
      }
      _userSpaceCreationFailed(e);
      return 0;
    }

    final before = spaces.length;
    await _addFound([
      FoundCollection(
        a.user,
        journalPath,
        calendarHref: calPath,
        isUserSpace: true,
        userSpaceOwner: a.user,
      ),
    ]);
    final at = spaces.indexWhere((s) => s.collection == journalPath);
    if (at >= 0) {
      // The journal is back on the server, so this Space is no longer gone.
      if (gone.remove(spaces[at].id)) _saveGone();
      _chooseUserSpace(spaces[at].id);
    } else {
      _userSpaceCreationFailed('the new pair was not listed');
    }
    return spaces.length - before;
  }

  /// Rewrites a hand-made login so the Space uses the account's password.
  void _adoptLogin(String id) {
    final a = account;
    if (a == null) return;
    final own = _scoped(id);
    try {
      final j = jsonDecode(
        own.read(SpaceNoteSource.loginKey)!,
      ) as Map<String, dynamic>;
      own.write(
        SpaceNoteSource.loginKey,
        jsonEncode({'path': j['path'], 'user': a.user, 'account': true}),
      );
    } catch (_) {}
  }

  /// The shared core service for the signed-in account's collections.
  CollectionService _service(Account a) => CollectionService(
    home: _davBase.resolve('${Uri.encodeComponent(a.user)}/'),
    username: a.user,
    password: a.password,
    httpClient: httpClient,
  );

  /// The other workspace that uses [s]'s calendar as its own journal or
  /// paired calendar, if any. A pairing comes from a server property, so a
  /// bad value must never let a delete or rename touch another Space's data.
  String? _calendarConflict(SpaceInfo s) {
    final cal = s.calendar;
    if (cal == null) return null;
    final path = _norm(cal);
    if (s.collection != null && _norm(s.collection!) == path) return s.name;
    for (final o in spaces) {
      if (o.id == s.id) continue;
      if (o.collection != null && _norm(o.collection!) == path) return o.name;
      if (o.calendar != null && _norm(o.calendar!) == path) return o.name;
    }
    return null;
  }

  /// Renames Space [id]. For an account Space the server's display name is
  /// changed first, so other apps see it; null means done, else the reason.
  Future<String?> renameSpace(String id, String name) async {
    final n = name.trim();
    final i = spaces.indexWhere((s) => s.id == id);
    if (i < 0) return 'No such workspace';
    if (n.isEmpty) return 'Enter a name';
    if (spaces.any((s) => s.id != id && s.name == n)) {
      return 'Another workspace already has that name';
    }
    final conflict = _calendarConflict(spaces[i]);
    if (conflict != null) {
      return 'The calendar is also used by "$conflict"; nothing was renamed';
    }
    final a = account;
    final path = spaces[i].collection;
    if (path != null && a != null) {
      try {
        final calPath = spaces[i].calendar;
        if (calPath == null) {
          await _service(a).rename(_davBase.resolve(path), n);
        } else {
          // The calendar's display name follows the journal's. If the second
          // write fails the local name stays put, so the pair is still
          // described by one name on this device.
          await CalDavClient.renameCollection(
            _davBase.resolve(calPath),
            '$n calendar',
            username: a.user,
            password: a.password,
            client: httpClient,
          );
          await CalDavClient.renameCollection(
            _davBase.resolve(path),
            n,
            username: a.user,
            password: a.password,
            client: httpClient,
          );
        }
      } catch (e) {
        return 'Could not rename on the server: $e';
      }
    }
    // The list may have changed while the server answered.
    final j = spaces.indexWhere((s) => s.id == id);
    if (j < 0) return null;
    if (spaces.any((s) => s.id != id && s.name == n)) {
      return 'Another workspace took that name meanwhile';
    }
    spaces[j] = spaces[j].renamed(n);
    _save();
    return null;
  }

  /// True for a refusal that means the share is read-only.
  static bool _readOnly(Object e) =>
      e is CalDavException && (e.statusCode == 403 || e.statusCode == 405);

  /// Sets the description of Space [id]; see [setProps].
  Future<String?> setDescription(String id, String text) =>
      setProps(id, {'description': text.trim()});

  /// Sets the colour key and icon name of Space [id] (empty for none); see
  /// [setProps]. Only a value that changed is written, so saving a dialog
  /// with no colour or icon change sends nothing.
  Future<String?> setAppearance(String id, String color, String icon) {
    final sp = spaces.where((s) => s.id == id).firstOrNull;
    return setProps(id, {
      if (sp == null || sp.color != color || sp.pending.contains('color'))
        'color': color,
      if (sp == null || sp.icon != icon || sp.pending.contains('icon'))
        'icon': icon,
    });
  }

  /// Sets synced properties of Space [id] (`description`, `color`, `icon`).
  /// The local values are kept first, so nothing is lost; an account Space
  /// then writes them to its journal collection in one PROPPATCH. Null means
  /// done, else why the server write failed (the values stay, marked unsent,
  /// until a retry succeeds). A read-only refusal returns 'read-only' and
  /// clears the marks: the local values stay only until the next discovery.
  Future<String?> setProps(String id, Map<String, String> values) async {
    final i = spaces.indexWhere((s) => s.id == id);
    if (i < 0) return 'No such workspace';
    if (values.isEmpty) return null;
    final a = account;
    final path = spaces[i].collection;
    final remote = path != null && a != null;
    // A signed-out copy of an account workspace keeps its edit unsent, for
    // the next sign-in.
    final owed = remote || (path == null && id.startsWith('srv-'));
    spaces[i] = spaces[i].withProps(values, pending: owed);
    _save();
    if (!remote) return null;
    return _sendProps(id, path, values, a);
  }

  Future<String?> _sendProps(
    String id,
    String path,
    Map<String, String> values,
    Account a,
  ) async {
    void settle() {
      final j = spaces.indexWhere((s) => s.id == id);
      if (j < 0) return;
      // Only values still equal to what was sent are settled: a newer edit
      // made meanwhile stays unsent.
      final done = {
        for (final e in values.entries)
          if (spaces[j].prop(e.key) == e.value) e.key: e.value,
      };
      if (done.isEmpty) return;
      spaces[j] = spaces[j].withProps(done);
      _save();
    }

    try {
      await CalDavClient.setProperties(
        _davBase.resolve(path),
        'urn:davdart',
        values,
        username: a.user,
        password: a.password,
        client: httpClient,
      );
    } catch (e) {
      if (_readOnly(e)) {
        settle();
        return 'read-only';
      }
      return 'could not reach the server ($e)';
    }
    settle();
    return null;
  }

  /// True when an account workspace has a synced property to send.
  bool get hasPending =>
      account != null &&
      spaces.any((s) => s.collection != null && s.pending.isNotEmpty);

  /// Sends every unsent property of an account workspace. A mark is cleared
  /// only by a success (or a read-only refusal). Returns the names of the
  /// workspaces that turned out to be read-only.
  Future<List<String>> flushPending() async {
    final a = account;
    if (a == null) return const [];
    final readOnly = <String>[];
    for (final s in [...spaces]) {
      final path = s.collection;
      if (path == null || s.pending.isEmpty) continue;
      final err = await _sendProps(s.id, path, {
        for (final n in s.pending) n: s.prop(n),
      }, a);
      if (err == 'read-only') readOnly.add(s.name);
    }
    return readOnly;
  }

  /// Creates a new collection on the server and a Space for it.
  /// With [notes] false the collection is created without VJOURNAL (tasks
  /// and events only), which calendar apps such as Vivaldi can read.
  Future<SpaceInfo> addOnServer(String name, {bool notes = true}) async {
    final a = account;
    if (a == null) throw StateError('Not signed in');
    final shown = _unique(name);
    final service = _service(a);
    final url = (await service.create(
      shown,
      components: notes
          ? const ['VJOURNAL', 'VTODO', 'VEVENT']
          : const ['VTODO', 'VEVENT'],
    )).href!;
    final path = davPath(_davBase, url);
    String? calPath;
    if (notes) {
      // A paired workspace keeps notes on the journal and tasks/events in a
      // sibling collection named after its path id.
      final id = path.split('/').where((s) => s.isNotEmpty).last;
      final calName = '$id-cal';
      final calUrl = service.home.resolve('$calName/');
      var created = false;
      try {
        await CalDavClient.createCollection(
          service.home,
          '$shown calendar',
          username: a.user,
          password: a.password,
          client: httpClient,
          components: const ['VTODO', 'VEVENT'],
          id: calName,
        );
        created = true;
        await CalDavClient.setPairing(
          url,
          calUrl,
          username: a.user,
          password: a.password,
          client: httpClient,
        );
      } catch (_) {
        // Nothing is recorded locally until both collections exist and the
        // server knows they belong together.
        if (created) {
          await _ignoreServerError(
            () => CalDavClient.deleteCollection(
              calUrl,
              username: a.user,
              password: a.password,
              client: httpClient,
            ),
          );
        }
        await _ignoreServerError(
          () => CalDavClient.deleteCollection(
            url,
            username: a.user,
            password: a.password,
            client: httpClient,
          ),
        );
        rethrow;
      }
      calPath = davPath(_davBase, calUrl);
    }
    final info = SpaceInfo(
      'srv-${Uri.encodeComponent(path)}',
      shown,
      collection: path,
      calendar: calPath,
      notes: notes,
    );
    await _clearIfPending(info.id);
    _deleted.remove(info.id);
    spaces.add(info);
    _save();
    return info;
  }

  /// What the server holds for account Space [id]: the collection's name
  /// there (the typed confirmation must match it) and its item count.
  Future<({String name, int items})> serverCollection(String id) async {
    final a = account;
    final path = spaces.where((s) => s.id == id).firstOrNull?.collection;
    if (a == null || path == null) throw StateError('Not an account workspace');
    final svc = _service(a);
    final href = _davBase.resolve(path);
    final hit = (await svc.list())
        .where((c) => c.href.path == _slash(href).path)
        .firstOrNull;
    if (hit == null) throw StateError('The server has no such collection');
    final plan = await svc.delete(
      href,
      confirmName: hit.name,
      backupDir: backupDir ?? backup.backupDirectory(),
      allowNonEmpty: true,
      dryRun: true,
    );
    return (name: hit.name, items: plan.itemCount ?? 0);
  }

  /// Where a backup ends up, for the delete dialog.
  static const backupWhere = backup.backupWhere;
  static const backupNote = backup.backupNote;

  static Uri _slash(Uri u) =>
      u.path.endsWith('/') ? u : u.replace(path: '${u.path}/');

  /// Deletes Space [id]'s collection from the server for everyone, after
  /// [confirmName] matches the server's name exactly. With [keepBackup] an
  /// ICS snapshot is saved first. Null means deleted (the caller removes the
  /// Space locally), else the server's or the safety rule's reason.
  Future<String?> deleteOnServer(
    String id, {
    required String confirmName,
    bool keepBackup = true,
  }) async {
    final a = account;
    final info = spaces.where((s) => s.id == id).firstOrNull;
    final path = info?.collection;
    if (id == userSpaceId) return 'Your own workspace cannot be deleted';
    if (a == null || path == null) return 'Not an account workspace';
    final conflict = _calendarConflict(info!);
    if (conflict != null) {
      return 'The calendar is also used by "$conflict"; nothing was deleted';
    }
    final service = _service(a);
    final dir = backupDir ?? backup.backupDirectory();
    final writer = keepBackup ? backup.backupWriter() : (_, _) => null;
    try {
      // The service handles both halves of a pair: it checks the journal's
      // name and backs up each collection before deleting anything. Never
      // remove the calendar here first, or a refused journal delete would
      // leave the tasks and events gone without a backup.
      await service.delete(
        _davBase.resolve(path),
        confirmName: confirmName,
        backupDir: dir,
        allowNonEmpty: true,
        backupWriter: writer,
      );
      return null;
    } on CollectionSafetyException catch (e) {
      return e.message;
    } catch (e) {
      return 'Could not delete on the server: $e';
    }
  }

  /// Best effort rollback of a collection that was just created.
  Future<void> _ignoreServerError(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }

  /// Signs out. Account Spaces stay on this device as local copies.
  void signOut() {
    account = null;
    gone.clear();
    _massLossIds = {};
    massLoss = false;
    absorbed.clear();
    calendarMissing.clear();
    _saveGone();
    storage.write(_accountKey, '');
    for (var i = 0; i < spaces.length; i++) {
      final s = spaces[i];
      if (s.collection == null) continue;
      spaces[i] = SpaceInfo(
        s.id,
        s.name,
        hidden: s.hidden,
        system: s.system,
        description: s.description,
        // An unsent description survives sign-out and goes out at the next
        // sign-in.
        pending: s.pending,
        color: s.color,
        icon: s.icon,
      );
      // It is a plain local copy now: forget the sync bases, so signing in
      // again merges by note id and never replays local deletes to the server.
      final own = _scoped(s.id);
      own.write(SpaceNoteSource.lastServerKey, '');
      own.write(SpaceNoteSource.resyncKey, '');
      own.write(SpaceNoteSource.loginKey, '');
    }
    _save();
    // Offline, the local default is the user space again; the server's pair is now a
    // plain local Space and can be hidden or removed like any other.
    final fallback = _defaultUserSpaceId();
    if (fallback != null && fallback != _userSpaceId)
      _chooseUserSpace(fallback);
  }

  /// Deletes a Space from this device and everything stored for it (never
  /// anything on a server). If it was open, the nearest remaining Space
  /// opens (the next one, else the previous); [current] is null when none
  /// remain. The legacy Planning Space has unprefixed keys: exactly
  /// [legacyKeys] go, never another Space's keys. Per-item records in the
  /// [ItemStore] are removed too.
  Future<bool> remove(String id, {bool force = false}) async {
    final at = spaces.indexWhere((s) => s.id == id);
    if (at < 0 || (id == userSpaceId && !force)) return false;
    final path = spaces[at].collection;
    if (path != null) _saveRemovedPaths({..._removedPaths, path});
    _massLossIds.remove(id);
    massLoss = _massLossIds.isNotEmpty && _massLossIds.every(gone.contains);
    gone.remove(id);
    _saveGone();
    _deleted.add(id);
    final prefix = id == planningId ? '' : 'sp.$id.';
    if (id == planningId) {
      for (final k in [...legacyKeys, ...legacyTaskKeys, ...legacyEventKeys]) {
        storage.remove(k);
      }
    } else {
      final scoped = PrefixedStorage(storage, 'sp.$id.');
      // 'sp.a.b.' keys belong to Space 'a.b', not to 'a'.
      final longer = [
        for (final s in spaces)
          if (s.id != id && s.id.startsWith('$id.')) 'sp.${s.id}.',
      ];
      for (final k in scoped.keys.toList()) {
        if (longer.any((p) => 'sp.$id.$k'.startsWith(p))) continue;
        scoped.remove(k);
      }
    }
    // The in-memory removal comes first: the Space is gone from the lists and
    // saved before the record store is asked to do anything, so it is never
    // listed while already refusing writes.
    spaces.removeAt(at);
    if (current == id) {
      current =
          neighbourOf(id, removed: at) ??
          spaces.firstOrNull?.id; // only the user space is left
    }
    _save();
    // Marked before the records are touched: if anything below fails, a later
    // session (or the Space coming back) still knows they may be there.
    _pendingIds.add(id);
    _writePending();
    await _removeItemRecordsBestEffort(id, prefix);
    return true;
  }

  /// Removes the per-item records of a Space that is already gone from the
  /// lists. Best effort: the Space is deleted even when the record store
  /// cannot answer, so it can never be left half deleted (listed but ignoring
  /// its writes, with its keys already removed).
  Future<void> _removeItemRecordsBestEffort(String id, String prefix) async {
    try {
      await _removeItemRecords(id, prefix);
      _pendingIds.remove(id);
      _writePending();
    } catch (_) {
      // Left in the pending set, so the next session or the Space's recreation
      // tries again; the Space itself is already gone from the lists.
    }
  }

  static const _recordCleanupPasses = 4;

  /// Removes the per-item records (items and meta) of Space [id] from the
  /// [ItemStore]; [prefix] is '' for Planning, else `sp.<id>.`.
  Future<void> _removeItemRecords(String id, String prefix) async {
    final recordPrefixes = [
      '${prefix}davdart.space.v1',
      id == planningId ? 'davdart.tasks.v1' : '${prefix}tasks.v1',
      id == planningId ? 'davdart.events.v1' : '${prefix}events.v1',
    ];
    // A write that passed the dead-Space check before the Space went away can
    // commit after the key list was read, so a pass that removes something is
    // followed by another. Nothing left after [_recordCleanupPasses] means the
    // keys are still being written and the cleanup stays pending.
    for (var pass = 0; pass < _recordCleanupPasses; pass++) {
      final keys = [
        for (final k in (await _itemStore.keys()).toList())
          if (recordPrefixes.any((p) => k.startsWith('$p/'))) k,
      ];
      if (keys.isEmpty) return;
      for (final k in keys) {
        await _itemStore.remove(k);
      }
    }
    throw StateError('records of Space $id are still stored');
  }

  /// The workspace [remove] would open after [id] goes, or null. The user
  /// space is never a neighbour.
  String? neighbourOf(String id, {int? removed}) {
    // [removed]: [id] is already out of [spaces], at that index.
    final at = removed ?? spaces.indexWhere((s) => s.id == id);
    if (at < 0) return null;
    final rest = [
      for (final s in spaces)
        if (s.id != id && s.id != _userSpaceId) s,
    ];
    if (rest.isEmpty) return null;
    var before = 0;
    for (final s in spaces.take(at)) {
      if (s.id != id && s.id != _userSpaceId) before++;
    }
    return rest[before < rest.length ? before : rest.length - 1].id;
  }

  void select(String id) {
    if (!spaces.any((s) => s.id == id)) return;
    current = id;
    _save();
  }

  /// The note source for Space [id].
  SpaceNoteSource sourceFor(String id) {
    final info = spaces.firstWhere((s) => s.id == id);
    final scoped = PrefixedStorage(
      storage,
      id == planningId ? '' : 'sp.$id.',
      dead: () => _deleted.contains(id),
    );
    final prefix = id == planningId ? '' : 'sp.$id.';
    final noteKey = 'davdart.space.v1';
    final taskKey = id == planningId ? 'davdart.tasks.v1' : 'tasks.v1';
    final eventKey = id == planningId ? 'davdart.events.v1' : 'events.v1';
    return SpaceNoteSource(
      Space(
        SpaceConfig(id: id, name: info.name),
        PersistentNoteStore(
          scoped,
          items: _guardedItems(id),
          key: noteKey,
          prefix: '$prefix$noteKey',
        ),
      ),
      seed: id == planningId ? planningSeed : null,
      taskStore: PersistentTaskStore(
        scoped,
        items: _guardedItems(id),
        key: taskKey,
        prefix: '$prefix$taskKey',
      ),
      eventStore: PersistentEventStore(
        scoped,
        items: _guardedItems(id),
        key: eventKey,
        prefix: '$prefix$eventKey',
      ),
      source: info.source.withAccount(info.onServer ? account?.user : null),
      calendarPath: info.calendar,
      catalogCalendar: true,
      account: info.onServer ? account : null,
      flags: scoped,
      davBase: davBase,
      httpClient: httpClient,
    );
  }
}
