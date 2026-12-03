import 'dart:convert';

/// What a document tab shows.
enum TabKind { note, view, task, event, project }

/// One closable tab of the strip: a note, task, event or project page, or an
/// applied saved view. Identified by the item's uid (for a view, the uid of
/// the note that stores it, so renaming a view keeps its tab). The home tab is not a
/// [DocTab]: it is the strip's fixed first entry.
class DocTab {
  const DocTab(this.kind, this.id, [this.workspaceId]);
  const DocTab.note(String uid, [String? workspaceId])
    : this(TabKind.note, uid, workspaceId);
  const DocTab.view(String uid, [String? workspaceId])
    : this(TabKind.view, uid, workspaceId);
  const DocTab.task(String uid, [String? workspaceId])
    : this(TabKind.task, uid, workspaceId);
  const DocTab.event(String uid, [String? workspaceId])
    : this(TabKind.event, uid, workspaceId);
  const DocTab.project(String uid, [String? workspaceId])
    : this(TabKind.project, uid, workspaceId);

  final TabKind kind;
  final String id;

  /// The workspace (Space) whose session owns this tab's page; null for a tab
  /// saved before tabs carried one, which loads as the open workspace's.
  ///
  /// Not part of [==]: an item's uid belongs to one collection, so the same
  /// page is never two tabs and the strip's lookups need only kind and id.
  final String? workspaceId;

  /// The same page tagged with [workspaceId].
  DocTab withWorkspace(String? workspaceId) => DocTab(kind, id, workspaceId);

  /// The plain code: the kind and the id, as a tab was saved before tabs
  /// carried a workspace.
  String get code {
    final k = switch (kind) {
      TabKind.note => 'n',
      TabKind.view => 'v',
      TabKind.task => 't',
      TabKind.event => 'e',
      TabKind.project => 'p',
    };
    return '$k:$id';
  }

  /// The code with the workspace in front, when the tab names one: the
  /// workspace sits between two '#', then the plain code follows. A uid may
  /// hold either separator; they only mean something at the front of a code,
  /// where a uid never sits.
  String get taggedCode {
    final w = workspaceId;
    return w == null ? code : '#$w#$code';
  }

  /// The code as saved in the strip of workspace [ownWorkspace]: a tab of that
  /// workspace keeps the plain code, so a strip saved before tabs carried
  /// workspaces is saved back exactly as it was; a tab of another one keeps
  /// its tag.
  String codeSavedIn(String? ownWorkspace) =>
      workspaceId == ownWorkspace ? code : taggedCode;

  static DocTab? parse(String s) {
    var rest = s;
    String? workspaceId;
    if (rest.startsWith('#')) {
      final end = rest.indexOf('#', 1);
      if (end < 0) return null;
      workspaceId = rest.substring(1, end);
      rest = rest.substring(end + 1);
    }
    if (rest.length < 3 || rest[1] != ':') return null;
    final id = rest.substring(2);
    return switch (rest[0]) {
      'n' => DocTab.note(id, workspaceId),
      'v' => DocTab.view(id, workspaceId),
      't' => DocTab.task(id, workspaceId),
      'e' => DocTab.event(id, workspaceId),
      'p' => DocTab.project(id, workspaceId),
      _ => null,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is DocTab && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

/// The open tabs of one Space, in strip order, and their stored form.
class TabList {
  final List<DocTab> tabs = [];

  bool contains(DocTab t) => tabs.contains(t);

  /// Adds [t] at the end unless it is open. True if it was added.
  bool add(DocTab t) {
    if (tabs.contains(t)) return false;
    tabs.add(t);
    return true;
  }

  /// Removes [t]; returns the tab to show instead (the neighbour to its
  /// right, else to its left), or null when none is left or [t] was not open.
  DocTab? remove(DocTab t) {
    final i = tabs.indexOf(t);
    if (i < 0) return null;
    tabs.removeAt(i);
    if (tabs.isEmpty) return null;
    return tabs[i < tabs.length ? i : i - 1];
  }

  /// Moves [t] to index [to] (clamped; the index it ends at). True if the
  /// order changed. The strip keeps the tab it already holds, so a [t] that
  /// differs only in its workspace (a drag hands over a parsed code, which
  /// carries none) does not lose the tag of the tab it moves.
  bool move(DocTab t, int to) {
    final i = tabs.indexOf(t);
    if (i < 0) return false;
    final held = tabs.removeAt(i);
    final j = to.clamp(0, tabs.length);
    tabs.insert(j, held);
    return j != i;
  }

  /// Gives every tab saved before tabs carried a workspace [workspaceId], and
  /// leaves the ones that name their own. Nothing happens without a workspace
  /// (a fixed source with no catalog).
  void adoptWorkspace(String? workspaceId) {
    if (workspaceId == null) return;
    for (var i = 0; i < tabs.length; i++) {
      if (tabs[i].workspaceId == null) {
        tabs[i] = tabs[i].withWorkspace(workspaceId);
      }
    }
  }

  /// Keeps only the tabs [keep] accepts. True if any were dropped.
  bool retain(bool Function(DocTab) keep) {
    final before = tabs.length;
    tabs.removeWhere((t) => !keep(t));
    return tabs.length != before;
  }

  /// The stored form, for a strip saved under [ownWorkspace]'s key: its own
  /// tabs are written with the plain code (see [DocTab.codeSavedIn]).
  String encode({String? ownWorkspace}) =>
      jsonEncode([for (final t in tabs) t.codeSavedIn(ownWorkspace)]);

  /// Replaces the tabs with the stored list (unreadable text gives none).
  void decode(String? s) {
    tabs.clear();
    if (s == null) return;
    try {
      final list = jsonDecode(s);
      if (list is! List) return;
      for (final e in list) {
        final t = e is String ? DocTab.parse(e) : null;
        if (t != null) add(t);
      }
    } catch (_) {}
  }
}
