import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A source whose read fails, so the notes load never reaches applyNotes.
class _ThrowingSource implements NoteSource {
  @override
  Future<List<Note>> load() async => throw StateError('the store is broken');
}

Finder _k(String k) => find.byKey(Key(k));

void main() {
  testWidgets('a failed notes load shows the error in Projects and Portfolio', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = AppState(_ThrowingSource());
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    expect(s.error, isNotNull);
    expect(s.notesLoaded, isFalse);
    expect(
      find.descendant(of: _k('projects-view'), matching: find.text(s.error!)),
      findsOneWidget,
    );

    s.showWorkspacePage(WorkspacePage.overview);
    await t.pumpAndSettle();
    expect(
      find.descendant(of: _k('ws-portfolio'), matching: find.text(s.error!)),
      findsOneWidget,
    );
  });
}
