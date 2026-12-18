import 'dart:ui' show Color, FontStyle, FontWeight;

import 'package:flutter/animation.dart' show Curve, Curves;
import 'package:flutter/painting.dart'
    show
        BorderRadius,
        BorderSide,
        RoundedSuperellipseBorder,
        ShapeBorder,
        TextDecoration,
        TextStyle;

// HOW TO RETHEME
// One source: this file. Nothing in lib/ui holds a colour, font size, weight,
// spacing, radius or size of its own. Widgets read them from [Tokens] through
// one accessor, `tokensOf(context)` (lib/ui/theme.dart), and the forui theme
// is built only from these tokens (`buildTheme` in lib/ui/theme.dart). A test
// (test/design_rules_test.dart) fails if a literal slips back into lib/ui.
//
// COLOUR: edit the values of [Tokens.light] and [Tokens.dark]. The look is
//   two-tone: `frame` fills the window, the rail and the margin; `panel` is
//   the inset, rounded content area; `activeItem` fills the selected rail
//   item (it defaults to the `panel` value so the item reads as a tab opening
//   into the panel; give it another value for a plain highlight, which is
//   also what shows while the side panel is collapsed); `card` and `field`
//   sit on the panel. `tooltipBackground` and `tooltipText` colour every
//   tooltip (inverted against the theme: dark bubble on light, light on dark). `barrier`, `destructive`
//   and `error` (with their `on...` colours) feed forui's dialogs and errors.
//   forui's own `card` colour also fills its text fields and popovers, so it
//   is fed from [field]; our cards use [card] directly.
// TYPE: [TypeTokens]: font family, optional line height, the size scale
//   (micro to display) and the weights. Text styles are its getters; forui
//   gets the family through `buildTheme`.
// SPACING: [SpaceTokens], one scale (xxs to huge) for every padding, gap and
//   margin.
// RADIUS: [RadiusTokens] (small, control, card, panel, tab); forui's own radii
//   and border width are fed from them. `tab` rounds the active rail tab and
//   its concave joins into the panel.
// SIZES: [SizeTokens] (rail, inset, sidebar with its min and max drag width,
//   resize handle, detail, top bar, dialogs, board column, status dot,
//   spinner, indents), [IconTokens] (icon sizes) and
//   [BorderTokens] (border widths).
// Layout breakpoints are the static constants at the end of [Tokens].

/// Type scale, weights and family.
class TypeTokens {
  const TypeTokens({
    this.fontFamily = 'Outfit',
    this.fontFamilyFallback = const [],
    this.lineHeight,
    this.micro = 11,
    this.caption = 12,
    this.body = 13,
    this.title = 16,
    this.heading = 17,
    this.display = 22,
    this.paneTitle = 13,
    this.sectionLabel = 12,
    this.regular = FontWeight.w400,
    this.medium = FontWeight.w500,
    this.semibold = FontWeight.w600,
    this.bold = FontWeight.w700,
    this.paneTitleWeight = FontWeight.w600,
    this.labelSpacing = .8,
    this.bodySpacing = .15,
    this.monoFamily = 'monospace',
  });

  /// Family fed to forui's typeface. Text widgets inherit it from the theme.
  final String fontFamily;
  final List<String> fontFamilyFallback;

  /// Line height multiplier applied to our text styles; null keeps forui's.
  final double? lineHeight;

  final double micro, caption, body, title, heading, display;
  final FontWeight regular, medium, semibold, bold;

  /// Size and weight of every pane header title: the side panel section
  /// name, the item title in the main and peek panes, and the Home
  /// breadcrumb. The colour is [Tokens.paneTitleColor].
  final double paneTitle;
  final FontWeight paneTitleWeight;

  /// Size of the small uppercase section label (one step over [micro], so it
  /// matches the caption line it sits above).
  final double sectionLabel;

  /// Letter spacing of small uppercase section labels.
  final double labelSpacing;

  /// Letter spacing of Outfit body, title and UI text (a touch of air; applied
  /// to the theme's whole typeface and to the body-scale styles below).
  final double bodySpacing;

  /// Family of code and field names.
  final String monoFamily;

  /// The phone scale, derived from this one: body, title and the larger
  /// steps shrink a little; micro, caption and the section label stay
  /// (already the smallest legible sizes). Desktop keeps this scale.
  TypeTokens get phone => TypeTokens(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    lineHeight: lineHeight,
    micro: micro,
    caption: caption,
    body: body - .5,
    title: title - 1,
    heading: heading - 1,
    display: display - 2,
    paneTitle: paneTitle - .5,
    sectionLabel: sectionLabel,
    regular: regular,
    medium: medium,
    semibold: semibold,
    bold: bold,
    paneTitleWeight: paneTitleWeight,
    labelSpacing: labelSpacing,
    bodySpacing: bodySpacing,
    monoFamily: monoFamily,
  );

  TextStyle _s(double size, [FontWeight? weight, double? spacing]) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    height: lineHeight,
    letterSpacing: spacing,
  );

  TextStyle get microStyle => _s(micro);
  TextStyle get captionStyle => _s(caption);
  TextStyle get bodyStyle => _s(body, null, bodySpacing);
  TextStyle get titleStyle => _s(title, semibold, bodySpacing);
  TextStyle get headingStyle => _s(heading, bold, bodySpacing);
  TextStyle get displayStyle => _s(display, bold);

  /// The one style of the helper text, notes and findings inside a dialog
  /// (under a field or above its buttons).
  TextStyle get dialogLabelStyle => captionStyle;

  /// The one title style of all pane header rows (colour comes from the
  /// caller via [Tokens.paneTitleColor]).
  TextStyle get paneTitleStyle => _s(paneTitle, paneTitleWeight, bodySpacing);

  /// Small uppercase section label (the shared SectionLabel component).
  TextStyle get sectionLabelStyle => TextStyle(
    fontSize: sectionLabel,
    fontWeight: semibold,
    letterSpacing: labelSpacing,
    height: lineHeight,
  );

  /// Small uppercase section label.
  TextStyle get labelStyle => TextStyle(
    fontSize: micro,
    fontWeight: semibold,
    letterSpacing: labelSpacing,
    height: lineHeight,
  );

  /// Code and field names at caption size.
  TextStyle get monoStyle =>
      TextStyle(fontFamily: monoFamily, fontSize: caption, height: lineHeight);

  /// Caption-size and body-size text with emphasis.
  TextStyle get captionStrong => _s(caption, semibold);
  TextStyle get bodyStrong => _s(body, semibold, bodySpacing);

  /// Struck-through text of a closed item (colour from the caller).
  TextStyle get strikethrough => TextStyle(
    fontSize: body,
    height: lineHeight,
    decoration: TextDecoration.lineThrough,
  );

  /// Weight only (keeps the surrounding size), for bold inline runs.
  /// Italic only, for inline emphasis.
  TextStyle get italicStyle => const TextStyle(fontStyle: FontStyle.italic);

  TextStyle get boldStyle => TextStyle(fontWeight: bold);
  TextStyle get semiboldStyle => TextStyle(fontWeight: semibold);

  /// Sizes of markdown headings 1 to 4 in a note.
  List<double> get markdownHeadings => [
    display - 2,
    heading,
    body + 2,
    body + 1,
  ];
}

/// One spacing scale for padding, gaps and margins.
class SpaceTokens {
  const SpaceTokens({
    this.xxs = 2,
    this.xs = 4,
    this.sm = 6,
    this.md = 8,
    this.lg = 12,
    this.xl = 16,
    this.xxl = 20,
    this.xxxl = 24,
    this.huge = 40,
    this.rowInset = 10,
    this.groupInset = 14,
    this.rowInsetSm = 5,
    this.paneInset = 18,
  });
  final double xxs, xs, sm, md, lg, xl, xxl, xxxl, huge;

  /// Vertical inset of a list row, and of a tight one (lg - xxs, sm - the
  /// hairline).
  final double rowInset, rowInsetSm;

  /// Top inset of a section's first row (lg + xxs).
  final double groupInset;

  /// Start inset of a pane header (xl + xxs).
  final double paneInset;

  /// The phone scale: the roles that set density (page gutters, card
  /// padding, stack and section gaps, row gaps) step down one notch on the
  /// same scale. Desktop keeps this one.
  SpaceTokens get phone => _PhoneSpace(this);

  // Roles: what a screen asks for, aliased onto the scale above. Tune a
  // role's value here and every screen using it follows. A screen with a
  // fab adds `fabInset(context)` to [pagePaddingBottom] separately.

  /// Left and right padding of a page or panel.
  double get pagePaddingH => xl;

  /// Top padding of a page or panel.
  double get pagePaddingTop => lg;

  /// Bottom padding of a page or panel (before any fab inset).
  double get pagePaddingBottom => xl;

  /// Gap between stacked cards (and card columns).
  double get cardGap => lg;

  /// Gap between sections of a page (a label and its content group).
  double get sectionGap => xxl;

  /// Left and right padding of an item page's columns (the title row uses the
  /// same, so the title lines up with the text).
  double get itemPaddingH => xxl;

  /// Top padding of an item page's scrolling columns.
  double get itemPaddingTop => md;

  /// Bottom padding of an item page's scrolling columns.
  double get itemPaddingBottom => huge;

  /// Gap between stacked collapsible sections (Properties over More fields,
  /// Comments over Activity): the one section-to-section gap.
  double get sectionStackGap => xxl;

  /// Gap between a collapsible section's header row and its content. Only
  /// CollapsibleSection applies it, so no caller sets it.
  double get sectionHeadGap => lg;

  /// Padding inside a card.
  double get cardPadding => md;

  /// Screen margin around a dialog on the phone layout (showAppDialog only):
  /// the page content's own side margin, so a dialog lines up with the page.
  double get phoneDialogGutter => pagePaddingH;

  /// Room above and below a dialog on the phone layout (forui's own 24).
  double get phoneDialogInsetV => xxxl;

  /// A dialog's inner edge on the phone layout (showAppDialog only; wide
  /// dialogs use [xxl]).
  double get phoneDialogEdge => lg;

  /// Padding inside every dashboard card and stat tile, on all four sides
  /// (SectionCard and StatTiles; the one card padding).
  double get cardInset => xl;

  /// Gap between an avatar and its title, wherever the two are paired.
  double get avatarGap => lg;

  /// Top padding of a dashboard card. Smaller than [cardInset]: the title row
  /// is a least [SizeTokens.cardHeader] tall with the label centred in it, so
  /// the label's glyphs end up about [cardInset] below the card's top edge.
  double get cardInsetTop => md;

  /// Gap under a dashboard card's title.
  double get cardHeadGap => lg;

  /// Gap between rows or lines inside a card.
  double get rowGap => sm;

  /// Gap between the title, figure and caption of a stat tile (tm: compact,
  /// tighter than [rowGap]).
  double get tileGap => xs;

  /// Horizontal padding inside a small chip (due date, danger count).
  double get chipPaddingH => sm;

  /// Vertical padding inside a small chip.
  double get chipPaddingV => xxs;

  /// Gap between items in a line (icon and text, chips in a wrap).
  double get inlineGap => sm;

  /// Gap between items in a tight line.
  double get inlineGapTight => xs;

  /// Padding round a roomy menu row (the palette result) and the side padding
  /// of a mention row; also the gap before its hint.
  double get menuRowPad => md;

  /// Top and bottom padding of a mention row.
  double get menuRowPadV => sm;

  /// Side margin of the palette's result rows inside their list.
  double get menuInset => sm;

  /// A menu or palette group heading: side and top padding, gap above its
  /// rows; the padding round an empty-result message and under the list.
  double get menuGroupInset => lg;
  double get menuGroupTop => md;
  double get menuGroupBottom => xs;
  double get menuEmptyPad => xl;
  double get menuListBottom => sm;

  /// The floating overlay (command palette): inset from the screen sides and
  /// bottom, and from the top.
  double get overlayInset => lg;
  double get overlayTop => huge;

  /// The tightest gap or padding inside a dense cell (calendar day cells).
  double get microGap => xxs;

  /// The nudge that puts a small mark (a repeat icon) on the first line of the
  /// text beside it, rather than above it.
  double get lineNudge => xxs;
}

/// [SpaceTokens] for the narrow layout: the same scale and fields, the role
/// getters one step tighter. Built by [SpaceTokens.phone].
class _PhoneSpace extends SpaceTokens {
  _PhoneSpace(SpaceTokens b)
    : super(
        xxs: b.xxs,
        xs: b.xs,
        sm: b.sm,
        md: b.md,
        lg: b.lg,
        xl: b.xl,
        xxl: b.xxl,
        xxxl: b.xxxl,
        huge: b.huge,
        rowInset: b.rowInset - 2,
        groupInset: b.groupInset - 2,
        rowInsetSm: b.rowInsetSm,
        paneInset: b.paneInset - 4,
      );

  @override
  double get pagePaddingH => lg;
  @override
  double get pagePaddingTop => md;
  @override
  double get pagePaddingBottom => lg;
  @override
  double get cardGap => md;
  @override
  double get sectionGap => xl;
  @override
  double get itemPaddingH => lg;
  @override
  double get sectionStackGap => xl;
  @override
  double get sectionHeadGap => md;
  @override
  double get cardInset => lg;
  // Zero: the touch-height title row already lends the label about
  // [cardInset] of slack, so the card's top matches its side inset.
  @override
  double get cardInsetTop => 0;
  @override
  double get cardHeadGap => md;
  @override
  double get rowGap => xs;
  @override
  double get avatarGap => md;
  // A touch layout's chips and compact tabs (the Inbox's too) get two steps
  // more room at the sides.
  @override
  double get chipPaddingH => lg;
}

// One home for the values the property tokens alias: the property group keeps
// its own names (the design guard reads them) but starts from the same
// numbers as the shared roles, so tuning a role moves both.
const double _radiusSmall = 6;
const double _iconSm = 14;
const double _rowHeight = 32;
const double _touchTarget = 44;
const double _dialogCompact = 360;
const double _dialogStandard = 420;

/// Corner radii.
class RadiusTokens {
  const RadiusTokens({
    this.small = _radiusSmall,
    this.control = 8,
    this.card = 8,
    this.panel = 12,
    this.tab = 4,
    this.badge = 4,
    this.pill = 999,
  });

  /// Chips, tree rows.
  final double small;

  /// Buttons, fields, the rail highlight.
  final double control;

  /// Cards and detail blocks.
  final double card;

  /// The inset content panel.
  final double panel;

  /// The active rail tab and the concave corners joining it to the panel.
  final double tab;

  /// The outlined square of a count badge in the top bar.
  final double badge;

  /// A fully rounded (pill) badge or chip.
  final double pill;
}

/// Motion: every duration and curve of the app. Wrappers in lib/ui/motion.dart
/// read these (and zero them under reduced motion); nothing else may spell a
/// literal Duration or Curve.
class MotionTokens {
  const MotionTokens({
    this.fast = const Duration(milliseconds: 120),
    this.medium = const Duration(milliseconds: 200),
    this.slow = const Duration(milliseconds: 280),
    this.spin = const Duration(seconds: 1),
    this.undoToast = const Duration(seconds: 8),
    this.curve = Curves.easeOutCubic,
    this.exitCurve = Curves.easeInCubic,
    this.slideOffset = 0.15,
    this.dragGhost = 0.4,
  });

  /// Hover, press and selection fills.
  final Duration fast;

  /// Panels, tabs, list inserts and removals, toasts.
  final Duration medium;

  /// Page level changes (section switches).
  final Duration slow;

  /// One turn of a busy spinner.
  final Duration spin;

  /// How long an Undo toast stays (paused while hovered or focused).
  final Duration undoToast;

  /// The standard curve: things entering or changing.
  final Curve curve;

  /// Things leaving.
  final Curve exitCurve;

  /// How far a slide+fade travels, as a fraction of the widget's own size.
  final double slideOffset;

  /// Opacity of a tab left behind while it is dragged.
  final double dragGhost;
}

/// Border widths.
class BorderTokens {
  const BorderTokens({this.hairline = 1, this.focus = 2});
  final double hairline;

  /// Outline of a drop target while a drag is over it.
  final double focus;
}

/// Icon sizes.
class IconTokens {
  const IconTokens({
    this.sm = _iconSm,
    this.md = 16,
    this.lg = 18,
    this.rail = 20,
    this.tree = 15,
    this.avatar = 24,
  });

  /// [avatar] is the one size of every workspace and project avatar (rail,
  /// panel header, list rows, tables).
  final double sm, md, lg, rail, tree, avatar;
}

/// Fixed dimensions of the shell and its parts.
class SizeTokens {
  const SizeTokens({
    this.rail = 52,
    this.railItem = 36,
    this.logoLarge = 56,
    this.frameInset = 6,
    this.sidebar = 280,
    this.sidebarMin = 200,
    this.sidebarMax = 520,
    this.resizeHit = 8,
    this.resizeLine = 2,
    this.detail = 440,
    this.detailMin = 320,
    this.detailMax = 720,
    this.listMin = 280,
    this.paneHeader = 44,
    this.sectionHeader = 32,
    this.filterChipRow = 28,
    this.detailTab = 280,
    this.boardColumn = 264,
    this.contentMax = 1800,
    this.statusDot = 8,
    this.spinner = 14,
    this.statusField = 160,
    this.metaLabel = 108,
    this.propertyRow = _rowHeight,
    this.headerPillMin = 532,
    this.headerTitleShare = 0.4,
    // The fixed agenda lead: a day in this year fits one line in the caption
    // size, one in another year wraps to a second. Either way titles keep
    // their width and alignment in every agenda card.
    this.eventTime = 72,
    this.listMarker = 22,
    this.treeIndent = 14,
    this.listIndent = 20,
    this.dialogCompact = _dialogCompact,
    this.dialogStandard = _dialogStandard,
    this.dialogWide = 560,
    this.dialogHelp = 1100,
    this.dialogHelpMaxHeightShare = 0.85,
    this.helpKeys = 124,
    this.helpColumn = 320,
    this.helpRow = 28,
    this.narrowBar = 440,
    this.bulkBar = 520,
    this.pageMax = 1160,
    this.editorLines = 10,
    this.editorLinesFull = 26,
    this.tabStrip = 34,
    this.tabMin = 88,
    this.tabMax = 180,
    this.tabClose = 16,
    this.touchTarget = _touchTarget,
    this.toolbarRow = 44,
    this.countBox = 36,
    this.spaceChipMax = 140,
    this.edgeSwipe = 32,
    this.fabClearance = 84,
    this.calendarWidth = 320,
    this.calendarCellMax = 72,
    this.calendarCell = 36,
    this.calendarCellChips = 120,
    this.calendarRowMin = 96,
    this.calendarWeekdayRow = 16,
    this.segmentMin = 72,
    this.segmentHeight = 28,
    this.calendarDot = 6,
    this.unseenDot = 6,
    this.calendarNumber = 22,
    this.calendarNumberRow = 24,
    this.calendarChip = 16,
    this.calendarChipBar = 3,
    this.calendarLanePitch = 18,
    this.calendarLanes = 3,
    this.calendarHourGutter = 44,
    this.calendarHourRow = 48,
    this.ring = 2,
    this.progressBar = 4,
    this.shareWidth = 44,
    this.cardHeader = 32,
    this.swatch = 28,
    this.swatchColumns = 12,
    this.swatchGap = 8,
    this.tableRow = 62,
    this.tableHead = 36,
    this.tableColGap = 24,
    this.tableColCount = 48,
    this.tableColOverdue = 56,
    this.tableColDate = 72,
    this.tableColStatus = 116,
    this.tableColProgress = 140,
    this.listRow = 44,
    this.listRowCompact = 32,
    this.listCheckSlot = 20,
    this.listLead = 24,
    this.listGlyph = 18,
    this.listColMore = 32,
    this.listColPriority = 88,
    this.listColDue = 104,
    this.listColAssignee = 128,
    this.listColProject = 168,
    this.listTitleMin = 280,
    this.tablePercent = 48,
    this.statLabel = 80,
    this.tileMin = 88,
    this.sideColumnMin = 320,
    this.headerTabsMin = 640,
    this.folderIndent = 12,
    this.barButton = 50,
    this.tabStripLine = 35,
    this.tabCloseHit = 22,
    this.vimCaret = 8,
    this.tipMax = 280,
    this.toastMaxWidth = 480,
  });

  /// Widest an undo toast grows; a long title ellipsizes inside it.
  final double toastMaxWidth;

  /// Edge of the logo on the first-run screen (and other large uses).
  final double logoLarge;
  final double rail, railItem, frameInset, sidebar, detail;

  /// Height of the one header row every pane starts with (side panel,
  /// main pane, peek pane), so titles and actions line up across them.
  final double paneHeader;

  /// Height of every side-panel section's title row, so titles never move
  /// when switching sections (trailing actions must fit inside it).
  final double sectionHeader;
  final double filterChipRow;

  /// Width of the detail header tab where the note replaces the list.
  final double detailTab;

  /// Smallest and largest width the side panel can be dragged to; [sidebar]
  /// is its default (and the width a double-click on the handle restores).
  final double sidebarMin, sidebarMax;

  /// Grab width of the drag handle on the side panel edge, and the width of
  /// the line it shows on hover.
  final double resizeHit, resizeLine;

  /// Limits of the detail pane's drag handle ([detail] is the default and
  /// the double-click reset), and the least width the list keeps beside it.
  final double detailMin, detailMax, listMin;

  /// [boardColumn] is the least width of a board column; [contentMax] caps
  /// the Home grid (board and Today strip), left-aligned beyond it.
  final double boardColumn,
      contentMax,
      statusDot,
      spinner,
      statusField,
      metaLabel,
      eventTime;

  /// Height of one property row (a label and a value) on the wide layout;
  /// the narrow layout uses [touchTarget].
  final double propertyRow;

  /// Least width that still fits the icon-only switcher and the actions
  /// (each side of a centred switcher gets half the rest); below it the page
  /// header drops the switcher entirely.
  final double headerPillMin;

  /// The largest share of a page header row its title claims before the
  /// view switcher is placed; a longer title truncates.
  final double headerTitleShare;

  final double listMarker;
  final double treeIndent, listIndent;

  /// The three dialog width roles: small prompts and property pickers,
  /// forms, and wide editors (the palette's max width too).
  final double dialogCompact, dialogStandard, dialogWide;

  /// The keyboard help dialog's widest size, the width of its key column
  /// and the least height of one binding row.
  final double dialogHelp, helpKeys, helpColumn, helpRow;

  /// The share of the window height the help overlay may take before it
  /// scrolls.
  final double dialogHelpMaxHeightShare;

  /// Width below which the top bar swaps its view toggle for one icon.
  final double narrowBar;

  /// Widest the bulk action bar grows.
  final double bulkBar;

  /// Widest the full-page note grows (the text stays readable), and the
  /// body editor's least height in lines in the peek pane and the full page.
  final double pageMax;
  final int editorLines, editorLinesFull;

  /// Document tab strip: its height, the narrowest and widest a tab gets
  /// (tabs shrink towards [tabMin], then the strip scrolls) and the square
  /// of a tab's close button.
  final double tabStrip, tabMin, tabMax, tabClose;

  /// Least hit target of an interactive control on the narrow (touch) layout.
  final double touchTarget;

  /// One row of a view's shared toolbar (the ListToolbar's search field and
  /// its menu buttons), so a view that sizes itself around a toolbar can
  /// leave it exactly this much room.
  final double toolbarRow;

  /// Width of the Vim NORMAL-mode block cursor where there is no character to
  /// highlight (an empty line, the end of a line), so it stays a block instead
  /// of shrinking to the thin INSERT caret.
  final double vimCaret;

  /// Square of the outlined count badge in the narrow top bar.
  final double countBox;

  /// Calendar: grid width, widest day cell, plain day cell, the day cell that
  /// carries item chips, the least a wide week row shrinks to (the date row,
  /// three lanes and a chip) and the weekday label row's height; the dot and
  /// the today ring; the Day|Board switch segment minimum width and height.
  final double calendarWidth,
      calendarCellMax,
      calendarCell,
      calendarCellChips,
      calendarRowMin,
      calendarWeekdayRow,
      segmentMin,
      segmentHeight;
  final double calendarDot, ring;

  /// Diameter of the quiet dot on an item someone else created and the user
  /// has not seen (see `DotBadge`).
  final double unseenDot;

  /// Diameter of the circle (or ring) around a day cell's date number, the
  /// height of that number's row at the top of the cell (the bars start under
  /// it), the height of a day cell's event/task chip and of a multi-day bar,
  /// the width of the tone bar on either, the pitch of the lane bars (a bar
  /// plus the gap under it) and the most lanes a cell shows (more go into
  /// "+N more").
  final double calendarNumber, calendarNumberRow, calendarChip, calendarChipBar;
  final double calendarLanePitch;
  final int calendarLanes;

  /// Week and Day time grid: the width of the hour-label gutter and the least
  /// height of one hour (the pitch grows with the viewport, see
  /// [Tokens.calendarHourPitch]).
  final double calendarHourGutter, calendarHourRow;

  /// Height of the thin progress bar on a project row.
  final double progressBar;

  /// The column a share ("45%") sits in beside a count, so shares align.
  final double shareWidth;

  /// Least height of every card title row (large text may grow it).
  final double cardHeader;

  /// The least side of a picker grid cell (icons and colours alike), and the
  /// most cells in a row.
  final double swatch;
  final int swatchColumns;

  /// Gap between swatches, and the tallest the icon grid grows before it
  /// scrolls inside the dialog.
  final double swatchGap;

  /// How many swatches fit a row of [width] (at most [swatchColumns], at
  /// least one).
  int swatchesPerRow(double width) =>
      ((width + swatchGap) / (swatch + swatchGap)).floor().clamp(
        1,
        swatchColumns,
      );

  /// The Portfolio table: least row height, and the fixed column widths (the
  /// project column takes the rest). [tablePercent] is the card count's width
  /// inside the progress column, to the right of the bar.
  final double tableRow,
      tableHead,
      tableColGap,
      tableColCount,
      tableColOverdue,
      tableColDate,
      tableColStatus,
      tableColProgress,
      tablePercent;

  /// [listGlyph] is the width of the list's first column: the fold-all button,
  /// the group chevron and a row's kind icon are centred in it (all drawn at
  /// [IconTokens.lg]), so they share one centreline. [listLead] is that glyph
  /// column plus one inline gap, before the check slot: the title starts one
  /// gap after the icon. A row that shows the check slot too leads by
  /// [Tokens.listLeadCheck]: this column plus the slot and its gap
  /// ([listCheckSlot]), derived rather than written out.
  ///
  /// [listRowCompact] is the least height of a card or detail-pane row on a
  /// wide layout (the narrow one keeps [touchTarget]).
  ///
  /// The work-item list (workspace Tasks): least row height and the fixed
  /// priority, due and project columns (the title takes the rest; the status
  /// column is [tableColStatus]). [listTitleMin] is the least width the title
  /// keeps: the Project, then the Assignee column drop out before it shrinks.
  final double listRow,
      listRowCompact,
      listCheckSlot,
      listLead,
      listGlyph,
      listColMore,
      listColPriority,
      listColDue,
      listColAssignee,
      listColProject,
      listTitleMin;

  /// Width of a stat row's label column (twice [SpaceTokens.huge]).
  final double statLabel;

  /// Least width of a stat tile (twice [touchTarget]).
  final double tileMin;

  /// Least width of the secondary column beside a page's main one.
  final double sideColumnMin;

  /// The card width from which a card's tab switcher sits in its header
  /// beside the title and link; narrower, it takes its own full-width row.
  final double headerTabsMin;

  /// Prefix width of one folder level in a folder picker.
  final double folderIndent;

  /// Side of the narrow bar's add button (a touch target and a half).
  final double barButton;

  /// The tab strip's height plus a hairline: the active tab paints over the
  /// panel border below it.
  final double tabStripLine;

  /// Side of the tab strip's plus button (a tab's close square plus a gap).
  final double tabCloseHit;

  /// Widest a tooltip grows before its text wraps.
  final double tipMax;

  /// Narrow layout: widest the Space chip in the top bar gets, and the width
  /// of the left-edge zone whose swipe opens the side menu.
  final double spaceChipMax, edgeSwipe;

  /// Narrow layout: bottom room scrollables leave so the floating + button
  /// never covers the last row.
  final double fabClearance;
}

/// Property widgets (lib/ui/property/*, the parent crumb, the board card's
/// properties popover): one row per property, its value, and the pickers that
/// open from it. Values are in logical pixels unless noted; they start equal
/// to the matching steps of the shared scales and can be tuned apart.
class PropertyTokens {
  const PropertyTokens({
    this.rowHeight = _rowHeight,
    this.rowHeightTouch = _touchTarget,
    this.rowRadius = _radiusSmall,
    this.labelWidth = 108,
    this.labelIcon = _iconSm,
    this.labelValueGap = 8,
    this.chevronGap = 6,
    this.chevronIcon = _iconSm,
    this.dividerThickness = 1,
    this.debounce = const Duration(milliseconds: 800),
    this.popoverMinWidth = _dialogCompact,
    this.popoverMaxWidth = _dialogStandard,
    this.dialogWidth = _dialogCompact,
    this.sheetMaxRatio = 0.8,
    this.menuWidth = 280,
    this.menuMargin = 12,
    this.pickerPadding = 4,
    this.pickerRowHeight = _touchTarget,
    this.pickerRowPadding = 8,
    this.pickerRowGap = 8,
    this.pickerHintGap = 6,
    this.pickerIcon = _iconSm,
    this.pickerIndent = 12,
    this.pickerListMaxHeight = 480,
    this.pickerDividerMargin = 4,
    this.calendarDay = 40,
    this.formPadding = 12,
    this.formGap = 12,
    this.chipGap = 6,
    this.searchGap = 6,
    this.cardPopoverPadding = 6,
    this.cardLabelSide = 12,
    this.cardLabelTop = 6,
    this.cardLabelBottom = 2,
    this.crumbInset = 20,
    this.crumbIcon = _iconSm,
    this.crumbGap = 4,
  });

  /// Height of one property row on the wide layout, and on the narrow
  /// (touch) one; the hover-fill radius.
  final double rowHeight, rowHeightTouch, rowRadius;

  /// The label column: its width and the icon in it (placed by ListLead).
  final double labelWidth, labelIcon;

  /// Gap between the label column and the value, and between the value and
  /// the hover chevron; the chevron's size.
  final double labelValueGap, chevronGap, chevronIcon;

  /// The hairline between two rows.
  final double dividerThickness;

  /// Typing in an inline text value pauses this long before it is saved.
  final Duration debounce;

  /// Width range of a picker popover on the wide layout.
  final double popoverMinWidth, popoverMaxWidth;

  /// Width of the dialogs that host a shared property picker (Set due,
  /// Move): the compact dialog role.
  final double dialogWidth;

  /// Tallest a picker sheet gets on the narrow layout, as a share of the
  /// screen height (0 to 1).
  final double sheetMaxRatio;

  /// A toolbar menu (Filter, Group) on the wide layout: its width, and the
  /// room it keeps from the window's edges when it is sized to fit.
  final double menuWidth, menuMargin;

  /// Option lists: padding round the list, one row's height, its side
  /// padding, the gap after its icon, the gap before its hint and check, the
  /// icon size and one folder level of indent.
  final double pickerPadding,
      pickerRowHeight,
      pickerRowPadding,
      pickerRowGap,
      pickerHintGap,
      pickerIcon,
      pickerIndent;

  /// Tallest a scrolling picker list gets, and the margin round the divider
  /// above the date calendar.
  final double pickerListMaxHeight, pickerDividerMargin;

  /// Width the date picker's calendar is laid out at.
  /// Side of a day in the date picker's calendar (a comfortable tap size).
  final double calendarDay;

  /// Pickers with a field (labels, parent): padding round the content, the
  /// gap between its parts, the gap between label chips and the gap under
  /// the search field.
  final double formPadding, formGap, chipGap, searchGap;

  /// The board card's properties popover: vertical padding round its list,
  /// and the side, top and bottom padding of each section label in it.
  final double cardPopoverPadding, cardLabelSide, cardLabelTop, cardLabelBottom;

  /// The parent crumb: side inset of its row, its icon size and the gap after
  /// the icon.
  final double crumbInset, crumbIcon, crumbGap;
}

/// The calendar day cell's add button and its popover.
class CalendarAddTokens {
  const CalendarAddTokens({this.cellPadding = 2});

  /// Padding round a day cell's content; the add button sits over its top
  /// right corner and its popover is as wide as the cell. The picker inside
  /// is an option list ([PropertyTokens.pickerRowHeight] and the rest).
  final double cellPadding;
}

/// One named colour of the shared palette, as the avatar and the pickers use
/// it: the [solid] colour (avatar fill, swatch) and the [on] colour for text
/// or an icon on it, chosen so the pair meets 4.5:1 contrast.
class PaletteColour {
  const PaletteColour(this.key, this.solid, this.on);

  /// The stored name (`indigo`, `teal`, ...).
  final String key;

  /// The colour itself (an avatar's fill, a calendar entry's edge or dot) and
  /// [on], the text colour that reads on a [solid] fill.
  final Color solid, on;

  /// The soft wash of [solid] behind a calendar entry: the same kind of tint
  /// [Tokens.eventTint] is of the accent. [solid] reads on it in both
  /// brightnesses, so an entry takes [wash] behind and [solid] for its edge,
  /// dot and text, one pairing from this palette instead of a hand-picked one.
  Color get wash => solid.withValues(alpha: .12);
}

/// The one palette of workspace and project colours: 22 named colours (the first eight are the defaults) with
/// a variant per brightness ([PaletteTokens.light], [PaletteTokens.dark]).
/// An entity stores only the [PaletteColour.key]; one with no stored colour
/// takes [defaultFor] its stable id, so every entity has a steady colour with
/// nothing written.
class PaletteTokens {
  const PaletteTokens(this.colours);

  /// The colours in picker order; both variants list the same keys.
  final List<PaletteColour> colours;

  /// The colour named [key], or null for an empty or unknown key.
  PaletteColour? byKey(String? key) {
    for (final c in colours) {
      if (c.key == key) return c;
    }
    return null;
  }

  /// How many of the first [colours] an entity can get by default. Only
  /// these hash; the rest are choices. Growing the palette must never change
  /// this, or every entity with no stored colour would change colour.
  static const defaultCount = 8;

  /// A hash of [id] that is the same on every platform (31-multiplier, kept
  /// to 31 bits); the default colour is its remainder over [defaultCount].
  static int hash(String id) {
    var h = 7;
    for (final c in id.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h;
  }

  /// The colour an entity with id [id] shows when it has none stored.
  PaletteColour defaultFor(String id) => colours[hash(id) % defaultCount];

  /// The stored [key]'s colour, else the default of [id].
  PaletteColour resolve(String? key, String id) => byKey(key) ?? defaultFor(id);

  static const light = PaletteTokens([
    PaletteColour('indigo', Color(0xFF4F46E5), Color(0xFFFFFFFF)),
    PaletteColour('blue', Color(0xFF2563EB), Color(0xFFFFFFFF)),
    PaletteColour('purple', Color(0xFF7C3AED), Color(0xFFFFFFFF)),
    PaletteColour('teal', Color(0xFF0F766E), Color(0xFFFFFFFF)),
    PaletteColour('pink', Color(0xFFDB2777), Color(0xFFFFFFFF)),
    PaletteColour('amber', Color(0xFFB45309), Color(0xFFFFFFFF)),
    PaletteColour('green', Color(0xFF15803D), Color(0xFFFFFFFF)),
    PaletteColour('grey', Color(0xFF6B7280), Color(0xFFFFFFFF)),
    PaletteColour('red', Color(0xFFDC2626), Color(0xFFFFFFFF)),
    PaletteColour('orange', Color(0xFFC2410C), Color(0xFFFFFFFF)),
    PaletteColour('lime', Color(0xFF6E7000), Color(0xFFFFFFFF)),
    PaletteColour('sky', Color(0xFF0369A1), Color(0xFFFFFFFF)),
    PaletteColour('violet', Color(0xFF6D28D9), Color(0xFFFFFFFF)),
    PaletteColour('rose', Color(0xFFE11D48), Color(0xFFFFFFFF)),
    PaletteColour('brown', Color(0xFF92400E), Color(0xFFFFFFFF)),
    PaletteColour('slate', Color(0xFF475569), Color(0xFFFFFFFF)),
    PaletteColour('cyan', Color(0xFF0E7490), Color(0xFFFFFFFF)),
    PaletteColour('emerald', Color(0xFF047857), Color(0xFFFFFFFF)),
    PaletteColour('fuchsia', Color(0xFFA21CAF), Color(0xFFFFFFFF)),
    PaletteColour('navy', Color(0xFF1E3A8A), Color(0xFFFFFFFF)),
    PaletteColour('gold', Color(0xFF8A6A00), Color(0xFFFFFFFF)),
    PaletteColour('maroon', Color(0xFF7F1D1D), Color(0xFFFFFFFF)),
  ]);

  static const dark = PaletteTokens([
    PaletteColour('indigo', Color(0xFF818CF8), Color(0xFF111111)),
    PaletteColour('blue', Color(0xFF60A5FA), Color(0xFF111111)),
    PaletteColour('purple', Color(0xFFA78BFA), Color(0xFF111111)),
    PaletteColour('teal', Color(0xFF2DD4BF), Color(0xFF111111)),
    PaletteColour('pink', Color(0xFFF472B6), Color(0xFF111111)),
    PaletteColour('amber', Color(0xFFFBBF24), Color(0xFF111111)),
    PaletteColour('green', Color(0xFF4ADE80), Color(0xFF111111)),
    PaletteColour('grey', Color(0xFF9CA3AF), Color(0xFF111111)),
    PaletteColour('red', Color(0xFFF87171), Color(0xFF111111)),
    PaletteColour('orange', Color(0xFFFB923C), Color(0xFF111111)),
    PaletteColour('lime', Color(0xFFD9E34F), Color(0xFF111111)),
    PaletteColour('sky', Color(0xFF38BDF8), Color(0xFF111111)),
    PaletteColour('violet', Color(0xFFC4B5FD), Color(0xFF111111)),
    PaletteColour('rose', Color(0xFFFB7185), Color(0xFF111111)),
    PaletteColour('brown', Color(0xFFD6A77A), Color(0xFF111111)),
    PaletteColour('slate', Color(0xFF94A3B8), Color(0xFF111111)),
    PaletteColour('cyan', Color(0xFF22D3EE), Color(0xFF111111)),
    PaletteColour('emerald', Color(0xFF34D399), Color(0xFF111111)),
    PaletteColour('fuchsia', Color(0xFFE879F9), Color(0xFF111111)),
    PaletteColour('navy', Color(0xFF7C9CF0), Color(0xFF111111)),
    PaletteColour('gold', Color(0xFFFACC15), Color(0xFF111111)),
    PaletteColour('maroon', Color(0xFFF28B8B), Color(0xFF111111)),
  ]);
}

/// Design tokens shared with the web board (apps/web/lib/web_app.dart). One
/// place for colour, type, spacing, radius and size, so the look is set once.
class Tokens {
  const Tokens({
    required this.frame,
    required this.panel,
    required this.panelBorder,
    required this.divider,
    required this.activeItem,
    required this.onActiveItem,
    required this.logoLower,
    required this.logoUpper,
    required this.rail,
    required this.card,
    required this.cardBorder,
    required this.field,
    required this.selected,
    required this.hover,
    required this.fg,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.statusDoing,
    required this.statusDone,
    required this.statusTodo,
    required this.statusBlocked,
    required this.statusReview,
    required this.warning,
    required this.priorityLow,
    required this.barrier,
    required this.error,
    required this.onError,
    required this.tooltipBackground,
    required this.tooltipText,
    this.type = const TypeTokens(),
    this.space = const SpaceTokens(),
    this.radii = const RadiusTokens(),
    this.borders = const BorderTokens(),
    this.icons = const IconTokens(),
    this.sizes = const SizeTokens(),
    this.motion = const MotionTokens(),
    this.property = const PropertyTokens(),
    this.calendarAdd = const CalendarAddTokens(),
    this.palette = PaletteTokens.light,
  });

  /// Window background: behind the rail and around the panel.
  final Color frame;

  /// The inset content panel.
  final Color panel;

  /// 1px border of the content panel.
  final Color panelBorder;

  /// Thin separators inside the panel (top bar, list rows, detail edge).
  final Color divider;

  /// Fill of the active rail item: the tab that opens into the panel (same
  /// value as [panel] by default), the same on every rail item and in every
  /// state.
  final Color activeItem;

  /// Icon colour on [activeItem].
  final Color onActiveItem;

  /// The two shapes of the davdart logo (lower and upper). Both must stay
  /// visible on [frame], where the rail logo sits.
  final Color logoLower, logoUpper;

  /// Idle rail icon colour.
  final Color rail;

  /// Board cards, detail blocks and the folder bar, on the panel.
  final Color card;

  /// Border of cards.
  final Color cardBorder;

  /// Text field fill.
  final Color field;

  /// Selected row (tree, list) on the panel; also forui's selected tone.
  final Color selected;

  /// Hover tone for rows and buttons.
  final Color hover;

  /// Main text.
  final Color fg;

  /// Secondary text and idle icons inside the panel.
  final Color muted;

  /// Accent: links, focus, the "doing" status, primary buttons.
  final Color accent;

  /// Text on [accent].
  final Color onAccent;

  /// Status colours: doing is green ([statusDoing]), done is blue ([statusDone]),
  /// todo is amber, blocked is red-orange, review is purple ([statusReview]);
  /// backlog and other statuses use [muted]. Done
  /// progress (a project bar) uses [statusDone] too.
  final Color statusDoing;
  final Color statusDone;
  final Color statusTodo;
  final Color statusBlocked;

  /// Review: purple, apart from the muted grey of backlog.
  final Color statusReview;

  /// Priority colours on cards: high uses [error], medium [warning], low
  /// [priorityLow]; no priority uses [muted].
  final Color warning;
  final Color priorityLow;

  /// Scrim behind dialogs and sheets.
  final Color barrier;

  /// Error text and borders, and the text on an error fill.
  final Color error;
  final Color onError;

  /// Tooltip bubble and its text (inverted against the theme).
  final Color tooltipBackground;
  final Color tooltipText;

  /// Colour of pane header titles (the same as the main text).
  Color get paneTitleColor => fg;

  /// Low-alpha fills derived from [accent] and [error]: the focus
  /// ring around a keyboard target, a text selection, and the tint behind a
  /// danger badge. The alphas live only here.
  Color get accentTint => accent.withValues(alpha: .1);
  Color get selectionFill => accent.withValues(alpha: .3);
  Color get dangerTint => error.withValues(alpha: .15);

  /// Project health tones: on track reads as doing, at risk as amber, off
  /// track as the danger tone.
  Color get healthOnTrack => statusDoing;
  Color get healthAtRisk => statusTodo;
  Color get healthOffTrack => dangerTone;

  /// The one danger tone (overdue, failed, a danger count): an alias of
  /// [error]. [statusBlocked] is only for the 'blocked' status.
  Color get dangerTone => error;

  /// forui's destructive pair is the error pair (one danger colour).
  Color get destructive => error;
  Color get onDestructive => onError;

  /// Named surface roles (fill and edge together), so a box picks a role
  /// rather than a fill and a border by hand. [cardSurface]: a card or popup
  /// on the panel. [panelSurface]: the panel, and floating panels such as the
  /// palette. [insetSurface]: a panel-coloured control or chip with the
  /// divider as its edge (tab, detail-header chip, drag ghost). Bare rows have
  /// no surface: they use [selected] and [hover] fills only.
  ({Color fill, Color border}) get cardSurface =>
      (fill: card, border: cardBorder);
  ({Color fill, Color border}) get panelSurface =>
      (fill: panel, border: panelBorder);
  ({Color fill, Color border}) get insetSurface =>
      (fill: panel, border: divider);

  /// The very faint weekend wash behind a calendar day cell (Saturday and
  /// Sunday), and the fills behind a day cell's chips: the event tone, the
  /// task tone.
  Color get weekendTint => muted.withValues(alpha: .05);
  Color get eventTint => accent.withValues(alpha: .12);
  Color get taskTint => statusTodo.withValues(alpha: .16);

  /// Opacity of dimmed content: a canceled card, a ghost left by a drag.
  double get dimmed => .5;

  /// Content outside the current period (a month grid's neighbouring days):
  /// [muted] at [dimmed] opacity.
  Color get faint => muted.withValues(alpha: dimmed);

  /// The lead of a row that shows the check slot beside its glyph (a task, or
  /// a group header with its status dot): [SizeTokens.listLead] and the slot
  /// with the one gap before it. Derived, so widening the glyph column or the
  /// slot moves the titles' x with them rather than leaving the rows that show
  /// a checkbox behind.
  double get listLeadCheck =>
      sizes.listLead + sizes.listCheckSlot + space.inlineGap;

  /// The side padding of a compact [Segmented] segment, both sides.
  double get compactSegmentPad => space.chipPaddingH * 2;

  /// Width of one equal-width [Segmented] segment around a label of
  /// [labelWidth]: side padding, plus the icon and its gap when [withIcon].
  double segmentWidth(double labelWidth, {required bool withIcon}) =>
      labelWidth + (withIcon ? icons.sm + space.xs : 0) + space.lg * 2;

  /// The neutral focus ring of a calendar day that is not selected (a
  /// selection wears the primary fill), on the card corner radius.
  ShapeBorder get calendarDayRing => RoundedSuperellipseBorder(
    side: BorderSide(color: cardBorder, width: borders.hairline),
    borderRadius: BorderRadius.circular(radii.card),
  );

  /// The border of a segmented box, both sides.
  double get segmentBoxBorder => borders.hairline * 2;

  /// The header row's height: the frame inset and the tab strip. The content
  /// panel starts right below it, and the rail's personal group is placed
  /// against it ([railGroupTop]).
  double get headerRowHeight => sizes.frameInset + sizes.tabStrip;

  /// The rail's logo band: the [SizeTokens.railItem] square the logo sits in,
  /// bottom-aligned here, has its centre on the header row's tab centreline
  /// ([SizeTokens.frameInset] plus half a [SizeTokens.tabStrip]).
  double get railLogoBand =>
      sizes.frameInset + sizes.tabStrip / 2 + sizes.railItem / 2;

  /// The y of the rail's first personal item (Home): its centre is on the
  /// centreline of the page's title row, which opens the content panel
  /// ([SizeTokens.paneHeader] under the panel's [BorderTokens.hairline]), so
  /// the icon sits level with the title and the active tab's flare ends on the
  /// rule under the title row.
  double get railGroupTop =>
      headerRowHeight +
      borders.hairline +
      (sizes.paneHeader - sizes.railItem) / 2;

  /// The gap between the wide rail's items. With the first item level with the
  /// page's title row, this puts the second item's tab flare ([RadiusTokens.tab]
  /// above its body) on the rule under that row: half of what the title row has
  /// over an item, plus the flare.
  double get railItemGap => (sizes.paneHeader - sizes.railItem) / 2 + radii.tab;

  /// The height of the rail's logo region: down to one [railItemGap] above
  /// [railGroupTop].
  double get railLogoRegion =>
      (railGroupTop - railItemGap).clamp(0, double.infinity);

  /// The logo's top inside [railLogoRegion]: its centre on the header tab
  /// row's centreline; never negative, whatever the item size.
  double get railLogoTop =>
      (railLogoBand - sizes.railItem).clamp(0, double.infinity);

  /// The height of one wide week row when the month grid has [weeks] rows in a
  /// view of [viewport] pixels: the rows above and below the grid (the page
  /// scroll's own [SpaceTokens.pagePaddingTop] and [SpaceTokens.pagePaddingBottom],
  /// the roles the Calendar view pads by, plus [bottomInset] on a phone)
  /// and the grid card's chrome (its [SpaceTokens.sm] padding and
  /// [BorderTokens.hairline] border, the pane header row, the gaps and weekday
  /// label row under it, and the hairline above the rows) come off first, and
  /// the rest is shared by the rows.
  ///
  /// Never under [SizeTokens.calendarRowMin] (six weeks then keep that height
  /// and the Calendar view scrolls instead of squeezing the bars) and never
  /// over [SizeTokens.calendarCellChips] (the rows do not stretch).
  double calendarRowHeight({
    required double viewport,
    required int weeks,
    double bottomInset = 0,
    bool toolbarStacked = false,
  }) {
    // The view's toolbar sits above the grid, in the page's padding: one row
    // of search and buttons while it is wide, two (the search, then the
    // buttons) under [tableBreakpoint].
    final toolbar =
        sizes.toolbarRow * (toolbarStacked ? 2 : 1) +
        (toolbarStacked ? space.cardGap : 0);
    final chrome =
        space.pagePaddingTop +
        bottomInset +
        space.pagePaddingBottom +
        toolbar +
        space.cardGap +
        space.sm * 2 +
        borders.hairline * 2 +
        sizes.paneHeader +
        space.xs * 2 +
        sizes.calendarWeekdayRow +
        borders.hairline;
    if (!viewport.isFinite || weeks < 1) return sizes.calendarCellChips;
    return ((viewport - chrome) / weeks).clamp(
      sizes.calendarRowMin,
      sizes.calendarCellChips,
    );
  }

  /// The height of the Week and Day timed area: what the viewport leaves
  /// under the toolbar, the header and a two-lane strip, never under six
  /// hours' worth. The area scrolls on its own inside that height, so the
  /// page does not scroll twice.
  double calendarTimeAreaHeight({
    required double viewport,
    double bottomInset = 0,
  }) {
    final least = sizes.calendarHourRow * 6;
    if (!viewport.isFinite) return sizes.calendarHourRow * 10;
    final chrome =
        space.pagePaddingTop +
        bottomInset +
        space.pagePaddingBottom +
        sizes.toolbarRow +
        space.cardGap +
        space.sm * 2 +
        sizes.paneHeader +
        sizes.segmentHeight +
        space.xs * 3 +
        sizes.calendarWeekdayRow +
        sizes.calendarNumber +
        sizes.calendarLanePitch * 2 +
        borders.hairline * 3;
    return (viewport - chrome).clamp(least, double.infinity);
  }

  /// The width of a tab whose label is [label] wide: its padding, icon and
  /// label, plus the dirty dot and the close button when present, between
  /// [SizeTokens.tabMin] and [SizeTokens.tabMax].
  double tabWidth(double label, {bool closable = false, bool dirty = false}) =>
      (space.md +
              icons.sm +
              space.sm +
              label +
              (dirty ? space.sm + sizes.statusDot : 0) +
              (closable ? space.sm + sizes.tabClose : 0) +
              space.xs +
              space.md)
          .clamp(sizes.tabMin, sizes.tabMax);

  /// The height of one hour in the Week and Day time grid: the viewport's
  /// share of a working day (ten hours) so that day fits without scrolling,
  /// never under [SizeTokens.calendarHourRow].
  double calendarHourPitch(double areaHeight) => areaHeight.isFinite
      ? (areaHeight / 10).clamp(sizes.calendarHourRow, double.infinity)
      : sizes.calendarHourRow;

  final TypeTokens type;
  final SpaceTokens space;
  final RadiusTokens radii;
  final BorderTokens borders;
  final IconTokens icons;
  final SizeTokens sizes;
  final MotionTokens motion;
  final PropertyTokens property;
  final CalendarAddTokens calendarAdd;

  /// The shared colours of workspaces and projects (this brightness).
  final PaletteTokens palette;

  /// The same tokens for the narrow layout (below [wideBreakpoint]): the
  /// phone type and space scales, everything else as is. [tokensOf] applies
  /// it; widgets never pick it by hand.
  Tokens get phone =>
      _phone[this] ??= copyWith(type: type.phone, space: space.phone);
  static final Expando<Tokens> _phone = Expando('phoneTokens');

  /// A copy with some colours or groups replaced (used by tests and previews).
  Tokens copyWith({
    Color? frame,
    Color? panel,
    Color? accent,
    Color? fg,
    TypeTokens? type,
    SpaceTokens? space,
    RadiusTokens? radii,
    BorderTokens? borders,
    IconTokens? icons,
    SizeTokens? sizes,
    PropertyTokens? property,
    CalendarAddTokens? calendarAdd,
  }) => Tokens(
    frame: frame ?? this.frame,
    panel: panel ?? this.panel,
    panelBorder: panelBorder,
    divider: divider,
    activeItem: activeItem,
    onActiveItem: onActiveItem,
    logoLower: logoLower,
    logoUpper: logoUpper,
    rail: rail,
    card: card,
    cardBorder: cardBorder,
    field: field,
    selected: selected,
    hover: hover,
    fg: fg ?? this.fg,
    muted: muted,
    accent: accent ?? this.accent,
    onAccent: onAccent,
    statusDoing: statusDoing,
    statusDone: statusDone,
    statusTodo: statusTodo,
    statusBlocked: statusBlocked,
    statusReview: statusReview,
    warning: warning,
    priorityLow: priorityLow,
    barrier: barrier,
    error: error,
    onError: onError,
    tooltipBackground: tooltipBackground,
    tooltipText: tooltipText,
    type: type ?? this.type,
    space: space ?? this.space,
    radii: radii ?? this.radii,
    borders: borders ?? this.borders,
    icons: icons ?? this.icons,
    sizes: sizes ?? this.sizes,
    motion: motion,
    property: property ?? this.property,
    calendarAdd: calendarAdd ?? this.calendarAdd,
    palette: palette,
  );

  // Craftox brand colours (see memory/brand-colours.md).
  static const light = Tokens(
    frame: Color(0xFFE9E9E4),
    panel: Color(0xFFFFFFFF),
    panelBorder: Color(0xFFD9D9D3),
    divider: Color(0xFFE8E8E3),
    activeItem: Color(0xFFFFFFFF),
    onActiveItem: Color(0xFF111111),
    logoLower: Color(0xFF434343),
    logoUpper: Color(0xFF9A9A9A),
    rail: Color(0xFF5F6257),
    card: Color(0xFFF6F6F2),
    cardBorder: Color(0xFFE2E2DC),
    field: Color(0xFFF3F3EF),
    selected: Color(0xFFEDEDE8),
    hover: Color(0xFFF1F1EC),
    fg: Color(0xFF1B1D18),
    muted: Color(0xFF585B51),
    accent: Color(0xFF2E6C0F),
    onAccent: Color(0xFFFFFFFF),
    statusDoing: Color(0xFF0E8F86),
    statusDone: Color(0xFF2F5FD0),
    statusTodo: Color(0xFFD8A23A),
    statusBlocked: Color(0xFFD9694F),
    statusReview: Color(0xFF7C3AED),
    warning: Color(0xFFC25A00),
    priorityLow: Color(0xFF56708C),
    barrier: Color(0x33000000),
    error: Color(0xFFE7000B),
    onError: Color(0xFFFAFAFA),
    tooltipBackground: Color(0xFF1B1D18),
    tooltipText: Color(0xFFF2F2F2),
  );

  static const dark = Tokens(
    frame: Color(0xFF12161B),
    panel: Color(0xFF15191E),
    panelBorder: Color(0xFF2A3128),
    divider: Color(0xFF242B23),
    activeItem: Color(0xFF1C2129),
    onActiveItem: Color(0xFFE9ECDF),
    logoLower: Color(0xFF5A6155),
    logoUpper: Color(0xFFE9ECDF),
    rail: Color(0xFF8B9083),
    card: Color(0xFF1C2129),
    cardBorder: Color(0xFF2A3128),
    field: Color(0xFF1C2129),
    selected: Color(0xFF222833),
    hover: Color(0xFF1F252E),
    fg: Color(0xFFE9ECDF),
    muted: Color(0xFFA7AC9C),
    accent: Color(0xFF7CE838),
    onAccent: Color(0xFF0B1004),
    statusDoing: Color(0xFF2DC4B4),
    statusDone: Color(0xFF8FB0FF),
    statusTodo: Color(0xFFD8A23A),
    statusBlocked: Color(0xFFD9694F),
    statusReview: Color(0xFFA78BFA),
    warning: Color(0xFFFF9A4A),
    priorityLow: Color(0xFF9AB0C8),
    barrier: Color(0x7A000000),
    error: Color(0xFFFF6467),
    onError: Color(0xFFFAFAFA),
    tooltipBackground: Color(0xFF222833),
    tooltipText: Color(0xFFE9ECDF),
    palette: PaletteTokens.dark,
  );

  /// Width at which the sidebar stays on screen instead of a drawer.
  static const double wideBreakpoint = 880;

  /// Content width at which a [Grid12] lays its cells side by side instead of
  /// stacking them.
  static const double gridBreakpoint = 880;

  /// The two-column split of a page (Calendar: grid and list; Inbox: item
  /// pane and list), on the [Grid12]: the main column's span and the side
  /// column's.
  static const int splitMainSpan = 8;
  static const int splitSideSpan = 4;

  /// Width at which the detail opens beside the list instead of replacing it.
  static const double splitBreakpoint = 1280;

  /// Width below which the Home Today cards stack in one column.
  static const double stackBreakpoint = 600;

  /// Card width below which a table's rows stack their cells (the Portfolio).
  /// Fixed columns (116 + 140 + 48 + 56 + 72) + five 24 gaps + 120 for the
  /// project name + 2 x 16 card padding = 704, rounded up.
  static const double tableBreakpoint = 710;
}
