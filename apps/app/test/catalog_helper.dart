import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:http/http.dart' as http;

/// The id of the system Space [catalogWithPlanning] makes.
const systemId = 'sp-system';

/// With [legacy] the old shape: Planning alone, unmarked, and the user space
/// (see [SpaceCatalog.migrateUserSpace]). With [planningStorage] Planning is
/// the system storage.
/// A catalog as an install with one workspace has it: the Planning Space is
/// a workspace, beside the hidden system Space that is the user space (a new,
/// empty install has no Space at all).
SpaceCatalog catalogWithPlanning(
  KeyValueStorage storage, {
  NoteSource? planningSeed,
  Uri? davBase,
  http.Client? httpClient,
  bool legacy = false,
  bool planningStorage = false,
}) {
  final list = storage.read('davdart.spaces.v1');
  if (list == null || list.isEmpty) {
    if (planningStorage) {
      // Planning itself is the hidden system storage (nothing else in it).
      storage.write(
        'davdart.spaces.v1',
        '[{"id":"${SpaceCatalog.planningId}","name":"Planning","system":true}]',
      );
      storage.write('davdart.me.v1', SpaceCatalog.planningId);
    } else if (legacy) {
      // An install from before the system Space: Planning is the user space.
      storage.write(
        'davdart.spaces.v1',
        '[{"id":"${SpaceCatalog.planningId}","name":"Planning"}]',
      );
      if (storage.read('davdart.me.v1') == null) {
        storage.write('davdart.me.v1', SpaceCatalog.planningId);
      }
    } else {
      storage.write(
        'davdart.spaces.v1',
        '[{"id":"${SpaceCatalog.planningId}","name":"Planning"},'
            '{"id":"$systemId","name":"${SpaceCatalog.systemSpaceName}",'
            '"system":true}]',
      );
      storage.write('davdart.me.v1', systemId);
    }
  }
  return SpaceCatalog(
    storage,
    planningSeed: planningSeed,
    davBase: davBase,
    httpClient: httpClient,
  );
}
