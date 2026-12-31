import Dependencies
import Platform
import SQLiteData
import os

/// How Counter syncs its `counters` table with iCloud.
enum CounterSync {
  /// A sync engine for the `counters` table of `database`, and nothing else.
  ///
  /// The table is private, because Counter shares nothing. In a test
  /// context, SQLiteData uses its own CloudKit in memory.
  static func makeEngine(
    for database: any DatabaseWriter,
    delegate: CounterSyncDelegate,
    logger: Logger
  ) throws -> SyncEngine {
    try SyncEngine(
      for: database,
      privateTables: Counter.self,
      containerIdentifier: CounterApplet.cloudContainer,
      delegate: delegate,
      logger: logger
    )
  }
}

extension DependencyValues {
  /// Creates Counter's sync engine and sets `\.counterSync`, when the
  /// database is open and the build has CloudKit. Otherwise `\.counterSync`
  /// has no engine. Run it after the migrations and the day's backup.
  ///
  /// When the engine's `init` throws, it logs why, and `\.counterSync` keeps
  /// the failure. Counter still opens.
  mutating func startCounterSync() {
    guard counterDatabaseStatus == .open, cloudAccount.isEnabledInThisBuild() else {
      counterSync = .off
      return
    }
    let delegate = CounterSyncDelegate(
      database: defaultDatabase,
      files: appletFiles,
      keyValueStore: keyValueStore,
      logger: appletLogger
    )
    do {
      let engine = try CounterSync.makeEngine(for: defaultDatabase, delegate: delegate, logger: appletLogger)
      counterSync = .live(engine: engine, delegate: delegate)
    } catch {
      appletLogger.error("Could not start sync: \(String(describing: error), privacy: .public)")
      counterSync = .failedToStart
    }
  }
}
