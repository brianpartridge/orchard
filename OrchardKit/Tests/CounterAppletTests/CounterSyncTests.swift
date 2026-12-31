import CloudKit
import Dependencies
import Foundation
import OrchardTestSupport
import Platform
import SQLiteData
import Testing
import os

@testable import CounterApplet

/// Counter's sync engine, in SQLiteData's test context, where SQLiteData uses
/// its own CloudKit in memory. Nothing here reaches the network or iCloud.
@MainActor
@Suite struct CounterSyncTests {
  let paths: AppletPaths
  let suite: KeyValueStore
  var file: URL { paths.sandbox.appending(component: CounterDatabase.path) }
  var whenAsked: URL { paths.sandbox.appending(components: "Backups", "account-change", "when-asked.sqlite") }
  var beforeRemoval: URL {
    paths.sandbox.appending(components: "Backups", "account-change", "before-removal.sqlite")
  }

  init() throws {
    paths = try temporaryCounterPaths()
    suite = counterKeyValueStore()
  }

  /// Counter's database file in its sandbox, opened as Counter opens it, with
  /// the rows from `write`.
  func openDatabase(write: (Database) throws -> Void = { _ in }) throws -> any DatabaseWriter {
    let database = try openFile(at: file)
    try database.write(write)
    return database
  }

  nonisolated static func insertCounter(_ db: Database, id: Int, title: String, deleted: Bool = false) throws
  {
    try Counter.insert {
      Counter(
        id: UUID(id),
        title: title,
        count: id * 10,
        position: Double(id),
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 60),
        deletedAt: deleted ? Date(timeIntervalSince1970: 120) : nil
      )
    }
    .execute(db)
  }

  nonisolated static func insertThreeCounters(_ db: Database) throws {
    try insertCounter(db, id: 1, title: "Coffee")
    try insertCounter(db, id: 2, title: "Tea", deleted: true)
    try insertCounter(db, id: 3, title: "Water")
  }

  /// Counter's delegate for `database`, made as Counter makes it, with no engine.
  func makeDelegate(for database: any DatabaseWriter, files: AppletFiles? = nil) -> CounterSyncDelegate {
    CounterSyncDelegate(
      database: database,
      files: files ?? .live(paths: paths),
      keyValueStore: suite,
      logger: Logger(.disabled)
    )
  }

  /// Counter's engine and delegate for `database`, made as Counter makes them.
  func makeSync(
    for database: any DatabaseWriter,
    files: AppletFiles? = nil
  ) throws -> (engine: SyncEngine, delegate: CounterSyncDelegate) {
    let delegate = makeDelegate(for: database, files: files)
    let engine = try CounterSync.makeEngine(for: database, delegate: delegate, logger: Logger(.disabled))
    return (engine, delegate)
  }

  /// Runs Counter's `prepareDependencies(_:)` in a scope like the shell's, in
  /// the test context, where SQLiteData makes a temporary database.
  func prepareCounter(
    files: AppletFiles? = nil,
    cloudAccount: CloudAccountClient? = nil
  ) -> (status: CounterDatabaseStatus, sync: CounterSyncClient) {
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
        CounterApplet.prepareDependencies(&$0)
      } operation: {
        @Dependency(\.counterDatabaseStatus) var status
        @Dependency(\.counterSync) var sync
        return (status, sync)
      }
    }
  }

  /// Every row, deleted ones too, in position order.
  func rows(of database: any DatabaseReader) throws -> [Counter] {
    try database.read { try Counter.order(by: \.position).fetchAll($0) }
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
    delegate: CounterSyncDelegate
  ) async {
    let delegate: any SyncEngineDelegate = delegate
    await delegate.syncEngine(engine, accountChanged: change)
  }

  /// Tells `delegate` whether iCloud is full, through the protocol, as
  /// SQLiteData calls it. If the method stopped matching the protocol,
  /// SQLiteData's own method would run, and Counter would never report it.
  func reportQuota(
    exceeded quotaExceeded: Bool,
    scope: CKDatabase.Scope,
    engine: SyncEngine,
    delegate: CounterSyncDelegate
  ) {
    let delegate: any SyncEngineDelegate = delegate
    delegate.syncEngine(engine, quotaExceeded: quotaExceeded, scope: scope)
  }

  func savedQuestion() -> CounterAccountQuestion? {
    suite.value(forKey: CounterAccountQuestion.key, default: CounterAccountQuestion?.none)
  }

  @Test func onlyCountersSync() throws {
    let database = try openDatabase()
    let sync = try makeSync(for: database)

    try withExtendedLifetime(sync) {
      try database.write { try Self.insertCounter($0, id: 1, title: "Coffee") }
    }

    #expect(try syncedRecordTypes(in: database) == ["counters"])
  }

  @Test func startingSyncKeepsEveryCounter() async throws {
    try ShippedSchema.counterV1.write(to: file, configuration: CounterDatabase.configuration)
    let database = try openFile(at: file)
    let before = try rows(of: database)
    let (engine, _) = try makeSync(for: database)

    try await engine.start()

    #expect(engine.isRunning)
    #expect(before.count == 4)
    #expect(try rows(of: database) == before)
    // The first start uploads every row of the new synced table.
    #expect(try syncedRecordTypes(in: database) == ["counters", "counters", "counters", "counters"])
  }

  @Test func anEngineIsMadeWhenTheBuildHasCloudKit() {
    let opened = prepareCounter(cloudAccount: .withCloudKit)

    #expect(opened.status == .open)
    #expect(opened.sync.engineStatus() == .created)
  }

  @Test func noEngineWithoutCloudKit() {
    let opened = prepareCounter()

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

    let opened = prepareCounter(files: files, cloudAccount: .withCloudKit)

    #expect(opened.status == .unavailable)
    #expect(opened.sync.engineStatus() == .off)
  }

  @Test func aFailedStartIsKept() throws {
    let writable = try openDatabase(write: Self.insertThreeCounters)
    let before = try rows(of: writable)
    try checkpointAndClose(writable)
    let database = try DatabaseQueue(
      path: file.path(percentEncoded: false),
      configuration: CounterDatabase.configuration
    )
    // The engine's `init` throws when another file is attached where it keeps its metadata.
    let other = paths.sandbox.appending(component: "other.sqlite").path(percentEncoded: false)
    try database.writeWithoutTransaction { db in
      try db.execute(sql: "ATTACH DATABASE ? AS \"sqlitedata_icloud\"", arguments: [other])
    }

    let sync = withDependencies {
      $0.defaultDatabase = database
      $0.counterDatabaseStatus = .open
      $0.cloudAccount = .withCloudKit
      $0.appletFiles = .live(paths: paths)
      $0.keyValueStore = suite
    } operation: {
      withDependencies {
        $0.startCounterSync()
      } operation: {
        @Dependency(\.counterSync) var sync
        return sync
      }
    }

    #expect(sync.engineStatus() == .failedToStart)
    #expect(try rows(of: database) == before)
  }

  @Test func aSignOutKeepsEveryRow() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database)

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    #expect(before.count == 3)
    #expect(try rows(of: database) == before)
    #expect(savedQuestion() == CounterAccountQuestion(change: .signOut))
  }

  @Test func aSwitchOfAccountKeepsEveryRow() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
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

    #expect(try rows(of: database) == before)
    #expect(savedQuestion() == CounterAccountQuestion(change: .switchAccounts))
  }

  @Test func anAccountChangeBacksUpAndSavesTheQuestion() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let (engine, delegate) = try makeSync(for: database)
    var questions = delegate.questions.stream().makeAsyncIterator()

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    let backup = try DatabaseQueue(path: whenAsked.path(percentEncoded: false))
    #expect(try rows(of: backup) == (try rows(of: database)))
    #expect(savedQuestion() == CounterAccountQuestion(change: .signOut))
    #expect(await questions.next() == CounterAccountQuestion(change: .signOut))
  }

  @Test func aSecondAccountChangeReplacesTheBackup() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let (engine, delegate) = try makeSync(for: database)
    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )
    try await database.write { try Self.insertCounter($0, id: 4, title: "Juice") }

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
    #expect(try rows(of: backup).map(\.title) == ["Coffee", "Tea", "Water", "Juice"])
  }

  @Test func aFailedBackupStillDeletesNothing() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database, files: filesWhereMovesFail(paths: paths))

    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )

    #expect(!FileManager.default.fileExists(atPath: whenAsked.path(percentEncoded: false)))
    #expect(try rows(of: database) == before)
    #expect(savedQuestion() == CounterAccountQuestion(change: .signOut))
  }

  @Test func aSignInAsksNothing() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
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

  @Test func removalWritesTheSecondBackupFirst() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database)
    try await engine.start()
    let client = CounterSyncClient.live(engine: engine, delegate: delegate)

    try await client.removeLocalData()

    let backup = try DatabaseQueue(path: beforeRemoval.path(percentEncoded: false))
    #expect(before.count == 3)
    #expect(try rows(of: backup) == before)
    #expect(try rows(of: database) == [])
    // The engine started again, for the account that the device has now.
    #expect(engine.isRunning)
  }

  @Test func aFailedSecondBackupRemovesNothing() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let before = try rows(of: database)
    let (engine, delegate) = try makeSync(for: database, files: filesWhereMovesFail(paths: paths))
    try await engine.start()
    let client = CounterSyncClient.live(engine: engine, delegate: delegate)

    let error = await #expect(throws: CounterRemovalError.self) { try await client.removeLocalData() }

    guard case .nothingRemoved(let cause) = error else {
      Issue.record("Expected nothingRemoved, got \(String(describing: error))")
      return
    }
    #expect(cause is POSIXError)

    #expect(!FileManager.default.fileExists(atPath: beforeRemoval.path(percentEncoded: false)))
    #expect(try rows(of: database) == before)
    #expect(engine.isRunning)
  }

  @Test func aFailedDeleteThatLeftEveryCounterSaysNothingWasRemoved() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let before = try rows(of: database)
    let delegate = makeDelegate(for: database)
    let restarts = LockIsolated(0)

    let error = await #expect(throws: CounterRemovalError.self) {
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
    #expect(try rows(of: database) == before)
    #expect(restarts.value == 1)
    let backup = try DatabaseQueue(path: beforeRemoval.path(percentEncoded: false))
    #expect(try rows(of: backup) == before)
  }

  @Test func aFailedDeleteAfterTheCountersWentIsDone() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let delegate = makeDelegate(for: database)
    let restarts = LockIsolated(0)

    try await delegate.removeLocalData(
      delete: {
        // The rows went, then a later step failed, such as the restart.
        try await database.write { try Counter.delete().execute($0) }
        throw POSIXError(.EIO)
      },
      restartIfStopped: { restarts.withValue { $0 += 1 } }
    )

    #expect(try rows(of: database) == [])
    #expect(restarts.value == 1)
  }

  @Test func aFailedDeleteThatCannotBeCountedSaysNothing() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let before = try rows(of: database)
    let delegate = makeDelegate(for: database)
    let restarts = LockIsolated(0)

    await #expect(throws: POSIXError.self) {
      try await delegate.removeLocalData(
        delete: {
          // So that the count fails too. The test database is temporary.
          try await database.write { try $0.execute(sql: "DROP TABLE \"counters\"") }
          throw POSIXError(.EIO)
        },
        restartIfStopped: { restarts.withValue { $0 += 1 } }
      )
    }

    #expect(restarts.value == 1)
    let backup = try DatabaseQueue(path: beforeRemoval.path(percentEncoded: false))
    #expect(try rows(of: backup) == before)
  }

  @Test func theCountersAreCountedBeforeTheEngineStartsAgain() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let delegate = makeDelegate(for: database)

    try await delegate.removeLocalData(
      delete: {
        try await database.write { try Counter.delete().execute($0) }
        throw POSIXError(.EIO)
      },
      restartIfStopped: {
        // The engine fetches a counter of the account that the device has now.
        do {
          try await database.write { try Self.insertCounter($0, id: 9, title: "Juice") }
        } catch {
          Issue.record(error)
        }
      }
    )

    let titles = try rows(of: database).map(\.title)
    #expect(titles == ["Juice"])
  }

  @Test func aClosedQuestionIsNotOpenAnyMore() async throws {
    let database = try openDatabase()
    let (engine, delegate) = try makeSync(for: database)
    let client = CounterSyncClient.live(engine: engine, delegate: delegate)
    await changeAccount(
      .signOut(previousUser: CKRecord.ID(recordName: "previous")),
      engine: engine,
      delegate: delegate
    )
    #expect(client.openQuestion() == CounterAccountQuestion(change: .signOut))

    try client.closeQuestion()

    #expect(client.openQuestion() == nil)
    #expect(savedQuestion() == nil)
  }

  @Test func aQuestionAfterAClosedOneOpensAgain() async throws {
    let database = try openDatabase()
    let (engine, delegate) = try makeSync(for: database)
    let client = CounterSyncClient.live(engine: engine, delegate: delegate)
    try client.closeQuestion()

    await changeAccount(
      .switchAccounts(
        previousUser: CKRecord.ID(recordName: "previous"),
        currentUser: CKRecord.ID(recordName: "current")
      ),
      engine: engine,
      delegate: delegate
    )

    #expect(client.openQuestion() == CounterAccountQuestion(change: .switchAccounts))
  }

  @Test func scopeWillEndStopsTheEngine() async throws {
    let database = try openDatabase(write: Self.insertThreeCounters)
    let (engine, delegate) = try makeSync(for: database)
    try await engine.start()
    let client = CounterSyncClient.live(engine: engine, delegate: delegate)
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
      $0.counterSync = client
    } operation: {
      CounterApplet.scopeWillEnd()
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
