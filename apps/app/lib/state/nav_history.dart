import 'tab_state.dart';

/// The phone's Back stack: the pages the user came from when an item was
/// opened from another item (a sub-task from its parent, the parent through
/// its crumb, an item from a project overview). A plain stack of pages; the
/// owner decides when to push and clear.
class NavHistory {
  NavHistory({this.limit = 50});

  /// The deepest the stack gets; the oldest entry goes first.
  final int limit;
  final List<DocTab> _stack = [];

  List<DocTab> get entries => List.unmodifiable(_stack);
  bool get isEmpty => _stack.isEmpty;

  /// Remembers [from] as the page to return to. The same page twice in a row
  /// is kept once.
  void push(DocTab from) {
    if (_stack.isNotEmpty && _stack.last == from) return;
    _stack.add(from);
    if (_stack.length > limit) _stack.removeAt(0);
  }

  /// Drops every entry that [alive] rejects (a deleted item).
  void prune(bool Function(DocTab) alive) =>
      _stack.removeWhere((t) => !alive(t));

  /// The page to return to (the newest entry [alive] accepts), removed from
  /// the stack; null when none is left. Dead entries on the way are dropped.
  DocTab? pop(bool Function(DocTab) alive) {
    while (_stack.isNotEmpty) {
      final t = _stack.removeLast();
      if (alive(t)) return t;
    }
    return null;
  }

  /// Forgets [t] wherever it sits (its tab was closed).
  void remove(DocTab t) => _stack.removeWhere((e) => e == t);

  void clear() => _stack.clear();
}
