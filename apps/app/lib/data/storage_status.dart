/// Whether a store's edits are saved where a later session reads them, so the
/// app can show one standing notice instead of a toast per failed save.
enum StorageStatus {
  /// Records go to the persistent backend and are read again next session.
  ok,

  /// Nothing this session writes is saved where a later session reads it: the
  /// backend is a stand-in for this session only (IndexedDB blocked or never
  /// opened), or the platform has no lock across tabs, so a legacy blob cannot
  /// be imported and every write is refused.
  unavailable,

  /// Another tab holds the import of the legacy blob past this tab's wait, so
  /// this tab shows the blob and refuses writes until it is reloaded.
  readOnlyWaiting,
}

/// A store that can report its [StorageStatus]. Implemented by the persistent
/// note, task and event stores, whose backend may be a session-only fallback
/// or a read-only view of the legacy blob.
abstract interface class StorageStatusSource {
  /// The state once the store's load has settled; reading it before a load
  /// reports what is known already (normally [StorageStatus.ok], because the
  /// backend has not been tried yet).
  StorageStatus get storageStatus;
}
