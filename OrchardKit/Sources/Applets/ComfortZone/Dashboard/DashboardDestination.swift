import ComposableArchitecture

/// The sheets of the dashboard. #261 and #262 add Configure to the lights
/// sheet and the climate sheet.
@Reducer enum DashboardDestination {
  case cardSheet(CardSheetFeature)
}

extension DashboardDestination.State: Equatable {}
