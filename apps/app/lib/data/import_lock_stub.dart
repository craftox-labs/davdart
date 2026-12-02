import 'import_lock.dart';

/// No browser here: one process, so an in-process lock is the whole guarantee.
ImportLock defaultImportLock() => MemoryImportLock();
