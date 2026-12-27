import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SwiftUI
import os

/// Turns the morning quote on or off and sets its time. The first "on" asks
/// the shell for permission. A denial turns it back off, and the screen
/// explains it and links to iOS Settings.
@Reducer struct SettingsFeature {
  @ObservableState struct State: Equatable {
    /// `settings.v1` as the screen last read or saved it. `nil` until the
    /// screen first appears. Only this screen changes `settings.v1`, so it
    /// reads it once while Quotes is open.
    var settings: DeliverySettings?
    /// Whether the screen waits for the answer to the first "on".
    var isAskingPermission = false
    /// Whether the last answer to "on" was no. The screen explains it and
    /// links to iOS Settings.
    var isPermissionDenied = false

    /// What the switch shows: on, also while the user answers the system's question.
    var isSwitchOn: Bool {
      settings?.isOn == true || isAskingPermission
    }

    /// The delivery time for the time picker, which shows it in UTC. ``DeliveryTime/init(pickerDate:)``
    /// reads it back.
    var pickerDate: Date {
      (settings?.time ?? .default).pickerDate
    }
  }

  enum Action: ViewAction {
    case delegate(Delegate)
    /// The answer to "may Orchard show notifications?".
    case permissionAnswered(Bool)
    /// `settings.v1` was not saved, so the screen reads it again.
    case settingsNotSaved
    case view(View)

    @CasePathable
    enum Delegate {
      /// `settings.v1` changed, so the window moves.
      case deliverySettingsChanged
    }

    @CasePathable
    enum View {
      case isOnChanged(Bool)
      case openSystemSettingsButtonTapped
      case scenePhaseChanged(ScenePhase)
      case task
      case timeChanged(Date)
    }
  }

  enum CancelID {
    /// The question for permission. Turning the switch off stops it.
    case permission
    /// The save of `settings.v1`. A newer save replaces an older one, so a
    /// spinning time wheel makes one save.
    case save
  }

  /// How long the time stays still before it is saved and the window moves.
  static let timeSettleDelay: Duration = .milliseconds(500)

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.continuousClock) var clock
  @Dependency(\.keyValueStore) var keyValueStore

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .delegate:
        return .none

      case .permissionAnswered(let granted):
        state.isAskingPermission = false
        state.isPermissionDenied = !granted
        guard granted, var settings = state.settings, !settings.isOn else { return .none }
        settings.isOn = true
        state.settings = settings
        return save(settings)

      case .settingsNotSaved:
        state.settings = storedSettings()
        return .none

      case .view(.isOnChanged(true)):
        guard state.settings?.isOn == false, !state.isAskingPermission else { return .none }
        state.isAskingPermission = true
        return checkPermission()

      case .view(.isOnChanged(false)):
        state.isAskingPermission = false
        guard var settings = state.settings, settings.isOn else { return .cancel(id: CancelID.permission) }
        settings.isOn = false
        state.settings = settings
        return .merge(.cancel(id: CancelID.permission), save(settings))

      case .view(.openSystemSettingsButtonTapped):
        return .run { [appletContext] _ in
          await appletContext.openSystemSettings()
        }

      case .view(.scenePhaseChanged(let phase)):
        // The user may have allowed notifications in iOS Settings. The system
        // asks only once, so this gives the answer from there, with no prompt.
        guard phase == .active, state.isPermissionDenied else { return .none }
        return checkPermission()

      case .view(.task):
        if state.settings == nil {
          state.settings = storedSettings()
        }
        guard state.isPermissionDenied else { return .none }
        return checkPermission()

      case .view(.timeChanged(let date)):
        guard
          var settings = state.settings,
          let time = DeliveryTime(pickerDate: date),
          time != settings.time
        else { return .none }
        settings.time = time
        state.settings = settings
        return save(settings, after: Self.timeSettleDelay)
      }
    }
  }

  private func storedSettings() -> DeliverySettings {
    keyValueStore.value(forKey: DeliverySettings.key, default: DeliverySettings())
  }

  /// Asks the shell whether Orchard may show notifications. Only the first
  /// question shows the system's prompt.
  private func checkPermission() -> Effect<Action> {
    .run { [appletContext] send in
      await send(.permissionAnswered(appletContext.requestNotificationPermission()))
    }
    .cancellable(id: CancelID.permission, cancelInFlight: true)
  }

  /// Saves `settings` as `settings.v1`, after `delay`, then tells the root,
  /// so the window moves. A newer save replaces this one.
  private func save(_ settings: DeliverySettings, after delay: Duration = .zero) -> Effect<Action> {
    .run { [clock, keyValueStore] send in
      if delay > .zero {
        try await clock.sleep(for: delay)
      }
      try keyValueStore.set(settings, forKey: DeliverySettings.key)
      await send(.delegate(.deliverySettingsChanged))
    } catch: { [logger] error, send in
      guard !(error is CancellationError) else { return }
      logger.error("Could not save the settings: \(String(describing: error), privacy: .public)")
      await send(.settingsNotSaved)
    }
    .cancellable(id: CancelID.save, cancelInFlight: true)
  }
}

extension DeliveryTime {
  /// The calendar of the time picker. It shows the time in UTC, so the time
  /// is the same in every time zone and on every day.
  private static let pickerCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }()

  /// The time on 1 January 2001 in UTC, for a time picker that shows UTC.
  var pickerDate: Date {
    Date(timeIntervalSinceReferenceDate: TimeInterval(hour * 3600 + minute * 60))
  }

  /// The hour and the minute of `pickerDate` in UTC.
  init?(pickerDate: Date) {
    let components = Self.pickerCalendar.dateComponents([.hour, .minute], from: pickerDate)
    guard let hour = components.hour, let minute = components.minute else { return nil }
    self.init(hour: hour, minute: minute)
  }
}
