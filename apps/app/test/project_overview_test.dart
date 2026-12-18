import 'package:davdart/davdart.dart';
import 'package:forui/forui.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/event_rules.dart' show dayLabel;
import 'package:davdart_app/ui/count_badge.dart' show CountBadge;
import 'package:davdart_app/ui/details_card.dart';
import 'package:davdart_app/ui/workspace_avatar.dart' show AvatarTitle;
import 'package:davdart_app/ui/task_parts.dart' show dayFromToday;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool container = false,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  categories: [folderTag, if (container) projectsTag],
);

/// A project [p] in the container [c] with tasks, notes and events: some in
/// the project, some outside it.
final _seed = [
  _folder('c', 'Projects', container: true),
  _folder('p', 'Alpha', parent: 'c'),
  _folder('design', 'Design', parent: 'p'),
  Note(uid: 'n1', summary: 'Alpha note', parentUid: 'p'),
  Note(uid: 'out', summary: 'Loose note'),
];

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1280, 900),
}) async {
  final s = await pumpTasksApp(
    t,
    notes: _seed,
    size: size,
    tasks: [
      mkTask('open-soon', summary: 'Soon', days: 1, parent: 'p'),
      mkTask('open-late', summary: 'Later', days: 30, parent: 'p'),
      mkTask('overdue', summary: 'Late', days: -3, parent: 'p'),
      mkTask('done', summary: 'Finished', parent: 'p', status: 'COMPLETED'),
      mkTask('outside', summary: 'Other project task', days: 0),
    ],
    events: [mkEvent('ev', summary: 'Kickoff', days: 1, parent: 'p')],
  );
  await s.activateTab(null);
  s.openProjectTab('p');
  await t.pumpAndSettle();
  return s;
}

String _text(WidgetTester t, String key) {
  final f = _k(key);
  final w = t.widget(f);
  return w is CountBadge ? '${w.count}' : (w as Text).data!;
}

Future<void> _end(WidgetTester t) => t.pump(const Duration(seconds: 1));

/// A loaded state over a memory Space holding [tasks] (no widgets).
Future<AppState> _stateWith(WidgetTester t, List<Task> tasks) async {
  final space = Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore());
  final src = SpaceNoteSource(space);
  await t.runAsync(() async {
    for (final k in tasks) {
      await src.saveTask(k);
    }
  });
  final s = AppState(src);
  await t.runAsync(s.load);
  return s;
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  group('project overview', () {
    testWidgets('header: status from the tasks, health, cards; no tiles', (
      t,
    ) async {
      await _app(t);
      expect(_k('overview-page'), findsOneWidget);
      // Four project tasks, one done: In progress. No update yet.
      expect(
        find.descendant(
          of: _k('proj-detail-status'),
          matching: find.text('In progress'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('proj-detail-health'),
          matching: find.text('No update'),
        ),
        findsOneWidget,
      );
      expect(_k('proj-tile-rate'), findsNothing);
      expect(_k('proj-detail-bar'), findsOneWidget);
      // Board progress counts cards; the seed has none.
      expect(_text(t, 'proj-detail-cards'), '—');
      expect(_k('proj-by-status-empty'), findsOneWidget);
      expect(find.text('TASKS BY STATUS'), findsNothing);
      await _end(t);
    });

    testWidgets('a status update is deleted from History; health follows', (
      t,
    ) async {
      final s = await _app(t);
      await t.runAsync(() => s.postUpdate('p', 'at-risk', 'Older'));
      await t.runAsync(() => s.postUpdate('p', 'on-track', 'Newer'));
      await t.pumpAndSettle();
      final newer = latestUpdate('p', s.updateNotes)!;
      expect(healthOf(newer), 'on-track');
      await t.ensureVisible(_k('proj-update-history'));
      await t.tap(_k('proj-update-history'));
      await t.pumpAndSettle();
      await t.tap(_k('update-delete-${newer.uid}'));
      await t.pumpAndSettle();
      await t.tap(_k('delete-confirm'));
      await t.pumpAndSettle();
      expect(s.updateNotes.any((n) => n.uid == newer.uid), isFalse);
      expect(healthOf(latestUpdate('p', s.updateNotes)!), 'at-risk');
      // Undo puts the same update back, and health follows it again.
      await t.runAsync(() => s.undoBoard(s.pendingUndo!));
      await t.pumpAndSettle();
      expect(latestUpdate('p', s.updateNotes)!.uid, newer.uid);
      expect(healthOf(latestUpdate('p', s.updateNotes)!), 'on-track');
      await _end(t);
    });

    testWidgets('status update: post, latest shows, history, Undo', (t) async {
      final s = await _app(t);
      // Open work and no update: one empty-state line, not two.
      expect(_k('proj-update-missing'), findsOneWidget);
      expect(_k('proj-update-empty'), findsNothing);
      await t.ensureVisible(_k('proj-update-post'));
      await t.tap(_k('proj-update-post'));
      await t.pumpAndSettle();
      await t.tap(_k('update-health-at-risk'));
      await t.enterText(_k('update-text'), 'Scope grew');
      await t.tap(_k('update-post'));
      await t.pumpAndSettle();
      final u = latestUpdate('p', s.updateNotes)!;
      expect(healthOf(u), 'at-risk');
      expect(find.text('At risk'), findsWidgets);
      expect(find.text('Scope grew'), findsOneWidget);
      expect(_k('proj-update-missing'), findsNothing);
      // The update is not a plain note, anywhere a note is listed.
      expect(s.notes.any((n) => n.uid == u.uid), isFalse);
      expect(s.tree.find(u.uid), isNull);
      // One update is enough for History (it is the only delete path).
      expect(_k('proj-update-history'), findsOneWidget);
      await t.runAsync(() => s.postUpdate('p', 'on-track', 'Back on track'));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('proj-update-history'));
      await t.tap(_k('proj-update-history'));
      await t.pumpAndSettle();
      expect(_k('update-history-${u.uid}'), findsOneWidget);
      // The synthetic activity entries offer no Revert.
      final ups = s.activityUnder('p').where((e) => e.id.startsWith('update-'));
      expect(ups, isNotEmpty);
      expect(ups.every((e) => !e.revertable), isTrue);
      expect(find.textContaining('posted an update: At risk'), findsWidgets);
      expect(find.text('Scope grew'), findsWidgets);
      await _end(t);
    });

    testWidgets('the page carries real details and no placeholder', (t) async {
      await _app(t);
      // The header row names the project; the old chips are gone.
      expect(_k('page-title'), findsOneWidget);
      expect(_k('page-title-avatar'), findsOneWidget);
      for (final chip in [
        'proj-chip-star',
        'proj-chip-status',
        'proj-chip-members',
        'proj-chip-share',
        'proj-chip-settings',
      ]) {
        expect(_k(chip), findsNothing);
      }
      // About is a real field now; Milestones is gone.
      expect(_k('placeholder-project-about'), findsNothing);
      expect(_k('project-about'), findsOneWidget);
      expect(_k('project-about-edit'), findsOneWidget);
      // The same card as the workspace's: a label, no avatar or title line.
      expect(find.text('ABOUT'), findsOneWidget);
      expect(find.text('Add a description'), findsOneWidget);
      // The panel's header avatar is not the page's: the card has no title
      // line of its own.
      expect(
        find.descendant(
          of: _k('proj-page'),
          matching: find.byType(AvatarTitle),
        ),
        findsNothing,
      );
      expect(_k('placeholder-project-milestones'), findsNothing);
      expect(find.text('Milestones'), findsNothing);
      // Status is derived; Start and Due are empty note fields. Lead, Team
      // and Members are off the page until multi-user.
      expect(find.text('In progress'), findsWidgets);
      expect(_k('property-proj-detail-start'), findsOneWidget);
      expect(_k('property-proj-detail-due'), findsOneWidget);
      for (final row in ['lead', 'team', 'members']) {
        expect(_k('proj-detail-$row'), findsNothing, reason: row);
        expect(_k('edit-proj-detail-$row'), findsNothing, reason: row);
      }
      await _end(t);
    });

    testWidgets('the tab pill is centred in the page header, after the title', (
      t,
    ) async {
      await _app(t);
      final header = t.getRect(_k('page-header'));
      final pill = t.getRect(_k('proj-tabs'));
      expect(t.widget<Text>(_k('page-title')).data, 'Alpha');
      // The switcher sits at the centre of the row, inside it.
      expect(pill.top, greaterThanOrEqualTo(header.top));
      expect(pill.bottom, lessThanOrEqualTo(header.bottom));
      // Centred, except where the title needs the room: it never shrinks.
      final title = t.getRect(_k('page-title'));
      expect(pill.left, greaterThan(title.right));
      expect(pill.center.dx, closeTo(header.center.dx, title.width));
      // The actions stay on the right.
      final sync = t.getRect(find.byIcon(FLucideIcons.refreshCw));
      expect(sync.left, greaterThan(pill.right));
      // No separate switcher row under the header.
      expect(
        find.descendant(of: _k('proj-page'), matching: _k('proj-tabs')),
        findsNothing,
      );
      await _end(t);
    });

    testWidgets('the tab pill is exactly centred when the title is short', (
      t,
    ) async {
      await _app(t, size: const Size(1920, 900));
      final header = t.getRect(_k('page-header'));
      expect(
        t.getRect(_k('proj-tabs')).center.dx,
        closeTo(header.center.dx, 1),
      );
      await _end(t);
    });

    testWidgets('About saves as the project note', (t) async {
      final s = await _app(t);
      // About is the note's own text, edited in place.
      await t.ensureVisible(_k('project-about-edit'));
      await t.pumpAndSettle();
      await t.tap(_k('project-about-edit'));
      await t.pumpAndSettle();
      await t.enterText(_k('project-about-field'), 'A short project.');
      await t.tap(_k('project-about-save'));
      await t.pumpAndSettle();
      final uid = s.scopeUid!;
      expect(
        PlanItem.fromNote(s.tree.find(uid)!.note).text,
        'A short project.',
      );
      // The body text is untouched; the details write header fields only
      // (see the Start and Due test).
      expect(
        PlanItem.fromNote(s.tree.find(uid)!.note).text,
        'A short project.',
      );
      await _end(t);
    });

    testWidgets('Start and Due are date rows: set, clear, old text kept', (
      t,
    ) async {
      final s = await _app(t);
      final uid = s.scopeUid!;
      String? field(String f) =>
          PlanItem.fromNote(s.tree.find(uid)!.note).fields[f];
      final today = formatFieldDay(dayFromToday(0, DateTime.now()));
      await t.ensureVisible(_k('property-proj-detail-start'));
      await t.pumpAndSettle();
      await t.tap(_k('property-proj-detail-start'));
      await t.pumpAndSettle();
      t.takeException(); // the test font overflows the calendar header
      await t.tap(_k('property-date-proj-detail-start-today'));
      await t.pumpAndSettle();
      expect(field('start'), today);
      expect(
        _text(t, 'proj-detail-start'),
        dayLabel(dayFromToday(0, DateTime.now())),
      );
      // Clear removes the field.
      await t.tap(_k('property-proj-detail-start'));
      await t.pumpAndSettle();
      t.takeException();
      await t.ensureVisible(_k('property-date-proj-detail-start-clear'));
      await t.pumpAndSettle();
      await t.tap(_k('property-date-proj-detail-start-clear'));
      await t.pumpAndSettle();
      expect(field('start'), isNull);
      // A free-text value of an older note shows as written.
      await s.setNoteField(uid, 'due', 'next spring');
      await t.pumpAndSettle();
      expect(_text(t, 'proj-detail-due'), 'next spring');
      expect(fieldDay('next spring'), isNull);
      expect(fieldDay('2026-12-05'), DateTime.utc(2026, 12, 5));
      await _end(t);
    });

    testWidgets('comments are part of the activity feed; no Comments card', (
      t,
    ) async {
      final s = await _app(t);
      final uid = s.scopeUid!;
      await s.addComment(uid, 'note one');
      await t.pumpAndSettle();
      expect(_k('comments-card-$uid'), findsNothing);
      expect(_k('comments-$uid'), findsNothing);
      expect(find.textContaining('note one'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('overview-recent'),
          matching: find.textContaining('note one'),
        ),
        findsOneWidget,
      );
      // The Comment action opens the shared dialog.
      await t.ensureVisible(_k('overview-recent-comment'));
      await t.tap(_k('overview-recent-comment'));
      await t.pumpAndSettle();
      expect(_k('comment-dialog-field'), findsOneWidget);
      await _end(t);
    });

    testWidgets('History… in the project menu opens the activity list', (
      t,
    ) async {
      final s = await _app(t);
      final uid = s.scopeUid!;
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      await t.tap(_k('scope-more-$uid'));
      await t.pumpAndSettle();
      await t.tap(_k('scope-history'));
      await t.pumpAndSettle();
      expect(find.text('History'), findsWidgets);
      expect(_k('history-$uid'), findsOneWidget);
      await t.tap(_k('dialog-close'));
      await t.pumpAndSettle();
      expect(_k('history-$uid'), findsNothing);
      await _end(t);
    });

    testWidgets('switching project tabs drops the About draft; '
        'a save never lands on the other project', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          ..._seed,
          _folder('q', 'Beta', parent: 'c'),
        ],
      );
      await s.activateTab(null);
      s.openProjectTab('p');
      await t.pumpAndSettle();
      await t.ensureVisible(_k('project-about-edit'));
      await t.tap(_k('project-about-edit'));
      await t.pumpAndSettle();
      await t.enterText(_k('project-about-field'), 'draft for Alpha');
      // Beta's tab: its own About, not in edit mode, and no carried draft.
      s.openProjectTab('q');
      await t.pumpAndSettle();
      expect(_k('project-about-field'), findsNothing);
      expect(_k('project-about-placeholder'), findsOneWidget);
      expect(find.textContaining('draft for Alpha'), findsNothing);
      // Back on Alpha the draft is gone too: nothing was saved anywhere.
      expect(PlanItem.fromNote(s.tree.find('q')!.note).text, isEmpty);
      expect(PlanItem.fromNote(s.tree.find('p')!.note).text, isEmpty);
      await _end(t);
    });

    testWidgets('old free text in a date row is shown in the picker and only '
        'a pick or Clear replaces it', (t) async {
      final s = await _app(t);
      final uid = s.scopeUid!;
      await s.setNoteField(uid, 'due', 'Q1 2027');
      await t.pumpAndSettle();
      await t.ensureVisible(_k('property-proj-detail-due'));
      await t.tap(_k('property-proj-detail-due'));
      await t.pumpAndSettle();
      t.takeException(); // the test font overflows the calendar header
      expect(find.text('Currently: Q1 2027'), findsOneWidget);
      // Enter with no cursor picks nothing; the text stays.
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      t.takeException();
      expect(
        PlanItem.fromNote(s.tree.find(uid)!.note).fields['due'],
        'Q1 2027',
      );
      // Clear drops it.
      await t.ensureVisible(_k('property-date-proj-detail-due-clear'));
      await t.tap(_k('property-date-proj-detail-due-clear'));
      await t.pumpAndSettle();
      expect(PlanItem.fromNote(s.tree.find(uid)!.note).fields['due'], isNull);
      await _end(t);
    });

    testWidgets('a restored project scope opens its page again', (t) async {
      final prefs = MemoryStorage()
        ..write('davdart.tabs.v1.default', '["p:p"]')
        ..write('davdart.activetab.v1.default', 'p:p')
        ..write('davdart.scope.v1', '{"default":"p"}');
      final s = await pumpTasksApp(
        t,
        notes: _seed,
        prefs: prefs,
        tasks: [mkTask('open-soon', summary: 'Soon', days: 1, parent: 'p')],
      );
      await t.pumpAndSettle();
      expect(s.scopeUid, 'p');
      expect(s.mainProjectUid, 'p');
      expect(_k('overview-page'), findsOneWidget);
    });

    testWidgets('opening a folder outside the project returns to Home', (
      t,
    ) async {
      final prefs = MemoryStorage();
      final s = await pumpTasksApp(
        t,
        prefs: prefs,
        notes: [
          _folder('c', 'Projects', container: true),
          _folder('p', 'Alpha', parent: 'c'),
          _folder('loose', 'Loose'),
        ],
      );
      await s.activateTab(null);
      s.openProjectTab('p');
      await t.pumpAndSettle();
      expect(_k('overview-page'), findsOneWidget);
      // A folder outside the project leaves the project page for Home, so
      // the panel lists and the page always agree.
      s.openFolder('loose');
      await t.pumpAndSettle();
      expect(s.mainProjectUid, isNull);
      expect(s.scopeUid, 'loose');
      expect(s.activeTab, isNull);
    });

    testWidgets('each project remembers its own tab', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          _folder('c', 'Projects', container: true),
          _folder('p', 'Alpha', parent: 'c'),
          _folder('q', 'Beta', parent: 'c'),
        ],
        tasks: [
          mkTask('t1', summary: 'One', parent: 'p'),
          mkTask('t2', summary: 'Two', parent: 'q'),
        ],
      );
      await s.activateTab(null);
      s.openProjectTab('p');
      await t.pumpAndSettle();
      await t.tap(_k('proj-tab-tasks'));
      await t.pumpAndSettle();
      expect(s.projectTab('p'), ProjectTab.tasks);
      // Another project opens on its own tab (Overview), not Alpha's.
      s.openProjectTab('q');
      await t.pumpAndSettle();
      expect(s.mainProjectUid, 'q');
      expect(s.projectTab('q'), ProjectTab.overview);
      expect(_k('overview-page'), findsOneWidget);
      await t.tap(_k('proj-tab-notes'));
      await t.pumpAndSettle();
      expect(s.projectTab('q'), ProjectTab.notes);
      // Back to Alpha: its Tasks tab is still its own.
      s.openProjectTab('p');
      await t.pumpAndSettle();
      expect(s.projectTab('p'), ProjectTab.tasks);
      expect(_k('proj-tasks-tab'), findsOneWidget);
    });

    testWidgets('the switcher moves between Overview, Board, Tasks and Notes', (
      t,
    ) async {
      final s = await _app(t);
      expect(_k('overview-page'), findsOneWidget);
      await t.tap(_k('proj-tab-board'));
      await t.pumpAndSettle();
      expect(s.mainProjectUid, 'p');
      expect(_k('proj-board-tab'), findsOneWidget);
      expect(_k('overview-page'), findsNothing);
      // The Board holds cards only; this project has none yet.
      expect(_k('board-empty'), findsOneWidget);
      await t.tap(_k('proj-tab-notes'));
      await t.pumpAndSettle();
      expect(_k('proj-notes-tab'), findsOneWidget);
      expect(find.text('Alpha note'), findsWidgets);
      await t.tap(_k('proj-tab-tasks'));
      await t.pumpAndSettle();
      expect(_k('proj-tasks-tab'), findsOneWidget);
      expect(s.projectTab('p'), ProjectTab.tasks);
      await t.tap(_k('proj-tab-overview'));
      await t.pumpAndSettle();
      expect(_k('overview-page'), findsOneWidget);
      expect(s.projectTab('p'), ProjectTab.overview);
      await _end(t);
    });

    testWidgets('the notes tab keeps a way back out of a folder', (t) async {
      final s = await _app(t);
      await t.tap(_k('proj-tab-notes'));
      await t.pumpAndSettle();
      expect(_k('parent-crumb'), findsNothing);
      // Drill into a folder of the project, as a row press does.
      s.openFolder('design');
      await t.pumpAndSettle();
      expect(_k('parent-crumb'), findsOneWidget);
      expect(_text(t, 'parent-crumb-label'), 'Alpha');
      // The crumb goes up one level, back to the project itself.
      await t.tap(_k('parent-crumb-label'));
      await t.pumpAndSettle();
      expect(s.scopeUid, 'p');
      expect(_k('parent-crumb'), findsNothing);
      await _end(t);
    });

    testWidgets('Upcoming and Recent list the project items', (t) async {
      await _app(t);
      // Open tasks, soonest first: the overdue one leads.
      expect(find.text('Other project task'), findsNothing);
      // Recent holds the project's note, tasks and event.
      expect(_k('overview-recent-n1'), findsOneWidget);
      expect(_k('overview-recent-out'), findsNothing);
      // Upcoming shows the dated tasks and the event, without the project's
      // name on every row.
      expect(
        find.descendant(
          of: _k('overview-upcoming'),
          matching: find.text('Kickoff'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('overview-upcoming'),
          matching: find.text('Soon'),
        ),
        findsOneWidget,
      );
      await _end(t);
    });

    testWidgets('tapping an Upcoming task opens it', (t) async {
      final s = await _app(t);
      await t.tap(
        find.descendant(
          of: _k('overview-upcoming'),
          matching: find.text('Soon'),
        ),
      );
      await t.pumpAndSettle();
      expect(s.peekUid, 'open-soon');
      await _end(t);
    });

    testWidgets('an empty project says so in every block', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          _folder('c', 'Projects', container: true),
          _folder('p', 'Alpha', parent: 'c'),
        ],
      );
      await s.activateTab(null);
      s.openProjectTab('p');
      await t.pumpAndSettle();
      expect(find.text('No tasks yet'), findsOneWidget);
      expect(_k('proj-update-empty'), findsOneWidget);
      expect(_k('proj-by-status-empty'), findsOneWidget);
      expect(_k('overview-upcoming-empty'), findsOneWidget);
      expect(_k('overview-recent-empty'), findsOneWidget);
      await _end(t);
    });

    testWidgets('left column order: update, board progress, project, About', (
      t,
    ) async {
      await _app(t);
      final order = [
        'proj-update',
        'proj-by-status',
        'proj-detail',
        'project-about',
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          t.getTopLeft(_k(order[i])).dy,
          greaterThan(t.getTopLeft(_k(order[i - 1])).dy),
          reason: order[i],
        );
      }
      await _end(t);
    });

    testWidgets('Recent shows who changed what, opens the item, and keeps '
        'items without activity', (t) async {
      final s = await _app(t);
      s.actorName = 'tm';
      await t.runAsync(() => s.setTaskStatus('open-soon', 'doing'));
      await t.pumpAndSettle();
      final e = s.activityUnder('p').firstWhere((e) => e.uid == 'open-soon');
      // The entry's row: actor mark, named sentence, time; no Revert.
      final row = _k('overview-recent-act-${e.id}');
      expect(row, findsOneWidget);
      expect(_k('activity-mark-${e.id}'), findsOneWidget);
      expect(
        t
            .widget<Icon>(
              find.descendant(
                of: _k('activity-mark-${e.id}'),
                matching: find.byType(Icon),
              ),
            )
            .semanticLabel,
        'human',
      );
      expect(_text(t, 'activity-sentence-${e.id}'), e.namedSentence);
      expect(_text(t, 'activity-sentence-${e.id}'), contains('tm'));
      expect(_k('activity-time-${e.id}'), findsOneWidget);
      expect(_k('activity-revert-${e.id}'), findsNothing);
      // An item with no entry still shows, by its modified time.
      expect(_k('overview-recent-n1'), findsOneWidget);
      // That task has activity, so no second plain row for it.
      expect(_k('overview-recent-open-soon'), findsNothing);
      // Pressing the row opens the item.
      await t.ensureVisible(row);
      await t.tap(row);
      await t.pumpAndSettle();
      expect(s.peekUid, 'open-soon');
      await _end(t);
    });

    testWidgets('the History action opens the project history dialog', (
      t,
    ) async {
      await _app(t);
      await t.ensureVisible(_k('overview-recent-history'));
      await t.tap(_k('overview-recent-history'));
      await t.pumpAndSettle();
      expect(find.text('History'), findsWidgets);
      expect(_k('history-p'), findsOneWidget);
      await t.tap(_k('dialog-close'));
      await t.pumpAndSettle();
      expect(_k('history-p'), findsNothing);
      await _end(t);
    });

    testWidgets('a sub-folder of the project is part of it', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          _folder('c', 'Projects', container: true),
          _folder('p', 'Alpha', parent: 'c'),
          _folder('sub', 'Design', parent: 'p'),
          Note(uid: 'deep', summary: 'Deep note', parentUid: 'sub'),
        ],
        tasks: [
          mkTask('deep-task', summary: 'Deep task', days: 1, parent: 'sub'),
        ],
        events: [
          mkEvent('deep-event', summary: 'Deep event', days: 2, parent: 'sub'),
        ],
      );
      await s.activateTab(null);
      s.openProjectTab('p');
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: _k('overview-upcoming'),
          matching: find.text('Deep task'),
        ),
        findsOneWidget,
      );
      expect(_k('overview-recent-deep'), findsOneWidget);
      await _end(t);
    });

    testWidgets('done this week starts on Monday and leaves cancelled out', (
      t,
    ) async {
      final now = DateTime(2026, 11, 26, 12); // a Thursday
      Task completed(String uid, DateTime at, {String status = 'COMPLETED'}) =>
          Task(uid: uid, summary: uid, status: status, completed: at);
      final s = await _stateWith(t, [
        completed('monday', DateTime(2026, 11, 23, 0, 30)),
        completed('sunday', DateTime(2026, 11, 22, 23, 30)),
        completed('cancelled', DateTime(2026, 11, 25, 9), status: 'CANCELLED'),
        completed('today', DateTime(2026, 11, 26, 10)),
      ]);
      final uids = s.doneThisWeek(now).map((k) => k.uid).toList()..sort();
      expect(uids, ['monday', 'today']);
      await _end(t);
    });

    testWidgets('320dp wide: no overflow', (t) async {
      await _app(t, size: const Size(320, 568));
      expect(_k('overview-page'), findsOneWidget);
      expect(_k('proj-by-status'), findsOneWidget);
      // The switcher's icon segments fit the phone with no overflow.
      for (final tab in ['board', 'tasks', 'notes', 'overview']) {
        await t.tap(_k('proj-tab-$tab'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: tab);
      }
      // Scroll the page to its end: every block lays out at that width.
      await t.drag(_k('overview-page'), const Offset(0, -600));
      await t.pumpAndSettle();
      final ex = t.takeException();
      expect(
        ex,
        isNull,
        reason: ex is FlutterError ? ex.toStringDeep() : '$ex',
      );
      await _end(t);
    });

    testWidgets('wide sets the blocks in two columns, a phone stacks them', (
      t,
    ) async {
      await _app(t, size: const Size(1280, 900));
      // Wide: Upcoming and Activity stack in the right column, beside the
      // left one.
      final left = t.getTopLeft(_k('proj-by-status')).dx;
      expect(t.getTopLeft(_k('overview-upcoming')).dx, greaterThan(left));
      expect(
        t.getTopLeft(_k('overview-recent')).dx,
        t.getTopLeft(_k('overview-upcoming')).dx,
      );
      expect(
        t.getTopLeft(_k('overview-recent')).dy,
        greaterThan(t.getTopLeft(_k('overview-upcoming')).dy),
      );
      await _end(t);
      await _app(t, size: const Size(390, 800));
      // Narrow: one column, in order.
      final order = [
        'proj-update',
        'proj-by-status',
        'proj-detail',
        'overview-upcoming',
        'overview-recent',
        'project-about',
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          t.getTopLeft(_k(order[i])).dy,
          greaterThan(t.getTopLeft(_k(order[i - 1])).dy),
          reason: order[i],
        );
      }
      // About closes the phone page, collapsed to its header.
      expect(_k('project-about-text'), findsNothing);
      await _end(t);
    });

    testWidgets('phone: the last card clears the + button at the page end', (
      t,
    ) async {
      await _app(t, size: const Size(360, 800));
      final scroll = t.state<ScrollableState>(
        find.descendant(
          of: _k('overview-page'),
          matching: find.byType(Scrollable),
        ),
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await t.pumpAndSettle();
      expect(
        t.getRect(_k('project-about')).bottom,
        lessThanOrEqualTo(t.getRect(_k('bar-add')).top),
      );
      await _end(t);
    });
  });
}
