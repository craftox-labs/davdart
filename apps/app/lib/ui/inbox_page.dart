import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart' show relativeTime;
import '../state/inbox_view.dart';
import '../state/key_nav.dart';
import '../theme/tokens.dart';
import 'card_box.dart';
import 'empty_cell.dart';
import 'empty_state.dart';
import 'grid.dart';
import 'hairline.dart';
import 'inbox_card.dart';
import 'inbox_detail.dart';
import 'list_page_parts.dart';
import 'menu_button.dart';
import 'motion.dart';
import 'add_type_button.dart';
import 'note_menu.dart';
import 'overflow_tip.dart';
import 'page_layout.dart';
import 'section_card.dart' show cardPadding;
import 'parts.dart';
import 'property/option_picker.dart';
import 'property/property_defs.dart';
import 'property/property_menu.dart';
import 'segmented.dart';
import 'theme.dart';
import 'time_stamp.dart';
import 'workspace_avatar.dart';
import 'work_item_row.dart' show ListRowShell, RowMoreMenu, StackedRowBody;

/// One open inbox item as a row of the Inbox page: the shared list row
/// ([ListRowShell]) with the reason glyph in the lead column, the title and
/// its source line, the project and how long ago it came, and the item's ⋯
/// menu ([inboxMenuGroups]). A click opens the item's target, or edits a
/// captured item (which has none); Ctrl or Cmd opens the target the other way
/// ([AppState.modifierOpenMode]).
class InboxRow extends StatelessWidget {
  const InboxRow({
    super.key,
    required this.state,
    required this.item,
    required this.now,
    required this.wide,
    this.showProject = true,
    this.navList,
    this.selected = false,
    this.onSelect,
  });
  final AppState state;
  final InboxItem item;
  final DateTime now;
  final bool wide;

  /// Whether the row has a Project column at all: false on a Space with no
  /// projects, where it would be empty.
  final bool showProject;
  final String? navList;

  /// The row is the one shown in the split view's right pane.
  final bool selected;

  /// A click selects the item (the split view) instead of opening its target.
  final VoidCallback? onSelect;

  /// The keyboard row id of an inbox item on a list.
  static String navIdOf(String uid) => 'inbox-$uid';

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final uid = item.uid;
    final lead = ListLead(
      glyph: Icon(
        inboxReasonIcon(item.reason),
        key: Key('inbox-kind-$uid'),
        size: t.icons.lg,
        color: t.muted,
      ),
    );
    final title = OverflowTip(
      item.title.isEmpty ? 'Untitled' : item.title,
      textKey: Key('inbox-title-$uid'),
    );
    final ago = relativeTime(item.created, now);
    final source = inboxSourceLabel(item);
    final project = showProject ? state.inboxProjectOf(item) : null;
    final more = SizedBox(
      width: listMoreWidth(context),
      child: RowMoreMenu(
        state: state,
        uid: uid,
        menu: (menuContext, c) => inboxMenuGroups(
          context,
          menuContext: menuContext,
          c: c,
          state: state,
          item: item,
        ),
      ),
    );

    // Wide the source is the row's second column and the age its own; narrow
    // they read as one caption under the title, with the project after them.
    final meta = Text(
      [
        source,
        if (!wide && ago.isNotEmpty) ago,
        ?state.inboxSpaceName(item),
        if (!wide && project != null) project.summary,
      ].join(' · '),
      key: Key('inbox-meta-$uid'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: t.type.captionStyle.copyWith(color: t.muted),
    );
    Widget col(double width, Widget? child) => SizedBox(
      width: width,
      child: Align(
        alignment: Alignment.centerLeft,
        child: child ?? const EmptyCell(),
      ),
    );

    final body = wide
        ? Row(
            spacing: t.sizes.tableColGap,
            children: [
              Expanded(
                child: Row(
                  children: [
                    lead,
                    Expanded(child: title),
                    SizedBox(width: t.space.inlineGap),
                    Flexible(child: meta),
                  ],
                ),
              ),
              if (showProject)
                col(
                  t.sizes.listColProject,
                  project == null
                      ? null
                      : AvatarTitle(
                          project.summary,
                          look: state.projectLookOf(project.uid),
                          text: project.summary,
                        ),
                ),
              col(
                t.sizes.listColDue,
                ago.isEmpty
                    ? null
                    : TimeStamp(ago, dense: true, key: Key('inbox-ago-$uid')),
              ),
              more,
            ],
          )
        : StackedRowBody(lead: lead, title: title, more: more, meta: meta);

    return ListRowShell(
      rowKey: Key('inbox-item-$uid'),
      state: state,
      uid: uid,
      selected: selected,
      navList: navList,
      navKey: ValueKey('nav-inbox-$uid'),
      navId: navIdOf(uid),
      onPress:
          onSelect ??
          // A phone has no split: the item takes the page's place in the
          // shell body, with its actions and comments. A narrow
          // desktop window opens the target.
          (state.narrow
              ? () => state.openInboxDetail(uid)
              : item.targetUid != null && state.inboxHasTarget(item)
              ? () => state.openInboxTarget(item, mode: state.modifierOpenMode)
              : item.reason == InboxReason.captured &&
                    state.inboxItemEditable(item)
              ? () => showEditCaptureDialog(context, state, item)
              : null),
      child: body,
    );
  }
}

/// The actions of inbox [item] as the shared menu rows: Open its target,
/// file a capture as a task or a note (or archive it), put it under a project,
/// and close it. [context] is the row's own (its dialogs outlive the popup),
/// [menuContext] only themes the rows.
List<FItemGroupMixin> inboxMenuGroups(
  BuildContext context, {
  required BuildContext menuContext,
  required FPopoverController c,
  required AppState state,
  required InboxItem item,
}) {
  if (!state.inboxItemEditable(item)) return const [];
  final uid = item.uid;
  final hasTarget = state.inboxHasTarget(item);
  final captured = item.reason == InboxReason.captured;
  // Another Space's projects are not the open one's: the picker is only
  // offered for an item of the open Space.
  final projects = state.inboxInOpenSpace(item)
      ? state.projectsByRecent
      : const <Note>[];
  final project = state.inboxProjectOf(item);
  final groups = <List<NoteMenuItem>>[
    [
      if (hasTarget)
        NoteMenuItem(
          'Open',
          FLucideIcons.externalLink,
          () => state.openInboxTarget(item, mode: state.modifierOpenMode),
          key: const Key('inbox-menu-open'),
        ),
    ],
    [
      if (captured && (state.tasksEditable || !state.inboxInOpenSpace(item)))
        NoteMenuItem(
          'File as task…',
          AddKind.task.icon,
          () => fileInboxAsTaskDialog(context, state, item),
          key: const Key('inbox-menu-task'),
        ),
      if (captured)
        NoteMenuItem(
          'File as note',
          AddKind.note.icon,
          () => state.fileInboxAsNote(uid),
          key: const Key('inbox-menu-note'),
        ),
    ],
    [
      if (projects.isNotEmpty)
        optionMenuItem<String>(
          Props.project,
          key: const Key('inbox-menu-project'),
          optionPrefix: 'inbox-menu-project',
          options: [
            for (final p in projects)
              PickerOption<String>(
                p.uid,
                p.summary.isEmpty ? 'Untitled' : p.summary,
                icon: FLucideIcons.folderKanban,
              ),
          ],
          value: project?.uid,
          noneLabel: Props.noProject,
          onPick: (v) => state.setInboxProject(uid, v),
        ),
    ],
    [
      NoteMenuItem(
        'Close',
        FLucideIcons.check,
        () => state.closeInboxItem(uid),
        key: const Key('inbox-menu-close'),
      ),
      NoteMenuItem(
        'Delete…',
        FLucideIcons.trash2,
        () => confirmDeleteInbox(context, state, item),
        key: const Key('inbox-menu-delete'),
      ),
    ],
  ];
  return [
    for (final g in groups)
      if (g.isNotEmpty) FItemGroup(children: menuRows(menuContext, c, g)),
  ];
}

/// The Inbox page: the user space's Inbox in the main area (the rail's Inbox),
/// built like the workspace list pages: the capture box, the shared toolbar
/// (search and a Filter menu: Space, Sender, Status), the tabs, the items as
/// rows, and the empty states. How it was left (tab, filters, search,
/// selection, scroll) is kept by the app ([InboxView]).
class WorkspaceInboxPage extends StatefulWidget {
  const WorkspaceInboxPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<WorkspaceInboxPage> createState() => _WorkspaceInboxPageState();
}

class _WorkspaceInboxPageState extends State<WorkspaceInboxPage> {
  /// How the page was left, held by the app (see [InboxView]).
  InboxView get _view => state.inboxView;
  late final _search = TextEditingController(text: _view.search);
  late final _scroll = ScrollController(initialScrollOffset: _view.scroll);

  InboxTab get _tab => _view.tab;
  set _tab(InboxTab v) => _view.tab = v;

  /// The Filter menu's choices: Spaces and senders to keep (empty keeps all),
  /// and which status is listed.
  Set<String> get _spaces => _view.spaces;
  Set<String> get _senders => _view.senders;
  InboxStatus get _status => _view.status;
  set _status(InboxStatus v) => _view.status = v;

  /// What the menu offers, set by the build.
  var _spaceIds = <String>[];
  var _senderNames = <String>[];

  /// The item shown in the split view's right pane.
  String? get _selected => _view.selected;
  set _selected(String? v) => _view.selected = v;

  /// The keyboard cursor row last followed (see [_followCursor]).
  String? _lastCursor;

  /// The uids listed at the last build, to find a purged item's place.
  var _shownIds = <String>[];

  /// Whether the page is laid out as a split now (set by the build).
  var _split = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.nav.addListener(_followCursor);
    _search.addListener(() => _view.search = _search.text);
    _scroll.addListener(() => _view.scroll = _scroll.offset);
  }

  @override
  void dispose() {
    state.nav.removeListener(_followCursor);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// In the split view the selection follows the keyboard cursor, so up and
  /// down (or j and k) read the next item in the right pane.
  void _followCursor() {
    final nav = state.nav;
    if (!_split ||
        !nav.shown ||
        nav.area != KeyNav.areaOfList(KeyNav.homeList)) {
      return;
    }
    final id = nav.cursorId(KeyNav.homeList);
    if (id == null || id == _lastCursor) return;
    _lastCursor = id;
    const p = 'inbox-';
    if (id.startsWith(p) && id.substring(p.length) != _selected) {
      setState(() => _selected = id.substring(p.length));
    }
  }

  void _select(String uid) {
    state.nav.setCursor(KeyNav.homeList, InboxRow.navIdOf(uid), silent: true);
    _lastCursor = InboxRow.navIdOf(uid);
    setState(() => _selected = uid);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  /// Whether [item] matches the search: its title or its text.
  bool _searched(InboxItem item) {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    return item.title.toLowerCase().contains(q) ||
        item.body.toLowerCase().contains(q);
  }

  /// Closes the selected item and selects the next open one in [shown] (the
  /// one after it, else the one before it).
  Future<void> _closeAndNext(List<InboxItem> shown) async {
    final uid = _selected;
    if (uid == null) return;
    // Within the tab and filters, and only to an open item.
    final open = [
      for (final i in shown)
        if (!i.closed || i.uid == uid) i,
    ];
    final at = open.indexWhere((i) => i.uid == uid);
    final next = at < 0
        ? null
        : at + 1 < open.length
        ? open[at + 1]
        : at > 0
        ? open[at - 1]
        : null;
    await state.closeInboxItem(uid);
    if (!mounted) return;
    if (next == null) {
      setState(() => _selected = null);
    } else {
      _select(next.uid);
    }
  }

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = widget.now ?? DateTime.now();
    final all = state.inboxOpen;
    // A kind with nothing under the current Status has no tab: leave one
    // that emptied.
    if (!_visibleTabs().contains(_tab)) _tab = InboxTab.all;
    // Done lists the closed ones, newest closed first (the order of
    // [AppState.inboxClosed]); All lists the open ones first.
    final pool = switch (_status) {
      InboxStatus.open => all,
      InboxStatus.done => state.inboxClosed,
      InboxStatus.all => [...all, ...state.inboxClosed],
    };
    // What the Filter menu offers: the Spaces that hold items and who they
    // are from, among the items listed (closed ones only under Done or All).
    // A choice that is no longer offered is dropped, so no filter is left
    // that the menu cannot untick.
    // System storage has no name and is never offered as a Space.
    _spaceIds = {
      for (final i in pool)
        if (state.inboxSpaceId(i.uid) case final id?
            when state.spaceName(id) != null)
          id,
    }.toList()..sort();
    _senderNames = {
      for (final i in pool)
        if (i.from.isNotEmpty) i.from,
    }.toList()..sort();
    _spaces.retainAll(_spaceIds);
    _senders.retainAll(_senderNames);
    bool matches(InboxItem i) =>
        inboxMatches(i, _tab) &&
        (_spaces.isEmpty || _spaces.contains(state.inboxSpaceId(i.uid))) &&
        (_senders.isEmpty || _senders.contains(i.from)) &&
        _searched(i);
    final shown = [
      for (final i in pool)
        if (matches(i)) i,
    ];
    // The pane shows an item the list shows. A purged one (a sync) gives way
    // to the one now at its place; one that a tab, the search or a filter
    // took out of the list gives way to the first listed. A closed item that
    // matches the tab, search and filters stays whatever the Status (so one
    // just closed stays in the pane, with Reopen, until another is picked).
    final sel0 = _selected;
    if (sel0 != null) {
      final item = state.inboxItemById(sel0);
      final kept =
          item != null &&
          (shown.any((i) => i.uid == sel0) || (item.closed && matches(item)));
      if (!kept) {
        final at = item == null ? _shownIds.indexOf(sel0) : 0;
        _selected = shown.isEmpty
            ? null
            : shown[(at < 0 ? 0 : at).clamp(0, shown.length - 1)].uid;
      }
    }
    _shownIds = [for (final i in shown) i.uid];
    final projects =
        state.projectsByRecent.isNotEmpty ||
        shown.any((i) => state.inboxProjectOf(i) != null);

    Widget list(bool wide, bool split) {
      if (pool.isEmpty) {
        return EmptyState(
          _status == InboxStatus.done
              ? 'Nothing done yet'
              : 'Nothing in your Inbox',
          key: const Key('inbox-page-empty'),
        );
      }
      if (shown.isEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const EmptyState(
              EmptyText.noMatches,
              key: Key('inbox-page-no-match'),
            ),
            ActionButton(
              'Clear filters',
              key: const Key('inbox-clear-filters'),
              onPress: (_) => setState(() {
                _tab = InboxTab.all;
                _spaces.clear();
                _senders.clear();
                _status = InboxStatus.open;
                _search.clear();
              }),
            ),
          ],
        );
      }
      return InsertScope(
        enabled: !state.loading,
        ids: [for (final i in shown) i.uid],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: motionRowList([
            for (final (ix, i) in shown.indexed)
              MotionRow(
                i.uid,
                ValueKey('ins-inbox-${i.uid}'),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (ix > 0) const HairlineRule(),
                    InboxRow(
                      key: ValueKey('inbox-row-${i.uid}'),
                      state: state,
                      item: i,
                      now: clock,
                      wide: wide,
                      showProject: projects,
                      navList: KeyNav.homeList,
                      selected: split && i.uid == _selected,
                      onSelect: split ? () => _select(i.uid) : null,
                    ),
                  ],
                ),
              ),
          ]),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, c) {
        // The split needs the list column, a gap and room for the item.
        final split =
            Grid12.columnsWidth(
              c.maxWidth - pagePadding(context).horizontal,
              t.space.cardGap,
              Tokens.splitSideSpan,
            ) >=
            t.sizes.sideColumnMin;
        _split = split;
        // The keyboard rows, in the order they show. In the split view Enter
        // selects the row; otherwise it opens the target.
        state.nav.homeStacked = false;
        state.nav.homeColumns = const [];
        state.nav.publish(KeyNav.homeList, [
          for (final i in shown)
            NavEntry(
              InboxRow.navIdOf(i.uid),
              uid: i.uid,
              open: (mode) async {
                if (split) {
                  _select(i.uid);
                } else if (state.narrow) {
                  state.openInboxDetail(i.uid);
                } else {
                  await state.openInboxTarget(i, mode: mode);
                }
              },
            ),
        ]);
        // The phone captures through the FAB's dialog ([showCaptureDialog]).
        final capture = state.inboxEditable && !narrowLayout(context)
            ? InboxCapture(
                key: const Key('inbox-capture-card'),
                state: state,
                prefix: 'inbox-page',
              )
            : null;
        // The search and Filter row and the tabs: the head of the list. In
        // the split the Filter sits beside the search (the column is wide
        // enough for one row).
        Widget head(bool oneRow) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.cardGap,
          children: [_toolbar(context, oneRow), _tabs()],
        );
        if (!split) {
          return PageScroll(
            key: const Key('ws-page-inbox'),
            controller: _scroll,
            fab: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: t.space.cardGap,
              children: [
                ?capture,
                head(c.maxWidth >= Tokens.tableBreakpoint),
                list(c.maxWidth >= Tokens.tableBreakpoint, false),
              ],
            ),
          );
        }
        // Split: the list and the selected item scroll on their own.
        final sel = _selected;
        return Padding(
          key: const Key('ws-page-inbox'),
          padding: pagePadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.cardGap,
            children: [
              Expanded(
                child: Grid12(
                  collapse: false,
                  fill: true,
                  cells: [
                    GridCell(
                      span: Tokens.splitSideSpan,
                      // The capture box on top, then one card that takes the
                      // rest of the height and scrolls its own list.
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: t.space.cardGap,
                        children: [
                          ?capture,
                          Expanded(
                            child: CardBox(
                              padding: cardPadding(context),
                              constraints: const BoxConstraints.expand(),
                              child: SingleChildScrollView(
                                key: const Key('inbox-split-list'),
                                controller: _scroll,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: t.space.cardGap,
                                  children: [head(true), list(false, true)],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    GridCell(
                      span: Tokens.splitMainSpan,
                      // Nothing selected: one card filling the pane, with
                      // the shared empty state; else the item scrolls.
                      child: sel == null
                          ? CardBox(
                              key: const Key('inbox-split-detail'),
                              padding: cardPadding(context),
                              constraints: const BoxConstraints.expand(),
                              child: const EmptyState(
                                EmptyText.selectToRead,
                                key: Key('inbox-detail-empty'),
                                centered: true,
                              ),
                            )
                          : SingleChildScrollView(
                              key: const Key('inbox-split-detail'),
                              child: InboxDetail(
                                key: ValueKey('inbox-detail-$sel'),
                                state: state,
                                uid: sel,
                                now: clock,
                                onCloseAndNext:
                                    shown.any(
                                          (i) => i.uid == sel && !i.closed,
                                        ) &&
                                        shown.where((i) => !i.closed).length > 1
                                    ? () => _closeAndNext(shown)
                                    : null,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The items the tabs count: those of the chosen Status (open, closed or
  /// both), before the search and the filters.
  List<InboxItem> _tabItems() => switch (_status) {
    InboxStatus.open => state.inboxOpen,
    InboxStatus.done => state.inboxClosed,
    InboxStatus.all => [...state.inboxOpen, ...state.inboxClosed],
  };

  /// The kinds with items under the current Status, in tab order (All is
  /// always there).
  List<InboxTab> _visibleTabs() {
    final items = _tabItems();
    return [
      InboxTab.all,
      for (final k in InboxTab.values.skip(1))
        if (items.any((i) => inboxMatches(i, k))) k,
    ];
  }

  static const _tabLabels = {
    InboxTab.all: 'All',
    InboxTab.mentions: 'Mentions',
    InboxTab.assignments: 'Assigned',
    InboxTab.requests: 'Requests',
    InboxTab.captured: 'Captured',
  };

  /// The icons of the kinds are those of the items' reasons.
  static final _tabIcons = {
    InboxTab.mentions: inboxReasonIcon(InboxReason.mention),
    InboxTab.assignments: inboxReasonIcon(InboxReason.assigned),
    InboxTab.requests: inboxReasonIcon(InboxReason.notify),
    InboxTab.captured: inboxReasonIcon(InboxReason.captured),
  };

  /// The tabs: All and the kinds that have open items, each with its count
  /// (the search and the filters do not change them; the Status does: open,
  /// closed or both). Content-sized
  /// text tabs; when they would not fit the width they get, the kinds turn
  /// into icons with their count and a tooltip, so the row never scrolls.
  Widget _tabs() {
    final t = tokensOf(context);
    final items = _tabItems();
    final tabs = _visibleTabs();
    int count(InboxTab tab) => items.where((i) => inboxMatches(i, tab)).length;
    return LayoutBuilder(
      builder: (context, c) {
        final base = t.type.captionStyle.copyWith(fontWeight: t.type.semibold);
        var textWidth = 0.0;
        for (final tab in tabs) {
          final p = TextPainter(
            text: TextSpan(
              text: '${_tabLabels[tab]} ${count(tab)}',
              style: base,
            ),
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          textWidth += p.width + t.compactSegmentPad;
        }
        // The box's own border on both sides.
        final iconMode = textWidth + t.segmentBoxBorder > c.maxWidth;
        final tabsRow = Segmented<InboxTab>(
          key: const Key('inbox-tabs'),
          compact: true,
          iconsOnly: iconMode,
          value: _tab,
          onChanged: (v) => setState(() => _tab = v),
          segments: [
            for (final tab in tabs)
              Segment(
                tab,
                _tabLabels[tab]!,
                'inbox-tab-${tab.name}',
                icon: iconMode ? _tabIcons[tab] : null,
                count: count(tab),
              ),
          ],
        );
        // Icon-only tabs have no visible names on touch (a tooltip is hover
        // or long press): the chosen one is named under the row.
        if (!iconMode) {
          return Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.inlineGapTight),
            child: tabsRow,
          );
        }
        return Padding(
          padding: EdgeInsets.symmetric(vertical: t.space.inlineGapTight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.rowGap,
            children: [
              tabsRow,
              Text(
                '${_tabLabels[_tab]} · ${count(_tab)}',
                key: const Key('inbox-tab-name'),
                style: t.type.captionStyle.copyWith(color: t.muted),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _toolbar(BuildContext context, bool wide) {
    final search = ViewSearch(
      key: const Key('inbox-search'),
      nav: state.nav,
      field: (focus) => field(
        controller: _search,
        focusNode: focus,
        hint: 'Search inbox',
        prefixIcon: FLucideIcons.search,
        onChange: (_) => setState(() {}),
      ),
    );
    final spaceIds = _spaceIds;
    final senders = _senderNames;
    void toggle(Set<String> set, String v) => setState(() {
      if (!set.remove(v)) set.add(v);
    });
    final filter = ToolbarMenuButton(
      keyName: 'inbox-filter',
      icon: FLucideIcons.listFilter,
      label: 'Filter',
      badge:
          _spaces.length +
          _senders.length +
          (_status == InboxStatus.open ? 0 : 1),
      sections: [
        if (spaceIds.length > 1 || _spaces.isNotEmpty)
          MenuSection('Space', [
            for (final id in spaceIds)
              MenuChoice(
                'space-$id',
                state.spaceName(id) ?? '',
                checked: _spaces.contains(id),
                onPress: () => toggle(_spaces, id),
              ),
          ]),
        if (senders.isNotEmpty)
          MenuSection('Sender', [
            for (final n in senders)
              MenuChoice(
                'from-$n',
                n,
                checked: _senders.contains(n),
                onPress: () => toggle(_senders, n),
              ),
          ]),
        MenuSection('Status', [
          for (final (v, label) in const [
            (InboxStatus.open, 'Open'),
            (InboxStatus.done, 'Done'),
            (InboxStatus.all, 'All'),
          ])
            MenuChoice(
              'status-${v.name}',
              label,
              checked: _status == v,
              onPress: () => setState(() => _status = v),
            ),
        ]),
      ],
    );
    // The phone captures through this + (the capture box is wide only).
    final add = state.inboxEditable && narrowLayout(context)
        ? IconAction(
            key: const Key('inbox-add'),
            outlined: true,
            tooltip: AddKind.inbox.label,
            icon: FLucideIcons.plus,
            onPress: () => showCaptureDialog(context, state),
          )
        : null;
    return ListToolbar(
      search: search,
      buttons: [filter],
      wide: wide,
      action: add,
    );
  }
}
