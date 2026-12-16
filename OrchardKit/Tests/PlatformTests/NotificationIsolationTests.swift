import Dependencies
import Foundation
import Testing

@testable import Platform

/// Part of the tests the shell keeps: one applet's calls never reach another
/// applet's notifications. Never weaken them.
@Suite struct NotificationIsolationTests {
  @Test func listShowsOnlyOwnRequests() async throws {
    // "quote" is the start of "quotes", so only the full stop keeps them apart.
    let center = InMemoryNotificationCenter(
      pending: [systemRequest("daily.2026-12-12", of: "quotes"), systemRequest("a", of: "counter")],
      delivered: [systemRequest("daily.2026-12-11", of: "quotes"), systemRequest("b", of: "counter")]
    )
    let quote = notificationClient("quote", budget: 4, on: center)
    try await quote.schedule(dailyNotification("daily.2026-12-12"))

    let pending = try await quote.pending()
    let delivered = try await quote.delivered()

    #expect(pending == [dailyNotification("daily.2026-12-12")])
    #expect(delivered == [])
  }

  @Test func listDropsThePrefix() async throws {
    let center = InMemoryNotificationCenter(
      pending: [systemRequest("a", of: "quotes")],
      delivered: [systemRequest("b", of: "quotes")]
    )
    let quotes = notificationClient("quotes", budget: 4, on: center)

    #expect(try await quotes.pending().map(\.id) == ["a"])
    #expect(try await quotes.delivered().map(\.id) == ["b"])
  }

  @Test func replacingKeepsTheOtherAppletsRequest() async throws {
    let center = InMemoryNotificationCenter()
    let counter = notificationClient("counter", budget: 4, on: center)
    let quotes = notificationClient("quotes", budget: 4, on: center)
    try await quotes.schedule(dailyNotification("daily", title: "Quote"))
    try await counter.schedule(dailyNotification("daily", title: "Count"))

    try await counter.schedule(dailyNotification("daily", title: "Count again"))

    #expect(try await quotes.pending() == [dailyNotification("daily", title: "Quote")])
    #expect(try await counter.pending() == [dailyNotification("daily", title: "Count again")])
    #expect(center.pending.map(\.identifier) == ["quotes.daily", "counter.daily"])
  }

  @Test func cancelRemovesOneOwnRequest() async throws {
    let center = InMemoryNotificationCenter(
      pending: [systemRequest("a", of: "quotes")],
      delivered: [systemRequest("b", of: "quotes")]
    )
    let counter = notificationClient("counter", budget: 4, on: center)
    try await counter.schedule(dailyNotification("a"))
    try await counter.schedule(dailyNotification("b"))

    try await counter.cancel(ids: ["a"])

    #expect(try await counter.pending().map(\.id) == ["b"])
    #expect(center.pending.map(\.identifier) == ["quotes.a", "counter.b"])
    #expect(center.delivered.map(\.identifier) == ["quotes.b"])
  }

  @Test func cancelRemovesADeliveredRequest() async throws {
    let center = InMemoryNotificationCenter(
      delivered: [systemRequest("a", of: "counter"), systemRequest("a", of: "quotes")]
    )
    let counter = notificationClient("counter", budget: 4, on: center)

    try await counter.cancel(ids: ["a"])

    #expect(center.delivered.map(\.identifier) == ["quotes.a"])
  }

  @Test func cancelAllLeavesTheOtherApplet() async throws {
    let unscoped = SystemNotificationRequest(
      identifier: "launch",
      title: "Not from an applet",
      body: "",
      threadIdentifier: "",
      categoryIdentifier: "",
      link: nil,
      dateComponents: nil
    )
    let center = InMemoryNotificationCenter(
      pending: [systemRequest("a", of: "quotes"), unscoped, systemRequest("a", of: "quote")],
      delivered: [systemRequest("b", of: "quotes"), systemRequest("c", of: "counter")]
    )
    let counter = notificationClient("counter", budget: 4, on: center)
    try await counter.schedule(dailyNotification("a"))
    try await counter.schedule(dailyNotification("b"))

    try await counter.cancelAll()

    #expect(try await counter.pending() == [])
    #expect(try await counter.delivered() == [])
    #expect(center.pending.map(\.identifier) == ["quotes.a", "launch", "quote.a"])
    #expect(center.delivered.map(\.identifier) == ["quotes.b"])
  }

  @Test func cancelAllRemovesARequestDeliveredDuringTheCall() async throws {
    let center = InMemoryNotificationCenter(pending: [systemRequest("b", of: "quotes")])
    let system = center.center
    // The system delivers "counter.a" just after cancelAll lists the delivered requests.
    let delivering = SystemNotificationCenter(
      add: system.add,
      pending: system.pending,
      delivered: {
        let delivered = await system.delivered()
        center.deliver("counter.a")
        return delivered
      },
      removePending: system.removePending,
      removeDelivered: system.removeDelivered
    )
    let counter = notificationClient("counter", budget: 4, on: delivering)
    try await counter.schedule(dailyNotification("a"))

    try await counter.cancelAll()

    #expect(center.pending.map(\.identifier) == ["quotes.b"])
    #expect(center.delivered.map(\.identifier) == [])
  }

  @Test func outsideAnAppletEveryCallFails() async {
    @Dependency(\.notifications) var client

    await withKnownIssue {
      await #expect(throws: NotificationClientError.notScoped) {
        try await client.schedule(dailyNotification("a"))
      }
      await #expect(throws: NotificationClientError.notScoped) { try await client.pending() }
      await #expect(throws: NotificationClientError.notScoped) { try await client.delivered() }
      await #expect(throws: NotificationClientError.notScoped) { try await client.cancel(ids: ["a"]) }
      await #expect(throws: NotificationClientError.notScoped) { try await client.cancelAll() }
    }
  }
}
