import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// Save as Preset, in the climate sheet and the lights sheet: it asks for a
/// name, writes the preset, and then says "Saved" for 2 seconds. The design
/// is the old app's `SavePresetButton.swift`. The sheet that holds it keeps
/// the settings, so it answers ``Action/Delegate/save(name:)`` with
/// ``Action/add(_:name:)``.
@Reducer struct SavePresetFeature {
  /// The settings of a sheet, as a preset keeps them.
  enum Setting: Equatable, Sendable {
    case climate(ClimateSetting)
    case lights(LightsSetting)
  }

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

    /// `checkmark` while the button says "Saved", else `bookmark`.
    var symbol: String {
      didSave ? "checkmark" : "bookmark"
    }
  }

  enum Action: ViewAction {
    /// The sheet's answer to ``Delegate/save(name:)``: write `setting` as a
    /// new preset named `name`.
    case add(Setting, name: String)
    case delegate(Delegate)
    /// The preset is in the database. The button says "Saved" for 2 seconds.
    case saved
    /// The 2 seconds of "Saved" ended.
    case savedEnded
    case view(View)

    @CasePathable
    enum Delegate: Equatable {
      /// Save the sheet's settings as a preset named `name`, which is trimmed
      /// and not empty. The sheet answers with ``Action/add(_:name:)``, or
      /// with nothing when its settings cannot be saved.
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
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .add(let setting, let name):
        let id = uuid()
        let now = now
        return .run { [database] send in
          try await database.write { db in
            switch setting {
            case .climate(let climate):
              try Preset.add(id: id, name: name, climate: climate, now: now, in: db)
            case .lights(let lights):
              try Preset.add(id: id, name: name, lights: lights, now: now, in: db)
            }
          }
          await send(.saved)
        } catch: { [logger] error, _ in
          // Only the domain and the code: a database error's text can hold the name.
          logger.error(
            "Could not save a preset: \(ComfortZoneSync.logDescription(of: error), privacy: .public)"
          )
        }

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
