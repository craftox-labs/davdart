import 'app_state.dart' show MyWorkTab;
import 'tab_state.dart';
import 'workspace_session.dart' show WorkspacePage;

/// One place on the phone: the page in the main area (an item or project tab,
/// or Home's place with a workspace page), the Inbox item open in place of the
/// list, and the folder scope a page shows. The Space is not part of it: a
/// Space switch starts a fresh stack.
class NavPlace {
  const NavPlace({this.tab, this.page, this.inboxUid, this.scope, this.myTab});

  /// A place that is just the tab [t].
  const NavPlace.tab(DocTab t) : this(tab: t);

  /// The open document or project tab; null on Home's place.
  final DocTab? tab;

  /// The workspace page shown on Home's place (null: Home itself).
  final WorkspacePage? page;

  /// The Inbox item shown in place of the Inbox list.
  final String? inboxUid;

  /// Home's tab on Home's place (null off Home).
  final MyWorkTab? myTab;

  /// The folder scope of a page (null: the whole Space).
  final String? scope;

  /// Home itself, unscoped: the place Back falls back to, never stacked.
  bool get isRoot =>
      tab == null &&
      (page == null ||
          page == WorkspacePage.overview ||
          page == WorkspacePage.myWork) &&
      inboxUid == null &&
      myTab != MyWorkTab.inbox &&
      scope == null;

  @override
  bool operator ==(Object other) =>
      other is NavPlace &&
      other.tab == tab &&
      other.page == page &&
      other.inboxUid == inboxUid &&
      other.scope == scope &&
      other.myTab == myTab;

  @override
  int get hashCode => Object.hash(tab, page, inboxUid, scope, myTab);

  @override
  String toString() => 'NavPlace($tab, $page, $inboxUid, $scope)';
}

/// The phone's Back stack: the places the user came through, in order (an
/// item from a list page, a list page from an item, an Inbox item from the
/// Inbox list). A plain stack of [NavPlace]s; the owner decides when to push
/// and clear.
class NavHistory {
  NavHistory({this.limit = 50});

  /// The deepest the stack gets; the oldest entry goes first.
  final int limit;
  final List<NavPlace> _stack = [];

  List<NavPlace> get entries => List.unmodifiable(_stack);
  bool get isEmpty => _stack.isEmpty;

  /// Remembers [from] as the page to return to. The same page twice in a row
  /// is kept once.
  void push(NavPlace from) {
    if (_stack.isNotEmpty && _stack.last == from) return;
    _stack.add(from);
    if (_stack.length > limit) _stack.removeAt(0);
  }

  /// Drops every entry that [alive] rejects (a deleted item).
  void prune(bool Function(NavPlace) alive) =>
      _stack.removeWhere((t) => !alive(t));

  /// The page to return to (the newest entry [alive] accepts), removed from
  /// the stack; null when none is left. Dead entries on the way are dropped.
  NavPlace? pop(bool Function(NavPlace) alive) {
    while (_stack.isNotEmpty) {
      final t = _stack.removeLast();
      if (alive(t)) return t;
    }
    return null;
  }

  /// Forgets every place on tab [t] (its tab was closed).
  void remove(DocTab t) => _stack.removeWhere((e) => e.tab == t);

  void clear() => _stack.clear();
}
