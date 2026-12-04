import 'activity.dart';
import 'caldav.dart';
import 'comment.dart' show isThreadNote;
import 'note.dart';
import 'saved_view.dart' show isViewNote;
import 'store.dart';
import 'sync_engine.dart';

/// What a Space is, saved to disk without any password.
class SpaceConfig {
  SpaceConfig({required this.id, required this.name, this.url, this.user});

  final String id;
  String name;

  /// CalDAV collection URL, or null for a local-only Space.
  String? url;
  String? user;

  bool get hasServer => url != null;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'user': user,
      };

  factory SpaceConfig.fromJson(Map<String, dynamic> j) => SpaceConfig(
        id: j['id'] as String,
        name: j['name'] as String,
        url: j['url'] as String?,
        user: j['user'] as String?,
      );
}

/// One body of notes: a project, an inbox. Always usable offline; a server is
/// optional and can be attached or detached at any time.
class Space {
  Space(
    this.config,
    this.store, {
    CalDavClient? client,
    DateTime Function()? now,
  })  : _client = client,
        _now = now;

  final SpaceConfig config;
  final NoteStore store;
  CalDavClient? _client;
  final DateTime Function()? _now;
  SyncEngine? _engine;

  /// Set by [SpaceBook] so attach and detach are saved to disk.
  void Function()? onConfigChanged;

  SyncEngine get _sync => _engine ??= SyncEngine(_client!, store, now: _now);

  bool get isLocalOnly => _client == null;

  /// The client this Space's notes engine uses, when attached. A combined
  /// sync checks that tasks and events share it before sending one REPORT.
  CalDavClient? get client => _client;

  /// The Space has a server saved but no login in this session.
  bool get needsPassword => config.hasServer && _client == null;

  // One engine (and its http.Client) for the life of the Space, not one per
  // call: a client is never closed here, so each call used to leak sockets.
  late final SyncEngine _local = SyncEngine(
    // Local edits never touch the network; a throwaway client is not
    // needed because save/delete/notes only use the store.
    CalDavClient(
      collection: Uri.parse('http://localhost/'),
      username: '',
      password: '',
    ),
    store,
    now: _now,
  );

  Future<List<Note>> notes() => (_engine ?? _local).notes();

  /// When set, every [save] of an item adds its change to the item's
  /// activity trail (same save; see [ActivityStamper]). Comments, inbox
  /// items and saved views are not items and get no trail.
  ActivityStamper? stamper;

  Future<Note> save(Note n) async {
    final st = stamper;
    if (st != null && !isViewNote(n) && !isThreadNote(n)) {
      final before = (await store.get(n.uid))?.local;
      n = n.copyWith();
      st.stamp(before, n, n.extraLines);
    }
    return (_engine ?? _local).save(n);
  }

  Future<void> delete(String uid) => (_engine ?? _local).delete(uid);

  /// Syncs with the attached server. Local-only Spaces have nothing to do.
  Future<SyncReport?> sync() async {
    if (needsPassword) {
      throw StateError('${config.name} has a server but no login yet');
    }
    return isLocalOnly ? null : _sync.sync();
  }

  /// Applies and pushes a note result fetched by a combined sync, so one
  /// REPORT can feed this Space alongside its tasks and events.
  Future<SyncReport?> applyFetchedAndPush(
    SyncResult res, {
    required String? tokenUsed,
    bool collectionEmpty = false,
  }) async {
    if (needsPassword) {
      throw StateError('${config.name} has a server but no login yet');
    }
    return isLocalOnly
        ? null
        : _sync.applyFetchedAndPush(
            res,
            tokenUsed: tokenUsed,
            collectionEmpty: collectionEmpty,
          );
  }

  /// Connects this Space to a CalDAV collection. Every note here counts as not
  /// yet on the server, so the first [sync] sends them all and merges with
  /// whatever the server already holds, matching notes by UID.
  Future<void> attach(CalDavClient client, {String? url, String? user}) async {
    _client = client;
    _engine = null;
    config
      ..url = url ?? client.collection.toString()
      ..user = user ?? client.username;
    for (final s in await store.all()) {
      s.base = null;
      s.local.href = null;
      s.local.etag = null;
      s.dirty = !s.deleted;
      if (s.deleted) {
        await store.remove(s.local.uid);
      } else {
        await store.put(s.local.uid, s);
      }
    }
    await store.setSyncToken(null);
    onConfigChanged?.call();
  }

  /// Uses [client] for a server this Space is already attached to (for example
  /// after an app restart or a reconnect to the same collection), without
  /// marking any note as unsynced. The server is saved in the config again.
  void connectExisting(CalDavClient client) {
    _client = client;
    _engine = null;
    config
      ..url = client.collection.toString()
      ..user = client.username;
    onConfigChanged?.call();
  }

  /// Disconnects from the server and keeps every note locally.
  Future<void> detach() async {
    _client = null;
    _engine = null;
    config
      ..url = null
      ..user = null;
    await store.setSyncToken(null);
    onConfigChanged?.call();
  }
}
