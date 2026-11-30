/// The ids picked for a bulk action, in the order they were picked. Plain
/// Dart: [AppState] owns one and notifies; it clears on a Space switch, a tab,
/// section or folder scope change and whenever an item goes away.
class BulkSelection {
  final Set<String> _ids = <String>{};

  /// Selection mode: on while anything is picked, off when the last pick goes.
  bool get active => _ids.isNotEmpty;
  int get count => _ids.length;
  List<String> get ids => List.unmodifiable(_ids);
  bool contains(String id) => _ids.contains(id);

  /// Picks [id], or drops it when already picked. True when now picked.
  bool toggle(String id) {
    if (_ids.remove(id)) return false;
    _ids.add(id);
    return true;
  }

  /// Picks every id of [ids]. True when the selection changed.
  bool addAll(Iterable<String> ids) {
    final before = _ids.length;
    _ids.addAll(ids);
    return _ids.length != before;
  }

  /// Drops every pick. True when there was one.
  bool clear() {
    if (_ids.isEmpty) return false;
    _ids.clear();
    return true;
  }

  /// Keeps only the ids [keep] accepts. True when any went.
  bool retain(bool Function(String id) keep) {
    final before = _ids.length;
    _ids.removeWhere((i) => !keep(i));
    return _ids.length != before;
  }
}
