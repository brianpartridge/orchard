import CloudKit
import Dependencies
import Foundation
import OrchardTestSupport
import Platform
import SQLiteData
import Testing
import os

@testable import ComfortZoneApplet

/// Comfort Zone's sync engine, in SQLiteData's test context, where SQLiteData
/// uses its own CloudKit in memory. Nothing here reaches the network or iCloud.
@MainActor
@Suite struct ComfortZoneSyncTests {
  /// Every row of both tables, deleted ones too, each in id order.
  struct Rows: Equatable {
    var presets: [Preset]
    var favoriteZones: [FavoriteZone]

    var count: Int { presets.count + favoriteZones.count }
  }

  let paths: AppletPaths
  let suite: KeyValueStore
  var file: URL { paths.sandbox.appending(component: ComfortZoneDatabase.path) }
  var whenAsked: URL { paths.sandbox.appending(components: "Backups", "account-change", "when-asked.sqlite") }

  init() throws {
    paths = try temporaryComfortZonePaths()
    suite = comfortZoneKeyValueStore()
  }

  /// Comfort Zone's database file in its sandbox, opened as Comfort Zone
  /// opens it, with the rows from `write`.
  func openDatabase(write: (Database) throws -> Void = { _ in }) throws -> any DatabaseWriter {
    let database = try openFile(at: file)
    try database.write(write)
    return database
  }

  nonisolated static func insertPreset(_ db: Database, id: Int, name: String, deleted: Bool = false) throws {
    try Preset.insert {
      Preset(
        id: UUID(id),
        name: name,
        climateMode: .cool,
        primaryTemperature: 22,
        fanSpeed: .auto,
        oscillates: true,
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 60),
        deletedAt: deleted ? Date(timeIntervalSince1970: 120) : nil
      )
    }
    .execute(db)
  }

  nonisolated static func insertFavorite(_ db: Database, id: Int, zone: String, deleted: Bool = false) throws
  {
    try FavoriteZone.insert {
      FavoriteZone(
        id: UUID(id),
        homeName: "Willow House",
        zoneName: zone,
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 60),
        deletedAt: deleted ? Date(timeIntervalSince1970: 120) : nil
      )
    }
    .execute(db)
  }

  /// Two presets, one of them deleted, and two favorites, one of them deleted.
  nonisolated static func insertFourRows(_ db: Database) throws {
    try insertPreset(db, id: 1, name: "Summer Night")
    try insertPreset(db, id: 2, name: "Reading", deleted: true)
    try insertFavorite(db, id: 11, zone: "Downstairs")
    try insertFavorite(db, id: 12, zone: "Upstairs", deleted: true)
  }

  /// Comfort Zone's delegate for `database`, made as Comfort Zone makes it, with no engine.
  func makeDelegate(for database: any DatabaseWriter, files: AppletFiles? = nil) -> ComfortZoneSyncDelegate {
    ComfortZoneSyncDelegate(
      database: database,
      files: files ?? .live(paths: paths),
      keyValueStore: suite,
      logger: Logger(.disabled)
    )
  }

  /// Comfort Zone's engine and delegate for `database`, made as Comfort Zone makes them.
  func makeSync(
    for database: any DatabaseWriter,
    files: AppletFiles? = nil
  ) throws -> (engine: SyncEngine, delegate: ComfortZoneSyncDelegate) {
    let delegate = makeDelegate(for: database, files: files)
    let engine = try ComfortZoneSync.makeEngine(for: database, delegate: delegate, logger: Logger(.disabled))
    return (engine, delegate)
  }

  /// Runs Comfort Zone's `prepareDependencies(_:)` in a scope like the
  /// shell's, in the test context, where SQLiteData makes a temporary database.
  func prepareComfortZone(
    files: AppletFiles? = nil,
    cloudAccount: CloudAccountClient? = nil
  ) -> (status: ComfortZoneDatabaseStatus, sync: ComfortZoneSyncClient) {
    withDependencies {
      $0.appletFiles = files ?? .live(paths: paths)
      $0.keyValueStore = suite
      $0.date.now = TestDevice.now
      $0.calendar = TestDevice.calendar
      $0.timeZone = TestDevice.timeZone
      if let cloudAccount {
        $0.cloudAccount = cloudAccount
      }
    } operation: {
      withDependencies {
        ComfortZoneApplet.prepareDependencies(&$0)
      } operation: {
        @Dependency(\.comfortZoneDatabaseStatus) var status
        @Dependency(\.comfortZoneSync) var sync
        return (status, sync)
      }
    }
  }

  func rows(of database: any DatabaseReader) throws -> Rows {
    try database.read { db in
      Rows(
        presets: try Preset.order(by: \.id).fetchAll(db),
        favoriteZones: try FavoriteZone.order(by: \.id).fetchAll(db)
      )
    }
  }

  /// The record type of each row that the engine tracks, in name order. The
  /// engine attaches its metadata to the connection that writes, so this
  /// reads there.
  func syncedRecordTypes(in database: any DatabaseWriter) throws -> [String] {
    try database.write { try SyncMetadata.select(\.recordType).fetchAll($0) }.sorted()
  }

  /// Tells `delegate` that the account changed, through the protocol, as
  /// SQLiteData calls it. If the method stopped matching the protocol,
  /// SQLiteData's own method would run, and it deletes every row.
  func changeAccount(
    _ change: CKSyncEngine.Event.AccountChange.ChangeType,
    engine: SyncEngine,
    delegate: ComfortZoneSyncDelegate
  ) async {
    let delegate: any SyncEngineDelegate = delegate
    await delegate.syncEngine(engine, accountChanged: change)
  }

  /// Tells `delegate` whether iCloud is full, through the protocol, as
  /// SQLiteData calls it. If the method stopped matching the protocol,
  /// SQLiteData's own method would run, and Comfort Zone would never report it.
  func reportQuota(
    exceeded quotaExceeded: Bool,
    scope: CKDatabase.Scope,
    engine: SyncEngine,
    delegate: ComfortZoneSyncDelegate
  ) {
    let delegate: any SyncEngineDelegate = delegate
    delegate.syncEngine(engine, quotaExceeded: quotaExceeded, scope: scope)
  }

  func savedQuestion() -> ComfortZoneAccountQuestion? {
    suite.value(forKey: ComfortZoneAccountQuestion.key, default: ComfortZoneAccountQuestion?.none)
  }

  @Test func onlyPresetsAndFavoritesSync() throws {
    let database = try openDatabase()
    let sync = try makeSync(for: database)

    try withExtendedLifetime(sync) {
      try database.write { db in
        try Self.insertPreset(db, id: 1, name: "Summer Night")
        try Self.insertFavorite(db, id: 11, zone: "Downstairs")
      }
    }

    #expect(try syncedRecordTypes(in: database) == ["favoriteZones", "presets"])
  }

  @Test func startingSyncKeepsEveryRow() async throws {
    try ShippedSchema.comfortZoneV1.write(to: file, configuration: ComfortZoneDatabase.configuration)
    let database = try openFile(at: file)
    let before = try rows(of: database)
    let (engine, _) = try makeSync(for: database)

    try await engine.start()

    #expect(engine.isRunning)
    #expect(before.presets.count == 4)
    #expect(before.favoriteZones.count == 3)
    #expect(try rows(of: database) == before)
    // The first start uploads every row of both new synced tables, also a
    // deleted one and a preset with a value that this build does not know.
    #expect(
      try syncedRecordTypes(in: database) == [
        "favoriteZones", "favoriteZones", "favoriteZones", "presets", "presets", "presets", "presets",
      ]
    )
  }

  @Test func anEngineIsMadeWhenTheBuildHasCloudKit() {
    let opened = prepareComfortZone(cloudAccount: .withCloudKit)

    #expect(opened.status == .open)
    #expect(opened.sync.engineStatus() == .created)
  }

  @Test func noEngineWithoutCloudKit() {
    let opened = prepareComfortZone()

    #expect(opened.status == .open)
    #expect(opened.sync.engineStatus() == .off)
  }

  @Test func noEngineWhenTheDatabaseDidNotOpen() {
    let live = AppletFiles.live(paths: paths)
    let files = AppletFiles(
      read: { try live.read($0) },
      write: { try live.write($0, to: $1) },
      move: { try live.move($0, over: $1) },
      list: { try live.list($0) },
      moveAside: { try live.moveAside($0, reason: $1) },
      url: { _ in throw POSIXError(.EIO) }
    )

    let opened = prepareComfortZone(files: files, cloudAccount: .withCloudKit)

    #expect(opened.status == .unavailable)
    #expect(opened.sync.engineStatus() == .off)
  }

  @Test func aFailedStartIsKept() throws {
    let writable = try openDatabase(write: Self.insertFourRows)
    let before = try rows(of: writable)
    try checkpointAndClose(writable)
    let database = try DatabaseQueue(
      path: file.path(percentEncoded: false),
      configuration: ComfortZoneDatabase.configuration
    )
    // The engine's `init` throws when another file is attached where it keeps its metadata.
    let other = paths.sandbox.appending(component: "other.sqlite").path(percentEncoded: false)
    try database.writeWithoutTransaction { db in
      try db.execute(sql: "ATTACH DATABASE ? AS \"sqlitedata_icloud\"", arguments: [other])
    }

    let sync = withDependencies {
      $0.defaultDatabase = database
      $0.comfortZoneDatabaseStatus = .open
      $0.cloudAccount = .withCloudKit
      $0.appletFiles = .live(paths: paths)
      $0.keyValueStore = suite
    } operation: {
      withDependencies {
        $0.startComfortZoneSync()
      } operation: {
        @Dependency(\.comfortZoneSync) var sync
        return sync
      }
    }

    #expect(sync.engineStatus() == .failedToStart)
    #expect(try rows(of: database) == before)
  }

  @Test func aSignOutKeepsEveryRow() async throws {
    let database = try openDatabase(write: Self.insertFourRows)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database)

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    #expect(before.count == 4)
    #expect(try rows(of: database) == before)
    #expect(savedQuestion() == ComfortZoneAccountQuestion(change: .signOut))
  }

  @Test func aSwitchOfAccountKeepsEveryRow() async throws {
    let database = try openDatabase(write: Self.insertFourRows)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database)

    await changeAccount(
      .switchAccounts(
        previousUser: CKRecord.ID(recordName: "previous"),
        currentUser: CKRecord.ID(recordName: "current")
      ),
      engine: engine,
      delegate: delegate
    )

    #expect(before.count == 4)
    #expect(try rows(of: database) == before)
    #expect(savedQuestion() == ComfortZoneAccountQuestion(change: .switchAccounts))
  }

  @Test func anAccountChangeBacksUpAndSavesTheQuestion() async throws {
    let database = try openDatabase(write: Self.insertFourRows)
    let (engine, delegate) = try makeSync(for: database)
    var questions = delegate.questions.stream().makeAsyncIterator()

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    let backup = try DatabaseQueue(path: whenAsked.path(percentEncoded: false))
    #expect(try rows(of: backup) == (try rows(of: database)))
    #expect(savedQuestion() == ComfortZoneAccountQuestion(change: .signOut))
    #expect(await questions.next() == ComfortZoneAccountQuestion(change: .signOut))
  }

  @Test func aSecondAccountChangeReplacesTheBackup() async throws {
    let database = try openDatabase(write: Self.insertFourRows)
    let (engine, delegate) = try makeSync(for: database)
    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )
    try await database.write { try Self.insertPreset($0, id: 3, name: "Movie Night") }

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    // Listed before the test opens the backup, which adds its own files.
    let folder = try FileManager.default.contentsOfDirectory(
      at: whenAsked.deletingLastPathComponent(),
      includingPropertiesForKeys: nil
    )
    #expect(folder.map(\.lastPathComponent) == ["when-asked.sqlite"])
    let backup = try DatabaseQueue(path: whenAsked.path(percentEncoded: false))
    #expect(try rows(of: backup).presets.map(\.name) == ["Summer Night", "Reading", "Movie Night"])
  }

  @Test func aFailedBackupStillDeletesNothing() async throws {
    let database = try openDatabase(write: Self.insertFourRows)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database, files: filesWhereMovesFail(paths: paths))

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    #expect(!FileManager.default.fileExists(atPath: whenAsked.path(percentEncoded: false)))
    #expect(try rows(of: database) == before)
    #expect(savedQuestion() == ComfortZoneAccountQuestion(change: .signOut))
  }

  @Test func aSignInAsksNothing() async throws {
    let database = try openDatabase(write: Self.insertFourRows)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database)

    await changeAccount(
      .signIn(currentUser: CKRecord.ID(recordName: "current")),
      engine: engine,
      delegate: delegate
    )

    #expect(try rows(of: database) == before)
    #expect(savedQuestion() == nil)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: paths.sandbox.path(percentEncoded: false)).filter {
        $0.hasPrefix("Backups")
      } == []
    )
  }

  @Test func aFullPrivateDatabaseIsSentUntilItEnds() async throws {
    let database = try openDatabase()
    let (engine, delegate) = try makeSync(for: database)

    reportQuota(exceeded: true, scope: .private, engine: engine, delegate: delegate)
    let whileFull = delegate.quotaExceeded.stream()
    reportQuota(exceeded: true, scope: .shared, engine: engine, delegate: delegate)
    reportQuota(exceeded: false, scope: .private, engine: engine, delegate: delegate)
    delegate.finish()

    #expect(await Array(whileFull) == [true, false])
  }

  @Test func scopeWillEndStopsTheEngine() async throws {
    let database = try openDatabase(write: Self.insertFourRows)
    let (engine, delegate) = try makeSync(for: database)
    try await engine.start()
    let client = ComfortZoneSyncClient.live(engine: engine, delegate: delegate)
    // So that the quota watcher has a value to replay when it starts.
    reportQuota(exceeded: false, scope: .private, engine: engine, delegate: delegate)
    // Each watcher is running, and has read how things stand now.
    var isSynchronizing = client.isSynchronizing().makeAsyncIterator()
    #expect(await isSynchronizing.next() == false)
    var isQuotaExceeded = client.isQuotaExceeded().makeAsyncIterator()
    #expect(await isQuotaExceeded.next() == false)
    var questions = client.accountQuestions().makeAsyncIterator()
    #expect(engine.isRunning)

    withDependencies {
      $0.comfortZoneSync = client
    } operation: {
      ComfortZoneApplet.scopeWillEnd()
    }

    #expect(!engine.isRunning)
    // Every watcher that was running has ended.
    #expect(await isSynchronizing.next() == nil)
    #expect(await isQuotaExceeded.next() == nil)
    #expect(await questions.next() == nil)
    await #expect(throws: CancellationError.self) { try await client.syncChanges() }
  }
}

extension Array {
  /// Every element of `sequence`, which must end.
  init<S: AsyncSequence>(_ sequence: S) async where S.Element == Element, S.Failure == Never {
    var elements: [Element] = []
    for await element in sequence {
      elements.append(element)
    }
    self = elements
  }
}
