import 'hairline.dart';

import 'dart:ui' show PlatformDispatcher;

import 'package:davdart/davdart.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryButton, kTouchSlop;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/calendar_list_rules.dart';
import '../state/key_nav.dart';
import '../state/event_rules.dart';
import '../state/home_calendar_rules.dart';
import '../state/tag_rules.dart';
import '../theme/tokens.dart';
import 'agenda_card.dart';
import 'calendar_lanes.dart';
import 'calendar_timegrid.dart';
import 'card_box.dart';
import 'chips.dart';
import 'day_card.dart';
import 'empty_state.dart';
import 'list_page_parts.dart';
import 'menu_button.dart';
import 'page_layout.dart';
import 'segmented.dart';
import 'event_menu.dart';
import 'grid.dart';
import 'add_type_button.dart';
import 'parts.dart';
import 'task_menu.dart';
import 'task_parts.dart';
import 'motion.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

// Regions whose week starts on Sunday (CLDR firstDay); everywhere else
// Monday.
const _sundayFirst = {
  'US',
  'CA',
  'MX',
  'BR',
  'JP',
  'IL',
  'IN',
  'PH',
  'TH',
  'TW',
  'KR',
  'ZA',
  'AR',
  'CO',
  'PE',
  'VE',
  'GT',
  'HN',
  'NI',
  'PA',
  'PR',
  'SV',
  'DO',
  'HK',
  'ID',
  'SA',
};

/// The first weekday of the week (1 = Monday .. 7 = Sunday) from the locale's
/// region (the app's Localizations, else the device's); Monday when unknown.
int firstWeekday(BuildContext context) {
  final locale =
      Localizations.maybeLocaleOf(context) ??
      PlatformDispatcher.instance.locale;
  return _sundayFirst.contains(locale.countryCode)
      ? DateTime.sunday
      : DateTime.monday;
}

/// One item of a wide day cell's chip list: what to show, its kind and when
/// it starts, so all-day items lead and the rest follow in start order.
typedef _CellItem = ({
  String title,
  bool event,
  DateTime start,
  bool allDay,
  String uid,
});

/// `y-m-d`, the id a day's widget keys end with.
String _id(DateTime d) => '${d.year}-${d.month}-${d.day}';

/// The first day [o] covers, and the last one it covers, as UTC midnights:
/// an all-day event's end is exclusive, so its last day is the end minus a
/// second (as bucketByDay counts it).
DateTime _firstDay(EventOccurrence o) =>
    DateTime.utc(o.start.year, o.start.month, o.start.day);

DateTime _lastDay(EventOccurrence o) {
  final end = o.end.isAfter(o.start)
      ? o.end.subtract(const Duration(seconds: 1))
      : o.start;
  return DateTime.utc(end.year, end.month, end.day);
}

/// True when [o] covers more than one day, so it is drawn as a bar across the
/// cells rather than as a chip on each of them.
bool _multiDay(EventOccurrence o) => _lastDay(o).isAfter(_firstDay(o));

/// Chip order in a day cell: all-day items first, then by start time, an
/// event before a task that starts at the same moment.
int _byWhen(_CellItem a, _CellItem b) {
  if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
  final byStart = a.start.compareTo(b.start);
  if (byStart != 0) return byStart;
  if (a.event != b.event) return a.event ? -1 : 1;
  return 0;
}

/// The one calendar: a month grid and the selected day's items, with a way to
/// add an event or a task on that day. The picked day is the card under the
/// grid at every width: Home keeps it in [AppState.homeDay], the workspace's
/// Calendar page in its own state.
///
/// [whole] picks the source: the workspace's Calendar page shows every event
/// and task of the workspace. Otherwise (Home) the individual's loose items
/// only, filtered by [AppState.isMine] and [AppState.inProjectsLayer]. A
/// Space without events or tasks ([AppState.supportsEvents],
/// [AppState.supportsTasks]) hides that kind.
///
/// Days come from the core model (bucketByDay over the viewer zone); the
/// selected day and the visible month are this view's own state, so Home and
/// the workspace page keep theirs, and both start on today.
///
/// Not built yet, deliberately: event status (tentative/confirmed), overlap
/// marking and the week/timeline views. The day list is where a status mark
/// would go.
class CalendarView extends StatefulWidget {
  const CalendarView({
    super.key,
    required this.state,
    this.whole = false,
    this.feed,
    this.now,
    this.clock,
  });

  final AppState state;

  /// The workspace's Calendar page (true): every event and task of the
  /// workspace, projects included, with its own picked day. False is Home's
  /// (loose items only).
  final bool whole;

  /// Home's Calendar tab: the items of every workspace (see
  /// [AppState.homeCalendarFeed]) instead of the open Space's own, each in its
  /// workspace's colour and opened in its workspace. Nothing is created from
  /// here: a new item needs a workspace, and no picker for one exists.
  final HomeCalendarFeed? feed;

  /// Clock override for tests.
  final DateTime? now;

  /// A live clock override for tests that move time; wins over [now].
  final DateTime Function()? clock;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  AppState get state => widget.state;

  /// The picked day (a plain UTC-flagged date); null shows today. The workspace's
  /// Calendar keeps its own here; Home's is [AppState.homeDay], the day its
  /// card under the grid shows.
  DateTime? _selected;

  /// Any day inside the shown period (the first of the month on the Month
  /// path); null follows the selection. The month, week or year shown is
  /// derived from it, never stored.
  DateTime? _anchor;

  /// Where the scale is remembered: 'workspace', or 'home'.
  String get _place => widget.whole ? 'workspace' : 'home';

  /// True when the view keeps its own picked day (the workspace's) rather than
  /// Home's shared one.
  bool get _own => widget.whole;

  /// The shown scale, remembered per Space and place in [AppState] so it
  /// survives leaving the calendar; Month is the default.
  CalendarScale get _scale => state.calendarScale(_place);
  set _scale(CalendarScale v) => state.setCalendarScale(_place, v);

  /// A drag across the wide grid: the day it started on, where it started and
  /// the day it has reached (null until the pointer has moved far enough to
  /// mean a range rather than a press).
  DateTime? _dragFrom, _dragTo;
  Offset? _dragAt;

  /// Home's last seen picked day, to drop the shown month when a Space switch
  /// clears the pick.
  DateTime? _lastHome;

  /// The time grid's own scroll, so the timed area never fights the page's.
  final _timeScroll = ScrollController();

  /// The view's own toolbar search (the Calendar's) and
  /// its Filter; a project switch or a tab change starts them over, as it
  /// starts the picked day over.
  final _search = TextEditingController();
  var _filter = const CalendarFilter();

  /// Redraws the now line each minute while a time scale is shown.
  Timer? _tick;

  /// The scale and first day the time grid last scrolled for (null off a time
  /// scale); a new range scrolls again.
  String? _timeKey;

  /// A drag on the Week or Day grid: the day it started on, the slot it
  /// started on and the one it has reached, in minutes (null until the pointer
  /// has moved far enough to mean a range rather than a press).
  DateTime? _slotDay;
  int? _slotFrom, _slotTo;
  Offset? _slotAt;

  /// Where a finger went down on the wide time grid; null once it moved
  /// (a scroll) or when it landed on a block.
  Offset? _touchAt;

  @override
  void initState() {
    super.initState();
    // Home's picked day and filter outlive a trip to another page (they are
    // the Space's), so the grid comes back as it was left.
    if (!_own) {
      _filter = state.homeCalendarFilter.copyWith(projects: const {});
      _search.text = _filter.query;
    }
  }

  @override
  void dispose() {
    if (_own) state.releaseOwnCalendarDay(this);
    _tick?.cancel();
    _timeScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  DateTime _clock() => widget.clock?.call() ?? widget.now ?? DateTime.now();

  /// The colour of the project [uid] belongs to, or null outside any project
  /// (a loose item keeps the calendar's neutral tone). The one read of the
  /// project colour: every bar, chip, block, marker and dot goes through it.
  PaletteColour? _projectColour(Tokens t, String uid) => widget.feed == null
      ? projectColourOf(state, t, uid)
      : feedColourOf(state, widget.feed!, t, uid);

  /// The colour of a bucket's first event (or first task): what a narrow
  /// cell's one dot per kind stands for; null for the neutral kind tone.
  PaletteColour? _bucketColour(Tokens t, DayBucket? b, {required bool event}) {
    final events = b?.events ?? const <EventOccurrence>[];
    final tasks = b?.tasks ?? const <TaskOccurrence>[];
    final uid = event
        ? (events.isEmpty ? null : events.first.event.uid)
        : (tasks.isEmpty ? null : tasks.first.task.uid);
    return uid == null ? null : _projectColour(t, uid);
  }

  DateTime _wallToday() => wallDay(wallNow(_clock()));

  static DateTime _monthOf(DateTime d) => DateTime.utc(d.year, d.month);

  /// Sets the toolbar's search and Filter. On Home it is the Space's too, so
  /// a trip to another page leaves the grid as it was.
  void _applyFilter(CalendarFilter f) {
    setState(() => _filter = f);
    if (!_own) state.setHomeCalendarFilter(f.copyWith(projects: const {}));
  }

  /// The project an item is filed under, for the Project filter (the same
  /// index the entry colours read). Home's feed spans Spaces and has no
  /// project filter, so it gets null.
  String? _projectUidOf(String uid) =>
      widget.feed == null ? state.projectIndex.projectOf(uid)?.uid : null;

  /// The events of the view's source (see [CalendarView.whole]), cut down to
  /// the toolbar's search and Filter: every surface below (the month, week,
  /// day and year grids, the bars, the picked day) reads these, so one filter
  /// reaches all of them.
  CalendarFilter get _feedFilter =>
      widget.feed == null ? _filter : _filter.copyWith(projects: const {});

  List<Event> _events() {
    final f = _feedFilter;
    return [
      for (final e in _sourceEvents())
        if (f.matchesEvent(e, projectUid: _projectUidOf(e.uid))) e,
    ];
  }

  List<Event> _sourceEvents() {
    if (widget.feed case final f?) return f.events;
    if (!state.supportsEvents) return const [];
    // A workspace's Calendar is the whole workspace, projects included.
    if (widget.whole) return state.events;
    return [
      for (final e in state.events)
        if (!state.inProjectsLayer(e.uid)) e,
    ];
  }

  /// The tasks of the view's source (closed ones are dropped by the bucket),
  /// under the same search and Filter as the events.
  List<Task> _tasks() {
    final f = _feedFilter;
    return [
      for (final t in _sourceTasks())
        if (f.matchesTask(t, projectUid: _projectUidOf(t.uid))) t,
    ];
  }

  List<Task> _sourceTasks() {
    if (widget.feed case final f?) return f.tasks;
    if (!state.supportsTasks) return const [];
    if (widget.whole) return state.tasks;
    return [
      for (final t in state.tasks)
        if (!state.inProjectsLayer(t.uid) && state.isMine(t)) t,
    ];
  }

  /// The multi-day items of the grid window `[from, to)`: every event
  /// occurrence that covers more than one day, clipped to the window and with
  /// the first and last day it covers, for the bar layer.
  List<CalendarSpan> _spans(DateTime from, DateTime to) {
    final last = to.subtract(const Duration(days: 1));
    final out = <CalendarSpan>[];
    for (final e in _events()) {
      for (final o in occurrencesBetween(e, from, to)) {
        if (o.isCancelled) continue;
        final first = _firstDay(o);
        final end = _lastDay(o);
        if (!end.isAfter(first)) continue;
        out.add(
          CalendarSpan(
            start: first.isBefore(from) ? from : first,
            end: end.isAfter(last) ? last : end,
            title: o.summary.isEmpty ? '(no title)' : o.summary,
            uid: e.uid,
            sortKey: '${e.uid}@${_id(first)}',
          ),
        );
      }
    }
    return out;
  }

  /// Picks [day]. The workspace's Calendar keeps it to itself (the card under its
  /// grid); Home's is the Space's picked day, shared with the page's agenda.
  void _select(DateTime day) {
    if (_own) {
      setState(() {
        _selected = day;
        state.publishOwnCalendarDay(this, day);
        _anchor = _scale == CalendarScale.month ? _monthOf(day) : day;
      });
      return;
    }
    state.setHomeDay(day);
    setState(
      () => _anchor = _scale == CalendarScale.month ? _monthOf(day) : day,
    );
  }

  /// A press on a multi-day bar: picks [day] (the one under the pointer) and
  /// opens [uid], as pressing a chip's day and its row does.
  void _openBar(DateTime day, String uid) => _openItem(day, uid, event: true);

  /// A press on an item's chip: picks its day and opens that item (an event or
  /// a task), not just the day.
  void _openItem(DateTime day, String uid, {required bool event}) {
    _select(day);
    unawaited(state.clickItemIn(widget.feed?.spaceOf[uid], uid, event: event));
  }

  /// Whether a new event or task can start from the grid: the open
  /// workspace's own calendars only (Home's has no workspace to put it in).
  bool get _canEvent => widget.feed == null && state.eventsEditable;
  bool get _canTask => widget.feed == null && state.tasksEditable;

  /// Opens the new-task dialog with [day] as the due date, as the day card's
  /// own add-task button does.
  Future<void> _newTask(DateTime day) =>
      showNewTaskDialog(context, state, due: dueOfDay(day), personal: !_own);

  /// Opens the new-event dialog on [day] (an all-day event to [until], when a
  /// drag across the grid picked a range) and opens what it adds.
  Future<void> _newEvent(
    DateTime day, {
    DateTime? until,
    int? startMinute,
    int? endMinute,
  }) async {
    final uid = await showNewEventDialog(
      context,
      state,
      day: day,
      until: until,
      startMinute: startMinute,
      endMinute: endMinute,
      personal: !_own,
    );
    if (uid != null) await state.clickEvent(uid);
  }

  /// The day cell the pointer is over (wide layout): that cell's add button
  /// shows while the pointer is on it.
  DateTime? _hoverDay;

  /// The day whose add popover is open: its button stays put (and stays
  /// mounted) while the pointer is on the popover instead of the cell.
  String? _addOpenDay;

  /// The day under [at], in the grid starting on [start]: a column per
  /// weekday, a row per week.
  DateTime _dayAt(
    Offset at,
    DateTime start,
    int weeks,
    double cellWidth,
    double rowHeight,
  ) {
    final col = cellWidth <= 0 ? 0 : (at.dx / cellWidth).floor().clamp(0, 6);
    final row = rowHeight <= 0
        ? 0
        : (at.dy / rowHeight).floor().clamp(0, weeks - 1);
    return start.add(Duration(days: row * 7 + col));
  }

  /// The range a drag is showing, oldest first, or null when no drag is on.
  (DateTime, DateTime)? get _range {
    final from = _dragFrom, to = _dragTo;
    if (from == null || to == null) return null;
    return to.isBefore(from) ? (to, from) : (from, to);
  }

  /// Extends the range a drag is drawing: it starts once the pointer has moved
  /// horizontally past the slop (a vertical drag is a scroll), and stays on
  /// the row it started in.
  void _dragMove(Offset at, int Function(Offset) colOf) {
    final from = _dragFrom, origin = _dragAt;
    if (from == null || origin == null) return;
    final d = at - origin;
    final on = _dragTo != null;
    if (!on && (d.dx.abs() < kTouchSlop || d.dx.abs() <= d.dy.abs())) return;
    final steps = colOf(at) - colOf(origin);
    final to = steps == 0 ? null : from.add(Duration(days: steps));
    if (to == _dragTo) return;
    setState(() => _dragTo = to);
  }

  /// Ends a drag: a range opens the new-event dialog on it, an all-day event
  /// from its first day to its last. A press (no range) does nothing here;
  /// the day cell's own tap has already picked the day.
  Future<void> _dragUp({bool cancel = false}) async {
    final range = cancel ? null : _range;
    _dragAt = null;
    _dragFrom = null;
    if (_dragTo != null) setState(() => _dragTo = null);
    if (range == null || !mounted) return;
    final (from, to) = range;
    _select(from);
    await _newEvent(from, until: to);
  }

  /// The first day of the period [anchor] sits in, at [scale].
  DateTime _periodStart(CalendarScale scale, DateTime anchor, int first) =>
      switch (scale) {
        CalendarScale.day => anchor,
        CalendarScale.week => anchor.subtract(
          Duration(days: (anchor.weekday - first + 7) % 7),
        ),
        CalendarScale.month => DateTime.utc(anchor.year, anchor.month),
        CalendarScale.year => DateTime.utc(anchor.year),
      };

  /// The period one step from [anchor]: a day, 7 days, a month or a year
  /// ([dir] is 1 or -1).
  DateTime _stepped(CalendarScale scale, DateTime anchor, int dir) =>
      switch (scale) {
        CalendarScale.day => anchor.add(Duration(days: dir)),
        CalendarScale.week => anchor.add(Duration(days: 7 * dir)),
        CalendarScale.month => DateTime.utc(anchor.year, anchor.month + dir),
        CalendarScale.year => DateTime.utc(anchor.year + dir, anchor.month),
      };

  /// Shows the period [anchor] sits in and keeps the selection inside it:
  /// today when the period holds it, else its first day, so the picked day
  /// (the card under the grid) always targets a day that is on screen.
  void _showPeriod(DateTime anchor, DateTime today, int first) {
    final from = _periodStart(_scale, anchor, first);
    final to = _stepped(_scale, from, 1);
    final inside = !today.isBefore(from) && today.isBefore(to);
    final day = inside ? today : from;
    if (_own) {
      setState(() {
        _anchor = anchor;
        _selected = day;
        state.publishOwnCalendarDay(this, day);
      });
      return;
    }
    setState(() => _anchor = anchor);
    state.setHomeDay(day);
  }

  /// Switches to [scale], keeping the shown day in view: the picked day when
  /// the new period holds it is the anchor, so Day lands on the pick and
  /// Month on its month.
  /// Marks the month Year view scrolls to when it opens (the current one).
  final _yearReveal = GlobalKey();
  bool _revealYear = false;

  void _setScale(CalendarScale scale, DateTime selected) {
    setState(() {
      _revealYear = scale == CalendarScale.year;
      _scale = scale;
      _anchor = scale == CalendarScale.month ? _monthOf(selected) : selected;
    });
  }

  /// The toolbar title for the shown period.
  String _title(CalendarScale scale, DateTime from, DateTime to) {
    final m = monthName(from.month, full: true);
    switch (scale) {
      case CalendarScale.day:
        return '${weekdayName(from.weekday)} ${from.day} $m ${from.year}';
      case CalendarScale.week:
        final last = to.subtract(const Duration(days: 1));
        final lm = monthName(last.month);
        final fm = m.substring(0, 3);
        if (from.year != last.year) {
          return '${from.day} $fm ${from.year} - '
              '${last.day} $lm ${last.year}';
        }
        return from.month == last.month
            ? '${from.day} - ${last.day} $fm ${last.year}'
            : '${from.day} $fm - ${last.day} $lm ${last.year}';
      case CalendarScale.month:
        return '$m ${from.year}';
      case CalendarScale.year:
        return '${from.year}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // The calendar's surfaces are its own (a grid, a day card, the agenda),
    // so the keyboard's page list is empty here: the rows another page left
    // must not move over what is not on screen.
    state.nav.homeStacked = false;
    state.nav.homeColumns = const [];
    state.nav.publish(KeyNav.homeList, const []);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final clock = _clock();
        final today = wallDay(wallNow(clock));
        if (!_own) {
          if (state.homeDay == null && _lastHome != null) _anchor = null;
          _lastHome = state.homeDay;
        }
        final selected = (_own ? _selected : state.homeDay) ?? today;
        final month = _monthOf(_anchor ?? selected);
        final first = firstWeekday(context);
        final lead = (month.weekday - first + 7) % 7;
        final start = DateTime.utc(month.year, month.month, 1 - lead);
        final days = DateTime.utc(month.year, month.month + 1, 0).day;
        final weeks = ((lead + days) / 7).ceil();
        final end = start.add(Duration(days: weeks * 7));
        if (_scale != CalendarScale.day && _scale != CalendarScale.week) {
          _timeKey = null;
        }
        final year = _scale == CalendarScale.year;
        final timed =
            _scale == CalendarScale.day || _scale == CalendarScale.week;
        if (!timed) {
          _tick?.cancel();
          _tick = null;
        } else {
          _tick ??= Timer.periodic(const Duration(minutes: 1), (_) {
            if (mounted) setState(() {});
          });
        }
        final shown = _periodStart(_scale, _anchor ?? selected, first);
        final shownTo = _stepped(_scale, shown, 1);
        // The source under the view's own search and Filter, read once: the
        // month, week, day and year grids, the picked day and the agenda all
        // narrow together.
        final events = _events();
        final tasks = _tasks();
        final buckets = bucketByDay(
          events: events,
          tasks: tasks,
          from: year || timed ? shown : start,
          to: year || timed ? shownTo : end,
        );
        final bucket = buckets[selected];
        return LayoutBuilder(
          builder: (context, c) {
            // The grid splits 8:4 with the agenda, but only while its own
            // cell keeps the width a day cell needs for chips and bars
            // ([Tokens.stackBreakpoint] of the grid): under that the page is
            // one column and the agenda goes under the grid, so the month
            // never loses its entries to a narrow cell. The width is the
            // page's inside its padding, which is where the grid is laid out.
            final pagePad = pagePadding(context, fab: true);
            final contentWidth = c.maxWidth - pagePad.horizontal;
            final splitWidth = Grid12.columnsWidth(
              contentWidth,
              t.space.cardGap,
              Tokens.splitMainSpan,
            );
            final beside = splitWidth >= Tokens.stackBreakpoint;
            final gridWidth = beside ? splitWidth : contentWidth;
            final wide = gridWidth >= Tokens.stackBreakpoint;
            // Wide rows share the height the view leaves under its header, so
            // a six-week month fits an 800-high window instead of running
            // past its bottom edge; under the least row height the grid keeps
            // that height and this scroll view carries it, whole (the grid
            // and, for a project, the picked day under it).
            final rowHeight = wide
                ? t.calendarRowHeight(
                    viewport: c.maxHeight,
                    weeks: weeks,
                    bottomInset: fabInset(context),
                    // The toolbar stacks under the table breakpoint, so the
                    // grid's budget leaves its second row.
                    toolbarStacked: c.maxWidth < Tokens.tableBreakpoint,
                  )
                : t.sizes.touchTarget;
            final grid = _grid(
              context,
              t: t,
              month: month,
              start: start,
              weeks: weeks,
              first: first,
              today: today,
              selected: selected,
              buckets: buckets,
              wide: wide,
              // The switcher keeps the header row only while its labels fit
              // beside the title and the arrows; under that width its icons
              // stand in, at the same place.
              switcherIcons: gridWidth < Tokens.tableBreakpoint,
              rowHeight: rowHeight,
              viewport: c.maxHeight,
            );
            final list = _day(
              context,
              t: t,
              clock: clock,
              day: selected,
              bucket: bucket,
            );
            final agenda = AgendaCard(
              state: state,
              feed: widget.feed,
              events: events,
              tasks: tasks,
              now: clock,
            );
            final toolbar = _toolbar(
              context,
              wide: c.maxWidth >= Tokens.tableBreakpoint,
            );
            return SingleChildScrollView(
              key: const Key('calendar-view'),
              // The page roles, like every other page scroll: the view starts
              // its toolbar at the same gap under the page header as the list
              // pages and the Board, so switching pages does not move it.
              padding: pagePad,
              // The shared toolbar slot sits above the grid, as on the list
              // pages and the Board; the scale switcher and the period
              // arrows stay in the grid's own header.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  toolbar,
                  SizedBox(height: t.space.cardGap),
                  // The grid beside a right column wide (8:4): the picked
                  // day's card first, the agenda under it. Narrow, one column
                  // in the same order: the grid, the picked day, the agenda. The cells align to the top: a long agenda must
                  // not stretch the grid card past its own weeks.
                  Grid12(
                    key: const Key('calendar-columns'),
                    crossAxis: CrossAxisAlignment.start,
                    cells: beside
                        ? [
                            GridCell(span: Tokens.splitMainSpan, child: grid),
                            GridCell(
                              span: Tokens.splitSideSpan,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  list,
                                  SizedBox(height: t.space.cardGap),
                                  agenda,
                                ],
                              ),
                            ),
                          ]
                        : [
                            GridCell(
                              span: 12,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  grid,
                                  SizedBox(height: t.space.cardGap),
                                  list,
                                  SizedBox(height: t.space.cardGap),
                                  agenda,
                                ],
                              ),
                            ),
                          ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// The Calendar's toolbar: the shared [ListToolbar] slot with this view's
  /// own search (the target of `/`, see [ViewSearch]) and a Filter over what
  /// the calendar can narrow by: the kind of item and, outside a project
  /// scope, the project it is filed under.
  Widget _toolbar(BuildContext context, {required bool wide}) {
    final search = ViewSearch(
      key: const Key('cal-search'),
      nav: state.nav,
      field: (focus) => field(
        controller: _search,
        focusNode: focus,
        hint: 'Search the calendar',
        prefixIcon: FLucideIcons.search,
        onChange: (v) => _applyFilter(_filter.copyWith(query: v)),
      ),
    );
    // The tags the view's own items carry (an event's or a task's): the only
    // ones its filter can keep. Read before the filter, so the choices stay
    // put while one is picked.
    final tags = tagChoices([
      for (final e in _sourceEvents()) plainTags(e.categories),
      for (final t in _sourceTasks()) plainTags(t.categories),
    ]);
    final feed = widget.feed;
    final filter = ToolbarMenuButton(
      keyName: 'cal-filter',
      icon: FLucideIcons.listFilter,
      label: 'Filter',
      badge:
          _filter.active + (feed == null ? 0 : state.homeCalendarScope.active),
      sections: [
        if (feed != null) ..._homeSections(),
        MenuSection('Kind', [
          for (final k in CalendarKind.values)
            MenuChoice(
              'kind-${k.name}',
              k.label,
              checked: _filter.kinds.contains(k),
              onPress: () => _applyFilter(
                _filter.copyWith(kinds: flipped(_filter.kinds, k)),
              ),
            ),
        ]),
        // The Project filter is the workspace Calendar's alone: a project's
        // already shows one project, and Home's source holds no project items
        // (every choice but "No project" would empty the grid). With no
        // projects in the Space it holds only "No project", which would empty
        // the grid, so it is left out (as the Tasks and Notes pages do).
        if (widget.whole && state.projectIndex.projects().isNotEmpty)
          MenuSection('Project', [
            for (final (uid, name) in _projectChoices())
              MenuChoice(
                'project-${uid.isEmpty ? 'none' : uid}',
                name,
                checked: _filter.projects.contains(uid),
                onPress: () => _applyFilter(
                  _filter.copyWith(projects: flipped(_filter.projects, uid)),
                ),
              ),
          ]),
        ?tagsSection(
          tags: tags,
          selected: _filter.tags,
          onChanged: (s) => _applyFilter(_filter.copyWith(tags: s)),
        ),
      ],
      onReset: () {
        if (feed != null) {
          state.setHomeCalendarScope(const HomeCalendarScope());
        }
        _applyFilter(CalendarFilter(query: _filter.query));
      },
    );
    return ListToolbar(search: search, buttons: [filter], wide: wide);
  }

  /// Home's own filter sections: whether tasks and cards are limited to mine
  /// (events always show) and which workspaces are kept.
  List<MenuSection> _homeSections() {
    final scope = state.homeCalendarScope;
    return [
      MenuSection('Show', [
        MenuChoice(
          'mine-only',
          'Mine only',
          checked: scope.mineOnly,
          onPress: () => state.setHomeCalendarScope(
            scope.copyWith(mineOnly: !scope.mineOnly),
          ),
        ),
      ]),
      if (state.hasManySpaces)
        MenuSection('Workspace', [
          for (final sp in state.spaces)
            MenuChoice(
              'space-${sp.id}',
              sp.name,
              checked: scope.spaces.contains(sp.id),
              onPress: () => state.setHomeCalendarScope(
                scope.copyWith(spaces: flipped(scope.spaces, sp.id)),
              ),
            ),
        ]),
    ];
  }

  /// The Project filter's choices: every project of the workspace, then the
  /// items filed under none.
  List<(String, String)> _projectChoices() => [
    for (final p in state.projectIndex.projects())
      (p.uid, p.summary.isEmpty ? 'Untitled' : p.summary),
    (CalendarFilter.noProject, 'No project'),
  ];

  /// The header's right-hand controls. Beside the switcher they take an
  /// equal-flex side (so the switcher is centred) and scale down rather than
  /// overflow; on a phone, with no switcher in the row, they keep their size.
  Widget _sideControls(bool wide, Widget controls) => wide
      ? Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: controls,
          ),
        )
      : controls;

  /// The month grid: a header row (month title, arrows, Today), the weekday
  /// labels, then the days in a hairline-ruled grid with a faint weekend
  /// wash. Wide cells carry up to three item chips (and '+N more') under the
  /// multi-day bars of their row; narrow ones only a dot per kind, as the old
  /// Home calendar did.
  Widget _grid(
    BuildContext context, {
    required Tokens t,
    required DateTime month,
    required DateTime start,
    required int weeks,
    required int first,
    required DateTime today,
    required DateTime selected,
    required Map<DateTime, DayBucket> buckets,
    required bool wide,
    required bool switcherIcons,
    required double rowHeight,
    required double viewport,
  }) {
    final weekday = t.type.sectionLabelStyle.copyWith(color: t.muted);
    final end = start.add(Duration(days: weeks * 7));
    final spans = wide ? _spans(start, end) : const <CalendarSpan>[];
    final from = _periodStart(_scale, _anchor ?? selected, first);
    final unit = _scale.name;
    final switcher = Segmented<CalendarScale>(
      key: const Key('calendar-scale'),
      fullWidth: !wide,
      // A phone's switcher behaves like the shared one: the chosen segment
      // keeps its label; a narrow pane on a wide layout shows icons only.
      iconsOnly: !narrowLayout(context) && (!wide || switcherIcons),
      value: _scale,
      onChanged: (v) => _setScale(v, selected),
      segments: const [
        Segment(
          CalendarScale.day,
          'Day',
          'calendar-scale-day',
          icon: FLucideIcons.calendar,
        ),
        Segment(
          CalendarScale.week,
          'Week',
          'calendar-scale-week',
          icon: FLucideIcons.columns3,
        ),
        Segment(
          CalendarScale.month,
          'Month',
          'calendar-scale-month',
          icon: FLucideIcons.layoutGrid,
        ),
        Segment(
          CalendarScale.year,
          'Year',
          'calendar-scale-year',
          icon: FLucideIcons.calendarRange,
        ),
      ],
    );
    return CardBox(
      key: const Key('calendar-grid'),
      // No top padding: the header row is centred in its own height, so the
      // switcher has the same room above as below it (down to the rule).
      padding: EdgeInsets.fromLTRB(
        t.space.inlineGap,
        0,
        t.space.inlineGap,
        t.space.inlineGap,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PaneHeaderRow(
            startPad: t.space.inlineGapTight,
            endPad: t.space.inlineGapTight,
            children: [
              Expanded(
                child: Text(
                  _title(_scale, from, _stepped(_scale, from, 1)),
                  key: const Key('calendar-month'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.type.titleStyle.copyWith(color: t.fg),
                ),
              ),
              if (wide) switcher,
              // Equal-flex sides keep the switcher centred in the row; the
              // controls scale down rather than overflow when the side is tight.
              _sideControls(
                wide,
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(width: t.space.inlineGapTight),
                    IconAction(
                      compact: true,
                      key: const Key('calendar-prev'),
                      tooltip: 'Previous $unit',
                      icon: FLucideIcons.chevronLeft,
                      onPress: () =>
                          _showPeriod(_stepped(_scale, from, -1), today, first),
                    ),
                    IconAction(
                      compact: true,
                      key: const Key('calendar-next'),
                      tooltip: 'Next $unit',
                      icon: FLucideIcons.chevronRight,
                      onPress: () =>
                          _showPeriod(_stepped(_scale, from, 1), today, first),
                    ),
                    SizedBox(width: t.space.inlineGapTight),
                    touchBox(
                      context,
                      FButton(
                        key: const Key('calendar-today'),
                        variant: FButtonVariant.secondary,
                        size: FButtonSizeVariant.xs,
                        mainAxisSize: MainAxisSize.min,
                        onPress: () => _select(today),
                        child: const Text('Today'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!wide) ...[SizedBox(height: t.space.tileGap), switcher],
          if (_scale == CalendarScale.year)
            _yearBody(
              context,
              t: t,
              year: from.year,
              first: first,
              today: today,
              selected: selected,
              buckets: buckets,
              wide: wide,
            )
          else if (_scale == CalendarScale.day || _scale == CalendarScale.week)
            _timeBody(
              context,
              t: t,
              from: from,
              days: _scale == CalendarScale.day ? 1 : 7,
              today: today,
              selected: selected,
              buckets: buckets,
              wide: wide,
              viewport: viewport,
            )
          else ...[
            SizedBox(height: t.space.tileGap),
            SizedBox(
              // Fixed, so the grid's chrome (and with it the rows' shared
              // height) is the same whatever the label font renders at.
              height: t.sizes.calendarWeekdayRow,
              child: Row(
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Center(
                        child: Text(
                          weekdayName((first - 1 + i) % 7 + 1).substring(0, 2),
                          style: weekday,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: t.space.tileGap),
            const HairlineRule(),
            LayoutBuilder(
              builder: (context, c) {
                // The bar layer's pixels: one column per weekday, so a bar can
                // cover consecutive cells.
                final g = LaneGeometry(
                  cellWidth: c.maxWidth / 7,
                  laneTop: t.sizes.calendarNumberRow,
                  pitch: t.sizes.calendarLanePitch,
                  barHeight: t.sizes.calendarChip,
                  inset: t.space.microGap,
                );
                // The lanes a row holds come from its height, so a row
                // shortened to fit the window shows fewer bars rather than
                // clipping them.
                final lanes = wide
                    ? lanesThatFit(
                        rowHeight,
                        top: t.sizes.calendarNumberRow,
                        pitch: t.sizes.calendarLanePitch,
                        bar: t.sizes.calendarChip,
                        max: t.sizes.calendarLanes,
                      )
                    : t.sizes.calendarLanes;
                final rows = Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var w = 0; w < weeks; w++)
                      _week(
                        context,
                        t: t,
                        g: g,
                        weekStart: start.add(Duration(days: w * 7)),
                        month: month,
                        today: today,
                        selected: selected,
                        buckets: buckets,
                        spans: spans,
                        height: rowHeight,
                        lanes: lanes,
                        wide: wide,
                        topRule: w > 0,
                        range: _range,
                      ),
                  ],
                );
                // A drag across the wide grid picks a range of days for a new
                // all-day event. A press is untouched (a tap never moves far
                // enough), a vertical drag stays a scroll, and the phone has no
                // gesture: a touch drag there would fight the scroll.
                if (!wide || !_canEvent) return rows;
                DateTime dayAt(Offset p) =>
                    _dayAt(p, start, weeks, g.cellWidth, rowHeight);
                int colAt(Offset p) => g.cellWidth <= 0
                    ? 0
                    : (p.dx / g.cellWidth).floor().clamp(0, 6);
                return Listener(
                  onPointerDown: (e) {
                    // Only the primary button, a finger or a pen starts a range:
                    // a right or middle press scrolls or opens a menu instead.
                    if (e.buttons & kPrimaryButton == 0) return;
                    _dragAt = e.localPosition;
                    _dragFrom = dayAt(e.localPosition);
                    _dragTo = null;
                  },
                  onPointerMove: (e) => _dragMove(e.localPosition, colAt),
                  onPointerUp: (_) => _dragUp(),
                  onPointerCancel: (_) => _dragUp(cancel: true),
                  child: rows,
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  /// Opens Day view on [day]: the strip's "+N more" and a Year square both
  /// land here.
  void _openDay(DateTime day) {
    setState(() => _scale = CalendarScale.day);
    _select(day);
  }

  /// The Week and Day scales: a header (weekday and date number per column),
  /// the strip of all-day items (multi-day bars on lanes, then chips) and,
  /// below, the timed area. Day is the same with one column.
  ///
  /// Late-night events stay bars: [_multiDay] makes any occurrence over two
  /// days a bar in the strip, as Month does. A task with a due time stays a
  /// chip in the strip, never a block: a due moment has no length.
  Widget _timeBody(
    BuildContext context, {
    required Tokens t,
    required DateTime from,
    required int days,
    required DateTime today,
    required DateTime selected,
    required Map<DateTime, DayBucket> buckets,
    required bool wide,
    required double viewport,
  }) {
    final to = from.add(Duration(days: days));
    final spans = _spans(from, to);
    final lanes = layOutWeek(
      spans,
      from,
      maxLanes: t.sizes.calendarLanes,
      days: days,
    );
    final gutter = t.sizes.calendarHourGutter;
    final dayList = [
      for (var i = 0; i < days; i++) from.add(Duration(days: i)),
    ];
    final cap = days == 1 ? 1 << 20 : 3;

    // Chips of one day's strip: its single-day all-day events and its tasks.
    List<_CellItem> stripItems(DateTime day) {
      final bucket = buckets[day];
      return [
        for (final o in bucket?.events ?? const <EventOccurrence>[])
          if (!_multiDay(o) && o.allDay)
            (
              title: o.summary.isEmpty ? '(no title)' : o.summary,
              event: true,
              start: o.start,
              allDay: true,
              uid: o.event.uid,
            ),
        for (final k in bucket?.tasks ?? const <TaskOccurrence>[])
          (
            title: k.task.summary.isEmpty ? '(no title)' : k.task.summary,
            event: false,
            start: k.start,
            allDay: k.allDay,
            uid: k.task.uid,
          ),
      ]..sort(_byWhen);
    }

    Widget head(DateTime day) {
      final id = _id(day);
      final isSelected = day == selected;
      final isToday = day == today;
      return Expanded(
        child: FTappable(
          key: Key('calendar-head-$id'),
          behavior: HitTestBehavior.opaque,
          semanticsLabel: dayLabel(day, _clock()),
          onPress: () => _select(day),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.inlineGapTight),
            child: Column(
              children: [
                SizedBox(
                  height: t.sizes.calendarWeekdayRow,
                  child: Text(
                    weekdayName(day.weekday).substring(0, 2),
                    style: t.type.sectionLabelStyle.copyWith(color: t.muted),
                  ),
                ),
                MotionFill(
                  key: Key('calendar-head-number-$id'),
                  width: t.sizes.calendarNumber,
                  height: t.sizes.calendarNumber,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected ? t.accent : null,
                    border: isToday && !isSelected
                        ? Border.all(color: t.accent, width: t.sizes.ring)
                        : null,
                  ),
                  child: Text(
                    '${day.day}',
                    style: t.type.captionStrong.copyWith(
                      color: isSelected ? t.onAccent : t.fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget column(DateTime day, double top, {required bool rule}) {
      final id = _id(day);
      final items = stripItems(day);
      return Expanded(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: day.weekday >= DateTime.saturday ? t.weekendTint : null,
            border: rule
                ? Border(
                    left: BorderSide(
                      color: t.divider,
                      width: t.borders.hairline,
                    ),
                  )
                : null,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              t.space.microGap,
              top,
              t.space.microGap,
              t.space.microGap,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, item) in items.take(cap).indexed)
                  _chip(
                    t: t,
                    key: Key('calendar-strip-chip-$id-$i'),
                    title: item.title,
                    event: item.event,
                    start: item.start,
                    allDay: item.allDay,
                    muted: false,
                    day: day,
                    uid: item.uid,
                  ),
                if (items.length > cap)
                  FTappable(
                    key: Key('calendar-strip-more-$id'),
                    behavior: HitTestBehavior.opaque,
                    semanticsLabel: 'Open ${dayLabel(day, _clock())}',
                    onPress: () => _openDay(day),
                    child: Padding(
                      padding: EdgeInsets.only(top: t.space.microGap),
                      child: Text(
                        '+${items.length - cap} more',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.type.captionStyle.copyWith(color: t.muted),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final top =
        t.sizes.calendarLanePitch * lanes.lanes +
        (lanes.hidden > 0 ? t.sizes.calendarLanePitch : 0);
    final weekId = _id(from);
    return Column(
      key: Key('calendar-time-${_scale.name}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SizedBox(width: gutter),
            for (final d in dayList) head(d),
          ],
        ),
        const HairlineRule(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: gutter),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  final g = LaneGeometry(
                    cellWidth: c.maxWidth / days,
                    laneTop: 0,
                    pitch: t.sizes.calendarLanePitch,
                    barHeight: t.sizes.calendarChip,
                    inset: t.space.microGap,
                  );
                  return ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: t.sizes.calendarLanePitch,
                    ),
                    child: Stack(
                      children: [
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final (i, d) in dayList.indexed)
                                column(d, top, rule: i > 0),
                            ],
                          ),
                        ),
                        for (final s in lanes.segments)
                          Positioned(
                            left: g.rectOf(s).left,
                            top: g.rectOf(s).top,
                            width: g.rectOf(s).width,
                            height: g.barHeight,
                            child: _bar(
                              t,
                              s,
                              key: Key(
                                'calendar-strip-bar-${s.span.sortKey}-$weekId',
                              ),
                              g: g,
                              weekStart: from,
                            ),
                          ),
                        if (lanes.hidden > 0)
                          Positioned(
                            left: g.inset,
                            top: g.moreTop(lanes.lanes),
                            child: FTappable(
                              key: Key('calendar-strip-lanes-more-$weekId'),
                              behavior: HitTestBehavior.opaque,
                              semanticsLabel:
                                  'Open ${dayLabel(from, _clock())}',
                              onPress: () => _openDay(from),
                              child: Text(
                                '+${lanes.hidden} more',
                                maxLines: 1,
                                style: t.type.captionStyle.copyWith(
                                  color: t.muted,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        const HairlineRule(),
        _timedArea(
          context,
          t: t,
          days: dayList,
          today: today,
          buckets: buckets,
          wide: wide,
          areaHeight: t.calendarTimeAreaHeight(
            viewport: viewport,
            bottomInset: fabInset(context),
          ),
        ),
      ],
    );
  }

  /// The timed area of Week and Day: an hour gutter and a column per day, in
  /// a bounded, self-scrolling box. Events with a start and an end are blocks
  /// placed by wall minutes (overlaps share the column's width), a line marks
  /// now, and a pointer drag down an empty column picks a slot (15-minute
  /// snap) for a new event. A touch has no drag: a press on an empty slot
  /// opens the dialog at that time. A block takes its own press and opens
  /// its event.
  Widget _timedArea(
    BuildContext context, {
    required Tokens t,
    required List<DateTime> days,
    required DateTime today,
    required Map<DateTime, DayBucket> buckets,
    required bool wide,
    required double areaHeight,
  }) {
    final pitch = t.calendarHourPitch(areaHeight);
    final total = pitch * 24;
    final gutter = t.sizes.calendarHourGutter;
    final n = days.length;
    final nowWall = wallNow(_clock());
    final nowMinute = nowWall.hour * 60 + nowWall.minute;
    double yOf(int minute) => minute / 60 * pitch;

    // Blocks per day.
    final blocks = <DateTime, List<TimedBlock>>{};
    for (final d in days) {
      final spans = <TimedSpan>[];
      for (final o in buckets[d]?.events ?? const <EventOccurrence>[]) {
        if (o.allDay || _multiDay(o) || o.isCancelled) continue;
        final start = o.start.hour * 60 + o.start.minute;
        final sameDay = o.end.day == o.start.day;
        final end = o.end.isAfter(o.start)
            ? (sameDay ? o.end.hour * 60 + o.end.minute : minutesPerDay)
            : start;
        spans.add(
          TimedSpan(
            startMinute: start,
            endMinute: end,
            uid: o.event.uid,
            sortKey: '${o.event.uid}@${_id(d)}',
          ),
        );
      }
      blocks[d] = layOutDay(spans);
    }
    // Opens on the first event of the range or 08:00, whichever is earlier,
    // with the hour's label whole under the top edge; again for every range.
    final scrollKey = '${_scale.name}|${_id(days.first)}';
    if (_timeKey != scrollKey) {
      _timeKey = scrollKey;
      final hour = firstVisibleHour([
        for (final b in blocks.values.expand((b) => b)) b.startMinute,
      ]);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_timeScroll.hasClients) return;
        final max = _timeScroll.position.maxScrollExtent;
        final room = hour == 0 ? 0.0 : t.type.captionStyle.fontSize!;
        _timeScroll.jumpTo((yOf(hour * 60) - room).clamp(0.0, max));
      });
    }
    final titles = <String, String>{
      for (final d in days)
        for (final o in buckets[d]?.events ?? const <EventOccurrence>[])
          '${o.event.uid}@${_id(d)}': o.summary.isEmpty
              ? '(no title)'
              : o.summary,
    };

    final label = t.type.captionStyle.copyWith(color: t.muted);
    final canCreate = _canEvent;
    return SizedBox(
      key: const Key('calendar-time-area'),
      height: areaHeight,
      child: SingleChildScrollView(
        key: const Key('calendar-time-scroll'),
        controller: _timeScroll,
        child: SizedBox(
          height: total,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: gutter,
                child: Stack(
                  children: [
                    for (var h = 1; h < 24; h++)
                      Positioned(
                        top: yOf(h * 60) - t.type.captionStyle.fontSize! / 2,
                        left: 0,
                        right: t.space.inlineGapTight,
                        child: Text(
                          '${h.toString().padLeft(2, '0')}:00',
                          textAlign: TextAlign.right,
                          style: label,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    final colW = c.maxWidth / n;
                    DateTime dayAtX(double x) =>
                        days[(x / colW).floor().clamp(0, n - 1)];
                    final live = _slotDay != null && _slotTo != null
                        ? (_slotDay!, _slotFrom!, _slotTo!)
                        : null;
                    bool onBlock(Offset p) {
                      final d = dayAtX(p.dx);
                      final minute = p.dy / pitch * 60;
                      for (final b in blocks[d] ?? const <TimedBlock>[]) {
                        final left =
                            days.indexOf(d) * colW +
                            colW * b.column / b.columns;
                        if (p.dx >= left &&
                            p.dx < left + colW / b.columns &&
                            minute >= b.startMinute &&
                            minute < b.endMinute) {
                          return true;
                        }
                      }
                      return false;
                    }

                    final stack = Stack(
                      children: [
                        Row(
                          children: [
                            for (final (i, d) in days.indexed)
                              Expanded(
                                child: DecoratedBox(
                                  key: Key('calendar-time-column-${_id(d)}'),
                                  position: DecorationPosition.background,
                                  decoration: BoxDecoration(
                                    color: d.weekday >= DateTime.saturday
                                        ? t.weekendTint
                                        : null,
                                    border: i > 0
                                        ? Border(
                                            left: BorderSide(
                                              color: t.divider,
                                              width: t.borders.hairline,
                                            ),
                                          )
                                        : null,
                                  ),
                                  child: const SizedBox.expand(),
                                ),
                              ),
                          ],
                        ),
                        for (var h = 1; h < 24; h++)
                          Positioned(
                            top: yOf(h * 60),
                            left: 0,
                            right: 0,
                            height: t.borders.hairline,
                            child: ColoredBox(color: t.divider),
                          ),
                        if (live != null)
                          Positioned(
                            key: const Key('calendar-slot-selection'),
                            left: days.indexOf(live.$1) * colW,
                            width: colW,
                            top: yOf(live.$2 < live.$3 ? live.$2 : live.$3),
                            height: yOf((live.$3 - live.$2).abs()),
                            child: ColoredBox(color: t.selectionFill),
                          ),
                        for (final (i, d) in days.indexed)
                          for (final b in blocks[d]!)
                            Positioned(
                              left: i * colW + colW * b.column / b.columns,
                              width: colW / b.columns,
                              top: yOf(b.startMinute),
                              height: yOf(b.minutes),
                              child: _block(
                                t,
                                b,
                                day: d,
                                title: titles[b.span.sortKey] ?? '',
                                text: !wide ? n == 1 : true,
                              ),
                            ),
                        if (days.contains(today))
                          Positioned(
                            key: const Key('calendar-now-line'),
                            left: days.indexOf(today) * colW,
                            width: colW,
                            top: yOf(nowMinute),
                            height: t.sizes.ring,
                            child: ColoredBox(color: t.accent),
                          ),
                      ],
                    );
                    if (!canCreate) return stack;
                    if (!wide) {
                      // A touch: a press on an empty slot opens the dialog at
                      // its time; a drag stays the scroll.
                      var press = Offset.zero;
                      return Listener(
                        onPointerDown: (e) => press = e.localPosition,
                        child: FTappable(
                          key: const Key('calendar-time-slots'),
                          behavior: HitTestBehavior.translucent,
                          semanticsLabel: 'New event',
                          onPress: () {
                            if (onBlock(press)) return;
                            final day = dayAtX(press.dx);
                            final start =
                                (press.dy / pitch * 4).floor().clamp(0, 95) *
                                15;
                            _select(day);
                            _newEvent(day, startMinute: start);
                          },
                          child: stack,
                        ),
                      );
                    }
                    return Listener(
                      onPointerDown: (e) {
                        if (e.kind == PointerDeviceKind.touch) {
                          // A finger only scrolls; a tap that never moves
                          // opens the dialog on its slot (see onPointerUp).
                          _touchAt = onBlock(e.localPosition)
                              ? null
                              : e.localPosition;
                          return;
                        }
                        if (e.buttons & kPrimaryButton == 0) return;
                        if (onBlock(e.localPosition)) return;
                        _slotAt = e.localPosition;
                        _slotDay = dayAtX(e.localPosition.dx);
                        _slotFrom = snapMinutes(
                          e.localPosition.dy / pitch * 60 - 7.5,
                        ).clamp(0, minutesPerDay - 15);
                        _slotTo = null;
                      },
                      onPointerMove: (e) {
                        final touch = _touchAt;
                        if (touch != null) {
                          if ((e.localPosition - touch).distance > kTouchSlop) {
                            _touchAt = null;
                          }
                          return;
                        }
                        final origin = _slotAt, from = _slotFrom;
                        if (origin == null || from == null) return;
                        final d = e.localPosition - origin;
                        if (_slotTo == null &&
                            (d.dy.abs() < kTouchSlop ||
                                d.dy.abs() <= d.dx.abs())) {
                          return;
                        }
                        final to = snapMinutes(e.localPosition.dy / pitch * 60);
                        final end = to <= from ? from + 15 : to;
                        if (end != _slotTo) setState(() => _slotTo = end);
                      },
                      onPointerUp: (e) {
                        final touch = _touchAt;
                        _touchAt = null;
                        if (e.kind == PointerDeviceKind.touch) {
                          if (touch == null) return;
                          final day = dayAtX(touch.dx);
                          _select(day);
                          _newEvent(
                            day,
                            startMinute:
                                (touch.dy / pitch * 4).floor().clamp(0, 95) *
                                15,
                          );
                          return;
                        }
                        _slotUp();
                      },
                      onPointerCancel: (_) {
                        _touchAt = null;
                        _slotUp(cancel: true);
                      },
                      child: stack,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Ends a slot drag: a range opens the new-event dialog on it. A press with
  /// no range picks the column's day, as a press on a month cell does.
  Future<void> _slotUp({bool cancel = false}) async {
    final day = _slotDay, from = _slotFrom, to = _slotTo;
    final moved = to != null;
    _slotDay = _slotFrom = _slotTo = null;
    _slotAt = null;
    if (moved) setState(() {});
    if (cancel || day == null || !mounted) return;
    if (!moved) {
      _select(day);
      return;
    }
    _select(day);
    await _newEvent(day, startMinute: from, endMinute: to);
  }

  /// One timed block: a tone bar and the title (and start time) in a tinted
  /// box; on a narrow Week only the tone, so seven columns stay legible. A
  /// press opens the event.
  Widget _block(
    Tokens t,
    TimedBlock b, {
    required DateTime day,
    required String title,
    required bool text,
  }) {
    // A timed block is an event: the project's colour, or the neutral accent.
    final colour = _projectColour(t, b.span.uid);
    return FTappable(
      key: Key('calendar-block-${b.span.sortKey}'),
      behavior: HitTestBehavior.opaque,
      semanticsLabel: title,
      onPress: () => _openItem(day, b.span.uid, event: true),
      child: Padding(
        padding: EdgeInsets.all(t.borders.hairline),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(t.radii.small),
          child: ColoredBox(
            color: colour?.wash ?? t.eventTint,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: t.sizes.calendarChipBar,
                  child: ColoredBox(color: colour?.solid ?? t.accent),
                ),
                if (text)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: t.space.microGap,
                      ),
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.type.microStyle.copyWith(
                          color: colour?.solid ?? t.fg,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The Year scale: twelve mini-months, three across on wide and one on the
  /// phone. A day is an untouched square without its number; a day with items
  /// carries a dot per kind, the dot rule the narrow month cell uses. A press
  /// on a day opens Day view there, a press on a month's name opens Month.
  Widget _yearBody(
    BuildContext context, {
    required Tokens t,
    required int year,
    required int first,
    required DateTime today,
    required DateTime selected,
    required Map<DateTime, DayBucket> buckets,
    required bool wide,
  }) {
    return LayoutBuilder(
      builder: (context, c) {
        // Twelve mini-months fill the width: four across on a big screen,
        // three on wide, one on the phone, so a square stays small enough
        // for the whole year to read at a glance.
        final across = !wide ? 1 : (c.maxWidth >= 1000 ? 4 : 3);
        return _yearGrid(
          context,
          t: t,
          year: year,
          first: first,
          today: today,
          selected: selected,
          buckets: buckets,
          across: across,
        );
      },
    );
  }

  Widget _yearGrid(
    BuildContext context, {
    required Tokens t,
    required int year,
    required int first,
    required DateTime today,
    required DateTime selected,
    required Map<DateTime, DayBucket> buckets,
    required int across,
  }) {
    // Opening Year view scrolls to the current month (or the picked one in
    // another year), so December is not left below the fold.
    final reveal = today.year == year
        ? today.month
        : selected.year == year
        ? selected.month
        : 1;
    if (_revealYear) {
      _revealYear = false;
      if (narrowLayout(context)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final c = _yearReveal.currentContext;
          if (c != null && c.mounted) {
            // Only as far as needed (the phone page scrolls as one).
            Scrollable.ensureVisible(
              c,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            );
          }
        });
      }
    }
    return Padding(
      key: const Key('calendar-year'),
      padding: EdgeInsets.only(top: t.space.inlineGap),
      child: Column(
        children: [
          for (var row = 0; row < 12 ~/ across; row++) ...[
            if (row > 0) SizedBox(height: t.space.cardGap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var col = 0; col < across; col++) ...[
                  if (col > 0) SizedBox(width: t.space.cardGap),
                  Expanded(
                    child: _miniMonth(
                      context,
                      t: t,
                      month: DateTime.utc(year, row * across + col + 1),
                      reveal: row * across + col + 1 == reveal,
                      first: first,
                      today: today,
                      selected: selected,
                      buckets: buckets,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// One month of the Year scale: its name (a press opens Month view) over
  /// seven columns of day squares.
  Widget _miniMonth(
    BuildContext context, {
    required Tokens t,
    required DateTime month,
    required bool reveal,
    required int first,
    required DateTime today,
    required DateTime selected,
    required Map<DateTime, DayBucket> buckets,
  }) {
    final lead = (month.weekday - first + 7) % 7;
    final days = DateTime.utc(month.year, month.month + 1, 0).day;
    final weeks = ((lead + days) / 7).ceil();
    final name = monthName(month.month, full: true);
    return Column(
      key: reveal ? _yearReveal : null,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FTappable(
            key: Key('calendar-year-month-${month.month}'),
            behavior: HitTestBehavior.opaque,
            semanticsLabel: name,
            onPress: () {
              setState(() => _scale = CalendarScale.month);
              _showPeriod(month, _wallToday(), first);
            },
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: t.space.inlineGapTight),
              child: Text(
                name,
                style: t.type.captionStrong.copyWith(color: t.fg),
              ),
            ),
          ),
        ),
        for (var w = 0; w < weeks; w++)
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: _yearDay(
                    t: t,
                    day: (w * 7 + i - lead) < 0 || (w * 7 + i - lead) >= days
                        ? null
                        : DateTime.utc(
                            month.year,
                            month.month,
                            w * 7 + i - lead + 1,
                          ),
                    today: today,
                    selected: selected,
                    buckets: buckets,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  /// One day square of a mini-month; null is the blank before the 1st or
  /// after the last day.
  Widget _yearDay({
    required Tokens t,
    required DateTime? day,
    required DateTime today,
    required DateTime selected,
    required Map<DateTime, DayBucket> buckets,
  }) {
    if (day == null) return const AspectRatio(aspectRatio: 1);
    final id = _id(day);
    final bucket = buckets[day];
    final hasEvent = bucket != null && bucket.events.isNotEmpty;
    final hasTask = bucket != null && bucket.tasks.isNotEmpty;
    return AspectRatio(
      aspectRatio: 1,
      child: FTappable(
        key: Key('calendar-year-day-$id'),
        behavior: HitTestBehavior.opaque,
        semanticsLabel: dayLabel(day, _clock()),
        onPress: () => _openDay(day),
        child: Padding(
          padding: EdgeInsets.all(t.borders.hairline),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: day == selected
                  ? t.selectionFill
                  : day.weekday >= DateTime.saturday
                  ? t.weekendTint
                  : null,
              border: day == today
                  ? Border.all(color: t.accent, width: t.sizes.ring)
                  : null,
              borderRadius: BorderRadius.circular(t.radii.small),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  '${day.day}',
                  style: t.type.captionStyle.copyWith(
                    color: day == today ? t.accent : t.muted,
                  ),
                ),
                if (hasEvent || hasTask)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: t.space.microGap),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (hasEvent)
                            StatusDot(
                              null,
                              key: Key('calendar-year-dot-event-$id'),
                              color:
                                  _bucketColour(
                                    t,
                                    bucket,
                                    event: true,
                                  )?.solid ??
                                  t.accent,
                              size: t.sizes.calendarDot,
                            ),
                          if (hasEvent && hasTask)
                            SizedBox(width: t.space.microGap),
                          if (hasTask)
                            StatusDot(
                              null,
                              key: Key('calendar-year-dot-task-$id'),
                              color:
                                  _bucketColour(
                                    t,
                                    bucket,
                                    event: false,
                                  )?.solid ??
                                  t.statusTodo,
                              size: t.sizes.calendarDot,
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One week row: the seven day cells and, on wide, the multi-day bars laid
  /// over them on their lanes. Every cell of the row leaves the bars' room
  /// above its chips, so nothing overlaps.
  Widget _week(
    BuildContext context, {
    required Tokens t,
    required LaneGeometry g,
    required DateTime weekStart,
    required DateTime month,
    required DateTime today,
    required DateTime selected,
    required Map<DateTime, DayBucket> buckets,
    required List<CalendarSpan> spans,
    required double height,
    required int lanes,
    required bool wide,
    required bool topRule,
    required (DateTime, DateTime)? range,
  }) {
    final row = wide
        ? layOutWeek(spans, weekStart, maxLanes: lanes)
        : const WeekLanes(segments: [], lanes: 0, hidden: 0);
    final inset = row.lanes == 0
        ? 0.0
        : g.reserved(row.lanes, more: row.hidden > 0);
    final cells = Row(
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: _cell(
              context,
              t: t,
              day: weekStart.add(Duration(days: i)),
              month: month,
              today: today,
              selected: selected,
              bucket: buckets[weekStart.add(Duration(days: i))],
              height: height,
              wide: wide,
              lanesInset: inset,
              topRule: topRule,
              leftRule: i > 0,
              inRange:
                  range != null &&
                  !weekStart.add(Duration(days: i)).isBefore(range.$1) &&
                  !weekStart.add(Duration(days: i)).isAfter(range.$2),
            ),
          ),
      ],
    );
    if (row.segments.isEmpty && row.hidden == 0) return cells;
    final weekId = _id(weekStart);
    return Stack(
      children: [
        cells,
        for (final s in row.segments)
          Positioned(
            left: g.rectOf(s).left,
            top: g.rectOf(s).top,
            width: g.rectOf(s).width,
            height: g.barHeight,
            child: _bar(
              t,
              s,
              key: Key('calendar-bar-${s.span.sortKey}-$weekId'),
              g: g,
              weekStart: weekStart,
            ),
          ),
        if (row.hidden > 0)
          Positioned(
            left: g.inset,
            top: g.moreTop(row.lanes),
            child: Text(
              '+${row.hidden} more',
              key: Key('calendar-lanes-more-$weekId'),
              maxLines: 1,
              style: t.type.captionStyle.copyWith(color: t.muted),
            ),
          ),
      ],
    );
  }

  /// One row segment of a multi-day bar: the event tone's tint, the tone bar
  /// at the span's real start and the title at the segment's start, rounded
  /// only at the span's real ends.
  ///
  /// A press opens the event and picks the day under the pointer: the bar
  /// covers several cells, so its own column decides which day that is (the
  /// listener reads the press before the tap fires). A drag that starts on a
  /// bar still drags a range across the grid: it never reaches the tap.
  Widget _bar(
    Tokens t,
    LaneSegment s, {
    required Key key,
    required LaneGeometry g,
    required DateTime weekStart,
  }) {
    var day = weekStart.add(Duration(days: s.firstCol));
    final radius = Radius.circular(t.radii.small);
    // A bar takes its project's colour; a loose event keeps the neutral
    // accent wash, edge and text.
    final colour = _projectColour(t, s.span.uid);
    final edge = colour?.solid ?? t.accent;
    return FTappable(
      key: key,
      behavior: HitTestBehavior.opaque,
      semanticsLabel: s.span.title,
      onPress: () => _openBar(day, s.span.uid),
      child: Listener(
        onPointerDown: (e) {
          final x = g.rectOf(s).left + e.localPosition.dx;
          final col = (x / g.cellWidth).floor().clamp(s.firstCol, s.lastCol);
          day = weekStart.add(Duration(days: col));
        },
        child: ClipRRect(
          borderRadius: BorderRadius.horizontal(
            left: s.startsSpan ? radius : Radius.zero,
            right: s.endsSpan ? radius : Radius.zero,
          ),
          child: ColoredBox(
            color: colour?.wash ?? t.eventTint,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (s.startsSpan)
                  SizedBox(
                    width: t.sizes.calendarChipBar,
                    child: ColoredBox(color: edge),
                  ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: t.space.microGap),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        s.span.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.type.microStyle.copyWith(
                          color: colour?.solid ?? t.fg,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One day of the grid: the date number in its circle at the top-left of the
  /// cell, the room its week's multi-day bars take and the day's single-day
  /// chips (wide) or a dot per kind (narrow), inside hairline cell rules with
  /// a faint weekend wash.
  ///
  /// The selection is the filled accent circle around the number; today
  /// without the selection is the accent ring around it, so the cell itself
  /// never takes a fill or a heavy border.
  Widget _cell(
    BuildContext context, {
    required Tokens t,
    required DateTime day,
    required DateTime month,
    required DateTime today,
    required DateTime selected,
    required DayBucket? bucket,
    required double height,
    required bool wide,
    required double lanesInset,
    required bool topRule,
    required bool leftRule,
    required bool inRange,
  }) {
    final id = _id(day);
    final inMonth = day.month == month.month;
    final isSelected = day == selected;
    final isToday = day == today;
    final weekend = day.weekday >= DateTime.saturday;
    final number = MotionFill(
      key: Key('calendar-number-$id'),
      width: t.sizes.calendarNumber,
      height: t.sizes.calendarNumber,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isSelected ? t.accent : null,
        border: isToday && !isSelected
            ? Border.all(color: t.accent, width: t.sizes.ring)
            : null,
      ),
      child: Text(
        '${day.day}',
        style: t.type.captionStrong.copyWith(
          color: isSelected
              ? t.onAccent
              : inMonth
              ? t.fg
              : t.muted,
        ),
      ),
    );
    final items = <_CellItem>[
      // A multi-day event is a bar across its days, not a chip on each.
      for (final o in bucket?.events ?? const <EventOccurrence>[])
        if (!_multiDay(o))
          (
            title: o.summary.isEmpty ? '(no title)' : o.summary,
            event: true,
            start: o.start,
            allDay: o.allDay,
            uid: o.event.uid,
          ),
      for (final k in bucket?.tasks ?? const <TaskOccurrence>[])
        (
          title: k.task.summary.isEmpty ? '(no title)' : k.task.summary,
          event: false,
          start: k.start,
          allDay: k.allDay,
          uid: k.task.uid,
        ),
    ]..sort(_byWhen);
    Widget body;
    if (wide) {
      const cap = 3;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: t.sizes.calendarNumberRow,
            child: Align(alignment: Alignment.centerLeft, child: number),
          ),
          SizedBox(height: lanesInset),
          Expanded(
            // A lane-heavy week leaves little room: the chips scroll out of
            // sight rather than overflowing the cell.
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, item) in items.take(cap).indexed)
                    _chip(
                      t: t,
                      key: Key('calendar-chip-$id-$i'),
                      title: item.title,
                      event: item.event,
                      start: item.start,
                      allDay: item.allDay,
                      muted: !inMonth,
                      day: day,
                      uid: item.uid,
                    ),
                  if (items.length > cap)
                    Padding(
                      padding: EdgeInsets.only(top: t.space.microGap),
                      child: Text(
                        '+${items.length - cap} more',
                        key: Key('calendar-more-$id'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.type.captionStyle.copyWith(color: t.muted),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          number,
          SizedBox(
            height: t.sizes.calendarDot,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (bucket != null && bucket.events.isNotEmpty)
                  StatusDot(
                    null,
                    key: Key('calendar-dot-event-$id'),
                    color:
                        _bucketColour(t, bucket, event: true)?.solid ??
                        t.accent,
                    size: t.sizes.calendarDot,
                  ),
                if (bucket != null &&
                    bucket.events.isNotEmpty &&
                    bucket.tasks.isNotEmpty)
                  SizedBox(width: t.space.microGap),
                if (bucket != null && bucket.tasks.isNotEmpty)
                  StatusDot(
                    null,
                    key: Key('calendar-dot-task-$id'),
                    color:
                        _bucketColour(t, bucket, event: false)?.solid ??
                        t.statusTodo,
                    size: t.sizes.calendarDot,
                  ),
              ],
            ),
          ),
        ],
      );
    }
    Widget content = Padding(
      padding: wide
          ? EdgeInsets.symmetric(horizontal: t.calendarAdd.cellPadding)
          : EdgeInsets.all(t.calendarAdd.cellPadding),
      child: body,
    );
    // Wide: a small add button at the cell's top-right, on hover and always
    // for today and the picked day. It opens a new event or task on that day
    // and takes its own press, so it does not pick the day. Nothing is shown
    // where the Space takes neither.
    final canEvent = _canEvent;
    final canTask = _canTask;
    // Not on the phone layout (< 880): a day press only picks the day there,
    // and the add buttons sit in the day's own list below.
    if (wide && !narrowLayout(context) && (canEvent || canTask)) {
      final showAdd =
          _hoverDay == day || isToday || isSelected || _addOpenDay == id;
      content = MouseRegion(
        onEnter: (_) {
          if (_hoverDay != day) setState(() => _hoverDay = day);
        },
        onExit: (_) {
          if (_hoverDay == day) setState(() => _hoverDay = null);
        },
        child: Stack(
          children: [
            Positioned.fill(child: content),
            // Always mounted, only painted while it shows: the popover of a
            // button that unmounted would close with it. While it is not
            // painted it takes no focus and no screen reader: it is not there.
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !showAdd,
                child: ExcludeFocus(
                  excluding: !showAdd,
                  child: ExcludeSemantics(
                    excluding: !showAdd,
                    child: MotionOpacity(
                      opacity: showAdd ? 1 : 0,
                      child: LayoutBuilder(
                        builder: (context, box) => Align(
                          alignment: Alignment.topRight,
                          child: _addButton(
                            day,
                            id,
                            canEvent: canEvent,
                            canTask: canTask,
                            // The popover fits the cell it belongs to.
                            popoverWidth: box.maxWidth,
                            onOpenChanged: (open) {
                              if (open) {
                                setState(() => _addOpenDay = id);
                              } else if (_addOpenDay == id) {
                                setState(() => _addOpenDay = null);
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return FTappable(
      key: Key('calendar-day-$id'),
      behavior: HitTestBehavior.opaque,
      semanticsLabel: dayLabel(day, _clock()),
      onPress: () => _select(day),
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: inRange
                ? t.eventTint
                : weekend
                ? t.weekendTint
                : null,
            border: Border(
              top: topRule
                  ? BorderSide(color: t.divider, width: t.borders.hairline)
                  : BorderSide.none,
              left: leftRule
                  ? BorderSide(color: t.divider, width: t.borders.hairline)
                  : BorderSide.none,
            ),
          ),
          child: content,
        ),
      ),
    );
  }

  /// One item in a wide day cell: a small rounded chip whose left bar carries
  /// the tone (an event's accent, a task's todo tone, with a hollow dot for a
  /// task), a timed item's start time in muted text, then the truncated
  /// title. A press opens that item and picks its day, so the chip takes its
  /// own taps instead of the cell's (a press on the cell's empty space still
  /// picks the day, and a drag across the grid still makes a range).
  Widget _chip({
    required Tokens t,
    required Key key,
    required String title,
    required bool event,
    required DateTime start,
    required bool allDay,
    required bool muted,
    required DateTime day,
    required String uid,
  }) {
    // An entry takes its project's colour, edge and text; a loose one keeps
    // the neutral tone of its kind (an event's accent, a task's todo tone).
    final colour = _projectColour(t, uid);
    final tone = colour?.solid ?? (event ? t.accent : t.statusTodo);
    final small = t.type.microStyle.copyWith;
    final item = state.findItem(uid);
    final who = item == null ? null : state.assigneeOfItem(item);
    final other = who != null && who != state.meName ? who : null;
    return FTappable(
      key: key,
      behavior: HitTestBehavior.opaque,
      semanticsLabel: other == null ? title : '$title, assigned to $other',
      onPress: () => _openItem(day, uid, event: event),
      child: Padding(
        padding: EdgeInsets.only(top: t.space.microGap),
        child: SizedBox(
          height: t.sizes.calendarChip,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(t.radii.small),
            child: ColoredBox(
              color: colour?.wash ?? (event ? t.eventTint : t.taskTint),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: t.sizes.calendarChipBar,
                    child: ColoredBox(color: tone),
                  ),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: t.space.microGap,
                      ),
                      child: Row(
                        children: [
                          if (!event) ...[
                            StatusDot(
                              null,
                              color: tone,
                              size: t.sizes.calendarDot,
                              hollow: true,
                            ),
                            SizedBox(width: t.space.microGap),
                          ],
                          if (!allDay) ...[
                            Text(
                              timeLabel(start),
                              style: small(color: t.muted),
                            ),
                            SizedBox(width: t.space.microGap),
                          ],
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: small(
                                color:
                                    colour?.solid ?? (muted ? t.muted : t.fg),
                              ),
                            ),
                          ),
                          if (other != null) ...[
                            SizedBox(width: t.space.microGap),
                            Flexible(
                              child: Text(
                                '@$other',
                                key: Key('calendar-assignee-$uid'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: small(color: t.muted),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The day cell's add button: an event and/or a task on that day. With both
  /// kinds it opens a small tracked popover of the two; with one it goes
  /// straight there.
  Widget _addButton(
    DateTime day,
    String id, {
    required bool canEvent,
    required bool canTask,
    required double popoverWidth,
    required ValueChanged<bool> onOpenChanged,
  }) {
    return AddTypeButton(
      id: 'calendar-add',
      buttonKey: Key('calendar-add-$id'),
      sheetKey: Key('calendar-add-sheet-$id'),
      kinds: [if (canEvent) AddKind.event, if (canTask) AddKind.task],
      onOpenChanged: onOpenChanged,
      popoverWidth: popoverWidth,
      onPick: (k) =>
          unawaited(k == AddKind.event ? _newEvent(day) : _newTask(day)),
    );
  }

  /// The selected day: its items and the add buttons for that date.
  Widget _day(
    BuildContext context, {
    required Tokens t,
    required DateTime clock,
    required DateTime day,
    required DayBucket? bucket,
  }) {
    final kinds = [if (_canEvent) AddKind.event, if (_canTask) AddKind.task];
    return CardBox(
      key: const Key('calendar-day-card'),
      padding: EdgeInsets.all(t.space.cardPadding),
      child: DayCard(
        state: state,
        feed: widget.feed,
        label: dayLabel(day, clock),
        bucket: bucket,
        emptyKey: const Key('calendar-empty'),
        // A day a search or Filter emptied says so in the shared caption.
        emptyText: _filter.narrowing
            ? EmptyText.noMatches
            : EmptyText.nothingOnThisDay,
        eventRowKey: (o) => Key('calendar-event-${o.event.uid}'),
        taskRowKey: (k) => Key('calendar-task-${k.task.uid}'),
        action: kinds.isEmpty
            ? null
            : AddTypeButton(
                id: 'calendar-day-add',
                buttonKey: const Key('calendar-add-day'),
                sheetKey: const Key('calendar-add-day-sheet'),
                kinds: kinds,
                onPick: (k) => unawaited(
                  k == AddKind.event ? _newEvent(day) : _newTask(day),
                ),
              ),
      ),
    );
  }
}
