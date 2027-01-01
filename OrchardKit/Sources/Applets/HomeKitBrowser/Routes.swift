import ComposableArchitecture
import URLRouting

/// Every `orchard://homekitbrowser` link that HomeKit Browser follows. A link
/// only opens a screen.
@CasePathable
enum HomeKitBrowserRoute: Equatable, Sendable {
  /// `orchard://homekitbrowser`: the root, as it is.
  case root

  /// Parses the path and query of a link into a route, and prints a route back
  /// into the same path and query.
  static var router: some Router<HomeKitBrowserRoute> {
    OneOf {
      Route(.case(\HomeKitBrowserRoute.Cases.root))
    }
  }
}
