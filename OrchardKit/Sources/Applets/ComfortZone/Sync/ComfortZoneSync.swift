import Dependencies
import Platform
import SQLiteData
import os

/// How Comfort Zone syncs its `presets` and `favoriteZones` tables with iCloud.
enum ComfortZoneSync {
  /// A sync engine for the `presets` and `favoriteZones` tables of
  /// `database`, and nothing else.
  ///
  /// The tables are private, because Comfort Zone shares nothing. In a test
  /// context, SQLiteData uses its own CloudKit in memory.
  static func makeEngine(
    for database: any DatabaseWriter,
    delegate: ComfortZoneSyncDelegate,
    logger: Logger
  ) throws -> SyncEngine {
    try SyncEngine(
      for: database,
      privateTables: Preset.self,
      FavoriteZone.self,
      containerIdentifier: ComfortZoneApplet.cloudContainer,
      delegate: delegate,
      logger: logger
    )
  }
}

extension DependencyValues {
  /// Creates Comfort Zone's sync engine and sets `\.comfortZoneSync`, when the
  /// database is open and the build has CloudKit. Otherwise
  /// `\.comfortZoneSync` has no engine. Run it after the migrations and the
  /// day's backup.
  ///
  /// When the engine's `init` throws, it logs why, and `\.comfortZoneSync`
  /// keeps the failure. Comfort Zone still opens.
  mutating func startComfortZoneSync() {
    guard comfortZoneDatabaseStatus == .open, cloudAccount.isEnabledInThisBuild() else {
      comfortZoneSync = .off
      return
    }
    let delegate = ComfortZoneSyncDelegate(
      database: defaultDatabase,
      files: appletFiles,
      keyValueStore: keyValueStore,
      logger: appletLogger
    )
    do {
      let engine = try ComfortZoneSync.makeEngine(
        for: defaultDatabase,
        delegate: delegate,
        logger: appletLogger
      )
      comfortZoneSync = .live(engine: engine, delegate: delegate)
    } catch {
      appletLogger.error("Could not start sync: \(String(describing: error), privacy: .public)")
      comfortZoneSync = .failedToStart
    }
  }
}
