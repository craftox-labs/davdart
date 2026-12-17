import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:flutter_test/flutter_test.dart';

SpaceCatalog _catalog(MemoryStorage storage) => SpaceCatalog(storage);

void main() {
  test('the first workspace gets a hidden system Space, which persists', () {
    final storage = MemoryStorage();
    final c = _catalog(storage);
    expect(c.userSpaceId, isNull); // first-run: no Space at all
    final first = c.add('Mine');
    c.add('Work');
    expect(c.userSpaceId, isNot(first.id));
    expect(c.userSpaceInfo!.name, SpaceCatalog.systemSpaceName);
    expect(c.workspaces.map((s) => s.name), ['Mine', 'Work']);
    expect(storage.read('davdart.me.v1'), c.userSpaceId);
    expect(_catalog(storage).userSpaceId, c.userSpaceId);
  });

  test('a stored user space that vanished is created again', () {
    final storage = MemoryStorage()
      ..write('davdart.spaces.v1', '[{"id":"p","name":"P"}]')
      ..write('davdart.currentspace.v1', 'p')
      ..write('davdart.me.v1', 'gone');
    final c = _catalog(storage);
    expect(c.spaces.map((s) => s.id), contains('p'));
    expect(c.userSpaceId, isNot('gone'));
    expect(c.userSpaceInfo!.name, SpaceCatalog.systemSpaceName);
    expect(c.workspaces.map((s) => s.id), ['p']);
    expect(c.userSpaceId, isNot('p'));
    expect(c.spaces.any((s) => s.id == c.userSpaceId), isTrue);
    expect(storage.read('davdart.me.v1'), c.userSpaceId);
  });

  test('The user space is never hidden, removed or deleted here', () async {
    final storage = MemoryStorage()
      ..write(
        'davdart.spaces.v1',
        '[{"id":"planning","name":"Planning"},'
            '{"id":"sys","name":"Inbox","system":true}]',
      )
      ..write('davdart.me.v1', 'sys');
    final c = _catalog(storage);
    expect(c.userSpaceId, 'sys');
    c.setHidden('sys', hidden: true);
    expect(c.spaces.firstWhere((s) => s.id == 'sys').hidden, isFalse);
    expect(await c.remove('sys'), isFalse);
    expect(c.spaces.any((s) => s.id == 'sys'), isTrue);
    expect(await c.deleteOnServer('sys', confirmName: 'Inbox'), isNotNull);
  });

  test('with only the user space, no workspace is listed and Home stays', () async {
    final storage = MemoryStorage()
      ..write(
        'davdart.spaces.v1',
        '[{"id":"planning","name":"Inbox","system":true}]',
      );
    final c = _catalog(storage);
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    expect(s.noSpace, isFalse);
    expect(s.noWorkspace, isTrue);
    expect(s.spaces, isEmpty);
    expect(s.inWorkspace, isTrue);
    expect(s.workspacePage, WorkspacePage.myWork);
    await s.createSpace('Work');
    expect(s.noWorkspace, isFalse);
    expect(s.currentSpaceId, isNot(c.userSpaceId));
    // Removing the last workspace never lands on the user space as a workspace.
    await s.removeSpace(s.currentSpaceId!);
    expect(s.noWorkspace, isTrue);
    expect(s.currentSpaceName, isNull);
    s.dispose();
  });
}
