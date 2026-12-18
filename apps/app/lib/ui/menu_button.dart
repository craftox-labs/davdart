import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'chips.dart' show StatusDot;
import 'count_badge.dart';
import 'fit_popover.dart';
import 'menu_row.dart' show sheetRowStyle;
import 'option_keys.dart' show FocusKeys;
import 'parts.dart' show ActionButton, AppSheetSurface;
import 'section_label.dart';
import 'theme.dart';

/// One row of a [ToolbarMenuButton]: a [label] with an optional status [dot]
/// and a check when [checked].
class MenuChoice {
  const MenuChoice(
    this.id,
    this.label, {
    required this.checked,
    required this.onPress,
    this.dot,
  });
  final String id;
  final String label;
  final bool checked;
  final String? dot;
  final VoidCallback onPress;
}

/// A titled run of [MenuChoice] rows.
class MenuSection {
  const MenuSection(this.title, this.choices);
  final String title;
  final List<MenuChoice> choices;
}

/// The one toolbar dropdown (Filter, Group): an outlined button with an icon,
/// a [label] and a count badge when [badge] is above zero, opening a menu of
/// checked [sections]. [closeOnPick] shuts the menu after a row (a single
/// choice); a multi-choice menu stays open. Rows are keyed
/// `<keyName>-<choice id>`.
///
/// With [onReset] the menu ends in a footer: Reset (`<keyName>-clear`) calls
/// it, Done (`<keyName>-done`) closes. The wide layout opens a popover of
/// [PropertyTokens.menuWidth], sized to the room beside the button and
/// scrolling inside it; the narrow layout opens the same panel as a bottom
/// sheet. Escape closes either.
class ToolbarMenuButton extends StatefulWidget {
  const ToolbarMenuButton({
    super.key,
    required this.keyName,
    required this.icon,
    required this.label,
    required this.sections,
    this.badge = 0,
    this.closeOnPick = false,
    this.stableLabels = const [],
    this.onReset,
  });
  final String keyName;
  final IconData icon;
  final String label;
  final List<MenuSection> sections;
  final int badge;
  final bool closeOnPick;

  /// Clears what the menu filters by; adds the Reset and Close footer.
  final VoidCallback? onReset;

  /// Every label this button can show; when more than one, the button is
  /// sized to the widest so switching the selection never moves its
  /// neighbours (a Filter whose label never changes stays plain).
  final List<String> stableLabels;

  @override
  State<ToolbarMenuButton> createState() => _ToolbarMenuButtonState();
}

class _ToolbarMenuButtonState extends State<ToolbarMenuButton>
    with SingleTickerProviderStateMixin {
  late final FPopoverController _controller = FPopoverController(vsync: this);

  /// Bumped when the parent rebuilds, so an open sheet (its own route) reads
  /// the new checks.
  final _changed = ValueNotifier<int>(0);
  var _sheetOpen = false;

  @override
  void didUpdateWidget(ToolbarMenuButton old) {
    super.didUpdateWidget(old);
    // After this frame: the listeners are mid-build now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _changed.value++;
    });
  }

  @override
  void dispose() {
    _changed.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openSheet() async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    final navigator = Navigator.of(context);
    try {
      await showFSheet<void>(
        context: context,
        side: FLayout.btt,
        mainAxisMaxRatio: tokensOf(context).property.sheetMaxRatio,
        useSafeArea: true,
        builder: (ctx) => AppSheetSurface(
          child: ListenableBuilder(
            listenable: _changed,
            builder: (ctx, _) => _MenuPanel(
              widget: widget,
              close: navigator.pop,
              style: sheetRowStyle(tokensOf(ctx)),
            ),
          ),
        ),
      );
    } finally {
      _sheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final narrow = narrowLayout(context);
    final button = touchBox(
      context,
      FButton(
        key: Key(widget.keyName),
        variant: FButtonVariant.outline,
        mainAxisSize: MainAxisSize.min,
        prefix: Icon(widget.icon),
        onPress: narrow ? _openSheet : _controller.toggle,
        // Flexible, so a long label ellipsises at large text instead of
        // overflowing the button.
        builder: (_, _, _, _, _, child) => Flexible(child: child!),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: t.space.inlineGap,
          children: [
            Flexible(
              child: _StableLabel(
                label: widget.label,
                labels: widget.stableLabels,
              ),
            ),
            if (widget.badge > 0)
              CountBadge(
                widget.badge,
                key: Key('${widget.keyName}-badge'),
                tone: BadgeTone.accent,
              ),
          ],
        ),
      ),
    );
    if (narrow) return button;
    return FocusKeys(
      scoped: true,
      arrows: false,
      active: () => _controller.status.isForwardOrCompleted,
      child: FitPopover(
        control: FPopoverControl.managed(controller: _controller),
        align: -1,
        minWidth: t.property.menuWidth,
        maxWidth: t.property.menuWidth,
        autofocus: true,
        popoverBuilder: (ctx, c) => ListenableBuilder(
          listenable: _changed,
          builder: (ctx, _) => _MenuPanel(
            widget: widget,
            close: c.hide,
            style: ctx.theme.popoverMenuStyle.itemGroupStyle,
          ),
        ),
        builder: (_, _, child) => child!,
        child: button,
      ),
    );
  }
}

/// The menu's body, shared by the popover and the sheet: section labels over
/// checked rows in a scroll that takes the height it is given, and the Reset
/// and Done footer below it. Escape calls [close].
class _MenuPanel extends StatelessWidget {
  const _MenuPanel({
    required this.widget,
    required this.close,
    required this.style,
  });
  final ToolbarMenuButton widget;
  final VoidCallback close;
  final FItemGroupStyleDelta style;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final p = t.property;
    final keyName = widget.keyName;
    final sections = widget.sections;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                key: Key('$keyName-menu'),
                // The last row scrolls clear of the footer.
                padding: EdgeInsets.only(bottom: t.space.inlineGap),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in sections) ...[
                      if (sections.length > 1)
                        Padding(
                          key: Key('$keyName-title-${s.title}'),
                          padding: EdgeInsets.fromLTRB(
                            p.cardLabelSide,
                            p.cardLabelTop,
                            p.cardLabelSide,
                            p.cardLabelBottom,
                          ),
                          child: SectionLabel(s.title),
                        ),
                      FItemGroup.merge(
                        style: style,
                        children: [
                          FItemGroup(
                            children: [
                              for (final c in s.choices)
                                FItem(
                                  key: Key('$keyName-${c.id}'),
                                  prefix: c.dot == null
                                      ? null
                                      : StatusDot(c.dot),
                                  title: Text(c.label),
                                  suffix: c.checked
                                      ? Icon(
                                          FLucideIcons.check,
                                          size: t.icons.md,
                                        )
                                      : null,
                                  onPress: () {
                                    c.onPress();
                                    if (widget.closeOnPick) close();
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (widget.onReset != null)
              Padding(
                padding: EdgeInsets.only(top: t.space.cardGap),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: t.space.inlineGap,
                  children: [
                    FButton(
                      key: Key('$keyName-clear'),
                      variant: FButtonVariant.outline,
                      mainAxisSize: MainAxisSize.min,
                      onPress: widget.onReset,
                      child: const Text('Reset'),
                    ),
                    KeyedSubtree(
                      key: Key('$keyName-close'),
                      child: ActionButton('Close', onPress: (_) => close()),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The button label sized by the widest of [labels], so switching the
/// selection never moves the button or its neighbours. The technique is the
/// Segmented control's (see `segmented.dart`): invisible copies hold the width
/// of the widest option, and they are a RichText, not a Text, so a text finder
/// meets the shown label alone.
class _StableLabel extends StatelessWidget {
  const _StableLabel({required this.label, required this.labels});
  final String label;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final shown = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (labels.length <= 1) return shown;
    return Stack(
      alignment: Alignment.center,
      children: [
        shown,
        for (final l in labels)
          Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: ExcludeSemantics(
              child: Builder(
                builder: (context) => RichText(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  text: TextSpan(
                    text: l,
                    style: DefaultTextStyle.of(context).style,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
