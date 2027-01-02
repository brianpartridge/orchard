import ComposableArchitecture

/// The sheets that Configure opens over a card's sheet.
@Reducer enum CardSheetDestination {
  case climate(ClimateSheetFeature)
  case lights(LightsSheetFeature)
}

extension CardSheetDestination.State: Equatable {}
