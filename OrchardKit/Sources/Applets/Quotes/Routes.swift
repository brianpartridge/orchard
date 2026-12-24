import ComposableArchitecture
import URLRouting

/// Every `orchard://quotes` link that Quotes follows.
///
/// A link only opens a screen. The one change it makes is the opened time of
/// a delivered day, the first time a link opens that day.
@CasePathable
enum QuotesRoute: Equatable, Sendable {
  /// `orchard://quotes`: the Today tab.
  case root
  /// `orchard://quotes/day/2026-12-11`: the Today tab, on this day. Each
  /// notification opens its day.
  case day(QuoteDay)
  /// `orchard://quotes/history`: the History tab.
  case history
  /// `orchard://quotes/settings`: the Settings tab.
  case settings

  /// Parses the path and query of a link into a route, and prints a route back
  /// into the same path and query.
  static var router: some Router<QuotesRoute> {
    OneOf {
      Route(.case(\QuotesRoute.Cases.root))
      Route(.case(\QuotesRoute.Cases.day)) {
        Path {
          "day"
          Parse(.quoteDay) { Rest<Substring>() }
        }
      }
      Route(.case(\QuotesRoute.Cases.history)) {
        Path { "history" }
      }
      Route(.case(\QuotesRoute.Cases.settings)) {
        Path { "settings" }
      }
    }
  }
}
