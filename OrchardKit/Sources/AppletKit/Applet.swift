import Dependencies
import SwiftUI
import URLRouting

/// One applet, as the shell sees it.
///
/// The shell calls `prepareDependencies(_:)` once, then `makeSession()` or
/// `refresh(task:)`, all inside a dependency scope where every storage client
/// belongs to this applet.
@MainActor
public protocol Applet {
  associatedtype Root: View

  static var manifest: AppletManifest { get }

  /// Adds the applet's own dependencies to its scope, such as its database.
  /// The applet's screens and its background work share what it adds here.
  static func prepareDependencies(_ dependencies: inout DependencyValues)

  static func makeSession() -> AppletSession<Root>

  /// Does the work of the background task `task`, one of the names in the
  /// manifest's `.backgroundRefresh` capabilities.
  ///
  /// The shell calls it inside the applet's scope, after
  /// `prepareDependencies(_:)`, and with no session. The work must be short and
  /// safe to repeat. When the system ends the run, the task is cancelled: the
  /// work stops at once and leaves its data whole, for example by writing in
  /// one transaction. A run that throws counts as failed.
  static func refresh(task: String) async throws

  /// Stops what the applet runs on its own in its scope, such as a sync
  /// engine, because the shell is about to drop the scope.
  ///
  /// The shell calls it once, inside the scope, before it moves the applet's
  /// data aside or exports it, and only when no background work of the applet
  /// runs. Then it drops the scope, and the next open prepares a new one. Work
  /// that keeps running after this could write into data that moved aside.
  /// Stop before it returns, and report no sync status after it.
  static func scopeWillEnd()
}

extension Applet {
  public static func prepareDependencies(_ dependencies: inout DependencyValues) {}

  public static func refresh(task: String) async throws {}

  public static func scopeWillEnd() {}
}

/// An open applet: its root view, and the way to give it a link.
@MainActor
public struct AppletSession<Root: View> {
  public let rootView: Root
  /// Gives the applet the path and query of an `orchard://<id>` link. Returns
  /// `false` when the applet does not recognise the link.
  public let open: @MainActor (URLRequestData) -> Bool

  public init(rootView: Root, open: @escaping @MainActor (URLRequestData) -> Bool) {
    self.rootView = rootView
    self.open = open
  }
}

/// An applet with its root view erased, so that the registry can list applets
/// of every kind. This is the only place that erases an applet's view.
@MainActor
public struct AnyApplet {
  public let manifest: AppletManifest
  private let prepare: @MainActor (inout DependencyValues) -> Void
  private let session: @MainActor () -> AppletSession<AnyView>
  private let backgroundRefresh: @MainActor (String) async throws -> Void
  private let endScope: @MainActor () -> Void

  public init<A: Applet>(_ applet: A.Type) {
    manifest = A.manifest
    prepare = { A.prepareDependencies(&$0) }
    backgroundRefresh = { try await A.refresh(task: $0) }
    endScope = { A.scopeWillEnd() }
    session = {
      let session = A.makeSession()
      return AppletSession(rootView: AnyView(session.rootView), open: session.open)
    }
  }

  public func prepareDependencies(_ dependencies: inout DependencyValues) {
    prepare(&dependencies)
  }

  public func makeSession() -> AppletSession<AnyView> {
    session()
  }

  public func refresh(task: String) async throws {
    try await backgroundRefresh(task)
  }

  public func scopeWillEnd() {
    endScope()
  }
}
