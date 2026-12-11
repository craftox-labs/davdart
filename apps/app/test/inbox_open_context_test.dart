import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/note_draft.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Future<AppState> _state() async {
  final space = Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore());
  final s = AppState(
    SpaceNoteSource(
      space,
      seed: SeedNotes([
        Note(
          uid: 'c',
          summary: 'Projects',
          categories: [folderTag, projectsTag],
        ),
        Note(
          uid: 'p',
          summary: 'Alpha',
          parentUid: 'c',
          categories: [folderTag],
        ),
        Note(uid: 'pn', summary: 'Plan', parentUid: 'p'),
        Note(uid: 'a', summary: 'Loose'),
        buildInboxNote(
          uid: 'i1',
          title: 'Look at the plan',
          body: '',
          recipient: 'tm',
          from: 'claude',
          reason: InboxReason.mention,
          targetUid: 'pn',
          now: DateTime.now().toUtc(),
        ),
      ]),
    ),
    prefs: MemoryStorage(),
  );
  await s.load();
  return s;
}

void main() {
  test('Open in place leaves everything when the edit is kept', () async {
    final s = await _state();
    await s.openNote('a', mode: OpenMode.peek);
    s.startEdit('a');
    s.draftFor('a')!.titleController.text = 'Changed';
    s.leaveGuard = () async => DraftChoice.keep;
    final item = s.inboxOpen.single;
    expect(await s.openInboxTargetInContext(item), isFalse);
    expect(s.peekUid, 'a');
    expect(s.mainProjectUid, isNull);
    expect(s.workspacePage, isNull);
    // Discarding goes on to the project's Notes view with the peek.
    s.leaveGuard = () async => DraftChoice.discard;
    expect(await s.openInboxTargetInContext(item), isTrue);
    expect(s.mainProjectUid, 'p');
    expect(s.mainProjectTab, ProjectTab.notes);
    expect(s.peekUid, 'pn');
  });

  test('a target with its own main tab just shows that tab', () async {
    final s = await _state();
    s.openNoteTab('pn');
    s.openNoteTab('a');
    expect(s.mainItemUid, 'a');
    expect(await s.openInboxTargetInContext(s.inboxOpen.single), isTrue);
    expect(s.mainItemUid, 'pn');
    expect(s.mainProjectUid, isNull);
    expect(s.workspacePage, isNull);
  });
}
