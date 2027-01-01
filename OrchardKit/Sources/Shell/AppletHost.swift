import AppletKit
import AppletRegistry
import Dependencies
@_spi(AppletHost) import Platform
import SwiftUI
import URLRouting

/// Opens applets, each inside its own dependency scope, and keeps what is open.
///
/// Nothing opens at launch. The first time something asks for an applet in a
/// process, the host creates its sandbox directory, gives its scope the
/// applet's own clients, lets the applet add its own dependencies once, and
/// keeps that scope until ``reset(_:)``. Its sessions are made inside that
/// scope, so its screens and its background work share one set of
/// dependencies.
///
/// The host keeps the sessions itself, because a view and a closure cannot
/// live in TCA state. It knows nothing about what an applet keeps in its
/// sandbox.
@MainActor
final class AppletHost {
  private let registry: @MainActor @Sendable () -> [AnyApplet]
  /// The dependencies of the code that made the host. Every scope starts from
  /// them. The live host is made the first time something reads
  /// `\.appletHost`, so that read must not be inside an override that only
  /// one feature means to have.
  private let base: DependencyValues.Continuation
  /// The prepared scope of each applet that opened in this process, with the
  /// applet that it belongs to, so that ``reset(_:)`` always reaches its hook.
  private var scopes: [AppletID: PreparedScope] = [:]
  private var sessions: [AppletID: AppletSession<AnyView>] = [:]
  /// How many ``withScope(of:_:)`` calls of each applet have not returned yet.
  private var running: [AppletID: Int] = [:]
  /// The number of the newest change that ``present(_:change:keepingShownOnFailure:)``
  /// ran, and the applet that it left on screen.
  private var presentedChange = 0
  private var presented: AppletID?

  /// What applets report through `AppletContext.reportUnrecognizedLink()`.
  nonisolated let linkReports = LinkReports()
  /// What applets set through `AppletContext.setBadgeCount(_:)`, in the shell's suite.
  nonisolated let badges: BadgeCounts
  /// What applets set through `AppletContext.setSyncStatus(_:)`, in the shell's suite.
  nonisolated let syncStatuses: SyncStatuses

  /// - Parameter registry: Every applet that the host can open. It is read
  ///   when an applet first opens, never at launch.
  nonisolated init(registry: @escaping @MainActor @Sendable () -> [AnyApplet]) {
    self.registry = registry
    self.base = withEscapedDependencies { $0 }
    (self.badges, self.syncStatuses) = withDependencies {
      $0.scopeToShell()
    } operation: {
      @Dependency(\.keyValueStore) var store
      @Dependency(\.appletLogger) var logger
      return (BadgeCounts(store: store, logger: logger), SyncStatuses(store: store, logger: logger))
    }
  }

  /// The manifest of every applet that the host can open. Reading it prepares
  /// no applet.
  var manifests: [AppletManifest] {
    registry().map(\.manifest)
  }

  /// The name of the applet `id`, as its tile shows it, or its raw id when no
  /// applet has it. Reading it prepares no applet.
  func displayName(for id: AppletID) -> String {
    guard let manifest = manifests.first(where: { $0.id == id }) else { return id.rawValue }
    return String(localized: manifest.displayName)
  }

  /// Opens the applet `id`: prepares its scope if this process has not, then
  /// makes its session if none is open.
  ///
  /// - Throws: ``AppletHostError/unknownApplet(_:)`` when no applet has this id.
  func open(_ id: AppletID) throws {
    _ = try session(for: id)
  }

  /// The root view of the applet `id`, or `nil` when it is not open.
  func view(for id: AppletID) -> AnyView? {
    sessions[id]?.rootView
  }

  /// Opens the applet `id` if necessary, then gives it `link`, the path and
  /// query of an `orchard://<id>` link.
  ///
  /// - Returns: `false` when the applet does not recognise the link.
  /// - Throws: ``AppletHostError/unknownApplet(_:)`` when no applet has this id.
  func send(_ link: URLRequestData, to id: AppletID) throws -> Bool {
    try session(for: id).open(link)
  }

  /// Ends the session of the applet `id`. Its scope stays, so the next open
  /// makes a new session with the same dependencies.
  ///
  /// It also ends the applet's `syncing`: closing removes the applet's root,
  /// which watched its engine, so nothing would settle it, and an applet that
  /// is not open never shows it.
  func close(_ id: AppletID) {
    sessions[id] = nil
    syncStatuses.endSyncing(for: id)
  }

  /// Ends every session except that of the applet `id`. With `nil`, ends them
  /// all. Their scopes stay, and each closed applet's `syncing` ends, as with
  /// ``close(_:)``.
  func closeAll(except id: AppletID?) {
    for closed in sessions.keys where closed != id {
      syncStatuses.endSyncing(for: closed)
    }
    sessions = sessions.filter { $0.key == id }
  }

  /// Makes `target` the applet on screen, with the only session, as change
  /// number `change` of the app. With `nil`, ends every session.
  ///
  /// The app numbers its changes in the order it makes them, and they can run
  /// late. A change that is older than one that already ran does nothing, so
  /// it never undoes a newer one.
  ///
  /// - Parameter keepingShownOnFailure: When `target` cannot open, whether
  ///   the applet on screen stays. Otherwise every session ends.
  /// - Returns: What is on screen after the change, or `nil` when the change
  ///   is too old to run.
  func present(
    _ target: AppletID?,
    change: Int,
    keepingShownOnFailure: Bool
  ) -> Presentation? {
    guard change > presentedChange else { return nil }
    presentedChange = change
    var result = Presentation()
    if let target {
      do {
        try open(target)
        result.shown = target
      } catch {
        result.error = error
        if keepingShownOnFailure, let presented, sessions[presented] != nil {
          result.shown = presented
        }
      }
    }
    presented = result.shown
    closeAll(except: result.shown)
    return result
  }

  /// Ends the session of the applet `id` and drops its scope, with what the
  /// applet added to it, such as an open database. The next open prepares it
  /// again. Settings calls this before it moves the data aside or exports it.
  ///
  /// When the applet has a scope, its `scopeWillEnd()` runs once inside it
  /// first, so that the applet stops what runs on its own there, such as a
  /// sync engine. An applet with no scope is not prepared for it. It also
  /// ends the applet's `syncing`, so its saved status shows again.
  ///
  /// Platform keeps the applet's `UserDefaults` suite object for the whole
  /// process, so that Sharing stays in step. So whoever moves the applet's
  /// settings aside does it through that suite, not by moving its file.
  ///
  /// - Throws: ``AppletHostError/busy(_:)`` while background work of the
  ///   applet still runs in its scope. Then nothing changes: dropping the scope
  ///   would let that work write while Settings moves the data, and let the
  ///   next open prepare a second scope beside it.
  ///
  /// The guard covers only work that started before `reset`. Work that starts
  /// after it prepares a new scope, so Settings moves the data in the same
  /// main-actor turn as `reset`, or keeps the applet closed until the move ends.
  func reset(_ id: AppletID) throws {
    guard running[id, default: 0] == 0 else {
      throw AppletHostError.busy(id)
    }
    if let prepared = scopes[id] {
      prepared.dependencies.yield { prepared.applet.scopeWillEnd() }
    }
    // The applet's engine has stopped, so it no longer syncs.
    syncStatuses.endSyncing(for: id)
    sessions[id] = nil
    scopes[id] = nil
  }

  /// Runs `operation` inside the scope of the applet `id`, prepared first if
  /// necessary, as background work of the applet does. Until it returns,
  /// ``reset(_:)`` refuses this applet.
  ///
  /// - Throws: ``AppletHostError/unknownApplet(_:)`` when no applet has this
  ///   id, or what `operation` throws.
  func withScope<Value>(
    of id: AppletID,
    _ operation: () async throws -> Value
  ) async throws -> Value {
    let scope = try scope(of: applet(id))
    running[id, default: 0] += 1
    defer { running[id, default: 0] -= 1 }
    return try await scope.yield(operation)
  }

  /// Runs the background task `task` of the applet `id` inside its scope,
  /// prepared first if necessary. It makes no session.
  ///
  /// - Throws: ``AppletHostError/unknownApplet(_:)`` when no applet has this
  ///   id, or what the applet's work throws.
  func refresh(_ id: AppletID, task: String) async throws {
    let applet = try applet(id)
    try await withScope(of: id) {
      try await applet.refresh(task: task)
    }
  }

  private func applet(_ id: AppletID) throws -> AnyApplet {
    guard let applet = registry().first(where: { $0.manifest.id == id }) else {
      throw AppletHostError.unknownApplet(id)
    }
    return applet
  }

  /// The open session of the applet `id`, made inside its scope if none is open.
  private func session(for id: AppletID) throws -> AppletSession<AnyView> {
    if let session = sessions[id] { return session }
    let applet = try applet(id)
    let session = scope(of: applet).yield { applet.makeSession() }
    sessions[id] = session
    return session
  }

  /// The scope of `applet`, prepared the first time it is asked for.
  ///
  /// The applet's clients are in place before `prepareDependencies(_:)` runs,
  /// and it runs inside them. So a client that the applet makes there, and
  /// reads through `@Dependency`, belongs to the applet too.
  private func scope(of applet: AnyApplet) -> DependencyValues.Continuation {
    let id = applet.manifest.id
    if let prepared = scopes[id] { return prepared.dependencies }
    let scope = base.yield {
      withDependencies {
        $0.scope(to: applet.manifest)
        // A whole new value: the shell has no context outside an applet to change.
        let logger = $0.appletLogger
        let notifications = $0.shellNotifications
        let appSettings = $0.appSettings
        $0.appletContext = AppletContext(
          id: { id },
          reportUnrecognizedLink: { [linkReports] in
            logger.notice("The applet did not recognise a link")
            linkReports.report()
          },
          requestNotificationPermission: { [badges] in
            do {
              let granted = try await notifications.requestAuthorization()
              // Counts set before the user said yes are not on the app icon yet.
              if granted { badges.republish() }
              return granted
            } catch {
              logger.error(
                "Could not ask for notification permission: \(String(describing: error), privacy: .public)"
              )
              return false
            }
          },
          openSystemSettings: {
            await notifications.openSettings()
          },
          openAppSettings: {
            await appSettings.open()
          },
          setBadgeCount: { [badges] count in
            badges.set(count, for: id)
          },
          setSyncStatus: { [syncStatuses] status in
            syncStatuses.set(status, for: id)
          }
        )
      } operation: {
        @Dependency(\.self) var scoped
        createSandbox(for: id, in: scoped)
        return withDependencies {
          applet.prepareDependencies(&$0)
        } operation: {
          withEscapedDependencies { $0 }
        }
      }
    }
    scopes[id] = PreparedScope(applet: applet, dependencies: scope)
    return scope
  }

  /// Creates the applet's sandbox directory. When that fails, the applet still
  /// opens: its own file calls fail and it shows its own message.
  private func createSandbox(for id: AppletID, in dependencies: DependencyValues) {
    do {
      try AppletPaths(id: id, roots: dependencies.storageRoots).createSandbox()
    } catch {
      dependencies.appletLogger.error(
        "Could not create the sandbox directory: \(String(describing: error), privacy: .public)"
      )
    }
  }
}

/// The dependency scope of an applet that opened, and the applet itself.
@MainActor
private struct PreparedScope {
  let applet: AnyApplet
  let dependencies: DependencyValues.Continuation
}

/// What ``AppletHost/present(_:change:keepingShownOnFailure:)`` left on screen.
struct Presentation {
  /// The applet on screen, the only one with a session, or `nil`.
  var shown: AppletID?
  /// Why the applet that the change asked for did not open.
  var error: (any Error)?
}

enum AppletHostError: Error, Equatable, Sendable {
  /// No applet in this build has this id.
  case unknownApplet(AppletID)
  /// Background work of this applet still runs in its scope.
  case busy(AppletID)
}

extension AppletHost: DependencyKey {
  nonisolated static var liveValue: AppletHost {
    AppletHost { AppletRegistry.all }
  }

  /// A host with no applets. A test that opens an applet sets its own host.
  nonisolated static var testValue: AppletHost {
    AppletHost { [] }
  }
}

extension DependencyValues {
  var appletHost: AppletHost {
    get { self[AppletHost.self] }
    set { self[AppletHost.self] = newValue }
  }
}
