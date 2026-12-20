import ComposableArchitecture
import URLRouting

/// Every `orchard://quotes` link that Quotes follows.
@CasePathable
enum QuotesRoute: Equatable, Sendable {
  /// `orchard://quotes`: the Today tab.
  case root

  /// Parses the path and query of a link into a route, and prints a route back
  /// into the same path and query.
  static var router: some Router<QuotesRoute> {
    OneOf {
      Route(.case(\QuotesRoute.Cases.root))
    }
  }
}
