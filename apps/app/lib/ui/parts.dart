import 'package:davdart/davdart.dart' show Note;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show LogicalKeyboardKey, TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'app_row.dart';
import 'list_page_parts.dart' show ListLead;
import 'overflow_tip.dart';
import 'theme.dart';

/// A small icon-only button with a hover tooltip.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPress,
    this.compact = false,
    this.outlined = false,
    this.spinning = false,
  });

  /// Rotates the icon continuously while true (a refresh in progress).
  final bool spinning;

  /// Extra-small button, for dense bars such as the top bar.
  final bool compact;

  /// Drawn as the toolbar's outlined button, at the toolbar controls' height
  /// (the shape [ToolbarMenuButton] uses), rather than a quiet ghost square.
  final bool outlined;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) => FTooltip(
    tipBuilder: (_, _) => Text(tooltip),
    child: touchBox(
      context,
      square: true,
      FButton.icon(
        variant: outlined ? FButtonVariant.outline : FButtonVariant.ghost,
        size: compact
            ? FButtonSizeVariant.xs
            : outlined
            ? FButtonSizeVariant.md
            : FButtonSizeVariant.sm,
        semanticsLabel: tooltip,
        onPress: onPress,
        child: spinning ? SpinIcon(icon) : Icon(icon),
      ),
    ),
  );
}

/// The one Edit button: a pencil icon button with the "Edit" tooltip. The
/// item detail header and the About card both use it.
class EditAction extends StatelessWidget {
  const EditAction({
    super.key,
    required this.onPress,
    this.compact = false,
    this.tooltip = 'Edit',
  });
  final VoidCallback? onPress;
  final bool compact;
  final String tooltip;

  @override
  Widget build(BuildContext context) => IconAction(
    compact: compact,
    tooltip: tooltip,
    icon: FLucideIcons.pencil,
    onPress: onPress,
  );
}

/// An icon that turns continuously while it is mounted; callers mount it only
/// while busy, so no ticker runs when idle. Still under reduced motion.
class SpinIcon extends StatefulWidget {
  const SpinIcon(this.icon, {super.key});
  final IconData icon;

  @override
  State<SpinIcon> createState() => _SpinIconState();
}

class _SpinIconState extends State<SpinIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.duration = tokensOf(context).motion.spin;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _c, child: Icon(widget.icon));
}

/// The one plain list row: an icon, the title (cut short with a tooltip), a
/// quiet note on the right; a tap opens the item. Home's cards and a
/// project's Overview share it.
class ItemRow extends StatelessWidget {
  const ItemRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onPress,
    this.note,
    this.noteError = false,
    this.trailing,
  });
  final IconData icon;

  /// A control after the note (a row action such as 'Today').
  final Widget? trailing;
  final String title;

  /// A short right-hand label (a day, "Overdue"); nothing when empty.
  final String? note;

  /// Colours the trailing caption with [Tokens.dangerTone] (an overdue due
  /// word) instead of the muted tone.
  final bool noteError;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final note = this.note ?? '';
    return AppRow(
      compact: true,
      onPress: onPress,
      // The note keeps its own width (capped at half the row, then cut);
      // the title takes everything else, so the note ends at the row's
      // right edge and the title grows with the card.
      child: LayoutBuilder(
        builder: (context, c) => Row(
          children: [
            ListLead(
              glyph: Icon(icon, size: t.icons.md, color: t.muted),
            ),
            Expanded(
              child: OverflowTip(
                title.isEmpty ? 'Untitled' : title,
                style: t.type.bodyStyle,
              ),
            ),
            if (note.isNotEmpty) ...[
              SizedBox(width: t.space.inlineGap),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: c.maxWidth / 2),
                child: Text(
                  note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.type.captionStyle.copyWith(
                    color: noteError ? t.dangerTone : t.muted,
                  ),
                ),
              ),
            ],
            if (trailing != null) ...[
              SizedBox(width: t.space.inlineGap),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// The one header row every pane starts with (side panel section title, top
/// bar, peek toolbar): [SizeTokens.paneHeader] tall with a hairline under it and
/// children centred, so rows side by side share top, centreline and bottom.
class PaneHeaderRow extends StatelessWidget {
  const PaneHeaderRow({
    super.key,
    required this.children,
    this.startPad,
    this.endPad,
    this.maxContentWidth,
  });
  final List<Widget> children;

  /// Horizontal insets; both default to the standard medium space.
  final double? startPad, endPad;

  /// The row's content is centred in a column this wide (the item page's
  /// content column), so its edges line up with the page below.
  final double? maxContentWidth;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: children,
    );
    return SizedBox(
      height: t.sizes.paneHeader,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: t.divider, width: t.borders.hairline),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: startPad ?? t.space.cardPadding,
            right: endPad ?? t.space.cardPadding,
          ),
          child: maxContentWidth == null
              ? row
              : Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxContentWidth!),
                    child: row,
                  ),
                ),
        ),
      ),
    );
  }
}

/// The title of a pane header row: one line, paneTitleStyle, with an
/// ellipsis and a full-text tooltip when it is cut off. Used for the side
/// panel section name, the item title in the main and peek panes and (as a
/// style) the Home breadcrumb, so they all read the same.
class PaneTitle extends StatelessWidget {
  const PaneTitle(
    this.text, {
    super.key,
    this.textKey,
    this.muted = false,
    this.strike = false,
    this.item = false,
  });
  final String text;
  final Key? textKey;
  final bool muted;
  final bool strike;

  /// The title of an open item: [itemTitleStyle], larger on a phone.
  final bool item;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return OverflowTip(
      text,
      textKey: textKey,
      style:
          (item
                  ? itemTitleStyle(context, muted: muted)
                  : paneTitleStyle(t, muted: muted))
              .copyWith(decoration: strike ? TextDecoration.lineThrough : null),
    );
  }
}

/// The title field of an item header while editing. Wide: the form field.
/// Narrow: plain text in the exact style of [PaneTitle], no box or border, so
/// the title looks the same in edit and preview and the row does not shift.
Widget itemTitleField(
  BuildContext context, {
  required TextEditingController controller,
}) => narrowLayout(context)
    ? _PlainTitleField(key: const Key('edit-title'), controller: controller)
    : field(
        key: const Key('edit-title'),
        controller: controller,
        hint: 'Title',
        autofocus: true,
      );

class _PlainTitleField extends StatefulWidget {
  const _PlainTitleField({super.key, required this.controller});
  final TextEditingController controller;

  @override
  State<_PlainTitleField> createState() => _PlainTitleFieldState();
}

class _PlainTitleFieldState extends State<_PlainTitleField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // What PaneTitle's Text shows: its style merged over the inherited
    // DefaultTextStyle (an EditableText does not inherit it by itself).
    final style = DefaultTextStyle.of(context).style
        .merge(itemTitleStyle(context));
    return Align(
      alignment: Alignment.centerLeft,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          // The hint, only while empty.
          ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) => widget.controller.text.isEmpty
                ? Text('Title', style: style.copyWith(color: t.muted))
                : const SizedBox.shrink(),
          ),
          EditableText(
            controller: widget.controller,
            focusNode: _focus,
            style: style,
            cursorColor: t.accent,
            backgroundCursorColor: t.muted,
            selectionColor: t.selectionFill,
            maxLines: 1,
            textInputAction: TextInputAction.done,
          ),
        ],
      ),
    );
  }
}

/// The header row of an item pane (note, task or event, in the main area or
/// the peek): optional Back arrow, the item [title] on one line (or the
/// [editor] field in its place while editing, so nothing jumps), then the
/// [actions] at the end. Body content starts directly under it.
class ItemHeader extends StatelessWidget {
  const ItemHeader({
    super.key,
    required this.title,
    required this.full,
    required this.inHeader,
    required this.onClose,
    required this.actions,
    this.editor,
    this.leading,
    this.strike = false,
    this.onTitleTap,
    this.column = false,
  });
  final String title;
  final bool full, inHeader, strike;

  /// The row sits in the left column of a two-column page, not over a
  /// centred, capped content column: it fills the column's width.
  final bool column;
  final VoidCallback onClose;
  final List<Widget> actions;

  /// The title field while the item is being edited.
  final Widget? editor;

  /// Makes the title itself the way into its inline field (an item whose text
  /// is edited in place).
  final VoidCallback? onTitleTap;

  /// Shown before the title when not editing (a task's checkbox).
  final Widget? leading;

  /// The title as text, or as the tap target that opens its inline field.
  Widget _title() {
    final text = Align(
      alignment: Alignment.centerLeft,
      child: PaneTitle(
        title,
        textKey: const Key('pane-title'),
        muted: strike,
        strike: strike,
        item: true,
      ),
    );
    final tap = onTitleTap;
    return tap == null ? text : FTappable(onPress: tap, child: text);
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // The narrow layout has the bottom bar's Back, so no arrow here.
    final back = !full && !inHeader && !narrowLayout(context);
    return PaneHeaderRow(
      key: const Key('peek-toolbar'),
      // Without a Back arrow the title lines up with the body's own padding.
      startPad: back ? t.space.inlineGapTight : t.space.itemPaddingH,
      // Wide: the title starts where the content column starts and the
      // actions end where it ends (the page below is centred and capped).
      endPad: back || column || narrowLayout(context)
          ? null
          : t.space.itemPaddingH,
      maxContentWidth: back || column || narrowLayout(context)
          ? null
          : t.sizes.pageMax,
      children: [
        if (back)
          IconAction(
            tooltip: 'Close',
            icon: FLucideIcons.arrowLeft,
            onPress: onClose,
          ),
        if (back) SizedBox(width: t.space.inlineGap),
        if (leading != null && editor == null) ...[
          leading!,
          SizedBox(width: t.space.cardPadding),
        ],
        Expanded(child: editor ?? _title()),
        SizedBox(width: t.space.cardPadding),
        ...actions,
      ],
    );
  }
}

/// The way back up from an item that sits inside another: one muted line
/// above the item's title row, `↑ parent name`, which opens the parent where
/// this item is shown. Muted, one line, ellipsized; the label's own row, so
/// the title row and its alignment do not change.
class ParentCrumb extends StatelessWidget {
  const ParentCrumb({
    super.key,
    required this.label,
    required this.onOpen,
    this.fullWidth = false,
  });
  final String label;
  final VoidCallback onOpen;

  /// True when the content below spans the pane (a list), so the crumb sits at
  /// the pane's left edge; false lines it up with the item page's column.
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return PaneHeaderRow(
      key: const Key('parent-crumb'),
      startPad: t.property.crumbInset,
      endPad: t.property.crumbInset,
      maxContentWidth: fullWidth || narrowLayout(context)
          ? null
          : t.sizes.pageMax,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: FTappable(
              onPress: onOpen,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    FLucideIcons.arrowUpToLine,
                    size: t.property.crumbIcon,
                    color: t.muted,
                  ),
                  SizedBox(width: t.property.crumbGap),
                  Flexible(
                    child: OverflowTip(
                      label,
                      textKey: const Key('parent-crumb-label'),
                      style: t.type.captionStyle.copyWith(color: t.muted),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The crumb for [uid], or nothing when it sits at the top level or only in a
/// folder or project (the page's Belongs to row says that): the crumb is for
/// a child of a task, event or note.
Widget parentCrumb(AppState state, String uid) {
  final parent = state.parentItemOf(uid);
  if (parent == null) return const SizedBox.shrink();
  final up = state.findItem(parent.uid);
  if (up is Note && AppState.isFolder(up)) return const SizedBox.shrink();
  return ParentCrumb(
    label: parent.label,
    onOpen: () => state.openParentOf(uid),
  );
}

/// The shared pane title text style (size and weight from the type tokens,
/// colour [Tokens.paneTitleColor], or muted).
TextStyle paneTitleStyle(Tokens t, {bool muted = false}) =>
    t.type.paneTitleStyle.copyWith(color: muted ? t.muted : t.paneTitleColor);

/// The title style of an open item (the row above its body): the pane title
/// on a wide layout, the page title ([TypeTokens.titleStyle]) on a phone,
/// where the pane title would be smaller than the section headings under it.
TextStyle itemTitleStyle(BuildContext context, {bool muted = false}) {
  final t = tokensOf(context);
  return narrowLayout(context)
      ? t.type.titleStyle.copyWith(color: muted ? t.muted : t.paneTitleColor)
      : paneTitleStyle(t, muted: muted);
}

/// Opens the one dialog frame: a title row with a close X (tooltip Close, a
/// touch-sized target on a phone), the scrolling [content], and a footer.
/// The X, Escape, a tap on the scrim and the phone's Back all close it, and
/// closing is always a cancel: nothing is saved.
///
/// The footer is the single primary action (Save, Create, Done), right-aligned
/// and full width on a phone; a [CancelButton] in [actions] is dropped unless
/// the dialog is [destructive] (a delete, removal or discard confirmation,
/// where the two-choice footer matters). A picker that applies on selection
/// passes no actions and has no footer.
///
/// While [busy] is true (a dialog that runs a server write) nothing closes
/// it: the X is disabled and Escape, Back and Cancel are ignored, and the
/// scrim never closes it.
Future<T?> showAppDialog<T>(
  BuildContext context, {
  required String title,
  required Widget content,
  required List<Widget> actions,
  double? width,
  bool destructive = false,
  ValueListenable<bool>? busy,
}) {
  final shown = destructive
      ? actions
      : [
          for (final a in actions)
            if (a is! CancelButton) a,
        ];
  return showFDialog<T>(
    context: context,
    // A dialog with a [busy] state ignores the scrim altogether: forui's
    // barrier pops the route without asking PopScope.
    barrierDismissible: busy == null,
    builder: (ctx, style, animation) => _DestructiveDialog(
      destructive: destructive,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: narrowLayout(ctx) ? 0 : tokensOf(ctx).space.cardPadding,
        ),
        child: _Busy(
          busy: busy,
          builder: (isBusy) => PopScope(
            canPop: !isBusy,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    Navigator.of(ctx).maybePop(),
              },
              child: Focus(
                autofocus: true,
                skipTraversal: true,
                child: FDialog(
                  animation: animation,
                  // forui insets every dialog by 40 px a side
                  // (FDialogStyle.insetPadding): on a phone that inset is the
                  // gutter itself.
                  style: narrowLayout(ctx)
                      ? FDialogStyleDelta.delta(
                          insetPadding: EdgeInsetsGeometryDelta.value(
                            EdgeInsets.symmetric(
                              horizontal: tokensOf(ctx).space.phoneDialogGutter,
                              vertical: tokensOf(ctx).space.phoneDialogInsetV,
                            ),
                          ),
                        )
                      : const FDialogStyleDelta.context(),
                  // On a phone the dialog fills the width the gutters leave; a
                  // dialog's own [width] cap is a desktop matter.
                  constraints: narrowLayout(ctx)
                      ? const BoxConstraints(
                          minWidth: double.infinity,
                          maxWidth: double.infinity,
                        )
                      : BoxConstraints(
                          maxWidth: width ?? tokensOf(ctx).sizes.dialogStandard,
                        ),
                  builder: (ctx, style) {
                    final t = tokensOf(ctx);
                    final narrow = narrowLayout(ctx);
                    final edge = narrow ? t.space.phoneDialogEdge : t.space.xxl;
                    return Padding(
                      // The title row starts the card's top inset below the edge
                      // (the dashboard cards' [SpaceTokens.cardInsetTop]).
                      padding: EdgeInsets.fromLTRB(
                        edge,
                        t.space.cardInsetTop,
                        edge,
                        edge,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(title, style: style.titleTextStyle),
                              ),
                              SizedBox(width: t.space.inlineGap),
                              IconAction(
                                key: const Key('dialog-close'),
                                tooltip: 'Close',
                                icon: FLucideIcons.x,
                                onPress: isBusy
                                    ? null
                                    : () => Navigator.of(ctx).maybePop(),
                              ),
                            ],
                          ),
                          SizedBox(height: t.space.lg),
                          Flexible(
                            child: SingleChildScrollView(
                              child: DefaultTextStyle.merge(
                                style: style.bodyTextStyle,
                                child: content,
                              ),
                            ),
                          ),
                          if (shown.isNotEmpty) ...[
                            SizedBox(height: t.space.xl),
                            if (narrow &&
                                (shown.length == 1 || shown.length > 2))
                              // Full width on a phone; the primary action is last
                              // in [actions] and goes on top.
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (
                                    var i = shown.length - 1;
                                    i >= 0;
                                    i--
                                  ) ...[
                                    shown[i],
                                    if (i > 0) SizedBox(height: t.space.md),
                                  ],
                                ],
                              )
                            else
                              Wrap(
                                alignment: WrapAlignment.end,
                                spacing: t.space.md,
                                runSpacing: t.space.md,
                                children: shown,
                              ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Rebuilds [builder] with the busy state of a dialog (false when it has none).
class _Busy extends StatelessWidget {
  const _Busy({required this.busy, required this.builder});
  final ValueListenable<bool>? busy;
  final Widget Function(bool busy) builder;

  @override
  Widget build(BuildContext context) => busy == null
      ? builder(false)
      : ValueListenableBuilder<bool>(
          valueListenable: busy!,
          builder: (_, b, _) => builder(b),
        );
}

/// The Cancel button every dialog carries.
class CancelButton extends StatelessWidget {
  const CancelButton({super.key, this.label = 'Cancel', this.onPress});
  final String label;

  /// Replaces closing the dialog (an inline form's cancel).
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) => FButton(
    variant: FButtonVariant.outline,
    mainAxisSize: MainAxisSize.min,
    onPress: onPress ?? () => Navigator.of(context).maybePop(),
    child: Text(label),
  );
}

/// The main action of a dialog.
class ActionButton extends StatelessWidget {
  const ActionButton(
    this.label, {
    super.key,
    required this.onPress,
    this.destructive,
  });
  final String label;
  final void Function(BuildContext context) onPress;

  /// Drawn in the destructive colour. Null: as the dialog it is in (a
  /// [showAppDialog] with `destructive: true` confirms in that colour); pass
  /// false for a safe choice in such a dialog (Save in "Unsaved changes").
  final bool? destructive;

  @override
  Widget build(BuildContext context) => FButton(
    variant: (destructive ?? _DestructiveDialog.of(context))
        ? FButtonVariant.destructive
        : FButtonVariant.primary,
    mainAxisSize: MainAxisSize.min,
    onPress: () => onPress(context),
    // Flexible and clipped, so a large text scale shortens the label instead
    // of overflowing a narrow column.
    child: Flexible(
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );
}

/// Marks a destructive [showAppDialog]: its [ActionButton]s default to the
/// destructive colour.
class _DestructiveDialog extends InheritedWidget {
  const _DestructiveDialog({required this.destructive, required super.child});
  final bool destructive;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_DestructiveDialog>()
          ?.destructive ??
      false;

  @override
  bool updateShouldNotify(_DestructiveDialog old) =>
      destructive != old.destructive;
}

/// A form field: text with the forui look.
FTextField field({
  Key? key,
  required TextEditingController controller,
  String? label,
  String? hint,
  String? error,
  bool autofocus = false,
  FocusNode? focusNode,
  bool obscure = false,
  IconData? prefixIcon,
  int? minLines,
  int? maxLines = 1,
  ValueChanged<String>? onChange,
  ValueChanged<String>? onSubmit,
  TextInputAction textInputAction = TextInputAction.next,
  bool readOnly = false,
  bool? showCursor,
  double? cursorWidth,
}) {
  var last = controller.text;
  return FTextField(
    key: key,
    control: FTextFieldControl.managed(
      controller: controller,
      onChange: onChange == null
          ? null
          : (v) {
              if (v.text == last) return;
              last = v.text;
              onChange(v.text);
            },
    ),
    label: label == null ? null : Text(label),
    hint: hint,
    error: error == null ? null : Text(error),
    autofocus: autofocus,
    focusNode: focusNode,
    obscureText: obscure,
    prefixBuilder: prefixIcon == null
        ? null
        : (c, s, v) => FTextField.prefixIconBuilder(c, s, v, Icon(prefixIcon)),
    minLines: minLines,
    maxLines: maxLines,
    onSubmit: onSubmit,
    textInputAction: textInputAction,
    readOnly: readOnly,
    showCursor: showCursor,
    style: cursorWidth == null
        ? const FTextFieldStyleDelta.context()
        : FTextFieldStyleDelta.delta(cursorWidth: cursorWidth),
  );
}

/// Text the user can select and copy (the revision list, the read views of
/// notes, tasks and events). Forui has no selectable text, so this wraps the
/// framework's region. [enabled] is off while a draft is open: the fields keep
/// their own selection and focus behaviour.
class SelectableBody extends StatefulWidget {
  const SelectableBody({super.key, required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;

  @override
  State<SelectableBody> createState() => _SelectableBodyState();
}

class _SelectableBodyState extends State<SelectableBody> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.enabled
      ? SelectableRegion(
          focusNode: _focus,
          selectionControls: emptyTextSelectionControls,
          child: widget.child,
        )
      : widget.child;
}

/// Keeps the keyboard's cursor row at [context] in view with the least scroll
/// that makes it fully visible: no centring and no alignment snap, so the
/// cursor travels inside the visible window and the list only scrolls once the
/// row reaches the edge. [direction] is the way the cursor moved: positive down
/// (scroll when the row leaves the bottom edge), negative up; zero means the
/// cursor was just shown and has no direction, so the row is centred.
/// Shared by the list cursor (`NavRow`) and the command palette.
void revealCursorRow(BuildContext context, int direction) {
  Scrollable.ensureVisible(
    context,
    duration: Duration.zero,
    alignment: 0.5,
    alignmentPolicy: direction > 0
        ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
        : direction < 0
        ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
        : ScrollPositionAlignmentPolicy.explicit,
  );
}

/// The surface of a phone sheet (a menu or a property picker): the panel
/// tone with a hairline and rounded top corners, and the one inset every
/// sheet shares, so no sheet's rows run into the page behind it or the
/// screen's edge. forui's sheet draws no background of its own.
class AppSheetSurface extends StatelessWidget {
  const AppSheetSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.panel,
        border: Border(
          top: BorderSide(color: t.panelBorder, width: t.borders.hairline),
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(t.radii.card)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          t.space.cardGap,
          t.space.cardGap,
          t.space.cardGap,
          t.space.cardInset,
        ),
        child: child,
      ),
    );
  }
}
