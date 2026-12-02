# Spacing roles, phase 1 (2026-11-30)

Branch spacing-roles (from main 1909cbc). The scale is unchanged; roles alias it, so a value changes in one place (`SpaceTokens` in apps/app/lib/theme/tokens.dart).

## Roles (px today)

pagePaddingH xl 16, pagePaddingTop lg 12, pagePaddingBottom xl 16 (fab inset added separately), cardGap lg 12, sectionGap xxl 20, cardPadding md 8, rowGap sm 6, inlineGap sm 6, inlineGapTight xs 4.

## Widgets (lib/ui/page_layout.dart)

- `pagePadding(context, fab:)`: EdgeInsets from the page roles, for ListView pages.
- `PageScroll(fab, cap, controller)`: scroll view with the page roles, optional fab inset and ContentCap.
- `CardStack`: Column, cardGap apart.
- `SectionGap`: SizedBox of sectionGap for hand-laid columns.
- `PageSection(title, child)`: SectionLabel above content, rowGap apart (named PageSection because `Section` exists in app_state). Not yet used by a screen.

## Migrated screens and visible changes

- Home dashboard: same look (xl/lg/xl, xl+fab, cardGap 12). Phone switcher unchanged.
- Project Overview: top padding 8 to 12. Wrap spacing 8 to 6, run spacing 2 to 4, percent/line gap 8 to 6, progress block gaps xs 4 to rowGap 6.
- Project Board: page padding now 16 sides, 12 top, 16 bottom (was 12 all round); column gap 12 (unchanged); card-to-card gap 8 to 12 (also the "Show all" button); accordion padding follows page roles. Column header internals left as is (comment).
- Home board: card-to-card 8 to 12.
- Mobile grid: padding 12 to 16 sides/bottom; gaps 8 to 12.
- Events panel: padding 12/8/12/40 to 16/12/16/16; section and day-block gap 8 to 12.
- Inbox panel: header 12/8/12/6 to 16/12/16/6; list 12/0/12/40 to 16/0/16/16.
- Tasks panel: same as Inbox.
- Item pages (note, task, event detail): section gaps 16 and 20 now all sectionGap 20; description label gap 6 (same). Page padding left as is.

Bottom padding in panels dropped from 40 to 16: check that the last row still scrolls clear.

## Still on the raw scale

design_rules_test rule "spacing uses role tokens, not the raw scale": raw `t.space.xxs..huge` only in tokens, theme, card_box, section_card, section_label. The rule reads any `.space.<raw name>` whatever holds the tokens (`t`, `tk`, `tokensOf(ctx)`, `const SpaceTokens()`), so a renamed context or a static-scale read is no longer exempt: 51 files with 374 uses sit on an exact-count allowlist (largest: calendar_view 40, sections 34, parts 19, projects_panel 18). Counts must shrink as screens migrate; stale entries fail. Merging bulk-actions added `bulk_bar.dart` (5): the bar's own edge insets and the count-to-actions gap, not a page or card role.

The six dialogs that named their context `ctx` were migrated: a dialog's block stack (form fields, text over a picker) is a `cardGap` stack, so New note, New Space (both columns), Sign in, Connect and New folder keep their 12, and Move Space's paragraph gap is `rowGap` (4 to 6) and its text-to-picker gap `cardGap` (8 to 12).

## Not done

Scale collapse and off-scale insets (rowInset etc.), PropertyTokens merge, item-page padding (xxl,md,xxl,huge), dense list and column-internal gaps.

## Tests updated

test/home_grid_test.dart (two board-width tests): columns now sit pagePaddingH (16) from the cap edges and cardGap (12) apart, instead of 12 all round. design_rules_test gained the raw-scale rule. Full `flutter test -j 1`: all other tests passed.

Verified 2026-12-01: analyze clean, the changed and migrated-screen tests pass. Page padding is now asserted through the roles: test/page_spacing_test.dart (Home and Project Overview scroll padding with the fab inset, panel list ending one pagePaddingBottom above the pane, and the Inbox last row clear of the mobile bar on a phone); home_grid_test also checks the scrolling and accordion board columns sit pagePaddingH from the edges.
