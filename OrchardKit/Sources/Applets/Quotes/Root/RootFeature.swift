import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import SwiftUI
import os

/// Quotes' screens, and what each link does. Today is the first screen.
/// History and Settings open from its toolbar.
@Reducer struct RootFeature {
  /// A screen that opens over Today.
  enum Destination: Hashable, Sendable {
    case history
    case settings
  }

  @ObservableState struct State: Equatable {
    /// Whether Quotes' database opened. When it did not, the screen says that the data is safe.
    var databaseStatus: QuotesDatabaseStatus
    /// The screen over Today. `nil` shows Today.
    var destination: Destination?
    /// History keeps its filter while it is closed. It loads each time it appears.
    var history = HistoryFeature.State()
    /// Settings keeps what it read and a denied permission while it is closed.
    var settings = SettingsFeature.State()
    var today = TodayFeature.State()
  }

  enum Action: ViewAction {
    /// A link opened Quotes at `route`.
    case open(QuotesRoute)
    /// A day link named a delivered day, and its opened time is saved.
    case dayOpened(QuoteDay)
    /// The device's time zone changed.
    case timeZoneChanged
    case history(HistoryFeature.Action)
    case settings(SettingsFeature.Action)
    case today(TodayFeature.Action)
    case view(View)

    @CasePathable
    enum View {
      /// The navigation changed the screen over Today, such as with Back.
      case destinationChanged(Destination?)
      case historyButtonTapped
      case scenePhaseChanged(ScenePhase)
      case settingsButtonTapped
      /// The root appeared. Its work ends when the root goes away.
      case task
    }
  }

  enum CancelID {
    /// The look-up of a day link. A newer link replaces it, so an older day
    /// never arrives after it.
    case dayLink
    /// The top-up of the window. A newer one replaces it.
    case topUp
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.timeZone) var timeZone
  @Dependency(\.timeZoneChanges) var timeZoneChanges

  var body: some Reducer<State, Action> {
    Scope(\.history, action: \.history) {
      HistoryFeature()
    }
    Scope(\.settings, action: \.settings) {
      SettingsFeature()
    }
    Scope(\.today, action: \.today) {
      TodayFeature()
    }
    Reduce { state, action in
      switch action {
      case .open(.root):
        state.destination = nil
        return .merge(.cancel(id: CancelID.dayLink), show(nil, in: &state))

      case .open(.day(let day)):
        // Today shows today until the day is known to have a quote.
        state.destination = nil
        let today = show(nil, in: &state)
        // The screen says that the data is safe, and nothing touches the file.
        // An older look-up still stops.
        guard state.databaseStatus == .open else { return .merge(.cancel(id: CancelID.dayLink), today) }
        return .merge(today, open(day).cancellable(id: CancelID.dayLink, cancelInFlight: true))

      case .open(.history):
        state.destination = .history
        return .cancel(id: CancelID.dayLink)

      case .open(.settings):
        state.destination = .settings
        return .cancel(id: CancelID.dayLink)

      case .dayOpened(let day):
        return show(dayToShow(for: day), in: &state)

      case .timeZoneChanged:
        return topUp()

      case .settings(.delegate(.deliverySettingsChanged)):
        // Today, under Settings in the stack, says whether the morning quote is on.
        return .merge(topUp(), .send(.today(.deliverySettingsChanged)))

      case .settings:
        return .none

      case .history(.delegate(.dayTapped(let day))):
        // History lists only delivered days, so the day needs no look-up. An
        // older day link stops, so it cannot replace this day.
        state.destination = nil
        return .merge(.cancel(id: CancelID.dayLink), show(dayToShow(for: day), in: &state))

      case .history(.delegate(.favoriteTapped(let quoteID, let date))):
        // A favorite needs no day of this device. An older day link stops, so
        // it cannot replace the favorite.
        state.destination = nil
        return .merge(
          .cancel(id: CancelID.dayLink),
          show(.favorite(quoteID: quoteID, date: date), in: &state)
        )

      case .history:
        return .none

      case .today(.delegate(.settingsLinkTapped)):
        state.destination = .settings
        return .none

      case .today:
        return .none

      case .view(.destinationChanged(let destination)):
        state.destination = destination
        return .none

      case .view(.historyButtonTapped):
        state.destination = .history
        return .none

      case .view(.scenePhaseChanged(let phase)):
        // Orchard came back to the foreground with Quotes open.
        guard phase == .active else { return .none }
        return topUp()

      case .view(.settingsButtonTapped):
        state.destination = .settings
        return .none

      case .view(.task):
        return .merge(
          topUp(),
          .run { [timeZoneChanges] send in
            for await _ in timeZoneChanges.changes() {
              await send(.timeZoneChanged)
            }
          }
        )
      }
    }
  }

  /// What Today shows for a delivered `day`: `nil` for today, so Today moves
  /// on at midnight, and the day itself for a past day.
  private func dayToShow(for day: QuoteDay) -> TodayFeature.Linked? {
    day == QuoteDay(now, in: timeZone) ? nil : .day(day)
  }

  /// Today shows `linked`, or today for `nil`. It changes at once, so a later
  /// link always sees it, and a link replaces a favorite as it replaces a
  /// past day. Today then loads what it has at that time.
  private func show(_ linked: TodayFeature.Linked?, in state: inout State) -> Effect<Action> {
    guard state.today.linkedDay != linked else { return .none }
    state.today.linkedDay = linked
    return .send(.today(.linkedDayChanged))
  }

  /// Fills the window of the next 14 notifications. A newer top-up cancels
  /// this one, and the scheduler runs one at a time, so the window stays whole.
  private func topUp() -> Effect<Action> {
    .run { _ in
      try await DeliveryScheduler.fillWindow()
    } catch: { [logger] error, _ in
      guard !(error is CancellationError) else { return }
      logger.error("Could not fill the window: \(String(describing: error), privacy: .public)")
    }
    .cancellable(id: CancelID.topUp, cancelInFlight: true)
  }

  /// Selects `day` when it was delivered: today or earlier, with a row. Its
  /// opened time is saved the first time. A day after today has no quote yet,
  /// even when the window already has its row, so the shell shows "Link not
  /// recognized".
  private func open(_ day: QuoteDay) -> Effect<Action> {
    let now = now
    guard day <= QuoteDay(now, in: timeZone) else {
      return .run { [appletContext] _ in appletContext.reportUnrecognizedLink() }
    }
    return .run { [appletContext, database] send in
      let isDelivered = try await database.write { db in
        try Delivery.markOpened(date: day.description, at: now, in: db)
      }
      if isDelivered {
        await send(.dayOpened(day))
      } else {
        appletContext.reportUnrecognizedLink()
      }
    } catch: { [logger] error, _ in
      logger.error("Could not follow a link: \(String(describing: error), privacy: .public)")
    }
  }
}
