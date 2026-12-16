import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';

/// The one list of sections: the rail (wide [IconRail] and the phone strip)
/// is built from it, so a section is added, renamed or reordered in one
/// place. The palette's `go.*` entries are listed by hand in `app_actions`.
///
/// Keys stay tied to the [Section] names (`rail-notes`, `drop-…`), so a
/// renamed label ('Calendar' for [Section.events]) keeps its keys.

/// The part of the rail an entry belongs to; the rail spaces the groups
/// apart (nothing else marks them).
enum SectionGroup {
  /// The user-space section: Home, Inbox, Notes, Tasks and Calendar, at the
  /// top.
  personal,

  /// One avatar per other workspace, below the user-space section.
  projects,

  /// Global tools, under the avatars.
  global,
}

/// One rail entry: a personal page (Home, Inbox, Notes, Tasks, Calendar), or a
/// panel section (Search, Account, Settings, Projects).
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

  /// The panel section it shows; null for Home. A personal entry's [section]
  /// names its page ([AppState.personalPageOf]); the panel itself is the
  /// workspace's navigation, never a personal section's.
  final Section? section;

  /// Whether the rail entry names a workspace rather than a fixed section:
  /// its glyph is the workspace's initial and its label is its name. [icon]
  /// stays as the fallback when no workspace is open.
  final bool workspaceAvatar;

  /// The Space a workspace entry opens; null for the fixed registry entries.
  final String? workspaceId;
}

/// The one switch for the personal Notes, Tasks and Calendar entries. False
/// (the workspace-first direction) hides them everywhere they surface: the
/// rail and phone strip, the palette's `go.*` actions and their chords, and
/// any route to a personal page, which falls back to Home. The pages and
/// their code stay; true restores the old behaviour (a plain variable so
/// tests of the kept code can flip it). Workspace and project
/// pages are never affected.
bool personalSections = false;

/// The switch for the workspace-level Notes page (workspace-first F:
/// everything lives in a project, the workspace keeps Overview, Tasks,
/// Calendar and Projects). False hides its panel entry, `go.*` action and
/// chord, the Overview link to it, the phone menu row and the move dialogs'
/// "Top level" target; a route to it lands on the Overview. The page and its
/// code stay; true restores it. A plain variable so tests of the kept code can
/// flip it. The workspace Tasks page is not behind this switch: it is shown
/// (see [workspaceTasksPage]).
bool workspaceListPages = false;

/// The switch for the workspace Tasks page (the Tasks view at workspace
/// scope, between Overview and Calendar). True: shown. A plain variable so a
/// test can hide it.
bool workspaceTasksPage = true;

/// The switch for a project's Calendar tab (its views are Overview, Board and
/// Notes while false). The tab and its code stay; true restores it. A stored
/// Calendar tab opens on the Overview while false.
bool projectCalendarTab = false;

/// The user-facing label of the Home place (its id stays `home`).
const homeLabel = 'My work';

/// Whether personal section [s] is switched off by [personalSections].
bool personalSectionHidden(Section? s) =>
    !personalSections &&
    (s == Section.notes || s == Section.tasks || s == Section.events);

const spacesIcon = FLucideIcons.layoutGrid;

/// The one glyph of a workspace Overview (the panel's Overview entry, the
/// workspace Home tab, a project's Overview view): a dashboard. The house
/// belongs to personal Home only.
const workspaceOverviewIcon = FLucideIcons.layoutDashboard;
const workspacesLabel = 'Workspaces';

/// Every entry, in rail order: the user-space section, the workspace avatars, then
/// the global tools.
const List<SectionDef> sectionDefs = [
  SectionDef(
    id: 'home',
    label: homeLabel,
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
  // The Calendar section opens the shared Calendar page; the grids of users
  // who never press it still live on Home and in projects.
  SectionDef(
    id: 'events',
    label: 'Calendar',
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

/// The project views, in the order a project expands to: Overview, Board
/// (cards), Tasks (action items), Notes, then Calendar while it is shown.
List<({String id, String label, IconData icon, Section section})>
get projectViews => [
  (
    id: 'overview',
    label: 'Overview',
    icon: workspaceOverviewIcon,
    section: Section.overview,
  ),
  (
    id: 'board',
    label: 'Board',
    icon: FLucideIcons.kanban,
    section: Section.tasks,
  ),
  (
    id: 'tasks',
    label: 'Tasks',
    icon: FLucideIcons.listChecks,
    section: Section.tasks,
  ),
  (
    id: 'notes',
    label: 'Notes',
    icon: FLucideIcons.fileText,
    section: Section.notes,
  ),
  if (projectCalendarTab)
    (
      id: 'events',
      label: 'Calendar',
      icon: FLucideIcons.calendar,
      section: Section.events,
    ),
];

/// Whether the rail shows [d] in this Space.
bool showsInRail(SectionDef d, AppState? state) {
  // The user-space group belongs to the user's own Space, which always holds all
  // five kinds. Which other Space is mounted cannot remove an entry from it.
  if (isUserSection(d)) return !personalSectionHidden(d.section);
  if (state == null) return d.id != 'account';
  return switch (d.id) {
    'account' => state.canSignIn,
    'notes' => state.supportsNotes,
    'inbox' => state.supportsNotes,
    'tasks' => state.supportsTasks,
    'events' => state.supportsEvents,
    // The panel is the workspace navigation and lives behind the Projects
    // entry, so the entry stays in every Space (its projects list is empty
    // until one is made, and a read-only Space can still open its pages).
    'projects' => state.supportsSection(Section.projects),
    _ => true,
  };
}

Map<String, SectionDef> _visibleDefs(AppState? state) => {
  for (final d in sectionDefs)
    if (showsInRail(d, state)) d.id: d,
};

/// The rail's user-space entries: their section lives in the user's own Space,
/// whichever workspace is mounted.
const userSectionIds = {'home', 'inbox', 'notes', 'tasks', 'events'};

bool isUserSection(SectionDef d) => userSectionIds.contains(d.id);

/// The wide rail above the tools: the user-space section, then one avatar per other
/// workspace. A fixed notes source with no catalog keeps the Projects entry.
List<SectionDef> railEntries(AppState? state) {
  final visible = _visibleDefs(state);
  final top = <SectionDef>[
    for (final d in sectionDefs)
      if (isUserSection(d) && visible[d.id] != null) d,
  ];
  if (state == null) {
    final projects = visible['projects'];
    if (projects != null) top.add(projects);
  } else {
    top.addAll(workspaceRailEntries(state));
  }
  return top;
}

/// The phone strip's entries: the wide rail's, the same list in every
/// context. The user Space has no Projects entry (no personal Projects screen).
List<SectionDef> phoneRailEntries(AppState? state) => railEntries(state);

/// The rail below the gap: Search, Account and Settings.
List<SectionDef> railBottomEntries(AppState? state) => [
  for (final d in sectionDefs)
    if (d.group == SectionGroup.global && showsInRail(d, state)) d,
];

/// The wide rail's workspace avatars, one `ws-<id>` entry per workspace in
/// catalog order, the user space included (it is an ordinary workspace; My
/// work and Inbox are the global Me entries above). The rail is the same in
/// every context.
/// Hidden Spaces are left out unless they are open. A fixed source with no
/// catalog keeps only the Projects entry.
List<SectionDef> workspaceRailEntries(AppState state) {
  final active = sectionDefs.firstWhere((d) => d.id == 'projects');
  final c = state.catalog;
  if (c == null || c.userSpaceId == null) return [active];
  final out = <SectionDef>[];
  for (final sp in state.spaces) {
    if (sp.hidden && sp.id != state.currentSpaceId) continue;
    // Every avatar has the same key whichever workspace is open, so the
    // rail is identical in every context; only its highlight moves.
    out.add(
      SectionDef(
        id: 'ws-${sp.id}',
        label: sp.name,
        icon: active.icon,
        group: active.group,
        section: active.section,
        workspaceAvatar: true,
        workspaceId: sp.id,
      ),
    );
  }
  return out;
}
