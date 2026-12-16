import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/edit_note_dialog.dart' show editKindOf;
import 'package:davdart_app/ui/move_folder_dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool container = false,
  bool personal = false,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  categories: [
    folderTag,
    if (container) projectsTag,
    if (personal) personalTag,
  ],
);

Note _note(String uid, String summary, {String? parent}) =>
    Note(uid: uid, summary: summary, parentUid: parent);

Future<AppState> _app(WidgetTester t) => pumpTasksApp(
  t,
  notes: [
    _folder('c', 'Projects', container: true),
    _folder('p', 'Alpha', parent: 'c'),
    _note('pn', 'Project note', parent: 'p'),
    _note('loose', 'Loose note'),
  ],
  tasks: [
    mkTask('pt', summary: 'Project task', parent: 'p'),
    mkTask('lt', summary: 'Loose task'),
  ],
  events: [
    mkEvent('pe', summary: 'Project event', parent: 'p'),
    mkEvent('le', summary: 'Loose event'),
  ],
);

void main() {
  setUp(() {
    personalSections = true;
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    personalSections = false;
    workspaceListPages = false;
    projectCalendarTab = false;
  });

  testWidgets('personal new items go into General, no container made', (
    t,
  ) async {
    final s = await _app(t);
    await t.runAsync(() => s.addNote('Personal note', personal: true));
    await t.runAsync(() => s.addTask('Personal task', personal: true));
    await t.runAsync(
      () => s.addEvent(
        'Personal event',
        start: DateTime(2030, 1, 1),
        personal: true,
      ),
    );
    await t.pumpAndSettle();
    expect(s.notes.any(isPersonalContainer), isFalse);
    expect(
      s.notes.firstWhere((n) => n.summary == 'Personal note').parentUid,
      s.generalProject!.uid,
    );
    expect(
      s.tasks.firstWhere((k) => k.summary == 'Personal task').parentUid,
      s.generalProject!.uid,
    );
    expect(
      s.events.firstWhere((k) => k.summary == 'Personal event').parentUid,
      s.generalProject!.uid,
    );
  });

  testWidgets('a legacy Personal container is an ordinary folder', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        _folder('pc', 'Personal', personal: true),
        _note('inside', 'Inside personal', parent: 'pc'),
      ],
    );
    // The whole-Space tree keeps the container as a row with its child under.
    expect(s.spaceTreeRoots.map((n) => n.note.uid), contains('pc'));
    expect(
      s.tree.find('pc')!.children.map((n) => n.note.uid),
      contains('inside'),
    );
    // Its notes are assignable items like any other folder's.
    expect(editKindOf(s.tree.find('pc')!.note), 'folder');
  });

  testWidgets('move dialog lists the container as a folder and Top level', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        _folder('pc', 'Personal', personal: true),
        _folder('pf', 'A folder', parent: 'pc'),
        _note('loose', 'Loose note'),
      ],
    );
    showMoveFolderDialog(
      t.element(find.byKey(const Key('home-page'))),
      s,
      s.tree.find('loose')!.note,
    );
    await t.pumpAndSettle();
    expect(_k('move-folder-pc'), findsOneWidget);
    expect(_k('move-folder-pf'), findsOneWidget);
    expect(find.text('Top level'), findsOneWidget);
    expect(find.text('Personal'), findsOneWidget);
    // A note at the top level is already there.
    expect(t.widget<FItem>(_k('move-folder-personal')).enabled, isFalse);
  });

  testWidgets('moving a nested note to Top level clears its parent', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        _folder('pc', 'Personal', personal: true),
        _note('inside', 'Inside', parent: 'pc'),
      ],
    );
    showMoveFolderDialog(
      t.element(find.byKey(const Key('home-page'))),
      s,
      s.tree.find('inside')!.note,
    );
    await t.pumpAndSettle();
    expect(t.widget<FItem>(_k('move-folder-personal')).enabled, isTrue);
    await t.tap(_k('move-folder-personal'));
    await t.pumpAndSettle();
    expect(s.tree.find('inside')!.note.parentUid, isNull);
    expect(s.notes.where(isPersonalContainer).length, 1);
  });
}
