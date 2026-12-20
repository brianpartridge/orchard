import ComposableArchitecture
import URLRouting

/// Every `orchard://counter` link that Counter follows.
@CasePathable
enum CounterRoute: Equatable, Sendable {
  /// `orchard://counter`: the list of counters.
  case root

  /// Parses the path and query of a link into a route, and prints a route back
  /// into the same path and query.
  static var router: some Router<CounterRoute> {
    OneOf {
      Route(.case(\CounterRoute.Cases.root))
    }
  }
}
