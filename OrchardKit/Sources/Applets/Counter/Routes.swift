import ComposableArchitecture
import Foundation
import URLRouting

/// Every `orchard://counter` link that Counter follows.
///
/// A link may add a counter or change a count by 1. No link deletes, renames
/// or resets a counter.
@CasePathable
enum CounterRoute: Equatable, Sendable {
  /// `orchard://counter`: the list of counters.
  case root
  /// `orchard://counter/new?title=Coffee`: adds a counter with this title.
  /// With no title, it opens the list.
  case new(title: String?)
  /// `orchard://counter/<id>`: the list, at this counter.
  case counter(Counter.ID)
  /// `orchard://counter/<id>/increment`: adds 1 to this counter.
  case increment(Counter.ID)
  /// `orchard://counter/<id>/decrement`: subtracts 1 from this counter.
  case decrement(Counter.ID)

  /// Parses the path and query of a link into a route, and prints a route back
  /// into the same path and query.
  static var router: some Router<CounterRoute> {
    OneOf {
      Route(.case(\CounterRoute.Cases.root))
      Route(.case(\CounterRoute.Cases.new)) {
        Path { "new" }
        Query {
          Field("title", LinkTitle(), default: String?.none)
        }
      }
      Route(.case(\CounterRoute.Cases.counter)) {
        Path { UUID.parser() }
      }
      Route(.case(\CounterRoute.Cases.increment)) {
        Path {
          UUID.parser()
          "increment"
        }
      }
      Route(.case(\CounterRoute.Cases.decrement)) {
        Path {
          UUID.parser()
          "decrement"
        }
      }
    }
  }
}

/// The title of a new counter in a link. A title with no character other than
/// spaces is not recognised, so a link never adds a counter with no name.
struct LinkTitle: Conversion {
  struct Blank: Error {}

  func apply(_ input: Substring) throws -> String? {
    guard input.contains(where: { !$0.isWhitespace }) else { throw Blank() }
    return String(input)
  }

  func unapply(_ output: String?) throws -> Substring {
    guard let output, output.contains(where: { !$0.isWhitespace }) else { throw Blank() }
    return Substring(output)
  }
}
