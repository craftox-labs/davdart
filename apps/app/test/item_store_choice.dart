import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/sqlite_item_store.dart';

/// Which backend the persistent-store suites run against.
///
/// The default is still the memory store, so an ordinary `flutter test` runs
/// what it always ran. `flutter test --dart-define=item_store=sqlite` runs the
/// same import, migration and concurrency suites against an in-memory SQLite
/// database, so the rules those suites pin are held against the store native
/// builds use.
const String _backend = String.fromEnvironment(
  'item_store',
  defaultValue: 'memory',
);

/// A fresh empty store of the chosen backend, replacing `MemoryItemStore()` in
/// the persistent-store suites.
ItemStore newItemStore() =>
    _backend == 'sqlite' ? SqliteItemStore.inMemory() : MemoryItemStore();
