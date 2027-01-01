import Dependencies
import Platform
import SQLiteData
import os

/// How Quotes syncs its `favorites` table with iCloud.
enum QuotesSync {
  /// A sync engine for the `favorites` table of `database`, and nothing else.
  /// `deliveries` stays on the device, so each device keeps its own quote of
  /// each day.
  ///
  /// The table is private, because Quotes shares nothing. In a test context,
  /// SQLiteData uses its own CloudKit in memory.
  static func makeEngine(
    for database: any DatabaseWriter,
    delegate: QuotesSyncDelegate,
    logger: Logger
  ) throws -> SyncEngine {
    try SyncEngine(
      for: database,
      privateTables: Favorite.self,
      containerIdentifier: QuotesApplet.cloudContainer,
      delegate: delegate,
      logger: logger
    )
  }
}

extension DependencyValues {
  /// Creates Quotes' sync engine and sets `\.quotesSync`, when the database
  /// is open and the build has CloudKit. Otherwise `\.quotesSync` has no
  /// engine. Run it after the migrations and the day's backup.
  ///
  /// When the engine's `init` throws, it logs why, and `\.quotesSync` keeps
  /// the failure. Quotes still opens.
  mutating func startQuotesSync() {
    guard quotesDatabaseStatus == .open, cloudAccount.isEnabledInThisBuild() else {
      quotesSync = .off
      return
    }
    let delegate = QuotesSyncDelegate(
      database: defaultDatabase,
      files: appletFiles,
      keyValueStore: keyValueStore,
      logger: appletLogger
    )
    do {
      let engine = try QuotesSync.makeEngine(for: defaultDatabase, delegate: delegate, logger: appletLogger)
      quotesSync = .live(engine: engine, delegate: delegate)
    } catch {
      appletLogger.error("Could not start sync: \(String(describing: error), privacy: .public)")
      quotesSync = .failedToStart
    }
  }
}
