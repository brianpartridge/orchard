import Dependencies
import SwiftUI
import URLRouting

/// One applet, as the shell sees it.
///
/// The shell calls `prepareDependencies(_:)` once, then `makeSession()`, both
/// inside a dependency scope where every storage client belongs to this applet.
@MainActor
public protocol Applet {
  associatedtype Root: View

  static var manifest: AppletManifest { get }

  /// Adds the applet's own dependencies to its scope, such as its database.
  /// The applet's screens and its background work share what it adds here.
  static func prepareDependencies(_ dependencies: inout DependencyValues)

  static func makeSession() -> AppletSession<Root>
}

extension Applet {
  public static func prepareDependencies(_ dependencies: inout DependencyValues) {}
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

  public init<A: Applet>(_ applet: A.Type) {
    manifest = A.manifest
    prepare = { A.prepareDependencies(&$0) }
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
}
