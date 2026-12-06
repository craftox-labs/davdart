/// The one view-search matcher: whether [query] appears in any of the item's
/// own texts, case-insensitively; an empty query keeps everything. The
/// Notes, Tasks, Board and Calendar view searches and the cross-Space search
/// all ask this, so a query means the same thing in every view, and an
/// event's location counts as its text wherever an event is searched.
bool matchesSearch(
  String query, {
  required String title,
  String description = '',
  String location = '',
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return title.toLowerCase().contains(q) ||
      description.toLowerCase().contains(q) ||
      location.toLowerCase().contains(q);
}
