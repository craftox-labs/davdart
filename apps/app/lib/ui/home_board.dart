import 'dot_badge.dart';

import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart' show wallDay, wallNow;
import '../state/key_nav.dart';
import '../state/note_drag.dart';
import '../theme/tokens.dart';
import 'board_layout.dart';
import 'card_properties.dart';
import 'chips.dart' show priorityColorOf;
import 'drag_drop.dart';
import 'key_nav_ui.dart';
import 'list_page_parts.dart' show ListToolbar, ViewSearch;
import 'menu_button.dart';
import 'new_note_dialog.dart';
import 'note_menu.dart';
import 'add_type_button.dart';
import 'parts.dart' show field;
import 'empty_state.dart';
import 'card_box.dart';
import 'select_box.dart';
import 'count_badge.dart';
import 'task_parts.dart' show dueDayLabel;
import 'theme.dart';

/// The glyph of an item's kind: a document for a note, a checklist (the rail icon) for a
/// task, the board glyph for a card.
IconData kindIcon(bool isTask, {bool card = false}) => card
    ? FLucideIcons.squareKanban
    : isTask
    ? FLucideIcons.listChecks
    : FLucideIcons.fileText;

/// The glyph of an event.
const IconData eventKindIcon = FLucideIcons.calendar;

/// Most tags a board card lists; the rest show as "+N".
const boardCardMaxTags = 2;

/// The first two lines' worth of a note body for a card: markdown noise
/// stripped lightly, whitespace collapsed. Empty when there is no body.
String noteSnippet(String body) => body
    .replaceAll(RegExp(r'^\s*#+\s*', multiLine: true), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// A plan item's card title: its summary without the leading `item_id: `
/// slug (the slug is in the item view); the whole summary when it has none.
String _cardTitle(Note note, PlanItem plan) {
  final id = plan.itemId;
  final s = note.summary;
  if (id != null && s.startsWith('$id:')) {
    final rest = s.substring(id.length + 1).trim();
    if (rest.isNotEmpty) return rest;
  }
  return s;
}

/// Publishes the Home board's cards (column by column) as the keyboard rows
/// of the Home grid; a collapsed Board is skipped at move time.
void publishBoardNav(AppState state, {bool wholeSpace = false}) {
  final cols = state.homeColumns(wholeSpace: wholeSpace);
  final open = cols.isEmpty ? '' : boardDefaultOpen(cols);
  state.nav.publishHome('board', [
    for (final (name, items) in cols)
      for (final i in boardCapped(
        name,
        items,
        (i) => i.lastModified,
        showAll: state.nav.boardOpen[boardDoneAllKey] ?? false,
      ))
        NavEntry(
          'card-${i.uid}',
          uid: i.uid,
          block: 'col:$name',
          open: (mode) async {
            await state.openNote(i.uid, mode: mode);
          },
          hidden: () =>
              state.nav.boardAccordion &&
              !(state.nav.boardOpen[name] ?? name == open),
        ),
  ]);
}

/// The Board: the cards (notes marked as cards) that have a status, grouped
/// by the fixed status set, in the shared [BoardLayout]. Tasks and plain notes
/// are not on it. The cards are rows of the keyboard grid; [wholeSpace] is
/// Home's workspace view (no project or folder scope).
class HomeBoard extends StatelessWidget {
  const HomeBoard({
    super.key,
    required this.state,
    this.embedded = false,
    this.wholeSpace = false,
  });
  final AppState state;

  /// Phone Home: the accordion sizes to its content and does not scroll, so
  /// a parent scroll view carries it with the strip.
  final bool embedded;
  final bool wholeSpace;

  @override
  Widget build(BuildContext context) {
    if (state.error != null && state.notes.isEmpty) {
      return EmptyState(state.error!, centered: true, error: true);
    }
    final cols = state.homeColumns(wholeSpace: wholeSpace);
    // Narrow: the toolbar stacks (search above Filter), as on the list pages.
    return LayoutBuilder(
      builder: (context, box) {
        final toolbar = _toolbar(
          context,
          wide: box.maxWidth >= Tokens.tableBreakpoint,
        );
        // No columns is never a blank board: it is either a Space still
        // loading (say a project page restored with its Board tab while the
        // server is reached), work items with nothing in a status yet, or a
        // search and Filter that keep nothing.
        final filtering =
            state.boardQuery.trim().isNotEmpty || state.tag != null;
        final noMatches =
            filtering && state.homeItemsIn(wholeSpace: wholeSpace).isEmpty;
        final hasItems =
            (wholeSpace ? state.notes.isNotEmpty : state.filtered.isNotEmpty) ||
            state.tasks.isNotEmpty;
        // The board keeps its one shape: an empty board (or one the search and
        // Filter keep nothing from) hands the layout its state in [empty]
        // rather than a second tree, so the toolbar keeps the search field's
        // focus while a query is typed.
        final empty = !noMatches && cols.isNotEmpty
            ? null
            : noMatches
            ? const EmptyState(
                EmptyText.noMatches,
                key: Key('board-no-match'),
                centered: true,
              )
            : EmptyState(
                state.loading
                    ? 'Loading…'
                    : hasItems
                    ? 'No cards yet. Add one with +, or convert a note to a card.'
                    : EmptyText.noNotes,
                key: const Key('board-empty'),
                centered: true,
              );
        return BoardLayout<BoardItem>(
          cols: empty == null ? cols : const [],
          header: toolbar,
          empty: empty,
          openMap: state.nav.boardOpen,
          modified: (i) => i.lastModified,
          embedded: embedded,
          dot: (n) => n == otherColumn ? null : n,
          onShowAll: () => publishBoardNav(state, wholeSpace: wholeSpace),
          onAccordion: (a) => state.nav.boardAccordion = a,
          wrap: (name, child) => _drop(name, context, child),
          headerAction: (name) => _addButton(context, name),
          idOf: (i) => i.uid,
          itemBuilder: (name, i, compact) => _CardDrop(
            // Done is ordered by time and Other is not a status, so only the
            // other columns take a position (phone sections included).
            enabled: name != 'done' && name != otherColumn,
            accepts: (d) => _canDropOn(d, i, name),
            onDrop: (d, after) => _dropAt(name, i.uid, d, after),
            child: _Card(state: state, item: i, column: name, compact: compact),
          ),
        );
      },
    );
  }

  /// How many Filter choices narrow the board (the tag; the search is not
  /// one).
  int get _filterCount => state.tag == null ? 0 : 1;

  /// The board's toolbar: the shared ListToolbar with the scope's search (the
  /// one matcher, AppState.matches) and a Filter over what the board already
  /// filters by: its tags.
  Widget _toolbar(BuildContext context, {required bool wide}) {
    final tags = {...state.tags}.toList()..sort();
    final search = ViewSearch(
      key: const Key('board-search'),
      nav: state.nav,
      field: (focus) => field(
        controller: state.boardSearchController,
        focusNode: focus,
        hint: 'Search the board',
        prefixIcon: FLucideIcons.search,
        onChange: state.setBoardQuery,
      ),
    );
    final filter = ToolbarMenuButton(
      keyName: 'board-filter',
      icon: FLucideIcons.listFilter,
      label: 'Filter',
      badge: _filterCount,
      sections: [
        if (tags.isNotEmpty)
          MenuSection('Tag', [
            for (final tag in tags)
              MenuChoice(
                'tag-$tag',
                tag,
                checked: state.tag == tag,
                onPress: () => state.setTag(tag),
              ),
          ]),
        if (_filterCount > 0)
          MenuSection('Reset', [
            MenuChoice(
              'clear',
              'Clear filters',
              checked: false,
              onPress: () {
                if (state.tag != null) state.setTag(state.tag);
              },
            ),
          ]),
      ],
    );
    return ListToolbar(search: search, buttons: [filter], wide: wide);
  }

  /// Whether [d] can be dropped on the card [target] of [column]: same rules
  /// as the column, but a card of its own column may be reordered.
  bool _canDropOn(NoteDrag d, BoardItem target, String column) {
    if (d.uid == target.uid) return false;
    final item = state.findItem(d.uid);
    return item is Note && state.editable && isCard(item);
  }

  /// Places the dragged card before or after the card [targetUid] of
  /// [column] (a different column also changes its status).
  void _dropAt(String column, String targetUid, NoteDrag d, bool after) {
    final cards = [
      for (final (name, items) in state.homeColumns(
        all: true,
        wholeSpace: wholeSpace,
      ))
        if (name == column)
          for (final i in items)
            if (i.uid != d.uid) i.uid,
    ];
    final at = cards.indexOf(targetUid);
    if (at < 0) return;
    state.placeBoardItem(
      d.uid,
      column,
      index: after ? at + 1 : at,
      wholeSpace: wholeSpace,
    );
  }

  /// The plus at the right of a column's header: add a card in that status.
  /// Other is not a status, so it has none.
  Widget? _addButton(BuildContext context, String name) {
    if (name == otherColumn || !state.editable) return null;
    return AddTypeButton(
      id: 'board-add',
      buttonKey: Key('board-add-$name'),
      sheetKey: Key('board-add-sheet-$name'),
      suffix: ' in $name',
      kinds: const [AddKind.card],
      onPick: (_) =>
          showNewNoteDialog(context, state, card: true, status: name),
    );
  }

  /// A column is a drop target that sets the dropped item's status (a task
  /// by its board status, a note by its status line); right-click adds a note
  /// in that status.
  Widget _drop(String name, BuildContext context, Widget column) {
    // Other holds words outside the fixed set: it is not a status to drop on.
    if (name == otherColumn) return column;
    return NoteDropTarget(
      key: Key('board-drop-$name'),
      accepts: (d) {
        final item = state.findItem(d.uid);
        return item is Note &&
            state.editable &&
            isCard(item) &&
            PlanItem.fromNote(item).status != name;
      },
      onDrop: (d) => state.placeBoardItem(d.uid, name, wholeSpace: wholeSpace),
      child: ActionContextMenu(
        // On a phone a long press belongs to the cards and their grips, not
        // to the column behind them.
        touchMenu: !state.narrow,
        groups: [
          if (state.editable)
            [
              NoteMenuItem(
                'New card in $name…',
                AddKind.card.icon,
                () =>
                    showNewNoteDialog(context, state, card: true, status: name),
                key: Key('menu-board-new-$name'),
              ),
            ],
        ],
        child: column,
      ),
    );
  }
}

/// A card as a drop target within its column: while a card is dragged over
/// it, a line shows above or below it (upper or lower half) where the card
/// would land.
class _CardDrop extends StatefulWidget {
  const _CardDrop({
    required this.enabled,
    required this.accepts,
    required this.onDrop,
    required this.child,
  });
  final bool enabled;
  final bool Function(NoteDrag d) accepts;
  final void Function(NoteDrag d, bool after) onDrop;
  final Widget child;

  @override
  State<_CardDrop> createState() => _CardDropState();
}

class _CardDropState extends State<_CardDrop> {
  bool _after = false;

  bool _isAfter(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return _after;
    return box.globalToLocal(global).dy > box.size.height / 2;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final t = tokensOf(context);
    return DragTarget<NoteDrag>(
      onWillAcceptWithDetails: (d) => widget.accepts(d.data),
      onMove: (d) {
        final a = _isAfter(d.offset);
        if (a != _after) setState(() => _after = a);
      },
      onAcceptWithDetails: (d) => widget.onDrop(d.data, _isAfter(d.offset)),
      builder: (context, candidates, _) => Stack(
        children: [
          widget.child,
          if (candidates.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              top: _after ? null : 0,
              bottom: _after ? 0 : null,
              child: IgnorePointer(
                child: Container(
                  key: Key(_after ? 'drop-line-after' : 'drop-line-before'),
                  height: t.borders.focus,
                  color: t.accent,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.state,
    required this.item,
    required this.column,
    required this.compact,
  });
  final AppState state;
  final BoardItem item;
  final String column;

  /// Narrow layout: no snippet or tag names; the footer keeps kind, the
  /// priority flag (no word), due and tag count.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final note = item.note!;
    final selected = state.peekUid == note.uid;
    final picked = state.isSelected(item.uid);
    final plan = PlanItem.fromNote(note);
    final allTags = state.noteTagsOf(note);
    final shownTags = compact
        ? const <String>[]
        : allTags.take(boardCardMaxTags).toList();
    final moreTags = allTags.length - shownTags.length;
    // A card's folder is the one it sits in, relative to the scope (the
    // project on its Board tab); the scope folder itself is not shown.
    final home = compact ? null : state.folderOf(item.uid);
    final folder = home == null || home.uid == state.scopeUid
        ? null
        : home.summary;
    final snippet = compact ? '' : noteSnippet(plan.text);
    // Phone and desktop share one title size (one step under the old desktop
    // title).
    final titleStyle = t.type.bodyStrong;
    final title = Text(_cardTitle(note, plan), style: titleStyle);
    final bucket = plan.priorityWord;
    final footer = _footer(
      t,
      bucket: bucket,
      due: column == 'done' ? null : plan.due,
      progress: state.cardProgress(note.uid),
      tags: shownTags,
      moreTags: moreTags,
      tagCount: allTags.length,
      folder: folder,
      compact: compact,
    );
    // Title and body read as one block (xs gaps); the footer stands off from
    // it by the card padding (lg).
    final bodyItems = <Widget>[
      if (snippet.isNotEmpty)
        Text(
          snippet,
          key: Key('card-snippet-${item.uid}'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: t.type.bodyStyle.copyWith(color: t.muted),
        ),
    ];
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (state.selecting) ...[
              SelectBox(
                key: Key('select-${item.uid}'),
                selected: picked,
                label: item.title,
                onToggle: () => state.toggleSelected(item.uid),
              ),
              SizedBox(width: t.space.inlineGap),
            ],
            Flexible(child: title),
            UnseenDot(state: state, uid: item.uid),
            AssigneeLabel(state: state, uid: item.uid),
          ],
        ),
        if (bodyItems.isNotEmpty) SizedBox(height: t.space.tileGap),
        for (var i = 0; i < bodyItems.length; i++) ...[
          if (i > 0) SizedBox(height: t.space.tileGap),
          bodyItems[i],
        ],
        SizedBox(height: t.space.cardGap),
        footer,
      ],
    );
    final card = CardBox(
      selected: selected || picked,
      onTap: () {
        if (state.selectClick(item.uid)) return;
        state.clickNote(item.uid);
      },
      padding: compact
          ? EdgeInsets.fromLTRB(
              t.space.cardGap,
              t.space.cardGap,
              t.space.huge,
              t.space.cardGap,
            )
          : null,
      child: body,
    );
    final draggable = NoteDraggable(
      uid: item.uid,
      source: NoteDragSource.board,
      atPointer: true,
      label: item.title,
      // On the phone the card itself does not drag (a touch scrolls, a long
      // press opens the menu); the grip does.
      child: _keyRow(t, card),
    );
    final menu = NoteContextMenu(
      pickable: true,
      state: state,
      uid: item.uid,
      items: [
        if (state.editable && column != otherColumn)
          NoteMenuItem(
            'New card in $column…',
            AddKind.card.icon,
            () => showNewNoteDialog(context, state, card: true, status: column),
            key: Key('menu-card-new-$column'),
          ),
      ],
      child: draggable,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: t.space.cardGap),
      child: Opacity(
        opacity: item.canceled || column == 'canceled' ? t.dimmed : 1,
        // The grip sits beside the menu, not inside it: a press on the grip
        // never reaches the card's long press or tap, so holding it for any
        // length of time still lets the card be dragged.
        child: compact ? Stack(children: [menu, _grip(t)]) : menu,
      ),
    );
  }

  /// The phone drag grip: a full-height strip at the right edge, a touch
  /// target of its own.
  Widget _grip(Tokens t) => Positioned(
    top: 0,
    right: 0,
    bottom: 0,
    child: NoteDraggable(
      uid: item.uid,
      source: NoteDragSource.board,
      atPointer: true,
      handle: true,
      label: item.title,
      child: SizedBox(
        key: Key('card-grip-${item.uid}'),
        width: t.sizes.touchTarget,
        child: Center(
          child: Icon(
            FLucideIcons.gripVertical,
            size: t.icons.sm,
            color: t.muted,
          ),
        ),
      ),
    ),
  );

  /// The footer row, left-aligned with the title: kind, priority, due, tags,
  /// and the folder at the right end. Phones show the priority flag without
  /// its word, and list tags as an icon with the count.
  Widget _footer(
    Tokens t, {
    required String? bucket,
    required DateTime? due,
    required CardTaskProgress progress,
    required List<String> tags,
    required int moreTags,
    required int tagCount,
    required String? folder,
    required bool compact,
  }) {
    final uid = item.uid;
    final small = t.type.captionStyle;
    Widget pair(IconData icon, Widget text, Color color, {Key? key}) => Row(
      key: key,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: t.icons.sm, color: color),
        SizedBox(width: t.space.inlineGapTight),
        Flexible(child: text),
      ],
    );
    Text txt(String s, Color c, {Key? key}) => Text(
      s,
      key: key,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: small.copyWith(color: c),
    );
    final gap = SizedBox(width: t.space.cardPadding);
    final now = DateTime.now();
    final late = due != null && due.isBefore(wallDay(wallNow(now)));
    final parts = <Widget>[
      Icon(
        kindIcon(false, card: true),
        key: Key('card-kind-$uid'),
        size: t.icons.sm,
        color: t.muted,
      ),
      if (bucket != null) ...[
        gap,
        Row(
          key: Key('card-priority-$uid'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              FLucideIcons.flag,
              size: t.icons.sm,
              color: priorityColorOf(t, bucket),
            ),
            if (!compact) ...[
              SizedBox(width: t.space.inlineGapTight),
              Flexible(
                child: txt(
                  '${bucket[0].toUpperCase()}${bucket.substring(1)}',
                  priorityColorOf(t, bucket),
                ),
              ),
            ],
          ],
        ),
      ],
      if (due != null) ...[
        gap,
        pair(
          FLucideIcons.calendar,
          txt(dueDayLabel(due, now), late ? t.dangerTone : t.muted),
          late ? t.dangerTone : t.muted,
          key: Key('card-due-$uid'),
        ),
      ],
      if (progress.label != null) ...[
        gap,
        pair(
          FLucideIcons.listChecks,
          txt(progress.label!, t.muted),
          t.muted,
          key: Key('card-progress-$uid'),
        ),
      ],
      if (compact && tagCount > 0) ...[
        gap,
        pair(
          FLucideIcons.tag,
          CountBadge(tagCount, key: Key('card-tag-count-$uid')),
          t.muted,
        ),
      ],
      if (tags.isNotEmpty) ...[
        gap,
        Flexible(
          child: txt(
            [
              for (final g in tags) '#$g',
              if (moreTags > 0) '+$moreTags',
            ].join(' '),
            t.muted,
            key: Key('card-tags-$uid'),
          ),
        ),
      ],
    ];
    final label = [
      'Card',
      if (bucket != null) '$bucket priority',
      if (due != null) 'due ${dueDayLabel(due, now)}',
      if (progress.label != null) '${progress.done} of ${progress.total} tasks',
      if (tagCount > 0) 'tags ${tags.isEmpty ? '$tagCount' : tags.join(', ')}',
      if (folder != null) 'in $folder',
    ].join(', ');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Semantics(
            label: label,
            excludeSemantics: true,
            child: LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  // The left group takes the row; the folder sits at the
                  // right end (capped, so a long name cannot squeeze the
                  // tags).
                  Expanded(child: Row(children: parts)),
                  if (folder != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.4),
                      child: Padding(
                        padding: EdgeInsets.only(left: t.space.cardPadding),
                        child: pair(
                          FLucideIcons.folder,
                          txt(folder, t.muted),
                          t.muted,
                          key: Key('card-folder-$uid'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        // The card's properties, from the overflow button (no rows added to
        // the card itself).
        if (state.editable) ...[
          SizedBox(width: t.space.inlineGapTight),
          CardProperties(state: state, uid: item.uid),
        ],
      ],
    );
  }

  Widget _keyRow(Tokens t, Widget child) => NavRow(
    key: ValueKey('nav-card-${item.uid}'),
    nav: state.nav,
    list: KeyNav.homeList,
    id: 'card-${item.uid}',
    radius: t.radii.card,
    child: child,
  );
}
