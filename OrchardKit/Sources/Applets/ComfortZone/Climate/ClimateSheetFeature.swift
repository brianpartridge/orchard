import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// The climate sheet: a configuration and its settings for every climate
/// accessory of a zone. The design is the old app's `ClimateControlSheet.swift`.
/// Apply hands the writes to the root, which runs them, so closing a sheet
/// never stops them. Save as Preset keeps the settings under a name.
@Reducer struct ClimateSheetFeature {
  @ObservableState struct State: Equatable {
    /// The zone. The card's sheet gives it again after each update of the home.
    var zone: DashboardZone
    var configuration: ClimateConfiguration
    var settings: ClimateSettings
    /// Whether the root applies writes to the zone. Apply is off while it does.
    var isApplying: Bool
    /// The locale whose measurement system is the unit of the targets.
    let locale: Locale
    /// Save as Preset, or `nil` when Comfort Zone's database did not open.
    var savePreset: SavePresetFeature.State?

    /// Opens on Fans Only when it fits, else on the first configuration that
    /// fits, with that configuration's defaults.
    init(zone: DashboardZone, isApplying: Bool, locale: Locale, savesPresets: Bool = true) {
      self.zone = zone
      self.isApplying = isApplying
      self.locale = locale
      self.savePreset = savesPresets ? SavePresetFeature.State() : nil
      let accessories = ClimateClassifier.accessories(in: zone)
      let configuration = ClimateConfiguration.opening(for: accessories)
      self.configuration = configuration
      settings = ClimateSettings.opening(
        for: configuration,
        zoneOscillates: ClimateClassifier.oscillates(accessories),
        locale: locale
      )
    }

    /// The radiators, heat pumps and fans alone of the zone.
    var accessories: [ClimateAccessory] {
      ClimateClassifier.accessories(in: zone)
    }

    /// Whether `configuration` fits the zone, so it can be chosen.
    func canChoose(_ configuration: ClimateConfiguration) -> Bool {
      configuration.fits(accessories)
    }

    /// Whether the settings show: a target or the fan.
    var showsSettings: Bool {
      showsTarget || showsFanSpeed
    }

    /// Whether the one target, or the heat pump target, shows.
    var showsTarget: Bool {
      configuration.fields?.contains(.primaryTemperature) ?? false
    }

    /// Whether the radiator target of Heat (Both) shows.
    var showsRadiatorTarget: Bool {
      configuration.fields?.contains(.secondaryTemperature) ?? false
    }

    /// "Heat pump target" for Heat (Both), else "Target".
    var targetTitle: String {
      if showsRadiatorTarget {
        String(
          localized: "Heat pump target",
          bundle: .module,
          comment: "Comfort Zone: in the climate sheet, the target of the heat pumps for Heat (Both)."
        )
      } else {
        String(
          localized: "Target",
          bundle: .module,
          comment: "Comfort Zone: in the climate sheet, the target temperature of the configuration."
        )
      }
    }

    var radiatorTargetTitle: String {
      String(
        localized: "Radiator target",
        bundle: .module,
        comment: "Comfort Zone: in the climate sheet, the target of the radiators for Heat (Both)."
      )
    }

    /// `target` in the unit of the device, with no decimals.
    func text(of target: Target) -> String {
      ClimateTemperature.text(celsius: celsius(of: target), locale: locale)
    }

    func celsius(of target: Target) -> Double {
      switch target {
      case .primary: settings.primaryTemperature
      case .radiator: settings.secondaryTemperature
      }
    }

    var showsFanSpeed: Bool {
      configuration.usesFan
    }

    /// The fan speeds that the configuration offers.
    var fanSpeeds: [FanSpeed] {
      configuration.fanSpeeds
    }

    /// Whether Oscillate shows: the configuration uses the fan, and a fan of
    /// the zone has a swing mode.
    var showsOscillation: Bool {
      configuration.usesFan && ClimateClassifier.oscillates(accessories)
    }

    /// The writes of the configuration, room by room.
    var rooms: [RoomWrites] {
      ClimatePlan.writes(for: configuration, settings: settings, accessories: accessories)
    }

    /// The accessories that the configuration changes: each one with a write
    /// in ``rooms``, in the classifier's order.
    var appliesTo: [ClimateAccessory] {
      let changed = Set(rooms.flatMap(\.writes).map(\.accessoryID))
      return accessories.filter { changed.contains($0.id) }
    }

    /// Whether Apply is on: the configuration fits, it writes something, and
    /// nothing applies to the zone.
    var canApply: Bool {
      !isApplying && canChoose(configuration) && !rooms.isEmpty
    }

    /// Whether Save as Preset is on: the configuration fits the zone.
    var canSavePreset: Bool {
      canChoose(configuration)
    }

    /// The chosen configuration and its settings, as a preset keeps them.
    /// `Preset.add` keeps only the fields that the configuration uses.
    var setting: ClimateSetting {
      ClimateSetting(
        configuration: configuration,
        primaryTemperature: settings.primaryTemperature,
        secondaryTemperature: settings.secondaryTemperature,
        fanSpeed: settings.fanSpeed,
        oscillates: settings.oscillates
      )
    }

    /// "Climate · <zone>".
    var title: String {
      String(
        localized: "\(CardKind.climate.title) · \(zone.name)",
        bundle: .module,
        comment:
          "Comfort Zone: the title of a card's sheet. The first value is the card, such as “Lights”, the second the zone."
      )
    }
  }

  /// A target of the climate sheet.
  enum Target: Equatable, Sendable {
    /// The one target, or the heat pump target for Heat (Both).
    case primary
    /// The radiator target for Heat (Both).
    case radiator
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
      case cancelButtonTapped
      case configurationTapped(ClimateConfiguration)
      case fanSpeedChanged(FanSpeed)
      case oscillationChanged(Bool)
      /// A step of `target`, of 1 degree up or down in the unit of the device.
      case targetStepped(Target, up: Bool)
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
            try Preset.add(id: id, name: name, climate: setting, now: now, in: db)
          }
          await send(.savePreset(.saved))
        } catch: { [logger] error, _ in
          logger.error("Could not save a preset: \(String(describing: error), privacy: .public)")
        }

      case .savePreset:
        return .none

      case .view(.applyButtonTapped):
        guard state.canApply else { return .none }
        return .send(.delegate(.apply(zoneID: state.zone.id, rooms: state.rooms)))

      case .view(.cancelButtonTapped):
        return .run { _ in await dismiss() }

      case .view(.configurationTapped(let configuration)):
        // A choice sets the defaults of the configuration, as the old sheet's
        // `onChange` did, so a tap on the chosen one changes nothing.
        guard configuration != state.configuration, state.canChoose(configuration) else { return .none }
        state.configuration = configuration
        state.settings.applyDefaults(
          for: configuration,
          zoneOscillates: ClimateClassifier.oscillates(state.accessories),
          locale: state.locale
        )
        return .none

      case .view(.fanSpeedChanged(let speed)):
        guard state.fanSpeeds.contains(speed) else { return .none }
        state.settings.fanSpeed = speed
        return .none

      case .view(.oscillationChanged(let oscillates)):
        guard state.showsOscillation else { return .none }
        state.settings.oscillates = oscillates
        return .none

      case .view(.targetStepped(let target, let up)):
        guard target == .primary ? state.showsTarget : state.showsRadiatorTarget else { return .none }
        let celsius = ClimateTemperature.step(
          state.celsius(of: target),
          by: up ? 1 : -1,
          locale: state.locale
        )
        switch target {
        case .primary: state.settings.primaryTemperature = celsius
        case .radiator: state.settings.secondaryTemperature = celsius
        }
        return .none
      }
    }
    .ifLet(\.savePreset, action: \.savePreset) {
      SavePresetFeature()
    }
  }
}
