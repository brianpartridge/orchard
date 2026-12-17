import Foundation
import Testing
import UserNotifications

@testable import Platform

@Suite struct NotificationRequestTests {
  @Test func carriesTheLinkAndTheThread() async throws {
    let center = InMemoryNotificationCenter()
    let quotes = notificationClient("quotes", budget: 1, on: center)
    var notification = dailyNotification("daily.2026-12-12")
    notification.category = "daily"

    try await quotes.schedule(notification)

    let scheduled = try #require(center.pending.first)
    #expect(
      scheduled
        == SystemNotificationRequest(
          identifier: "quotes.daily.2026-12-12",
          title: "Today",
          body: "Body of daily.2026-12-12",
          threadIdentifier: "quotes",
          categoryIdentifier: "quotes.daily",
          link: "orchard://quotes/day/2026-12-12",
          dateComponents: deliveryTime
        )
    )
    let request = scheduled.userNotificationRequest
    #expect(request.identifier == "quotes.daily.2026-12-12")
    #expect(request.content.title == "Today")
    #expect(request.content.body == "Body of daily.2026-12-12")
    #expect(request.content.threadIdentifier == "quotes")
    #expect(request.content.categoryIdentifier == "quotes.daily")
    #expect(request.content.userInfo["orchard.link"] as? String == "orchard://quotes/day/2026-12-12")
    let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
    #expect(trigger.dateComponents == deliveryTime)
    #expect(!trigger.repeats)
  }

  @Test func listGivesBackWhatWasScheduled() async throws {
    let center = InMemoryNotificationCenter()
    let quotes = notificationClient("quotes", budget: 1, on: center)
    var notification = dailyNotification("daily.2026-12-12")
    notification.category = "daily"

    try await quotes.schedule(notification)

    #expect(try await quotes.pending() == [notification])
  }

  @Test func readsBackASystemRequest() {
    let request = systemRequest("a", of: "quotes")

    #expect(SystemNotificationRequest(request.userNotificationRequest) == request)
  }
}
