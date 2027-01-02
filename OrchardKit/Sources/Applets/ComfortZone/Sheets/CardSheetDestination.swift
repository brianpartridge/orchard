import ComposableArchitecture

/// The sheets that Configure opens over a card's sheet. #262 adds the
/// climate sheet.
@Reducer enum CardSheetDestination {
  case lights(LightsSheetFeature)
}

extension CardSheetDestination.State: Equatable {}
