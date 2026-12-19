import Foundation
import Testing
import UserNotifications

@_spi(AppletHost) @testable import Platform

@Suite struct NotificationDelegateTests {
  @Test func aTapCarriesItsLink() async {
    let delegate = NotificationDelegate()

    delegate.receive(
      actionIdentifier: UNNotificationDefaultActionIdentifier,
      userInfo: ["orchard.link": "orchard://quotes/day/2026-12-12"]
    )

    var taps = delegate.taps.makeAsyncIterator()
    #expect(await taps.next() == NotificationTap(link: URL(string: "orchard://quotes/day/2026-12-12")))
  }

  @Test func aTapWithoutALinkHasNone() async {
    let delegate = NotificationDelegate()

    delegate.receive(actionIdentifier: UNNotificationDefaultActionIdentifier, userInfo: [:])

    var taps = delegate.taps.makeAsyncIterator()
    #expect(await taps.next() == NotificationTap(link: nil))
  }

  @Test func tapsWaitForTheirReaderInOrder() async {
    let delegate = NotificationDelegate()

    // A cold start: the system answers before the shell reads.
    delegate.receive(
      actionIdentifier: UNNotificationDefaultActionIdentifier,
      userInfo: ["orchard.link": "orchard://quotes/day/2026-12-11"]
    )
    delegate.receive(
      actionIdentifier: UNNotificationDefaultActionIdentifier,
      userInfo: ["orchard.link": "orchard://quotes/day/2026-12-12"]
    )

    var taps = delegate.taps.makeAsyncIterator()
    #expect(await taps.next() == NotificationTap(link: URL(string: "orchard://quotes/day/2026-12-11")))
    #expect(await taps.next() == NotificationTap(link: URL(string: "orchard://quotes/day/2026-12-12")))
  }

  @Test func aDismissalIsNotATap() async {
    let delegate = NotificationDelegate()

    delegate.receive(
      actionIdentifier: UNNotificationDismissActionIdentifier,
      userInfo: ["orchard.link": "orchard://quotes/day/2026-12-11"]
    )
    delegate.receive(
      actionIdentifier: UNNotificationDefaultActionIdentifier,
      userInfo: ["orchard.link": "orchard://quotes/day/2026-12-12"]
    )

    var taps = delegate.taps.makeAsyncIterator()
    #expect(await taps.next() == NotificationTap(link: URL(string: "orchard://quotes/day/2026-12-12")))
  }

  @Test func aNotificationShowsWhileOrchardIsOpen() {
    #expect(NotificationDelegate.presentationOptions.contains(.banner))
    #expect(NotificationDelegate.presentationOptions.contains(.list))
    #expect(NotificationDelegate.presentationOptions.contains(.sound))
  }
}
