/// How a [Source] is read and written.
enum SourceKind {
  /// A CalDAV collection on a server, read and written with the standard
  /// REPORT and PUT methods.
  caldav,

  /// A read-only ICS feed fetched by URL.
  icsFeed;

  /// Parses a kind name (`caldav`, `icsFeed`) back to a [SourceKind].
  static SourceKind parse(String s) => SourceKind.values.firstWhere(
        (k) => k.name == s.trim(),
        orElse: () => throw FormatException(
          'unknown source kind "$s" (expected caldav or icsFeed)',
        ),
      );
}

/// Which item components a [Source] holds: notes (VJOURNAL), tasks (VTODO)
/// and events (VEVENT). This is the set the server collection advertises; a
/// Space may decide to treat it more generously (for example a VJOURNAL
/// collection is a project Space and so holds tasks and events too).
class ComponentSet {
  const ComponentSet({
    this.notes = true,
    this.tasks = true,
    this.events = true,
  });

  /// False when the source holds no VJOURNAL (notes).
  final bool notes;

  /// False when the source holds no VTODO (tasks).
  final bool tasks;

  /// False when the source holds no VEVENT (events).
  final bool events;

  /// A source that holds every component.
  static const all = ComponentSet();

  /// True when the source holds every component.
  bool get hasAll => notes && tasks && events;

  @override
  bool operator ==(Object other) =>
      other is ComponentSet &&
      other.notes == notes &&
      other.tasks == tasks &&
      other.events == events;

  @override
  int get hashCode => Object.hash(notes, tasks, events);

  @override
  String toString() =>
      'ComponentSet(notes: $notes, tasks: $tasks, events: $events)';
}

/// Where items come from: one account's one collection, which components it
/// holds, and how it is read. Shared by the app, the CLI and the MCP server;
/// a workspace is its sources. A local-only source has no account and no
/// collection.
class Source {
  const Source({
    this.kind = SourceKind.caldav,
    this.account,
    this.collection,
    this.calendar,
    this.components = const ComponentSet(),
  });

  /// How the source is read and written.
  final SourceKind kind;

  /// The server account (principal id) the source belongs to, or null for a
  /// local source or one that has not been given an account yet.
  final String? account;

  /// The collection path under the account's home, or null for a local
  /// source. For a paired Space this is the journal (notes) collection.
  final String? collection;

  /// The paired calendar collection's path, when notes and tasks/events live
  /// in two collections of the same account.
  final String? calendar;

  /// Which components the collection holds.
  final ComponentSet components;

  /// True when the source names a server collection.
  bool get onServer => collection != null;

  /// A copy of this source bound to [account] (the server user, or null for
  /// a local source); the collection, component set and kind are unchanged.
  Source withAccount(String? account) => Source(
        kind: kind,
        account: account,
        collection: collection,
        calendar: calendar,
        components: components,
      );

  /// A copy bound to [path] as its paired calendar collection.
  Source withCalendar(String? path) => Source(
        kind: kind,
        account: account,
        collection: collection,
        calendar: path,
        components: components,
      );

  @override
  bool operator ==(Object other) =>
      other is Source &&
      other.kind == kind &&
      other.account == account &&
      other.collection == collection &&
      other.calendar == calendar &&
      other.components == components;

  @override
  int get hashCode =>
      Object.hash(kind, account, collection, calendar, components);

  @override
  String toString() =>
      'Source(kind: ${kind.name}, account: $account, collection: $collection, '
      'calendar: $calendar, components: $components)';
}
