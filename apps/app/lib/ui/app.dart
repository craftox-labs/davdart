import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/browser_storage_stub.dart'
    if (dart.library.js_interop) '../data/browser_storage_web.dart';
import '../data/item_store_stub.dart'
    if (dart.library.io) '../data/item_store_native.dart'
    if (dart.library.js_interop) '../data/item_store_web.dart';
import '../data/key_value_storage.dart';
import '../data/note_source.dart';
import '../data/space_catalog.dart';
import '../data/storage_status.dart';
import '../state/app_state.dart';
import '../state/note_draft.dart';
import '../theme/tokens.dart';
import 'browser_visibility_stub.dart'
    if (dart.library.js_interop) 'browser_visibility_web.dart';
import 'board_view.dart';
import 'bulk_bar.dart';
import 'home_columns_toggle.dart';
import 'command_palette.dart';
import 'detail_header.dart';
import 'detail_view.dart';
import 'first_run_view.dart';
import 'home_calendar.dart';
import 'home_page.dart';
import 'inbox_detail.dart' show InboxDetailPage;
import 'inbox_page.dart' show WorkspaceInboxPage;
import 'workspace_calendar.dart';
import 'workspace_overview.dart';
import '../state/task_list_rules.dart' show TasksScope;
import 'tasks_view.dart';
import '../state/workspace_session.dart' show WorkspacePage;
import 'key_nav_ui.dart';
import '../state/key_nav.dart';
import 'list_view.dart';
import '../state/tab_state.dart';
import 'logo.dart';
import 'option_keys.dart';
import 'mobile_nav.dart';
import 'notice_bar.dart';
import 'page_header.dart';
import 'parts.dart';
import 'project_overview.dart';
import 'resize_handle.dart';
import 'scope_bar.dart';
import 'segmented.dart';
import 'section_registry.dart';
import 'shell_frame.dart';
import 'sidebar.dart';
import 'space_switcher.dart';
import 'motion.dart';
import 'tab_strip.dart';
import 'top_tab.dart';
import 'theme.dart';
import 'toast_hold.dart';
import 'workspace_menu.dart';

/// The real app: Spaces kept in browser storage. `Planning` is filled once
/// from the board server's feed; edits stay on this device until a server is
/// connected.
SpaceCatalog defaultCatalog() => SpaceCatalog(
  defaultStorage(),
  items: defaultItemStore(),
  planningSeed: ApiNoteSource(),
);

AppState _fromCatalog(SpaceCatalog c) => AppState(
  c.current == null ? const EmptyNoteSource() : c.sourceFor(c.current!),
  prefs: c.storage,
  catalog: c,
);

class DavdartApp extends StatelessWidget {
  DavdartApp({
    super.key,
    NoteSource? source,
    KeyValueStorage? prefs,
    AppState? state,
    this.tokens,
  }) : state =
           state ??
           (source == null
               ? _fromCatalog(defaultCatalog())
               : AppState(source, prefs: prefs)) {
    this.state.load();
  }

  final AppState state;

  /// Replaces the default light and dark tokens (previews, tests).
  final Tokens? tokens;

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'davdart',
      color: (tokens ?? Tokens.light).accent,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: FLocalizations.localizationsDelegates,
      supportedLocales: FLocalizations.supportedLocales,
      pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
        settings: settings,
        pageBuilder: (context, _, _) => builder(context),
      ),
      builder: (context, child) {
        final themed = FTheme(
          data: buildTheme(
            MediaQuery.platformBrightnessOf(context),
            touch: isTouchPlatform,
            tokens: tokens,
          ),
          // Toasts sit at the bottom, never over the header, so Undo stays in
          // reach: centred on a phone, at the right on desktop (the bulk bar
          // is centred there).
          child: FToaster(
            style: .delta(
              toastAlignment:
                  MediaQuery.sizeOf(context).width < Tokens.wideBreakpoint
                  ? FToastAlignment.bottomCenter
                  : FToastAlignment.bottomRight,
              toastStyles: .delta([
                .all(
                  .delta(
                    constraints: BoxConstraints(
                      maxWidth: const SizeTokens().toastMaxWidth,
                    ),
                  ),
                ),
              ]),
              // On a phone the toast clears the bottom tab bar.
              padding: MediaQuery.sizeOf(context).width < Tokens.wideBreakpoint
                  ? .value(
                      EdgeInsets.fromLTRB(
                        const SpaceTokens().xl,
                        const SpaceTokens().xl,
                        const SpaceTokens().xl,
                        const SizeTokens().fabClearance,
                      ),
                    )
                  : null,
            ),
            child: FTooltipGroup(child: child!),
          ),
        );
        final custom = tokens;
        final scoped = custom == null
            ? themed
            : TokensScope(tokens: custom, child: themed);
        // Popups and sheets are routes of their own: they read the Vim-keys
        // setting from here.
        return ListenableBuilder(
          listenable: state,
          child: scoped,
          builder: (context, child) =>
              VimKeysScope(vim: state.vimKeys, child: child!),
        );
      },
      home: PaletteShortcuts(
        state: state,
        child: KeyNavHandler(
          state: state,
          child: Shell(state: state),
        ),
      ),
    );
  }
}

/// Sidebar, main view and detail, arranged by width: three panes on a wide
/// screen, sidebar plus one pane in the middle, a drawer and one pane on a
/// phone. The docked sidebar and (split layout) the peek slide open and shut.
class Shell extends StatefulWidget {
  const Shell({super.key, required this.state});
  final AppState state;

  @override
  State<Shell> createState() => _ShellState();
}

/// Fits [child], laid out at [full] width, into a box [width] wide anchored
/// on the pane's outer edge, so the pane slides in and out without its
/// content reflowing.
class _Slide extends StatelessWidget {
  const _Slide({
    super.key,
    required this.width,
    required this.full,
    required this.mirror,
    required this.outerStart,
    required this.child,
  });
  final double width, full;
  final bool mirror;

  /// The pane's outer edge is the start (left) edge when not mirrored.
  final bool outerStart;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Fully open: no clip, so a tab's edge stroke may reach into the divider.
    if (width >= full) return SizedBox(width: full, child: child);
    final left = mirror != outerStart;
    return SizedBox(
      width: width,
      child: ClipRect(
        child: OverflowBox(
          alignment: left ? Alignment.topLeft : Alignment.topRight,
          minWidth: full,
          maxWidth: full,
          child: child,
        ),
      ),
    );
  }
}

class _ShellState extends State<Shell>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _dock = AnimationController(
    vsync: this,
    value: _dockOpen ? 1 : 0,
  );
  late final AnimationController _peek = AnimationController(
    vsync: this,
    value: widget.state.hasPeek && !widget.state.peekCollapsed ? 1 : 0,
  );

  FToasterEntry? _undoToast;
  ToastTimer? _undoTimer;

  /// Stops the web page-visibility listener when the shell leaves.
  late final void Function() _stopVisibility;

  /// The last peeked note, kept mounted while the pane slides shut.
  String? _heldPeek;

  /// Whether the last build was wide, to tell a resize from a toggle.
  bool? _wasWide;

  /// Narrow layout: the full-screen side menu and the open-items grid.
  bool _menuOpen = false, _gridOpen = false;
  double _edgeDx = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _stopVisibility = observePageVisibility((visible) {
      if (visible) {
        unawaited(widget.state.syncScheduler.resume());
      } else {
        widget.state.syncScheduler.pause();
      }
    });
    unawaited(widget.state.syncScheduler.resume());
    widget.state.onNotSaved = (reason) {
      if (mounted) {
        showFToast(
          context: context,
          // A long item title must not grow the toast past a phone's width.
          title: Text(
            'Not saved: $reason',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        );
      }
    };
    widget.state.onBoardUndo = (u) {
      if (!mounted) return;
      _undoTimer?.cancel();
      _undoToast?.dismiss();
      // No fixed duration: the timer waits while the pointer or the focus is
      // on the toast.
      final timer = _undoTimer = ToastTimer(
        tokensOf(context).motion.undoToast,
        () => _undoToast?.dismiss(),
      );
      _undoToast = showFToast(
        context: context,
        duration: null,
        onDismiss: timer.cancel,
        title: ToastHold(
          timer: timer,
          child: Text(u.label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
        suffixBuilder: (_, entry) => ToastHold(
          timer: timer,
          child: FButton(
            key: const Key('board-undo'),
            variant: FButtonVariant.outline,
            size: FButtonSizeVariant.xs,
            mainAxisSize: MainAxisSize.min,
            onPress: () {
              timer.cancel();
              entry.dismiss();
              widget.state.undoBoard(u);
            },
            child: const Text('Undo'),
          ),
        ),
      );
    };
    widget.state.openMenu = () => setState(() {
      _gridOpen = false;
      _menuOpen = true;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // An edit pending its typing pause is saved before the app may be
    // stopped: the narrow layout's drafts, and a task's inline text.
    if (s == AppLifecycleState.resumed) {
      unawaited(widget.state.syncScheduler.resume());
    } else {
      widget.state.syncScheduler.pause();
    }
    if (s != AppLifecycleState.resumed) widget.state.flushAllEdits();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Set before the first build of a size, never during one.
    widget.state.narrow =
        MediaQuery.sizeOf(context).width < Tokens.wideBreakpoint;
  }

  /// Closes the grid and the menu. Leaving the menu also leaves Settings or
  /// Account, so the next Menu opens on Projects.
  void _closeOverlays() {
    if (_menuOpen) widget.state.leaveAccountPanel();
    setState(() => _gridOpen = _menuOpen = false);
  }

  /// Narrow Back: the grid or the menu first, then the previous place on the
  /// stack (a page, an item, an Inbox detail), then Home. False when nothing
  /// is left to close (the app may be left).
  bool _back() {
    final state = widget.state;
    if (_gridOpen || _menuOpen) {
      _closeOverlays();
    } else if (state.navBack()) {
      // Back to the place this one was reached from.
    } else if (!state.atHomePlace) {
      state.showMyWork();
    } else {
      return false;
    }
    return true;
  }

  /// Shows [t] (null: Home) and closes the menu and the grid.
  void _show(DocTab? t) {
    _closeOverlays();
    // Home from the detail leaves the detail (activateTab(null) is a no-op
    // on a page).
    if (t == null && widget.state.shownInboxDetail != null) {
      widget.state.showMyWork();
      return;
    }
    widget.state.activateTab(t);
  }

  bool get _dockOpen => !widget.state.sidebarCollapsed;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopVisibility();
    widget.state.syncScheduler.dispose();
    widget.state.onNotSaved = null;
    widget.state.onBoardUndo = null;
    _undoTimer?.cancel();
    widget.state.openMenu = null;
    _dock.dispose();
    _peek.dispose();
    super.dispose();
  }

  /// Drives [c] to open or shut: animated, or at once when [animate] is off.
  void _drive(AnimationController c, bool open, Tokens t, bool animate) {
    c.duration = animate ? t.motion.medium : Duration.zero;
    if (!animate) {
      c.value = open ? 1 : 0;
    } else if (open && !c.isForwardOrCompleted) {
      c.forward();
    } else if (!open && c.status != AnimationStatus.reverse && c.value > 0) {
      c.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => LayoutBuilder(
        builder: (context, c) {
          final t = tokensOf(context);
          final wide = c.maxWidth >= Tokens.wideBreakpoint;
          final split = c.maxWidth >= Tokens.splitBreakpoint;
          // Only the wide header row has the expand button, so below it a
          // collapsed peek shows again.
          final collapsedPeek = wide && state.hasPeek && state.peekCollapsed;
          final hasDetail = state.hasPeek && !collapsedPeek;
          final animate = !motionOff(context);
          if (state.peekUid != null) _heldPeek = state.peekUid;
          // Crossing the wide breakpoint jumps; only a toggle slides.
          final crossed = _wasWide != null && _wasWide != wide;
          _wasWide = wide;
          // Growing to wide closes a menu or Space sheet left open.
          if (crossed && wide) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            });
          }
          _drive(_dock, wide && _dockOpen, t, animate && wide && !crossed);
          _drive(_peek, hasDetail, t, animate && split);
          return AnimatedBuilder(
            animation: Listenable.merge([_dock, _peek]),
            builder: (context, _) => _layout(
              context,
              c,
              wide: wide,
              split: split,
              collapsedPeek: collapsedPeek,
              hasDetail: hasDetail,
            ),
          );
        },
      ),
    );
  }

  Widget _layout(
    BuildContext context,
    BoxConstraints c, {
    required bool wide,
    required bool split,
    required bool collapsedPeek,
    required bool hasDetail,
  }) {
    final state = widget.state;
    final t = tokensOf(context);
    final curve = t.motion.curve;
    final dockF = curve.transform(_dock.value);
    final peekF = split ? curve.transform(_peek.value) : 1.0;
    // The peek pane stays while it slides shut, with its last note.
    final showDetail = split ? (hasDetail || _peek.value > 0) : hasDetail;
    final showDock = wide && (_dockOpen || _dock.value > 0);
    // Once the slide-out is over the held note is let go.
    if (!hasDetail && _peek.value == 0) _heldPeek = null;
    final peekUid = state.peekUid ?? _heldPeek;
    final mainNote = state.mainItemUid;
    // Narrow has no peek: an item peeked before (on a wide window) opens
    // full screen.
    if (!wide && state.hasPeek) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.state.narrow) widget.state.promote();
      });
    }
    if (wide) {
      _menuOpen = _gridOpen = false;
      if (state.inboxDetailUid != null) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => widget.state.closeInboxDetail(),
        );
      }
    }
    final mirror = state.layoutSide == LayoutSide.end;
    state.nav.setLayout(
      // The phone's rail is the drawer's strip: an area only while it is open.
      rail: wide || _menuOpen,
      panel: (wide && _dockOpen) || _menuOpen,
      // Narrow: the page is covered by the grid; the menu is a drawer over it
      // (panels fill the body, so the page is hidden then, but stays mounted).
      main: wide ? (split || !hasDetail) : !_gridOpen,
      peek: hasDetail,
      mirror: mirror,
    );

    // With no workspace only Home is shown; every other place is the
    // create-a-workspace state.
    Widget mainBody() => state.noWorkspace && !state.showsMyWork
        ? FirstRunView(state: state)
        : state.mainProjectUid != null
        // A project's page is its own tab.
        ? ProjectOverviewPage(state: state)
        : mainNote != null
        ? DetailView(
            key: const Key('main-note'),
            state: state,
            uid: mainNote,
            // Below wide there is no strip: Back returns home.
            onClose: () => state.activateTab(null),
            full: wide,
          )
        : Column(
            children: [
              // Narrow: the thin row above the content carries what the pill
              // cannot: a saved view's name.
              if (!wide && state.activeTab != null) NarrowCrumbs(state: state),
              if (state.activeTab != null && state.mainProjectUid == null)
                ScopeText(state: state),
              // Phone: the Board/List switch is not in the top bar (one
              // icon there); it sits here, full width, on a view tab.
              if (!wide &&
                  state.activeTab != null &&
                  state.mainProjectUid == null)
                Padding(
                  padding: EdgeInsets.all(t.space.cardPadding),
                  child: Segmented<ViewMode>(
                    key: const Key('view-switch'),
                    fullWidth: true,
                    value: state.view,
                    onChanged: state.setView,
                    segments: const [
                      Segment(ViewMode.board, 'Board', 'view-switch-board'),
                      Segment(ViewMode.list, 'List', 'view-switch-list'),
                    ],
                  ),
                ),
              // Phone: Home's and a workspace page's view switcher sits under
              // the title, full width (wide: centred in the header row).
              if (!wide && state.showsMyWork)
                PageSwitcherRow(
                  child: MyWorkSwitcher(state: state, fullWidth: true),
                )
              else if (!wide && state.showsWorkspaceSwitcher)
                PageSwitcherRow(
                  child: WorkspacePageSwitcher(state: state, fullWidth: true),
                ),
              if (state.activeTab == null)
                Expanded(
                  child: switch (state.workspacePage) {
                    null || WorkspacePage.myWork => switch (state.myWorkTab) {
                      MyWorkTab.tasks => TasksView(
                        key: ValueKey('me-tasks-${state.myIssuesKey}'),
                        state: state,
                        scope: TasksScope.me,
                      ),
                      // Narrow: a tapped item takes the page's place, inside
                      // the chrome; Back returns to the list.
                      MyWorkTab.inbox =>
                        !wide && state.shownInboxDetail != null
                            ? InboxDetailPage(
                                key: ValueKey(
                                  'inbox-detail-${state.inboxDetailUid}',
                                ),
                                state: state,
                                uid: state.inboxDetailUid!,
                              )
                            : WorkspaceInboxPage(
                                key: ValueKey(
                                  'ws-inbox-${state.currentSpaceId}',
                                ),
                                state: state,
                              ),
                      MyWorkTab.calendar => HomeCalendarPage(state: state),
                      MyWorkTab.today => HomePage(state: state),
                    },
                    WorkspacePage.overview => WorkspaceOverviewPage(
                      state: state,
                    ),
                    WorkspacePage.tasks => TasksView(
                      // A workspace switch starts the page's filter over.
                      key: ValueKey('ws-tasks-${state.currentSpaceId}'),
                      state: state,
                      scope: TasksScope.workspace,
                    ),
                    WorkspacePage.calendar => WorkspaceCalendarPage(
                      key: ValueKey('ws-calendar-${state.currentSpaceId}'),
                      state: state,
                    ),
                  },
                )
              else
                Expanded(
                  child: state.view == ViewMode.board
                      ? BoardView(state: state)
                      : NoteListView(state: state),
                ),
            ],
          );

    Widget main() =>
        AreaMark(nav: state.nav, area: NavArea.main, child: mainBody());

    Widget peekView({bool header = false}) => AreaMark(
      nav: state.nav,
      area: NavArea.peek,
      child: PeekFocusScope(
        child: DetailView(
          key: const Key('peek-view'),
          state: state,
          uid: peekUid!,
          onClose: () => state.guarded(() => state.select(null)),
          inHeader: header,
          area: NavArea.peek,
        ),
      ),
    );

    // A main note tab is a full page: no search or view switch.
    // Where the peeked note replaces the main area it brings its own
    // toolbar row, level with the side panel's header.
    final showTopBar = !(wide && (mainNote != null || (hasDetail && !split)));
    final Widget body;
    if (split) {
      body = LayoutBuilder(
        builder: (context, bc) {
          final z = t.sizes;
          final hi = detailMaxFor(t, bc.maxWidth);
          final full = detailWidthFor(t, state, bc.maxWidth);
          final divider = Container(
            width: t.borders.hairline,
            color: t.panelBorder,
          );
          final detail = !showDetail
              ? const SizedBox.shrink()
              : _Slide(
                  key: const Key('detail-pane'),
                  width: full * peekF,
                  full: full,
                  mirror: mirror,
                  outerStart: false,
                  child: SizedBox(
                    width: full,
                    child: Stack(
                      children: [
                        // While sliding out the held note is inert: it may
                        // be live elsewhere (promoted to the main area).
                        IgnorePointer(
                          ignoring: !hasDetail,
                          child: ExcludeFocus(
                            excluding: !hasDetail,
                            child: ExcludeSemantics(
                              excluding: !hasDetail,
                              child: peekView(header: true),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          bottom: 0,
                          left: mirror ? null : 0,
                          right: mirror ? 0 : null,
                          child: PaneResizeHandle(
                            key: const Key('detail-handle'),
                            width: full,
                            min: z.detailMin,
                            max: hi,
                            grow: mirror ? 1 : -1,
                            onResize: (w) =>
                                state.setDetailWidth(w, save: false),
                            onEnd: () =>
                                state.setDetailWidth(state.detailWidth),
                            onReset: () => state.setDetailWidth(null),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
          // The top bar belongs to the main section: the peek is its own
          // pane, full height beside it.
          final mainColumn = Column(
            children: [
              if (showTopBar)
                TopBar(state: state, showMenu: !wide, menuOpen: _menuOpen),
              Expanded(
                child: PromoteTarget(state: state, child: main()),
              ),
            ],
          );
          return Row(
            children: [
              if (mirror && showDetail) ...[detail, divider],
              Expanded(child: mainColumn),
              if (!mirror && showDetail) ...[divider, detail],
            ],
          );
        },
      );
    } else if (!wide) {
      body = main();
    } else if (hasDetail) {
      // Wide but not split: the peeked note replaces the main area;
      // Promote and Collapse are on the header's peek tab.
      body = peekView(header: wide);
    } else {
      body = main();
    }

    final narrowBar = !wide && !state.noSpace;
    Widget content = FScaffold(
      childPad: false,
      header: split || !showTopBar
          ? null
          : TopBar(state: state, showMenu: !wide, menuOpen: _menuOpen),
      footer: narrowBar
          ? MobileBar(
              state: state,
              menuOpen: _menuOpen,
              onMenu: () {
                if (_menuOpen) return _closeOverlays();
                setState(() {
                  _gridOpen = false;
                  _menuOpen = true;
                });
              },
              // Enabled wherever [_back] has somewhere to go (the same test as
              // the system Back's PopScope below).
              canBack:
                  _gridOpen ||
                  _menuOpen ||
                  state.canNavBack ||
                  state.activeTab != null ||
                  !state.atHomePlace,
              onBack: _back,
              onSearch: () => showCommandPalette(context, state),
              onGrid: () {
                // A live selection's bar would float over the grid.
                state.bulk.clear();
                setState(() => _gridOpen = true);
              },
              onHome: () {
                // Home means the global Home from anywhere, starting fresh: a
                // leftover search goes and the grid or menu closes with it.
                _closeOverlays();
                unawaited(state.goHome());
              },
            )
          : null,
      // Narrow: the side menu and the edge strip live in the body, so the top
      // bar and the bottom bar stay visible and usable.
      child: narrowBar
          ? Stack(
              children: [
                Positioned.fill(
                  child: ExcludeFocus(
                    excluding: _menuOpen || _gridOpen,
                    child: ExcludeSemantics(
                      excluding: _menuOpen || _gridOpen,
                      child: body,
                    ),
                  ),
                ),
                if (!_menuOpen && !_gridOpen) ...[
                  // On every screen (an item in edit mode too), except while
                  // the keyboard is up.
                  if (!hasDetail &&
                      MediaQuery.viewInsetsOf(context).bottom == 0)
                    Positioned(
                      right: t.space.lg,
                      bottom: t.space.lg,
                      child: AddFab(state: state),
                    ),
                  // The left edge: a short drag or a fling from it opens the
                  // side menu. The horizontal recogniser leaves taps and
                  // vertical scrolls to what is underneath.
                  // It starts past the system back gesture inset, so Android's
                  // back swipe keeps the very edge. Over a task row the strip
                  // wins the drag (it is the upper layer and claims first), so a
                  // swipe from inside it opens the menu and one starting further
                  // right completes the task.
                  Positioned(
                    left: MediaQuery.systemGestureInsetsOf(context).left,
                    top: 0,
                    bottom: 0,
                    width: t.sizes.edgeSwipe,
                    child: GestureDetector(
                      key: const Key('menu-edge'),
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: (_) => _edgeDx = 0,
                      onHorizontalDragUpdate: (d) {
                        _edgeDx += d.primaryDelta ?? 0;
                        if (_edgeDx > 16) setState(() => _menuOpen = true);
                      },
                      onHorizontalDragEnd: (d) {
                        if (!_menuOpen && (d.primaryVelocity ?? 0) > 250) {
                          setState(() => _menuOpen = true);
                        }
                      },
                    ),
                  ),
                ],
                // The grid fills the body too: the bars stay.
                if (_gridOpen)
                  Positioned.fill(
                    child: OpenItemsGrid(
                      state: state,
                      onDone: () => setState(() => _gridOpen = false),
                      onOpen: _show,
                      host: context,
                    ),
                  ),
                if (_menuOpen)
                  Positioned.fill(
                    child: SlideFade(
                      from: AxisDirection.left,
                      child: SideMenuPage(
                        state: state,
                        onClose: _closeOverlays,
                      ),
                    ),
                  ),
              ],
            )
          : body,
    );
    // The bar floats inside the content pane (so beside a docked panel, not
    // over it), with the page's own inset: it lines up with the list under it.
    content = BulkBarHost(state: state, child: content);
    if (showDock) {
      // Docked beside the content, on the side facing it: left of it
      // normally, right of it when the rail is on the right.
      final full = sidebarWidthOf(context, state);
      final dock = _Slide(
        key: const Key('dock-pane'),
        width: full * dockF,
        full: full,
        mirror: mirror,
        outerStart: true,
        child: IconTheme(
          data: context.theme.style.iconStyle,
          child: DockedSidebar(state: state),
        ),
      );
      content = Row(
        children: [
          if (!mirror) dock,
          Expanded(child: content),
          if (mirror) dock,
        ],
      );
    }

    // The header row, over the panel: the tab strip above the main
    // content, the peek's tab above the peek pane, the side panel's
    // width left empty.
    Widget header(BuildContext context, double panelWidth) {
      final dockW = showDock ? sidebarWidthOf(context, state) * dockF : 0.0;
      final contentW = panelWidth - dockW;
      // Beside the list the tab spans the pane; where the note replaces
      // the list (not split) it is a compact tab at the end of the row.
      final detailFull = showDetail
          ? (split
                ? detailWidthFor(t, state, contentW)
                : t.sizes.detailTab.clamp(0.0, contentW))
          : null;
      final detailW = detailFull == null ? null : detailFull * peekF;
      // The peek has a divider (and the strip a neighbour) only when split.
      final peekBeside = split && detailW != null;
      // Clear of the panel's rounded corner where the strip starts at
      // the panel edge, else just the concave corner.
      final edgePad = t.radii.panel + t.radii.tab;
      // Global Home belongs to no workspace: no workspace tabs beside it.
      final strip = Expanded(
        child: state.showsGlobalHome
            ? const SizedBox.shrink()
            : PromoteTarget(
                state: state,
                child: TabStrip(
                  state: state,
                  // Beside a divider (the side panel or the peek) the home
                  // tab lines up with it; at the panel's corner it keeps the
                  // clearance for the rounded corner.
                  // With the rail on the left that is always a divider (the side
                  // panel's, or the collapsed rail's, whose panel corner is square).
                  flushStart: !mirror,
                  startPad: !mirror ? 0 : (peekBeside ? t.space.sm : edgePad),
                  endPad: !mirror && detailW != null && !peekBeside
                      ? t.radii.tab
                      : t.space.sm,
                ),
              ),
      );
      final detail = detailW == null
          ? (collapsedPeek
                ? PeekExpandButton(state: state, mirror: mirror)
                : null)
          : _Slide(
              width: detailW,
              full: detailFull!,
              mirror: mirror,
              outerStart: false,
              child: DetailHeader(
                state: state,
                width: detailFull,
                mirror: mirror,
              ),
            );
      // The Collapse control sits outside the pane, in the header row.
      final collapse = peekBeside
          ? _Slide(
              width: t.sizes.tabStrip * peekF,
              full: t.sizes.tabStrip,
              mirror: mirror,
              outerStart: false,
              child: PeekCollapseButton(state: state, mirror: mirror),
            )
          : null;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (mirror) ?detail else SizedBox(width: dockW),
          // Mirrored, the peek's divider column sits between the
          // peek header and the strip, so the home tab starts after it.
          if (mirror && peekBeside) SizedBox(width: t.borders.hairline),
          // The control is between the strip and the pane, on either side.
          if (mirror) ?collapse,
          strip,
          if (!mirror) ?collapse,
          if (mirror) SizedBox(width: dockW) else ?detail,
        ],
      );
    }

    final panel = content;
    // One standing notice for the whole shell, above the panes: a session that
    // cannot save says so once, instead of the user finding out when an edit
    // does not come back. It sits outside the pane, because on a phone the
    // selection bar floats over the pane's top and would cover it exactly while
    // the user edits in bulk.
    final storage = state.storageStatus;
    final shellContent = storage == StorageStatus.ok
        ? panel
        : Column(
            children: [
              NoticeBar(
                key: const Key('storage-notice'),
                message: storageNotice(storage),
              ),
              Expanded(child: panel),
            ],
          );
    return _LeaveGuard(
      state: state,
      child: PopScope(
        // Narrow Back: the grid or menu, then an open item or view, then
        // Home; only from Home does it leave the app.
        canPop:
            wide ||
            !(_gridOpen || _menuOpen || state.canNavBack || !state.atHomePlace),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: SafeArea(
          child: wide
              ? CallbackShortcuts(
                  bindings: {
                    const SingleActivator(
                      LogicalKeyboardKey.keyW,
                      control: true,
                    ): state.closeActiveTab,
                    const SingleActivator(LogicalKeyboardKey.keyW, meta: true):
                        state.closeActiveTab,
                  },
                  // Focus so the shortcuts work before anything is clicked.
                  child: Focus(
                    focusNode: state.nav.node,
                    autofocus: true,
                    child: ShellFrame(
                      state: state,
                      showRail: true,
                      header: header,
                      child: shellContent,
                    ),
                  ),
                )
              // Focus so Ctrl/Cmd+K works before anything is clicked.
              : Focus(
                  focusNode: state.nav.node,
                  autofocus: true,
                  child: ShellFrame(
                    state: state,
                    showRail: false,
                    child: shellContent,
                  ),
                ),
        ),
      ),
    );
  }
}

/// The widest the detail pane may be beside a main area [content] wide (the
/// list keeps its least width).
double detailMaxFor(Tokens t, double content) => math.max(
  t.sizes.detailMin,
  math.min(t.sizes.detailMax, content - t.sizes.listMin),
);

/// The detail pane's width in a main area [content] wide: the dragged width
/// (or the default) within the limits.
double detailWidthFor(Tokens t, AppState state, double content) =>
    (state.detailWidth ?? t.sizes.detail).clamp(
      t.sizes.detailMin,
      detailMaxFor(t, content),
    );

/// Registers the dialog asked when leaving a note with unsaved edits.
class _LeaveGuard extends StatefulWidget {
  const _LeaveGuard({required this.state, required this.child});
  final AppState state;
  final Widget child;

  @override
  State<_LeaveGuard> createState() => _LeaveGuardState();
}

class _LeaveGuardState extends State<_LeaveGuard> {
  @override
  void initState() {
    super.initState();
    widget.state.leaveGuard = _ask;
  }

  @override
  void dispose() {
    if (widget.state.leaveGuard == _ask) widget.state.leaveGuard = null;
    super.dispose();
  }

  Future<DraftChoice> _ask() async =>
      await showAppDialog<DraftChoice>(
        context,
        destructive: true,
        title: 'Unsaved changes',
        content: const Text('This note has edits that are not saved yet.'),
        actions: [
          const CancelButton(label: 'Keep editing'),
          FButton(
            key: const Key('leave-discard'),
            variant: FButtonVariant.outline,
            mainAxisSize: MainAxisSize.min,
            onPress: () => Navigator.of(context).pop(DraftChoice.discard),
            child: const Text('Discard'),
          ),
          ActionButton(
            'Save',
            key: const Key('leave-save'),
            destructive: false,
            onPress: (ctx) => Navigator.of(ctx).pop(DraftChoice.save),
          ),
        ],
      ) ??
      DraftChoice.keep;

  @override
  Widget build(BuildContext context) => widget.child;
}

class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.state,
    required this.showMenu,
    this.menuOpen = false,
  });
  final AppState state;

  /// The narrow layout: the logo left, the title centred.
  final bool showMenu;

  /// Narrow, menu open: the bar keeps the Space's name; closed, it names the
  /// page the main area shows.
  final bool menuOpen;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return LayoutBuilder(
      builder: (context, c) => _bar(context, t, c.maxWidth < t.sizes.narrowBar),
    );
  }

  /// Narrow: one pill in both states. The menu open shows the Space's icon
  /// and name; closed, the page's icon (the tab strip's) and title.
  Widget _title() {
    if (menuOpen) {
      return SpaceChipHost(
        state: state,
        builder: (_, open) => TopTabPill(
          icon: spacesIcon,
          label: state.currentSpaceName ?? workspacesLabel,
          labelKey: const Key('scope-pill-space'),
          onPress: open,
        ),
      );
    }
    final tab = state.activeTab;
    final page = state.workspacePage;
    return SpaceChipHost(
      state: state,
      builder: (_, open) => TopTabPill(
        icon: tab == null
            ? (page == null ? homeTabIconOf(state) : workspacePageIcon(page))
            : tabStripIcon(state, tab),
        // An item page shows its title once, in the page's own header: the
        // pill names the workspace then.
        label: tab == null && page != null
            ? workspacePageLabel(page)
            : state.mainIsPage && state.mainProjectUid == null
            ? state.currentSpaceName ?? workspacesLabel
            : state.mainPageTitle,
        onPress: open,
      ),
    );
  }

  Widget _bar(BuildContext context, Tokens t, bool narrow) {
    final home = !state.mainIsPage;
    final board = state.view == ViewMode.board;
    Widget toggle(String label, ViewMode mode) => touchBox(
      context,
      FButton(
        variant: state.view == mode
            ? FButtonVariant.secondary
            : FButtonVariant.outline,
        size: FButtonSizeVariant.xs,
        mainAxisSize: MainAxisSize.min,
        selected: state.view == mode,
        onPress: () => state.setView(mode),
        child: Text(label),
      ),
    );
    // Per-view controls: the Board/List switch on a view tab.
    final Widget viewControl =
        state.activeTab == null ||
            state.mainProjectUid != null ||
            (showMenu && state.mainIsPage)
        ? const SizedBox.shrink()
        : !narrow
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              toggle('Board', ViewMode.board),
              SizedBox(width: t.space.xs),
              toggle('List', ViewMode.list),
            ],
          )
        : IconAction(
            compact: true,
            tooltip: board ? 'Show list' : 'Show board',
            icon: board ? FLucideIcons.list : FLucideIcons.squareKanban,
            onPress: () =>
                state.setView(board ? ViewMode.list : ViewMode.board),
          );
    // Sync or reload in progress: the icon turns.
    final refresh = IconAction(
      compact: true,
      tooltip: 'Reload',
      icon: FLucideIcons.refreshCw,
      spinning: state.syncing || state.loading,
      onPress: state.load,
    );
    if (!showMenu) {
      final projectUid = state.mainProjectUid;
      return PageHeaderRow(
        key: const Key('top-bar'),
        // Home, a workspace page, a saved view or a project names the page;
        // a project also shows its avatar before the name.
        title: state.activeTab == null
            ? (state.workspacePage == null
                  ? homeLabel
                  : workspacePageLabel(state.workspacePage!))
            : state.mainPageTitle,
        look: state.activeTab != null && projectUid != null
            ? state.projectLookOf(projectUid)
            : null,
        avatarKey: const Key('page-title-avatar'),
        alignToPage: state.activeTab == null || projectUid != null,
        // The page's view switcher is centred in the row.
        switcherFirst: true,
        textKey: const Key('page-title'),
        switcher: state.activeTab != null && projectUid != null
            ? () => ProjectTabSwitcher(state: state, projectUid: projectUid)
            : state.showsMyWork
            ? () => MyWorkSwitcher(state: state)
            : state.showsWorkspaceSwitcher
            ? () => WorkspacePageSwitcher(state: state)
            : null,
        actions: [
          viewControl,
          // A workspace page's ⋯ is the workspace's menu, as in the panel
          // header and on its rail avatar.
          if (state.activeTab == null &&
              state.workspacePage != null &&
              state.catalog?.currentInfo != null)
            WorkspaceMenuButton(
              state: state,
              space: state.catalog!.currentInfo!,
            ),
          // Menu first: Columns and refresh keep their place whether or not
          // a folder is open.
          if (home && state.activeTab != null) ScopeActions(state: state),
          if (state.mainProjectUid != null &&
              state.projectTab(state.mainProjectUid!) == ProjectTab.board)
            HomeColumnsToggle(state: state),
          refresh,
        ],
      );
    }
    // The logo and the reload sit in rail-wide, rail-coloured slots at the
    // bar's two ends, so the logo is over the rail's column (the side menu's
    // strip) and the bar reads as one with it.
    return ColoredBox(
      color: t.frame,
      child: PaneHeaderRow(
        key: const Key('top-bar'),
        startPad: 0,
        endPad: 0,
        children: [
          // Narrow: the plain app logo (the menu toggle is in the bottom bar).
          Container(
            key: const Key('top-logo'),
            width: t.sizes.rail,
            height: t.sizes.paneHeader,
            // The rule under the bar runs on under the slot. It is drawn over
            // the slot, not inside it, so the button keeps its full 44dp box.
            decoration: BoxDecoration(color: t.frame),
            foregroundDecoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: t.divider, width: t.borders.hairline),
              ),
            ),
            alignment: Alignment.center,
            child: Center(
              // Always the logo: Back is the bottom bar's alone.
              child: LogoMark(extent: t.icons.lg),
            ),
          ),
          Expanded(child: _title()),
          // One icon on the right: the Space is named by the switcher sheet
          // and search is in the bottom bar. The slots at both ends are the
          // same width, so the pill is centred on the bar itself.
          Container(
            width: t.sizes.rail,
            height: t.sizes.paneHeader,
            // The rule under the bar runs on under the slot. It is drawn over
            // the slot, not inside it, so the button keeps its full 44dp box.
            decoration: BoxDecoration(color: t.frame),
            foregroundDecoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: t.divider, width: t.borders.hairline),
              ),
            ),
            alignment: Alignment.center,
            child: refresh,
          ),
        ],
      ),
    );
  }
}
