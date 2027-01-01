import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import SwiftUI
import Testing
import URLRouting

@testable import Shell

@MainActor
@Suite struct AppletHostTests {
  let roots = StorageRoots.testValue
  let log = HostLog()

  /// A host that knows the two test applets, with storage in `roots`.
  ///
  /// - Parameters:
  ///   - notifications: The shell's notification calls. By default, each one
  ///     reports an issue.
  ///   - appSettings: The call that opens Orchard's settings. By default, it
  ///     reports an issue.
  func makeHost(
    notifications: ShellNotifications = .testValue,
    appSettings: AppSettings = .testValue
  ) -> AppletHost {
    withDependencies {
      $0.storageRoots = roots
      $0.uuid = .incrementing
      $0.hostLog = log
      $0.shellNotifications = notifications
      $0.appSettings = appSettings
    } operation: {
      AppletHost { [AnyApplet(NotesApplet.self), AnyApplet(TallyApplet.self)] }
    }
  }

  /// Runs `operation` with the clients of the applet `id`, without the host,
  /// so that a test can look at an applet's storage without preparing it.
  func inScope<Value>(of id: AppletID, _ operation: () throws -> Value) rethrows -> Value {
    try withDependencies {
      $0.storageRoots = roots
      $0.scope(to: id)
    } operation: {
      try operation()
    }
  }

  func sandboxExists(_ id: AppletID) -> Bool {
    FileManager.default.fileExists(
      atPath: AppletPaths(id: id, roots: roots).sandbox.path(percentEncoded: false)
    )
  }

  func setting(_ key: String, of id: AppletID) -> String? {
    inScope(of: id) {
      @Dependency(\.defaultAppStorage) var defaults
      return defaults.string(forKey: key)
    }
  }

  @Test func launchPreparesNoApplet() {
    let host = makeHost()

    let shell = withDependencies {
      $0.storageRoots = roots
      $0.appletHost = host
      $0.shellNotifications = NotificationRecorder().client
    } operation: {
      OrchardShell()
    }
    _ = shell.rootView

    #expect(log.events.isEmpty)
    #expect(
      !FileManager.default.fileExists(
        atPath: roots.applicationSupport.appending(component: "Applets").path(percentEncoded: false)
      )
    )
  }

  @Test func openingAPreparesOnlyA() throws {
    let host = makeHost()

    try host.open("notes")

    #expect(log.events == ["prepare notes", "session notes"])
    #expect(sandboxExists("notes"))
    #expect(!sandboxExists("tally"))
    #expect(setting("opened", of: "notes") == "yes")
    #expect(setting("opened", of: "tally") == nil)
    #expect(host.view(for: "notes") != nil)
    #expect(host.view(for: "tally") == nil)
  }

  @Test func clientsAreScopedToTheApplet() async throws {
    let host = makeHost()

    let id = try await host.withScope(of: "tally") {
      @Dependency(\.appletContext) var context
      @Dependency(\.appletFiles) var files
      @Dependency(\.keyValueStore) var store
      @Dependency(\.keychain) var keychain
      @Shared(.appStorage("colour")) var colour = ""
      try files.write(Data("7".utf8), to: "count.txt")
      try store.set(7, forKey: "count.v1")
      try keychain.set(Data("secret".utf8), for: "token")
      $colour.withLock { $0 = "green" }
      return context.id()
    }

    #expect(id == "tally")
    #expect(
      try Data(contentsOf: AppletPaths(id: "tally", roots: roots).sandbox.appending(component: "count.txt"))
        == Data("7".utf8)
    )
    #expect(!sandboxExists("notes"))
    #expect(setting("colour", of: "tally") == "green")
    #expect(setting("colour", of: "notes") == nil)
    #expect(
      inScope(of: "tally") {
        @Dependency(\.keyValueStore) var store
        return store.value(forKey: "count.v1", default: 0)
      } == 7
    )
    #expect(
      inScope(of: "notes") {
        @Dependency(\.keyValueStore) var store
        return store.value(forKey: "count.v1", default: 0)
      } == 0
    )
    #expect(
      try inScope(of: "tally") {
        @Dependency(\.keychain) var keychain
        return try keychain.data(for: "token")
      } == Data("secret".utf8)
    )
    #expect(
      try inScope(of: "notes") {
        @Dependency(\.keychain) var keychain
        return try keychain.data(for: "token")
      } == nil
    )
  }

  @Test func theAppletsOwnDependenciesReachItsStore() async throws {
    let host = makeHost()
    let file = AppletPaths(id: "notes", roots: roots).sandbox.appending(component: "notes.sqlite")

    #expect(try host.send(URLRequestData(path: "hello"), to: "notes"))

    #expect(try String(contentsOf: file, encoding: .utf8) == "hello")
    let background = try await host.withScope(of: "notes") {
      @Dependency(\.notebook) var notebook
      return notebook.file
    }
    #expect(background == file)
    #expect(log.events == ["prepare notes", "session notes"])
  }

  @Test func stateMadeLaterUsesTheAppletsDependencies() throws {
    let host = makeHost()
    try host.open("notes")

    // The link reaches the store after `open` returned, outside any scope.
    #expect(try host.send(URLRequestData(path: "hello"), to: "notes"))

    #expect(setting("note", of: "notes") == "hello")
    #expect(setting("note", of: "tally") == nil)
  }

  @Test func preparesOncePerProcess() throws {
    let host = makeHost()

    try host.open("notes")
    host.close("notes")
    try host.open("notes")

    #expect(log.events == ["prepare notes", "session notes", "session notes"])
  }

  @Test func openingTwiceReusesTheSession() throws {
    let host = makeHost()

    try host.open("notes")
    try host.open("notes")

    #expect(log.events == ["prepare notes", "session notes"])
  }

  @Test func closingEndsTheSession() throws {
    let host = makeHost()
    try host.open("notes")

    host.close("notes")

    #expect(host.view(for: "notes") == nil)
  }

  @Test func closingAllButOneKeepsOnlyThatSession() throws {
    let host = makeHost()
    try host.open("notes")
    try host.open("tally")

    host.closeAll(except: "tally")
    #expect(host.view(for: "notes") == nil)
    #expect(host.view(for: "tally") != nil)

    host.closeAll(except: nil)
    #expect(host.view(for: "tally") == nil)
  }

  @Test func presentingKeepsOnlyThatSession() throws {
    let host = makeHost()
    try host.open("notes")

    let result = host.present("tally", change: 1, keepingShownOnFailure: false)

    #expect(result?.shown == "tally")
    #expect(result?.error == nil)
    #expect(host.view(for: "notes") == nil)
    #expect(host.view(for: "tally") != nil)
  }

  @Test func aLateChangeDoesNotUndoANewerOne() {
    let host = makeHost()

    _ = host.present("tally", change: 2, keepingShownOnFailure: false)
    let late = host.present("notes", change: 1, keepingShownOnFailure: false)

    #expect(late == nil)
    #expect(host.view(for: "notes") == nil)
    #expect(host.view(for: "tally") != nil)
  }

  @Test func aFailedChangeCanKeepTheShownApplet() {
    let host = makeHost()
    _ = host.present("notes", change: 1, keepingShownOnFailure: false)

    let result = host.present("retired", change: 2, keepingShownOnFailure: true)

    #expect(result?.shown == "notes")
    #expect(result?.error as? AppletHostError == .unknownApplet("retired"))
    #expect(host.view(for: "notes") != nil)
  }

  @Test func aFailedChangeCanEndEverySession() {
    let host = makeHost()
    _ = host.present("notes", change: 1, keepingShownOnFailure: false)

    let result = host.present("retired", change: 2, keepingShownOnFailure: false)

    #expect(result?.shown == nil)
    #expect(host.view(for: "notes") == nil)
  }

  @Test func resetPreparesAgain() throws {
    let host = makeHost()
    try host.open("notes")

    try host.reset("notes")
    #expect(host.view(for: "notes") == nil)
    try host.open("notes")

    #expect(
      log.events == [
        "prepare notes", "session notes", "end notes notes.sqlite", "prepare notes", "session notes",
      ]
    )
  }

  @Test func resetIsRefusedWhileBackgroundWorkRuns() async throws {
    let host = makeHost()
    try host.open("notes")
    let (started, startedContinuation) = AsyncStream<Void>.makeStream()
    let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
    let work = Task {
      // A `withScope` that throws early must fail the test, not hang it.
      defer { startedContinuation.finish() }
      try await host.withScope(of: "notes") {
        startedContinuation.yield()
        for await _ in release { break }
      }
    }
    for await _ in started { break }

    #expect(throws: AppletHostError.busy("notes")) {
      try host.reset("notes")
    }
    #expect(host.view(for: "notes") != nil)
    try host.open("notes")
    #expect(log.events == ["prepare notes", "session notes"])

    releaseContinuation.yield()
    try await work.value
    try host.reset("notes")
    #expect(host.view(for: "notes") == nil)
  }

  @Test func resetCallsTheHookInsideTheScope() throws {
    let host = makeHost()
    try host.open("notes")

    try host.reset("notes")

    #expect(log.events == ["prepare notes", "session notes", "end notes notes.sqlite"])
  }

  @Test func resettingAnAppletThatIsNotPreparedCallsNoHook() throws {
    let host = makeHost()

    try host.reset("notes")

    #expect(log.events.isEmpty)
    #expect(!sandboxExists("notes"))
  }

  @Test func aBusyResetCallsNoHook() async throws {
    let host = makeHost()
    let (started, startedContinuation) = AsyncStream<Void>.makeStream()
    let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
    let work = Task {
      // A `withScope` that throws early must fail the test, not hang it.
      defer { startedContinuation.finish() }
      try await host.withScope(of: "notes") {
        startedContinuation.yield()
        for await _ in release { break }
      }
    }
    for await _ in started { break }

    #expect(throws: AppletHostError.busy("notes")) {
      try host.reset("notes")
    }

    releaseContinuation.yield()
    try await work.value
    #expect(log.events == ["prepare notes"])
  }

  @Test func theContextSavesTheAppletsStatus() async throws {
    let host = makeHost()

    try await host.withScope(of: "tally") {
      @Dependency(\.appletContext) var context
      context.setSyncStatus(.failed(.couldNotStart))
    }

    // A relaunch: a new host with the same suites, and no applet open.
    let relaunched = makeHost()
    var listener = relaunched.syncStatuses.changes().makeAsyncIterator()
    #expect(await listener.next() == ["tally": .failed(.couldNotStart)])
    #expect(log.events == ["prepare tally"])
  }

  @Test func theContextOpensTheAppSettings() async throws {
    let notifications = NotificationRecorder()
    let appSettingsOpened = LockIsolated(0)
    let host = makeHost(
      notifications: notifications.client,
      appSettings: AppSettings(open: { appSettingsOpened.withValue { $0 += 1 } })
    )

    try await host.withScope(of: "tally") {
      @Dependency(\.appletContext) var context
      await context.openAppSettings()
    }

    #expect(appSettingsOpened.value == 1)
    #expect(notifications.settingsOpened == 0)
  }

  @Test func openSystemSettingsStillOpensNotifications() async throws {
    let notifications = NotificationRecorder()
    let appSettingsOpened = LockIsolated(0)
    let host = makeHost(
      notifications: notifications.client,
      appSettings: AppSettings(open: { appSettingsOpened.withValue { $0 += 1 } })
    )

    try await host.withScope(of: "tally") {
      @Dependency(\.appletContext) var context
      await context.openSystemSettings()
    }

    #expect(notifications.settingsOpened == 1)
    #expect(appSettingsOpened.value == 0)
  }

  @Test func aResetEndsSyncing() async throws {
    let host = makeHost()
    try await host.withScope(of: "tally") {
      @Dependency(\.appletContext) var context
      context.setSyncStatus(.upToDate)
      context.setSyncStatus(.syncing)
    }
    var listener = host.syncStatuses.changes().makeAsyncIterator()
    #expect(await listener.next() == ["tally": .syncing])

    try host.reset("tally")

    var after = host.syncStatuses.changes().makeAsyncIterator()
    #expect(await after.next() == ["tally": .upToDate])
  }

  @Test func closingEndsSyncing() async throws {
    let host = makeHost()
    try host.open("tally")
    try await host.withScope(of: "tally") {
      @Dependency(\.appletContext) var context
      context.setSyncStatus(.upToDate)
      context.setSyncStatus(.syncing)
    }

    host.close("tally")

    var listener = host.syncStatuses.changes().makeAsyncIterator()
    #expect(await listener.next() == ["tally": .upToDate])
  }

  @Test func closingAllEndsTheSyncingOfEachClosedApplet() async throws {
    let host = makeHost()
    try host.open("notes")
    try host.open("tally")
    try await host.withScope(of: "notes") {
      @Dependency(\.appletContext) var context
      context.setSyncStatus(.upToDate)
      context.setSyncStatus(.syncing)
    }
    try await host.withScope(of: "tally") {
      @Dependency(\.appletContext) var context
      context.setSyncStatus(.upToDate)
      context.setSyncStatus(.syncing)
    }

    host.closeAll(except: "tally")

    var listener = host.syncStatuses.changes().makeAsyncIterator()
    #expect(await listener.next() == ["notes": .upToDate, "tally": .syncing])
  }

  @Test func failedBackgroundWorkDoesNotBlockReset() async throws {
    let host = makeHost()
    struct Failure: Error {}

    await #expect(throws: Failure.self) {
      try await host.withScope(of: "notes") { throw Failure() }
    }

    try host.reset("notes")
  }

  @Test func anUnknownAppletDoesNotOpen() {
    let host = makeHost()

    #expect(throws: AppletHostError.unknownApplet("weather")) {
      try host.open("weather")
    }
    #expect(throws: AppletHostError.unknownApplet("weather")) {
      try host.send(URLRequestData(path: "today"), to: "weather")
    }
    #expect(log.events.isEmpty)
    #expect(!sandboxExists("weather"))
  }

  @Test func aLinkTheAppletDoesNotKnowIsRefused() throws {
    let host = makeHost()

    #expect(try !host.send(URLRequestData(path: "today"), to: "tally"))
  }
}

// MARK: - Test applets

/// An applet that adds a dependency of its own, as an applet with a database
/// does, and keeps its screen in a TCA store.
private enum NotesApplet: Applet {
  static let manifest = AppletManifest(id: "notes", displayName: "Notes", symbol: "note", tint: .yellow)

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.hostLog.record("prepare notes")
    // Through `@Dependency`, not the parameter, as a helper that opens a
    // database would: the applet's clients must already be in place.
    @Dependency(\.appletFiles) var files
    @Shared(.appStorage("opened")) var opened = ""
    $opened.withLock { $0 = "yes" }
    dependencies.notebook = Notebook(file: try? files.url(for: "notes.sqlite"))
  }

  static func makeSession() -> AppletSession<Text> {
    @Dependency(\.hostLog) var log
    log.record("session notes")
    let store = Store(initialState: NotesFeature.State()) {
      NotesFeature()
    }
    return AppletSession(rootView: Text(verbatim: "Notes")) { link in
      store.send(.open(link.path.joined(separator: "/")))
      return true
    }
  }

  /// Records the id and the database file of the scope that it runs in.
  static func scopeWillEnd() {
    @Dependency(\.hostLog) var log
    @Dependency(\.appletContext) var context
    @Dependency(\.notebook) var notebook
    log.record("end \(context.id()) \(notebook.file?.lastPathComponent ?? "no file")")
  }
}

/// An applet that adds nothing and recognises no link.
private enum TallyApplet: Applet {
  static let manifest = AppletManifest(id: "tally", displayName: "Tally", symbol: "number", tint: .green)

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.hostLog.record("prepare tally")
  }

  static func makeSession() -> AppletSession<Text> {
    @Dependency(\.hostLog) var log
    log.record("session tally")
    return AppletSession(rootView: Text(verbatim: "Tally")) { _ in false }
  }
}

@Reducer
private struct NotesFeature {
  struct State {
    var note: Note?
  }

  enum Action {
    case open(String)
  }

  @Dependency(\.notebook) var notebook

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .open(let text):
        // State made long after the session, which must still use the applet's suite.
        state.note = Note(text: text)
        // A test stand-in for a database write through the applet's own dependency.
        if let file = notebook.file {
          try? Data(text.utf8).write(to: file)
        }
        return .none
      }
    }
  }
}

private struct Note {
  @Shared(.appStorage("note")) var text = ""

  init(text: String) {
    $text.withLock { $0 = text }
  }
}

/// The applet's own dependency, made from its scoped files.
private struct Notebook: Sendable {
  var file: URL?
}

private enum NotebookKey: TestDependencyKey {
  static let testValue = Notebook(file: nil)
}

/// What the test applets did, in order.
final class HostLog: Sendable {
  private let entries = LockIsolated<[String]>([])

  var events: [String] { entries.value }

  func record(_ event: String) {
    entries.withValue { $0.append(event) }
  }
}

extension HostLog: TestDependencyKey {
  static var testValue: HostLog { HostLog() }
}

extension DependencyValues {
  fileprivate var notebook: Notebook {
    get { self[NotebookKey.self] }
    set { self[NotebookKey.self] = newValue }
  }

  var hostLog: HostLog {
    get { self[HostLog.self] }
    set { self[HostLog.self] = newValue }
  }
}
