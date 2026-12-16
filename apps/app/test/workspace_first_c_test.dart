import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

/// Stage C: the user space is an ordinary workspace; My work is a global view.
void main() {
  Future<(AppState, String)> app() async {
    final prefs = MemoryStorage();
    final c = catalogWithPlanning(
      prefs,
      planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
    );
    final other = c.add('Other');
    final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
    await s.load();
    return (s, other.id);
  }

  test('the user space has a rail avatar and workspace pages', () async {
    final (s, _) = await app();
    final own = s.catalog!.userSpaceId!;
    expect(s.isUserSpaceMounted, isTrue);
    expect(workspaceRailEntries(s).map((d) => d.workspaceId), contains(own));
    // Lands on My work, but Overview is an ordinary page there.
    expect(s.workspacePage, WorkspacePage.myWork);
    s.showWorkspacePage(WorkspacePage.overview);
    expect(s.workspacePage, WorkspacePage.overview);
    s.showWorkspacePage(WorkspacePage.notes);
    expect(s.workspacePage, WorkspacePage.notes);
  });

  test('My work shows over another workspace without switching', () async {
    final (s, other) = await app();
    expect(await s.switchSpace(other), isTrue);
    expect(s.workspacePage, WorkspacePage.overview);
    await s.goHome();
    expect(s.currentSpaceId, other);
    expect(s.workspacePage, WorkspacePage.myWork);
  });

  test('the user space is still never hidden', () async {
    final (s, other) = await app();
    final own = s.catalog!.userSpaceId!;
    await s.switchSpace(other);
    s.catalog!.setHidden(own, hidden: true);
    expect(s.catalog!.spaces.firstWhere((x) => x.id == own).hidden, isFalse);
  });
}
