import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';

/// The one list of sections: the rail (wide [IconRail] and the phone strip)
/// is built from it, so a section is added, renamed or reordered in one
/// place. The palette's `go.*` entries are listed by hand in `app_actions`.
///
/// Keys stay tied to the [Section] names (`rail-notes`, `drop-…`), so a
/// renamed label ('Events' for [Section.events]) keeps its keys.

/// The part of the rail an entry belongs to; the rail spaces the groups
/// apart (nothing else marks them).
enum SectionGroup {
  /// The personal layer: the overview and the Space's own lists.
  personal,

  /// Projects: a picker for the Space's projects and their views.
  projects,

  /// Space-wide tools, under the lists.
  global,
}

/// One rail entry: a side panel section, or an action (Home, whose content is
/// the main area, so it has no panel of its own).
class SectionDef {
  const SectionDef({
    required this.id,
    required this.label,
    required this.icon,
    required this.group,
    this.section,
    this.workspaceAvatar = false,
    this.workspaceId,
  });

  /// The rail key suffix (`rail-<id>`), the palette id suffix (`go.<id>`) and
  /// the rail's keyboard list id. A section entry uses the [Section] name.
  final String id;

  /// The user-facing name (tooltip, panel heading, palette).
  final String label;
  final IconData icon;
  final SectionGroup group;

  /// The panel section it shows; null for Home.
  final Section? section;

  /// Whether the rail entry names a workspace rather than a fixed section:
  /// its glyph is the workspace's initial and its label is its name. [icon]
  /// stays as the fallback when no workspace is open.
  final bool workspaceAvatar;

  /// The Space a workspace entry switches to; null for the fixed registry
  /// entries, including the active Space's Projects entry.
  final String? workspaceId;
}

const spacesIcon = FLucideIcons.layoutGrid;
const workspacesLabel = 'Workspaces';

/// Every entry, in rail order: the personal group, Projects, then the global
/// tools.
const List<SectionDef> sectionDefs = [
  SectionDef(
    id: 'home',
    label: 'Home',
    icon: FLucideIcons.house,
    group: SectionGroup.personal,
  ),
  SectionDef(
    id: 'inbox',
    label: 'Inbox',
    icon: FLucideIcons.inbox,
    group: SectionGroup.personal,
    section: Section.inbox,
  ),
  SectionDef(
    id: 'notes',
    label: 'Notes',
    icon: FLucideIcons.fileText,
    group: SectionGroup.personal,
    section: Section.notes,
  ),
  SectionDef(
    id: 'tasks',
    label: 'Tasks',
    icon: FLucideIcons.listChecks,
    group: SectionGroup.personal,
    section: Section.tasks,
  ),
  // The Events section lists the agenda; the calendar grids live on Home and in projects.
  SectionDef(
    id: 'events',
    label: 'Events',
    icon: FLucideIcons.calendar,
    group: SectionGroup.personal,
    section: Section.events,
  ),
  SectionDef(
    id: 'projects',
    label: 'Projects',
    icon: FLucideIcons.folderKanban,
    group: SectionGroup.projects,
    section: Section.projects,
    workspaceAvatar: true,
  ),
  SectionDef(
    id: 'search',
    label: 'Search',
    icon: FLucideIcons.search,
    group: SectionGroup.global,
    section: Section.search,
  ),
  SectionDef(
    id: 'views',
    label: 'Views',
    icon: FLucideIcons.bookmark,
    group: SectionGroup.global,
    section: Section.views,
  ),
  SectionDef(
    id: 'spaces',
    label: workspacesLabel,
    icon: spacesIcon,
    group: SectionGroup.global,
    section: Section.spaces,
  ),
  SectionDef(
    id: 'account',
    label: 'Account',
    icon: FLucideIcons.circleUser,
    group: SectionGroup.global,
    section: Section.account,
  ),
  SectionDef(
    id: 'settings',
    label: 'Settings',
    icon: FLucideIcons.settings,
    group: SectionGroup.global,
    section: Section.settings,
  ),
];

/// The project views, in the order a project expands to: Overview, Board,
/// Notes, Calendar. Board has no panel of its own yet and opens the scoped
/// Tasks list.
const List<({String id, String label, IconData icon, Section section})>
projectViews = [
  (
    id: 'overview',
    label: 'Overview',
    icon: FLucideIcons.layoutDashboard,
    section: Section.overview,
  ),
  (
    id: 'board',
    label: 'Board',
    icon: FLucideIcons.kanban,
    section: Section.tasks,
  ),
  (
    id: 'events',
    label: 'Events',
    icon: FLucideIcons.calendar,
    section: Section.events,
  ),
  (
    id: 'notes',
    label: 'Notes',
    icon: FLucideIcons.fileText,
    section: Section.notes,
  ),
];

/// Whether the rail shows [d] in this Space.
bool showsInRail(SectionDef d, AppState? state) {
  if (state == null) return d.id != 'account';
  return switch (d.id) {
    'account' => state.canSignIn,
    'notes' => state.supportsNotes,
    'inbox' => state.supportsNotes,
    'tasks' => state.supportsTasks,
    'events' => state.supportsEvents,
    // Projects are an optional layer: a read-only Space with none leaves the
    // item out. An editable one keeps it, so the first project can be made
    // from the panel's empty state.
    'projects' =>
      state.supportsSection(Section.projects) &&
          (state.hasProjects || state.editable),
    _ => true,
  };
}

/// The rail above the gap: the personal group, then Projects.
List<SectionDef> railEntries(AppState? state) => [
  for (final d in sectionDefs)
    if (d.group != SectionGroup.global && showsInRail(d, state)) d,
];

/// The rail below the gap: Search, Views, Spaces, Account and Settings.
List<SectionDef> railBottomEntries(AppState? state) => [
  for (final d in sectionDefs)
    if (d.group == SectionGroup.global && showsInRail(d, state)) d,
];

/// The wide rail's workspace entries: the active Space keeps the fixed
/// Projects entry, every other Space gets its own keyed entry, in catalog
/// order; hidden Spaces are left out. A fixed source with no catalog keeps
/// only the Projects entry.
List<SectionDef> workspaceRailEntries(AppState state) {
  final active = sectionDefs.firstWhere((d) => d.id == 'projects');
  final spaces = state.spaces;
  if (spaces.isEmpty || state.currentSpaceId == null) return [active];
  return [
    for (final sp in spaces)
      if (sp.id == state.currentSpaceId)
        active
      else if (!sp.hidden)
        SectionDef(
          id: 'ws-${sp.id}',
          label: sp.name,
          icon: active.icon,
          group: active.group,
          section: active.section,
          workspaceAvatar: true,
          workspaceId: sp.id,
        ),
  ];
}
