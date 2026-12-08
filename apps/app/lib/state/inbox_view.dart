import 'package:davdart/davdart.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Which items the Inbox page lists: the open ones (default), only the done
/// (closed) ones, or both with the open first. Closed items are kept
/// [inboxKeepDays] days (30) and then purged, so Done is a recent history.
enum InboxStatus { open, done, all }

/// The Inbox page's tabs: every open item, or the ones of one kind.
enum InboxTab { all, mentions, assignments, requests, captured }

/// The tab [item] belongs to (a reminder is an assignment to yourself).
InboxTab inboxTabOf(InboxItem item) => switch (item.reason) {
  InboxReason.mention => InboxTab.mentions,
  InboxReason.assigned => InboxTab.assignments,
  InboxReason.notify => InboxTab.requests,
  InboxReason.captured => InboxTab.captured,
};

/// Whether [item] shows under [tab].
bool inboxMatches(InboxItem item, InboxTab tab) =>
    tab == InboxTab.all || inboxTabOf(item) == tab;

/// How the Inbox page was left: the tab, the Filter menu's choices, the search
/// text, the selected item and the list's scroll. Held by the app (not the
/// page) so leaving the Inbox and coming back finds it as it was; kept for the
/// life of the app session, never written to disk, and cleared on sign-out
/// and disconnect.
class InboxView {
  InboxTab tab = InboxTab.all;
  InboxStatus status = InboxStatus.open;
  final spaces = <String>{};
  final senders = <String>{};
  String search = '';
  String? selected;

  /// The list's scroll offset (the split's left column or the narrow page).
  double scroll = 0;

  void reset() {
    tab = InboxTab.all;
    status = InboxStatus.open;
    spaces.clear();
    senders.clear();
    search = '';
    selected = null;
    scroll = 0;
  }

  @visibleForTesting
  bool get isDefault =>
      tab == InboxTab.all &&
      status == InboxStatus.open &&
      spaces.isEmpty &&
      senders.isEmpty &&
      search.isEmpty &&
      selected == null;
}
