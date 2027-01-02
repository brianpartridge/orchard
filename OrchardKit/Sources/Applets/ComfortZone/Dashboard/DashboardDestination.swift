import ComposableArchitecture

/// The sheets of the dashboard. Configure opens its sheet over a card's
/// sheet (``CardSheetDestination``).
@Reducer enum DashboardDestination {
  case cardSheet(CardSheetFeature)
}

extension DashboardDestination.State: Equatable {}
