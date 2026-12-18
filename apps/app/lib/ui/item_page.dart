import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../theme/tokens.dart';
import 'activity_section.dart';
import 'collapsible_section.dart';
import 'comments_section.dart';
import 'grid.dart';
import 'item_sections.dart';
import 'chips.dart' show LabelChip;
import 'parts.dart';
import 'property/property_defs.dart' show PropertyDef;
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
            SizedBox(height: t.space.sectionStackGap),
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

/// A chip under the title on the phone: [child] on its own size, inside a
/// touch-sized hit area (the chip taps open a picker).
class ItemChip extends StatelessWidget {
  const ItemChip({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final m = tokensOf(context).sizes.touchTarget;
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: m, minHeight: m),
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: child,
      ),
    );
  }
}

/// The phone chip of a property with no value: the row's own label and value
/// ("Status —"), muted, at the size of a filled chip, so the picker it opens
/// stays reachable.
class UnsetChip extends StatelessWidget {
  const UnsetChip(this.def, {super.key});
  final PropertyDef def;

  @override
  Widget build(BuildContext context) => ItemChip(
    child: LabelChip(
      '${def.label} $unsetValue',
      color: tokensOf(context).muted,
    ),
  );
}

/// The page body of a note, task or event: one shared layout.
///
/// Wide (the main area's full page, at least [Tokens.gridBreakpoint] wide) it
/// is two columns on the [Grid12], each scrolling on its own: the left holds
/// the [header] (title row), Properties and the text ([body], [bodyAfter],
/// [footer]); Activity (collapsed) closes it; the right rail holds Comments (composer on top).
/// The peek pane and narrow layouts keep one column: Properties, the text, Comments, Activity.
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
    this.chips = const [],
  });
  final AppState state;
  final String uid;

  /// Compact status and date chips (the shared pills) shown right under the
  /// title on the narrow layout, which then reads title, chips, text,
  /// Properties, Comments. Wide and peek layouts ignore them.
  final List<Widget> chips;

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

  Widget _gap(BuildContext context) =>
      SizedBox(height: tokensOf(context).space.sectionStackGap);

  /// Comments, then Activity.
  List<Widget> _discussion(BuildContext context) => [
    CommentsSection(state: _state, uid: _uid),
    _gap(context),
    ActivitySection(state: _state, uid: _uid),
  ];

  Widget _oneColumn(BuildContext context) {
    final t = tokensOf(context);
    final phone = narrowLayout(context);
    final chips = phone ? widget.chips : const <Widget>[];
    final properties = [widget.properties(false), _gap(context)];
    return Column(
      children: [
        widget.crumb,
        widget.header(false),
        if (chips.isNotEmpty)
          Padding(
            key: const Key('item-chips'),
            padding: EdgeInsets.symmetric(horizontal: t.space.itemPaddingH),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: t.space.inlineGap,
                runSpacing: t.space.inlineGap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: chips,
              ),
            ),
          ),
        Expanded(
          child: SelectableBody(
            enabled: widget.selectable,
            child: SingleChildScrollView(
              controller: _state.nav.pageScroll(widget.area),
              padding: EdgeInsets.fromLTRB(
                t.space.itemPaddingH,
                t.space.itemPaddingTop,
                t.space.itemPaddingH,
                t.space.itemPaddingBottom + fabInset(context),
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: t.sizes.pageMax),
                  child: Column(
                    key: widget.bodyKey,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!phone) ...properties,
                      ...widget.body,
                      for (final w in widget.bodyAfter) ...[_gap(context), w],
                      if (phone) ...[_gap(context), ...properties.take(1)],
                      if (widget.discussion) ...[
                        _gap(context),
                        ..._discussion(context),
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
              t.space.itemPaddingBottom + fabInset(context),
            ),
            child: Column(
              key: widget.bodyKey,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                widget.properties(true),
                _gap(context),
                ...widget.body,
                for (final w in widget.bodyAfter) ...[_gap(context), w],
                if (widget.discussion) ...[
                  _gap(context),
                  ActivitySection(state: _state, uid: _uid),
                ],
                for (final w in widget.footer) ...[_gap(context), w],
              ],
            ),
          ),
        ),
      ],
    );
    final rail = SingleChildScrollView(
      key: const Key('item-rail-scroll'),
      controller: _rail,
      padding: EdgeInsets.fromLTRB(
        0,
        t.space.itemPaddingTop,
        t.space.itemPaddingH,
        t.space.itemPaddingBottom + fabInset(context),
      ),
      child: Column(
        key: const Key('item-rail'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.discussion) CommentsSection(state: _state, uid: _uid),
        ],
      ),
    );
    return Column(
      children: [
        widget.crumb,
        Expanded(
          child: SelectableBody(
            enabled: widget.selectable,
            // Two columns run the full width like the Home grid, capped at
            // the same `contentMax` and left-aligned beyond it; only the
            // single-column text keeps the narrower readable `pageMax`.
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: t.sizes.contentMax),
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
