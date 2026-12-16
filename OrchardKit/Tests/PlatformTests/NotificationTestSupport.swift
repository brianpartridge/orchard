import AppletKit
import Foundation
import SwiftUI

@testable import Platform

/// The client of the applet `id`, with `budget` pending notifications, on `center`.
/// It has a turn of its own, unless the test passes one to share.
func notificationClient(
  _ id: String,
  budget: Int,
  on center: InMemoryNotificationCenter,
  turn: NotificationTurn = NotificationTurn()
) -> NotificationClient {
  notificationClient(id, budget: budget, on: center.center, turn: turn)
}

/// The client of the applet `id`, with `budget` pending notifications, on `center`.
func notificationClient(
  _ id: String,
  budget: Int,
  on center: SystemNotificationCenter,
  turn: NotificationTurn = NotificationTurn()
) -> NotificationClient {
  NotificationClient.live(
    for: AppletManifest(
      id: appletID(id),
      displayName: "Test",
      symbol: "bell",
      tint: .blue,
      capabilities: [.localNotifications(budget: budget)]
    ),
    center: center,
    turn: turn
  )
}

func link(_ string: String) -> URL {
  guard let url = URL(string: string) else { preconditionFailure("\(string) is not a URL") }
  return url
}

/// 08:00 on 2026-12-12, the delivery time of every notification in these tests.
let deliveryTime = DateComponents(year: 2026, month: 12, day: 12, hour: 8, minute: 0)

/// A notification at `deliveryTime` that opens `orchard://quotes/day/2026-12-12`.
func dailyNotification(_ id: String, title: String = "Today") -> AppletNotification {
  AppletNotification(
    id: id,
    title: title,
    body: "Body of \(id)",
    dateComponents: deliveryTime,
    link: link("orchard://quotes/day/2026-12-12")
  )
}

/// A request that the applet `applet` scheduled through its client, as the
/// system keeps it.
func systemRequest(_ id: String, of applet: String, title: String = "Today") -> SystemNotificationRequest {
  SystemNotificationRequest(
    identifier: "\(applet).\(id)",
    title: title,
    body: "Body of \(id)",
    threadIdentifier: applet,
    categoryIdentifier: "",
    link: "orchard://quotes/day/2026-12-12",
    dateComponents: deliveryTime
  )
}
