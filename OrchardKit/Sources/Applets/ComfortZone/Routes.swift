import ComposableArchitecture
import URLRouting

/// Every `orchard://comfortzone` link that Comfort Zone follows. A link only
/// opens a screen, and never changes the home.
@CasePathable
enum ComfortZoneRoute: Equatable, Sendable {
  /// `orchard://comfortzone`: the root, as it is.
  case root

  /// Parses the path and query of a link into a route, and prints a route back
  /// into the same path and query.
  static var router: some Router<ComfortZoneRoute> {
    OneOf {
      Route(.case(\ComfortZoneRoute.Cases.root))
    }
  }
}
