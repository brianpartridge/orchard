import CloudKit
import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing
import os

@testable import Platform
@testable import QuotesApplet

/// Quotes' sync engine, in SQLiteData's test context, where SQLiteData uses
/// its own CloudKit in memory. Nothing here reaches the network or iCloud.
@MainActor
@Suite struct QuotesSyncTests {
  let paths: AppletPaths
  let suite: KeyValueStore
  var file: URL { paths.sandbox.appending(component: QuotesDatabase.path) }
  var whenAsked: URL { paths.sandbox.appending(components: "Backups", "account-change", "when-asked.sqlite") }
  var beforeRemoval: URL {
    paths.sandbox.appending(components: "Backups", "account-change", "before-removal.sqlite")
  }

  init() throws {
    paths = try temporaryQuotesPaths()
    suite = quotesKeyValueStore()
  }

  /// Quotes' database file in its sandbox, opened as Quotes opens it, with
  /// the rows from `write`.
  func openDatabase(write: (Database) throws -> Void = { _ in }) throws -> any DatabaseWriter {
    let database = try openFile(at: file)
    try database.write(write)
    return database
  }

  nonisolated static func insertFavorite(
    _ db: Database,
    id: Int,
    quoteID: String,
    date: String,
    deleted: Bool = false
  ) throws {
    try Favorite.insert {
      Favorite(
        id: UUID(id),
        quoteID: quoteID,
        date: date,
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 60),
        deletedAt: deleted ? Date(timeIntervalSince1970: 120) : nil
      )
    }
    .execute(db)
  }

  nonisolated static func insertDelivery(_ db: Database, id: Int, date: String, quoteID: String) throws {
    try Delivery.insert {
      Delivery(id: UUID(id), date: date, quoteID: quoteID, scheduledAt: Date(timeIntervalSince1970: 0))
    }
    .execute(db)
  }

  /// Two days, and three favorites, one of them deleted.
  nonisolated static func insertDaysAndFavorites(_ db: Database) throws {
    try insertDelivery(db, id: 1, date: "2026-12-10", quoteID: "dickens-two-cities-01")
    try insertDelivery(db, id: 2, date: "2026-12-11", quoteID: "eliot-middlemarch-02")
    try insertFavorite(db, id: 11, quoteID: "dickens-two-cities-01", date: "2026-12-10")
    try insertFavorite(db, id: 12, quoteID: "austen-persuasion-01", date: "2026-12-01", deleted: true)
    try insertFavorite(db, id: 13, quoteID: "eliot-middlemarch-02", date: "2026-12-11")
  }

  /// Quotes' delegate for `database`, made as Quotes makes it.
  func makeDelegate(for database: any DatabaseWriter, files: AppletFiles? = nil) -> QuotesSyncDelegate {
    QuotesSyncDelegate(
      database: database,
      files: files ?? .live(paths: paths),
      keyValueStore: suite,
      logger: Logger(.disabled)
    )
  }

  /// Quotes' engine and delegate for `database`, made as Quotes makes them.
  func makeSync(
    for database: any DatabaseWriter,
    files: AppletFiles? = nil
  ) throws -> (engine: SyncEngine, delegate: QuotesSyncDelegate) {
    let delegate = makeDelegate(for: database, files: files)
    let engine = try QuotesSync.makeEngine(for: database, delegate: delegate, logger: Logger(.disabled))
    return (engine, delegate)
  }

  /// Runs Quotes' `prepareDependencies(_:)` in a scope like the shell's, in
  /// the test context, where SQLiteData makes a temporary database.
  func prepareQuotes(
    files: AppletFiles? = nil,
    cloudAccount: CloudAccountClient? = nil
  ) -> (status: QuotesDatabaseStatus, sync: QuotesSyncClient) {
    withDependencies {
      $0.appletFiles = files ?? .live(paths: paths)
      $0.keyValueStore = suite
      $0.date.now = TestDevice.now
      $0.timeZone = TestDevice.timeZone
      if let cloudAccount {
        $0.cloudAccount = cloudAccount
      }
    } operation: {
      withDependencies {
        QuotesApplet.prepareDependencies(&$0)
      } operation: {
        @Dependency(\.quotesDatabaseStatus) var status
        @Dependency(\.quotesSync) var sync
        return (status, sync)
      }
    }
  }

  /// Every favorite, deleted ones too, in id order.
  func favorites(of database: any DatabaseReader) throws -> [Favorite] {
    try database.read { try Favorite.order(by: \.id).fetchAll($0) }
  }

  /// Every day, in date order.
  func deliveries(of database: any DatabaseReader) throws -> [Delivery] {
    try database.read { try Delivery.order(by: \.date).fetchAll($0) }
  }

  /// The record type of each row that the engine tracks. The engine attaches
  /// its metadata to the connection that writes, so this reads there.
  func syncedRecordTypes(in database: any DatabaseWriter) throws -> [String] {
    try database.write { try SyncMetadata.select(\.recordType).fetchAll($0) }
  }

  /// Tells `delegate` that the account changed, through the protocol, as
  /// SQLiteData calls it. If the method stopped matching the protocol,
  /// SQLiteData's own method would run, and it deletes every row.
  func changeAccount(
    _ change: CKSyncEngine.Event.AccountChange.ChangeType,
    engine: SyncEngine,
    delegate: QuotesSyncDelegate
  ) async {
    let delegate: any SyncEngineDelegate = delegate
    await delegate.syncEngine(engine, accountChanged: change)
  }

  /// Tells `delegate` whether iCloud is full, through the protocol, as
  /// SQLiteData calls it. If the method stopped matching the protocol,
  /// SQLiteData's own method would run, and Quotes would never report it.
  func reportQuota(
    exceeded quotaExceeded: Bool,
    scope: CKDatabase.Scope,
    engine: SyncEngine,
    delegate: QuotesSyncDelegate
  ) {
    let delegate: any SyncEngineDelegate = delegate
    delegate.syncEngine(engine, quotaExceeded: quotaExceeded, scope: scope)
  }

  func savedQuestion() -> QuotesAccountQuestion? {
    suite.value(forKey: QuotesAccountQuestion.key, default: QuotesAccountQuestion?.none)
  }

  @Test func onlyFavoritesSync() throws {
    let database = try openDatabase()
    let sync = try makeSync(for: database)

    try withExtendedLifetime(sync) {
      try database.write { db in
        try Self.insertDelivery(db, id: 1, date: "2026-12-11", quoteID: "eliot-middlemarch-02")
        try Self.insertFavorite(db, id: 11, quoteID: "eliot-middlemarch-02", date: "2026-12-11")
      }
    }

    #expect(try syncedRecordTypes(in: database) == ["favorites"])
  }

  @Test func aFavoriteFromAnotherDeviceLeavesTheDaysAlone() async throws {
    try ShippedSchema.quotesV2.write(to: file, configuration: QuotesDatabase.configuration)
    let database = try openFile(at: file)
    let days = try deliveries(of: database)
    let (engine, _) = try makeSync(for: database)
    try await engine.start()

    // The other device made a quote of a day of this device a favorite, on
    // another day. The engine writes its row with the other device's id.
    try await database.write { db in
      try Self.insertFavorite(db, id: 0xf9, quoteID: "thoreau-walden-03", date: "2026-12-20")
    }

    #expect(days.count == 4)
    #expect(try deliveries(of: database) == days)
    // Each day still shows its own quote.
    let quoteOfEachDay = try await database.read { db in
      try days.map { try Delivery.row(for: $0.date, in: db)?.quoteID }
    }
    #expect(quoteOfEachDay == days.map(\.quoteID))
    #expect(try await database.read { try Favorite.isFavorite(quoteID: "thoreau-walden-03", in: $0) })
  }

  @Test func startingSyncKeepsEveryRow() async throws {
    try ShippedSchema.quotesV2.write(to: file, configuration: QuotesDatabase.configuration)
    let database = try openFile(at: file)
    let favoritesBefore = try favorites(of: database)
    let daysBefore = try deliveries(of: database)
    let (engine, _) = try makeSync(for: database)

    try await engine.start()

    #expect(engine.isRunning)
    #expect(favoritesBefore.count == 5)
    #expect(daysBefore.count == 4)
    #expect(try favorites(of: database) == favoritesBefore)
    #expect(try deliveries(of: database) == daysBefore)
    // The first start uploads every row of the new synced table, and no day.
    #expect(try syncedRecordTypes(in: database) == Array(repeating: "favorites", count: 5))
  }

  @Test func anEngineIsMadeWhenTheBuildHasCloudKit() {
    let opened = prepareQuotes(cloudAccount: .withCloudKit)

    #expect(opened.status == .open)
    #expect(opened.sync.engineStatus() == .created)
  }

  @Test func noEngineWithoutCloudKit() {
    let opened = prepareQuotes()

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

    let opened = prepareQuotes(files: files, cloudAccount: .withCloudKit)

    #expect(opened.status == .unavailable)
    #expect(opened.sync.engineStatus() == .off)
  }

  @Test func aFailedStartIsKept() throws {
    let writable = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: writable)
    try checkpointAndClose(writable)
    let database = try DatabaseQueue(
      path: file.path(percentEncoded: false),
      configuration: QuotesDatabase.configuration
    )
    // The engine's `init` throws when another file is attached where it keeps its metadata.
    let other = paths.sandbox.appending(component: "other.sqlite").path(percentEncoded: false)
    try database.writeWithoutTransaction { db in
      try db.execute(sql: "ATTACH DATABASE ? AS \"sqlitedata_icloud\"", arguments: [other])
    }

    let sync = withDependencies {
      $0.defaultDatabase = database
      $0.quotesDatabaseStatus = .open
      $0.cloudAccount = .withCloudKit
      $0.appletFiles = .live(paths: paths)
      $0.keyValueStore = suite
    } operation: {
      withDependencies {
        $0.startQuotesSync()
      } operation: {
        @Dependency(\.quotesSync) var sync
        return sync
      }
    }

    #expect(sync.engineStatus() == .failedToStart)
    #expect(try favorites(of: database) == favoritesBefore)
  }

  @Test func theRefreshStartsTheEngineAfterTheBackup() async throws {
    let suite = suite
    try suite.set(DeliverySettings(isOn: true), forKey: DeliverySettings.key)
    let center = InMemoryNotificationCenter()
    let quote = Quote(
      id: "austen-persuasion-01",
      text: "We none of us expect to be in smooth water all our days.",
      author: "Jane Austen",
      work: "Persuasion",
      year: 1817,
      source: "https://www.gutenberg.org/ebooks/105.html.images"
    )
    // What Quotes did, in order: each move of a file, and each time it asked
    // whether the build has CloudKit, which it does only to make the engine.
    let steps = LockIsolated<[String]>([])
    let live = AppletFiles.live(paths: paths)
    let files = AppletFiles(
      read: { try live.read($0) },
      write: { try live.write($0, to: $1) },
      move: { source, destination in
        steps.withValue { $0.append("move \(destination)") }
        try live.move(source, over: destination)
      },
      list: { try live.list($0) },
      moveAside: { try live.moveAside($0, reason: $1) },
      url: { try live.url(for: $0) }
    )
    var cloudAccount = CloudAccountClient.withCloudKit
    cloudAccount.isEnabledInThisBuild = {
      steps.withValue { $0.append("cloudKit") }
      return true
    }

    // The shell prepares Quotes' scope, then runs the task in it, with no
    // session. SQLiteData's test context makes a temporary database.
    let engineStatus = try await withDependencies {
      $0.appletFiles = files
      $0.cloudAccount = cloudAccount
      $0.date.now = TestDevice.now
      $0.timeZone = TestDevice.timeZone
      $0.calendar = Calendar(identifier: .gregorian)
      $0.uuid = .incrementing
      $0.keyValueStore = suite
      $0.notifications = .live(for: QuotesApplet.manifest, center: center.center, turn: NotificationTurn())
      $0.quoteProvider.quotes = { [quote] }
      $0.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: 0))
    } operation: {
      try await withDependencies {
        QuotesApplet.prepareDependencies(&$0)
      } operation: {
        try await QuotesApplet.refresh(task: QuotesApplet.refreshTask)
        @Dependency(\.quotesSync) var sync
        return sync.engineStatus()
      }
    }

    #expect(engineStatus == .created)
    #expect(steps.value == ["move Backups/automatic/2026-12-27-empty.sqlite", "cloudKit"])
    // The task ran in the scope with the engine.
    #expect(center.pending.count == 14)
  }

  @Test func aSignOutKeepsEveryFavorite() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let daysBefore = try deliveries(of: database)
    let (engine, delegate) = try makeSync(for: database)

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    #expect(favoritesBefore.count == 3)
    #expect(try favorites(of: database) == favoritesBefore)
    #expect(try deliveries(of: database) == daysBefore)
    #expect(savedQuestion() == QuotesAccountQuestion(change: .signOut))
  }

  @Test func aSwitchOfAccountKeepsEveryFavorite() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let (engine, delegate) = try makeSync(for: database)

    await changeAccount(
      .switchAccounts(
        previousUser: CKRecord.ID(recordName: "previous"),
        currentUser: CKRecord.ID(recordName: "current")
      ),
      engine: engine,
      delegate: delegate
    )

    #expect(try favorites(of: database) == favoritesBefore)
    #expect(savedQuestion() == QuotesAccountQuestion(change: .switchAccounts))
  }

  @Test func anAccountChangeBacksUpAndSavesTheQuestion() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let (engine, delegate) = try makeSync(for: database)
    var questions = delegate.questions.stream().makeAsyncIterator()

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    let backup = try DatabaseQueue(path: whenAsked.path(percentEncoded: false))
    #expect(try favorites(of: backup) == (try favorites(of: database)))
    #expect(try deliveries(of: backup) == (try deliveries(of: database)))
    #expect(savedQuestion() == QuotesAccountQuestion(change: .signOut))
    #expect(await questions.next() == QuotesAccountQuestion(change: .signOut))
  }

  @Test func aSecondAccountChangeReplacesTheBackup() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let (engine, delegate) = try makeSync(for: database)
    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )
    try await database.write {
      try Self.insertFavorite($0, id: 14, quoteID: "thoreau-walden-03", date: "2026-12-12")
    }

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
    #expect(
      try favorites(of: backup).map(\.quoteID) == [
        "dickens-two-cities-01", "austen-persuasion-01", "eliot-middlemarch-02", "thoreau-walden-03",
      ]
    )
  }

  @Test func aFailedBackupStillDeletesNothing() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let daysBefore = try deliveries(of: database)
    let (engine, delegate) = try makeSync(for: database, files: filesWhereMovesFail(paths: paths))

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    #expect(!FileManager.default.fileExists(atPath: whenAsked.path(percentEncoded: false)))
    #expect(try favorites(of: database) == favoritesBefore)
    #expect(try deliveries(of: database) == daysBefore)
    #expect(savedQuestion() == QuotesAccountQuestion(change: .signOut))
  }

  @Test func aSignInAsksNothing() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let (engine, delegate) = try makeSync(for: database)

    await changeAccount(
      .signIn(currentUser: CKRecord.ID(recordName: "current")),
      engine: engine,
      delegate: delegate
    )

    #expect(try favorites(of: database) == favoritesBefore)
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

    var values: [Bool] = []
    for await value in whileFull {
      values.append(value)
    }
    #expect(values == [true, false])
  }

  @Test func removalWritesTheSecondBackupFirst() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let daysBefore = try deliveries(of: database)
    let (engine, delegate) = try makeSync(for: database)
    try await engine.start()
    let client = QuotesSyncClient.live(engine: engine, delegate: delegate)

    try await client.removeLocalData()

    let backup = try DatabaseQueue(path: beforeRemoval.path(percentEncoded: false))
    #expect(favoritesBefore.count == 3)
    #expect(try favorites(of: backup) == favoritesBefore)
    #expect(try deliveries(of: backup) == daysBefore)
    #expect(try favorites(of: database) == [])
    // The engine started again, for the account that the device has now.
    #expect(engine.isRunning)
  }

  @Test func removalKeepsTheDays() async throws {
    try ShippedSchema.quotesV2.write(to: file, configuration: QuotesDatabase.configuration)
    let database = try openFile(at: file)
    let daysBefore = try deliveries(of: database)
    let (engine, delegate) = try makeSync(for: database)
    try await engine.start()
    let client = QuotesSyncClient.live(engine: engine, delegate: delegate)

    try await client.removeLocalData()

    #expect(daysBefore.count == 4)
    #expect(try deliveries(of: database) == daysBefore)
    #expect(try favorites(of: database) == [])
    // Each day still shows its own quote, without its heart.
    let quoteOfEachDay = try await database.read { db in
      try daysBefore.map { try Delivery.row(for: $0.date, in: db)?.quoteID }
    }
    #expect(quoteOfEachDay == daysBefore.map(\.quoteID))
    let hearts = try await database.read { db in
      try daysBefore.map { try Favorite.isFavorite(quoteID: $0.quoteID, in: db) }
    }
    #expect(hearts == Array(repeating: false, count: 4))
  }

  @Test func aFailedSecondBackupRemovesNothing() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let (engine, delegate) = try makeSync(for: database, files: filesWhereMovesFail(paths: paths))
    try await engine.start()
    let client = QuotesSyncClient.live(engine: engine, delegate: delegate)

    let error = await #expect(throws: QuotesRemovalError.self) { try await client.removeLocalData() }

    guard case .nothingRemoved(let cause) = error else {
      Issue.record("Expected nothingRemoved, got \(String(describing: error))")
      return
    }
    #expect(cause is POSIXError)
    #expect(!FileManager.default.fileExists(atPath: beforeRemoval.path(percentEncoded: false)))
    #expect(try favorites(of: database) == favoritesBefore)
    #expect(engine.isRunning)
  }

  @Test func aFailedDeleteThatLeftEveryFavoriteSaysNothingWasRemoved() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let delegate = makeDelegate(for: database)
    let restarts = LockIsolated(0)

    let error = await #expect(throws: QuotesRemovalError.self) {
      try await delegate.removeLocalData(
        delete: { throw POSIXError(.EIO) },
        restartIfStopped: { restarts.withValue { $0 += 1 } }
      )
    }

    guard case .nothingRemoved(let cause) = error else {
      Issue.record("Expected nothingRemoved, got \(String(describing: error))")
      return
    }
    #expect(cause is POSIXError)
    #expect(try favorites(of: database) == favoritesBefore)
    #expect(restarts.value == 1)
    let backup = try DatabaseQueue(path: beforeRemoval.path(percentEncoded: false))
    #expect(try favorites(of: backup) == favoritesBefore)
  }

  @Test func aFailedDeleteAfterTheFavoritesWentIsDone() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let delegate = makeDelegate(for: database)
    let restarts = LockIsolated(0)

    try await delegate.removeLocalData(
      delete: {
        // The rows went, then a later step failed, such as the restart.
        try await database.write { try Favorite.delete().execute($0) }
        throw POSIXError(.EIO)
      },
      restartIfStopped: { restarts.withValue { $0 += 1 } }
    )

    #expect(try favorites(of: database) == [])
    #expect(restarts.value == 1)
  }

  @Test func aFailedDeleteThatCannotBeCountedSaysNothing() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let favoritesBefore = try favorites(of: database)
    let delegate = makeDelegate(for: database)
    let restarts = LockIsolated(0)

    await #expect(throws: POSIXError.self) {
      try await delegate.removeLocalData(
        delete: {
          // So that the count fails too. The test database is temporary.
          try await database.write { try $0.execute(sql: "DROP TABLE \"favorites\"") }
          throw POSIXError(.EIO)
        },
        restartIfStopped: { restarts.withValue { $0 += 1 } }
      )
    }

    #expect(restarts.value == 1)
    let backup = try DatabaseQueue(path: beforeRemoval.path(percentEncoded: false))
    #expect(try favorites(of: backup) == favoritesBefore)
  }

  @Test func theFavoritesAreCountedBeforeTheEngineStartsAgain() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let delegate = makeDelegate(for: database)

    try await delegate.removeLocalData(
      delete: {
        try await database.write { try Favorite.delete().execute($0) }
        throw POSIXError(.EIO)
      },
      restartIfStopped: {
        // The engine fetches a favorite of the account that the device has now.
        do {
          try await database.write {
            try Self.insertFavorite($0, id: 19, quoteID: "thoreau-walden-03", date: "2026-12-20")
          }
        } catch {
          Issue.record(error)
        }
      }
    )

    #expect(try favorites(of: database).map(\.quoteID) == ["thoreau-walden-03"])
  }

  @Test func aClosedQuestionIsNotOpenAnyMore() async throws {
    let database = try openDatabase()
    let (engine, delegate) = try makeSync(for: database)
    let client = QuotesSyncClient.live(engine: engine, delegate: delegate)
    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )
    #expect(client.openQuestion() == QuotesAccountQuestion(change: .signOut))

    try client.closeQuestion()

    #expect(client.openQuestion() == nil)
    #expect(savedQuestion() == nil)
  }

  @Test func aQuestionAfterAClosedOneOpensAgain() async throws {
    let database = try openDatabase()
    let (engine, delegate) = try makeSync(for: database)
    let client = QuotesSyncClient.live(engine: engine, delegate: delegate)
    try client.closeQuestion()

    await changeAccount(
      .switchAccounts(
        previousUser: CKRecord.ID(recordName: "previous"),
        currentUser: CKRecord.ID(recordName: "current")
      ),
      engine: engine,
      delegate: delegate
    )

    #expect(client.openQuestion() == QuotesAccountQuestion(change: .switchAccounts))
  }

  @Test func scopeWillEndStopsTheEngine() async throws {
    let database = try openDatabase(write: Self.insertDaysAndFavorites)
    let (engine, delegate) = try makeSync(for: database)
    try await engine.start()
    let client = QuotesSyncClient.live(engine: engine, delegate: delegate)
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
      $0.quotesSync = client
    } operation: {
      QuotesApplet.scopeWillEnd()
    }

    #expect(!engine.isRunning)
    // Every watcher that was running has ended.
    #expect(await isSynchronizing.next() == nil)
    #expect(await isQuotaExceeded.next() == nil)
    #expect(await questions.next() == nil)
    await #expect(throws: CancellationError.self) { try await client.syncChanges() }
  }
}
