import AppletKit
import Dependencies
import Foundation
import SwiftUI
import Testing

@testable import Platform

/// Part of the tests the shell keeps: an applet never holds more pending
/// notifications than its budget. Never weaken them.
///
/// Serialized, because `withMainSerialExecutor` sets one flag for the whole
/// process, and two tests that overlap could leave it on.
@Suite(.serialized) struct NotificationBudgetTests {
  @Test func refusesARequestOverTheBudget() async throws {
    let center = InMemoryNotificationCenter(pending: [systemRequest("a", of: "counter")])
    let quotes = notificationClient("quotes", budget: 2, on: center)
    try await quotes.schedule(dailyNotification("a"))
    try await quotes.schedule(dailyNotification("b"))
    let before = center.pending

    await #expect(throws: NotificationClientError.overBudget(budget: 2)) {
      try await quotes.schedule(dailyNotification("c"))
    }

    #expect(center.pending == before)
    #expect(try await quotes.pending().map(\.id) == ["a", "b"])
  }

  @Test func replacingAtTheBudgetIsAllowed() async throws {
    let center = InMemoryNotificationCenter()
    let quotes = notificationClient("quotes", budget: 2, on: center)
    try await quotes.schedule(dailyNotification("a"))
    try await quotes.schedule(dailyNotification("b"))

    try await quotes.schedule(dailyNotification("a", title: "Again"))

    #expect(
      try await quotes.pending() == [dailyNotification("a", title: "Again"), dailyNotification("b")]
    )
  }

  /// The serial executor runs the two tasks in turns at each suspension, the
  /// same way on every run. So without the turn, both would count 0 pending
  /// requests before either adds, and both would pass.
  @Test @MainActor func twoRequestsAtOnceCannotPassTheBudget() async throws {
    let center = InMemoryNotificationCenter()
    let quotes = notificationClient("quotes", budget: 1, on: center)

    await withMainSerialExecutor {
      async let first = Self.isRefused { try await quotes.schedule(dailyNotification("a")) }
      async let second = Self.isRefused { try await quotes.schedule(dailyNotification("b")) }
      let refused = await [first, second]

      #expect(refused.count == 2)
      #expect(refused.filter { $0 }.count == 1)
    }
    #expect(center.pending.count == 1)
  }

  @Test @MainActor func twoClientsOfOneAppletShareTheBudget() async throws {
    let center = InMemoryNotificationCenter()
    let turn = NotificationTurn()
    let screen = notificationClient("quotes", budget: 1, on: center, turn: turn)
    let refresh = notificationClient("quotes", budget: 1, on: center, turn: turn)

    await withMainSerialExecutor {
      async let first = Self.isRefused { try await screen.schedule(dailyNotification("a")) }
      async let second = Self.isRefused { try await refresh.schedule(dailyNotification("b")) }
      let refused = await [first, second]

      #expect(refused.count == 2)
      #expect(refused.filter { $0 }.count == 1)
    }
    #expect(center.pending.count == 1)
  }

  @Test func otherAppletsAndDeliveredRequestsDoNotCount() async throws {
    let center = InMemoryNotificationCenter(
      pending: [systemRequest("a", of: "counter"), systemRequest("b", of: "counter")],
      delivered: [systemRequest("c", of: "quotes")]
    )
    let quotes = notificationClient("quotes", budget: 1, on: center)

    try await quotes.schedule(dailyNotification("d"))

    #expect(try await quotes.pending().map(\.id) == ["d"])
  }

  @Test func anAppletWithoutTheCapabilityHasNoBudget() async throws {
    let center = InMemoryNotificationCenter()
    let client = NotificationClient.live(
      for: AppletManifest(
        id: appletID("counter"),
        displayName: "Counter",
        symbol: "number",
        tint: .blue,
        capabilities: [.backgroundRefresh(task: "refresh")]
      ),
      center: center.center,
      turn: NotificationTurn()
    )

    await #expect(throws: NotificationClientError.overBudget(budget: 0)) {
      try await client.schedule(dailyNotification("a"))
    }
    #expect(center.pending == [])
  }

  /// Runs `schedule`, and tells whether the budget refused it.
  private static func isRefused(_ schedule: @Sendable () async throws -> Void) async -> Bool {
    do {
      try await schedule()
      return false
    } catch {
      return error as? NotificationClientError == .overBudget(budget: 1)
    }
  }
}
