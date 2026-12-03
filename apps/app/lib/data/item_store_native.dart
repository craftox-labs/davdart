import 'package:path_provider/path_provider.dart';

import 'item_store.dart';
import 'sqlite_item_store.dart';

/// Native builds keep records in SQLite, in a file of the app support
/// directory: the place the platform keeps across updates, back up as app data
/// and does not clear to reclaim space, unlike the cache directory.
///
/// The directory is only asked for on the store's first call, so building the
/// app touches no disk and a platform that has no path at all fails the load
/// rather than the startup.
ItemStore defaultItemStore() => SqliteItemStore.located(() async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return '${dir.path}/records.sqlite3';
});
