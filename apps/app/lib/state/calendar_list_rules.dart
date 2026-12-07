import 'package:davdart/davdart.dart';

import 'tag_rules.dart';
import 'text_search.dart';

/// The kinds of item a Calendar draws: an event, or a task that has a date.
enum CalendarKind {
  events('Events'),
  tasks('Dated tasks');

  const CalendarKind(this.label);
  final String label;
}

/// The Calendar's filter, the same shape as the Notes and Tasks pages': an
/// empty set filters nothing, [projects] holds a project uid (or [noProject]
/// for the items in none), [tags] holds tag names and keeps an item carrying
/// any of them, and the search is the shared [matchesSearch] over the item's
/// own text, an event's location included. A project's Calendar drops the
/// project half itself (it shows one project already, see CalendarView).
class CalendarFilter {
  const CalendarFilter({
    this.query = '',
    this.kinds = const {},
    this.projects = const {},
    this.tags = const {},
  });
  static const noProject = '';

  final String query;
  final Set<CalendarKind> kinds;
  final Set<String> projects;
  final Set<String> tags;

  /// How many menu filters are on (the search is not one).
  int get active =>
      (kinds.isEmpty ? 0 : 1) +
      (projects.isEmpty ? 0 : 1) +
      (tags.isEmpty ? 0 : 1);

  /// Whether the search or a menu filter narrows the view, so an empty picked
  /// day is a "no matches" rather than a day with nothing on it.
  bool get narrowing => query.trim().isNotEmpty || active > 0;

  CalendarFilter copyWith({
    String? query,
    Set<CalendarKind>? kinds,
    Set<String>? projects,
    Set<String>? tags,
  }) => CalendarFilter(
    query: query ?? this.query,
    kinds: kinds ?? this.kinds,
    projects: projects ?? this.projects,
    tags: tags ?? this.tags,
  );

  bool _keepsKind(CalendarKind kind) => kinds.isEmpty || kinds.contains(kind);

  bool _keepsProject(String? projectUid) =>
      projects.isEmpty || projects.contains(projectUid ?? noProject);

  /// Whether [categories] carry a selected tag (any of them does).
  bool _keepsTags(Iterable<String> categories) =>
      keepsTags(tags, plainTags(categories));

  /// Whether [e], filed under [projectUid], survives the filter.
  bool matchesEvent(Event e, {String? projectUid}) {
    if (!_keepsKind(CalendarKind.events)) return false;
    if (!_keepsProject(projectUid)) return false;
    if (!_keepsTags(e.categories)) return false;
    return matchesSearch(
      query,
      title: e.summary,
      description: e.description,
      location: e.location,
    );
  }

  /// Whether [t], filed under [projectUid], survives the filter.
  bool matchesTask(Task t, {String? projectUid}) {
    if (!_keepsKind(CalendarKind.tasks)) return false;
    if (!_keepsProject(projectUid)) return false;
    if (!_keepsTags(t.categories)) return false;
    return matchesSearch(query, title: t.summary, description: t.description);
  }
}
