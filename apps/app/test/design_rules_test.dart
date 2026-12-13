import 'dart:io';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

class _Source implements NoteSource {
  @override
  Future<List<Note>> load() async => [Note(uid: 'a', summary: 'One')];
}

/// Design rules for lib/ui: look values live only in lib/theme/tokens.dart,
/// and anything that repeats is a shared component (CardBox, Surface,
/// CountBadge, EmptyState, SectionLabel, ...), never hand-built inline.
///
/// Each rule is a regex over the comment-stripped source, with allowlists for
/// the files where the literal is geometry the design does not own. A rule
/// that goes red means a call site should use a token or a shared component;
/// do not weaken the rule.

/// Every lib/ui source file, recursively.
Iterable<File> _uiFiles() sync* {
  for (final e in Directory('lib/ui').listSync(recursive: true)) {
    if (e is File && e.path.endsWith('.dart')) yield e;
  }
}

/// Source with comments (`//`, `/* */`) blanked to spaces, so a doc comment
/// never trips a rule, while string contents (`'http://x'`) stay intact.
/// Newlines are kept, so line numbers still match the file.
String _strip(String s) {
  final out = StringBuffer();
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    final two = i + 1 < s.length ? s.substring(i, i + 2) : '';
    if (two == '//') {
      while (i < s.length && s[i] != '\n') {
        out.write(' ');
        i++;
      }
    } else if (two == '/*') {
      var depth = 0;
      while (i < s.length) {
        final pair = i + 1 < s.length ? s.substring(i, i + 2) : '';
        if (pair == '/*') {
          depth++;
          out.write('  ');
          i += 2;
        } else if (pair == '*/') {
          depth--;
          out.write('  ');
          i += 2;
          if (depth == 0) break;
        } else {
          out.write(s[i] == '\n' ? '\n' : ' ');
          i++;
        }
      }
    } else if (c == "'" || c == '"') {
      final raw = i > 0 && s[i - 1] == 'r';
      final triple = s.startsWith(c * 3, i);
      final close = triple ? c * 3 : c;
      out.write(close);
      i += close.length;
      while (i < s.length && !s.startsWith(close, i)) {
        if (!raw && s[i] == r'\' && i + 1 < s.length) {
          out.write(s.substring(i, i + 2));
          i += 2;
        } else {
          if (!triple && s[i] == '\n') break;
          out.write(s[i]);
          i++;
        }
      }
      if (i < s.length && s.startsWith(close, i)) {
        out.write(close);
        i += close.length;
      }
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

String _literal(File f) => _strip(f.readAsStringSync());

int _line(String src, int at) =>
    '\n'.allMatches(src.substring(0, at)).length + 1;

/// One design rule: [pattern] must not match in any scanned file outside
/// [exempt] and [allow].
///
/// [allow] is a ratchet: each file maps to the exact number of matches it may
/// still have. Fewer or more fails, so a fixed site forces the entry to
/// shrink or go, and a new breach in an allowed file is caught.
class _Rule {
  const _Rule(
    this.name,
    this.pattern, {
    this.exempt = const {},
    this.allow = const {},
    this.only,
    required this.bad,
  });

  /// When set, only files whose path matches are scanned.
  final RegExp? only;

  final String name;
  final RegExp pattern;

  /// Files exempt for this rule (they own the literal by design).
  final Set<String> exempt;

  /// Files allowed a fixed number of matches although they are not shared
  /// components.
  final Map<String, int> allow;

  /// A snippet the rule must catch: the self-test proves it fires.
  final String bad;
}

const _tokens = 'lib/theme/tokens.dart';
const _theme = 'lib/ui/theme.dart';

/// A non-zero number literal (`8`, `0.5`, `.5`; not `0`).
const _num = r'(?:[1-9]|0*\.0*[1-9])';

/// The menu, dialog and property files the picker-words rule scans.
final _pickerFiles = RegExp(r'menu|dialog|property/');

final _rules = <_Rule>[
  _Rule(
    'radius from spacing',
    RegExp(
      r'BorderRadius\.circular\(\s*t\.space\.|'
      r'Radius\.circular\(\s*\w+\.space\.',
    ),
    bad: 'borderRadius: BorderRadius.circular(t.space.md),',
  ),
  _Rule(
    'radius argument from a radius token',
    RegExp(
      r'BorderRadius\.circular\((?!\s*(?:t\.radii\.|(?:widget\.)?radius\b))',
    ),
    bad: 'final r = 8; borderRadius: BorderRadius.circular(r),',
  ),
  _Rule(
    'radius from a local number',
    RegExp(r'\b(?:final|var|double)\s+\w*[rR]adius\w*\s*=\s*\d'),
    bad: 'final radius = 8.0;',
  ),
  _Rule(
    'alpha is a token',
    RegExp(
      r'withValues\(\s*alpha:\s*[0-9.]|withOpacity\(|withAlpha\(|'
      r'Opacity\([^)]*opacity:\s*[0-9.]',
    ),
    exempt: {_tokens, _theme},
    bad: 'color: t.accent.withValues(alpha: 0.1),',
  ),
  _Rule(
    'font weight is a token',
    RegExp(r'FontWeight\.w\d'),
    exempt: {_tokens},
    bad: 'fontWeight: on ? FontWeight.w600 : FontWeight.w400,',
  ),
  _Rule(
    'text style is a token style',
    RegExp(r'\bTextStyle\(\s*color:|fontSize:\s*t\.type\.'),
    bad: "Text('x', style: TextStyle(color: t.muted)),",
  ),
  _Rule(
    'text style is a token style (weight)',
    RegExp(r'\bTextStyle\(\s*(?:color|fontWeight):'),
    bad: 'style: TextStyle(fontWeight: t.type.bold),',
  ),
  _Rule(
    'no arithmetic on tokens',
    RegExp(
      r't\.(space|sizes|radii)\.\w+\s*[-+*/]\s*(t\.|\d)|'
      r'[\d)]\s*\*\s*t\.space',
    ),
    allow: {
      'lib/ui/shell_frame.dart': 1, // the panel's inner corner radius
      'lib/ui/app.dart': 1, // strip edge inset from the panel corner
      'lib/ui/tab_strip.dart': 2, // tab widths from their parts
    },
    bad: 'padding: EdgeInsets.only(top: t.space.lg - t.space.xxs),',
  ),
  _Rule(
    'no raw sizes',
    RegExp(
      r'\b(?:width|height|size|spacing|runSpacing|dimension):\s*'
      '$_num|'
      r'(?:minWidth|minHeight|maxWidth|maxHeight|thickness|blur|'
      r'strokeWidth):\s*'
      '$_num|'
      r'Offset\(\s*'
      '$_num|'
      r'\bSize\(\s*'
      '$_num|'
      r'\bSize\.square\(\s*'
      '$_num',
    ),
    exempt: {_tokens, _theme},
    bad: 'SizedBox(width: 24), Size(0.5, 4), Offset(.5, 1),',
  ),
  _Rule(
    'no colour literals or other colour APIs',
    RegExp(
      r'\bColor\(\s*0x|\bColor\(\s*\d|\bColors\.|Color\.from|'
      r'CupertinoColors\.|FColors\.',
    ),
    exempt: {_tokens, _theme},
    bad: 'color: const Color(0xFF000000),',
  ),
  _Rule(
    'no bare font-size, tracking or radius literals',
    RegExp(r'fontSize:\s*\d|letterSpacing:\s*-?\.?\d|Radius\.circular\(\s*\d'),
    exempt: {_tokens},
    bad: 'fontSize: 13,',
  ),
  _Rule(
    'card, selected and hover fills stay in shared surfaces',
    // Any read of the fill tokens, so `final c = t.card;` is caught too.
    RegExp(r'\b(?:t|tokens|tk|tokensOf\(context\))\.(?:card|selected|hover)\b'),
    exempt: {
      'lib/ui/surface.dart', // the row surface
      _theme, // forui colour scheme from the tokens
    },
    allow: {
      'lib/ui/shell_frame.dart': 1, // the tab hover over the panel join
    },
    bad: 'final c = t.card;',
  ),
  _Rule(
    // Scans lib/ui only: it stops the old `relativeAgo` and a typed
    // `String relative...(` declaration from returning there; the one
    // formatter lives in lib/state/event_rules.dart.
    'lib/ui declares no relative-time formatter of its own',
    RegExp(r'\brelativeAgo\b|\bString relative\w*\('),
    bad: 'String relativeAgo(DateTime at) => "";',
  ),
  _Rule(
    'empty and error text uses EmptyState',
    RegExp(r"Text\(\s*'(?:No |Nothing)"),
    bad: "Text('No notes'),",
  ),
  _Rule(
    'the tasks panel shows empty states through EmptyState',
    // The old hand-built _Note (a muted caption) must not return; the panel
    // takes its empty captions from EmptyState, whatever wording they carry.
    RegExp(r'class\s+_Note\b|Text\(\s*text\s*,\s*style:'),
    only: RegExp(r'lib/ui/tasks_panel\.dart$'),
    bad: 'class _Note extends StatelessWidget {}',
  ),
  _Rule(
    'agenda rows are the one shared AgendaRow',
    // The Events panel, the calendar page's agenda and the picked-day card all
    // build their rows from one row with a kind variant (AgendaRow,
    // agenda_card.dart); the separate EventRow and TaskDueRow, or a private
    // copy of their shape, may not return.
    RegExp(
      r'class\s+_?(?:EventRow|TaskDueRow|Agenda\w*Row)\w*\s+extends|'
      r'\b(?:EventRow|TaskDueRow)\(',
    ),
    exempt: {'lib/ui/agenda_card.dart'},
    bad: 'class TaskDueRow extends StatelessWidget {}',
  ),
  _Rule(
    'shared empty-state wording comes from EmptyText',
    // The shared states (no matches, no notes, nothing on this day...) are
    // spelled once in EmptyText, so a screen cannot word the same state its
    // own way; the picked-day card's caption is one of them.
    RegExp(
      r"'(?:No matches|No notes(?: yet)?|No tasks yet|Nothing coming up|"
      r"Nothing changed yet|Nothing assigned to you|Nothing on this day)'",
    ),
    exempt: {'lib/ui/empty_state.dart'},
    bad: "EmptyState('Nothing on this day')",
  ),
  _Rule(
    'Home task rows use the shared ItemRow',
    // The hand-built personal task row (its own icon, OverflowTip title and
    // caption note) must not return: Home's rows are ItemRow, like Recent
    // and Assigned.
    RegExp(r'\bOverflowTip\(|\bIcon\(\s*kindIcon'),
    only: RegExp(r'lib/ui/home_page\.dart$'),
    bad: 'Icon(kindIcon(true), size: t.icons.md, color: t.muted),',
  ),
  _Rule(
    'durations and curves are motion tokens',
    // Date arithmetic (hours, days, minutes) is not motion.
    RegExp(
      r'Duration\(\s*(?:milli|micro)?seconds:|\bCurves\.|\bCubic\(|'
      r'\bCurve\b',
    ),
    exempt: {_tokens},
    allow: {
      'lib/ui/calendar_view.dart': 1, // an end-of-day second, not motion
    },
    bad: 'duration: const Duration(milliseconds: 150),',
  ),
  _Rule(
    'the click cursor comes from the app theme',
    // One pointer rule: FTappable gets the click cursor from the theme
    // (lib/ui/theme.dart), so a row never sets it by hand; only markdown
    // links, which are text spans, name it themselves.
    RegExp(r'SystemMouseCursors\.click'),
    exempt: {_theme},
    allow: {'lib/ui/markdown_lite.dart': 2},
    bad: 'MouseRegion(cursor: SystemMouseCursors.click, child: row)',
  ),
  _Rule(
    'popup action rows are the one menuActionItem',
    // note_menu, task_menu and event_menu once each built their own
    // icon-and-label FItem helper; each now only wraps menuActionItem
    // (menu_row.dart), so no further local row builder may appear.
    RegExp(r'FItem\s+row\('),
    allow: {
      'lib/ui/note_menu.dart': 1,
      'lib/ui/task_menu.dart': 1,
      'lib/ui/event_menu.dart': 1,
      'lib/ui/scope_bar.dart': 1, // choice rows with a check, not actions
    },
    bad: 'FItem row(String label) => FItem(title: Text(label));',
  ),
  _Rule(
    'taps go through FTappable',
    RegExp(r'GestureDetector\(|InkWell\('),
    allow: {
      'lib/ui/app.dart': 1, // the edge-swipe drag zone
      'lib/ui/mobile_nav.dart': 1, // long-press timing on the phone bar
      'lib/ui/note_menu.dart': 1, // long press opens the sheet
      'lib/ui/resize_handle.dart': 1, // drag handle
      'lib/ui/task_parts.dart': 1, // the card touch box
    },
    bad: 'GestureDetector(onTap: () {}),',
  ),
  _Rule(
    'status, priority and due pickers are built once',
    RegExp(
      r"'Set (?:status|priority|due)'|'No priority'|'needs-action'|"
      r"'in-process'|PickerOption\(\s*'(?:high|medium|low|backlog|todo|doing)'|"
      r'\bFCalendar\b',
    ),
    only: _pickerFiles,
    exempt: {
      'lib/ui/property/property_defs.dart',
      'lib/ui/property/date_property_picker.dart',
    },
    bad: "NoteMenuItem('Set status', FLucideIcons.circleDot, () {}),",
  ),
  _Rule(
    'Overview pages show tasks by status and upcoming only through the shared cards',
    // Workspace Overview, project Overview and Home share TasksByStatusCard
    // and UpcomingCard (scoped by what they are given); a page never builds
    // its own segmented status bar or a card titled the same.
    RegExp(r"\bSegmentedBar\(|title:\s*'(?:Upcoming|Tasks by status)'"),
    only: RegExp(
      r'lib/ui/(?:workspace_overview|project_overview|home_page)\.dart$',
    ),
    bad: "SectionCard(title: 'Upcoming', children: [])",
  ),
  _Rule(
    'a card header link is the shared CardLink, never a private copy',
    // "See all" and "History" share one look and one touch target.
    RegExp(r'class _(?:SeeAll|\w*CardLink|\w*HeaderLink)\b'),
    only: RegExp(r'lib/ui/'),
    bad: 'class _SeeAll extends StatelessWidget {}',
  ),
  _Rule(
    'page layouts place their cards on Grid12, not on flex',
    // A page-level layout file lists its columns as Grid12 cells (span of 12);
    // an Expanded or Flexible with a flex is a hand-made column split. Add a
    // page file to the `only` list when it moves onto the grid.
    RegExp(r'\b(?:Expanded|Flexible)\(\s*flex:'),
    only: RegExp(
      r'lib/ui/(?:workspace_overview|project_overview|home_page|calendar_view)\.dart$',
    ),
    bad: 'Row(children: [Expanded(flex: 2, child: a), Expanded(child: b)])',
  ),
  _Rule(
    'workspace list pages take fold, toolbar and row shell from the shared parts',
    // Tasks, Notes, the Inbox and Calendar are one pattern: GroupFolds,
    // FoldAllButton, ListToolbar (list_page_parts.dart) and ListRowShell
    // (work_item_row.dart). A page file builds none of them by hand;
    // Calendar is the shared CalendarView.
    RegExp(
      r'FLucideIcons\.chevrons(?:DownUp|UpDown)|\bWrap\(|\bFTappable\(|'
      r'\b_collapsed\b|\bGestureDetector\(|\bInkWell\(',
    ),
    only: RegExp(
      r'lib/ui/(?:workspace_tasks|notes_list_page|workspace_calendar|'
      r'inbox_page)\.dart$',
    ),
    bad: 'final buttons = Wrap(children: [filter, group]);',
  ),
  _Rule(
    'every main-area notes list is the one NotesListPage',
    // The workspace Notes page, a project's Notes view and Home's Notes view
    // are NotesListPage with a scope. The one tree (notes_tree.dart) is what
    // the page's Tree mode places; nothing else places the notes rows or the
    // tree walk, or groups note entries, itself.
    RegExp(
      r'\bnotesTreeRows\(|\bNoteListRow\(|'
      r'\bgroupNoteEntries\(|\bnotesRowEntry\(',
    ),
    exempt: {
      'lib/ui/notes_tree.dart',
      'lib/ui/notes_list_page.dart',
      'lib/ui/note_list_row.dart',
    },
    bad: 'return notesTreeRows(context, state, roots: [], mode: m, rows: []);',
  ),
  _Rule(
    'an avatar circle with an initial is drawn only by WorkspaceAvatar',
    // `substring(0, 1)` counts only in a ui file that also talks of an
    // initial, an avatar or a circle decoration.
    RegExp(
      r'CircleAvatar\(|^(?=[\s\S]*(?:initial|vatar|BoxShape\.circle))'
      r'[\s\S]*?(?:substring\(\s*0\s*,\s*1\s*\)|\.characters\.first)',
    ),
    only: RegExp(r'lib/ui/'),
    exempt: {'lib/ui/workspace_avatar.dart'},
    bad: "final initial = name.substring(0, 1);",
  ),
  _Rule(
    'WorkspaceAvatar has one size: no size argument',
    RegExp(r'WorkspaceAvatar\([^)]*\bsize:'),
    bad: 'WorkspaceAvatar(name: n, size: 20)',
  ),
  _Rule(
    'a bare count in a Text is the shared CountBadge',
    RegExp(r"Text\(\s*'\$\{?[\w.]*(?:count|Count)\w*\}?'"),
    only: RegExp(r'lib/ui/'),
    bad: "Text('\${s.count}', style: t.type.bodyStyle)",
  ),
  _Rule(
    'a badge is drawn by the chips family (chips.dart), not FBadge in a screen',
    RegExp(r'\bFBadge\('),
    only: RegExp(r'lib/ui/'),
    exempt: {'lib/ui/chips.dart'},
    bad: 'FBadge(child: Text(label))',
  ),
  _Rule(
    'an icon button has the one glyph size: no iconSize override',
    RegExp(r'\biconSize:'),
    only: RegExp(r'lib/ui/'),
    bad: 'IconAction(iconSize: 20, icon: i, tooltip: t, onPress: f)',
  ),
  _Rule(
    'who acted is the shared IdentityMark / AuthorLine, not a bare user or bot glyph',
    RegExp(r'FLucideIcons\.(?:bot|user)\b'),
    exempt: {'lib/ui/identity.dart'},
    allow: {
      // Menu and picker glyphs, not an author mark.
      'lib/ui/sections.dart': 1, // the Agents settings row
      'lib/ui/property/assignee_property_picker.dart': 1,
      'lib/ui/property/property_defs.dart': 1,
    },
    bad: 'Icon(agent ? FLucideIcons.bot : FLucideIcons.user)',
  ),
  _Rule(
    'the edit pencil is the shared EditAction (menu items are counted)',
    RegExp(r'FLucideIcons\.pencil\b|\bIcons\.edit'),
    exempt: {'lib/ui/parts.dart'}, // EditAction
    allow: {
      // Menu rows and state icons, not edit buttons.
      'lib/ui/inbox_card.dart': 1, // the "captured" reason icon
      'lib/ui/mobile_item.dart': 1, // the preview/edit toggle
      'lib/ui/note_menu.dart': 1,
      'lib/ui/scope_bar.dart': 1,
      'lib/ui/tab_strip.dart': 1,
    },
    bad: 'IconAction(tooltip: "Edit", icon: FLucideIcons.pencil)',
  ),
  _Rule(
    'an avatar is paired with its title by AvatarTitle',
    // AvatarTitle owns the avatar gap; the rail has no title.
    RegExp(r'\bWorkspaceAvatar\('),
    exempt: {'lib/ui/workspace_avatar.dart'},
    allow: {'lib/ui/shell_frame.dart': 1}, // the rail avatar, no title
    bad: 'Row(children: [WorkspaceAvatar(name: n), Text(n)])',
  ),
  _Rule(
    'the colour palette is read only by the avatar and the colour picker',
    // One palette (PaletteTokens): an avatar's colour comes from
    // WorkspaceAvatar, a swatch from ColourPicker; nothing else reads it,
    // through `t.palette`, a renamed variable or a stored copy.
    RegExp(r'(?<!FLucideIcons)\.palette\b'),
    exempt: {'lib/ui/workspace_avatar.dart', 'lib/ui/colour_picker.dart'},
    bad: 'final p = tok.palette;',
  ),
  _Rule(
    'calendar entries take their colour only from the shared project-colour helper',
    // Every bar, chip, block, marker and agenda row on the calendar reads its
    // tone through projectColourOf (workspace_avatar.dart), which resolves the
    // project index and the palette pair; the view itself never reaches for
    // the palette, an entity look or the project index to colour an entry, and
    // an item outside any project keeps the neutral accent or todo tone.
    RegExp(r'\.palette\b|\bEntityLook\(|\bprojectLookOf\(|\bPaletteTokens\.'),
    only: RegExp(r'lib/ui/calendar_view\.dart$'),
    bad: "final c = t.palette.resolve('teal', uid).solid;",
  ),
  _Rule(
    'the workspace Overview glyph is one constant, never the house',
    // workspaceOverviewIcon (section_registry.dart) is the dashboard glyph of
    // the panel entry, the workspace Home tab and the project Overview; no
    // other file spells it, so none can drift back to the personal house.
    RegExp(r'FLucideIcons\.layoutDashboard\b'),
    exempt: {'lib/ui/section_registry.dart'},
    bad: 'icon: FLucideIcons.layoutDashboard,',
  ),
  _Rule(
    'a hairline rule is the shared HairlineRule',
    // The ratchet: files not yet moved to HairlineRule keep their count; a
    // new rule drawn by hand fails.
    RegExp(
      r'Container\(\s*height:\s*\w+\.borders\.hairline,\s*color:\s*'
      r'\w+\.divider\b',
    ),
    exempt: {'lib/ui/hairline.dart'},
    allow: {},
    bad: 'Container(height: t.borders.hairline, color: t.divider)',
  ),
  _Rule(
    'the icon set is listed only by IconPicker and read only by the avatar',
    RegExp(r'\bentityIcons?\b'),
    exempt: {
      'lib/ui/entity_icons.dart',
      'lib/ui/icon_picker.dart',
      'lib/ui/workspace_avatar.dart',
    },
    bad: 'for (final e in entityIcons.entries) Icon(e.value)',
  ),
  _Rule(
    'icon and colour pickers are placed only by the shared edit dialog',
    // Workspace and project create/edit are one dialog; a screen that needs
    // an icon or colour opens showEntityEditDialog, never its own pickers.
    RegExp(r'\b(?:IconPicker|ColourPicker)\('),
    exempt: {'lib/ui/icon_picker.dart', 'lib/ui/colour_picker.dart'},
    allow: {'lib/ui/entity_edit_dialog.dart': 2},
    bad: 'ColourPicker(selected: c, id: id, onChanged: set)',
  ),
  _Rule(
    'dashboard cards take their padding from SectionCard, not per card',
    // One card padding (SpaceTokens.cardInset) lives in SectionCard and the
    // stat tile; these page files add no insets of their own beyond the
    // table rows' vertical gap.
    RegExp(r'EdgeInsets\.|\broomy\b'),
    only: RegExp(
      r'lib/ui/(?:workspace_overview|project_overview|about_card|details_card|tasks_by_status_card|upcoming_card)\.dart$',
    ),
    allow: {
      'lib/ui/workspace_overview.dart': 1, // Portfolio row
      // The phone switcher's page inset, the progress line, the stat tile's
      // cardInset, the "+n more" link and the upcoming group gap.
      'lib/ui/project_overview.dart': 1,
      'lib/ui/tasks_by_status_card.dart': 1, // the status rows' vertical gap
    },
    bad: 'CardBox(padding: EdgeInsets.all(t.space.lg), child: x)',
  ),
  _Rule(
    'a dialog gets its close and Cancel from the shared frame',
    // showAppDialog draws the X and drops a Cancel from every dialog that is
    // not `destructive`; only the destructive confirmations (and the About
    // card's inline form) name a CancelButton or a "Cancel" label.
    RegExp(r"\bCancelButton\(|Text\(\s*'Cancel'\s*\)"),
    exempt: {'lib/ui/parts.dart'},
    allow: {
      'lib/ui/about_card.dart': 1, // the inline form, not a dialog
      'lib/ui/agent_dialogs.dart': 1, // Revoke agent
      'lib/ui/activity_section.dart': 1, // Changed since
      'lib/ui/app.dart': 1, // Unsaved changes (Keep editing)
      'lib/ui/comments_section.dart': 1, // Delete comment
      'lib/ui/composer.dart': 1, // the inline comment editor's Cancel
      'lib/ui/edit_note_dialog.dart': 2, // Delete note, Delete project
      'lib/ui/event_menu.dart': 1, // Delete event
      'lib/ui/inbox_card.dart': 1, // Delete inbox item
      'lib/ui/new_space_dialog.dart': 6, // deletes, removals, no-server notes
      'lib/ui/property/property_dialog.dart': 1, // Delete items
      'lib/ui/space_actions.dart': 1, // Move to another workspace
      'lib/ui/task_menu.dart': 1, // Delete task
    },
    bad: 'actions: [const CancelButton(), ActionButton("Save")]',
  ),
  _Rule(
    'a dialog is showAppDialog: no hand-built FDialog or phone padding of its own',
    // The phone gutter, edge and full width live in showAppDialog (tokens
    // phoneDialogGutter / phoneDialogEdge); a dialog never sets its own.
    RegExp(r'\bFDialog\('),
    exempt: {'lib/ui/parts.dart'},
    bad: 'FDialog(builder: ...) instead of showAppDialog',
  ),
  _Rule(
    'a file with a CancelButton also marks its dialog destructive',
    // The shared frame drops Cancel unless the dialog says `destructive:
    // true`; a file that names a CancelButton without that flag anywhere
    // would carry a dead one.
    RegExp(r'^(?![\s\S]*destructive:\s*true)[\s\S]*?\bCancelButton\('),
    only: RegExp(r'lib/ui/'),
    exempt: {'lib/ui/parts.dart', 'lib/ui/about_card.dart'},
    bad: 'actions: [const CancelButton(), ActionButton("Save")]',
  ),
  _Rule(
    'the workspace menu is built once',
    // The rail avatar, both ⋯ buttons and the Account rows share
    // workspaceMenuGroups; no other file spells its items.
    RegExp(
      r"'Remove from this device…'|'Delete from server…'|'Hide from rail'",
    ),
    exempt: {'lib/ui/workspace_menu.dart'},
    allow: {
      // Account > Workspaces: the inline eye toggle's tooltip and the MANAGE
      // list for the open workspace, not the per-workspace menu.
      'lib/ui/sections.dart': 2,
    },
    bad: "NoteMenuItem('Hide from rail', icon, () {})",
  ),
  _Rule(
    'there is one About card',
    // The workspace and the project pages share AboutCard: no second class
    // named for it and no other card titled About.
    RegExp(r"class\s+_?\w*About\w*\s+extends|title:\s*'About'"),
    exempt: {'lib/ui/about_card.dart'},
    bad: "SectionCard(title: 'About', children: [])",
  ),
  _Rule(
    'progress bars, status pills, badges and icon buttons are defined once',
    // The shared ones: ProjectProgressBar (progress_bar.dart), SegmentedBar
    // (status_bar.dart), IconAction and EditAction (parts.dart), CountBadge,
    // DotBadge, TagChip, TopTabPill, WorkspaceAvatar in their own files.
    RegExp(
      r'class\s+_?\w*(?:ProgressBar|SegmentedBar|StatusPill|IconAction|'
      r'IconButton|EditAction|Pill|Badge|Avatar|Swatch|IconPicker|'
      r'ColourPicker|EntityEdit)\w*\s+extends',
    ),
    exempt: {
      'lib/ui/progress_bar.dart',
      'lib/ui/status_bar.dart',
      'lib/ui/parts.dart',
      'lib/ui/count_badge.dart',
      'lib/ui/dot_badge.dart',
      'lib/ui/top_tab.dart',
      'lib/ui/chips.dart', // StatusPill
      'lib/ui/workspace_avatar.dart',
      'lib/ui/icon_picker.dart',
      'lib/ui/colour_picker.dart',
    },
    bad: 'class MyProgressBar extends StatelessWidget {}',
  ),
  _Rule(
    'the tight line gap is not a vertical gap',
    // inlineGapTight is for items side by side in a tight line; a gap above,
    // below or between stacked rows is the vertical role (rowGap).
    RegExp(
      r'(?:top|bottom):\s*\w+\.space\.inlineGapTight|'
      r'SizedBox\(\s*height:\s*\w+\.space\.inlineGapTight|'
      r'spacing:\s*\w+\.space\.inlineGapTight',
    ),
    bad: 'padding: EdgeInsets.only(bottom: t.space.inlineGapTight),',
  ),
  _Rule(
    'menus take property strings only from the shared menu helpers',
    RegExp(r'''\.setLabel\b|'Set \$|"Set \$'''),
    exempt: {
      'lib/ui/property/property_defs.dart',
      'lib/ui/property/property_menu.dart',
      'lib/ui/property/property_dialog.dart',
    },
    bad: 'NoteMenuItem(Props.due.setLabel, Props.due.icon, () {}),',
  ),
  _Rule(
    'spacing uses role tokens, not the raw scale',
    // Any read of a raw scale name, whatever holds the tokens: `t`, `tokens`,
    // `tokensOf(ctx)` (any argument), `const SpaceTokens()`, or another name
    // for the same tokens (`final sp = tokensOf(c); sp.space.sm`). The
    // receiver is left open on purpose so a renamed variable cannot escape.
    RegExp(
      r'\.space\.(?:xxs|xs|sm|md|lg|xl|xxl|xxxl|huge)\b|'
      r'\bSpaceTokens\(\)\.(?:xxs|xs|sm|md|lg|xl|xxl|xxxl|huge)\b',
    ),
    // The shared widgets own the scale; role tokens (pagePaddingH, cardGap,
    // sectionGap, cardPadding, rowGap, inlineGap, ...) are unrestricted.
    exempt: {
      _tokens,
      _theme,
      'lib/ui/card_box.dart',
      'lib/ui/section_card.dart',
      'lib/ui/section_label.dart',
    },
    // Screens not migrated to roles yet: each count is exact and may only
    // shrink; migrate a screen, then lower or remove its entry.
    allow: {
      'lib/ui/app.dart': 8,
      'lib/ui/app_actions.dart': 12,
      'lib/ui/board_layout.dart': 1,
      'lib/ui/board_view.dart': 4,
      // The bulk bar floats over the pane: its own top and bottom edge
      // insets and the gap between the count and the actions, not a page or
      // card role. Its side inset is the page's ([pagePaddingH]).
      'lib/ui/bulk_bar.dart': 3,
      'lib/ui/collapsible_section.dart': 1,
      'lib/ui/comments_section.dart': 3,
      'lib/ui/count_badge.dart': 1,
      'lib/ui/detail_header.dart': 1,
      'lib/ui/activity_section.dart': 1,
      'lib/ui/detail_view.dart': 3,
      'lib/ui/dot_badge.dart': 2,
      'lib/ui/drag_drop.dart': 2,
      'lib/ui/edit_note_dialog.dart': 2,
      'lib/ui/empty_state.dart': 2,
      'lib/ui/event_detail.dart': 5,
      'lib/ui/event_menu.dart': 2,
      'lib/ui/event_when.dart': 3,
      'lib/ui/first_run_view.dart': 4,
      'lib/ui/home_board.dart': 1,
      'lib/ui/inbox_card.dart': 1,
      'lib/ui/key_nav_ui.dart': 4,
      'lib/ui/list_view.dart': 1,
      'lib/ui/markdown_lite.dart': 4,
      'lib/ui/mobile_item.dart': 2,
      'lib/ui/mobile_nav.dart': 5,
      'lib/ui/move_folder_dialog.dart': 1,
      'lib/ui/note_editor.dart': 3,
      'lib/ui/notes_tree.dart': 2,
      'lib/ui/page_header.dart': 2,
      'lib/ui/parts.dart': 6, // dialog frame insets
      'lib/ui/projects_panel.dart': 9,
      'lib/ui/repeat_fields.dart': 8,
      'lib/ui/scope_bar.dart': 1, // tree indent arithmetic
      'lib/ui/sections.dart': 12,
      'lib/ui/segmented.dart': 2,
      'lib/ui/shell_frame.dart': 6,
      'lib/ui/side_panel.dart': 2,
      'lib/ui/sidebar.dart': 1,
      'lib/ui/tab_strip.dart': 8,
      'lib/ui/task_detail.dart': 2,
      'lib/ui/task_menu.dart': 3,
      'lib/ui/task_parts.dart': 7,
      'lib/ui/top_tab.dart': 2,
      'lib/ui/vim_field.dart': 2,
    },
    bad: 'padding: EdgeInsets.all(t.space.md),',
  ),
];

/// The property widgets, the board card's properties popover and the parent
/// crumb: their look comes from the named groups [PropertyTokens] and
/// [CalendarAddTokens] (`t.property`, `t.calendarAdd`), not from the shared
/// scales or from literals, so a designer tunes them in one place.
bool _isPropertyFile(String path) =>
    path.startsWith('lib/ui/property/') ||
    path == 'lib/ui/card_properties.dart';

/// Source of the [ParentCrumb] widget alone (it lives in parts.dart).
String _crumbSource() {
  final src = _literal(File('lib/ui/parts.dart'));
  final start = src.indexOf('class ParentCrumb');
  final end = src.indexOf('Widget parentCrumb(');
  return src.substring(start, end);
}

final _scaleRead = RegExp(
  r'\b(?:t|tokens|tokensOf\(context\))\.(?:space|sizes|radii|icons|borders)\.|'
  r'Duration\(|mainAxisMaxRatio:\s*[0-9.]',
);

/// Private widgets that repeat a shared piece were removed; these are the
/// last ones left. Each must still exist (a removed copy must leave the list)
/// and the list may only shrink.
const _privateWidgets = {
  'lib/ui/home_board.dart:_Card',
  'lib/ui/project_overview.dart:_Tile',
  'lib/ui/command_palette.dart:_Row',
  'lib/ui/board_view.dart:_Card',
  'lib/ui/sections.dart:_Section',
  'lib/ui/tab_strip.dart:_TabDropTarget',
  'lib/ui/tab_strip.dart:_TabDropTargetState',
};

/// A private class named like a shared piece: Card, Row, Pill, Tile or Badge
/// (with any prefix), or the bare Empty, Chip, Tab*, Section* names.
final _privatePattern = RegExp(
  r'class _(?:\w*(?:Card|Row|Pill|Tile|Badge)|Empty|Chip|Tab\w*|Section\w*)\b',
);

/// Private widgets found in [src] of [path], as `path:_Name`.
Set<String> _privateIn(String path, String src) => {
  for (final m in _privatePattern.allMatches(src))
    '$path:${m.group(0)!.substring('class '.length)}',
};

/// Arguments of every `name(...)` call in [src] (balanced parentheses).
Iterable<String> _args(String src, RegExp opener) sync* {
  for (final m in opener.allMatches(src)) {
    var depth = 1;
    var i = m.end;
    while (i < src.length && depth > 0) {
      if (src[i] == '(') depth++;
      if (src[i] == ')') depth--;
      i++;
    }
    yield src.substring(m.end, i - 1);
  }
}

/// Padding, margin and box-size literals: numbers other than 0 inside
/// EdgeInsets(Directional) and SizedBox calls.
final _insetOpener = RegExp(r'EdgeInsets(?:Directional)?\.\w+\(');
final _boxOpener = RegExp(r'\bSizedBox(?:\.\w+)?\(');
final _number = RegExp(r'(?<![\w.])(?:[1-9]\d*(?:\.\d+)?|0?\.0*[1-9]\d*)');
final _boxSize = RegExp(r'(?:width|height|dimension):\s*' + _num);

List<String> _insetBreaches(String path, String src) => [
  for (final a in _args(src, _insetOpener))
    if (_number.hasMatch(a)) '$path: EdgeInsets($a)',
  for (final a in _args(src, _boxOpener))
    if (_boxSize.hasMatch(a)) '$path: SizedBox($a)',
];

/// Matches of [rule] per file in the whole tree (exempt files included).
Map<String, List<int>> _breaches(_Rule rule) {
  final found = <String, List<int>>{};
  for (final f in _uiFiles()) {
    if (rule.only != null && !rule.only!.hasMatch(f.path)) continue;
    final src = _literal(f);
    for (final m in rule.pattern.allMatches(src)) {
      (found[f.path] ??= []).add(_line(src, m.start));
    }
  }
  return found;
}

void main() {
  group('design rules', () {
    for (final rule in _rules) {
      test(rule.name, () {
        final found = _breaches(rule);
        final bad = <String>[];
        found.forEach((path, lines) {
          if (rule.exempt.contains(path)) return;
          final cap = rule.allow[path] ?? 0;
          if (lines.length > cap) {
            bad.add('$path:$lines (allowed $cap)');
          }
        });
        expect(bad, isEmpty, reason: '${rule.name}: $bad');
      });

      test('${rule.name}: allowlist entries are real and still needed', () {
        final found = _breaches(rule);
        final stale = <String>[];
        for (final path in [...rule.exempt, ...rule.allow.keys]) {
          if (!File(path).existsSync()) stale.add('$path: no such file');
        }
        rule.allow.forEach((path, cap) {
          final n = found[path]?.length ?? 0;
          if (n != cap) stale.add('$path: allows $cap, has $n: shrink it');
        });
        for (final path in rule.exempt) {
          if ({_tokens, _theme}.contains(path)) continue;
          if (!found.containsKey(path)) stale.add('$path: exempt, not needed');
        }
        expect(stale, isEmpty, reason: '${rule.name}: $stale');
      });

      test('${rule.name}: the rule catches a bad snippet', () {
        expect(rule.pattern.hasMatch(rule.bad), isTrue, reason: rule.bad);
      });
    }

    test('the token file is where the rules say it is', () {
      expect(File(_tokens).existsSync(), isTrue);
      expect(File(_theme).existsSync(), isTrue);
    });

    test('no new private copy of a shared piece', () {
      final found = <String>{};
      for (final f in _uiFiles()) {
        found.addAll(_privateIn(f.path, _literal(f)));
      }
      expect(found.difference(_privateWidgets), isEmpty);
      // Ratchet: an entry whose widget is gone must leave the list.
      expect(
        _privateWidgets.difference(found),
        isEmpty,
        reason: 'stale _privateWidgets entries: remove them',
      );
    });

    test('a full-width row fill is AppRow, not a hand-built Surface', () {
      final bad = [
        for (final f in _uiFiles())
          if (!f.path.endsWith('app_row.dart') &&
              _literal(f).contains(RegExp(r'Surface\(\s*[^)]*square: true')))
            f.path,
      ];
      expect(bad, isEmpty);
    });

    test('the private-widget rule catches each shared-piece name', () {
      for (final n in ['_TaskCard', '_NoteRow', '_Pill', '_XTile', '_YBadge']) {
        expect(_privateIn('x', 'class $n extends StatelessWidget {}'), {
          'x:$n',
        }, reason: n);
      }
      expect(_privateIn('x', 'class _NavRowState extends State {}'), isEmpty);
    });

    test('the stripper blanks comments but keeps strings', () {
      const src =
          "var u = 'http://x'; // c\nvar a = 1; /* w: 9\n w: 8 */ var b = 2;"
          ' var s = "//keep";';
      final out = _strip(src);
      expect(out, contains("'http://x'"));
      expect(out, contains('"//keep"'));
      expect(out, isNot(contains('// c')));
      expect(out, isNot(contains('w: 9')));
      expect(out, contains('var b = 2;'));
      expect('\n'.allMatches(out).length, '\n'.allMatches(src).length);
    });

    test('no numeric padding or margin literals (0 is allowed)', () {
      final found = <String>[];
      for (final f in _uiFiles()) {
        if (f.path == _theme) continue;
        found.addAll(_insetBreaches(f.path, _literal(f)));
      }
      expect(found, isEmpty, reason: 'use tokensOf(context).space: $found');
    });

    test('property widgets take their look from the property tokens', () {
      final found = <String>[];
      for (final f in _uiFiles()) {
        if (!_isPropertyFile(f.path)) continue;
        for (final m in _scaleRead.allMatches(_literal(f))) {
          found.add('${f.path}: ${m.group(0)}');
        }
      }
      for (final m in _scaleRead.allMatches(
        // The page width cap is the page's, not the crumb's.
        _crumbSource().replaceAll('t.sizes.pageMax', ''),
      )) {
        found.add('ParentCrumb: ${m.group(0)}');
      }
      expect(found, isEmpty, reason: 'use t.property (PropertyTokens): $found');
    });

    test('the calendar day cell padding comes from the calendarAdd tokens', () {
      final src = _literal(File('lib/ui/calendar_view.dart'));
      expect(src, contains('t.calendarAdd.cellPadding'));
      expect(
        RegExp(r'Padding\(\s*padding: wide\s*\? EdgeInsets[^:]*t\.space')
            .hasMatch(src),
        isFalse,
      );
    });

    test('the property-token rule catches each bad form', () {
      for (final bad in [
        'SizedBox(width: t.space.md)',
        'height: t.sizes.touchTarget',
        'size: t.icons.sm',
        'radius: t.radii.small',
        'Duration(milliseconds: 800)',
        'mainAxisMaxRatio: 0.8',
      ]) {
        expect(_scaleRead.hasMatch(bad), isTrue, reason: bad);
      }
      expect(_scaleRead.hasMatch('size: t.property.labelIcon'), isFalse);
    });

    test('the raw-scale rule catches each way the scale is read', () {
      final rule = _rules.firstWhere(
        (r) => r.name == 'spacing uses role tokens, not the raw scale',
      );
      for (final bad in [
        'padding: EdgeInsets.all(t.space.md)',
        'spacing: tk.space.xxl',
        'spacing: tokensOf(ctx).space.lg',
        'spacing: tokensOf(menuContext).space.xs',
        'padding: EdgeInsets.all(const SpaceTokens().xl)',
        'final sp = tokensOf(c);\nsp.space.huge',
      ]) {
        expect(rule.pattern.hasMatch(bad), isTrue, reason: bad);
      }
      for (final ok in [
        'spacing: t.space.cardGap',
        'spacing: tokensOf(ctx).space.rowGap',
        'padding: EdgeInsets.all(const SpaceTokens().cardPadding)',
        r"key: ValueKey('hit:${h.space.id}')",
      ]) {
        expect(rule.pattern.hasMatch(ok), isFalse, reason: ok);
      }
    });

    test('the padding rule catches each bad form', () {
      for (final bad in [
        'EdgeInsets.all(8)',
        'EdgeInsets.all(0.5)',
        'EdgeInsets.only(left: .5)',
        'EdgeInsetsDirectional.only(start: 4)',
        'EdgeInsetsDirectional.fromSTEB(0, 4, 0, 0)',
        'SizedBox(width: 8)',
        'SizedBox(height: 0.5)',
        'SizedBox.square(dimension: 8)',
      ]) {
        expect(_insetBreaches('x', bad), isNotEmpty, reason: bad);
      }
      expect(
        _insetBreaches('x', 'EdgeInsets.all(0) SizedBox(width: t.space.md)'),
        isEmpty,
      );
    });
  });

  group('tokens drive the UI', () {
    test('the check lead follows the lead, the slot and the gap', () {
      final t = Tokens.light;
      // One definition: a row with a checkbox leads by the glyph column, the
      // slot and one gap, so nothing can drift from the rows without one.
      expect(
        t.listLeadCheck,
        t.sizes.listLead + t.sizes.listCheckSlot + t.space.inlineGap,
      );
      final wider = t.copyWith(
        sizes: const SizeTokens(listLead: 30, listCheckSlot: 24),
      );
      expect(wider.listLeadCheck, 30 + 24 + t.space.inlineGap);
      expect(wider.listLeadCheck, isNot(t.listLeadCheck));
    });

    testWidgets('changing tokens changes the themed widgets', (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      const red = Color(0xFFAA0000);
      const green = Color(0xFF00AA00);
      final custom = Tokens.light.copyWith(
        frame: red,
        accent: green,
        sizes: const SizeTokens(rail: 90, railItem: 50),
        type: const TypeTokens(title: 31),
        radii: const RadiusTokens(panel: 30),
      );
      await t.pumpWidget(DavdartApp(source: _Source(), tokens: custom));
      await t.pumpAndSettle();

      // Colour: the frame, and forui's primary fed from the accent token.
      expect(
        t
            .widgetList<ColoredBox>(
              find.ancestor(
                of: find.byKey(const Key('icon-rail')),
                matching: find.byType(ColoredBox),
              ),
            )
            .any((b) => b.color == red),
        isTrue,
      );
      expect(
        FTheme.of(t.element(find.byKey(const Key('icon-rail')))).colors.primary,
        green,
      );
      // Size, type and radius.
      expect(t.getSize(find.byKey(const Key('icon-rail'))).width, 90);
      expect(t.getSize(find.byKey(const Key('logo-slot'))).width, 50);
      final panel = t.widget<Container>(find.byKey(const Key('shell-panel')));
      expect(
        (panel.decoration as BoxDecoration).borderRadius,
        BorderRadius.circular(30),
      );
    });
  });
}
