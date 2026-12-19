import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import SwiftUI
import Testing
import os

@testable import Shell

@MainActor
@Suite struct BackgroundRefreshTests {
  let roots = StorageRoots.testValue
  let log = HostLog()
  let started: AsyncStream<Void>
  let startedContinuation: AsyncStream<Void>.Continuation

  init() {
    (started, startedContinuation) = AsyncStream.makeStream()
  }

  /// A host that knows the test applets, with storage in `roots`.
  func makeHost(afterSeeds: @escaping @Sendable () -> Void = {}) -> AppletHost {
    withDependencies {
      $0.storageRoots = roots
      $0.uuid = .incrementing
      $0.hostLog = log
      $0.refreshStarted = RefreshStarted(continuation: startedContinuation)
      $0.afterSeeds = AfterSeeds(action: afterSeeds)
    } operation: {
      AppletHost {
        [
          AnyApplet(SeedsApplet.self),
          AnyApplet(FrostApplet.self),
          AnyApplet(WinterApplet.self),
          AnyApplet(PlainApplet.self),
        ]
      }
    }
  }

  func makeRefresh(host: AppletHost, tasks: BackgroundTaskRecorder) -> BackgroundRefresh {
    BackgroundRefresh(host: host, tasks: tasks.client, logger: Logger(.disabled))
  }

  /// Starts a run of the task `refresh` of the applet `id`, as the system does.
  func launch(_ id: AppletID, in refresh: BackgroundRefresh, run: RunRecorder) {
    let identifier = "net.brianpartridge.orchard.\(id.rawValue).refresh"
    refresh.launcher(applet: id, task: "refresh", identifier: identifier)(run.run)
  }

  func sandbox(_ id: AppletID) -> URL {
    AppletPaths(id: id, roots: roots).sandbox
  }

  func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
  }

  @Test func launchRegistersEveryTaskAndOpensNoApplet() async {
    let host = makeHost()
    let tasks = BackgroundTaskRecorder(log: log)

    await makeRefresh(host: host, tasks: tasks).registerAll().value

    #expect(
      tasks.registered == [
        "net.brianpartridge.orchard.seeds.refresh",
        "net.brianpartridge.orchard.frost.refresh",
        "net.brianpartridge.orchard.winter.refresh",
      ]
    )
    #expect(
      log.events == [
        "plan net.brianpartridge.orchard.seeds.refresh",
        "plan net.brianpartridge.orchard.frost.refresh",
        "plan net.brianpartridge.orchard.winter.refresh",
      ]
    )
    #expect(!exists(roots.applicationSupport.appending(component: "Applets")))
  }

  @Test func aRefusedTaskIsNotPlanned() async {
    let host = makeHost()
    let tasks = BackgroundTaskRecorder(log: log, accepts: false)

    await makeRefresh(host: host, tasks: tasks).registerAll().value

    #expect(tasks.registered.count == 3)
    #expect(log.events.isEmpty)
  }

  @Test func plansTheNextRunBeforeTheWork() async {
    let host = makeHost()
    let refresh = makeRefresh(host: host, tasks: BackgroundTaskRecorder(log: log))
    let run = RunRecorder()

    launch("seeds", in: refresh, run: run)
    await run.waitUntilComplete()

    #expect(
      log.events == [
        "plan net.brianpartridge.orchard.seeds.refresh",
        "prepare seeds",
        "refresh seeds: refresh",
      ]
    )
    #expect(run.results == [true])
  }

  @Test func runsInsideTheAppletsScope() async throws {
    let host = makeHost()
    let refresh = makeRefresh(host: host, tasks: BackgroundTaskRecorder(log: log))
    let run = RunRecorder()

    launch("seeds", in: refresh, run: run)
    await run.waitUntilComplete()

    #expect(
      try String(contentsOf: sandbox("seeds").appending(component: "refreshed.txt"), encoding: .utf8)
        == "seeds"
    )
    #expect(!exists(sandbox("frost")))
    #expect(host.view(for: "seeds") == nil)
    #expect(run.results == [true])
  }

  @Test func aRunUsesTheScopeThatIsAlreadyPrepared() async throws {
    let host = makeHost()
    try host.open("seeds")
    let refresh = makeRefresh(host: host, tasks: BackgroundTaskRecorder(log: log))
    let run = RunRecorder()

    launch("seeds", in: refresh, run: run)
    await run.waitUntilComplete()

    #expect(
      log.events == [
        "prepare seeds",
        "plan net.brianpartridge.orchard.seeds.refresh",
        "refresh seeds: refresh",
      ]
    )
  }

  @Test func aFailedRunEndsTheTask() async throws {
    let host = makeHost()
    let refresh = makeRefresh(host: host, tasks: BackgroundTaskRecorder(log: log))
    let run = RunRecorder()

    launch("frost", in: refresh, run: run)
    await run.waitUntilComplete()

    #expect(run.results == [false])
    #expect(log.events == ["plan net.brianpartridge.orchard.frost.refresh", "refresh frost"])
    // The run left the scope, so Settings may move the data aside.
    try host.reset("frost")
  }

  @Test func expiryCancelsTheWork() async throws {
    let host = makeHost()
    let refresh = makeRefresh(host: host, tasks: BackgroundTaskRecorder(log: log))
    let run = RunRecorder()

    launch("winter", in: refresh, run: run)
    for await _ in started { break }
    #expect(throws: AppletHostError.busy("winter")) {
      try host.reset("winter")
    }

    run.expire()
    await run.waitUntilComplete()

    #expect(run.results == [false])
    #expect(
      log.events == [
        "plan net.brianpartridge.orchard.winter.refresh",
        "refresh winter",
        "cancelled winter",
      ]
    )
    #expect(
      try String(contentsOf: sandbox("winter").appending(component: "saved.txt"), encoding: .utf8) == "kept"
    )
    try host.reset("winter")
  }

  @Test func aRunThatEndsWhilePlanningOpensNoApplet() async {
    let host = makeHost()
    let run = RunRecorder()
    let tasks = BackgroundTaskRecorder(log: log) { run.expire() }
    let refresh = makeRefresh(host: host, tasks: tasks)

    launch("seeds", in: refresh, run: run)
    await run.waitUntilComplete()

    #expect(run.results == [false])
    #expect(log.events == ["plan net.brianpartridge.orchard.seeds.refresh"])
    #expect(!exists(sandbox("seeds")))
  }

  @Test func aRunThatEndsAfterItsWorkSucceededReportsFailure() async {
    let run = RunRecorder()
    // The system ends the run once the work has succeeded, before the report.
    let host = makeHost { run.expire() }
    let refresh = makeRefresh(host: host, tasks: BackgroundTaskRecorder(log: log))

    launch("seeds", in: refresh, run: run)
    await run.waitUntilComplete()

    #expect(log.events.last == "refresh seeds: refresh")
    #expect(run.results == [false])
  }

  @Test func anExpiryAfterTheReportChangesNothing() async {
    let run = RunRecorder()
    let outcome = RunOutcome(run.run)

    outcome.finish(true)
    outcome.expire()
    outcome.finish(false)
    await run.waitUntilComplete()

    #expect(run.results == [true])
  }

  @Test func aRunForAnUnknownAppletFails() async {
    let host = makeHost()
    let refresh = makeRefresh(host: host, tasks: BackgroundTaskRecorder(log: log))
    let run = RunRecorder()

    launch("retired", in: refresh, run: run)
    await run.waitUntilComplete()

    #expect(run.results == [false])
    #expect(log.events == ["plan net.brianpartridge.orchard.retired.refresh"])
    #expect(!exists(sandbox("retired")))
  }
}

// MARK: - Test applets

/// An applet whose refresh writes a file through its own scoped clients.
private enum SeedsApplet: Applet {
  static let manifest = AppletManifest(
    id: "seeds",
    displayName: "Seeds",
    symbol: "leaf",
    tint: .green,
    capabilities: [.backgroundRefresh(task: "refresh")]
  )

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.hostLog.record("prepare seeds")
  }

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Seeds")) { _ in false }
  }

  static func refresh(task: String) async throws {
    @Dependency(\.hostLog) var log
    @Dependency(\.appletContext) var context
    @Dependency(\.appletFiles) var files
    @Dependency(\.afterSeeds) var after
    log.record("refresh seeds: \(task)")
    try files.write(Data(context.id().rawValue.utf8), to: "refreshed.txt")
    after.action()
  }
}

/// An applet whose refresh fails.
private enum FrostApplet: Applet {
  static let manifest = AppletManifest(
    id: "frost",
    displayName: "Frost",
    symbol: "snowflake",
    tint: .cyan,
    capabilities: [.backgroundRefresh(task: "refresh")]
  )

  struct Failure: Error {}

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Frost")) { _ in false }
  }

  static func refresh(task: String) async throws {
    @Dependency(\.hostLog) var log
    log.record("refresh frost")
    throw Failure()
  }
}

/// An applet whose refresh saves its progress, then waits until it is
/// cancelled.
private enum WinterApplet: Applet {
  static let manifest = AppletManifest(
    id: "winter",
    displayName: "Winter",
    symbol: "cloud.snow",
    tint: .blue,
    capabilities: [.backgroundRefresh(task: "refresh")]
  )

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Winter")) { _ in false }
  }

  static func refresh(task: String) async throws {
    @Dependency(\.hostLog) var log
    @Dependency(\.appletFiles) var files
    @Dependency(\.refreshStarted) var started
    log.record("refresh winter")
    try files.write(Data("kept".utf8), to: "saved.txt")
    // A stream that never yields: only cancellation ends the wait.
    let (never, continuation) = AsyncStream<Void>.makeStream()
    started.continuation.yield()
    for await _ in never {}
    continuation.finish()
    if Task.isCancelled {
      log.record("cancelled winter")
    }
    try Task.checkCancellation()
  }
}

/// An applet with no background task.
private enum PlainApplet: Applet {
  static let manifest = AppletManifest(id: "plain", displayName: "Plain", symbol: "circle", tint: .gray)

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Plain")) { _ in false }
  }
}

/// Tells the test that a refresh started.
private struct RefreshStarted: Sendable {
  let continuation: AsyncStream<Void>.Continuation
}

extension RefreshStarted: TestDependencyKey {
  static var testValue: RefreshStarted {
    RefreshStarted(continuation: AsyncStream<Void>.makeStream().continuation)
  }
}

/// What happens after Seeds' refresh did its work, before it returns.
private struct AfterSeeds: Sendable {
  let action: @Sendable () -> Void
}

extension AfterSeeds: TestDependencyKey {
  static var testValue: AfterSeeds { AfterSeeds {} }
}

extension DependencyValues {
  fileprivate var refreshStarted: RefreshStarted {
    get { self[RefreshStarted.self] }
    set { self[RefreshStarted.self] = newValue }
  }

  fileprivate var afterSeeds: AfterSeeds {
    get { self[AfterSeeds.self] }
    set { self[AfterSeeds.self] = newValue }
  }
}
