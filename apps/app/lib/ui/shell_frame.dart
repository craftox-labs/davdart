import 'dot_badge.dart';

import 'dart:async' show unawaited;
import 'dart:math' as math;
import 'dart:typed_data' show Float64List;

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/entity_look.dart';
import '../state/key_nav.dart';
import '../state/note_drag.dart';
import '../state/workspace_session.dart' show WorkspacePage;
import 'app_actions.dart';
import 'count_badge.dart';
import 'command_palette.dart';
import 'key_nav_ui.dart';
import '../theme/tokens.dart';
import 'hairline.dart';
import 'logo.dart';
import 'new_space_dialog.dart' show showNewSpaceDialog;
import 'section_registry.dart';
import 'sidebar.dart';
import 'surface.dart';
import 'workspace_menu.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

/// The window-filling frame in the frame colour. On a wide screen it
/// holds the [IconRail], a header row in the frame tone (the document tabs)
/// and below it the content in one rounded, bordered panel, with the frame
/// margin on all four sides; otherwise the content fills the frame. The
/// active header tab is panel-coloured and sits flush on the panel's top
/// edge, covering the border there. With [LayoutSide.end] the rail sits on
/// the right edge and the panel to its left.
///
/// [header] builds the header row for a panel of the given outer width; it
/// has [Tokens.headerRowHeight] below the top and is drawn above the panel.
class ShellFrame extends StatelessWidget {
  const ShellFrame({
    super.key,
    required this.state,
    required this.showRail,
    required this.child,
    this.header,
  });
  final AppState state;
  final bool showRail;
  final Widget child;
  final Widget Function(BuildContext context, double panelWidth)? header;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final mirror = state.layoutSide == LayoutSide.end;
    final top = header == null ? t.sizes.frameInset : t.headerRowHeight;
    if (!showRail) {
      return ColoredBox(color: t.frame, child: child);
    }
    // Rail only (side panel collapsed): the panel's corner at the rail is
    // square, flush with the divider, rather than rounded.
    final square = state.sidebarCollapsed;
    final r = Radius.circular(t.radii.panel);
    final ri = Radius.circular(t.radii.panel - t.borders.hairline);
    final none = Radius.zero;
    BorderRadius corners(Radius r) => BorderRadius.only(
      topLeft: square && !mirror ? none : r,
      topRight: square && mirror ? none : r,
      bottomLeft: r,
      bottomRight: r,
    );
    return ColoredBox(
      color: t.frame,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            left: mirror ? 0 : t.sizes.rail,
            right: mirror ? t.sizes.rail : 0,
            top: top,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                mirror ? t.sizes.frameInset : 0,
                0,
                mirror ? 0 : t.sizes.frameInset,
                t.sizes.frameInset,
              ),
              // A Container insets its child by the border width, so the
              // hairline shows all round.
              child: Container(
                key: const Key('shell-panel'),
                decoration: BoxDecoration(
                  color: t.panel,
                  border: Border.all(
                    color: t.panelBorder,
                    width: t.borders.hairline,
                  ),
                  borderRadius: corners(r),
                ),
                child: ClipRRect(borderRadius: corners(ri), child: child),
              ),
            ),
          ),
          if (header != null)
            Positioned(
              left: mirror ? 0 : t.sizes.rail,
              right: mirror ? t.sizes.rail : 0,
              top: 0,
              // One hairline lower than the panel's top, so the active tab
              // reaches over the border.
              height: top + t.borders.hairline,
              child: Padding(
                // Spans exactly the panel's inner width (inside its border).
                padding: EdgeInsets.fromLTRB(
                  (mirror ? t.sizes.frameInset : 0) + t.borders.hairline,
                  t.sizes.frameInset,
                  (mirror ? 0 : t.sizes.frameInset) + t.borders.hairline,
                  0,
                ),
                child: LayoutBuilder(
                  builder: (context, c) => header!(context, c.maxWidth),
                ),
              ),
            ),
          // The rail sits above the panel so the active tab can paint over
          // the panel's border on the rail side.
          Positioned(
            left: mirror ? null : 0,
            right: mirror ? 0 : null,
            top: 0,
            bottom: 0,
            width: t.sizes.rail,
            child: AreaMark(
              nav: state.nav,
              area: NavArea.rail,
              bar: false,
              child: IconRail(state: state),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints the active rail item as a tab that opens into the panel. It is laid
/// out as the item's box and paints beyond it: across the rail margin
/// ([margin], the gap between the item and the panel edge) and over the
/// panel's left border, plus a concave corner above and below where it meets
/// the panel. [fill] is the panel-coloured tab, [border] the panel's border
/// colour (continued along the concave arcs).
class RailTabPainter extends CustomPainter {
  const RailTabPainter({
    required this.fill,
    required this.border,
    required this.borderWidth,
    required this.radius,
    required this.margin,
    this.flip = false,
    this.vertical = false,
    this.squareStart = false,
    this.squareEnd = false,
  });
  final Color fill, border;
  final double borderWidth, radius, margin;

  /// A header tab: the tab sits above the panel and opens downwards into its
  /// top edge (the painting is the rail tab turned a quarter, so [margin] and
  /// [flip] are in that turned frame: the tab box ends at the panel's outer
  /// top edge, so [margin] is normally 0).
  final bool vertical;

  /// A header tab that starts (or ends) at a divider rather than in free
  /// space: that side has no concave corner at its base, so the tab's edge
  /// runs straight into the divider (its top corner stays rounded like any
  /// tab's). Only with [vertical].
  final bool squareStart, squareEnd;

  /// Mirrors the tab to open leftwards (the rail is on the right).
  final bool flip;

  /// How far the tab reaches past the item box: the margin plus the panel's
  /// border, so its right edge ends flush with the panel's inner edge.
  double get reach => margin + borderWidth;

  /// The tab body in the item's coordinates.
  Rect body(Size size) =>
      Rect.fromLTWH(flip ? -reach : 0, 0, size.width + reach, size.height);

  @override
  void paint(Canvas canvas, Size size) {
    if (vertical) {
      // Swap the axes: the item's width runs along the panel edge.
      canvas.transform(
        Float64List.fromList([0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
      );
      size = Size(size.height, size.width);
    }
    if (flip) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final edge = size.width + margin; // x of the panel's outer left edge
    final r = radius;
    final fillPaint = Paint()..color = fill;
    // A tab at a divider reaches one border width further out on that side,
    // so its edge stroke lands in the divider's own pixel column.
    final y0 = vertical && squareStart ? -borderWidth : 0.0;
    final y1 = size.height + (vertical && squareEnd ? borderWidth : 0.0);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTRB(0, y0, size.width + reach, y1),
        topLeft: Radius.circular(r),
        bottomLeft: Radius.circular(r),
      ),
      fillPaint,
    );
    final arc = Paint()
      ..color = border
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderWidth;
    {
      // The tab's outline in the panel's border colour: top and both sides
      // (inset by half the width so the stroke stays inside the box), left
      // open at the base where the tab joins the panel.
      final o = borderWidth / 2;
      final inner = Radius.circular(r - o);
      final to = edge + borderWidth; // past the panel's outer top edge
      canvas.drawPath(
        Path()
          ..moveTo(squareStart ? to : edge - r, y0 + o)
          ..lineTo(r, y0 + o)
          ..arcToPoint(Offset(o, y0 + r), radius: inner, clockwise: false)
          ..lineTo(o, y1 - r)
          ..arcToPoint(Offset(r, y1 - o), radius: inner, clockwise: false)
          ..lineTo(squareEnd ? to : edge - r, y1 - o),
        arc,
      );
    }
    for (final above in [true, false]) {
      if (above ? squareStart : squareEnd) continue;
      final cy = above ? -r : size.height + r;
      final y0 = above ? 0.0 : size.height;
      final center = Offset(edge - r, cy);
      final start = above ? math.pi / 2 : -math.pi / 2;
      final sweep = above ? -math.pi / 2 : math.pi / 2;
      final path = Path()
        ..moveTo(edge - r, y0)
        ..arcTo(Rect.fromCircle(center: center, radius: r), start, sweep, false)
        ..lineTo(edge + borderWidth, cy)
        ..lineTo(edge + borderWidth, y0)
        ..close();
      canvas.drawPath(path, fillPaint);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r),
        start,
        sweep,
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(RailTabPainter old) =>
      fill != old.fill ||
      border != old.border ||
      borderWidth != old.borderWidth ||
      radius != old.radius ||
      margin != old.margin ||
      flip != old.flip ||
      vertical != old.vertical ||
      squareStart != old.squareStart ||
      squareEnd != old.squareEnd;
}

/// One rail or selector button: an icon in a rounded square that takes the
/// active tone while [active]. Active, the highlight is always a
/// [RailTabPainter] tab: it sweeps out across [tabMargin] and joins whatever
/// the item opens, the side panel while one is docked or else the content
/// panel's edge (both at the rail's outer edge), so every section marks itself
/// the same way. [tipRight] opens the tooltip to the right of the icon,
/// centred on it.
class RailButton extends StatelessWidget {
  const RailButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onPress,
    this.tabMargin = 0,
    this.size,
    this.tipRight = false,
    this.mirror = false,
    this.badge = 0,
    this.dot = false,
    this.avatarName,
    this.avatarLook,
  });

  /// A workspace name to show as an initial instead of [icon].
  final String? avatarName;

  /// That workspace's colour and icon.
  final EntityLook? avatarLook;

  /// A still dot on the button's corner (something unseen in that section);
  /// a count [badge] takes its place when both are set.
  final bool dot;

  /// A count shown as a small accent pill on the button's corner; 0 hides it.
  final int badge;
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onPress;

  /// The gap between the item's edge and the panel's edge, which the tab
  /// sweeps across.
  final double tabMargin;

  /// The button's side; [SizeTokens.railItem] by default.
  final double? size;
  final bool tipRight;

  /// The rail is on the right edge: the tab opens leftwards and the tooltip
  /// opens to the left of the icon.
  final bool mirror;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final side = size ?? t.sizes.railItem;
    return FTooltip(
      tipAnchor: tipRight
          ? (mirror ? Alignment.centerRight : Alignment.centerLeft)
          : Alignment.bottomCenter,
      childAnchor: tipRight
          ? (mirror ? Alignment.centerLeft : Alignment.centerRight)
          : Alignment.topCenter,
      tipBuilder: (_, _) => Text(label),
      child: FTappable(
        semanticsLabel: label,
        selected: active,
        onPress: onPress,
        builder: (context, states, _) {
          final hovered = states.contains(FTappableVariant.hovered);
          final name = avatarName?.trim();
          final Widget glyph = name != null && name.isNotEmpty
              ? WorkspaceAvatar(
                  name: name,
                  look: avatarLook ?? EntityLook(name),
                )
              : Icon(
                  icon,
                  size: t.icons.rail,
                  color: active ? t.onActiveItem : t.rail,
                );
          Widget flag(Widget body) => badge <= 0 && !dot
              ? body
              : Stack(
                  clipBehavior: Clip.none,
                  children: [
                    body,
                    Positioned(
                      top: t.space.xxs,
                      right: t.space.xxs,
                      child: IgnorePointer(
                        child: badge > 0
                            ? CountBadge(
                                badge,
                                key: const Key('rail-badge'),
                                tone: BadgeTone.accent,
                              )
                            : const DotBadge(key: Key('rail-dot')),
                      ),
                    ),
                  ],
                );
          if (active) {
            return flag(
              SizedBox(
                width: side,
                height: side,
                child: CustomPaint(
                  key: const Key('rail-tab'),
                  painter: RailTabPainter(
                    fill: t.panel,
                    border: t.panelBorder,
                    borderWidth: t.borders.hairline,
                    radius: t.radii.tab,
                    margin: tabMargin,
                    flip: mirror,
                  ),
                  child: Center(child: glyph),
                ),
              ),
            );
          }
          return flag(
            SizedBox(
              width: side,
              height: side,
              child: Surface(
                hovered: hovered,
                radius: t.radii.control,
                child: Center(child: glyph),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A rail or selector button for an entry of the [sectionDefs] registry.
/// [active] marks it as the current place; its highlight is always the
/// shared [RailButton] tab, joined across [tabMargin].
class SectionButton extends StatelessWidget {
  const SectionButton({
    super.key,
    required this.def,
    required this.active,
    required this.onPress,
    this.tabMargin = 0,
    this.size,
    this.tipRight = false,
    this.mirror = false,
    this.badge = 0,
    this.dot = false,
    this.label,
    this.avatarName,
    this.avatarLook,
  });
  final SectionDef def;
  final int badge;
  final bool dot;

  /// Overrides [SectionDef.label], for the rail entry that names the active
  /// workspace.
  final String? label;

  /// Workspace name to show as an initial; null uses the section's icon.
  final String? avatarName;

  /// Its colour and icon (with [avatarName]).
  final EntityLook? avatarLook;
  final bool active;
  final VoidCallback onPress;

  /// The gap between the item's edge and the panel's edge, which the highlight
  /// tab sweeps across.
  final double tabMargin;

  /// The tap target's side; [SizeTokens.railItem] by default.
  final double? size;
  final bool tipRight;
  final bool mirror;

  @override
  Widget build(BuildContext context) {
    return RailButton(
      icon: def.icon,
      label: label ?? def.label,
      avatarName: avatarName,
      avatarLook: avatarLook,
      active: active,
      onPress: onPress,
      tabMargin: tabMargin,
      size: size,
      tipRight: tipRight,
      mirror: mirror,
      badge: badge,
      dot: dot,
    );
  }
}

/// The id of the rail's '+' entry in the keyboard list.
const newWorkspaceId = 'new-workspace';

/// A slim vertical rail, built from the [sectionDefs] registry: the logo,
/// the user-space section (Home, Inbox, Notes, Tasks, Events), one avatar per other
/// Space, a gap, then the global tools (Search, Account,
/// Settings). Entries whose section the Space cannot hold are left out.
///
/// [strip] is the phone's version, inside the side menu: no logo, the
/// touch-target size (44dp) and a press that only sets the section.
class IconRail extends StatelessWidget {
  const IconRail({
    super.key,
    required this.state,
    this.strip = false,
    this.onPage,
  });
  final AppState state;

  /// Phone: the strip in the side menu. No logo; [SizeTokens.touchTarget] tap
  /// targets; the active section is always on a tab (the phone never folds
  /// the panel); a press shows the section's page in the main area and closes
  /// the menu.
  final bool strip;

  /// Runs after a press on a personal entry of the strip (Home or a page):
  /// the main area is hidden behind the side menu there, so the menu closes
  /// on it.
  final VoidCallback? onPage;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final mirror = !strip && state.layoutSide == LayoutSide.end;
    final item = strip ? t.sizes.touchTarget : t.sizes.railItem;
    // The strip marks the section the panel shows, which is not
    // [AppState.section] when the Space cannot hold the stored one. Home is
    // not a panel section, so only the wide rail marks it, as the place the
    // main area shows.
    final active = strip ? visibleSection(state) : state.section;
    // Both rails list the personal pages, then an avatar per Space (the strip
    // scrolls when there are many); the phone list is the same one, minus Search.
    final top = strip ? phoneRailEntries(state) : railEntries(state);
    // The phone's bottom bar has Search (bar-search): the strip leaves it out.
    final bottom = [
      for (final d in railBottomEntries(state))
        if (!(strip && d.section == Section.search)) d,
    ];
    // Whether the docked panel has an entry of its own on this rail (its
    // section, or the avatar whose Projects panel it shows): that item, not
    // the page behind the panel, is the one current place then.
    final docked = visibleSection(state);
    final panelEntryShown =
        !strip &&
        !state.sidebarCollapsed &&
        [...top, ...bottom].any(
          (d) => d.workspaceId != null
              ? d.workspaceId == state.currentSpaceId
              : !isUserSection(d) && d.section == docked,
        );
    final userSpaceId = state.catalog?.userSpaceId;

    /// A user-space item acts in the user's own Space, so mount it first. A fixed
    /// source without a catalog keeps today's behaviour.
    bool needsUserSpace(SectionDef d) =>
        userSpaceId != null && isUserSection(d);

    /// My work: the main area's global Me view, not a panel. It is shown over
    /// whichever Space is open, so nothing is switched.
    Future<void> home() async {
      state.clearSearch();
      await state.activateTab(null);
      if (strip) {
        // The phone has no docked panel, so a press only shows My work.
        state.showMyWork();
      } else {
        state.pressRailHome();
      }
      focusMain(state);
      onPage?.call();
    }

    /// A personal entry with a page (Inbox, Notes, Tasks, Calendar): the user
    /// space's page in the main area, the docked panel folded away.
    Future<void> openPage(SectionDef d) async {
      final section = d.section;
      if (section == null) {
        await home();
        return;
      }
      if (!await state.openPersonalPage(section)) return;
      focusMain(state);
      onPage?.call();
    }

    /// A wide-rail entry for another Space: switch first, then show that
    /// Space's Projects panel (or its nearest supported list).
    Future<void> openWorkspace(SectionDef d) async {
      final id = d.workspaceId;
      if (id == null) return;
      if (id != state.currentSpaceId && !await state.switchSpace(id)) return;
      state.openPanel(state.resolveSection(Section.projects));
    }

    Future<void> addWorkspace() => showNewSpaceDialog(context, state);

    // The '+' under the last avatar: only where workspaces can be made (a
    // catalog).
    final canAdd = state.catalog != null;

    NavEntry entry(SectionDef d) => NavEntry(
      d.id,
      open: (_) async {
        if (d.workspaceId != null) {
          await openWorkspace(d);
          return;
        }
        if (isUserSection(d)) {
          await openPage(d);
          return;
        }
        // Search is the command palette, not a panel.
        if (d.section == Section.search) {
          await showCommandPalette(context, state);
          return;
        }
        state.setSection(d.section!);
        focusPanel(state);
      },
    );

    state.nav.publish(KeyNav.railList, [
      for (final d in top) entry(d),
      if (canAdd) NavEntry(newWorkspaceId, open: (_) => addWorkspace()),
      for (final d in bottom) entry(d),
    ]);

    void performOpen(SectionDef d) {
      if (d.workspaceId != null) {
        openWorkspace(d);
        return;
      }
      if (d.section == Section.search) {
        showCommandPalette(context, state);
        return;
      }
      // The phone has no docked panel to fold: a press only sets the section.
      if (strip) {
        state.setSection(d.section!);
      } else {
        state.pressRail(d.section!);
      }
    }

    void open(SectionDef d) {
      // A personal entry shows its page in the user space, mounting it first
      // when another Space is open (and closing the phone's side menu).
      if (isUserSection(d)) {
        unawaited(openPage(d));
        return;
      }
      performOpen(d);
    }

    Widget button(SectionDef d) {
      final s = d.section;
      final workspaceId = d.workspaceId;
      // The fixed source with no catalog has one entry named for its Space.
      final workspace = d.workspaceAvatar
          ? workspaceId == null
                ? state.currentSpaceName ?? workspacesLabel
                : d.label
          : null;
      final isUserSpaceItem = needsUserSpace(d);
      // A personal entry (Home, Inbox, Notes, Tasks, Calendar) opens a page in
      // the main area; the others are panel sections.
      final isPersonal = isUserSection(d);
      final isAvatar = d.workspaceAvatar && !isUserSpaceItem;
      // A user-space entry only borrows the unseen dot while the user space is
      // the mounted Space (the Inbox count covers every Space).
      final ownCounts = !isUserSpaceItem || state.isUserSpaceMounted;
      // An avatar is lit only for the Space it opens, and only while its
      // Projects panel is showing. The fixed source without a catalog keeps
      // the old Projects behaviour.
      final mountedAvatar =
          workspaceId == null || workspaceId == state.currentSpaceId;
      // Folded at Home, no panel is docked: Home is the one current place, so
      // the section the folded panel would reopen is not lit as well.
      final onlyHome = !strip && state.atHome && state.sidebarCollapsed;
      final sectionLit =
          active == s ||
          (s == Section.projects && state.mainProjectUid != null);
      final meLit =
          d.id == 'home' || !isUserSpaceItem || state.isUserSpaceMounted;
      // The main area shows a personal page, or Home when none is showing:
      // that page is the current place, not the panel's section. Another
      // workspace's pages are its avatar's, never the personal group's.
      final page = state.workspacePage;
      // A page one of the Me entries owns: the phone's drawer marks that entry,
      // not the workspace avatar whose panel sits behind it.
      final atMePlace =
          state.atHome &&
          (page == WorkspacePage.myWork ||
              page == WorkspacePage.inbox ||
              (personalSections &&
                  state.isUserSpaceMounted &&
                  (page == WorkspacePage.notes ||
                      page == WorkspacePage.tasks ||
                      page == WorkspacePage.calendar)));
      // A fixed source with no catalog has no workspaces: its Home is My work.
      final onMyWork =
          page == WorkspacePage.myWork || (page == null && !state.inWorkspace);
      final personalTarget = state.personalPageOf(s);
      final personalLit =
          state.atHome &&
          (d.id == 'home'
              ? onMyWork
              : personalTarget != null &&
                    page == personalTarget &&
                    (!state.inWorkspace || state.isUserSpaceMounted));
      // The wide rail marks an avatar only for its own mounted Space and
      // only with the panel open. The phone strip's avatar stays lit for the
      // Space whose panel it shows, folded or not.
      final avatarLit =
          isAvatar &&
          sectionLit &&
          mountedAvatar &&
          (strip || !state.sidebarCollapsed);
      // A personal entry keeps the mark while no docked panel claims it: with
      // the panel folded, or with a panel whose own item is not on the rail
      // (Home beside the user space's Projects panel), the page is the place.
      // The phone's strip sits in the drawer, which shows a page and never
      // docks beside it, so the page keeps the mark there.
      final marked =
          personalLit && (strip || state.sidebarCollapsed || !panelEntryShown);
      // One item is lit: a personal page takes the mark from the drawer's
      // panel on the phone; the wide rail gives it to the docked panel.
      // My work showing: it alone is lit, whichever workspace is mounted and
      // whether or not its Projects panel is docked.
      // A docked tool panel (Account, Settings) keeps its own mark.
      final myWorkShowing =
          state.inWorkspace &&
          state.atHome &&
          onMyWork &&
          (strip || state.sidebarCollapsed || docked == Section.projects);
      final activeLit = myWorkShowing
          ? d.id == 'home'
          : isPersonal
          ? meLit && marked
          : !onlyHome &&
                !(strip && atMePlace) &&
                meLit &&
                (isAvatar ? avatarLit : sectionLit);
      final b = NavRow(
        nav: state.nav,
        list: KeyNav.railList,
        id: d.id,
        radius: t.radii.control,
        child: SectionButton(
          key: Key('rail-${d.id}'),
          def: d,
          label: workspace ?? d.label,
          avatarName: workspace,
          avatarLook: workspace == null
              ? null
              : state.workspaceLook(workspaceId ?? state.currentSpaceId ?? ''),
          // A personal entry is marked while its page shows; the panel-only
          // sections while their panel shows.
          active: activeLit,
          // The current place's highlight tab sweeps across the rail and joins
          // the panel edge, whatever the item opens, docked or folded.
          tabMargin: (t.sizes.rail - item) / 2,
          size: item,
          tipRight: !strip,
          mirror: mirror,
          // The Inbox covers every Space, so its count is not the mounted
          // Space's alone.
          badge: s == Section.inbox ? state.inboxCount : 0,
          dot: isAvatar
              // A workspace avatar carries a dot while that workspace has
              // tabs open (its own strip is not empty).
              ? state.currentSpaceId != null &&
                    state.workspaceHasOpenTabs(
                      workspaceId ?? state.currentSpaceId!,
                    )
              : ownCounts &&
                    !d.workspaceAvatar &&
                    s != null &&
                    state.sectionHasUnseen(s),
          onPress: () => open(d),
        ),
      );
      // A workspace avatar's right-click opens that workspace's menu (the
      // phone strip has no avatars).
      final avatarSpace = isAvatar && workspaceId != null
          ? state.spaces.where((x) => x.id == workspaceId).firstOrNull
          : null;
      if (avatarSpace != null) {
        return WorkspaceContextMenu(
          key: Key('ws-context-$workspaceId'),
          state: state,
          space: avatarSpace,
          child: b,
        );
      }
      if (s != Section.account) return b;
      // A note dragged over it shows the Account panel, where the rows take
      // the drop (the panel replaced the popup).
      return DragTarget<NoteDrag>(
        onWillAcceptWithDetails: (d) =>
            state.editable && state.spaces.length > 1,
        onMove: (_) {
          if (state.section != Section.account)
            state.setSection(Section.account);
          if (!strip) state.setSidebarCollapsed(false);
        },
        builder: (_, _, _) => b,
      );
    }

    /// The entries with a wider gap between groups: the user-space section, the
    /// workspace avatars and the tools are separate on both rails.
    SectionGroup groupOf(SectionDef d) => d.group;

    // The rule between the personal group and the workspace avatars runs
    // across the item column, not edge to edge.
    final railInset = (t.sizes.rail - item) / 2;

    Widget plus() => NavRow(
      nav: state.nav,
      list: KeyNav.railList,
      id: newWorkspaceId,
      radius: t.radii.control,
      child: RailButton(
        key: const Key('rail-new-workspace'),
        icon: FLucideIcons.plus,
        label: 'New workspace',
        active: false,
        size: item,
        tipRight: !strip,
        mirror: mirror,
        onPress: addWorkspace,
      ),
    );

    List<Widget> entries(List<SectionDef> defs) => [
      for (final (i, d) in defs.indexed) ...[
        if (i > 0 && groupOf(d) != groupOf(defs[i - 1]))
          groupOf(defs[i - 1]) == SectionGroup.personal
              ? Padding(
                  padding: EdgeInsets.symmetric(vertical: t.space.inlineGap),
                  child: HairlineRule(
                    key: const Key('rail-group-divider'),
                    inset: railInset,
                  ),
                )
              : SizedBox(height: t.space.md),
        button(d),
      ],
    ];

    if (strip) {
      return SizedBox(
        key: const Key('icon-rail'),
        width: t.sizes.rail,
        child: DecoratedBox(
          // The rail's right border, under the Space tab's flare.
          decoration: BoxDecoration(
            color: t.frame,
            border: Border(
              right: BorderSide(color: t.divider, width: t.borders.hairline),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(bottom: t.space.lg),
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      spacing: t.space.xs,
                      children: [
                        ...entries(top),
                        if (canAdd) plus(),
                        const Spacer(),
                        ...entries(bottom),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      key: const Key('icon-rail'),
      width: t.sizes.rail,
      child: Padding(
        padding: EdgeInsets.only(bottom: t.space.lg),
        // Scrolls when the window is too short for every item (the Spacer
        // still pushes the global tools to the bottom when it fits).
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  spacing: t.railItemGap,
                  children: [
                    // The logo's centre is on the header tab row's centreline;
                    // the band ends one gap above the personal group, whose
                    // first item sits level with the page's title.
                    SizedBox(
                      height: t.railLogoRegion,
                      // The logo may reach into the gap below the region.
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: Padding(
                          padding: EdgeInsets.only(top: t.railLogoTop),
                          child: const LogoSlot(),
                        ),
                      ),
                    ),
                    ...entries(top),
                    if (canAdd) plus(),
                    const Spacer(),
                    ...entries(bottom),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A header tab. Active, it is a panel-coloured [RailTabPainter] tab that
/// ends flush on the panel's top edge, covering the panel border and flaring
/// into it with concave corners; inactive, it is [child] on the frame tone
/// with [hovered] feedback. The box is [tabStrip] high and its bottom edge is
/// the panel's outer top edge.
class JoinedTab extends StatelessWidget {
  const JoinedTab({
    super.key,
    required this.active,
    required this.child,
    this.hovered = false,
    this.flushStart = false,
    this.flushEnd = false,
    this.height,
  });

  /// The tab's height; [Sizes.tabStrip] by default.
  final double? height;

  /// The tab starts or ends at a divider: see [RailTabPainter.squareStart].
  final bool flushStart, flushEnd;
  final bool active;
  final bool hovered;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final box = SizedBox(height: height ?? t.sizes.tabStrip, child: child);
    if (active) {
      return CustomPaint(
        key: const Key('joined-tab'),
        painter: RailTabPainter(
          fill: t.panel,
          border: t.panelBorder,
          borderWidth: t.borders.hairline,
          radius: t.radii.tab,
          margin: 0,
          vertical: true,
          squareStart: flushStart,
          squareEnd: flushEnd,
        ),
        child: box,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: hovered ? t.hover : null,
        borderRadius: BorderRadius.vertical(top: Radius.circular(t.radii.tab)),
      ),
      child: box,
    );
  }
}
