import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../theme/tokens.dart';
import 'activity_section.dart';
import 'collapsible_section.dart';
import 'comments_section.dart';
import 'grid.dart';
import 'item_sections.dart';
import 'parts.dart';
import 'property/property_row.dart';
import 'theme.dart';

/// The Properties section of an item page, the same for a note, a task and an
/// event: the standard [rows], then, when there are any, the [extraRows]
/// (item_id, decided_by, github_ref and any other header field) in a
/// collapsed "More fields" group. [after] sits under the rows inside the
/// section (an event's series notes).
///
/// The collapsed state is remembered under [prefKey]; [initiallyCollapsed]
/// applies until the user has chosen.
class PropertiesSection extends StatelessWidget {
  const PropertiesSection({
    super.key,
    required this.state,
    required this.rows,
    this.extraRows = const [],
    this.after = const [],
    this.initiallyCollapsed = false,
    this.prefKey = 'davdart.item-properties-collapsed.v1',
  });
  final AppState state;
  final List<Widget> rows;
  final List<Widget> extraRows;
  final List<Widget> after;
  final bool initiallyCollapsed;
  final String prefKey;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return CollapsibleSection(
      key: const Key('properties-section'),
      id: 'properties',
      title: ItemSection.properties,
      prefs: state.prefs,
      prefKey: prefKey,
      initiallyCollapsed: initiallyCollapsed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PropertySection(rows: rows),
          if (extraRows.isNotEmpty) ...[
            SizedBox(height: t.space.cardGap),
            CollapsibleSection(
              key: const Key('more-fields-section'),
              id: 'more-fields',
              title: ItemSection.moreFields,
              count: extraRows.length,
              prefs: state.prefs,
              prefKey: 'davdart.item-more-fields-collapsed.v1',
              initiallyCollapsed: true,
              child: PropertySection(rows: extraRows),
            ),
          ],
          ...after,
        ],
      ),
    );
  }
}

/// The page body of a note, task or event: one shared layout.
///
/// Wide (the main area's full page, at least [Tokens.gridBreakpoint] wide) it
/// is two columns on the [Grid12], each scrolling on its own: the left holds
/// the [header] (title row) and the text ([body], [bodyAfter], [footer]); the
/// right rail holds Properties, then Comments (the composer pinned at the
/// rail's foot) and Activity. The peek pane and narrow layouts keep one
/// column: Properties (collapsed by default), the text, Comments, Activity.
///
/// [discussion] false leaves Comments and Activity out (a note being edited).
class ItemPageBody extends StatefulWidget {
  const ItemPageBody({
    super.key,
    required this.state,
    required this.uid,
    required this.area,
    required this.full,
    required this.crumb,
    required this.header,
    required this.properties,
    required this.body,
    this.bodyAfter = const [],
    this.footer = const [],
    this.discussion = true,
    this.selectable = true,
    this.bodyKey,
  });
  final AppState state;
  final String uid;

  /// The pane showing this page: its keyboard scrolling goes to it.
  final NavArea area;

  /// The main area's full page (not the peek pane).
  final bool full;

  /// The link to the parent, above the title row.
  final Widget crumb;

  /// The title row; told whether it sits in the left column.
  final Widget Function(bool column) header;

  /// The Properties section (a [PropertiesSection]), built for the mode:
  /// [initiallyCollapsed] and its pref key differ between the two layouts.
  final Widget Function(bool wide) properties;

  /// The text: title field's body, description or note editor.
  final List<Widget> body;

  /// Under the text: child tasks.
  final List<Widget> bodyAfter;

  /// At the end of the left column (one column: after Activity): earlier
  /// versions.
  final List<Widget> footer;
  final bool discussion;

  /// Lets the text be selected (off while an edit buffer is open).
  final bool selectable;

  /// Key of the content column.
  final Key? bodyKey;

  @override
  State<ItemPageBody> createState() => _ItemPageBodyState();
}

class _ItemPageBodyState extends State<ItemPageBody> {
  final _rail = ScrollController();

  @override
  void dispose() {
    _rail.dispose();
    super.dispose();
  }

  AppState get _state => widget.state;
  String get _uid => widget.uid;

  Widget _gap(BuildContext context, [double? h]) =>
      SizedBox(height: h ?? tokensOf(context).space.sectionGap);

  /// Comments, then Activity.
  List<Widget> _discussion(BuildContext context, {required bool pinned}) {
    final t = tokensOf(context);
    return [
      CommentsSection(state: _state, uid: _uid, composer: !pinned),
      SizedBox(height: t.space.itemSectionGap),
      ActivitySection(state: _state, uid: _uid),
    ];
  }

  Widget _oneColumn(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      children: [
        widget.crumb,
        widget.header(false),
        Expanded(
          child: SelectableBody(
            enabled: widget.selectable,
            child: SingleChildScrollView(
              controller: _state.nav.pageScroll(widget.area),
              padding: EdgeInsets.fromLTRB(
                t.space.itemPaddingH,
                t.space.itemPaddingTop,
                t.space.itemPaddingH,
                t.space.itemPaddingBottom,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: t.sizes.pageMax),
                  child: Column(
                    key: widget.bodyKey,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      widget.properties(false),
                      _gap(context),
                      ...widget.body,
                      for (final w in widget.bodyAfter) ...[_gap(context), w],
                      if (widget.discussion) ...[
                        _gap(context),
                        ..._discussion(context, pinned: false),
                      ],
                      for (final w in widget.footer) ...[_gap(context), w],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _twoColumns(BuildContext context) {
    final t = tokensOf(context);
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.header(true),
        Expanded(
          child: SingleChildScrollView(
            controller: _state.nav.pageScroll(widget.area),
            padding: EdgeInsets.fromLTRB(
              t.space.itemPaddingH,
              t.space.itemPaddingTop,
              0,
              t.space.itemPaddingBottom,
            ),
            child: Column(
              key: widget.bodyKey,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...widget.body,
                for (final w in widget.bodyAfter) ...[_gap(context), w],
                for (final w in widget.footer) ...[_gap(context), w],
              ],
            ),
          ),
        ),
      ],
    );
    final rail = Column(
      key: const Key('item-rail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: const Key('item-rail-scroll'),
            controller: _rail,
            padding: EdgeInsets.fromLTRB(
              0,
              t.space.itemPaddingTop,
              t.space.itemPaddingH,
              t.space.itemSectionGap,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.properties(true),
                if (widget.discussion) ...[
                  _gap(context),
                  ..._discussion(context, pinned: true),
                ],
              ],
            ),
          ),
        ),
        if (widget.discussion)
          Padding(
            key: const Key('item-rail-composer'),
            padding: EdgeInsets.fromLTRB(
              0,
              t.space.rowGap,
              t.space.itemPaddingH,
              t.space.cardGap,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight:
                    MediaQuery.sizeOf(context).height *
                    t.sizes.railComposerMaxFraction,
              ),
              child: SingleChildScrollView(
                child: ThreadComposer(state: _state, uid: _uid),
              ),
            ),
          ),
      ],
    );
    return Column(
      children: [
        widget.crumb,
        Expanded(
          child: SelectableBody(
            enabled: widget.selectable,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: t.sizes.pageMax),
                child: Grid12(
                  collapse: false,
                  fill: true,
                  cells: [
                    GridCell(span: 7, child: left),
                    GridCell(span: 5, child: rail),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) =>
        widget.full &&
            !narrowLayout(context) &&
            c.maxWidth >= Tokens.gridBreakpoint
        ? _twoColumns(context)
        : _oneColumn(context),
  );
}
