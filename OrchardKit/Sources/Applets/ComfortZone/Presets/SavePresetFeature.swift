import ComposableArchitecture
import Foundation

/// Save as Preset, in the climate sheet and the lights sheet: it asks for a
/// name, and then says "Saved" for 2 seconds. The design is the old app's
/// `SavePresetButton.swift`. The sheet that holds it keeps the settings, so
/// the sheet writes the preset.
@Reducer struct SavePresetFeature {
  @ObservableState struct State: Equatable {
    /// Whether the alert that asks for a name shows.
    var isNaming = false
    /// The name in the alert.
    var name = ""
    /// Whether the button says "Saved", after a preset was saved.
    var didSave = false

    /// The name without spaces and line breaks at either end, as it is saved.
    var trimmedName: String {
      name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether Save is on in the alert: the name has more than spaces.
    var canSave: Bool {
      !trimmedName.isEmpty
    }
  }

  enum Action: ViewAction {
    case delegate(Delegate)
    /// The sheet saved the preset. The button says "Saved" for 2 seconds.
    case saved
    /// The 2 seconds of "Saved" ended.
    case savedEnded
    case view(View)

    @CasePathable
    enum Delegate: Equatable {
      /// Save the sheet's settings as a preset named `name`, which is trimmed and not empty.
      case save(name: String)
    }

    @CasePathable
    enum View: Equatable {
      /// Save as Preset. The alert asks for a name.
      case buttonTapped
      case nameChanged(String)
      /// The alert showed or closed. Cancel closes it, and saves nothing.
      case namingChanged(Bool)
      /// Save in the alert.
      case saveTapped
    }
  }

  enum CancelID {
    /// The 2 seconds of "Saved". A second save starts them again.
    case saved
  }

  @Dependency(\.continuousClock) var clock

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .delegate:
        return .none

      case .saved:
        state.didSave = true
        return .run { [clock] send in
          try await clock.sleep(for: .seconds(2))
          await send(.savedEnded)
        }
        .cancellable(id: CancelID.saved, cancelInFlight: true)

      case .savedEnded:
        state.didSave = false
        return .none

      case .view(.buttonTapped):
        state.name = ""
        state.isNaming = true
        return .none

      case .view(.nameChanged(let name)):
        state.name = name
        return .none

      case .view(.namingChanged(let isNaming)):
        state.isNaming = isNaming
        return .none

      case .view(.saveTapped):
        guard state.canSave else { return .none }
        state.isNaming = false
        return .send(.delegate(.save(name: state.trimmedName)))
      }
    }
  }
}
