import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import SwiftUI
import os

/// The three tabs of Quotes, and what each link does. Each tab is empty until
/// its screen comes.
@Reducer struct RootFeature {
  enum Tab: Equatable, Sendable {
    case today
    case history
    case settings
  }

  @ObservableState struct State: Equatable {
    /// Whether Quotes' database opened. When it did not, the screen says that the data is safe.
    var databaseStatus: QuotesDatabaseStatus
    var tab: Tab = .today
    /// The day that Today shows, from a day link. `nil` is today.
    var day: QuoteDay?
  }

  enum Action: ViewAction {
    /// A link opened Quotes at `route`.
    case open(QuotesRoute)
    /// A day link named a delivered day, and its opened time is saved.
    case dayOpened(QuoteDay)
    /// The device's time zone changed.
    case timeZoneChanged
    /// The user changed whether the morning quote comes, or its time. The
    /// root sends itself this when a delegate action of the Settings screen
    /// (#55) reports a saved `settings.v1`.
    case deliverySettingsChanged
    case view(View)

    @CasePathable
    enum View {
      /// The root appeared. Its work ends when the root goes away.
      case task
      case scenePhaseChanged(ScenePhase)
      case tabSelected(Tab)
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
    Reduce { state, action in
      switch action {
      case .open(.root):
        state.tab = .today
        state.day = nil
        return .cancel(id: CancelID.dayLink)

      case .open(.day(let day)):
        // Today shows today until the day is known to have a quote.
        state.tab = .today
        state.day = nil
        // The screen says that the data is safe, and nothing touches the file.
        // An older look-up still stops.
        guard state.databaseStatus == .open else { return .cancel(id: CancelID.dayLink) }
        return open(day).cancellable(id: CancelID.dayLink, cancelInFlight: true)

      case .open(.history):
        state.tab = .history
        return .cancel(id: CancelID.dayLink)

      case .open(.settings):
        state.tab = .settings
        return .cancel(id: CancelID.dayLink)

      case .dayOpened(let day):
        state.day = day
        return .none

      case .timeZoneChanged, .deliverySettingsChanged:
        return topUp()

      case .view(.task):
        return .merge(
          topUp(),
          .run { [timeZoneChanges] send in
            for await _ in timeZoneChanges.changes() {
              await send(.timeZoneChanged)
            }
          }
        )

      case .view(.scenePhaseChanged(let phase)):
        // Orchard came back to the foreground with Quotes open.
        guard phase == .active else { return .none }
        return topUp()

      case .view(.tabSelected(let tab)):
        state.tab = tab
        return .none
      }
    }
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
  /// recognised".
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
