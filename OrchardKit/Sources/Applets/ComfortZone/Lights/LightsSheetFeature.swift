import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// The lights sheet: Off, On or Dim for every light of a zone. The design is
/// the old app's `LightsControlSheet.swift`. Apply hands the writes to the
/// root, which runs them, so closing a sheet never stops them. Save as
/// Preset keeps the mode under a name.
@Reducer struct LightsSheetFeature {
  @ObservableState struct State: Equatable {
    /// The zone. The card's sheet gives it again after each update of the home.
    var zone: DashboardZone
    var mode: LightsMode = .on
    /// A percent, for Dim, from 1 to 100.
    var brightness: Double = 50
    /// Whether the root applies writes to the zone. Apply is off while it does.
    var isApplying: Bool
    /// Save as Preset, or `nil` when Comfort Zone's database did not open.
    var savePreset: SavePresetFeature.State?

    init(zone: DashboardZone, isApplying: Bool, savesPresets: Bool = true) {
      self.zone = zone
      self.isApplying = isApplying
      self.savePreset = savesPresets ? SavePresetFeature.State() : nil
    }

    /// Every light of the zone, in display name order.
    var lights: [ZoneLight] {
      LightsPlan.lights(in: zone)
    }

    /// Whether the brightness slider shows: for Dim, when a light of the zone can dim.
    var showsBrightness: Bool {
      mode == .dim && lights.contains(where: \.canDim)
    }

    /// The brightness as a whole percent, as Dim writes it.
    var brightnessPercent: Int {
      Int(brightness.rounded())
    }

    /// Whether Apply is on: the zone has a light, and nothing applies to it.
    var canApply: Bool {
      !isApplying && !lights.isEmpty
    }

    /// Whether Save as Preset is on: the zone has a light.
    var canSavePreset: Bool {
      !lights.isEmpty
    }

    /// The chosen mode, with the brightness for Dim.
    var setting: LightsSetting {
      LightsSetting(mode: mode, brightness: mode == .dim ? brightnessPercent : nil)
    }

    /// "Lights · <zone>".
    var title: String {
      String(
        localized: "\(CardKind.lights.title) · \(zone.name)",
        bundle: .module,
        comment:
          "Comfort Zone: the title of a card's sheet. The first value is the card, such as “Lights”, the second the zone."
      )
    }
  }

  enum Action: ViewAction {
    case delegate(Delegate)
    case savePreset(SavePresetFeature.Action)
    case view(View)

    @CasePathable
    enum Delegate: Equatable {
      /// Apply the writes to the zone. The parents close the sheets, and the root runs them.
      case apply(zoneID: UUID, rooms: [RoomWrites])
    }

    @CasePathable
    enum View: Equatable {
      case applyButtonTapped
      case brightnessChanged(Double)
      case cancelButtonTapped
      case modeTapped(LightsMode)
    }
  }

  @Dependency(\.defaultDatabase) var database
  @Dependency(\.date.now) var now
  @Dependency(\.dismiss) var dismiss
  @Dependency(\.appletLogger) var logger
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .delegate:
        return .none

      case .savePreset(.delegate(.save(let name))):
        guard state.canSavePreset else { return .none }
        let id = uuid()
        let now = now
        let setting = state.setting
        return .run { [database] send in
          try await database.write { db in
            try Preset.add(id: id, name: name, lights: setting, now: now, in: db)
          }
          await send(.savePreset(.saved))
        } catch: { [logger] error, _ in
          logger.error("Could not save a preset: \(String(describing: error), privacy: .public)")
        }

      case .savePreset:
        return .none

      case .view(.applyButtonTapped):
        guard state.canApply else { return .none }
        let rooms = LightsPlan.writes(for: state.setting, lights: state.lights)
        return .send(.delegate(.apply(zoneID: state.zone.id, rooms: rooms)))

      case .view(.brightnessChanged(let brightness)):
        state.brightness = min(max(brightness, 1), 100)
        return .none

      case .view(.cancelButtonTapped):
        return .run { _ in await dismiss() }

      case .view(.modeTapped(let mode)):
        state.mode = mode
        return .none
      }
    }
    .ifLet(\.savePreset, action: \.savePreset) {
      SavePresetFeature()
    }
  }
}
