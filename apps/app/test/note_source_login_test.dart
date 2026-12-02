import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an account login restores when the source carries no account', () {
    final flags = MemoryStorage();
    flags.write(
      SpaceNoteSource.loginKey,
      '{"path":"craftox/","user":"tm","account":true}',
    );
    // The catalog binds the account itself; a caller may instead hand in the
    // account alongside an explicit source, as the catalog does for a Space
    // it looks up by id.
    final s = SpaceNoteSource(
      Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
      source: const Source(collection: 'craftox/'),
      account: const Account('tm', 'pw'),
      flags: flags,
    );
    expect(s.connected, isTrue);
    expect(s.serverLabel, 'tm @ craftox/');
    // The login is kept, not thrown away as unreadable.
    expect(flags.read(SpaceNoteSource.loginKey), isNotEmpty);
  });
}
